---
id: a-language-handler
title: "A language handler"
summary: "Write the three C functions a procedural language is made of, register them with CREATE LANGUAGE, and see what the server hands a handler on every call."
minutes: 50
objectives:
  - "Say what the server gives a call handler and what the handler has to do with it."
  - "Write a call handler, an inline handler and a validator, and register them as a language."
  - "Convert a handler's result into the function's declared return type, and say what strictness decides before the handler runs."
  - "Name what a language row records, what depends on it, and what the other two engines do instead."
---

A procedural language in PostgreSQL is not a feature of the server. It is three C functions and a row in a table. The row says which function to call when somebody calls a function written in that language, which to call for a block of code with no function, and which to call when a function is created. Everything else about the language, including what its source text means, is the handler's business.

That is the whole interface, and it is worth writing one once. The module on [[other-procedural-languages]] used the languages other people have written and asked who may create a function in each; this lesson is the same machinery from underneath, where the question is what the server hands you and what you owe it back. The lab is one module of about two hundred lines with a call handler, an inline handler and a validator in it, built against the server headers and installed into the course cluster, beside the course MySQL server and a SQLite file for the last two sections. No cluster of our own is needed this time, because everything this lesson has to say arrives at the client.

```console runnable
$ cd /home/learner/lab/lh
```

```console runnable
$ Q="psql -w -X -d learner"
```

## The three functions a language is

```console runnable
$ $Q -c "select lanname, lanplcallfoid::regprocedure as handler, laninline::regprocedure as inline, lanvalidator::regprocedure as validator from pg_language order by oid"
 lanname  |        handler         |              inline              |          validator           
----------+------------------------+----------------------------------+------------------------------
 internal | -                      | -                                | fmgr_internal_validator(oid)
 c        | -                      | -                                | fmgr_c_validator(oid)
 sql      | -                      | -                                | fmgr_sql_validator(oid)
 plpgsql  | plpgsql_call_handler() | plpgsql_inline_handler(internal) | plpgsql_validator(oid)
(4 rows)
```

Four languages, and the first three have nothing but a validator. That is the shape of the division: `internal` is a function that is already compiled into the server, `c` is a function in a shared library, and `sql` is a body the server itself understands, so none of the three needs anybody's help to run a function. They keep a validator because somebody still has to check, at creation time, that the name exists or the body parses.

The fourth row is a procedural language, and its three functions are ordinary functions in a library.

```console runnable
$ $Q -c "select proname, prosrc, probin, prorettype::regtype from pg_proc where oid = (select lanplcallfoid from pg_language where lanname = 'plpgsql')"
       proname        |        prosrc        |     probin      |    prorettype    
----------------------+----------------------+-----------------+------------------
 plpgsql_call_handler | plpgsql_call_handler | $libdir/plpgsql | language_handler
(1 row)
```

The handler is a C function whose source name is the symbol, whose library is the one PL/pgSQL ships in, and whose return type is `language_handler`. That type exists for exactly this: it is a pseudo-type nothing can store and nothing can return except a function the server is willing to treat as a handler. When somebody calls a PL/pgSQL function, the server calls that symbol in that library, and the body of the function the user wrote is not something the server has looked at.

## What the handler is handed

The body goes into the catalogue as text, and what the text means is the language's affair. Two functions in two languages show it.

```console runnable
$ $Q -c 'create function sqlf(int) returns int language sql as $q$select $1 + 1$q$'
CREATE FUNCTION
```

```console runnable
$ $Q -c 'create function plf(int) returns int language plpgsql as $q$begin return $1 + 1; end$q$'
CREATE FUNCTION
```

```console runnable
$ $Q -c "select p.proname, l.lanname, p.prosrc, p.probin from pg_proc p join pg_language l on l.oid = p.prolang where p.proname in ('sqlf', 'plf') order by 1"
 proname | lanname |          prosrc          | probin 
---------+---------+--------------------------+--------
 plf     | plpgsql | begin return $1 + 1; end | 
 sqlf    | sql     | select $1 + 1            | 
(2 rows)
```

Both bodies are in `prosrc`, both are text, and neither has a library. For a C function the same two columns mean something else entirely: `prosrc` is the symbol and `probin` is the library. The column is not called the source code for a reason. It is the part of the definition the language's handler is going to read, and the server's only rule is that it stores what it was given.

```console runnable
$ $Q -c "select sqlf(1) as from_sql, plf(1) as from_plpgsql"
 from_sql | from_plpgsql 
----------+--------------
        2 |            2
(1 row)
```

Each of those calls went through a handler that read `prosrc`, did whatever its language means by it, and returned a value of the declared type. The rest of this lesson is that sentence, in C.

## The module

```console runnable
$ grep -c "" obl.c
229
```

Two hundred and twenty nine lines, and a third of them are the validator. The top of the file is the shape every module has, plus one information macro per entry point.

```console runnable
$ sed -n '1,23p' obl.c
/* obl.c -- a procedural language for the lesson on language handlers */

#include "postgres.h"

#include <ctype.h>

#include "access/htup_details.h"
#include "catalog/pg_proc.h"
#include "catalog/pg_type.h"
#include "fmgr.h"
#include "funcapi.h"
#include "lib/stringinfo.h"
#include "nodes/parsenodes.h"
#include "utils/builtins.h"
#include "utils/guc.h"
#include "utils/lsyscache.h"
#include "utils/syscache.h"

PG_MODULE_MAGIC;

PG_FUNCTION_INFO_V1(obl_handler);
PG_FUNCTION_INFO_V1(obl_inline);
PG_FUNCTION_INFO_V1(obl_validator);
```

Three entry points, because a language is three functions. They are ordinary C functions as far as the server is concerned: the handler gets the usual argument structure, and what makes it a handler is only that we will declare it as returning `language_handler` and name it in a language row.

Our language needs a definition, and this is it: the first word of the body is an operation, and the rest of the body is that operation's own business. Two small helpers do the whole of the syntax.

```console runnable
$ sed -n '25,57p' obl.c
/*
 * Split a body into its first word and the rest.  The first word is the
 * operation; what follows is the operation's own business.
 */
static char *
obl_split(const char *source, char **rest)
{
	char	   *op = pstrdup(source);
	char	   *p = op;

	while (*p && isspace((unsigned char) *p))
		p++;
	op = p;
	while (*p && !isspace((unsigned char) *p))
		p++;
	if (*p)
	{
		*p = '\0';
		p++;
		while (*p && isspace((unsigned char) *p))
			p++;
	}
	*rest = p;
	return op;
}

static bool
obl_known(const char *op)
{
	return (strcmp(op, "sum") == 0 ||
			strcmp(op, "join") == 0 ||
			strcmp(op, "len") == 0);
}
```

That is the entire language. Three operations, a separator for one of them, and nothing else. A real language has a parser, a compiler, a cache of compiled forms and an error context callback; the point of a toy is that everything else in the lesson is the interface rather than the language.

```console runnable
$ sed -n '59,92p' obl.c
/*
 * The call handler.  The server has already evaluated the arguments and
 * knows the declared types; everything else is ours.
 */
Datum
obl_handler(PG_FUNCTION_ARGS)
{
	Oid			fnoid = fcinfo->flinfo->fn_oid;
	HeapTuple	proctup;
	Form_pg_proc proc;
	char	   *source;
	char	   *op;
	char	   *rest;
	StringInfoData result;
	int64		total = 0;
	int			i;
	Oid			rettype;
	Oid			infunc;
	Oid			typioparam;
	Datum		converted;

	proctup = SearchSysCache1(PROCOID, ObjectIdGetDatum(fnoid));
	if (!HeapTupleIsValid(proctup))
		elog(ERROR, "obl: no pg_proc row for function %u", fnoid);
	proc = (Form_pg_proc) GETSTRUCT(proctup);
	source = TextDatumGetCString(SysCacheGetAttrNotNull(PROCOID, proctup,
														Anum_pg_proc_prosrc));
	rettype = proc->prorettype;

	ereport(NOTICE,
			(errmsg("obl: %s takes %d argument(s) and returns %s",
					NameStr(proc->proname), proc->pronargs,
					format_type_be(rettype))));
	ereport(NOTICE, (errmsg("obl: body is [%s]", source)));
```

The first lines are the ones to read twice. The server does not pass the body in. It passes nothing in except the arguments, and the way to find out which function is running is `fn_oid` in the call's own structure, which is the oid of the `pg_proc` row. From there a system cache lookup gets the row, and the row has the body, the declared return type, the argument types, the name and every flag the function was created with. A handler that wants to know anything about the function it is implementing asks the catalogue, through the cache, on every call.

```console runnable
$ sed -n '94,128p' obl.c
	op = obl_split(source, &rest);
	initStringInfo(&result);

	for (i = 0; i < proc->pronargs; i++)
	{
		Oid			argtype = proc->proargtypes.values[i];
		Oid			outfunc;
		bool		varlena;
		char	   *value;

		if (PG_ARGISNULL(i))
		{
			ereport(NOTICE,
					(errmsg("obl: argument %d of type %s is null", i + 1,
							format_type_be(argtype))));
			continue;
		}

		getTypeOutputInfo(argtype, &outfunc, &varlena);
		value = OidOutputFunctionCall(outfunc, PG_GETARG_DATUM(i));
		ereport(NOTICE,
				(errmsg("obl: argument %d of type %s is [%s]", i + 1,
						format_type_be(argtype), value)));

		if (strcmp(op, "sum") == 0)
			total += strtoll(value, NULL, 10);
		else if (strcmp(op, "join") == 0)
		{
			if (result.len > 0)
				appendStringInfoString(&result, rest);
			appendStringInfoString(&result, value);
		}
		else if (strcmp(op, "len") == 0 && i == 0)
			appendStringInfo(&result, "%d", (int) strlen(value));
	}
```

The arguments are already values. The server evaluated them, coerced them to the declared types and handed them over as datums, which is why the loop can get their types from the `pg_proc` row and their values from the call structure, and why it has to use the type's own output function to turn one into text. A language that works in text, as ours does, pays for that conversion on every argument of every call. A language that works in C types does not, and that is most of the difference between a fast PL and a slow one.

The null check is the other thing to notice. Nothing has stopped a null from arriving here; our function simply decided to skip it and say so.

```console runnable
$ sed -n '130,145p' obl.c
	if (strcmp(op, "sum") == 0)
		appendStringInfo(&result, INT64_FORMAT, total);
	else if (!obl_known(op))
		ereport(ERROR,
				(errcode(ERRCODE_SYNTAX_ERROR),
				 errmsg("obl: unknown operation [%s]", op),
				 errhint("The operations are sum, join and len.")));

	ereport(NOTICE, (errmsg("obl: result text is [%s]", result.data)));

	getTypeInputInfo(rettype, &infunc, &typioparam);
	converted = OidInputFunctionCall(infunc, result.data, typioparam, -1);

	ReleaseSysCache(proctup);
	PG_RETURN_DATUM(converted);
}
```

And at the bottom, the only part that is not optional: the handler has to return a datum of the declared return type. Ours builds its answer as a string, finds the return type's input function and calls it. That is the same code path a client's text value goes through on its way into the server, which means our handler returns whatever the declared type accepts, and complains in that type's own words when it does not.

```console runnable
$ sed -n '147,175p' obl.c
/*
 * The inline handler.  There is no pg_proc row and there are no arguments:
 * the whole input is the text of the block.
 */
Datum
obl_inline(PG_FUNCTION_ARGS)
{
	InlineCodeBlock *block = (InlineCodeBlock *) DatumGetPointer(PG_GETARG_DATUM(0));
	char	   *op;
	char	   *rest;

	Assert(IsA(block, InlineCodeBlock));

	ereport(NOTICE, (errmsg("obl: inline body is [%s]", block->source_text)));
	ereport(NOTICE,
			(errmsg("obl: inline atomic flag is %s",
					block->atomic ? "true" : "false")));

	op = obl_split(block->source_text, &rest);
	if (!obl_known(op))
		ereport(ERROR,
				(errcode(ERRCODE_SYNTAX_ERROR),
				 errmsg("obl: unknown operation [%s]", op),
				 errhint("The operations are sum, join and len.")));

	ereport(NOTICE, (errmsg("obl: inline operation is %s with nothing to work on", op)));

	PG_RETURN_VOID();
}
```

The inline handler is the same idea with less to work on. There is no function, so there is no `pg_proc` row and no arguments: the server passes one pointer to a structure holding the text of the block and one flag, and the flag says whether the block is inside a transaction the caller has already started. A language that can commit has to look at that flag; ours only reports it.

