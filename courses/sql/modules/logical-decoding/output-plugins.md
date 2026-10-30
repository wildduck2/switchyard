---
id: output-plugins
title: "Output plugins"
summary: "Read one log through three plugins, write the third one in C, and say exactly which part of the shape a plugin decides."
minutes: 55
objectives:
  - "Say what an output plugin is, as a file on disk and as a set of callbacks"
  - "Read the same changes through test_decoding, pgoutput and a plugin built in the lab"
  - "Build, allow and load a plugin of your own, and read both refusals when it is not allowed"
  - "Name the three things the server leaves to the plugin, and what happens when the plugin leaves them out"
  - "Compare the arrangement with a binary log whose shape is fixed at write time, and with a changeset"
---

Everything in this module so far has read a slot and taken what came out of it. The text was the same every time, a BEGIN line and a line per row change and a COMMIT line, and nothing has yet said where that text comes from. It does not come from the write-ahead log, which holds block numbers and byte offsets. It does not come from the decoder, which hands over a relation and a tuple and nothing else. It comes from a shared library that the server loads into the process doing the decoding, and every slot records which library it was created with.

That library is an output plugin, and it is the whole of the answer to the question of what a logical stream looks like. The server decodes; the plugin decides what a consumer sees. Two plugins ship with PostgreSQL and they produce two completely different things from the same records, which is the clearest possible demonstration that the shape is not the server's.

This lesson reads one log through three plugins. The first two are the ones that ship. The third is sixty lines of C compiled in the lab, because the only way to be exact about what a plugin is responsible for is to be the one leaving things out.

The lab is one cluster under /home/learner/lab/op on port 5985 at the logical log level, with orders having an id and an amount and wide having an id and a short column and a long one. The same directory holds labjson.c and a Makefile. After that there is the course MySQL server on 3306, where there is no plugin at all and the shape is a server setting, and a SQLite file under lite with the two formats that library offers.

## One function, in a shared library

The two plugins that ship are two files in the server's library directory, beside every other extension.

```console runnable
$ ls /usr/lib/postgresql/18/lib/test_decoding.so /usr/lib/postgresql/18/lib/pgoutput.so
/usr/lib/postgresql/18/lib/pgoutput.so
/usr/lib/postgresql/18/lib/test_decoding.so
```

A shared library becomes an output plugin by exporting one function with one name. The server loads the library, looks up that symbol, calls it, and the function fills in a struct of function pointers.

```console runnable
$ nm -D --defined-only /usr/lib/postgresql/18/lib/test_decoding.so | grep _PG
0000000000002ea8 T _PG_init
0000000000002ec0 T _PG_output_plugin_init
```

test_decoding exports two symbols, because it is also a loadable module in the ordinary sense and has an init function for its own module state. pgoutput exports only the one.

```console runnable
$ nm -D --defined-only /usr/lib/postgresql/18/lib/pgoutput.so | grep _PG
00000000000059c4 T _PG_output_plugin_init
```

A library that is not an output plugin does not have the symbol, and that is the whole test.

```console runnable
$ nm -D --defined-only /usr/lib/postgresql/18/lib/pg_stat_statements.so | grep -c _PG_output_plugin_init
0
```

Since PostgreSQL 18 a library may not be used as an output plugin unless it is named in a setting, which was [[replication]]'s subject when a slot was refused for a plugin that was not on the list. Both settings that matter here are in the same place, and both are readable by anybody.

```console runnable
$ psql -w -p 5985 -d shop -c "select name, setting, context from pg_settings where name in ('output_plugin_libraries','dynamic_library_path')"
          name           |         setting         |  context  
-------------------------+-------------------------+-----------
 dynamic_library_path    | $libdir                 | superuser
 output_plugin_libraries | pgoutput, test_decoding | superuser
(2 rows)
```

The list ships holding the two plugins that come with the server. The path is where the server looks for a library whose name is not a path, and it starts with the one directory those two live in.

## The callbacks, and what they are for

The struct the plugin fills in is declared in a header that is installed with the server, so the list of things a plugin may be asked to do is on disk and can be read.

```console runnable
$ sed -n '/^typedef struct OutputPluginCallbacks/,/^	LogicalDecodeShutdownCB/p' /usr/include/postgresql/18/server/replication/output_plugin.h
typedef struct OutputPluginCallbacks
{
	LogicalDecodeStartupCB startup_cb;
	LogicalDecodeBeginCB begin_cb;
	LogicalDecodeChangeCB change_cb;
	LogicalDecodeTruncateCB truncate_cb;
	LogicalDecodeCommitCB commit_cb;
	LogicalDecodeMessageCB message_cb;
	LogicalDecodeFilterByOriginCB filter_by_origin_cb;
	LogicalDecodeShutdownCB shutdown_cb;
```

Those eight are the ones a plugin needs to be useful. The startup one is called once per decoding session and is where options are read and the output type is chosen. The begin and commit ones wrap every transaction. The change one is called once per row change and is where almost all the work is. The truncate one exists because a truncate names no row. The message one is for the messages this module's second lesson put in the log on purpose. The origin filter is how a plugin declines changes that came from somewhere else, which is how a two-way setup avoids a loop. The shutdown one is for releasing whatever the startup one took.

The rest of the struct is for the two features that have their own lesson in this module.

```console runnable
$ sed -n '/^	\/\* streaming of changes at prepare time \*\//,/OutputPluginCallbacks;/p' /usr/include/postgresql/18/server/replication/output_plugin.h
	/* streaming of changes at prepare time */
	LogicalDecodeFilterPrepareCB filter_prepare_cb;
	LogicalDecodeBeginPrepareCB begin_prepare_cb;
	LogicalDecodePrepareCB prepare_cb;
	LogicalDecodeCommitPreparedCB commit_prepared_cb;
	LogicalDecodeRollbackPreparedCB rollback_prepared_cb;

	/* streaming of changes */
	LogicalDecodeStreamStartCB stream_start_cb;
	LogicalDecodeStreamStopCB stream_stop_cb;
	LogicalDecodeStreamAbortCB stream_abort_cb;
	LogicalDecodeStreamPrepareCB stream_prepare_cb;
	LogicalDecodeStreamCommitCB stream_commit_cb;
	LogicalDecodeStreamChangeCB stream_change_cb;
	LogicalDecodeStreamMessageCB stream_message_cb;
	LogicalDecodeStreamTruncateCB stream_truncate_cb;
} OutputPluginCallbacks;
```

A plugin that sets none of those still works. It will simply be handed a prepared transaction at its commit, and a large transaction in one piece at its commit, rather than in pieces as it happens.

The startup callback has one more job, which is to say which of two kinds of thing the plugin produces.

```console runnable
$ sed -n '/^typedef enum OutputPluginOutputType/,/OutputPluginOutputType;/p' /usr/include/postgresql/18/server/replication/output_plugin.h
typedef enum OutputPluginOutputType
{
	OUTPUT_PLUGIN_BINARY_OUTPUT,
	OUTPUT_PLUGIN_TEXTUAL_OUTPUT,
} OutputPluginOutputType;
```

That choice decides which reading function will accept the slot, and it is made by the plugin rather than by the slot or the reader. The same struct carries one other flag.

```console runnable
$ sed -n '/^typedef struct OutputPluginOptions/,/OutputPluginOptions;/p' /usr/include/postgresql/18/server/replication/output_plugin.h
typedef struct OutputPluginOptions
{
	OutputPluginOutputType output_type;
	bool		receive_rewrites;
} OutputPluginOptions;
```

Rewrites are the row versions a table rewrite writes into a temporary relation, which almost nothing wants to see.

Writing is three functions, and only three.

```console runnable
$ grep -nE '^extern void OutputPlugin' /usr/include/postgresql/18/server/replication/output_plugin.h
246:extern void OutputPluginPrepareWrite(struct LogicalDecodingContext *ctx, bool last_write);
247:extern void OutputPluginWrite(struct LogicalDecodingContext *ctx, bool last_write);
248:extern void OutputPluginUpdateProgress(struct LogicalDecodingContext *ctx, bool skipped_xact);
```

A plugin assembles one unit of output into a buffer, says it is starting a write, appends to the buffer, and says the write is done. There is no file, no socket and no protocol anywhere in a plugin. Where the bytes go is the server's business, which is why the same plugin serves a SQL function, a streaming program and a subscriber without knowing which it is talking to.

One comment in that header is worth reading, because it is the only way a plugin knows whether it is being created or resumed.

```console runnable
$ sed -n '/^ \* Callback that gets called in a user-defined plugin/,/bool is_init);/p' /usr/include/postgresql/18/server/replication/output_plugin.h
 * Callback that gets called in a user-defined plugin. ctx->private_data can
 * be set to some private data.
 *
 * "is_init" will be set to "true" if the decoding slot just got defined. When
 * the same slot is used from there one, it will be "false".
 */
typedef void (*LogicalDecodeStartupCB) (struct LogicalDecodingContext *ctx,
										OutputPluginOptions *options,
										bool is_init);
```

## test_decoding, and its options

