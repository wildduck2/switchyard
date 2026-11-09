# The lab's own output plugin, written out with the three lines of Makefile that build it. One JSON
# object per change, one option called include-lsn, and no message callback, which is the plugin the
# lesson reads section by section. The caller sets $d to the task's folder.
set -eu
mkdir -p "$d"
cat > "$d/labjson.c" <<'LABJSON'
/* labjson, the smallest output plugin that produces JSON */
#include "postgres.h"

#include "access/htup_details.h"
#include "catalog/pg_type.h"
#include "replication/logical.h"
#include "replication/output_plugin.h"
#include "utils/builtins.h"
#include "utils/lsyscache.h"
#include "utils/rel.h"
#include "varatt.h"

PG_MODULE_MAGIC;

typedef struct
{
	bool		include_lsn;
} LabState;

static void lab_startup(LogicalDecodingContext *ctx, OutputPluginOptions *opt, bool is_init);
static void lab_begin(LogicalDecodingContext *ctx, ReorderBufferTXN *txn);
static void lab_change(LogicalDecodingContext *ctx, ReorderBufferTXN *txn,
					   Relation rel, ReorderBufferChange *change);
static void lab_truncate(LogicalDecodingContext *ctx, ReorderBufferTXN *txn,
						 int nrelations, Relation relations[], ReorderBufferChange *change);
static void lab_commit(LogicalDecodingContext *ctx, ReorderBufferTXN *txn,
					   XLogRecPtr commit_lsn);
static void lab_shutdown(LogicalDecodingContext *ctx);

void
_PG_output_plugin_init(OutputPluginCallbacks *cb)
{
	cb->startup_cb = lab_startup;
	cb->begin_cb = lab_begin;
	cb->change_cb = lab_change;
	cb->truncate_cb = lab_truncate;
	cb->commit_cb = lab_commit;
	cb->shutdown_cb = lab_shutdown;
}

static void
lab_startup(LogicalDecodingContext *ctx, OutputPluginOptions *opt, bool is_init)
{
	LabState   *state = palloc0(sizeof(LabState));
	ListCell   *option;

	ctx->output_plugin_private = state;
	opt->output_type = OUTPUT_PLUGIN_TEXTUAL_OUTPUT;
	opt->receive_rewrites = false;

	foreach(option, ctx->output_plugin_options)
	{
		DefElem    *elem = lfirst(option);

		if (strcmp(elem->defname, "include-lsn") == 0)
		{
			if (elem->arg == NULL)
				state->include_lsn = true;
			else if (!parse_bool(strVal(elem->arg), &state->include_lsn))
				ereport(ERROR,
						(errcode(ERRCODE_INVALID_PARAMETER_VALUE),
						 errmsg("could not parse value \"%s\" for option \"%s\"",
								strVal(elem->arg), elem->defname)));
		}
		else
			ereport(ERROR,
					(errcode(ERRCODE_INVALID_PARAMETER_VALUE),
					 errmsg("option \"%s\" is not recognised by labjson", elem->defname)));
	}
}

static void
lab_begin(LogicalDecodingContext *ctx, ReorderBufferTXN *txn)
{
	OutputPluginPrepareWrite(ctx, true);
	appendStringInfo(ctx->out, "{\"begin\": %u}", txn->xid);
	OutputPluginWrite(ctx, true);
}

static void
lab_commit(LogicalDecodingContext *ctx, ReorderBufferTXN *txn, XLogRecPtr commit_lsn)
{
	LabState   *state = (LabState *) ctx->output_plugin_private;

	OutputPluginPrepareWrite(ctx, true);
	appendStringInfo(ctx->out, "{\"commit\": %u", txn->xid);
	if (state->include_lsn)
		appendStringInfo(ctx->out, ", \"lsn\": \"%X/%X\"",
						 LSN_FORMAT_ARGS(commit_lsn));
	appendStringInfoChar(ctx->out, '}');
	OutputPluginWrite(ctx, true);
}

static void
lab_row(StringInfo out, Relation rel, HeapTuple tuple)
{
	TupleDesc	desc = RelationGetDescr(rel);
	bool		first = true;

	appendStringInfoChar(out, '{');
	for (int i = 0; i < desc->natts; i++)
	{
		Form_pg_attribute attr = TupleDescAttr(desc, i);
		Datum		value;
		bool		isnull;
		Oid			typoutput;
		bool		typisvarlena;

		if (attr->attisdropped || attr->attnum < 0)
			continue;

		value = heap_getattr(tuple, i + 1, desc, &isnull);
		if (!first)
			appendStringInfoString(out, ", ");
		first = false;
		appendStringInfo(out, "\"%s\": ", NameStr(attr->attname));

		if (isnull)
		{
			appendStringInfoString(out, "null");
			continue;
		}

		getTypeOutputInfo(attr->atttypid, &typoutput, &typisvarlena);
		if (typisvarlena && VARATT_IS_EXTERNAL_ONDISK(DatumGetPointer(value)))
			appendStringInfoString(out, "\"unchanged\"");
		else
			appendStringInfo(out, "\"%s\"", OidOutputFunctionCall(typoutput, value));
	}
	appendStringInfoChar(out, '}');
}

static void
lab_change(LogicalDecodingContext *ctx, ReorderBufferTXN *txn,
		   Relation rel, ReorderBufferChange *change)
{
	LabState   *state = (LabState *) ctx->output_plugin_private;
	const char *action;

	switch (change->action)
	{
		case REORDER_BUFFER_CHANGE_INSERT:
			action = "insert";
			break;
		case REORDER_BUFFER_CHANGE_UPDATE:
			action = "update";
			break;
		case REORDER_BUFFER_CHANGE_DELETE:
			action = "delete";
			break;
		default:
			return;
	}

	OutputPluginPrepareWrite(ctx, true);
	appendStringInfo(ctx->out, "{\"action\": \"%s\", \"table\": \"%s.%s\"",
					 action,
					 get_namespace_name(RelationGetNamespace(rel)),
					 RelationGetRelationName(rel));

	if (change->data.tp.oldtuple != NULL)
	{
		appendStringInfoString(ctx->out, ", \"old\": ");
		lab_row(ctx->out, rel, change->data.tp.oldtuple);
	}
	if (change->data.tp.newtuple != NULL)
	{
		appendStringInfoString(ctx->out, ", \"new\": ");
		lab_row(ctx->out, rel, change->data.tp.newtuple);
	}
	if (state->include_lsn)
		appendStringInfo(ctx->out, ", \"lsn\": \"%X/%X\"", LSN_FORMAT_ARGS(change->lsn));

	appendStringInfoChar(ctx->out, '}');
	OutputPluginWrite(ctx, true);
}

static void
lab_truncate(LogicalDecodingContext *ctx, ReorderBufferTXN *txn,
			 int nrelations, Relation relations[], ReorderBufferChange *change)
{
	OutputPluginPrepareWrite(ctx, true);
	appendStringInfo(ctx->out, "{\"action\": \"truncate\", \"tables\": %d}", nrelations);
	OutputPluginWrite(ctx, true);
}

static void
lab_shutdown(LogicalDecodingContext *ctx)
{
	/* nothing to free; the decoding context's memory goes with it */
}
LABJSON
cat > "$d/Makefile" <<'LABMAKE'
MODULES = labjson
PG_CONFIG = pg_config
PGXS := $(shell $(PG_CONFIG) --pgxs)
include $(PGXS)
LABMAKE