```console runnable
$ sed -n '177,205p' obl.c
/*
 * The validator.  Called once, at creation time, with the oid of the new
 * function, unless the server has been told not to check function bodies.
 */
Datum
obl_validator(PG_FUNCTION_ARGS)
{
	Oid			fnoid = PG_GETARG_OID(0);
	HeapTuple	proctup;
	Form_pg_proc proc;
	char	   *source;
	char	   *op;
	char	   *rest;

	if (!CheckFunctionValidatorAccess(fcinfo->flinfo->fn_oid, fnoid))
		PG_RETURN_VOID();

	if (!check_function_bodies)
	{
		ereport(NOTICE,
				(errmsg("obl: bodies are not being checked, so nothing to do")));
		PG_RETURN_VOID();
	}

	proctup = SearchSysCache1(PROCOID, ObjectIdGetDatum(fnoid));
	if (!HeapTupleIsValid(proctup))
		elog(ERROR, "obl: no pg_proc row for function %u", fnoid);
	proc = (Form_pg_proc) GETSTRUCT(proctup);
	source = TextDatumGetCString(SysCacheGetAttrNotNull(PROCOID, proctup,
```

```console runnable
$ sed -n '206,229p' obl.c
														Anum_pg_proc_prosrc));

	ereport(NOTICE, (errmsg("obl: validating %s", NameStr(proc->proname))));

	if (proc->proretset)
		ereport(ERROR,
				(errcode(ERRCODE_FEATURE_NOT_SUPPORTED),
				 errmsg("obl: a set returning function is not supported")));

	op = obl_split(source, &rest);
	if (!obl_known(op))
		ereport(ERROR,
				(errcode(ERRCODE_SYNTAX_ERROR),
				 errmsg("obl: unknown operation [%s]", op),
				 errhint("The operations are sum, join and len.")));

	if (strcmp(op, "join") == 0 && rest[0] == '\0')
		ereport(ERROR,
				(errcode(ERRCODE_SYNTAX_ERROR),
				 errmsg("obl: join needs a separator after it")));

	ReleaseSysCache(proctup);
	PG_RETURN_VOID();
}
```

The validator is called with the oid of the function that has just been created, and its whole job is to complain now rather than later. Three lines at the top are the ones every validator needs: the access check, which refuses to validate a function a caller has no business validating, and the test of the setting that says bodies are not being checked at all. That setting is not applied for you. A validator that ignores it will keep checking bodies during a restore, which is exactly when somebody has turned it off on purpose.

```console runnable
$ cat Makefile
MODULES = obl
PG_CONFIG = pg_config
PGXS := $(shell $(PG_CONFIG) --pgxs)
include $(PGXS)
```

The makefile is the one from the lesson on hooks with a different module name. There is no extension here, no control file and no script, because what we are building is a library with three symbols in it.

## Building it

```console runnable
$ make > make.log 2>&1
```

```console runnable
$ grep -c -E "^(gcc|clang)" make.log
2
```

```console runnable
$ ls -1 obl.c obl.o obl.so obl.bc
obl.bc
obl.c
obl.o
obl.so
```

```console runnable
$ sudo make install > install.log 2>&1
```

```console runnable
$ grep "install -c" install.log
/usr/bin/install -c -m 755  obl.so '/usr/lib/postgresql/18/lib/'
/usr/bin/install -c -m 644 obl.bc '/usr/lib/postgresql/18/lib/bitcode'/obl/./
```

```console runnable
$ stat -c '%a %U:%G' /usr/lib/postgresql/18/lib/obl.so
755 root:root
```

Two commands, three files, two of them installed, into a directory owned by root. The library has to be where the server will look for it before any of the three functions can be created, because creating a C function checks that the symbol is there.

## Three functions and one language

```console runnable
$ $Q -c "create function obl_handler() returns language_handler as 'obl' language c"
CREATE FUNCTION
```

```console runnable
$ $Q -c "create function obl_inline(internal) returns void as 'obl' language c"
CREATE FUNCTION
```

```console runnable
$ $Q -c "create function obl_validator(oid) returns void as 'obl' language c"
CREATE FUNCTION
```

```console runnable
$ $Q -c "select proname, prosrc, probin, prorettype::regtype, proargtypes::regtype[] as args from pg_proc where proname like 'obl#_%' escape '#' order by 1"
    proname    |    prosrc     | probin |    prorettype    |       args       
---------------+---------------+--------+------------------+------------------
 obl_handler   | obl_handler   | obl    | language_handler | {}
 obl_inline    | obl_inline    | obl    | void             | [0:0]={internal}
 obl_validator | obl_validator | obl    | void             | [0:0]={oid}
(3 rows)
```

Three ordinary C function declarations, each naming the library and taking the symbol from the function name. The return types are the interface: `language_handler` for the handler, `void` for the other two, `internal` as the inline handler's argument type, and `oid` as the validator's. Those signatures are fixed, and the server checks them.

```console runnable
$ $Q -c "create function obl_notahandler() returns int as 'obl', 'obl_handler' language c"
CREATE FUNCTION
```

```console runnable
$ $Q -c "create language oblbad handler obl_notahandler"
ERROR:  function obl_notahandler must return type language_handler
```

```console runnable
$ $Q -c "drop function obl_notahandler()"
DROP FUNCTION
```

A zero argument C function that returns an integer is a perfectly good function, and it is not a handler. The check is on the return type, not on what the code does, which is as much as the server can check: it has no way to know whether a function that returns `language_handler` will do anything sensible.

```console runnable
$ $Q -c "create language oblang handler obl_handler inline obl_inline validator obl_validator"
CREATE LANGUAGE
```

```console runnable
$ $Q -c "select oid, lanname, lanowner::regrole as owner, lanispl, lanpltrusted from pg_language where lanname = 'oblang'"
  oid  | lanname |  owner  | lanispl | lanpltrusted 
-------+---------+---------+---------+--------------
 16422 | oblang  | learner | t       | f
(1 row)
```

That is the registration. One statement, no library named anywhere in it, because the library is named by the functions. The language belongs to the role that created it and is marked as a procedural language, which is what distinguishes the rows somebody added from the three the server was built with.

```console runnable
$ $Q -c "select l.lanname, e.extname from pg_language l left join pg_depend d on d.objid = l.oid and d.deptype = 'e' left join pg_extension e on e.oid = d.refobjid order by l.oid"
 lanname  | extname 
----------+---------
 internal | 
 c        | 
 sql      | 
 plpgsql  | plpgsql
 oblang   | 
(5 rows)
```

One more column worth a look: PL/pgSQL belongs to an extension and ours does not. That is the modern way to ship a language, and it is why installing PL/Python is a `CREATE EXTENSION` rather than four statements. The extension's script runs the same statements we just ran by hand.

```console runnable
$ $Q -c 'create function nof(int) returns int as $q$sum$q$ language nosuch'
ERROR:  language "nosuch" does not exist
```

And a language that has no row is a language that does not exist. The name in a function's definition is resolved against this table at creation time, which is the first of several places where Postgres refuses something the other engine in this lesson will cheerfully accept.

## A function in it

```console runnable
$ $Q -c "create function osum(int, int) returns int as 'sum' language oblang"
NOTICE:  obl: validating osum
CREATE FUNCTION
```

The notice came from our validator, during the create. The function exists now, and its definition is three words.

```console runnable
$ $Q -c "select osum(2, 40)"
NOTICE:  obl: osum takes 2 argument(s) and returns integer
NOTICE:  obl: body is [sum]
NOTICE:  obl: argument 1 of type integer is [2]
NOTICE:  obl: argument 2 of type integer is [40]
NOTICE:  obl: result text is [42]
 osum 
------
   42
(1 row)
```

That is the whole of the lesson in one block. The server called our handler, our handler found the `pg_proc` row and reported what it found, read the two arguments through their type's output function, added them up as our language defines addition, and handed back a string that the integer type's input function turned into an integer. The row at the bottom is what the client sees; the five notices above it are the handler explaining itself and are not something a real language would say.

```console runnable
$ $Q -c "select p.proname, l.lanname, p.prosrc, p.probin, pg_get_function_arguments(p.oid) as args, pg_get_function_result(p.oid) as result from pg_proc p join pg_language l on l.oid = p.prolang where p.proname = 'osum'"
 proname | lanname | prosrc | probin |       args       | result  
---------+---------+--------+--------+------------------+---------
 osum    | oblang  | sum    |        | integer, integer | integer
(1 row)
```

Nothing in that row belongs to the language except the body. The arguments, the return type, the name and the volatility are the server's, recorded the same way for every function in every language, which is why `pg_get_function_arguments` works on a function in a language the server knows nothing about.

```console runnable
$ $Q -c "select osum(a, 10) from (values (1), (2)) t(a)"
NOTICE:  obl: osum takes 2 argument(s) and returns integer
NOTICE:  obl: body is [sum]
NOTICE:  obl: argument 1 of type integer is [1]
NOTICE:  obl: argument 2 of type integer is [10]
NOTICE:  obl: result text is [11]
NOTICE:  obl: osum takes 2 argument(s) and returns integer
NOTICE:  obl: body is [sum]
NOTICE:  obl: argument 1 of type integer is [2]
NOTICE:  obl: argument 2 of type integer is [10]
NOTICE:  obl: result text is [12]
 osum 
------
   11
   12
(2 rows)
```

Two rows, two calls, two sets of notices. The handler is called once per row, like any other function, and anything it wants to keep between calls it has to keep somewhere the server offers. A real language keeps its compiled form in the call structure's spare pointer, which is per function per query, and that is the difference between a PL/pgSQL function that is compiled once and a toy that re-reads the catalogue every time.

## Arguments

```console runnable
$ $Q -c "create function ojoin(text, text, text) returns text as 'join -' language oblang"
NOTICE:  obl: validating ojoin
CREATE FUNCTION
```

```console runnable
$ $Q -c "select ojoin('a', 'b', 'c')"
NOTICE:  obl: ojoin takes 3 argument(s) and returns text
NOTICE:  obl: body is [join -]
NOTICE:  obl: argument 1 of type text is [a]
NOTICE:  obl: argument 2 of type text is [b]
NOTICE:  obl: argument 3 of type text is [c]
NOTICE:  obl: result text is [a-b-c]
 ojoin 
-------
 a-b-c
(1 row)
```

```console runnable
$ $Q -c "create function olen(text) returns int as 'len' language oblang"
NOTICE:  obl: validating olen
CREATE FUNCTION
```

```console runnable
$ $Q -c "select olen('hello')"
NOTICE:  obl: olen takes 1 argument(s) and returns integer
NOTICE:  obl: body is [len]
NOTICE:  obl: argument 1 of type text is [hello]
NOTICE:  obl: result text is [5]
 olen 
------
    5
(1 row)
```

Three arguments of one type, then one of another, and in both cases the handler learned the types from the catalogue and the values from the call. Our language does not declare its argument types anywhere: the function's declaration does, the server enforces them, and the handler is told what they turned out to be. A language with its own type system has to map between the two, and that mapping is most of what the body of a real handler is.

## Nulls and strictness

```console runnable
$ $Q -c "select osum(1, null)"
NOTICE:  obl: osum takes 2 argument(s) and returns integer
NOTICE:  obl: body is [sum]
NOTICE:  obl: argument 1 of type integer is [1]
NOTICE:  obl: argument 2 of type integer is null
NOTICE:  obl: result text is [1]
 osum 
------
    1
(1 row)
```

The handler was called and told that the second argument is null, which is what a function that is not strict means. There is no sum of one and nothing, so our language skipped it; another language might have returned a null, or raised. The decision is the handler's, every time, for every argument.

```console runnable
$ $Q -c "create function osums(int, int) returns int as 'sum' language oblang strict"
NOTICE:  obl: validating osums
CREATE FUNCTION
```

```console runnable
$ $Q -c "select osums(1, null) is null as result_is_null"
 result_is_null 
----------------
 t
(1 row)
```

Not one notice. The function is declared strict, so the server never called the handler at all: it saw a null argument and returned a null result. That check happens outside the language, before anything of ours runs, and it is the one piece of null handling a handler gets for free.

```console runnable
$ $Q -c "select proname, proisstrict from pg_proc where proname in ('osum', 'osums') order by 1"
 proname | proisstrict 
---------+-------------
 osum    | f
 osums   | t
(2 rows)
```

Both functions have the same body in the same language, and the flag that decides this is on the function rather than on the language.

## The return type

```console runnable
$ $Q -c "create function osumt(int, int) returns text as 'sum' language oblang"
NOTICE:  obl: validating osumt
CREATE FUNCTION
```