test_decoding is the plugin every example in this module has used. Its name is honest about its purpose, which is testing the decoding machinery, and it produces text meant for a person reading it rather than a program parsing it.

```console runnable
$ psql -w -p 5985 -d shop -tAc "select 'created ' || slot_name from pg_create_logical_replication_slot('s_td','test_decoding')"
created s_td
```

```console runnable
$ psql -w -p 5985 -d shop -c "insert into orders values (1, 10.00)" -c "update orders set amount = 20.00 where id = 1" -c "delete from orders where id = 1"
INSERT 0 1
UPDATE 1
DELETE 1
```

```console runnable
$ psql -w -p 5985 -d shop -c "select data from pg_logical_slot_peek_changes('s_td', null, null)"
                               data                               
------------------------------------------------------------------
 BEGIN 755
 table public.orders: INSERT: id[integer]:1 amount[numeric]:10.00
 COMMIT 755
 BEGIN 756
 table public.orders: UPDATE: id[integer]:1 amount[numeric]:20.00
 COMMIT 756
 BEGIN 757
 table public.orders: DELETE: id[integer]:1
 COMMIT 757
(9 rows)
```

That is the shape this module has been reading all along. The table is named with its schema, every column carries its type in square brackets, and the delete carries the key.

The option list is the plugin's own, and the only way to know what it accepts is to ask it. Seven of these are real and two are not, and the answers say which.

```console runnable
$ for O in include-xids include-timestamp skip-empty-xacts only-local include-rewrites force-binary stream-changes include-sequences; do printf '%s ' "$O"; psql -w -p 5985 -d shop -tAc "select count(*) from pg_logical_slot_peek_changes('s_td', null, null, '$O', 'on')" 2>&1 | head -1; done
include-xids 9
include-timestamp 9
skip-empty-xacts 9
only-local 9
include-rewrites 9
force-binary ERROR:  logical decoding output plugin "test_decoding" produces binary output, but function "pg_logical_slot_peek_changes(name,pg_lsn,integer,text[])" expects textual data
stream-changes 9
include-sequences ERROR:  option "include-sequences" = "on" is unknown
```

Five of the seven change the text. One of them, the sixth, changes the kind of output entirely. The two that failed failed for the plugin's own reasons, and the eighth name was never an option at all.

Two of them together strip the lesson's own noise.

```console runnable
$ psql -w -p 5985 -d shop -c "select data from pg_logical_slot_peek_changes('s_td', null, null, 'include-xids', 'off', 'skip-empty-xacts', 'on')"
                               data                               
------------------------------------------------------------------
 BEGIN
 table public.orders: INSERT: id[integer]:1 amount[numeric]:10.00
 COMMIT
 BEGIN
 table public.orders: UPDATE: id[integer]:1 amount[numeric]:20.00
 COMMIT
 BEGIN
 table public.orders: DELETE: id[integer]:1
 COMMIT
(9 rows)
```

The transaction numbers are gone because one option said so, and nothing else changed. An option the plugin does not know is an error from the plugin, not from the parser, and it arrives with a context line naming the slot and the plugin and the callback it happened in.

```console runnable
$ psql -w -p 5985 -d shop -c "select data from pg_logical_slot_peek_changes('s_td', null, null, 'nosuch', 'on')"
ERROR:  option "nosuch" = "on" is unknown
CONTEXT:  slot "s_td", output plugin "test_decoding", in the startup callback
```

That context line is how a plugin error is told from a server error, and it will say the same three things for every plugin in this lesson.

The sixth option is the interesting one, because it changes what the plugin told the server at startup.

```console runnable
$ psql -w -p 5985 -d shop -c "select length(data) from pg_logical_slot_peek_binary_changes('s_td', null, null, 'force-binary', 'on')"
 length 
--------
      9
     64
     10
      9
     64
     10
      9
     42
     10
(9 rows)
```

Nothing about the slot changed and nothing about the data changed. The plugin was handed an option, decided to call itself binary, and the textual reading function stopped being the right one to use. The output type is a decision taken inside the startup callback every time a decoding session begins.

## pgoutput, and why you cannot read it

pgoutput is the plugin every subscription in [[replication]] used, and it was never named there because CREATE SUBSCRIPTION names it for you. It decodes the same records, and what it produces has nothing in common with the text above.

```console runnable
$ psql -w -p 5985 -d shop -q -c "create publication p for all tables"
```

```console runnable
$ psql -w -p 5985 -d shop -tAc "select 'created ' || slot_name from pg_create_logical_replication_slot('s_pg','pgoutput')"
created s_pg
```

```console runnable
$ psql -w -p 5985 -d shop -q -c "insert into orders values (2, 20.00)" -c "update orders set amount = 21.00 where id = 2"
```

Reading it with the function this module has been using does not work, and the error is the exact sentence this lesson has been building towards.

```console runnable
$ psql -w -p 5985 -d shop -c "select data from pg_logical_slot_peek_changes('s_pg', null, null, 'proto_version', '4', 'publication_names', 'p')"
ERROR:  logical decoding output plugin "pgoutput" produces binary output, but function "pg_logical_slot_peek_changes(name,pg_lsn,integer,text[])" expects textual data
```

The slot is fine. The changes are there. The function is the wrong one because the plugin said at startup that it produces bytes, and the function in question returns text. There is a bytea form of the function, and it has a second requirement.

```console runnable
$ psql -w -p 5985 -d shop -c "select data from pg_logical_slot_peek_changes('s_pg', null, null)"
ERROR:  option "proto_version" missing
CONTEXT:  slot "s_pg", output plugin "pgoutput", in the startup callback
```

That is the protocol version, and pgoutput demands it because its output is a wire protocol between a publisher and a subscriber rather than something anybody reads. A missing option is a missing argument, not a default.

With both options given, the bytes come back, and the shape is a tag per message.

```console runnable
$ psql -w -p 5985 -d shop -c "select chr(get_byte(data, 0)) as tag, length(data) from pg_logical_slot_peek_binary_changes('s_pg', null, null, 'proto_version', '4', 'publication_names', 'p')"
 tag | length 
-----+--------
 B   |     21
 R   |     50
 I   |     24
 C   |     26
 B   |     21
 U   |     24
 C   |     26
(7 rows)
```

Seven messages for two transactions. The one-letter tags are the protocol, and two of them are worth seeing in the first few bytes.

```console runnable
$ psql -w -p 5985 -d shop -c "select chr(get_byte(data, 0)) as tag, left(encode(data, 'escape'), 44) from pg_logical_slot_peek_binary_changes('s_pg', null, null, 'proto_version', '4', 'publication_names', 'p') where get_byte(data, 0) in (82, 73)"
 tag |                         left                          
-----+-------------------------------------------------------
 R   | R\000\000@\x01public\000orders\000d\000\x02\x01id\000
 I   | I\000\000@\x01N\000\x02t\000\000\000\x012t\000\000\00
(2 rows)
```

The fifty-byte message names the relation once, with its schema and table and the name and type of every column, and every row change after it refers to that relation by number. That is the whole reason pgoutput is a fraction of the size of test_decoding for the same changes. test_decoding repeated the schema and table and column names and types on every row because a person is reading it. pgoutput sends them once because a program is.

```console runnable
$ psql -w -p 5985 -d shop -q -c "select pg_drop_replication_slot('s_pg')"
 pg_drop_replication_slot 
--------------------------
 
(1 row)
```

Same records. Same decoder. Same slot machinery. Two completely different things, and the only difference is which library the slot was created with.

## A plugin of my own

A plugin leaving nothing out teaches nothing, so the one in this lab leaves several things out on purpose. It produces one JSON object per line, and it is in the lab directory beside a Makefile.

```console runnable
$ ls /home/learner/lab/op
Makefile
labjson.c
lite
p1
```

```console runnable
$ cat Makefile
MODULES = labjson
PG_CONFIG = pg_config
PGXS := $(shell $(PG_CONFIG) --pgxs)
include $(PGXS)
```

Three lines of Makefile is the whole build system. PGXS is a makefile fragment installed with the server's development files that knows every flag the server was built with, so a module names its source and includes it.

```console runnable
$ grep -c . labjson.c
166
```

The file starts with what it needs and what it keeps.

```console runnable
$ sed -n '1,18p' labjson.c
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
```

The state struct holds exactly one thing, which is an option this plugin accepts. A plugin may keep whatever it likes there and the server hands it back on every callback.

The entry point is the symbol from the start of the lesson.

```console runnable
$ sed -n '20,39p' labjson.c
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
```

Six callbacks, and the list is deliberately short. There is no message callback and no origin filter and none of the streaming or two-phase ones, and two sections from here that absence will be visible from the outside.

The startup callback does the two things that only it can do.

```console runnable
$ sed -n '/^lab_startup(/,/^}$/p' labjson.c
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
```

The output type is set to textual, which is what makes the text reading function the right one for this slot. Rewrites are declined. Then the option list is walked, and anything that is not the one option this plugin knows is an error, in the plugin's own words.

The transaction wrappers are four lines each.