```console runnable
$ $Q -c "select osumt(2, 40) || ' and nothing else' as joined"
NOTICE:  obl: osumt takes 2 argument(s) and returns text
NOTICE:  obl: body is [sum]
NOTICE:  obl: argument 1 of type integer is [2]
NOTICE:  obl: argument 2 of type integer is [40]
NOTICE:  obl: result text is [42]
       joined        
---------------------
 42 and nothing else
(1 row)
```

Same body, same arguments, different declared return type, and the result arrived as text because the handler asked the text type to parse it. Our language has no return types of its own; it produces a string and lets the declared type have the final word.

```console runnable
$ $Q -c "create function osumb(int, int) returns boolean as 'sum' language oblang"
NOTICE:  obl: validating osumb
CREATE FUNCTION
```

```console runnable
$ $Q -c "select osumb(2, 40)"
NOTICE:  obl: osumb takes 2 argument(s) and returns boolean
NOTICE:  obl: body is [sum]
NOTICE:  obl: argument 1 of type integer is [2]
NOTICE:  obl: argument 2 of type integer is [40]
NOTICE:  obl: result text is [42]
ERROR:  invalid input syntax for type boolean: "42"
```

Which is what that looks like when the declared type will not have it. The error is not ours. It is the boolean type's input function refusing a string, raised inside our handler's last call, and the message names the type and the value without any mention of the language. A real handler would check the return type before doing the work, or convert deliberately; ours shows what happens when a language leaves the question to the type system.

## The validator

```console runnable
$ $Q -c "create function obad(int) returns int as 'multiply' language oblang"
NOTICE:  obl: validating obad
ERROR:  obl: unknown operation [multiply]
HINT:  The operations are sum, join and len.
```

```console runnable
$ $Q -c "create function obadjoin(text) returns text as 'join' language oblang"
NOTICE:  obl: validating obadjoin
ERROR:  obl: join needs a separator after it
```

```console runnable
$ $Q -c "create function oset(int) returns setof int as 'sum' language oblang"
NOTICE:  obl: validating oset
ERROR:  obl: a set returning function is not supported
```

Three refusals, all at creation time, all from our own code. The first two are the language's syntax, such as it is; the third is a question the validator is the only place to ask, because a set returning function is declared with no help from the language and a handler that cannot produce a set has to say so before somebody calls it.

```console runnable
$ $Q -c "set check_function_bodies = off" -c "create function obad2(int) returns int as 'multiply' language oblang"
SET
NOTICE:  obl: bodies are not being checked, so nothing to do
CREATE FUNCTION
```

```console runnable
$ $Q -c "select obad2(1)"
NOTICE:  obl: obad2 takes 1 argument(s) and returns integer
NOTICE:  obl: body is [multiply]
NOTICE:  obl: argument 1 of type integer is [1]
ERROR:  obl: unknown operation [multiply]
HINT:  The operations are sum, join and len.
```

```console runnable
$ $Q -c "drop function obad2(int)"
DROP FUNCTION
```

With bodies not being checked the create goes through, the validator says it has nothing to do, and the complaint arrives at the first call instead. The setting exists so that a restore can load a function whose body mentions something not created yet, and the module on [[other-procedural-languages]] is where that matters from the user's side. From this side it is one line of C: a validator that does not test the setting is a validator that ignores it.

```console runnable
$ $Q -c "show check_function_bodies"
 check_function_bodies 
-----------------------
 on
(1 row)
```

## The inline handler

```console runnable
$ $Q -c "do 'sum' language oblang"
NOTICE:  obl: inline body is [sum]
NOTICE:  obl: inline atomic flag is false
NOTICE:  obl: inline operation is sum with nothing to work on
DO
```

No function, no arguments, and the body is the whole of the input. The notice reports the flag the server passed: outside a transaction block the block is not atomic, which is the server saying that this code may commit if its language allows it.

```console runnable
$ $Q -c "begin" -c "do 'len' language oblang" -c "commit"
BEGIN
NOTICE:  obl: inline body is [len]
NOTICE:  obl: inline atomic flag is true
NOTICE:  obl: inline operation is len with nothing to work on
DO
COMMIT
```

Inside a transaction block the same flag is true, and a language that offers a commit has to refuse it here, because the caller has already said where the transaction boundaries are. Ours has nothing to commit, so the flag is only a reading.

```console runnable
$ $Q -c "do 'nonsense' language oblang"
NOTICE:  obl: inline body is [nonsense]
NOTICE:  obl: inline atomic flag is false
ERROR:  obl: unknown operation [nonsense]
HINT:  The operations are sum, join and len.
```

An error from an inline block is an error from a statement. There is nothing to roll back beyond the statement itself, and nothing was created, because an inline block creates nothing.

The two optional functions are optional in the way that matters: leave one out and the feature is simply missing.

```console runnable
$ $Q -c "create language oblni handler obl_handler"
CREATE LANGUAGE
```

```console runnable
$ $Q -c "do 'sum' language oblni"
ERROR:  language "oblni" does not support inline code execution
```

```console runnable
$ $Q -c "create function obad3(int) returns int as 'multiply' language oblni"
CREATE FUNCTION
```

```console runnable
$ $Q -c "select obad3(1)"
NOTICE:  obl: obad3 takes 1 argument(s) and returns integer
NOTICE:  obl: body is [multiply]
NOTICE:  obl: argument 1 of type integer is [1]
ERROR:  obl: unknown operation [multiply]
HINT:  The operations are sum, join and len.
```

```console runnable
$ $Q -c "drop language oblni cascade"
NOTICE:  drop cascades to function obad3(integer)
DROP LANGUAGE
```

A language with no inline handler cannot be used in a block, and the server says so with the only message it can. A language with no validator takes any body at all, and the complaint moves to the first call, which is the same place it went when bodies were not being checked. Neither is an error in the language; both are decisions the person registering it made, recorded in the row.

## Trusted, from the other side

```console runnable
$ $Q -c "create role oblplain login password 'labpass'"
CREATE ROLE
```

```console runnable
$ $Q -c "create schema oblp authorization oblplain"
CREATE SCHEMA
```

```console runnable
$ P="psql -w -X -h 127.0.0.1 -d learner -U oblplain"
```

```console runnable
$ PGPASSWORD=labpass $P -c "create function oblp.p1(int) returns int as 'sum' language oblang"
ERROR:  permission denied for language oblang
```

```console runnable
$ $Q -c "grant usage on language oblang to oblplain"
ERROR:  language "oblang" is not trusted
DETAIL:  GRANT and REVOKE are not allowed on untrusted languages, because only superusers can use untrusted languages.
```

Our language is not trusted, so a role that is not a superuser may not create a function in it, and the grant that would fix that is refused with the reason: there is nothing to grant, because the only roles that may use an untrusted language are the ones that may do anything anyway. The claim is made at registration, in one keyword.

```console runnable
$ $Q -c "create trusted language oblsafe handler obl_handler inline obl_inline validator obl_validator"
CREATE LANGUAGE
```

```console runnable
$ $Q -c "select lanname, lanpltrusted, lanacl from pg_language where lanname like 'obl%' order by 1"
 lanname | lanpltrusted | lanacl 
---------+--------------+--------
 oblang  | f            | 
 oblsafe | t            | 
(2 rows)
```

```console runnable
$ PGPASSWORD=labpass $P -c "create function oblp.p1(int) returns int as 'sum' language oblsafe"
NOTICE:  obl: validating p1
CREATE FUNCTION
```

```console runnable
$ PGPASSWORD=labpass $P -c "select oblp.p1(5)"
NOTICE:  obl: p1 takes 1 argument(s) and returns integer
NOTICE:  obl: body is [sum]
NOTICE:  obl: argument 1 of type integer is [5]
NOTICE:  obl: result text is [5]
 p1 
----
  5
(1 row)
```

With the trusted keyword, the same three functions make a language anybody may write in, and the role that may not create a function in one of them creates and calls a function in the other without any further grant. Nothing about our module changed. The keyword is a promise about what the language can do, made by the superuser who registers it, and the server takes it on trust and never checks: a language that can read a file or make a network call is untrusted whatever the row says. The module on [[other-procedural-languages]] is the one that weighs that promise. Ours is harmless only because it can do nothing at all.

## What depends on a language

```console runnable
$ $Q -c "select count(*) as depends_on_oblang from pg_depend where refclassid = 'pg_language'::regclass and refobjid = (select oid from pg_language where lanname = 'oblang')"
 depends_on_oblang 
-------------------
                 6
(1 row)
```

```console runnable
$ $Q -c "drop language oblang"
ERROR:  cannot drop language oblang because other objects depend on it
DETAIL:  function osum(integer,integer) depends on language oblang
function ojoin(text,text,text) depends on language oblang
function olen(text) depends on language oblang
function osums(integer,integer) depends on language oblang
function osumt(integer,integer) depends on language oblang
function osumb(integer,integer) depends on language oblang
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
```

```console runnable
$ $Q -c "select pg_describe_object(classid, objid, objsubid) as depends_on_oblang from pg_depend where refclassid = 'pg_language'::regclass and refobjid = (select oid from pg_language where lanname = 'oblang') order by 1"
        depends_on_oblang        
---------------------------------
 function ojoin(text,text,text)
 function olen(text)
 function osum(integer,integer)
 function osumb(integer,integer)
 function osums(integer,integer)
 function osumt(integer,integer)
(6 rows)
```

Every function written in a language depends on the language's row, which is why the drop is refused and why the error can list the six functions by name. A language is dropped with everything in it or not at all, and this is also what happens when somebody drops the extension a language came in.

## What MySQL has

The other engine has no interface of this kind, for the same reason it had none for the lessons before this one. There is nowhere for your code to stand inside the server. What it does have is the clause.

```console runnable
$ mysql learner -e "create function msql(a int) returns int deterministic language sql return a + 1"
```

```console runnable
$ mysql learner -e "select msql(41) as r"
r
42
```

That is the ordinary case: the language is SQL, the body is SQL, and the server interprets it. The clause accepts other values.

```console runnable
$ mysql learner -e "create function mjs(a int) returns int deterministic language js as 'return a;'"
```

```console runnable
$ mysql learner -e "select routine_name, external_language, routine_body, routine_definition from information_schema.routines where routine_schema = 'learner' order by 1"
ROUTINE_NAME	EXTERNAL_LANGUAGE	ROUTINE_BODY	ROUTINE_DEFINITION
mjs	JS	EXTERNAL	return a;
msql	SQL	SQL	return a + 1
```

The function was created. The catalogue records the language as a name and the body as external, with the body kept verbatim, and nothing anywhere has been asked whether such a language exists.

```console runnable
$ mysql learner -e "select mjs(1) as r"
ERROR 6001 (HY000) at line 1: Language component: Not available.
```

The answer arrives when the function is called. There is a component that can run JavaScript in some builds of this engine, and this build does not have it, so a function created an hour ago fails the first time anybody calls it with a message about a component.

```console runnable
$ mysql learner -e "create function mobl(a int) returns int deterministic language oblang as 'sum'"
```

```console runnable
$ mysql learner -e "select routine_name, external_language from information_schema.routines where routine_schema = 'learner' order by 1"
ROUTINE_NAME	EXTERNAL_LANGUAGE
mjs	JS
mobl	OBLANG
msql	SQL
```

```console runnable
$ mysql learner -e "select mobl(1) as r"
ERROR 6001 (HY000) at line 1: Language component: Not available.
```

And the name is not checked against anything at all. A function can be created in our Postgres language, in this engine, where no such thing exists and never will, and the create is accepted, recorded and shown in the catalogue. Both of those functions fail the same way, with a message that names no language, which is the difference worth taking away: in Postgres a language is a row with three functions in it and a name that is resolved when the function is created, and here it is a string in a catalogue column that is resolved, if at all, when the function is called.

```console runnable
$ mysql learner -e "create function cobl returns integer soname 'obl.so'"
ERROR 1126 (HY000) at line 1: Can't open shared library 'obl.so' (errno: 11 /usr/lib/mysql/plugin/obl.so: cannot open shared object file: No such file or directory)
```

The compiled route is the one from the lesson on hooks, and it ends the same way: one directory, no path, and the file has to be there. There is no handler to write because there is nothing for a handler to be called by.

## What SQLite has

```console runnable
$ sqlite3 lh.db "create function f(a) returns int as 'sum'"
Error: in prepare, near "function": syntax error
  create function f(a) returns int as 'sum'
         ^--- error here
```

There is no statement for this. A function in this engine is C, registered against one connection by the program that opened it, and the library is the program, so the question of a language the server loads cannot come up.

```console runnable
$ sqlite3 lh.db "select count(*) as functions from pragma_function_list"
211
```

```console runnable
$ sqlite3 lh.db "select type, count(*) as n from pragma_function_list group by 1 order by 1"
a|1
s|180
w|30
```

```console runnable
$ sqlite3 lh.db "select name, builtin, type, narg from pragma_function_list where name in ('abs', 'max') order by 1, 4"
abs|1|s|1
max|1|s|-1
max|1|w|1
```

Two hundred and eleven functions, every one of them C inside the library, divided into the three kinds the engine has. A table valued function is in a different list again. None of them is in a catalogue anybody can write to from SQL, and the only thing in this engine that corresponds to the extension point of this lesson is the extension loading function, which loads a shared library that registers more C functions against the connection. The pattern is the one this module has met in every lesson: anything that would be a server interface elsewhere is, here, a function your own program calls.

## Clearing up

```console runnable
$ $Q -c "drop language oblang cascade"
NOTICE:  drop cascades to 6 other objects
DETAIL:  drop cascades to function osum(integer,integer)
drop cascades to function ojoin(text,text,text)
drop cascades to function olen(text)
drop cascades to function osums(integer,integer)
drop cascades to function osumt(integer,integer)
drop cascades to function osumb(integer,integer)
DROP LANGUAGE
```

```console runnable
$ $Q -c "drop language oblsafe cascade"
NOTICE:  drop cascades to function oblp.p1(integer)
DROP LANGUAGE
```

```console runnable
$ $Q -c "drop schema oblp cascade"
DROP SCHEMA
```

```console runnable
$ $Q -c "drop owned by oblplain" -c "drop role oblplain"
DROP OWNED
DROP ROLE
```

```console runnable
$ $Q -c "drop function obl_handler()" -c "drop function obl_inline(internal)" -c "drop function obl_validator(oid)"
DROP FUNCTION
DROP FUNCTION
DROP FUNCTION
```

```console runnable
$ $Q -c "drop function sqlf(int)" -c "drop function plf(int)"
DROP FUNCTION
DROP FUNCTION
```

```console runnable
$ mysql learner -e "drop function msql; drop function mjs; drop function mobl"
```

```console runnable
$ mysql learner -e "select count(*) as routines from information_schema.routines where routine_schema = 'learner'"
routines
0
```

```console runnable
$ /bin/rm -f lh.db
```

```console runnable
$ sudo make uninstall > /dev/null 2>&1
```

```console runnable
$ ls /usr/lib/postgresql/18/lib/obl.so
ls: cannot access '/usr/lib/postgresql/18/lib/obl.so': No such file or directory
```

```console runnable
$ make clean > /dev/null 2>&1
```

```console runnable
$ ls -1
Makefile
install.log
make.log
obl.c
```

```console runnable
$ $Q -c "select count(*) as languages from pg_language"
 languages 
-----------
         4
(1 row)
```

```console runnable
$ $Q -c "select count(*) as functions_in_public from pg_proc where pronamespace = 'public'::regnamespace"
 functions_in_public 
---------------------
                   0
(1 row)
```

```console runnable
$ pgrep -c -x postgres
9
```

The two languages are gone and took their functions with them, the role and its schema are gone, the three C functions and the two we started with are gone, the library is out of the directory the server reads, the other two engines have nothing of ours left, and the course cluster is back to four languages, no functions in the public schema and nine processes.

## What to remember

A procedural language is three functions and a row. The row names a call handler, and may name an inline handler and a validator; the handler's return type must be `language_handler`, which is the only thing the server checks before trusting it.

The server hands a call handler nothing but the evaluated arguments and the oid of the function being called. Everything else, including the body, comes out of the `pg_proc` row through the system cache, and the body is text whose meaning is entirely the language's business.

The handler owes the server one thing: a datum of the function's declared return type. A language that works in text gets there through the return type's input function, and inherits that type's own complaint when the string will not do.

Strictness is decided before the handler runs. A strict function with a null argument returns null without the language ever being called; a function that is not strict gets the null and has to decide what it means, per argument, every time.

The validator runs at creation and exists to move a complaint from the first call to the create. It has to check the access function and the setting that turns body checking off, because neither is applied for it. A language with no validator accepts any body.

An inline handler gets the text of the block and a flag saying whether the caller has already started a transaction. A language with no inline handler cannot be used in a block at all.

Trusted is a keyword, not a property the server verifies. It says a non-superuser may write functions in this language, and it is the registering superuser's claim that the language cannot do anything that role could not do already.

Every function in a language depends on the language's row, so the language cannot be dropped while any of them exists. MySQL has no equivalent interface and treats a language as a name in a catalogue column, checked only when the function is called; SQLite has no statement for it, because its functions are C registered against a connection by the program that opened it.
```quiz
id: q-lang-three
question: What is a procedural language in PostgreSQL made of?
options:
  - text: A call handler, optionally an inline handler and a validator, and a row naming them
    correct: true
    explain: The row is in pg_language and the three are ordinary functions in a shared library. Nothing else about the language is known to the server.
  - text: A parser and an executor registered with the server
    why: The server has no interface for either. Whatever parsing the language needs happens inside its handler.
  - text: A compiler that turns the body into SQL
    why: Some languages do that and some do not. The interface says nothing about what the handler does with the body.
  - text: An extension with a control file and a script
    why: That is how a language is usually shipped, but the extension's script runs the same statements by hand. The language itself is the three functions and the row.
```
```quiz
id: q-lang-handed
question: What does the server hand a call handler?
options:
  - text: The evaluated arguments and the oid of the function being called, and nothing else
    correct: true
    explain: The body, the argument types, the return type and every flag come out of the pg_proc row, which the handler looks up through the system cache on every call.
  - text: The text of the body and the arguments as strings
    why: The handler has to fetch the body itself. The arguments arrive as datums of their declared types, not as strings.
  - text: The SQL statement that called the function
    why: There is no way to get that from a handler. It is called as a function, with no view of the statement around it.
  - text: A parse tree of the body
    why: The server never looked at the body, so it has no tree of it. Parsing is the language's job.
```
```quiz
id: q-lang-prosrc
question: What does the prosrc column of pg_proc hold?
options:
  - text: Whatever the function's language will read, which is the body for a procedural language and the symbol name for a C function
    correct: true
    explain: The column stores text and the language decides what it means. For a C function the library goes in probin and the symbol in prosrc.
  - text: Always the source code of the function
    why: For a C function it is the name of a symbol, and the source is not in the database at all.
  - text: A compiled form of the body
    why: Nothing compiled is stored. A language that compiles does it per session and keeps the result in memory.
  - text: The body for a trusted language and the symbol for an untrusted one
    why: Trust has nothing to do with it. The distinction is between a language whose handler reads a body and one whose handler loads a symbol.
```
```quiz
id: q-lang-return
question: What does a call handler owe the server?
options:
  - text: A datum of the function's declared return type
    correct: true
    explain: A language that works in text gets there by calling the return type's input function, which means the declared type has the last word on whether the answer is acceptable.
  - text: A string, which the server converts
    why: There is no conversion step after the handler. If a conversion is wanted, the handler does it.
  - text: A value of whatever type the language decided on
    why: The declared type is what the caller and the planner were promised, and returning anything else corrupts the result.
  - text: Nothing, because the handler writes its result into the call structure
    why: The result is the return value of the handler, as with any other function in the server.
```
```quiz
id: q-lang-strict
question: A function in your language is declared strict and is called with a null argument. What happens?
options:
  - text: The handler is not called at all and the result is null
    correct: true
    explain: Strictness is applied outside the language, before the handler runs. It is the one piece of null handling a language gets for free.
  - text: The handler is called and told the argument is null
    why: That is what happens when the function is not strict. Then the handler decides what a null means, per argument.
  - text: The server raises an error
    why: A null argument to a strict function is not an error anywhere in the server.
  - text: The language's validator decides
    why: The validator ran at creation time and has nothing to do with a call.
```
```quiz
id: q-lang-validator
question: What does a validator have to check that the server does not check for it?
options:
  - text: The access function for the validation, and the setting that says bodies are not being checked
    correct: true
    explain: Both are one line each. A validator that ignores the setting keeps checking bodies during a restore, which is exactly when somebody turned the checking off on purpose.
  - text: That the function's return type is supported
    why: Worth checking, but the server does not expect it and nothing breaks if the handler checks at call time instead.
  - text: That the library is installed
    why: Creating the handler function already checked that, long before any function in the language exists.
  - text: That the caller is a superuser
    why: Who may create a function in the language is decided by the trusted flag and the usage privilege, before the validator is reached.
```
```quiz
id: q-lang-inline
question: What does an inline handler get, and what happens to a language without one?
options:
  - text: The text of the block and a flag saying whether a transaction is already open, and a language without one cannot be used in a DO block
    correct: true
    explain: There is no function and no arguments, so there is no pg_proc row to look up. The flag is how a language that offers a commit knows it may not.
  - text: The text of the block and the arguments of the DO statement
    why: A DO statement has no arguments. The block is the whole of the input.
  - text: A pg_proc row for an anonymous function
    why: Nothing is created for an inline block, so there is no row.
  - text: Nothing, and a language without one falls back to the call handler
    why: There is no fallback. The server refuses the block with a message saying the language does not support inline code execution.
```
```quiz
id: q-lang-trusted
question: What does the trusted keyword on CREATE LANGUAGE mean?
options:
  - text: That a role which is not a superuser may create functions in the language, which is a claim the server takes on trust and never checks
    correct: true
    explain: The registering superuser is promising the language cannot do anything the role could not do already. A language that can read a file is untrusted whatever the row says.
  - text: That the server has verified the handler is safe
    why: There is nothing for the server to verify. It cannot tell what a shared library will do.
  - text: That the language's functions run with the privileges of the language's owner
    why: Privileges come from the function's own security attribute, not from the language.
  - text: That the handler runs in a sandbox
    why: There is no sandbox. The handler is C in the server process, like every other loaded module.
```
```quiz
id: q-lang-others
question: What does MySQL do with the LANGUAGE clause of CREATE FUNCTION?
options:
  - text: It stores the name as text and only finds out whether anything can run it when the function is called
    correct: true
    explain: A function can be created in a language that does not exist anywhere, and the failure arrives at the first call as a message about a missing component.
  - text: It resolves the name against a catalogue of languages, as Postgres does
    why: There is no such catalogue. The name is a column of the routine's own row.
  - text: It accepts only SQL and refuses everything else
    why: It accepts any name at all, including one made up for a language in another engine.
  - text: It loads a plugin for the language at create time
    why: Nothing is loaded and nothing is looked up. The check, if there is one, happens at the call.
```