```console runnable
$ sed -n '/^lab_begin(/,/^}$/p' labjson.c
lab_begin(LogicalDecodingContext *ctx, ReorderBufferTXN *txn)
{
	OutputPluginPrepareWrite(ctx, true);
	appendStringInfo(ctx->out, "{\"begin\": %u}", txn->xid);
	OutputPluginWrite(ctx, true);
}
```

```console runnable
$ sed -n '/^lab_commit(/,/^}$/p' labjson.c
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
```

The commit one is where the one option is used, which is also the reason the state struct exists at all.

The row writer is the longest part, and almost every plugin has something like it.

```console runnable
$ sed -n '/^lab_row(/,/^}$/p' labjson.c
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
```

A tuple descriptor, an attribute per column, the type's output function, and the result appended to the buffer. Two conditions in there are the subject of the last two measurements in this lesson. A null column is written as a JSON null. A column whose value lives out of line and was not changed is written as a marker, because there is genuinely nothing to write.

The change callback is a switch.

```console runnable
$ sed -n '/^lab_change(/,/^}$/p' labjson.c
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
```

Each of the three actions decides which of the two tuples the server handed it to print. An insert has only a new tuple. A delete has only an old one. An update has a new one and may or may not have an old one, which is the whole of the next-but-one section.

And the truncate callback, which exists because a truncate is not a row change.

```console runnable
$ sed -n '/^lab_truncate(/,/^}$/p' labjson.c
lab_truncate(LogicalDecodingContext *ctx, ReorderBufferTXN *txn,
			 int nrelations, Relation relations[], ReorderBufferChange *change)
{
	OutputPluginPrepareWrite(ctx, true);
	appendStringInfo(ctx->out, "{\"action\": \"truncate\", \"tables\": %d}", nrelations);
	OutputPluginWrite(ctx, true);
}
```

## Building it

```console runnable
$ make 2>&1 | grep -c '^gcc'
2
```

Two compiler invocations, one for the object file and one for the shared library, both with every flag the server itself was built with.

```console runnable
$ ls labjson.o labjson.so
labjson.o
labjson.so
```

```console runnable
$ nm -D --defined-only labjson.so | grep -c _PG_output_plugin_init
1
```

One exported symbol, which is the only requirement.

## Loading it, and the two refusals

A compiled plugin in the right shape with the right symbol is still refused, and the refusal is about neither of those things.

```console runnable
$ psql -w -p 5985 -d shop -c "select * from pg_create_logical_replication_slot('s_lj','labjson')"
ERROR:  library "labjson" may not be used as an output plugin
HINT:  If it is safe for all REPLICATION users to use this library as an output plugin, add it to "output_plugin_libraries" and reload the server configuration.
```

The hint names the setting, and that is the first of the two gates. The setting is in the file, and changing it is a reload rather than a restart because its context allows one.

```console runnable
$ printf '%s\n' "output_plugin_libraries = 'pgoutput, test_decoding, labjson'" >> p1/postgresql.conf
```

```console runnable
$ psql -w -p 5985 -d shop -tAc "select pg_reload_conf()"
t
```

```console runnable
$ timeout 30 sh -c 'until [ "$(grep -c SIGHUP p1/pg.log)" -ge 1 ]; do sleep 0.2; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -p 5985 -d shop -c "select setting, source from pg_settings where name = 'output_plugin_libraries'"
             setting              |       source       
----------------------------------+--------------------
 pgoutput, test_decoding, labjson | configuration file
(1 row)
```

And the same create again.

```console runnable
$ psql -w -p 5985 -d shop -c "select * from pg_create_logical_replication_slot('s_lj','labjson')"
ERROR:  could not access file "labjson": No such file or directory
```

A different refusal, which is the second gate. The library is allowed now, and the server cannot find it, because the name is not a path and the search path holds one directory. The lab directory goes on the end of it.

```console runnable
$ printf '%s\n' "dynamic_library_path = '\$libdir:/home/learner/lab/op'" >> p1/postgresql.conf
```

```console runnable
$ psql -w -p 5985 -d shop -tAc "select pg_reload_conf()"
t
```

```console runnable
$ timeout 30 sh -c 'until [ "$(grep -c SIGHUP p1/pg.log)" -ge 2 ]; do sleep 0.2; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -p 5985 -d shop -c "select setting, source from pg_settings where name = 'dynamic_library_path'"
           setting            |       source       
------------------------------+--------------------
 $libdir:/home/learner/lab/op | configuration file
(1 row)
```

```console runnable
$ psql -w -p 5985 -d shop -c "select * from pg_create_logical_replication_slot('s_lj','labjson')" | sed -E 's|0/[0-9A-F]{6,}|<a position>|g'
 slot_name |    lsn    
-----------+-----------
 s_lj      | <a position>
(1 row)
```

```console runnable
$ psql -w -p 5985 -d shop -c "select slot_name, plugin, slot_type, database from pg_replication_slots order by slot_name"
 slot_name |    plugin     | slot_type | database 
-----------+---------------+-----------+----------
 s_lj      | labjson       | logical   | shop
 s_td      | test_decoding | logical   | shop
(2 rows)
```

The slot is in the catalog beside the test_decoding one, with the plugin it was created with recorded in it, exactly as the first lesson in this module described. Nothing about the slot knows or cares that this plugin was compiled an hour ago.

## What comes out

```console runnable
$ psql -w -p 5985 -d shop -c "insert into orders values (3, 30.00)" -c "update orders set amount = 31.00 where id = 3" -c "delete from orders where id = 3"
INSERT 0 1
UPDATE 1
DELETE 1
```

```console runnable
$ psql -w -p 5985 -d shop -c "select data from pg_logical_slot_peek_changes('s_lj', null, null)"
                                         data                                          
---------------------------------------------------------------------------------------
 {"begin": 761}
 {"action": "insert", "table": "public.orders", "new": {"id": "3", "amount": "30.00"}}
 {"commit": 761}
 {"begin": 762}
 {"action": "update", "table": "public.orders", "new": {"id": "3", "amount": "31.00"}}
 {"commit": 762}
 {"begin": 763}
 {"action": "delete", "table": "public.orders", "old": {"id": "3", "amount": null}}
 {"commit": 763}
(9 rows)
```

Nine lines, one per message, and the shape is this plugin's rather than anybody else's. The transaction wrappers carry the number. The insert carries every column as a string, because this plugin does not try to work out which types do not need quoting. The update carries only the new row. And the delete carries an id and a null amount, which is the subject of the section after next.

The one option works, and it is used only where the plugin uses it.

```console runnable
$ psql -w -p 5985 -d shop -c "select data from pg_logical_slot_peek_changes('s_lj', null, null, 'include-lsn', 'on')" | sed -E 's|0/[0-9A-F]{6,}|<a position>|g'
                                                   data                                                    
-----------------------------------------------------------------------------------------------------------
 {"begin": 761}
 {"action": "insert", "table": "public.orders", "new": {"id": "3", "amount": "30.00"}, "lsn": "<a position>"}
 {"commit": 761, "lsn": "<a position>"}
 {"begin": 762}
 {"action": "update", "table": "public.orders", "new": {"id": "3", "amount": "31.00"}, "lsn": "<a position>"}
 {"commit": 762, "lsn": "<a position>"}
 {"begin": 763}
 {"action": "delete", "table": "public.orders", "old": {"id": "3", "amount": null}, "lsn": "<a position>"}
 {"commit": 763, "lsn": "<a position>"}
(9 rows)
```

Two ways of getting the option wrong produce two different messages, both from the plugin.

```console runnable
$ psql -w -p 5985 -d shop -c "select data from pg_logical_slot_peek_changes('s_lj', null, null, 'include-lsn', 'yes please')"
ERROR:  could not parse value "yes please" for option "include-lsn"
CONTEXT:  slot "s_lj", output plugin "labjson", in the startup callback
```

```console runnable
$ psql -w -p 5985 -d shop -c "select data from pg_logical_slot_peek_changes('s_lj', null, null, 'nosuch', 'on')"
ERROR:  option "nosuch" is not recognised by labjson
CONTEXT:  slot "s_lj", output plugin "labjson", in the startup callback
```

That is the same shape test_decoding produced for its own unknown option earlier, with different words, because the words are the plugin's. The context line is the server's, and it is identical in both cases.

The plugin said textual at startup, so the textual function is the one that works and the bytea one is not.

```console runnable
$ psql -w -p 5985 -d shop -c "select length(data) from pg_logical_slot_peek_binary_changes('s_lj', null, null)"
 length 
--------
     14
     85
     15
     14
     85
     15
     14
     82
     15
(9 rows)
```

Those are character counts of the same JSON lines read as bytes, not a different encoding. A textual plugin's output can be read through the bytea function, which simply does not convert it. The reverse is what pgoutput refused.

And since a plugin does not know what is reading it, the streaming program from the last lesson reads this slot without being told anything.

```console runnable
$ pg_recvlogical -p 5985 -d shop -S s_lj --start -f - -n --endpos "$(psql -w -p 5985 -d shop -tAc 'select pg_current_wal_lsn()')"
{"begin": 761}
{"action": "insert", "table": "public.orders", "new": {"id": "3", "amount": "30.00"}}
{"commit": 761}
{"begin": 762}
{"action": "update", "table": "public.orders", "new": {"id": "3", "amount": "31.00"}}
{"commit": 762}
{"begin": 763}
{"action": "delete", "table": "public.orders", "old": {"id": "3", "amount": null}}
{"commit": 763}
```