```task
id: p-lang-module
title: "A language of your own"
folder: /home/learner/lab/lh-t1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/lh-t1
  cd /home/learner/lab/lh-t1
  rm -f module.txt build.txt language.txt calls.txt
  rm -f obl.c Makefile make.log install.log obl.so obl.o obl.bc
  sudo rm -f /usr/lib/postgresql/18/lib/obl.so
  sudo rm -rf /usr/lib/postgresql/18/lib/bitcode/obl
  psql -w -X -d learner -q -c "drop language if exists oblang cascade" -c "drop language if exists oblsafe cascade" -c "drop language if exists oblni cascade" > /dev/null 2>&1
  psql -w -X -d learner -q -c "drop function if exists obl_handler()" -c "drop function if exists obl_inline(internal)" -c "drop function if exists obl_validator(oid)" -c "drop function if exists obl_notahandler()" > /dev/null 2>&1
  psql -w -X -d learner -q -c "drop schema if exists oblp cascade" > /dev/null 2>&1
  psql -w -X -d learner -q -c "drop owned by oblplain" -c "drop role if exists oblplain" > /dev/null 2>&1
  mysql learner -e "drop function if exists msql; drop function if exists mjs; drop function if exists mobl" > /dev/null 2>&1
  cat > obl.c <<'OBLC'
  /* obl.c -- a procedural language for the lesson on language handlers */

  #include "postgres.h"

  #include <ctype.h>

  #include "access/htup_details.h"
  #include "catalog/pg_proc.h"
  #include "catalog/pg_type.h"
  #include "fmgr.h"
  #include "funcapi.h"
  #include "lib/stringinfo.h"
  #include "nodes/parsenodes.h"
  #include "utils/builtins.h"
  #include "utils/guc.h"
  #include "utils/lsyscache.h"
  #include "utils/syscache.h"

  PG_MODULE_MAGIC;

  PG_FUNCTION_INFO_V1(obl_handler);
  PG_FUNCTION_INFO_V1(obl_inline);
  PG_FUNCTION_INFO_V1(obl_validator);

  /*
   * Split a body into its first word and the rest.  The first word is the
   * operation; what follows is the operation's own business.
   */
  static char *
  obl_split(const char *source, char **rest)
  {
  	char	   *op = pstrdup(source);
  	char	   *p = op;

  	while (*p && isspace((unsigned char) *p))
  		p++;
  	op = p;
  	while (*p && !isspace((unsigned char) *p))
  		p++;
  	if (*p)
  	{
  		*p = '\0';
  		p++;
  		while (*p && isspace((unsigned char) *p))
  			p++;
  	}
  	*rest = p;
  	return op;
  }

  static bool
  obl_known(const char *op)
  {
  	return (strcmp(op, "sum") == 0 ||
  			strcmp(op, "join") == 0 ||
  			strcmp(op, "len") == 0);
  }

  /*
   * The call handler.  The server has already evaluated the arguments and
   * knows the declared types; everything else is ours.
   */
  Datum
  obl_handler(PG_FUNCTION_ARGS)
  {
  	Oid			fnoid = fcinfo->flinfo->fn_oid;
  	HeapTuple	proctup;
  	Form_pg_proc proc;
  	char	   *source;
  	char	   *op;
  	char	   *rest;
  	StringInfoData result;
  	int64		total = 0;
  	int			i;
  	Oid			rettype;
  	Oid			infunc;
  	Oid			typioparam;
  	Datum		converted;

  	proctup = SearchSysCache1(PROCOID, ObjectIdGetDatum(fnoid));
  	if (!HeapTupleIsValid(proctup))
  		elog(ERROR, "obl: no pg_proc row for function %u", fnoid);
  	proc = (Form_pg_proc) GETSTRUCT(proctup);
  	source = TextDatumGetCString(SysCacheGetAttrNotNull(PROCOID, proctup,
  														Anum_pg_proc_prosrc));
  	rettype = proc->prorettype;

  	ereport(NOTICE,
  			(errmsg("obl: %s takes %d argument(s) and returns %s",
  					NameStr(proc->proname), proc->pronargs,
  					format_type_be(rettype))));
  	ereport(NOTICE, (errmsg("obl: body is [%s]", source)));

  	op = obl_split(source, &rest);
  	initStringInfo(&result);

  	for (i = 0; i < proc->pronargs; i++)
  	{
  		Oid			argtype = proc->proargtypes.values[i];
  		Oid			outfunc;
  		bool		varlena;
  		char	   *value;

  		if (PG_ARGISNULL(i))
  		{
  			ereport(NOTICE,
  					(errmsg("obl: argument %d of type %s is null", i + 1,
  							format_type_be(argtype))));
  			continue;
  		}

  		getTypeOutputInfo(argtype, &outfunc, &varlena);
  		value = OidOutputFunctionCall(outfunc, PG_GETARG_DATUM(i));
  		ereport(NOTICE,
  				(errmsg("obl: argument %d of type %s is [%s]", i + 1,
  						format_type_be(argtype), value)));

  		if (strcmp(op, "sum") == 0)
  			total += strtoll(value, NULL, 10);
  		else if (strcmp(op, "join") == 0)
  		{
  			if (result.len > 0)
  				appendStringInfoString(&result, rest);
  			appendStringInfoString(&result, value);
  		}
  		else if (strcmp(op, "len") == 0 && i == 0)
  			appendStringInfo(&result, "%d", (int) strlen(value));
  	}

  	if (strcmp(op, "sum") == 0)
  		appendStringInfo(&result, INT64_FORMAT, total);
  	else if (!obl_known(op))
  		ereport(ERROR,
  				(errcode(ERRCODE_SYNTAX_ERROR),
  				 errmsg("obl: unknown operation [%s]", op),
  				 errhint("The operations are sum, join and len.")));

  	ereport(NOTICE, (errmsg("obl: result text is [%s]", result.data)));

  	getTypeInputInfo(rettype, &infunc, &typioparam);
  	converted = OidInputFunctionCall(infunc, result.data, typioparam, -1);

  	ReleaseSysCache(proctup);
  	PG_RETURN_DATUM(converted);
  }

  /*
   * The inline handler.  There is no pg_proc row and there are no arguments:
   * the whole input is the text of the block.
   */
  Datum
  obl_inline(PG_FUNCTION_ARGS)
  {
  	InlineCodeBlock *block = (InlineCodeBlock *) DatumGetPointer(PG_GETARG_DATUM(0));
  	char	   *op;
  	char	   *rest;

  	Assert(IsA(block, InlineCodeBlock));

  	ereport(NOTICE, (errmsg("obl: inline body is [%s]", block->source_text)));
  	ereport(NOTICE,
  			(errmsg("obl: inline atomic flag is %s",
  					block->atomic ? "true" : "false")));

  	op = obl_split(block->source_text, &rest);
  	if (!obl_known(op))
  		ereport(ERROR,
  				(errcode(ERRCODE_SYNTAX_ERROR),
  				 errmsg("obl: unknown operation [%s]", op),
  				 errhint("The operations are sum, join and len.")));

  	ereport(NOTICE, (errmsg("obl: inline operation is %s with nothing to work on", op)));

  	PG_RETURN_VOID();
  }

  /*
   * The validator.  Called once, at creation time, with the oid of the new
   * function, unless the server has been told not to check function bodies.
   */
  Datum
  obl_validator(PG_FUNCTION_ARGS)
  {
  	Oid			fnoid = PG_GETARG_OID(0);
  	HeapTuple	proctup;
  	Form_pg_proc proc;
  	char	   *source;
  	char	   *op;
  	char	   *rest;

  	if (!CheckFunctionValidatorAccess(fcinfo->flinfo->fn_oid, fnoid))
  		PG_RETURN_VOID();

  	if (!check_function_bodies)
  	{
  		ereport(NOTICE,
  				(errmsg("obl: bodies are not being checked, so nothing to do")));
  		PG_RETURN_VOID();
  	}

  	proctup = SearchSysCache1(PROCOID, ObjectIdGetDatum(fnoid));
  	if (!HeapTupleIsValid(proctup))
  		elog(ERROR, "obl: no pg_proc row for function %u", fnoid);
  	proc = (Form_pg_proc) GETSTRUCT(proctup);
  	source = TextDatumGetCString(SysCacheGetAttrNotNull(PROCOID, proctup,
  														Anum_pg_proc_prosrc));

  	ereport(NOTICE, (errmsg("obl: validating %s", NameStr(proc->proname))));

  	if (proc->proretset)
  		ereport(ERROR,
  				(errcode(ERRCODE_FEATURE_NOT_SUPPORTED),
  				 errmsg("obl: a set returning function is not supported")));

  	op = obl_split(source, &rest);
  	if (!obl_known(op))
  		ereport(ERROR,
  				(errcode(ERRCODE_SYNTAX_ERROR),
  				 errmsg("obl: unknown operation [%s]", op),
  				 errhint("The operations are sum, join and len.")));

  	if (strcmp(op, "join") == 0 && rest[0] == '\0')
  		ereport(ERROR,
  				(errcode(ERRCODE_SYNTAX_ERROR),
  				 errmsg("obl: join needs a separator after it")));

  	ReleaseSysCache(proctup);
  	PG_RETURN_VOID();
  }
  OBLC
  cat > Makefile <<'OBLMK'
  MODULES = obl
  PG_CONFIG = pg_config
  PGXS := $(shell $(PG_CONFIG) --pgxs)
  include $(PGXS)
  OBLMK
goal: |
  The lab folder holds the language module from the lesson and its makefile. Read it, build it, install it, declare its three functions, register the language and call a function written in it.

  1. `module.txt` -- the line count of the module, the three information macros with their line numbers, the first line of every function it defines, how many lines use the system cache, the five lines that reach for the oid of a function or the text of a block, and the line count of the makefile
  2. `build.txt` -- how many commands make ran, the three files it produced, how many files the install put in place, and the mode and owner of the library
  3. `language.txt` -- how many of the module's functions have rows, those rows with their source name and library and return type and argument types, the refusal a zero argument function that returns an integer gets when it is offered as a handler, the language created from the three, its row with the owner and the two flags, which languages belong to an extension, and the refusal a function in a language that does not exist gets
  4. `calls.txt` -- the validator's notice and the create, everything the handler reported for a call and the row it returned, the function's own row with its arguments and result, the same function over two rows, and a function with three text arguments created and called
hints:
  - 'The three return types are fixed, and two of the three functions take an argument.'
  - 'A zero argument C function that returns an integer is a good function and not a handler, which is the refusal to capture.'
  - 'The notices a handler writes go to the standard error stream, so append both streams to the file.'
  - 'Everything the task creates has to be gone at the end, and the library is uninstalled last.'
solution: |
  cd /home/learner/lab/lh-t1
  rm -f module.txt build.txt language.txt calls.txt
  grep -c "" obl.c > module.txt
  grep -n "PG_FUNCTION_INFO_V1" obl.c >> module.txt
  grep -n "^obl_" obl.c >> module.txt
  grep -c "SearchSysCache1\|SysCacheGetAttrNotNull\|ReleaseSysCache" obl.c >> module.txt
  grep -n "fn_oid\|source_text\|PG_GETARG_OID" obl.c >> module.txt
  grep -c "" Makefile >> module.txt
  make > make.log 2>&1
  grep -c -E "^(gcc|clang)" make.log > build.txt
  ls -1 obl.o obl.so obl.bc >> build.txt
  sudo make install > install.log 2>&1
  grep -c "install -c" install.log >> build.txt
  stat -c '%a %U:%G' /usr/lib/postgresql/18/lib/obl.so >> build.txt
  Q="psql -w -X -d learner"
  $Q -q -c "create function obl_handler() returns language_handler as 'obl' language c" -c "create function obl_inline(internal) returns void as 'obl' language c" -c "create function obl_validator(oid) returns void as 'obl' language c" > /dev/null
  $Q -tAc "select count(*) from pg_proc where proname like 'obl#_%' escape '#'" > language.txt
  $Q -c "select proname, prosrc, probin, prorettype::regtype, proargtypes::regtype[] as args from pg_proc where proname like 'obl#_%' escape '#' order by 1" >> language.txt
  $Q -q -c "create function obl_notahandler() returns int as 'obl', 'obl_handler' language c" > /dev/null
  $Q -c "create language oblbad handler obl_notahandler" >> language.txt 2>&1
  $Q -q -c "drop function obl_notahandler()" > /dev/null
  $Q -c "create language oblang handler obl_handler inline obl_inline validator obl_validator" >> language.txt
  $Q -c "select lanname, lanowner::regrole as owner, lanispl, lanpltrusted from pg_language where lanname = 'oblang'" >> language.txt
  $Q -c "select l.lanname, e.extname from pg_language l left join pg_depend d on d.objid = l.oid and d.deptype = 'e' left join pg_extension e on e.oid = d.refobjid order by l.oid" >> language.txt
  $Q -c 'create function nof(int) returns int as $q$sum$q$ language nosuch' >> language.txt 2>&1
  $Q -c "create function osum(int, int) returns int as 'sum' language oblang" > calls.txt 2>&1
  $Q -c "select osum(2, 40)" >> calls.txt 2>&1
  $Q -c "select p.proname, l.lanname, p.prosrc, pg_get_function_arguments(p.oid) as args, pg_get_function_result(p.oid) as result from pg_proc p join pg_language l on l.oid = p.prolang where p.proname = 'osum'" >> calls.txt
  $Q -c "select osum(a, 10) from (values (1), (2)) t(a)" >> calls.txt 2>&1
  $Q -c "create function ojoin(text, text, text) returns text as 'join -' language oblang" >> calls.txt 2>&1
  $Q -c "select ojoin('a', 'b', 'c')" >> calls.txt 2>&1
  $Q -q -c "drop language oblang cascade" -c "drop function obl_handler()" -c "drop function obl_inline(internal)" -c "drop function obl_validator(oid)" > /dev/null 2>&1
  sudo make uninstall > /dev/null 2>&1
checks:
  - name: "the module"
    run: cd /home/learner/lab/lh-t1 && test -s module.txt && cat module.txt
    expect: |
      229
      21:PG_FUNCTION_INFO_V1(obl_handler);
      22:PG_FUNCTION_INFO_V1(obl_inline);
      23:PG_FUNCTION_INFO_V1(obl_validator);
      30:obl_split(const char *source, char **rest)
      52:obl_known(const char *op)
      64:obl_handler(PG_FUNCTION_ARGS)
      152:obl_inline(PG_FUNCTION_ARGS)
      182:obl_validator(PG_FUNCTION_ARGS)
      6
      66:	Oid			fnoid = fcinfo->flinfo->fn_oid;
      160:	ereport(NOTICE, (errmsg("obl: inline body is [%s]", block->source_text)));
      165:	op = obl_split(block->source_text, &rest);
      184:	Oid			fnoid = PG_GETARG_OID(0);
      191:	if (!CheckFunctionValidatorAccess(fcinfo->flinfo->fn_oid, fnoid))
      4
  - name: "the build"
    run: cd /home/learner/lab/lh-t1 && test -s build.txt && cat build.txt
    expect: |
      2
      obl.bc
      obl.o
      obl.so
      2
      755 root:root
  - name: "the language"
    run: cd /home/learner/lab/lh-t1 && test -s language.txt && cat language.txt
    expect: |
      3
          proname    |    prosrc     | probin |    prorettype    |       args       
      ---------------+---------------+--------+------------------+------------------
       obl_handler   | obl_handler   | obl    | language_handler | {}
       obl_inline    | obl_inline    | obl    | void             | [0:0]={internal}
       obl_validator | obl_validator | obl    | void             | [0:0]={oid}
      (3 rows)

      ERROR:  function obl_notahandler must return type language_handler
      CREATE LANGUAGE
       lanname |  owner  | lanispl | lanpltrusted 
      ---------+---------+---------+--------------
       oblang  | learner | t       | f
      (1 row)

       lanname  | extname 
      ----------+---------
       internal | 
       c        | 
       sql      | 
       plpgsql  | plpgsql
       oblang   | 
      (5 rows)

      ERROR:  language "nosuch" does not exist
  - name: "the calls"
    run: cd /home/learner/lab/lh-t1 && test -s calls.txt && cat calls.txt
    expect: |
      NOTICE:  obl: validating osum
      CREATE FUNCTION
      NOTICE:  obl: osum takes 2 argument(s) and returns integer
      NOTICE:  obl: body is [sum]
      NOTICE:  obl: argument 1 of type integer is [2]
      NOTICE:  obl: argument 2 of type integer is [40]
      NOTICE:  obl: result text is [42]
       osum 
      ------
         42
      (1 row)

       proname | lanname | prosrc |       args       | result  
      ---------+---------+--------+------------------+---------
       osum    | oblang  | sum    | integer, integer | integer
      (1 row)

      NOTICE:  obl: osum takes 2 argument(s) and returns integer
      NOTICE:  obl: body is [sum]
      NOTICE:  obl: argument 1 of type integer is [1]
      NOTICE:  obl: argument 2 of type integer is [10]
      NOTICE:  obl: result text is [11]
      NOTICE:  obl: osum takes 2 argument(s) and returns integer
      NOTICE:  obl: body is [sum]
      NOTICE:  obl: argument 1 of type integer is [2]
      NOTICE:  obl: argument 2 of type integer is [10]
      NOTICE:  obl: result text is [12]
       osum 
      ------
         11
         12
      (2 rows)

      NOTICE:  obl: validating ojoin
      CREATE FUNCTION
      NOTICE:  obl: ojoin takes 3 argument(s) and returns text
      NOTICE:  obl: body is [join -]
      NOTICE:  obl: argument 1 of type text is [a]
      NOTICE:  obl: argument 2 of type text is [b]
      NOTICE:  obl: argument 3 of type text is [c]
      NOTICE:  obl: result text is [a-b-c]
       ojoin 
      -------
       a-b-c
      (1 row)
```