The same nine lines, out of the same slot, through the same plugin, into a file. The program did nothing to produce that shape and could not have.

An option the plugin does not know is refused in the same place it was refused from SQL, which is to say by the plugin, inside the start command.

```console runnable
$ pg_recvlogical -p 5985 -d shop -S s_lj --start -f - -n -o nosuch=on --endpos "$(psql -w -p 5985 -d shop -tAc 'select pg_current_wal_lsn()')"
pg_recvlogical: error: could not send replication command "START_REPLICATION SLOT "s_lj" LOGICAL 0/0 ("nosuch" 'on')": ERROR:  option "nosuch" is not recognised by labjson
CONTEXT:  slot "s_lj", output plugin "labjson", in the startup callback
pg_recvlogical: error: disconnected
```

## The column that was not sent

Both plugins have been reading a table whose replica identity is its primary key, which [[replication]] established is the default and means a delete and an update send the key and nothing else of the old row. What a plugin does with the rest is the plugin's decision, and the two plugins in this lesson decide differently.

```console runnable
$ psql -w -p 5985 -d shop -q -c "select pg_drop_replication_slot('s_td')" > /dev/null
```

```console runnable
$ psql -w -p 5985 -d shop -tAc "select 'created ' || slot_name from pg_create_logical_replication_slot('s_td','test_decoding')"
created s_td
```

```console runnable
$ psql -w -p 5985 -d shop -c "select relname, relreplident::text from pg_class where relname in ('orders','wide') order by relname"
 relname | relreplident 
---------+--------------
 orders  | d
 wide    | d
(2 rows)
```

```console runnable
$ psql -w -p 5985 -d shop -q -c "insert into orders values (4, 40.00)" -c "delete from orders where id = 4"
```

```console runnable
$ psql -w -p 5985 -d shop -c "select data from pg_logical_slot_get_changes('s_lj', null, null)"
                                         data                                          
---------------------------------------------------------------------------------------
 {"begin": 764}
 {"action": "insert", "table": "public.orders", "new": {"id": "4", "amount": "40.00"}}
 {"commit": 764}
 {"begin": 765}
 {"action": "delete", "table": "public.orders", "old": {"id": "4", "amount": null}}
 {"commit": 765}
(6 rows)
```

```console runnable
$ psql -w -p 5985 -d shop -c "select data from pg_logical_slot_get_changes('s_td', null, null)"
                               data                               
------------------------------------------------------------------
 BEGIN 764
 table public.orders: INSERT: id[integer]:4 amount[numeric]:40.00
 COMMIT 764
 BEGIN 765
 table public.orders: DELETE: id[integer]:4
 COMMIT 765
(6 rows)
```

The same delete, through two plugins. Mine printed an id and a null for the amount. test_decoding printed the id and left the amount out altogether. Neither is wrong and neither can be right, because the server did not send the amount. My plugin walked every column of the tuple descriptor and found a null in the slot where the amount would be, so it wrote a null. test_decoding checks whether each column was actually present and skips the ones that were not.

The consequence lands on whoever reads the output. A consumer of my plugin cannot tell a row whose amount was null from a row whose amount was never sent, and a consumer that applies those JSON objects as updates would write nulls over real values. That is a bug in the plugin, and it is the kind of bug this arrangement makes easy, because the server hands over a tuple that is only partly filled in and says so in a way the plugin has to look for.

Changing the table's identity changes what the server sends, and both plugins then have something to print.

```console runnable
$ psql -w -p 5985 -d shop -q -c "alter table orders replica identity full"
```

```console runnable
$ psql -w -p 5985 -d shop -q -c "insert into orders values (5, 50.00)" -c "delete from orders where id = 5"
```

```console runnable
$ psql -w -p 5985 -d shop -c "select data from pg_logical_slot_get_changes('s_lj', null, null)"
                                         data                                          
---------------------------------------------------------------------------------------
 {"begin": 766}
 {"commit": 766}
 {"begin": 767}
 {"action": "insert", "table": "public.orders", "new": {"id": "5", "amount": "50.00"}}
 {"commit": 767}
 {"begin": 768}
 {"action": "delete", "table": "public.orders", "old": {"id": "5", "amount": "50.00"}}
 {"commit": 768}
(8 rows)
```

```console runnable
$ psql -w -p 5985 -d shop -c "select data from pg_logical_slot_get_changes('s_td', null, null)"
                               data                               
------------------------------------------------------------------
 BEGIN 766
 COMMIT 766
 BEGIN 767
 table public.orders: INSERT: id[integer]:5 amount[numeric]:50.00
 COMMIT 767
 BEGIN 768
 table public.orders: DELETE: id[integer]:5 amount[numeric]:50.00
 COMMIT 768
(8 rows)
```

Same plugins, same statements, different identity, and now the old row is there in both, amount and all. Nothing about either plugin changed. The empty transaction in front of each reading is the ALTER itself, which is data definition and has no row in it, exactly as the first lesson in this module described.

## The callback I did not set

My plugin sets six callbacks and test_decoding sets more, and one of the ones mine does not set is the message callback. The second lesson in this module put a message in the log on purpose with a function, so the same function says what a missing callback costs.

```console runnable
$ psql -w -p 5985 -d shop -c "select pg_logical_emit_message(true, 'lab', 'hello')" | sed -E 's|0/[0-9A-F]{6,}|<a position>|g'
 pg_logical_emit_message 
-------------------------
 <a position>
(1 row)
```

```console runnable
$ psql -w -p 5985 -d shop -c "select data from pg_logical_slot_get_changes('s_lj', null, null)"
      data       
-----------------
 {"begin": 769}
 {"commit": 769}
(2 rows)
```

```console runnable
$ psql -w -p 5985 -d shop -c "select data from pg_logical_slot_get_changes('s_td', null, null)"
                            data                            
------------------------------------------------------------
 BEGIN 769
 message: transactional: 1 prefix: lab, sz: 5 content:hello
 COMMIT 769
(3 rows)
```

The message went into the log. The decoder read it. The server offered it to both plugins. test_decoding printed it. Mine produced a transaction with nothing in it, no error, no warning and no mention anywhere that something was dropped.

That is the sharpest thing in the lesson. A plugin that does not implement a callback does not fail; it silently produces output that is missing whatever that callback was for. A consumer reading my output sees an empty transaction and has no way of knowing whether the transaction was empty, or contained a message, or contained a truncate before I wrote that callback, or contained a prepared commit. The only place that information exists is the source of the plugin.

## The column that did not change

The other half of the same problem is a column the server did send, in a manner of speaking, without sending its value. The second lesson in this module measured it through test_decoding. Both plugins face it, and both have to say something.

```console runnable
$ psql -w -p 5985 -d shop -c "insert into wide select 1, 'a', string_agg(md5(i::text), '') from generate_series(1, 200) i"
INSERT 0 1
```

```console runnable
$ psql -w -p 5985 -d shop -c "select length(big), pg_column_size(big) from wide where id = 1"
 length | pg_column_size 
--------+----------------
   6400 |           6400
(1 row)
```

Six thousand four hundred characters of hexadecimal, which does not compress, so it lives out of line in the table's overflow storage rather than in the row.

```console runnable
$ psql -w -p 5985 -d shop -c "select length(data) from pg_logical_slot_get_changes('s_lj', null, null)"
 length 
--------
     14
   6489
     15
(3 rows)
```

The insert carries the whole thing, as it has to. Then an update that does not touch that column.

```console runnable
$ psql -w -p 5985 -d shop -q -c "update wide set small = 'b' where id = 1"
```

```console runnable
$ psql -w -p 5985 -d shop -c "select data from pg_logical_slot_get_changes('s_lj', null, null)"
                                                data                                                
----------------------------------------------------------------------------------------------------
 {"begin": 771}
 {"action": "update", "table": "public.wide", "new": {"id": "1", "small": "b", "big": "unchanged"}}
 {"commit": 771}
(3 rows)
```

Ninety-eight characters for an update to a row holding six thousand four hundred, because the value is not in the log. An update writes a new row version that points at the same out-of-line entry the old one did, so there is nothing to decode. The server marks the column as unchanged and the plugin decides what to write, and mine writes a word.

```console runnable
$ psql -w -p 5985 -d shop -q -c "update wide set small = 'c' where id = 1"
```

```console runnable
$ psql -w -p 5985 -d shop -c "select regexp_replace(data, '[0-9a-f]{40,}', '<6400 hex characters>') from pg_logical_slot_get_changes('s_td', null, null)"
                                       regexp_replace                                       
--------------------------------------------------------------------------------------------
 BEGIN 770
 table public.wide: INSERT: id[integer]:1 small[text]:'a' big[text]:'<6400 hex characters>'
 COMMIT 770
 BEGIN 771
 table public.wide: UPDATE: id[integer]:1 small[text]:'b' big[text]:unchanged-toast-datum
 COMMIT 771
 BEGIN 772
 table public.wide: UPDATE: id[integer]:1 small[text]:'c' big[text]:unchanged-toast-datum
 COMMIT 772
(9 rows)
```