```task
id: p-lang-values
title: "Nulls, types, the validator and a block"
folder: /home/learner/lab/lh-t2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/lh-t2
  cd /home/learner/lab/lh-t2
  rm -f nulls.txt types.txt validator.txt inline.txt
  rm -f obl.c Makefile make.log install.log obl.so obl.o obl.bc
  sudo rm -f /usr/lib/postgresql/18/lib/obl.so
  sudo rm -rf /usr/lib/postgresql/18/lib/bitcode/obl
  psql -w -X -d learner -q -c "drop language if exists oblang cascade" -c "drop language if exists oblsafe cascade" -c "drop language if exists oblni cascade" > /dev/null 2>&1
  psql -w -X -d learner -q -c "drop function if exists obl_handler()" -c "drop function if exists obl_inline(internal)" -c "drop function if exists obl_validator(oid)" -c "drop function if exists obl_notahandler()" > /dev/null 2>&1
  psql -w -X -d learner -q -c "drop schema if exists oblp cascade" > /dev/null 2>&1
  psql -w -X -d learner -q -c "drop owned by oblplain" -c "drop role if exists oblplain" > /dev/null 2>&1
  mysql learner -e "drop function if exists msql; drop function if exists mjs; drop function if exists mobl" > /dev/null 2>&1
  cat > obl.c <<'OBLC'
  /* obl.c -- a procedural language for the lesson on language handlers */

  #include "postgres.h"

  #include <ctype.h>

  #include "access/htup_details.h"
  #include "catalog/pg_proc.h"
  #include "catalog/pg_type.h"
  #include "fmgr.h"
  #include "funcapi.h"
  #include "lib/stringinfo.h"
  #include "nodes/parsenodes.h"
  #include "utils/builtins.h"
  #include "utils/guc.h"
  #include "utils/lsyscache.h"
  #include "utils/syscache.h"

  PG_MODULE_MAGIC;

  PG_FUNCTION_INFO_V1(obl_handler);
  PG_FUNCTION_INFO_V1(obl_inline);
  PG_FUNCTION_INFO_V1(obl_validator);

  /*
   * Split a body into its first word and the rest.  The first word is the
   * operation; what follows is the operation's own business.
   */
  static char *
  obl_split(const char *source, char **rest)
  {
  	char	   *op = pstrdup(source);
  	char	   *p = op;

  	while (*p && isspace((unsigned char) *p))
  		p++;
  	op = p;
  	while (*p && !isspace((unsigned char) *p))
  		p++;
  	if (*p)
  	{
  		*p = '\0';
  		p++;
  		while (*p && isspace((unsigned char) *p))
  			p++;
  	}
  	*rest = p;
  	return op;
  }

  static bool
  obl_known(const char *op)
  {
  	return (strcmp(op, "sum") == 0 ||
  			strcmp(op, "join") == 0 ||
  			strcmp(op, "len") == 0);
  }

  /*
   * The call handler.  The server has already evaluated the arguments and
   * knows the declared types; everything else is ours.
   */
  Datum
  obl_handler(PG_FUNCTION_ARGS)
  {
  	Oid			fnoid = fcinfo->flinfo->fn_oid;
  	HeapTuple	proctup;
  	Form_pg_proc proc;
  	char	   *source;
  	char	   *op;
  	char	   *rest;
  	StringInfoData result;
  	int64		total = 0;
  	int			i;
  	Oid			rettype;
  	Oid			infunc;
  	Oid			typioparam;
  	Datum		converted;

  	proctup = SearchSysCache1(PROCOID, ObjectIdGetDatum(fnoid));
  	if (!HeapTupleIsValid(proctup))
  		elog(ERROR, "obl: no pg_proc row for function %u", fnoid);
  	proc = (Form_pg_proc) GETSTRUCT(proctup);
  	source = TextDatumGetCString(SysCacheGetAttrNotNull(PROCOID, proctup,
  														Anum_pg_proc_prosrc));
  	rettype = proc->prorettype;

  	ereport(NOTICE,
  			(errmsg("obl: %s takes %d argument(s) and returns %s",
  					NameStr(proc->proname), proc->pronargs,
  					format_type_be(rettype))));
  	ereport(NOTICE, (errmsg("obl: body is [%s]", source)));

  	op = obl_split(source, &rest);
  	initStringInfo(&result);

  	for (i = 0; i < proc->pronargs; i++)
  	{
  		Oid			argtype = proc->proargtypes.values[i];
  		Oid			outfunc;
  		bool		varlena;
  		char	   *value;

  		if (PG_ARGISNULL(i))
  		{
  			ereport(NOTICE,
  					(errmsg("obl: argument %d of type %s is null", i + 1,
  							format_type_be(argtype))));
  			continue;
  		}

  		getTypeOutputInfo(argtype, &outfunc, &varlena);
  		value = OidOutputFunctionCall(outfunc, PG_GETARG_DATUM(i));
  		ereport(NOTICE,
  				(errmsg("obl: argument %d of type %s is [%s]", i + 1,
  						format_type_be(argtype), value)));

  		if (strcmp(op, "sum") == 0)
  			total += strtoll(value, NULL, 10);
  		else if (strcmp(op, "join") == 0)
  		{
  			if (result.len > 0)
  				appendStringInfoString(&result, rest);
  			appendStringInfoString(&result, value);
  		}
  		else if (strcmp(op, "len") == 0 && i == 0)
  			appendStringInfo(&result, "%d", (int) strlen(value));
  	}

  	if (strcmp(op, "sum") == 0)
  		appendStringInfo(&result, INT64_FORMAT, total);
  	else if (!obl_known(op))
  		ereport(ERROR,
  				(errcode(ERRCODE_SYNTAX_ERROR),
  				 errmsg("obl: unknown operation [%s]", op),
  				 errhint("The operations are sum, join and len.")));

  	ereport(NOTICE, (errmsg("obl: result text is [%s]", result.data)));

  	getTypeInputInfo(rettype, &infunc, &typioparam);
  	converted = OidInputFunctionCall(infunc, result.data, typioparam, -1);

  	ReleaseSysCache(proctup);
  	PG_RETURN_DATUM(converted);
  }

  /*
   * The inline handler.  There is no pg_proc row and there are no arguments:
   * the whole input is the text of the block.
   */
  Datum
  obl_inline(PG_FUNCTION_ARGS)
  {
  	InlineCodeBlock *block = (InlineCodeBlock *) DatumGetPointer(PG_GETARG_DATUM(0));
  	char	   *op;
  	char	   *rest;

  	Assert(IsA(block, InlineCodeBlock));

  	ereport(NOTICE, (errmsg("obl: inline body is [%s]", block->source_text)));
  	ereport(NOTICE,
  			(errmsg("obl: inline atomic flag is %s",
  					block->atomic ? "true" : "false")));

  	op = obl_split(block->source_text, &rest);
  	if (!obl_known(op))
  		ereport(ERROR,
  				(errcode(ERRCODE_SYNTAX_ERROR),
  				 errmsg("obl: unknown operation [%s]", op),
  				 errhint("The operations are sum, join and len.")));

  	ereport(NOTICE, (errmsg("obl: inline operation is %s with nothing to work on", op)));

  	PG_RETURN_VOID();
  }

  /*
   * The validator.  Called once, at creation time, with the oid of the new
   * function, unless the server has been told not to check function bodies.
   */
  Datum
  obl_validator(PG_FUNCTION_ARGS)
  {
  	Oid			fnoid = PG_GETARG_OID(0);
  	HeapTuple	proctup;
  	Form_pg_proc proc;
  	char	   *source;
  	char	   *op;
  	char	   *rest;

  	if (!CheckFunctionValidatorAccess(fcinfo->flinfo->fn_oid, fnoid))
  		PG_RETURN_VOID();

  	if (!check_function_bodies)
  	{
  		ereport(NOTICE,
  				(errmsg("obl: bodies are not being checked, so nothing to do")));
  		PG_RETURN_VOID();
  	}

  	proctup = SearchSysCache1(PROCOID, ObjectIdGetDatum(fnoid));
  	if (!HeapTupleIsValid(proctup))
  		elog(ERROR, "obl: no pg_proc row for function %u", fnoid);
  	proc = (Form_pg_proc) GETSTRUCT(proctup);
  	source = TextDatumGetCString(SysCacheGetAttrNotNull(PROCOID, proctup,
  														Anum_pg_proc_prosrc));

  	ereport(NOTICE, (errmsg("obl: validating %s", NameStr(proc->proname))));

  	if (proc->proretset)
  		ereport(ERROR,
  				(errcode(ERRCODE_FEATURE_NOT_SUPPORTED),
  				 errmsg("obl: a set returning function is not supported")));

  	op = obl_split(source, &rest);
  	if (!obl_known(op))
  		ereport(ERROR,
  				(errcode(ERRCODE_SYNTAX_ERROR),
  				 errmsg("obl: unknown operation [%s]", op),
  				 errhint("The operations are sum, join and len.")));

  	if (strcmp(op, "join") == 0 && rest[0] == '\0')
  		ereport(ERROR,
  				(errcode(ERRCODE_SYNTAX_ERROR),
  				 errmsg("obl: join needs a separator after it")));

  	ReleaseSysCache(proctup);
  	PG_RETURN_VOID();
  }
  OBLC
  cat > Makefile <<'OBLMK'
  MODULES = obl
  PG_CONFIG = pg_config
  PGXS := $(shell $(PG_CONFIG) --pgxs)
  include $(PGXS)
  OBLMK
goal: |
  The same module and language again, this time for what the server decides before the handler runs and what the handler has to decide for itself.

  1. `nulls.txt` -- how many files the install put in place, what the handler reported for a null argument to a function that is not strict and what it returned, what a strict function with the same arguments returns, and the flag on both functions
  2. `types.txt` -- the same body declared as returning text with the result it produced, and the same body declared as returning a boolean with everything the handler reported and the error that ended it
  3. `validator.txt` -- the three refusals the validator makes at creation time, what it says and what the server does when bodies are not being checked, where the complaint arrives instead, and the setting in a new session
  4. `inline.txt` -- a block of code outside a transaction and the same block inside one with the flag each got, a block whose operation does not exist, and a language registered with neither an inline handler nor a validator with what each of those two omissions costs
hints:
  - 'A function is declared strict with the word strict after the language, and the proof is that nothing was reported at all.'
  - 'The boolean case fails in the type system rather than in the language, so keep the whole of it including the notices.'
  - 'Two -c arguments run in the same session, which is how a setting and a create go together.'
  - 'A language with no inline handler is registered with the handler clause alone.'
solution: |
  cd /home/learner/lab/lh-t2
  rm -f nulls.txt types.txt validator.txt inline.txt
  make > make.log 2>&1
  sudo make install > install.log 2>&1
  Q="psql -w -X -d learner"
  $Q -q -c "create function obl_handler() returns language_handler as 'obl' language c" -c "create function obl_inline(internal) returns void as 'obl' language c" -c "create function obl_validator(oid) returns void as 'obl' language c" -c "create language oblang handler obl_handler inline obl_inline validator obl_validator" > /dev/null 2>&1
  $Q -q -c "create function osum(int, int) returns int as 'sum' language oblang" -c "create function osums(int, int) returns int as 'sum' language oblang strict" > /dev/null 2>&1
  grep -c "install -c" install.log > nulls.txt
  $Q -c "select osum(1, null)" >> nulls.txt 2>&1
  $Q -c "select osums(1, null) is null as result_is_null" >> nulls.txt 2>&1
  $Q -c "select proname, proisstrict from pg_proc where proname in ('osum', 'osums') order by 1" >> nulls.txt
  $Q -q -c "create function osumt(int, int) returns text as 'sum' language oblang" -c "create function osumb(int, int) returns boolean as 'sum' language oblang" > /dev/null 2>&1
  $Q -c "select osumt(2, 40) || ' and nothing else' as joined" > types.txt 2>&1
  $Q -c "select osumb(2, 40)" >> types.txt 2>&1
  $Q -c "create function obad(int) returns int as 'multiply' language oblang" > validator.txt 2>&1
  $Q -c "create function obadjoin(text) returns text as 'join' language oblang" >> validator.txt 2>&1
  $Q -c "create function oset(int) returns setof int as 'sum' language oblang" >> validator.txt 2>&1
  $Q -c "set check_function_bodies = off" -c "create function obad2(int) returns int as 'multiply' language oblang" >> validator.txt 2>&1
  $Q -c "select obad2(1)" >> validator.txt 2>&1
  $Q -c "show check_function_bodies" >> validator.txt
  $Q -c "do 'sum' language oblang" > inline.txt 2>&1
  $Q -c "begin" -c "do 'len' language oblang" -c "commit" >> inline.txt 2>&1
  $Q -c "do 'nonsense' language oblang" >> inline.txt 2>&1
  $Q -q -c "create language oblni handler obl_handler" > /dev/null
  $Q -c "do 'sum' language oblni" >> inline.txt 2>&1
  $Q -c "create function obad3(int) returns int as 'multiply' language oblni" >> inline.txt 2>&1
  $Q -c "select obad3(1)" >> inline.txt 2>&1
  $Q -q -c "drop language oblni cascade" -c "drop language oblang cascade" -c "drop function obl_handler()" -c "drop function obl_inline(internal)" -c "drop function obl_validator(oid)" > /dev/null 2>&1
  sudo make uninstall > /dev/null 2>&1
checks:
  - name: "the nulls"
    run: cd /home/learner/lab/lh-t2 && test -s nulls.txt && cat nulls.txt
    expect: |
      2
      NOTICE:  obl: osum takes 2 argument(s) and returns integer
      NOTICE:  obl: body is [sum]
      NOTICE:  obl: argument 1 of type integer is [1]
      NOTICE:  obl: argument 2 of type integer is null
      NOTICE:  obl: result text is [1]
       osum 
      ------
          1
      (1 row)

       result_is_null 
      ----------------
       t
      (1 row)

       proname | proisstrict 
      ---------+-------------
       osum    | f
       osums   | t
      (2 rows)
  - name: "the types"
    run: cd /home/learner/lab/lh-t2 && test -s types.txt && cat types.txt
    expect: |
      NOTICE:  obl: osumt takes 2 argument(s) and returns text
      NOTICE:  obl: body is [sum]
      NOTICE:  obl: argument 1 of type integer is [2]
      NOTICE:  obl: argument 2 of type integer is [40]
      NOTICE:  obl: result text is [42]
             joined        
      ---------------------
       42 and nothing else
      (1 row)

      NOTICE:  obl: osumb takes 2 argument(s) and returns boolean
      NOTICE:  obl: body is [sum]
      NOTICE:  obl: argument 1 of type integer is [2]
      NOTICE:  obl: argument 2 of type integer is [40]
      NOTICE:  obl: result text is [42]
      ERROR:  invalid input syntax for type boolean: "42"
  - name: "the validator"
    run: cd /home/learner/lab/lh-t2 && test -s validator.txt && cat validator.txt
    expect: |
      NOTICE:  obl: validating obad
      ERROR:  obl: unknown operation [multiply]
      HINT:  The operations are sum, join and len.
      NOTICE:  obl: validating obadjoin
      ERROR:  obl: join needs a separator after it
      NOTICE:  obl: validating oset
      ERROR:  obl: a set returning function is not supported
      SET
      NOTICE:  obl: bodies are not being checked, so nothing to do
      CREATE FUNCTION
      NOTICE:  obl: obad2 takes 1 argument(s) and returns integer
      NOTICE:  obl: body is [multiply]
      NOTICE:  obl: argument 1 of type integer is [1]
      ERROR:  obl: unknown operation [multiply]
      HINT:  The operations are sum, join and len.
       check_function_bodies 
      -----------------------
       on
      (1 row)
  - name: "the inline blocks"
    run: cd /home/learner/lab/lh-t2 && test -s inline.txt && cat inline.txt
    expect: |
      NOTICE:  obl: inline body is [sum]
      NOTICE:  obl: inline atomic flag is false
      NOTICE:  obl: inline operation is sum with nothing to work on
      DO
      BEGIN
      NOTICE:  obl: inline body is [len]
      NOTICE:  obl: inline atomic flag is true
      NOTICE:  obl: inline operation is len with nothing to work on
      DO
      COMMIT
      NOTICE:  obl: inline body is [nonsense]
      NOTICE:  obl: inline atomic flag is false
      ERROR:  obl: unknown operation [nonsense]
      HINT:  The operations are sum, join and len.
      ERROR:  language "oblni" does not support inline code execution
      CREATE FUNCTION
      NOTICE:  obl: obad3 takes 1 argument(s) and returns integer
      NOTICE:  obl: body is [multiply]
      NOTICE:  obl: argument 1 of type integer is [1]
      ERROR:  obl: unknown operation [multiply]
      HINT:  The operations are sum, join and len.
```