test_decoding writes a different word for the same condition, and that is the whole difference. Both are markers. Neither is a value. A consumer either knows what the marker means or writes nonsense into whatever it is feeding.

An update to the long column itself carries all of it.

```console runnable
$ psql -w -p 5985 -d shop -q -c "update wide set big = big || 'x' where id = 1"
```

```console runnable
$ psql -w -p 5985 -d shop -c "select length(data) from pg_logical_slot_get_changes('s_lj', null, null)"
 length 
--------
     14
     98
     15
     14
   6490
     15
(6 rows)
```

Ninety-eight bytes against six thousand four hundred and ninety. A wide column costs nothing on an update that does not touch it and its whole length on one that does, which is a fact about the log rather than about any plugin, and every plugin in this lesson reports it the same way because every plugin is handed the same tuple.

## A truncate is not a row

```console runnable
$ psql -w -p 5985 -d shop -q -c "truncate wide"
```

```console runnable
$ psql -w -p 5985 -d shop -c "select data from pg_logical_slot_get_changes('s_lj', null, null)"
                data                 
-------------------------------------
 {"begin": 774}
 {"action": "truncate", "tables": 1}
 {"commit": 774}
(3 rows)
```

```console runnable
$ psql -w -p 5985 -d shop -c "select regexp_replace(data, '[0-9a-f]{40,}', '<6400 hex characters>') from pg_logical_slot_get_changes('s_td', null, null)"
                                       regexp_replace                                        
---------------------------------------------------------------------------------------------
 BEGIN 773
 table public.wide: UPDATE: id[integer]:1 small[text]:'c' big[text]:'<6400 hex characters>x'
 COMMIT 773
 BEGIN 774
 table public.wide: TRUNCATE: (no-flags)
 COMMIT 774
(6 rows)
```

A truncate names no row, so the server calls a separate callback with a list of relations. Mine reports how many there were. test_decoding reports the flags the statement was run with and not the table at all, which for its own purposes is enough. A plugin that implements no truncate callback reports nothing, and its consumer would be left holding a full copy of a table that is now empty.

## The same job in MySQL

MySQL has nothing like this. There is no plugin, there is no decoding step, and the shape of the log is decided by the server when the log is written. Three settings decide it, and they are global.

```console runnable
$ mysql learner -e "select @@global.binlog_format, @@global.binlog_row_image, @@global.binlog_row_metadata"
@@global.binlog_format	@@global.binlog_row_image	@@global.binlog_row_metadata
ROW	FULL	MINIMAL
```

Rows rather than statements, the full row rather than part of it, and the smallest amount of metadata. That is the shape every consumer of this server gets, whether there is a consumer or not.

```console runnable
$ mysql learner -e "create table op_row(id int primary key, small varchar(10), big text); show tables like 'op_row';"
Tables_in_learner (op_row)
op_row
```

```console runnable
$ mysql learner -e "create user labrepl@'127.0.0.1' identified by 'labpass'; grant replication slave on *.* to labrepl@'127.0.0.1'; show grants for labrepl@'127.0.0.1';"
Grants for labrepl@127.0.0.1
GRANT REPLICATION SLAVE ON *.* TO `labrepl`@`127.0.0.1`
```

```console runnable
$ mysql learner -e "insert into op_row values (1, 'a', 'short'); update op_row set small = 'b' where id = 1; delete from op_row where id = 1;"
```

```console runnable
$ MYSQL_PWD=labpass mysqlbinlog -R --get-server-public-key -h 127.0.0.1 -u labrepl --verbose "$(mysql learner -NB -e 'show binary log status' | cut -f1)" | grep '^###' | tail -17
###   @1=1
###   @2='a'
###   @3='short'
### UPDATE `learner`.`op_row`
### WHERE
###   @1=1
###   @2='a'
###   @3='short'
### SET
###   @1=1
###   @2='b'
###   @3='short'
### DELETE FROM `learner`.`op_row`
### WHERE
###   @1=1
###   @2='b'
###   @3='short'
```

Every row change carries every column, before and after, and the columns have no names. They are numbered in table order, because the names are in a separate table-map event and the metadata setting says to put as little in it as possible. The verbose rendering is the client program's work rather than the server's, which is the first of three things that program does to bytes that are already fixed.

The equivalent of a plugin decision here is a server setting, and it can be changed for one session.

```console runnable
$ mysql learner -e "set session binlog_row_image = 'minimal'; insert into op_row values (2, 'c', 'long enough'); update op_row set small = 'd' where id = 2; delete from op_row where id = 2;"
```

```console runnable
$ MYSQL_PWD=labpass mysqlbinlog -R --get-server-public-key -h 127.0.0.1 -u labrepl --verbose "$(mysql learner -NB -e 'show binary log status' | cut -f1)" | grep '^###' | tail -10
###   @2='c'
###   @3='long enough'
### UPDATE `learner`.`op_row`
### WHERE
###   @1=2
### SET
###   @2='d'
### DELETE FROM `learner`.`op_row`
### WHERE
###   @1=2
```

The insert now carries only the columns it had to, the update carries the key in its before image and only the changed column in its after image, and the delete carries only the key. This is the MySQL answer to the question my plugin got wrong, and it is the same answer with the responsibility in a different place. A consumer reading a minimal row image sees exactly the columns that were sent and nothing standing in for the ones that were not, because the format has no placeholder. The cost is that the consumer has to be able to find the row by its key, which is why minimal is not the default.

What the client can change is the rendering, and only the rendering.

```console runnable
$ MYSQL_PWD=labpass mysqlbinlog -R --get-server-public-key -h 127.0.0.1 -u labrepl "$(mysql learner -NB -e 'show binary log status' | cut -f1)" | grep -c '^BINLOG' | awk '{print ($1 > 0) ? "more than none" : "none"}'
more than none
```

```console runnable
$ MYSQL_PWD=labpass mysqlbinlog -R --get-server-public-key -h 127.0.0.1 -u labrepl --base64-output=DECODE-ROWS "$(mysql learner -NB -e 'show binary log status' | cut -f1)" | grep -c '^BINLOG'
0
```

```console runnable
$ MYSQL_PWD=labpass mysqlbinlog -R --get-server-public-key -h 127.0.0.1 -u labrepl --print-table-metadata "$(mysql learner -NB -e 'show binary log status' | cut -f1)" | sed -n '/^# Columns(INT NOT NULL/,/)$/p' | tail -3
# Columns(INT NOT NULL,
#         VARCHAR(10) CHARSET utf8mb4 COLLATE utf8mb4_0900_ai_ci,
#         TEXT CHARSET utf8mb4 COLLATE utf8mb4_0900_ai_ci)
```

The first shows that the bytes are in the log in their encoded form. The second asks the program to leave them out and print only its own decoding of them, which is what makes the output above readable. The third asks it to print the column metadata, and what comes back is types and character sets, with no column names anywhere, because the metadata setting the server was started with did not record them. No client option recovers a name the server never wrote. That is the trade stated exactly. Postgres decides the shape at read time, so a new consumer with a new plugin reads the same log differently. MySQL decides it at write time, so a new consumer reads what the server already wrote and the only way to change it is to change the server and wait for new log.

## And in SQLite

SQLite has no log a consumer reads and no plugin, and it does have two formats for the same changes, chosen by the caller at the moment of writing them out. The third lesson in this module used the recorder; this is the same recorder asked for its output twice.

```console runnable
$ cd lite
```

```console runnable
$ sqlite3 app.db ".mode line" "select * from t where id = 1"
   id = 1
    a = one
    b = uno
```

```console runnable
$ sqlite3 app.db ".session open main s1" ".session s1 attach t" "update t set a = 'ONE' where id = 1" "delete from t where id = 2" "insert into t values (3, 'three', 'tres')" ".session s1 changeset cs.bin" ".session s1 patchset ps.bin" ".session s1 close"
```

```console runnable
$ wc -c cs.bin ps.bin
 76 cs.bin
 59 ps.bin
135 total
```

Seventy-six bytes against fifty-nine for the same three statements, and the difference is visible in the bytes themselves.

```console runnable
$ od -c cs.bin
0000000   T 003 001  \0  \0   t  \0 027  \0 001  \0  \0  \0  \0  \0  \0
0000020  \0 001 003 003   o   n   e  \0  \0 003 003   O   N   E  \0  \t
0000040  \0 001  \0  \0  \0  \0  \0  \0  \0 002 003 003   t   w   o 003
0000060 003   d   o   s 022  \0 001  \0  \0  \0  \0  \0  \0  \0 003 003
0000100 005   t   h   r   e   e 003 004   t   r   e   s
0000114
```

The first byte names the format. After it come the column count and three bytes saying which column is the key, then the table name. Then one record per change, each starting with its operation byte, twenty-three for an update, nine for a delete and eighteen for an insert. The update carries both the old value and the new one, which is why the word appears twice in two cases. The delete carries the whole old row.

```console runnable
$ od -c ps.bin
0000000   P 003 001  \0  \0   t  \0 027  \0 001  \0  \0  \0  \0  \0  \0
0000020  \0 001 003 003   O   N   E  \0  \t  \0 001  \0  \0  \0  \0  \0
0000040  \0  \0 002 022  \0 001  \0  \0  \0  \0  \0  \0  \0 003 003 005
0000060   t   h   r   e   e 003 004   t   r   e   s
0000073
```

Same three changes, same order, and a different first byte. The update carries the key and the new value and nothing else. The delete carries the key and nothing else. The insert is byte for byte the same, because an insert has no old row either way.

That is the same decision the two Postgres plugins made about the delete earlier in this lesson, and the same decision MySQL's row image setting makes, offered as a choice to the caller at the moment the bytes are written. A changeset can be undone and can detect a conflict against a row that has changed underneath it, because it knows what the row used to be. A patchset can only be applied. The library takes no position on which you want.

```console runnable
$ cd /home/learner/lab/op
```

```console runnable
$ psql -w -p 5985 -d shop -c "select slot_name, plugin, active from pg_replication_slots order by slot_name"
 slot_name |    plugin     | active 
-----------+---------------+--------
 s_lj      | labjson       | f
 s_td      | test_decoding | f
(2 rows)
```

Two slots on one cluster, two plugins, one log, and neither slot has any idea what the other one is reading.

## What to remember

An output plugin is a shared library that exports one function, `_PG_output_plugin_init`, which fills in a struct of callbacks; that single exported symbol is the whole of what makes a library a plugin.

Since PostgreSQL 18 a library may be used as a plugin only if it is named in `output_plugin_libraries`, and the server finds it only if its directory is on `dynamic_library_path`; the two produce different refusals, one naming the setting in a hint and one saying the file could not be accessed.

The plugin decides at startup whether its output is textual or binary, which is what decides whether the text reading function or the bytea one will accept the slot; test_decoding can be talked into either and pgoutput is always binary.

The plugin owns its option list, so an unknown option is the plugin's error with a context line naming the slot and the plugin and the callback, and two plugins reject the same mistake in different words.

A callback the plugin does not implement costs nothing at the time and loses whatever it was for silently, which is why an emitted message vanished through one plugin and printed through another with no error anywhere.

Under the default replica identity an update and a delete hand the plugin a tuple that is only partly filled in, and what a consumer sees for the missing columns is the plugin's decision; one plugin wrote nulls and the other left them out.

An out-of-line value that was not changed is not in the log at all, so both plugins write a marker rather than a value, and an update to a wide column costs ninety-eight bytes when it does not touch it and the whole length when it does.

The same records read through test_decoding, pgoutput and a plugin compiled in the lab produce text for a person, a wire protocol that names each relation once, and JSON, which is the proof that the shape of a logical stream is not the server's decision.

MySQL settles the same questions with global settings at write time, so a client program can only re-render what is already there and cannot recover a column name the server never recorded, while SQLite offers the same choice as two output formats to whoever writes the changes out.

```quiz
id: op-q1
question: What makes a shared library usable as an output plugin
options:
  - text: It exports a function named _PG_output_plugin_init that fills in a struct of callbacks
    correct: true
    explain: The server loads the library, looks up that one symbol, and calls it so the plugin can set its callbacks. test_decoding also exports _PG_init because it is a loadable module in the ordinary sense, and pgoutput exports only the plugin symbol. A library without that symbol, such as pg_stat_statements, is not a plugin.
  - text: It is installed in the server's library directory
    why: Every extension in the lesson lives in that directory, including pg_stat_statements, which is not a plugin. The directory is where the server looks for a library named without a path; it says nothing about what the library is.
  - text: It is named in output_plugin_libraries
    why: That setting decides whether an otherwise valid plugin is allowed to be used. A library named there without the exported symbol still fails, and the symbol is what makes it a plugin.
  - text: It declares PG_MODULE_MAGIC
    why: Every loadable module built against the server declares that, including ones that are not plugins. It establishes that the library matches this server version, nothing more.
```

```quiz
id: op-q2
question: A slot was created with pgoutput and the text reading function refused it. What decided that
options:
  - text: The plugin told the server at startup that its output is binary
    correct: true
    explain: The output type is set inside the startup callback, in the options struct the server passes in, every time a decoding session begins. pgoutput always says binary. test_decoding says textual unless its force-binary option is given, in which case the same function refuses it in the same words.
  - text: The slot records the output type when it is created
    why: The slot records only the plugin name, the database and the positions. Nothing about the output type is stored, which is why the same test_decoding slot can be read either way depending on the options passed to the reading function.
  - text: The reading function infers it from the plugin's name
    why: The server has no table of which plugin produces what. It asks the plugin, by calling its startup callback, and the plugin answers.
  - text: pgoutput is only readable over the replication protocol
    why: The bytea reading function reads a pgoutput slot from SQL perfectly well once it is given the protocol version option. The refusal is about textual against binary, not about SQL against streaming.
```

```quiz
id: op-q3
question: A plugin compiled in the lab was refused with a message saying the library may not be used as an output plugin, and the hint named a setting. What is the next refusal after that setting is fixed
options:
  - text: The server cannot access the file, because the library's directory is not on dynamic_library_path
    correct: true
    explain: The two gates are separate and produce separate messages. The allowlist decides whether a library may be a plugin; the path decides whether the server can find it when the name is not a path. Fixing the first leaves the second, and the second says the file could not be accessed.
  - text: The plugin is refused because it is not signed
    why: The server has no notion of a signed library. Nothing in either refusal is about trust in that sense.
  - text: The slot is created but produces no output
    why: Both gates are checked when the slot is created, before any decoding happens. A slot that is created at all has a library that was found and allowed.
  - text: The server has to be restarted for the new library
    why: Both settings have a context that allows a reload, and the lesson changes each of them with one. A new library in a directory already on the path needs nothing at all.
```

```quiz
id: op-q4
question: A reading function is given an option the plugin does not know. Where does the error come from
options:
  - text: From the plugin, with a context line naming the slot, the plugin and the callback it happened in
    correct: true
    explain: Options are a variadic text array, so the parser accepts anything. The plugin walks the list in its startup callback and raises the error itself, which is why test_decoding and the lab plugin word the same mistake differently. The context line is the server's and is identical in both cases.
  - text: From the parser, as a syntax error
    why: The option list is an array of text values. Nothing in the statement is wrong, so the parser has nothing to object to, and the error arrives from inside the decoding session.
  - text: From the slot, which records the options it was created with
    why: A slot records its plugin, not its options. Options are passed afresh on every read, which is how the same slot can be read with include-xids on and then off.
  - text: Nowhere, because unknown options are ignored
    why: Both plugins in the lesson raise an error. Ignoring an unknown option would make a misspelled option name silently change nothing, and neither plugin chooses that.
```

```quiz
id: op-q5
question: A message was put into the log with pg_logical_emit_message and read through two plugins. One printed it and the other produced a transaction with nothing in it and no error. Why
options:
  - text: The second plugin implements no message callback, so the server had nothing to call and the message was dropped silently
    correct: true
    explain: A callback the plugin leaves unset costs nothing and loses exactly what it was for, with no warning anywhere. The consumer sees an empty transaction and cannot tell it from a transaction that was genuinely empty. The only record of what a plugin drops is its source.
  - text: The message was not transactional and the second plugin had not flushed the log
    why: That is a real trap with the non-transactional form, and this message was emitted transactionally and arrived inside its own transaction for the plugin that printed it. Both plugins were offered the same message at the same moment.
  - text: Messages are only delivered to the plugin named when the message was emitted
    why: A message carries a prefix so consumers can tell their own from other people's, but every consumer of the database sees every message. Nothing about the emit names a plugin.
  - text: The second plugin's slot was created after the message was emitted
    why: Both slots existed before the emit and both read the same range. The slot position is the same question for both plugins and is not what differs here.
```

```quiz
id: op-q6
question: A table has the default replica identity. One plugin printed a null amount on a delete and the other printed only the id. Which is correct
options:
  - text: Neither, because the server did not send the amount; what a consumer sees for the missing columns is the plugin's decision
    correct: true
    explain: The default identity sends the key and nothing else of the old row, so the plugin is handed a tuple only partly filled in. Walking every column of the descriptor finds a null where the amount would be; checking whether each column was present skips it. A consumer of the first plugin cannot tell a null value from a value that was never sent, which is a real bug and an easy one to write.
  - text: The one that printed the null, because the column was null in the log
    why: The column was not in the log in any form. The null is an artefact of reading a tuple the server left incomplete, which is exactly the confusion the other plugin avoids.
  - text: The one that printed only the id, because a delete never carries other columns
    why: A delete carries whatever the replica identity says it carries. With the whole row as the identity both plugins printed every column of the old row, which the lesson measures immediately afterwards.
  - text: Both, because the amount is recoverable from the current row
    why: The row has been deleted, so there is nothing to read. Even for an update, reading the current row is a separate query against a database that has moved on, not something the output contains.
```