```task
id: p-lang-trusted
title: "Trust, dependencies and the other engines"
folder: /home/learner/lab/lh-t3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/lh-t3
  cd /home/learner/lab/lh-t3
  rm -f trusted.txt depends.txt others.txt gone.txt
  rm -f obl.c Makefile make.log install.log obl.so obl.o obl.bc
  rm -f lh.db lh.db-wal lh.db-shm
  sudo rm -f /usr/lib/postgresql/18/lib/obl.so
  sudo rm -rf /usr/lib/postgresql/18/lib/bitcode/obl
  psql -w -X -d learner -q -c "drop language if exists oblang cascade" -c "drop language if exists oblsafe cascade" -c "drop language if exists oblni cascade" > /dev/null 2>&1
  psql -w -X -d learner -q -c "drop function if exists obl_handler()" -c "drop function if exists obl_inline(internal)" -c "drop function if exists obl_validator(oid)" -c "drop function if exists obl_notahandler()" > /dev/null 2>&1
  psql -w -X -d learner -q -c "drop schema if exists oblp cascade" > /dev/null 2>&1
  psql -w -X -d learner -q -c "drop owned by oblplain" -c "drop role if exists oblplain" > /dev/null 2>&1
  mysql learner -e "drop function if exists msql; drop function if exists mjs; drop function if exists mobl" > /dev/null 2>&1
  cat > obl.c <<'OBLC'
  /* obl.c -- a procedural language for the lesson on language handlers */

  #include "postgres.h"

  #include <ctype.h>

  #include "access/htup_details.h"
  #include "catalog/pg_proc.h"
  #include "catalog/pg_type.h"
  #include "fmgr.h"
  #include "funcapi.h"
  #include "lib/stringinfo.h"
  #include "nodes/parsenodes.h"
  #include "utils/builtins.h"
  #include "utils/guc.h"
  #include "utils/lsyscache.h"
  #include "utils/syscache.h"

  PG_MODULE_MAGIC;

  PG_FUNCTION_INFO_V1(obl_handler);
  PG_FUNCTION_INFO_V1(obl_inline);
  PG_FUNCTION_INFO_V1(obl_validator);

  /*
   * Split a body into its first word and the rest.  The first word is the
   * operation; what follows is the operation's own business.
   */
  static char *
  obl_split(const char *source, char **rest)
  {
  	char	   *op = pstrdup(source);
  	char	   *p = op;

  	while (*p && isspace((unsigned char) *p))
  		p++;
  	op = p;
  	while (*p && !isspace((unsigned char) *p))
  		p++;
  	if (*p)
  	{
  		*p = '\0';
  		p++;
  		while (*p && isspace((unsigned char) *p))
  			p++;
  	}
  	*rest = p;
  	return op;
  }

  static bool
  obl_known(const char *op)
  {
  	return (strcmp(op, "sum") == 0 ||
  			strcmp(op, "join") == 0 ||
  			strcmp(op, "len") == 0);
  }

  /*
   * The call handler.  The server has already evaluated the arguments and
   * knows the declared types; everything else is ours.
   */
  Datum
  obl_handler(PG_FUNCTION_ARGS)
  {
  	Oid			fnoid = fcinfo->flinfo->fn_oid;
  	HeapTuple	proctup;
  	Form_pg_proc proc;
  	char	   *source;
  	char	   *op;
  	char	   *rest;
  	StringInfoData result;
  	int64		total = 0;
  	int			i;
  	Oid			rettype;
  	Oid			infunc;
  	Oid			typioparam;
  	Datum		converted;

  	proctup = SearchSysCache1(PROCOID, ObjectIdGetDatum(fnoid));
  	if (!HeapTupleIsValid(proctup))
  		elog(ERROR, "obl: no pg_proc row for function %u", fnoid);
  	proc = (Form_pg_proc) GETSTRUCT(proctup);
  	source = TextDatumGetCString(SysCacheGetAttrNotNull(PROCOID, proctup,
  														Anum_pg_proc_prosrc));
  	rettype = proc->prorettype;

  	ereport(NOTICE,
  			(errmsg("obl: %s takes %d argument(s) and returns %s",
  					NameStr(proc->proname), proc->pronargs,
  					format_type_be(rettype))));
  	ereport(NOTICE, (errmsg("obl: body is [%s]", source)));

  	op = obl_split(source, &rest);
  	initStringInfo(&result);

  	for (i = 0; i < proc->pronargs; i++)
  	{
  		Oid			argtype = proc->proargtypes.values[i];
  		Oid			outfunc;
  		bool		varlena;
  		char	   *value;

  		if (PG_ARGISNULL(i))
  		{
  			ereport(NOTICE,
  					(errmsg("obl: argument %d of type %s is null", i + 1,
  							format_type_be(argtype))));
  			continue;
  		}

  		getTypeOutputInfo(argtype, &outfunc, &varlena);
  		value = OidOutputFunctionCall(outfunc, PG_GETARG_DATUM(i));
  		ereport(NOTICE,
  				(errmsg("obl: argument %d of type %s is [%s]", i + 1,
  						format_type_be(argtype), value)));

  		if (strcmp(op, "sum") == 0)
  			total += strtoll(value, NULL, 10);
  		else if (strcmp(op, "join") == 0)
  		{
  			if (result.len > 0)
  				appendStringInfoString(&result, rest);
  			appendStringInfoString(&result, value);
  		}
  		else if (strcmp(op, "len") == 0 && i == 0)
  			appendStringInfo(&result, "%d", (int) strlen(value));
  	}

  	if (strcmp(op, "sum") == 0)
  		appendStringInfo(&result, INT64_FORMAT, total);
  	else if (!obl_known(op))
  		ereport(ERROR,
  				(errcode(ERRCODE_SYNTAX_ERROR),
  				 errmsg("obl: unknown operation [%s]", op),
  				 errhint("The operations are sum, join and len.")));

  	ereport(NOTICE, (errmsg("obl: result text is [%s]", result.data)));

  	getTypeInputInfo(rettype, &infunc, &typioparam);
  	converted = OidInputFunctionCall(infunc, result.data, typioparam, -1);

  	ReleaseSysCache(proctup);
  	PG_RETURN_DATUM(converted);
  }

  /*
   * The inline handler.  There is no pg_proc row and there are no arguments:
   * the whole input is the text of the block.
   */
  Datum
  obl_inline(PG_FUNCTION_ARGS)
  {
  	InlineCodeBlock *block = (InlineCodeBlock *) DatumGetPointer(PG_GETARG_DATUM(0));
  	char	   *op;
  	char	   *rest;

  	Assert(IsA(block, InlineCodeBlock));

  	ereport(NOTICE, (errmsg("obl: inline body is [%s]", block->source_text)));
  	ereport(NOTICE,
  			(errmsg("obl: inline atomic flag is %s",
  					block->atomic ? "true" : "false")));

  	op = obl_split(block->source_text, &rest);
  	if (!obl_known(op))
  		ereport(ERROR,
  				(errcode(ERRCODE_SYNTAX_ERROR),
  				 errmsg("obl: unknown operation [%s]", op),
  				 errhint("The operations are sum, join and len.")));

  	ereport(NOTICE, (errmsg("obl: inline operation is %s with nothing to work on", op)));

  	PG_RETURN_VOID();
  }

  /*
   * The validator.  Called once, at creation time, with the oid of the new
   * function, unless the server has been told not to check function bodies.
   */
  Datum
  obl_validator(PG_FUNCTION_ARGS)
  {
  	Oid			fnoid = PG_GETARG_OID(0);
  	HeapTuple	proctup;
  	Form_pg_proc proc;
  	char	   *source;
  	char	   *op;
  	char	   *rest;

  	if (!CheckFunctionValidatorAccess(fcinfo->flinfo->fn_oid, fnoid))
  		PG_RETURN_VOID();

  	if (!check_function_bodies)
  	{
  		ereport(NOTICE,
  				(errmsg("obl: bodies are not being checked, so nothing to do")));
  		PG_RETURN_VOID();
  	}

  	proctup = SearchSysCache1(PROCOID, ObjectIdGetDatum(fnoid));
  	if (!HeapTupleIsValid(proctup))
  		elog(ERROR, "obl: no pg_proc row for function %u", fnoid);
  	proc = (Form_pg_proc) GETSTRUCT(proctup);
  	source = TextDatumGetCString(SysCacheGetAttrNotNull(PROCOID, proctup,
  														Anum_pg_proc_prosrc));

  	ereport(NOTICE, (errmsg("obl: validating %s", NameStr(proc->proname))));

  	if (proc->proretset)
  		ereport(ERROR,
  				(errcode(ERRCODE_FEATURE_NOT_SUPPORTED),
  				 errmsg("obl: a set returning function is not supported")));

  	op = obl_split(source, &rest);
  	if (!obl_known(op))
  		ereport(ERROR,
  				(errcode(ERRCODE_SYNTAX_ERROR),
  				 errmsg("obl: unknown operation [%s]", op),
  				 errhint("The operations are sum, join and len.")));

  	if (strcmp(op, "join") == 0 && rest[0] == '\0')
  		ereport(ERROR,
  				(errcode(ERRCODE_SYNTAX_ERROR),
  				 errmsg("obl: join needs a separator after it")));

  	ReleaseSysCache(proctup);
  	PG_RETURN_VOID();
  }
  OBLC
  cat > Makefile <<'OBLMK'
  MODULES = obl
  PG_CONFIG = pg_config
  PGXS := $(shell $(PG_CONFIG) --pgxs)
  include $(PGXS)
  OBLMK
goal: |
  The language one last time, for who may write in it and what depends on it, then the same question in the other two engines, then the proof that nothing is left.

  1. `trusted.txt` -- how many files the install put in place, the refusal a role that is not a superuser gets for a function in the untrusted language, the refusal the grant that would fix it gets with its detail, the trusted language created from the same three functions, both rows with the flag and the privileges, and the same role creating and calling a function in the trusted one
  2. `depends.txt` -- how many objects depend on the language's row, the refusal the drop gets with the functions named, the same list out of the dependency catalogue, and what the cascade reported
  3. `others.txt` -- the MySQL function in SQL with its result, the catalogue rows for a function in a language this build cannot run and one in a language that does not exist anywhere, what calling each of them says, the refusal the compiled route gets, the SQLite answer to a create function statement, how many functions it has and how they divide by kind
  4. `gone.txt` -- the languages left, the functions left in the public schema, the role, the routines in the other engine, the files in the folder after a clean, and the server processes
hints:
  - 'A role with login and a password connects over loopback, and the lab password is the one in the setup.'
  - 'A schema of its own is the easiest way to let a role that is not a superuser create anything.'
  - 'The dependency rows for a language are the ones whose referenced class is the language catalogue.'
  - 'The MySQL language clause takes any name at all, which is the reading worth having.'
solution: |
  cd /home/learner/lab/lh-t3
  rm -f trusted.txt depends.txt others.txt gone.txt
  make > make.log 2>&1
  sudo make install > install.log 2>&1
  Q="psql -w -X -d learner"
  P="psql -w -X -h 127.0.0.1 -d learner -U oblplain"
  $Q -q -c "create function obl_handler() returns language_handler as 'obl' language c" -c "create function obl_inline(internal) returns void as 'obl' language c" -c "create function obl_validator(oid) returns void as 'obl' language c" -c "create language oblang handler obl_handler inline obl_inline validator obl_validator" > /dev/null 2>&1
  $Q -q -c "create function osum(int, int) returns int as 'sum' language oblang" -c "create function olen(text) returns int as 'len' language oblang" > /dev/null 2>&1
  $Q -q -c "create role oblplain login password 'labpass'" -c "create schema oblp authorization oblplain" > /dev/null
  grep -c "install -c" install.log > trusted.txt
  PGPASSWORD=labpass $P -c "create function oblp.p1(int) returns int as 'sum' language oblang" >> trusted.txt 2>&1
  $Q -c "grant usage on language oblang to oblplain" >> trusted.txt 2>&1
  $Q -c "create trusted language oblsafe handler obl_handler inline obl_inline validator obl_validator" >> trusted.txt
  $Q -c "select lanname, lanpltrusted, lanacl from pg_language where lanname like 'obl%' order by 1" >> trusted.txt
  PGPASSWORD=labpass $P -c "create function oblp.p1(int) returns int as 'sum' language oblsafe" >> trusted.txt 2>&1
  PGPASSWORD=labpass $P -c "select oblp.p1(5)" >> trusted.txt 2>&1
  $Q -tAc "select count(*) from pg_depend where refclassid = 'pg_language'::regclass and refobjid = (select oid from pg_language where lanname = 'oblang')" > depends.txt
  $Q -c "drop language oblang" >> depends.txt 2>&1
  $Q -c "select pg_describe_object(classid, objid, objsubid) as depends_on_oblang from pg_depend where refclassid = 'pg_language'::regclass and refobjid = (select oid from pg_language where lanname = 'oblang') order by 1" >> depends.txt
  $Q -c "drop language oblang cascade" >> depends.txt 2>&1
  mysql learner -e "create function msql(a int) returns int deterministic language sql return a + 1" > others.txt 2>&1
  mysql learner -e "select msql(41) as r" >> others.txt 2>&1
  mysql learner -e "create function mjs(a int) returns int deterministic language js as 'return a;'" >> others.txt 2>&1
  mysql learner -e "create function mobl(a int) returns int deterministic language oblang as 'sum'" >> others.txt 2>&1
  mysql learner -e "select routine_name, external_language, routine_body, routine_definition from information_schema.routines where routine_schema = 'learner' order by 1" >> others.txt 2>&1
  mysql learner -e "select mjs(1) as r" >> others.txt 2>&1
  mysql learner -e "select mobl(1) as r" >> others.txt 2>&1
  mysql learner -e "create function cobl returns integer soname 'obl.so'" >> others.txt 2>&1
  sqlite3 lh.db "create function f(a) returns int as 'sum'" >> others.txt 2>&1
  sqlite3 lh.db "select count(*) as functions from pragma_function_list" >> others.txt
  sqlite3 lh.db "select type, count(*) as n from pragma_function_list group by 1 order by 1" >> others.txt
  $Q -q -c "drop language oblsafe cascade" -c "drop schema oblp cascade" -c "drop owned by oblplain" -c "drop role oblplain" > /dev/null 2>&1
  $Q -q -c "drop function obl_handler()" -c "drop function obl_inline(internal)" -c "drop function obl_validator(oid)" > /dev/null 2>&1
  mysql learner -e "drop function msql; drop function mjs; drop function mobl" > /dev/null 2>&1
  $Q -tAc "select count(*) as languages from pg_language" > gone.txt
  $Q -tAc "select count(*) as functions_in_public from pg_proc where pronamespace = 'public'::regnamespace" >> gone.txt
  $Q -tAc "select count(*) as roles_left from pg_roles where rolname = 'oblplain'" >> gone.txt
  mysql learner -N -e "select count(*) from information_schema.routines where routine_schema = 'learner'" >> gone.txt
  /bin/rm -f lh.db
  make clean > /dev/null 2>&1
  ls -1 >> gone.txt
  pgrep -c -x postgres >> gone.txt
  sudo make uninstall > /dev/null 2>&1
checks:
  - name: "the trusted language"
    run: cd /home/learner/lab/lh-t3 && test -s trusted.txt && cat trusted.txt
    expect: |
      2
      ERROR:  permission denied for language oblang
      ERROR:  language "oblang" is not trusted
      DETAIL:  GRANT and REVOKE are not allowed on untrusted languages, because only superusers can use untrusted languages.
      CREATE LANGUAGE
       lanname | lanpltrusted | lanacl 
      ---------+--------------+--------
       oblang  | f            | 
       oblsafe | t            | 
      (2 rows)

      NOTICE:  obl: validating p1
      CREATE FUNCTION
      NOTICE:  obl: p1 takes 1 argument(s) and returns integer
      NOTICE:  obl: body is [sum]
      NOTICE:  obl: argument 1 of type integer is [5]
      NOTICE:  obl: result text is [5]
       p1 
      ----
        5
      (1 row)
  - name: "the dependencies"
    run: cd /home/learner/lab/lh-t3 && test -s depends.txt && cat depends.txt
    expect: |
      2
      ERROR:  cannot drop language oblang because other objects depend on it
      DETAIL:  function osum(integer,integer) depends on language oblang
      function olen(text) depends on language oblang
      HINT:  Use DROP ... CASCADE to drop the dependent objects too.
             depends_on_oblang        
      --------------------------------
       function olen(text)
       function osum(integer,integer)
      (2 rows)

      NOTICE:  drop cascades to 2 other objects
      DETAIL:  drop cascades to function osum(integer,integer)
      drop cascades to function olen(text)
      DROP LANGUAGE
  - name: "the other engines"
    run: cd /home/learner/lab/lh-t3 && test -s others.txt && cat others.txt
    expect: |
      r
      42
      ROUTINE_NAME	EXTERNAL_LANGUAGE	ROUTINE_BODY	ROUTINE_DEFINITION
      mjs	JS	EXTERNAL	return a;
      mobl	OBLANG	EXTERNAL	sum
      msql	SQL	SQL	return a + 1
      ERROR 6001 (HY000) at line 1: Language component: Not available.
      ERROR 6001 (HY000) at line 1: Language component: Not available.
      ERROR 1126 (HY000) at line 1: Can't open shared library 'obl.so' (errno: 11 /usr/lib/mysql/plugin/obl.so: cannot open shared object file: No such file or directory)
      Error: in prepare, near "function": syntax error
        create function f(a) returns int as 'sum'
               ^--- error here
      211
      a|1
      s|180
      w|30
  - name: "what is left"
    run: cd /home/learner/lab/lh-t3 && test -s gone.txt && cat gone.txt
    expect: |
      4
      0
      0
      0
      Makefile
      depends.txt
      gone.txt
      install.log
      make.log
      obl.c
      others.txt
      trusted.txt
      9
```