```quiz
id: op-q7
question: A row holds six thousand four hundred characters out of line. An update to a short column beside it produced ninety-eight bytes of output and an update to the long column itself produced six thousand four hundred and ninety. Why
options:
  - text: An update that does not touch the long column writes a row version pointing at the same out-of-line entry, so its value is not in the log and the plugin writes a marker
    correct: true
    explain: There is genuinely nothing to decode, which is why both plugins write a marker rather than a value, in different words. An update to the long column writes a new out-of-line value, so the whole length is in the log. The cost of a wide column is paid only by statements that change it.
  - text: The output is compressed when the column is unchanged
    why: Nothing in logical decoding compresses output. The ninety-eight bytes are the whole JSON object with a word where the value would be, which is visible in the line above it.
  - text: The plugin truncates long values by default
    why: The insert of the same row carried all six thousand four hundred characters, and so did the update to that column. Neither plugin truncates anything.
  - text: The long value is sent once and referred to afterwards
    why: There is no such reference in either plugin's output. pgoutput sends a relation once and refers to it by number, which is a different mechanism and is about the table rather than a value.
```

```quiz
id: op-q8
question: What does asking mysqlbinlog to print table metadata recover
options:
  - text: The column types and character sets, and no column names, because the server was started with the smallest metadata setting
    correct: true
    explain: The shape of a MySQL log is decided when it is written. The metadata setting was minimal, so names were never recorded, and no client option can recover something the server did not write. The client's three renderings differ only in how they present bytes that are already fixed.
  - text: The column names, which the client reads from the table
    why: The program is reading a log file over a replication connection and does not query the table. What it prints is what the table-map event holds.
  - text: Nothing, because metadata is only sent to real replicas
    why: The option prints a block of types and character sets, which is in the log for every consumer. What is absent is the names.
  - text: The decoded rows, in place of the encoded ones
    why: That is what asking the program to decode rows does, and it is a separate option. Printing metadata adds the table-map detail and changes nothing about the rows.
```

```quiz
id: op-q9
question: A changeset for three statements was seventy-six bytes and a patchset for the same three was fifty-nine. What is in the changeset that is not in the patchset
options:
  - text: The old values, so an update carries what the row used to be and a delete carries the whole old row
    correct: true
    explain: The patchset's update carries the key and the new value, and its delete carries only the key. The insert is identical either way because an insert has no old row. Having the old values is what lets a changeset be undone and lets it detect that a row has changed underneath it; a patchset can only be applied.
  - text: The table name and the column count, which a patchset leaves out
    why: Both begin with the format byte, the column count, the bytes saying which column is the key, and the table name. That header is the same size in both.
  - text: A checksum over the changes
    why: Neither format carries one. The whole seventy-six bytes are the header and three records, which is readable in the dump.
  - text: The statements that produced the changes
    why: Neither format holds any SQL. They hold row changes recorded by the session extension, which is why the net effect of the statements is what ends up in the file.
```

```task
id: op-build
title: A plugin of your own, built and loaded
folder: /home/learner/lab/op-build
timeout: 300
setup: |
  d=/home/learner/lab/op-build
  mkdir -p "$d"
  rm -f "$d"/*.txt
  @include shared/labjson.sh
goal: |
  The folder already holds labjson.c and a Makefile. Build the plugin, build a cluster on port 5995 at the logical log level with a database called shop and a table orders with an int id and a numeric amount of two decimal places, and get a slot created with the plugin. Write four files:

  1. `symbol.txt` -- one number, how many symbols named _PG_output_plugin_init the built library exports
  2. `refusals.txt` -- the first line of each of the two refusals the server gives before the plugin may be used, in the order they happen, two lines in all
  3. `slot.txt` -- one line with three words, the slot's plugin, its type and the database it belongs to
  4. `changes.txt` -- the three row-change lines the plugin produces for an insert, an update and a delete on one row, with the transaction wrappers left out
hints:
  - 'A module built with PGXS needs nothing but make, and the exported symbols of the library it leaves behind are what nm reports with --defined-only.'
  - 'The first refusal names a setting in its hint and the second one names the file. Both are checked when the slot is created, and each is fixed by appending one line to postgresql.conf and reloading.'
  - 'The library name in the second setting is not a path, so the directory holding it has to be added to the search path, with the server own directory kept in front of it.'
  - 'The wrappers carry a transaction number that changes every run, so keep only the lines that have an action in them.'
solution: |
  cd /home/learner/lab/op-build
  rm -f symbol.txt refusals.txt slot.txt changes.txt p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  make > /dev/null
  nm -D --defined-only labjson.so | grep -c _PG_output_plugin_init > symbol.txt
  initdb -D p -U learner --locale=C --encoding=UTF8 > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "wal_level = logical" "port = 5995" "unix_socket_directories = '/home/learner/lab/op-build'" >> p/postgresql.conf
  pg_ctl -D p -l p.log start
  export PGHOST=/home/learner/lab/op-build
  timeout 90 sh -c 'until psql -w -p 5995 -d postgres -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -q -p 5995 -d postgres -c "create database shop"
  psql -w -q -p 5995 -d shop -c "create table orders (id int primary key, amount numeric(10,2))"
  psql -w -p 5995 -d shop -c "select * from pg_create_logical_replication_slot('feed','labjson')" 2>&1 | grep '^ERROR' > refusals.txt
  printf '%s\n' "output_plugin_libraries = 'pgoutput, test_decoding, labjson'" >> p/postgresql.conf
  psql -w -p 5995 -d shop -tAc "select pg_reload_conf()" > /dev/null
  timeout 30 sh -c 'until [ "$(grep -c SIGHUP p.log)" -ge 1 ]; do sleep 0.2; done'
  psql -w -p 5995 -d shop -c "select * from pg_create_logical_replication_slot('feed','labjson')" 2>&1 | grep '^ERROR' >> refusals.txt
  printf '%s\n' "dynamic_library_path = '\$libdir:/home/learner/lab/op-build'" >> p/postgresql.conf
  psql -w -p 5995 -d shop -tAc "select pg_reload_conf()" > /dev/null
  timeout 30 sh -c 'until [ "$(grep -c SIGHUP p.log)" -ge 2 ]; do sleep 0.2; done'
  psql -w -p 5995 -d shop -tAc "select slot_name from pg_create_logical_replication_slot('feed','labjson')" > /dev/null
  psql -w -A -t -p 5995 -d shop -c "select plugin || ' ' || slot_type || ' ' || database from pg_replication_slots where slot_name = 'feed'" > slot.txt
  psql -w -q -p 5995 -d shop -c "insert into orders values (1, 10.00)" -c "update orders set amount = 11.00 where id = 1" -c "delete from orders where id = 1"
  psql -w -A -t -p 5995 -d shop -c "select data from pg_logical_slot_get_changes('feed', null, null)" | grep action > changes.txt
  pg_ctl -D p -m fast stop > /dev/null
checks:
  - name: "the one symbol that makes it a plugin"
    run: cd /home/learner/lab/op-build && test -s symbol.txt && cat symbol.txt
    expect: |
      1
  - name: "the two refusals, in order"
    run: cd /home/learner/lab/op-build && test -s refusals.txt && cat refusals.txt
    expect: |
      ERROR:  library "labjson" may not be used as an output plugin
      ERROR:  could not access file "labjson": No such file or directory
  - name: "the slot, and the plugin it recorded"
    run: cd /home/learner/lab/op-build && test -s slot.txt && cat slot.txt
    expect: |
      labjson logical shop
  - name: "three statements, three lines of JSON"
    run: cd /home/learner/lab/op-build && test -s changes.txt && cat changes.txt
    expect: |
      {"action": "insert", "table": "public.orders", "new": {"id": "1", "amount": "10.00"}}
      {"action": "update", "table": "public.orders", "new": {"id": "1", "amount": "11.00"}}
      {"action": "delete", "table": "public.orders", "old": {"id": "1", "amount": null}}
```

```task
id: op-shapes
title: One log, three shapes
folder: /home/learner/lab/op-shapes
timeout: 300
setup: |
  d=/home/learner/lab/op-shapes
  mkdir -p "$d"
  rm -f "$d"/*.txt
  @include shared/labjson.sh
goal: |
  Build the plugin and a cluster on port 5996 at the logical log level, with a database called shop, a table orders with an int id and a numeric amount of two decimal places, and a publication for all tables called p. Create three slots on that database, one with each of labjson, test_decoding and pgoutput, then insert one row and update it, and read the same two changes out of all three. Write four files:

  1. `labjson.txt` -- the two row-change lines labjson produced, with the transaction wrappers left out
  2. `testdec.txt` -- the two row-change lines test_decoding produced, with the wrappers left out
  3. `tags.txt` -- one line, the first byte of every pgoutput message as a character, in order, separated by single spaces
  4. `refused.txt` -- the one line the server says when the textual reading function is given the pgoutput slot
hints:
  - 'Three slots on one database read the same records independently, so the order you read them in does not matter.'
  - 'pgoutput is refused by the textual function whatever options it is given, and it refuses the bytea function too unless it is told a protocol version and a publication name.'
  - 'The first byte of a pgoutput message is a letter, and get_byte with chr turns it into one.'
  - 'Joining the tag lines into one with spaces is what paste does with -s and a single space as the separator.'
solution: |
  cd /home/learner/lab/op-shapes
  rm -f labjson.txt testdec.txt tags.txt refused.txt p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  make > /dev/null
  initdb -D p -U learner --locale=C --encoding=UTF8 > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "wal_level = logical" "port = 5996" "unix_socket_directories = '/home/learner/lab/op-shapes'" >> p/postgresql.conf
  printf '%s\n' "output_plugin_libraries = 'pgoutput, test_decoding, labjson'" "dynamic_library_path = '\$libdir:/home/learner/lab/op-shapes'" >> p/postgresql.conf
  pg_ctl -D p -l p.log start
  export PGHOST=/home/learner/lab/op-shapes
  timeout 90 sh -c 'until psql -w -p 5996 -d postgres -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -q -p 5996 -d postgres -c "create database shop"
  psql -w -q -p 5996 -d shop -c "create table orders (id int primary key, amount numeric(10,2))" -c "create publication p for all tables"
  psql -w -p 5996 -d shop -tAc "select slot_name from pg_create_logical_replication_slot('s_lj','labjson')" > /dev/null
  psql -w -p 5996 -d shop -tAc "select slot_name from pg_create_logical_replication_slot('s_td','test_decoding')" > /dev/null
  psql -w -p 5996 -d shop -tAc "select slot_name from pg_create_logical_replication_slot('s_pg','pgoutput')" > /dev/null
  psql -w -q -p 5996 -d shop -c "insert into orders values (1, 10.00)" -c "update orders set amount = 11.00 where id = 1"
  psql -w -A -t -p 5996 -d shop -c "select data from pg_logical_slot_get_changes('s_lj', null, null)" | grep action > labjson.txt
  psql -w -A -t -p 5996 -d shop -c "select data from pg_logical_slot_get_changes('s_td', null, null)" | grep table > testdec.txt
  psql -w -A -t -p 5996 -d shop -c "select chr(get_byte(data, 0)) from pg_logical_slot_peek_binary_changes('s_pg', null, null, 'proto_version', '4', 'publication_names', 'p')" | paste -sd' ' - > tags.txt
  psql -w -p 5996 -d shop -c "select data from pg_logical_slot_peek_changes('s_pg', null, null, 'proto_version', '4', 'publication_names', 'p')" 2>&1 | grep '^ERROR' > refused.txt
  pg_ctl -D p -m fast stop > /dev/null
checks:
  - name: "what the lab plugin made of them"
    run: cd /home/learner/lab/op-shapes && test -s labjson.txt && cat labjson.txt
    expect: |
      {"action": "insert", "table": "public.orders", "new": {"id": "1", "amount": "10.00"}}
      {"action": "update", "table": "public.orders", "new": {"id": "1", "amount": "11.00"}}
  - name: "and test_decoding, from the same records"
    run: cd /home/learner/lab/op-shapes && test -s testdec.txt && cat testdec.txt
    expect: |
      table public.orders: INSERT: id[integer]:1 amount[numeric]:10.00
      table public.orders: UPDATE: id[integer]:1 amount[numeric]:11.00
  - name: "seven messages, and the relation named once"
    run: cd /home/learner/lab/op-shapes && test -s tags.txt && cat tags.txt
    expect: |
      B R I C B U C
  - name: "binary output, textual function"
    run: cd /home/learner/lab/op-shapes && test -s refused.txt && cat refused.txt
    expect: |
      ERROR:  logical decoding output plugin "pgoutput" produces binary output, but function "pg_logical_slot_peek_changes(name,pg_lsn,integer,text[])" expects textual data
```

```task
id: op-missing
title: What the plugin left out
folder: /home/learner/lab/op-missing
timeout: 300
setup: |
  d=/home/learner/lab/op-missing
  mkdir -p "$d"
  rm -f "$d"/*.txt
  @include shared/labjson.sh
goal: |
  Build the plugin and a cluster on port 5997 at the logical log level, with a database called shop, a table orders with an int id and a numeric amount of two decimal places, and a table wide with an int id, a short text column and a long one. Create two slots on it, one with labjson and one with test_decoding, and measure the three things the lab plugin says nothing useful about. Write four files:

  1. `message.txt` -- one line with two numbers separated by a space, how many rows labjson returned for the transaction holding an emitted message and how many test_decoding returned for the same transaction
  2. `default.txt` -- the one line labjson produced for a delete while the table had its default replica identity
  3. `full.txt` -- the one line labjson produced for a delete once the whole row was the table's replica identity
  4. `toast.txt` -- the one line labjson produced for an update to the short column of a row whose long column holds six thousand four hundred characters of hexadecimal
hints:
  - 'An emitted message reaches both plugins. The lab plugin sets no message callback, so count its rows rather than looking for the message in them.'
  - 'Both slots have to be read empty before the message is emitted, or the count will include changes from earlier in the solution.'
  - 'A value that compresses well stays in the row, so build the long column out of md5 over a series rather than out of one repeated character.'
  - 'Keep only the lines that have an action in them, since the wrappers carry a transaction number that changes every run.'
solution: |
  cd /home/learner/lab/op-missing
  rm -f message.txt default.txt full.txt toast.txt p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  make > /dev/null
  initdb -D p -U learner --locale=C --encoding=UTF8 > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "wal_level = logical" "port = 5997" "unix_socket_directories = '/home/learner/lab/op-missing'" >> p/postgresql.conf
  printf '%s\n' "output_plugin_libraries = 'pgoutput, test_decoding, labjson'" "dynamic_library_path = '\$libdir:/home/learner/lab/op-missing'" >> p/postgresql.conf
  pg_ctl -D p -l p.log start
  export PGHOST=/home/learner/lab/op-missing
  timeout 90 sh -c 'until psql -w -p 5997 -d postgres -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -q -p 5997 -d postgres -c "create database shop"
  psql -w -q -p 5997 -d shop -c "create table orders (id int primary key, amount numeric(10,2))" -c "create table wide (id int primary key, small text, big text)"
  psql -w -p 5997 -d shop -tAc "select slot_name from pg_create_logical_replication_slot('s_lj','labjson')" > /dev/null
  psql -w -p 5997 -d shop -tAc "select slot_name from pg_create_logical_replication_slot('s_td','test_decoding')" > /dev/null
  psql -w -q -p 5997 -d shop -c "insert into orders values (1, 10.00)" -c "delete from orders where id = 1"
  psql -w -A -t -p 5997 -d shop -c "select data from pg_logical_slot_get_changes('s_lj', null, null)" | grep delete > default.txt
  psql -w -p 5997 -d shop -tAc "select count(*) from pg_logical_slot_get_changes('s_td', null, null)" > /dev/null
  psql -w -q -p 5997 -d shop -c "alter table orders replica identity full"
  psql -w -q -p 5997 -d shop -c "insert into orders values (2, 20.00)" -c "delete from orders where id = 2"
  psql -w -A -t -p 5997 -d shop -c "select data from pg_logical_slot_get_changes('s_lj', null, null)" | grep delete > full.txt
  psql -w -p 5997 -d shop -tAc "select count(*) from pg_logical_slot_get_changes('s_td', null, null)" > /dev/null
  psql -w -p 5997 -d shop -tAc "select pg_logical_emit_message(true, 'lab', 'hello')" > /dev/null
  A=$(psql -w -p 5997 -d shop -tAc "select count(*) from pg_logical_slot_get_changes('s_lj', null, null)")
  B=$(psql -w -p 5997 -d shop -tAc "select count(*) from pg_logical_slot_get_changes('s_td', null, null)")
  printf '%s %s\n' "$A" "$B" > message.txt
  psql -w -q -p 5997 -d shop -c "insert into wide select 1, 'a', string_agg(md5(i::text), '') from generate_series(1, 200) i"
  psql -w -p 5997 -d shop -tAc "select count(*) from pg_logical_slot_get_changes('s_lj', null, null)" > /dev/null
  psql -w -q -p 5997 -d shop -c "update wide set small = 'b' where id = 1"
  psql -w -A -t -p 5997 -d shop -c "select data from pg_logical_slot_get_changes('s_lj', null, null)" | grep action > toast.txt
  pg_ctl -D p -m fast stop > /dev/null
checks:
  - name: "the message one plugin never saw"
    run: cd /home/learner/lab/op-missing && test -s message.txt && cat message.txt
    expect: |
      2 3
  - name: "the column that was not sent"
    run: cd /home/learner/lab/op-missing && test -s default.txt && cat default.txt
    expect: |
      {"action": "delete", "table": "public.orders", "old": {"id": "1", "amount": null}}
  - name: "and with the whole row as the identity"
    run: cd /home/learner/lab/op-missing && test -s full.txt && cat full.txt
    expect: |
      {"action": "delete", "table": "public.orders", "old": {"id": "2", "amount": "20.00"}}
  - name: "the column that did not change"
    run: cd /home/learner/lab/op-missing && test -s toast.txt && cat toast.txt
    expect: |
      {"action": "update", "table": "public.wide", "new": {"id": "1", "small": "b", "big": "unchanged"}}
```
