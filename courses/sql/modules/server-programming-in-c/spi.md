---
id: spi
title: "SPI"
summary: "The server programming interface is how C runs SQL: connect, execute, read the rows out of two global variables, disconnect. Plus what the read only flag means, which plan survives, and the one place a commit is allowed."
minutes: 45
objectives:
  - "Run a query from C with SPI and read a value out of the result."
  - "Pass a parameter instead of pasting one in, and quote an identifier that is not yours."
  - "Prepare a plan once and keep it for the life of the process."
  - "Say what the read only flag does and what it does not."
  - "Commit from inside a procedure, and say why a function may not."
---

The lesson before this one put our code on the path of every statement. This one is about the other direction: our code, already inside the server, wanting to run SQL of its own.

The interface for that has been there since the beginning and it is small. Connect, execute a string, read the rows out of two global variables, disconnect. It is called the server programming interface, which is a grand name for about sixty functions, and everything in this lesson is five of them.

It is also the interface every procedural language is built on. A plpgsql function that runs a query is C code calling SPI_execute with the string plpgsql built, and the cached plan behind a plpgsql statement is an SPI plan. So this lesson is both how to run SQL from a module of your own and what the language you have been writing all along does for a living.

The lab is one module of about two hundred lines with six entry points, built and installed into the course cluster rather than one of our own, because nothing here needs the server log. The course MySQL server and a SQLite file come in at the end.

## What the interface is

One header, and this is the whole of it:

```console runnable
$ S=$(pg_config --includedir-server); grep -c '' $S/executor/spi.h
207
```

```console runnable
$ S=$(pg_config --includedir-server); grep -o "SPI_[a-z_]*(" $S/executor/spi.h | sort -u | sed 's/($//' | tr '\n' ' '; echo
SPI_commit SPI_commit_and_chain SPI_connect SPI_connect_ext SPI_copytuple SPI_cursor_close SPI_cursor_fetch SPI_cursor_find SPI_cursor_move SPI_cursor_open SPI_cursor_open_with_args SPI_cursor_open_with_paramlist SPI_cursor_parse_open SPI_exec SPI_execp SPI_execute SPI_execute_extended SPI_execute_plan SPI_execute_plan_extended SPI_execute_plan_with_paramlist SPI_execute_snapshot SPI_execute_with_args SPI_finish SPI_fname SPI_fnumber SPI_freeplan SPI_freetuple SPI_freetuptable SPI_getargcount SPI_getargtypeid SPI_getbinval SPI_getnspname SPI_getrelname SPI_gettype SPI_gettypeid SPI_getvalue SPI_inside_nonatomic_context SPI_is_cursor_plan SPI_keepplan SPI_modifytuple SPI_palloc SPI_pfree SPI_plan_get_cached_plan SPI_plan_get_plan_sources SPI_plan_is_valid SPI_prepare SPI_prepare_cursor SPI_prepare_extended SPI_prepare_params SPI_register_relation SPI_register_trigger_data SPI_repalloc SPI_result_code_string SPI_returntuple SPI_rollback SPI_rollback_and_chain SPI_saveplan SPI_scroll_cursor_fetch SPI_scroll_cursor_move SPI_start_transaction SPI_unregister_relation 
```

Sixty one functions, which group into four families. The execute family runs a string. The prepare and plan family turns a string into a plan you can run again. The cursor family runs a plan a few rows at a time. And the small ones around them read a value out of a result, allocate memory that survives, or ask what a plan is.

Three of the names are not functions at all:

```console runnable
$ S=$(pg_config --includedir-server); grep -n "PGDLLIMPORT" $S/executor/spi.h
104:extern PGDLLIMPORT uint64 SPI_processed;
105:extern PGDLLIMPORT SPITupleTable *SPI_tuptable;
106:extern PGDLLIMPORT int SPI_result;
```

Those are how a result comes back. There is no result object and no handle: you call SPI_execute and then read the globals, which are this process's, and are overwritten by the next call. It is an interface from 1996 and it shows, and it has survived unchanged for long enough that every extension in the world uses it.

The return value of an execute is one of these:

```console runnable
$ S=$(pg_config --includedir-server); grep -o "SPI_OK_[A-Z]*" $S/executor/spi.h | sort -u | tr '\n' ' '; echo
SPI_OK_CONNECT SPI_OK_CURSOR SPI_OK_DELETE SPI_OK_FETCH SPI_OK_FINISH SPI_OK_INSERT SPI_OK_MERGE SPI_OK_REL SPI_OK_REWRITTEN SPI_OK_SELECT SPI_OK_SELINTO SPI_OK_TD SPI_OK_UPDATE SPI_OK_UTILITY 
```

A select that returned rows is one code, an insert is another, a statement that the rewriter turned into something else is another, and a utility statement is another. Checking it is how you find out that the string you built was not the kind of statement you thought it was.

## The module

```console runnable
$ cd /home/learner/lab/spi
```

```console runnable
$ ls -1
Makefile
obs.c
obs_count_p.sql
```

```console runnable
$ grep -c '' obs.c
222
```

```console runnable
$ grep -n "^obs_\|^PG_FUNCTION_INFO_V1" obs.c | tr '\n' ' '; echo
16:PG_FUNCTION_INFO_V1(obs_count); 19:obs_count(PG_FUNCTION_ARGS) 50:PG_FUNCTION_INFO_V1(obs_describe); 53:obs_describe(PG_FUNCTION_ARGS) 80:PG_FUNCTION_INFO_V1(obs_count_args); 83:obs_count_args(PG_FUNCTION_ARGS) 116:PG_FUNCTION_INFO_V1(obs_plan); 119:obs_plan(PG_FUNCTION_ARGS) 163:PG_FUNCTION_INFO_V1(obs_insert); 166:obs_insert(PG_FUNCTION_ARGS) 196:PG_FUNCTION_INFO_V1(obs_batch); 199:obs_batch(PG_FUNCTION_ARGS) 
```

Six entry points in two hundred and twenty two lines, and the first one is the whole interface in twenty lines:

```console runnable
$ sed -n '12,43p' obs.c
/*
 * The smallest useful SPI function: connect, run one query, read one value
 * out of the one row it returned, disconnect.
 */
PG_FUNCTION_INFO_V1(obs_count);

Datum
obs_count(PG_FUNCTION_ARGS)
{
	char	   *name = text_to_cstring(PG_GETARG_TEXT_PP(0));
	char	   *sql;
	int			ret;
	bool		isnull;
	int64		n;

	SPI_connect();

	sql = psprintf("select count(*) from %s", quote_identifier(name));
	ret = SPI_execute(sql, true, 0);

	if (ret != SPI_OK_SELECT)
		ereport(ERROR,
				(errmsg("obs_count: expected a select, got %s",
						SPI_result_code_string(ret))));

	n = DatumGetInt64(SPI_getbinval(SPI_tuptable->vals[0],
									SPI_tuptable->tupdesc, 1, &isnull));

	SPI_finish();

	PG_RETURN_INT64(n);
}
```

Connect, build the string, execute it, check the code, read the one value out of the first row of the result, disconnect, return. The read of the value is the fiddly part and is two functions: one to get the column out of a tuple as a datum, and the tuple descriptor to say what type that datum is. There is a friendlier one that hands you the value as a string instead, which is what you reach for when you do not know the type in advance.

The second entry point is about the result rather than the rows:

```console runnable
$ sed -n '45,76p' obs.c
/*
 * What the result looks like, rather than what is in it.  The string is built
 * while SPI is connected, so it has to be copied with SPI_palloc to survive
 * SPI_finish, which frees everything allocated in between.
 */
PG_FUNCTION_INFO_V1(obs_describe);

Datum
obs_describe(PG_FUNCTION_ARGS)
{
	char	   *name = text_to_cstring(PG_GETARG_TEXT_PP(0));
	char	   *sql;
	char	   *desc;
	char	   *out;

	SPI_connect();

	sql = psprintf("select * from %s", quote_identifier(name));
	SPI_execute(sql, true, 1);

	desc = psprintf("%d columns, first is %s of type %s, %lu rows fetched",
					SPI_tuptable->tupdesc->natts,
					SPI_fname(SPI_tuptable->tupdesc, 1),
					SPI_gettype(SPI_tuptable->tupdesc, 1),
					(unsigned long) SPI_processed);

	out = (char *) SPI_palloc(strlen(desc) + 1);
	strcpy(out, desc);

	SPI_finish();

	PG_RETURN_TEXT_P(cstring_to_text(out));
```

Four things about the result and one thing about the memory. The number of columns and the name and type of the first one all come from the tuple descriptor. The count of rows comes from the global, and it is a count of rows fetched rather than rows in the table, because of the third argument to the execute, which is a limit.

The memory is the part that catches people. Everything allocated between the connect and the disconnect is allocated in a context SPI_finish frees, including anything the helper functions returned. A string built in there and returned to the caller is a pointer into freed memory. SPI_palloc is the way out: it allocates in the context that was current when SPI_connect was called, which is the caller's, so the copy survives.

The third entry point passes the value rather than pasting it:

```console runnable
$ sed -n '79,106p' obs.c
/* The same count, with the value passed as a parameter instead of pasted in. */
PG_FUNCTION_INFO_V1(obs_count_args);

Datum
obs_count_args(PG_FUNCTION_ARGS)
{
	char	   *name = text_to_cstring(PG_GETARG_TEXT_PP(0));
	Oid			argtypes[1] = {INT4OID};
	Datum		values[1];
	char	   *sql;
	bool		isnull;
	int64		n;

	values[0] = Int32GetDatum(PG_GETARG_INT32(1));

	SPI_connect();

	sql = psprintf("select count(*) from %s where a >= $1",
				   quote_identifier(name));
	SPI_execute_with_args(sql, 1, argtypes, values, NULL, true, 0);

	n = DatumGetInt64(SPI_getbinval(SPI_tuptable->vals[0],
									SPI_tuptable->tupdesc, 1, &isnull));

	SPI_finish();

	PG_RETURN_INT64(n);
}
```

The query has a placeholder in it, and the types and values of the placeholders go in arrays. That is the same mechanism as a prepared statement from [[psql-in-depth]], reached from C, and it is the only correct way to put a value from outside into a query: a value pasted into the string is at best a cast you did not intend and at worst somebody else's SQL.

The fourth is a write, with the read only flag left to the caller so that we can try both:

```console runnable
$ sed -n '162,189p' obs.c
/* A write through SPI, with the read only flag left to the caller. */
PG_FUNCTION_INFO_V1(obs_insert);

Datum
obs_insert(PG_FUNCTION_ARGS)
{
	int32		a = PG_GETARG_INT32(0);
	bool		read_only = PG_GETARG_BOOL(1);
	char	   *sql;
	int			ret;
	int64		n;

	SPI_connect();

	sql = psprintf("insert into obs_t values (%d)", a);
	ret = SPI_execute(sql, read_only, 0);

	if (ret != SPI_OK_INSERT)
		ereport(ERROR,
				(errmsg("obs_insert: expected an insert, got %s",
						SPI_result_code_string(ret))));

	n = SPI_processed;

	SPI_finish();

	PG_RETURN_INT64(n);
}
```

And the fifth prepares a plan and keeps it:

```console runnable
$ sed -n '108,116p' obs.c
/*
 * A plan prepared once and kept for the life of the process.  SPI_keepplan
 * moves the plan out of the memory SPI_finish frees; the static variables are
 * this backend's, like every static variable in a module.
 */
static SPIPlanPtr obs_saved_plan = NULL;
static int64 obs_plan_uses = 0;

PG_FUNCTION_INFO_V1(obs_plan);
```

```console runnable
$ sed -n '130,146p' obs.c

	if (obs_saved_plan == NULL)
	{
		Oid			argtypes[1] = {INT4OID};
		SPIPlanPtr	plan;

		plan = SPI_prepare("select count(*) from obs_t where a >= $1",
						   1, argtypes);
		if (plan == NULL)
			ereport(ERROR, (errmsg("obs_plan: could not prepare")));
		if (SPI_keepplan(plan) != 0)
			ereport(ERROR, (errmsg("obs_plan: could not keep the plan")));
		obs_saved_plan = plan;
	}

	obs_plan_uses++;
	SPI_execute_plan(obs_saved_plan, values, NULL, true, 0);
```

SPI_prepare returns a plan allocated in the SPI context, which SPI_finish would free. SPI_keepplan moves it somewhere that outlives the call, after which the pointer is good for the life of the process and the statics hold it, like every static variable in the lesson before this one.

The sixth is a procedure rather than a function, and it is the one that commits:

```console runnable
$ sed -n '191,222p' obs.c
/*
 * A procedure that commits between its statements.  SPI will only allow that
 * if it was connected in non atomic mode, which is only right if the caller
 * is a CALL that is not inside a transaction block of its own.
 */
PG_FUNCTION_INFO_V1(obs_batch);

Datum
obs_batch(PG_FUNCTION_ARGS)
{
	int32		rows = PG_GETARG_INT32(0);
	bool		nonatomic;
	int32		i;

	nonatomic = fcinfo->context != NULL &&
		IsA(fcinfo->context, CallContext) &&
		!((CallContext *) fcinfo->context)->atomic;

	SPI_connect_ext(nonatomic ? SPI_OPT_NONATOMIC : 0);

	for (i = 1; i <= rows; i++)
	{
		char	   *sql = psprintf("insert into obs_t values (%d)", 1000 + i);

		SPI_execute(sql, false, 0);
		SPI_commit();
	}

	SPI_finish();

	PG_RETURN_VOID();
}
```

The two interesting lines are the test of the call context and the flag that goes into the connect. A procedure called by a CALL that is not inside a transaction block is called non atomically, which means it is allowed to end the transaction it was called in, and SPI will only permit a commit if it was told that at connect time. Everything else here is ordinary.

```console runnable
$ cat Makefile
MODULES = obs
PG_CONFIG = pg_config
PGXS := $(shell $(PG_CONFIG) --pgxs)
include $(PGXS)
```

## Building and installing it

```console runnable
$ make > make.log 2>&1; grep -c '' make.log
3
```

```console runnable
$ sudo make install 2>&1 | grep -E "install -c" | sed -E "s/ -c -m ([0-9]+) / mode \1 /"
/usr/bin/install mode 755  obs.so '/usr/lib/postgresql/18/lib/'
/usr/bin/install mode 644 obs.bc '/usr/lib/postgresql/18/lib/bitcode'/obs/./
```

```console runnable
$ stat -c "%a %U:%G %n" /usr/lib/postgresql/18/lib/obs.so
755 root:root /usr/lib/postgresql/18/lib/obs.so
```

Three commands, one library, into the directory the server reads, exactly as in the lesson before.

## The function rows

```console runnable
$ psql -w -X -d learner -q -c "create table obs_t (a int)" -c "insert into obs_t select g from generate_series(1, 20) g" -c "analyze obs_t"
```

```console runnable
$ psql -w -X -d learner -q -c "create function obs_count(text) returns bigint as 'obs', 'obs_count' language c strict" -c "create function obs_describe(text) returns text as 'obs', 'obs_describe' language c strict" -c "create function obs_count_args(text, int) returns bigint as 'obs', 'obs_count_args' language c strict" -c "create function obs_plan(int) returns text as 'obs', 'obs_plan' language c strict" -c "create function obs_insert(int, boolean) returns bigint as 'obs', 'obs_insert' language c strict" -c "create procedure obs_batch(int) language c as 'obs', 'obs_batch'"
```

```console runnable
$ psql -w -X -d learner -c "select proname, prokind, provolatile, prosrc, probin from pg_proc where probin = 'obs' order by proname"
    proname     | prokind | provolatile |     prosrc     | probin 
----------------+---------+-------------+----------------+--------
 obs_batch      | p       | v           | obs_batch      | obs
 obs_count      | f       | v           | obs_count      | obs
 obs_count_args | f       | v           | obs_count_args | obs
 obs_describe   | f       | v           | obs_describe   | obs
 obs_insert     | f       | v           | obs_insert     | obs
 obs_plan       | f       | v           | obs_plan       | obs
(6 rows)
```

Five functions and one procedure, all volatile, every one of them a symbol in the same library. The kind column is the only difference between the procedure and the rest, and it is the difference that decides which of them may commit.

## The smallest one

```console runnable
$ psql -w -X -d learner -tAc "select obs_count('obs_t') as rows_in_the_table"
20
```

A count of the rows of a table, from C, through SQL. And the result rather than the rows:

```console runnable
$ psql -w -X -d learner -tAc "select obs_describe('obs_t')"
1 columns, first is a of type int4, 1 rows fetched
```

One column called a of type int4, and one row fetched, because the execute asked for at most one.

## A value rather than a string

```console runnable
$ psql -w -X -d learner -tAc "select obs_count_args('obs_t', 15) as fifteen_and_up"
6
```

Six rows at fifteen and above, with fifteen arriving as a parameter rather than as digits in a string. The query the server planned has a placeholder in it, which means the plan can be reused for a different value and the value can never be read as SQL.

## Quoting the other half

The table name cannot be a parameter, because a parameter is a value and a table name is part of the statement. So it has to go into the string, and the only safe way to do that is the function the server uses on its own output:

```console runnable
$ psql -w -X -d learner -q -c 'create table "Odd Name" (a int)' -c 'insert into "Odd Name" values (1), (2)'
```

```console runnable
$ psql -w -X -d learner -tAc "select obs_count('Odd Name') as through_quote_identifier"
2
```

A name with a space and a capital letter in it, quoted correctly, because quote_identifier quotes exactly when quoting is needed. And the reason it matters:

```console runnable
$ psql -w -X -d learner -c "select obs_count('obs_t; drop table obs_t')" 2>&1 | head -3
ERROR:  relation "obs_t; drop table obs_t" does not exist
LINE 1: select count(*) from "obs_t; drop table obs_t"
                             ^
```

```console runnable
$ psql -w -X -d learner -tAc "select obs_count('obs_t') as still_there"
20
```

The whole of what somebody passed became one quoted identifier, the statement is looking for a table with a ridiculous name, and the table is still there. Without that call the string would have been two statements and the second one would have run.

## A plan kept

```console runnable
$ psql -w -X -d learner -tAc "select obs_plan(15)" -tAc "select obs_plan(10)" -tAc "select obs_plan(1)"
6 rows, one plan used 1 times, still valid: yes
11 rows, one plan used 2 times, still valid: yes
20 rows, one plan used 3 times, still valid: yes
```

Three calls in one session: the plan is prepared on the first one and used three times, and the plan is still valid, which is SPI asking the plan cache whether anything it depends on has changed. A new connection:

```console runnable
$ psql -w -X -d learner -tAc "select obs_plan(15) as a_new_session"
6 rows, one plan used 1 times, still valid: yes
```

Back to one, because the static variable holding the plan is this process's, and the process is new. A module that wants a plan to be shared between backends cannot have one: the plan cache is per process, and that is as true of plpgsql's cached plans as of ours.

## What read only means

```console runnable
$ psql -w -X -d learner -c "select obs_insert(99, true) as with_read_only_true" 2>&1 | tail -3
ERROR:  INSERT is not allowed in a non-volatile function
CONTEXT:  SQL statement "insert into obs_t values (99)"
```

The flag is the second argument to the execute, and with it true the statement is refused. The message is the one plpgsql gives for a write inside a function declared stable, because it is the same check: read only is how a caller says that nothing in this statement should change the database.

With it false:

```console runnable
$ psql -w -X -d learner -tAc "select obs_insert(99, false) as rows_inserted"
1
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) as rows_now from obs_t"
21
```

And here is what the flag is not. The same C function, declared to the server as stable rather than volatile:

```console runnable
$ psql -w -X -d learner -q -c "create function obs_insert_stable(int, boolean) returns bigint as 'obs', 'obs_insert' language c strict stable"
```

```console runnable
$ psql -w -X -d learner -tAc "select obs_insert_stable(50, false) as the_same_c_function_declared_stable"
1
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) as rows_with_fifty from obs_t where a = 50"
1
```

It wrote. The declaration is a promise the planner relies on and the server does not enforce for C, so a C function that writes while claiming to be stable is a wrong answer waiting to happen in a query the planner decided to run once instead of per row. The flag in the C is the only thing that actually stops the write, and the two have to agree because you made them agree.

Read only also changes what the statement sees. A read only execute uses the calling query's snapshot and command counter, so it cannot see rows written earlier in the same statement; a read write one takes a fresh snapshot for each statement, the way a plpgsql volatile function does. That is the other half of the flag's meaning and the reason it is not just a safety catch.

## When the SQL fails

```console runnable
$ psql -w -X -d learner -c "select obs_count('nosuchtable')" 2>&1
ERROR:  relation "nosuchtable" does not exist
LINE 1: select count(*) from nosuchtable
                             ^
QUERY:  select count(*) from nosuchtable
```

That is the error our C function gets when the table is not there, and it is the error the client sees: the message, the position in the query, and the query itself, which SPI added. Our code never saw it, because an ereport at ERROR level does not return. The disconnect at the bottom of the function never ran either.

The same job in plpgsql:

```console runnable
$ psql -w -X -d learner -q -c 'create function obp_count(n text) returns bigint language plpgsql as $fn$ declare r bigint; begin execute format($q$select count(*) from %I$q$, n) into r; return r; end $fn$'
```

```console runnable
$ psql -w -X -d learner -c "select obp_count('nosuchtable')" 2>&1
ERROR:  relation "nosuchtable" does not exist
LINE 1: select count(*) from nosuchtable
                             ^
QUERY:  select count(*) from nosuchtable
CONTEXT:  PL/pgSQL function obp_count(text) line 1 at EXECUTE
```

One line longer. The difference is the context line, which names the function and the statement inside it, and it is there because plpgsql installs an error context callback before it runs anything. Our module does not, which is why the error says nothing about where it came from. Installing one is four lines and belongs to the lesson on errors.

The disconnect that never ran is not a leak:

```console runnable
$ psql -w -X -d learner -tAc "select obp_count('obs_t') as the_plpgsql_twin"
22
```

The error aborted the transaction, and aborting a transaction is what cleans up SPI. The next call in the same session is fine. That is the general rule for server side C: the thing you must not do is leave state in a global that the abort does not know about, and everything the server allocated for you is already handled.

## What plpgsql is

```console runnable
$ psql -w -X -d learner -c "select obs_count('nosuchtable')" -tAc "select obs_count('obs_t') as the_next_call_in_the_same_session" 2>&1 | tail -2
QUERY:  select count(*) from nosuchtable
22
```

Four languages, one handler. The handler is a C function in a library, and the whole of what it does with the SQL in a function body is what this lesson has been doing by hand: prepare a plan, keep it in a cache keyed by the statement, execute it with the variables as parameters, read the rows back out of the globals. The difference between writing plpgsql and writing this module is not what reaches the planner. It is who writes the loop.

## Nesting

```console runnable
$ psql -w -X -d learner -c "select lanname, lanplcallfoid::regproc as handler, coalesce(probin, '') as library from pg_language left join pg_proc on pg_proc.oid = lanplcallfoid where lanname in ('plpgsql', 'c', 'internal', 'sql') order by lanname"
 lanname  |       handler        |     library     
----------+----------------------+-----------------
 c        | -                    | 
 internal | -                    | 
 plpgsql  | plpgsql_call_handler | $libdir/plpgsql
 sql      | -                    | 
(4 rows)
```

```console runnable
$ psql -w -X -d learner -q -c "create view obs_v as select obs_count('obs_t') as n"
```

```console runnable
$ psql -w -X -d learner -tAc "select obs_count('obs_v') as rows_in_the_view"
1
```

A view whose single column is a call to our function, counted by our function. The outer call ran a query that ran the inner call, which connected to SPI again inside the outer connection, ran its own query, and disconnected. SPI connections nest, each with its own result globals, and the depth is limited only by the stack.

## The one place a commit is allowed

```console runnable
$ psql -w -X -d learner -tAc "select n as what_the_view_says from obs_v"
22
```

```console runnable
$ psql -w -X -d learner -c "call obs_batch(3)"
CALL
```

Three rows, each in a transaction of its own, from a loop in C. A function cannot do that at all: the transaction belongs to the statement that called it, and a statement cannot commit itself. A procedure can, if it was called in a way that leaves it room:

```console runnable
$ psql -w -X -d learner -tAc "select count(*) as rows_the_procedure_added from obs_t where a > 1000"
3
```

```console runnable
$ psql -w -X -d learner -c "begin" -c "call obs_batch(2)" -c "rollback" 2>&1 | tail -3
BEGIN
ERROR:  invalid transaction termination
ROLLBACK
```

Inside a transaction block the caller has already said where the transaction boundaries are, so the procedure is called atomically, our test of the call context comes out false, SPI is connected in the ordinary mode, and the commit is refused. The three rows from the first call are still there, and the second call added none, because the insert it managed before the refusal went down with the transaction.

```console runnable
$ psql -w -X -d learner -tAc "select count(*) as rows_above_a_thousand_now from obs_t where a > 1000"
3
```

That is twenty rows to start with, one from the read write insert, one from the one that lied about being stable, and three from the procedure.

## What MySQL has

MySQL has no SPI, because it has nothing you could call it from: a compiled function there gets argument values and returns a value, and the interface it is handed has no way to reach the server's parser or executor at all. What it has instead is a stored procedure, which is the other way round: SQL code that the server interprets, with the SQL right there in the body.

The nearest thing to our C function is this, and it is in a file because the body has several statements in it and the client needs to be told that:

```console runnable
$ psql -w -X -d learner -tAc "select count(*) as every_row from obs_t"
25
```

```console runnable
$ cat obs_count_p.sql
delimiter $$
create procedure obs_count_p(in t varchar(64), out n bigint)
begin
  set @q = concat('select count(*) into @c from ', t);
  prepare s from @q;
  execute s;
  deallocate prepare s;
  set n = @c;
end$$
delimiter ;
```

```console runnable
$ mysql learner < obs_count_p.sql
```

```console runnable
$ mysql learner -e "create table obs_t (a int); insert into obs_t values (1), (2), (3)"
```

Dynamic SQL with a prepare and an execute, which is the same shape as the SPI call and in a language with no pointers in it. What the catalogue records is the shape of the difference:

```console runnable
$ mysql learner -e "call obs_count_p('obs_t', @out); select @out as what_the_procedure_counted"
what_the_procedure_counted
3
```

The language is SQL, the access it declares is that it contains SQL, and there is no library and no symbol. And the compiled route is still the loader:

```console runnable
$ mysql learner -e "select routine_name, routine_type, is_deterministic, sql_data_access, external_language from information_schema.routines where routine_schema = 'learner'"
ROUTINE_NAME	ROUTINE_TYPE	IS_DETERMINISTIC	SQL_DATA_ACCESS	EXTERNAL_LANGUAGE
obs_count_p	PROCEDURE	NO	CONTAINS SQL	SQL
```

So the division in this engine is sharp: SQL that runs SQL, or C that does arithmetic, and no door between them. The component services framework is the modern answer to that and it has a service for running SQL, but a component is a file in one directory and the lesson before this one showed what happens when the file is not there.

## What SQLite has

SQLite gives a C function the connection handle it was called on, so a user function there can run SQL by calling the ordinary prepare and step functions on its own database, which is as close to SPI as this engine gets and needs no special interface at all. There is nothing to show from a command line, because showing it means writing a program.

What can be shown is the other half of the same idea: C code that produces rows rather than consuming them.

```console runnable
$ mysql learner -e "create function obs_c returns integer soname 'obs.so'" 2>&1 | tail -1
ERROR 1126 (HY000) at line 1: Can't open shared library 'obs.so' (errno: 11 /usr/lib/mysql/plugin/obs.so: cannot open shared object file: No such file or directory)
```

```console runnable
$ sqlite3 /var/tmp/sp.db "create table t (a int, b text)" "insert into t values (1, 'x')" "select count(*) as columns_in_t from pragma_table_info('t')"
2
```

Those are functions you select from, implemented in C inside the engine, and each one is a table valued function in the sense [[functions-and-procedures]] uses: it is called with an argument, it returns rows, and the planner treats it as a relation. In Postgres the equivalent is a set returning function in C, which uses SPI if it wants rows out of a table.

```console runnable
$ sqlite3 /var/tmp/sp.db -table "select schema, name, ncol, wr, strict from pragma_table_list where schema = 'main'"
+--------+---------------+------+----+--------+
| schema |     name      | ncol | wr | strict |
+--------+---------------+------+----+--------+
| main   | t             | 2    | 0  | 0      |
| main   | sqlite_schema | 5    | 0  | 0      |
+--------+---------------+------+----+--------+
```

A hundred and eighty scalar functions, thirty window functions and one aggregate, and the only reason this count appears again is to make the point that none of them is in a catalogue you can add to from SQL. Every one is C registered against a connection, which is where this engine puts everything the other two put in tables.

## Clearing up

```console runnable
$ sqlite3 /var/tmp/sp.db "select type, count(*) as n from pragma_function_list group by type order by type"
a|1
s|180
w|30
```

```console runnable
$ psql -w -X -d learner -q -c "drop view obs_v" -c "drop table obs_t" -c 'drop table "Odd Name"' -c "drop function obs_count(text)" -c "drop function obs_describe(text)" -c "drop function obs_count_args(text, int)" -c "drop function obs_plan(int)" -c "drop function obs_insert(int, boolean)" -c "drop function obs_insert_stable(int, boolean)" -c "drop procedure obs_batch(int)" -c "drop function obp_count(text)"
```

```console runnable
$ sudo make uninstall 2>&1 | grep -c ""
3
```

```console runnable
$ make clean 2>&1 | tr '\n' ' ' | tr -s ' '; echo
rm -f obs.so obs.o \ obs.bc 
```

```console runnable
$ mysql learner -e "drop procedure obs_count_p; drop table obs_t"
```

```console runnable
$ rm -f /var/tmp/sp.db make.log
```

```console runnable
$ psql -w -X -d learner -tAc "select (select count(*) from pg_proc where probin = 'obs') as functions_left, (select count(*) from pg_class where relname in ('obs_t', 'obs_v', 'Odd Name')) as tables_left"
0|0
```

```console runnable
$ mysql learner -e "select count(*) as mysql_tables from information_schema.tables where table_schema = 'learner'"
mysql_tables
0
```

```console runnable
$ ls -1 /usr/lib/postgresql/18/lib/obs.so /var/tmp/sp.db 2>&1 | tail -2
ls: cannot access '/usr/lib/postgresql/18/lib/obs.so': No such file or directory
ls: cannot access '/var/tmp/sp.db': No such file or directory
```

```console runnable
$ ls -1 | tr '\n' ' '; echo
Makefile obs.c obs_count_p.sql 
```

No functions, no tables, no library, no file, and nothing in the other engine. What is left is the three files the lab started with.

## What to remember

SPI is five functions for most jobs: connect, execute, read the value out of the result, disconnect, and the one that allocates memory the disconnect will not free. The result comes back in two global variables rather than in a return value.

Everything allocated between the connect and the disconnect is freed by the disconnect. A string you built in there and want to return has to be copied with SPI_palloc, which allocates in the caller's context.

A value from outside goes in as a parameter, never pasted into the string. A name from outside has to go into the string, and it goes through quote_identifier, which turns the worst thing somebody can pass you into one ridiculous identifier.

SPI_prepare plus SPI_keepplan gives you a plan that lives as long as the process. It is per process, like every static in a module, and so are plpgsql's cached plans.

The read only flag refuses writes and uses the calling query's snapshot. It is a separate thing from the volatility you declared to the server, which the server does not enforce for C: if the two disagree, the declaration is a lie the planner believes.

An error inside SPI does not return to your code and does not leak. The transaction abort cleans up the SPI connection, which is why there is no cleanup path to write.

The error a C function's SQL raises has no line saying where it came from, because that line comes from an error context callback and plpgsql installs one.

A function may not commit. A procedure may, if it was called by a CALL outside a transaction block and SPI was connected in non atomic mode, which is a test of the call context the procedure does itself.

MySQL has no interface for running SQL from a compiled function at all: its answer is a stored procedure with the SQL in the body. SQLite needs no interface, because a C function there is handed the connection and can run whatever it likes on it.
```quiz
id: q-sp-result
question: "A C function runs SPI_execute. Where is the result?"
options:
  - text: "In two global variables, one holding the number of rows and one holding the rows themselves, both overwritten by the next call"
    correct: true
    explain: "There is no result object and no handle. SPI_processed and SPI_tuptable are process globals that the next execute replaces, which is why anything you want from a result has to be read or copied before the next one."
  - text: "In the return value of SPI_execute, which is a pointer to a result structure"
    why: "The return value is a small integer saying what kind of statement ran. The rows arrive in the globals."
  - text: "In a cursor you then fetch from"
    why: "There is a cursor family in SPI for when you want rows a few at a time, but a plain execute does not use it."
  - text: "In a temporary table the caller can select from"
    why: "Nothing is written anywhere. The rows are in memory, in this backend, until the SPI context is freed."
```
```quiz
id: q-sp-memory
question: "A function builds a string between SPI_connect and SPI_finish and returns it. What is wrong?"
options:
  - text: "The disconnect frees everything allocated in between, so the caller gets a pointer into freed memory unless the string was copied with SPI_palloc"
    correct: true
    explain: "SPI_finish frees the memory context that was current while SPI was connected. SPI_palloc allocates in the context that was current when SPI_connect was called, which is the caller's, and a copy made there survives."
  - text: "Nothing: SPI_finish only closes the connection"
    why: "It also frees the memory. That is the whole reason SPI_palloc exists."
  - text: "The string has to be allocated with malloc rather than palloc"
    why: "Server code does not use malloc for anything a query returns. The fix is which context, not which allocator."
  - text: "Strings cannot be returned from a C function at all"
    why: "They are returned constantly. What matters is which memory context they live in."
```
```quiz
id: q-sp-param
question: "A C function needs to run a count over a table whose name came from its argument, with a lower bound that also came from its argument. How do the two go into the query?"
options:
  - text: "The bound goes in as a parameter and the name goes into the string through quote_identifier"
    correct: true
    explain: "A parameter is a value, and a table name is part of the statement, so it cannot be one. Everything that can be a parameter should be, and everything that cannot goes through the quoting function the server uses on its own output."
  - text: "Both as parameters, since SPI_execute_with_args takes any number of them"
    why: "A placeholder stands for a value. A query with a placeholder where the table name goes does not parse."
  - text: "Both pasted into the string, since the function is the only caller"
    why: "The function's caller is whoever wrote the query, and the argument came from them. A pasted value is at best a cast you did not intend."
  - text: "The name as a parameter and the bound pasted in, since names are harmless"
    why: "That is the wrong way round twice. A name is the dangerous one, which is exactly why it needs quoting."
```
```quiz
id: q-sp-plan
question: "A module prepares a plan, keeps it with SPI_keepplan, and stores the pointer in a static. Who gets the benefit?"
options:
  - text: "Every later call in the same backend, and no other backend"
    correct: true
    explain: "The plan is in this process's memory and the static holding it is this process's variable. A new connection prepares its own, exactly as plpgsql's cached plans are per backend."
  - text: "Every backend, because the plan is in shared memory"
    why: "Nothing put it in shared memory, and the plan cache is not shared. SPI_keepplan only means the plan outlives the SPI connection."
  - text: "Only the current statement, since the plan is freed at the end of it"
    why: "Without SPI_keepplan it would be freed at the disconnect. With it, it is not."
  - text: "Every session until something the plan depends on changes, after which it is freed"
    why: "A plan can become invalid and SPI will replan it, but the pointer is still this backend's and nobody else's."
```
```quiz
id: q-sp-readonly
question: "What does the read only argument to SPI_execute do?"
options:
  - text: "It refuses anything that would write, and makes the statement use the calling query's snapshot rather than a new one"
    correct: true
    explain: "Both halves matter. The refusal is what a stable or immutable caller needs, and the snapshot is why a read only statement cannot see rows written earlier in the same statement."
  - text: "It is only advice to the planner, which may ignore it"
    why: "It is a hard check: an insert under a read only execute is refused with an error."
  - text: "It is read from the function's volatility declaration rather than passed in"
    why: "The two are separate, and for C the server does not enforce the declaration at all."
  - text: "It opens the statement in a read only transaction of its own"
    why: "There is no new transaction. The statement runs in the caller's, under a restriction."
```
```quiz
id: q-sp-volatile
question: "A C function that writes through SPI with the read only flag false is declared stable in its create statement. What happens?"
options:
  - text: "It writes, because for C the volatility declaration is a promise the planner believes and the server does not check"
    correct: true
    explain: "Nothing refuses it and nothing warns. The planner is entitled to call a stable function once for a whole query instead of per row, so the function's writes happen a number of times nobody intended. The declaration and the flag have to agree because you made them agree."
  - text: "The write is refused, because stable implies read only"
    why: "It implies read only for plpgsql, which passes the flag accordingly. A C function passes whatever its author wrote."
  - text: "The create statement is refused, because the server reads the library first"
    why: "The server resolves the symbol at create time and learns nothing about what the code does."
  - text: "The write succeeds and the server logs a warning"
    why: "There is no warning. The silence is the problem."
```
```quiz
id: q-sp-error
question: "The SQL a C function ran through SPI raises an error. What happens to the SPI connection the function opened?"
options:
  - text: "The transaction abort closes it, and the function's own disconnect never runs because the error did not return"
    correct: true
    explain: "An ereport at error level does not come back, so no cleanup code after it runs. Aborting the transaction is what releases SPI, which is why a C function needs no cleanup path for this and the next call in the same session works."
  - text: "It leaks until the session ends"
    why: "Nothing leaks. The abort releases the SPI stack along with the memory and the locks."
  - text: "The error is returned as a code from SPI_execute so the function can handle it"
    why: "Not for a plain error. SPI_execute returns a code for the kind of statement, not for a failure, and a failure raises."
  - text: "The function must call SPI_finish from an error handler or the backend exits"
    why: "There is a way to catch errors, in the next lesson, and even then the cleanup is not what you have to write."
```
```quiz
id: q-sp-context
question: "The error a C function's SQL raises has no line saying which function it came from, and the plpgsql version of the same function produces one. Why?"
options:
  - text: "Because plpgsql installs an error context callback before it runs the statement, and our module installs none"
    correct: true
    explain: "The context lines in an error message are produced by callbacks that running code pushes onto a stack. A module gets them by installing one, which is a handful of lines, and gets nothing by default."
  - text: "Because errors from C are reported with less detail than errors from a procedural language"
    why: "The message, the position and the statement are identical. Only the context line differs."
  - text: "Because the plpgsql function was interpreted and the server knows its line numbers"
    why: "The line number is in the context line, but what puts the line there is the callback, not the fact of being interpreted."
  - text: "Because our function used SPI_execute rather than SPI_execute_with_args"
    why: "Neither of those has anything to do with error context."
```
```quiz
id: q-sp-commit
question: "Which server side code may commit a transaction, and when?"
options:
  - text: "A procedure, when it was called by a CALL that is not inside a transaction block and SPI was connected in non atomic mode"
    correct: true
    explain: "The procedure finds out from its call context whether the caller left it room, and passes that to the connect. A function never may: the transaction belongs to the statement that called it, and a statement cannot commit itself."
  - text: "Any function, by calling SPI_commit"
    why: "SPI refuses it. A function is part of a statement, and ending the transaction under the statement is not something the executor can survive."
  - text: "A procedure, always, since a procedure is not part of a statement"
    why: "Inside a transaction block the caller has already set the boundaries, and the commit is refused with an invalid transaction termination error."
  - text: "Only a background worker, which has no outer transaction"
    why: "A worker may, and so may a procedure called the right way, which is what makes multi transaction procedures possible."
```

```task
id: p-sp-call
title: "SQL from C"
folder: /home/learner/lab/spi-t1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/spi-t1
  cd /home/learner/lab/spi-t1
  rm -f iface.txt module.txt build.txt calls.txt
  rm -f obs.c Makefile make.log install.log obs.so obs.o obs.bc
  sudo rm -f /usr/lib/postgresql/18/lib/obs.so
  psql -w -X -d learner -q -c "drop view if exists obs_v" -c "drop table if exists obs_t" -c 'drop table if exists "Odd Name"' -c "drop function if exists obs_count(text)" -c "drop function if exists obs_describe(text)" -c "drop function if exists obs_count_args(text, int)" -c "drop function if exists obs_plan(int)" -c "drop function if exists obs_insert(int, boolean)" -c "drop function if exists obs_insert_stable(int, boolean)" -c "drop procedure if exists obs_batch(int)" -c "drop function if exists obp_count(text)" > /dev/null 2>&1
  cat > obs.c <<'OBSC'
  /* obs -- running SQL from C with the server programming interface. */
  #include "postgres.h"

  #include "catalog/pg_type.h"
  #include "executor/spi.h"
  #include "fmgr.h"
  #include "nodes/parsenodes.h"
  #include "utils/builtins.h"

  PG_MODULE_MAGIC;

  /*
   * The smallest useful SPI function: connect, run one query, read one value
   * out of the one row it returned, disconnect.
   */
  PG_FUNCTION_INFO_V1(obs_count);

  Datum
  obs_count(PG_FUNCTION_ARGS)
  {
  	char	   *name = text_to_cstring(PG_GETARG_TEXT_PP(0));
  	char	   *sql;
  	int			ret;
  	bool		isnull;
  	int64		n;

  	SPI_connect();

  	sql = psprintf("select count(*) from %s", quote_identifier(name));
  	ret = SPI_execute(sql, true, 0);

  	if (ret != SPI_OK_SELECT)
  		ereport(ERROR,
  				(errmsg("obs_count: expected a select, got %s",
  						SPI_result_code_string(ret))));

  	n = DatumGetInt64(SPI_getbinval(SPI_tuptable->vals[0],
  									SPI_tuptable->tupdesc, 1, &isnull));

  	SPI_finish();

  	PG_RETURN_INT64(n);
  }

  /*
   * What the result looks like, rather than what is in it.  The string is built
   * while SPI is connected, so it has to be copied with SPI_palloc to survive
   * SPI_finish, which frees everything allocated in between.
   */
  PG_FUNCTION_INFO_V1(obs_describe);

  Datum
  obs_describe(PG_FUNCTION_ARGS)
  {
  	char	   *name = text_to_cstring(PG_GETARG_TEXT_PP(0));
  	char	   *sql;
  	char	   *desc;
  	char	   *out;

  	SPI_connect();

  	sql = psprintf("select * from %s", quote_identifier(name));
  	SPI_execute(sql, true, 1);

  	desc = psprintf("%d columns, first is %s of type %s, %lu rows fetched",
  					SPI_tuptable->tupdesc->natts,
  					SPI_fname(SPI_tuptable->tupdesc, 1),
  					SPI_gettype(SPI_tuptable->tupdesc, 1),
  					(unsigned long) SPI_processed);

  	out = (char *) SPI_palloc(strlen(desc) + 1);
  	strcpy(out, desc);

  	SPI_finish();

  	PG_RETURN_TEXT_P(cstring_to_text(out));
  }

  /* The same count, with the value passed as a parameter instead of pasted in. */
  PG_FUNCTION_INFO_V1(obs_count_args);

  Datum
  obs_count_args(PG_FUNCTION_ARGS)
  {
  	char	   *name = text_to_cstring(PG_GETARG_TEXT_PP(0));
  	Oid			argtypes[1] = {INT4OID};
  	Datum		values[1];
  	char	   *sql;
  	bool		isnull;
  	int64		n;

  	values[0] = Int32GetDatum(PG_GETARG_INT32(1));

  	SPI_connect();

  	sql = psprintf("select count(*) from %s where a >= $1",
  				   quote_identifier(name));
  	SPI_execute_with_args(sql, 1, argtypes, values, NULL, true, 0);

  	n = DatumGetInt64(SPI_getbinval(SPI_tuptable->vals[0],
  									SPI_tuptable->tupdesc, 1, &isnull));

  	SPI_finish();

  	PG_RETURN_INT64(n);
  }

  /*
   * A plan prepared once and kept for the life of the process.  SPI_keepplan
   * moves the plan out of the memory SPI_finish frees; the static variables are
   * this backend's, like every static variable in a module.
   */
  static SPIPlanPtr obs_saved_plan = NULL;
  static int64 obs_plan_uses = 0;

  PG_FUNCTION_INFO_V1(obs_plan);

  Datum
  obs_plan(PG_FUNCTION_ARGS)
  {
  	Datum		values[1];
  	bool		isnull;
  	int64		n;
  	char	   *desc;
  	char	   *out;

  	values[0] = Int32GetDatum(PG_GETARG_INT32(0));

  	SPI_connect();

  	if (obs_saved_plan == NULL)
  	{
  		Oid			argtypes[1] = {INT4OID};
  		SPIPlanPtr	plan;

  		plan = SPI_prepare("select count(*) from obs_t where a >= $1",
  						   1, argtypes);
  		if (plan == NULL)
  			ereport(ERROR, (errmsg("obs_plan: could not prepare")));
  		if (SPI_keepplan(plan) != 0)
  			ereport(ERROR, (errmsg("obs_plan: could not keep the plan")));
  		obs_saved_plan = plan;
  	}

  	obs_plan_uses++;
  	SPI_execute_plan(obs_saved_plan, values, NULL, true, 0);

  	n = DatumGetInt64(SPI_getbinval(SPI_tuptable->vals[0],
  									SPI_tuptable->tupdesc, 1, &isnull));

  	desc = psprintf("%lld rows, one plan used %lld times, still valid: %s",
  					(long long) n, (long long) obs_plan_uses,
  					SPI_plan_is_valid(obs_saved_plan) ? "yes" : "no");
  	out = (char *) SPI_palloc(strlen(desc) + 1);
  	strcpy(out, desc);

  	SPI_finish();

  	PG_RETURN_TEXT_P(cstring_to_text(out));
  }

  /* A write through SPI, with the read only flag left to the caller. */
  PG_FUNCTION_INFO_V1(obs_insert);

  Datum
  obs_insert(PG_FUNCTION_ARGS)
  {
  	int32		a = PG_GETARG_INT32(0);
  	bool		read_only = PG_GETARG_BOOL(1);
  	char	   *sql;
  	int			ret;
  	int64		n;

  	SPI_connect();

  	sql = psprintf("insert into obs_t values (%d)", a);
  	ret = SPI_execute(sql, read_only, 0);

  	if (ret != SPI_OK_INSERT)
  		ereport(ERROR,
  				(errmsg("obs_insert: expected an insert, got %s",
  						SPI_result_code_string(ret))));

  	n = SPI_processed;

  	SPI_finish();

  	PG_RETURN_INT64(n);
  }

  /*
   * A procedure that commits between its statements.  SPI will only allow that
   * if it was connected in non atomic mode, which is only right if the caller
   * is a CALL that is not inside a transaction block of its own.
   */
  PG_FUNCTION_INFO_V1(obs_batch);

  Datum
  obs_batch(PG_FUNCTION_ARGS)
  {
  	int32		rows = PG_GETARG_INT32(0);
  	bool		nonatomic;
  	int32		i;

  	nonatomic = fcinfo->context != NULL &&
  		IsA(fcinfo->context, CallContext) &&
  		!((CallContext *) fcinfo->context)->atomic;

  	SPI_connect_ext(nonatomic ? SPI_OPT_NONATOMIC : 0);

  	for (i = 1; i <= rows; i++)
  	{
  		char	   *sql = psprintf("insert into obs_t values (%d)", 1000 + i);

  		SPI_execute(sql, false, 0);
  		SPI_commit();
  	}

  	SPI_finish();

  	PG_RETURN_VOID();
  }
  OBSC
  cat > Makefile <<'OBSMK'
  MODULES = obs
  PG_CONFIG = pg_config
  PGXS := $(shell $(PG_CONFIG) --pgxs)
  include $(PGXS)
  OBSMK
goal: |
  The lab folder holds the module from the lesson and its makefile. Read the interface it uses, build it, install it, create three of its functions and call them.

  1. `iface.txt` -- the line count of the SPI header, how many functions it declares, the three variables it exports, and how many result codes it defines
  2. `module.txt` -- the line counts of the source and the makefile, how many lines of the source call one of the three SPI functions, the first line of every entry point, and the four lines that are the connect and the execute
  3. `build.txt` -- how many commands make ran, the install commands one line each, the mode and owner of the installed library, and the three function rows with their kind and volatility and symbol and library
  4. `calls.txt` -- the count of a table, what the result looked like, a count with a parameter, the count of a table whose name needs quoting, the refusal a name with a statement in it gets, and the proof the table is still there
hints:
  - 'The result of an execute comes back in two global variables rather than in a return value.'
  - 'A name from outside the function goes through quote_identifier, which quotes exactly when quoting is needed.'
  - 'The install needs a privileged command because the library directory belongs to root.'
  - 'The pg_proc columns worth reading are prokind, provolatile, prosrc and probin.'
solution: |
  cd /home/learner/lab/spi-t1
  rm -f iface.txt module.txt build.txt calls.txt
  S=$(pg_config --includedir-server); grep -c '' $S/executor/spi.h > iface.txt
  S=$(pg_config --includedir-server); grep -o "SPI_[a-z_]*(" $S/executor/spi.h | sort -u | grep -c "" >> iface.txt
  S=$(pg_config --includedir-server); grep -n "PGDLLIMPORT" $S/executor/spi.h >> iface.txt
  S=$(pg_config --includedir-server); grep -o "SPI_OK_[A-Z]*" $S/executor/spi.h | sort -u | grep -c "" >> iface.txt
  grep -c '' obs.c Makefile > module.txt
  grep -c "SPI_connect\|SPI_finish\|SPI_execute" obs.c >> module.txt
  grep -n "^obs_" obs.c | tr '\n' ' ' >> module.txt
  echo >> module.txt
  sed -n '27,30p' obs.c >> module.txt
  make > make.log 2>&1
  grep -c '' make.log > build.txt
  sudo make install 2>&1 | grep -E "install -c" | sed -E "s/ -c -m ([0-9]+) / mode \1 /" >> build.txt
  stat -c "%a %U:%G %n" /usr/lib/postgresql/18/lib/obs.so >> build.txt
  psql -w -X -d learner -q -c "create table obs_t (a int)" -c "insert into obs_t select g from generate_series(1, 20) g" -c "analyze obs_t" > /dev/null
  psql -w -X -d learner -q -c "create function obs_count(text) returns bigint as 'obs', 'obs_count' language c strict" -c "create function obs_describe(text) returns text as 'obs', 'obs_describe' language c strict" -c "create function obs_count_args(text, int) returns bigint as 'obs', 'obs_count_args' language c strict" > /dev/null
  psql -w -X -d learner -tAc "select proname, prokind, provolatile, prosrc, probin from pg_proc where probin = 'obs' order by proname" >> build.txt
  psql -w -X -d learner -tAc "select obs_count('obs_t') as rows_in_the_table" > calls.txt
  psql -w -X -d learner -tAc "select obs_describe('obs_t')" >> calls.txt
  psql -w -X -d learner -tAc "select obs_count_args('obs_t', 15) as fifteen_and_up" >> calls.txt
  psql -w -X -d learner -q -c 'create table "Odd Name" (a int)' -c 'insert into "Odd Name" values (1), (2)' > /dev/null
  psql -w -X -d learner -tAc "select obs_count('Odd Name') as through_quote_identifier" >> calls.txt
  psql -w -X -d learner -c "select obs_count('obs_t; drop table obs_t')" 2>&1 | head -2 >> calls.txt
  psql -w -X -d learner -tAc "select obs_count('obs_t') as still_there" >> calls.txt
  psql -w -X -d learner -q -c "drop table obs_t" -c 'drop table "Odd Name"' -c "drop function obs_count(text)" -c "drop function obs_describe(text)" -c "drop function obs_count_args(text, int)" > /dev/null
  sudo make uninstall > /dev/null 2>&1
checks:
  - name: "the interface"
    run: cd /home/learner/lab/spi-t1 && test -s iface.txt && cat iface.txt
    expect: |
      207
      61
      104:extern PGDLLIMPORT uint64 SPI_processed;
      105:extern PGDLLIMPORT SPITupleTable *SPI_tuptable;
      106:extern PGDLLIMPORT int SPI_result;
      14
  - name: "the module"
    run: cd /home/learner/lab/spi-t1 && test -s module.txt && cat module.txt
    expect: |
      obs.c:222
      Makefile:4
      20
      19:obs_count(PG_FUNCTION_ARGS) 53:obs_describe(PG_FUNCTION_ARGS) 83:obs_count_args(PG_FUNCTION_ARGS) 119:obs_plan(PG_FUNCTION_ARGS) 166:obs_insert(PG_FUNCTION_ARGS) 199:obs_batch(PG_FUNCTION_ARGS) 
      	SPI_connect();

      	sql = psprintf("select count(*) from %s", quote_identifier(name));
      	ret = SPI_execute(sql, true, 0);
  - name: "the build"
    run: cd /home/learner/lab/spi-t1 && test -s build.txt && cat build.txt
    expect: |
      3
      /usr/bin/install mode 755  obs.so '/usr/lib/postgresql/18/lib/'
      /usr/bin/install mode 644 obs.bc '/usr/lib/postgresql/18/lib/bitcode'/obs/./
      755 root:root /usr/lib/postgresql/18/lib/obs.so
      obs_count|f|v|obs_count|obs
      obs_count_args|f|v|obs_count_args|obs
      obs_describe|f|v|obs_describe|obs
  - name: "the calls"
    run: cd /home/learner/lab/spi-t1 && test -s calls.txt && cat calls.txt
    expect: |
      20
      1 columns, first is a of type int4, 1 rows fetched
      6
      2
      ERROR:  relation "obs_t; drop table obs_t" does not exist
      LINE 1: select count(*) from "obs_t; drop table obs_t"
      20
```

```task
id: p-sp-plan
title: "A plan, a write and an error"
folder: /home/learner/lab/spi-t2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/spi-t2
  cd /home/learner/lab/spi-t2
  rm -f plan.txt write.txt error.txt langs.txt
  rm -f obs.c Makefile make.log install.log obs.so obs.o obs.bc
  sudo rm -f /usr/lib/postgresql/18/lib/obs.so
  psql -w -X -d learner -q -c "drop view if exists obs_v" -c "drop table if exists obs_t" -c 'drop table if exists "Odd Name"' -c "drop function if exists obs_count(text)" -c "drop function if exists obs_describe(text)" -c "drop function if exists obs_count_args(text, int)" -c "drop function if exists obs_plan(int)" -c "drop function if exists obs_insert(int, boolean)" -c "drop function if exists obs_insert_stable(int, boolean)" -c "drop procedure if exists obs_batch(int)" -c "drop function if exists obp_count(text)" > /dev/null 2>&1
  cat > obs.c <<'OBSC'
  /* obs -- running SQL from C with the server programming interface. */
  #include "postgres.h"

  #include "catalog/pg_type.h"
  #include "executor/spi.h"
  #include "fmgr.h"
  #include "nodes/parsenodes.h"
  #include "utils/builtins.h"

  PG_MODULE_MAGIC;

  /*
   * The smallest useful SPI function: connect, run one query, read one value
   * out of the one row it returned, disconnect.
   */
  PG_FUNCTION_INFO_V1(obs_count);

  Datum
  obs_count(PG_FUNCTION_ARGS)
  {
  	char	   *name = text_to_cstring(PG_GETARG_TEXT_PP(0));
  	char	   *sql;
  	int			ret;
  	bool		isnull;
  	int64		n;

  	SPI_connect();

  	sql = psprintf("select count(*) from %s", quote_identifier(name));
  	ret = SPI_execute(sql, true, 0);

  	if (ret != SPI_OK_SELECT)
  		ereport(ERROR,
  				(errmsg("obs_count: expected a select, got %s",
  						SPI_result_code_string(ret))));

  	n = DatumGetInt64(SPI_getbinval(SPI_tuptable->vals[0],
  									SPI_tuptable->tupdesc, 1, &isnull));

  	SPI_finish();

  	PG_RETURN_INT64(n);
  }

  /*
   * What the result looks like, rather than what is in it.  The string is built
   * while SPI is connected, so it has to be copied with SPI_palloc to survive
   * SPI_finish, which frees everything allocated in between.
   */
  PG_FUNCTION_INFO_V1(obs_describe);

  Datum
  obs_describe(PG_FUNCTION_ARGS)
  {
  	char	   *name = text_to_cstring(PG_GETARG_TEXT_PP(0));
  	char	   *sql;
  	char	   *desc;
  	char	   *out;

  	SPI_connect();

  	sql = psprintf("select * from %s", quote_identifier(name));
  	SPI_execute(sql, true, 1);

  	desc = psprintf("%d columns, first is %s of type %s, %lu rows fetched",
  					SPI_tuptable->tupdesc->natts,
  					SPI_fname(SPI_tuptable->tupdesc, 1),
  					SPI_gettype(SPI_tuptable->tupdesc, 1),
  					(unsigned long) SPI_processed);

  	out = (char *) SPI_palloc(strlen(desc) + 1);
  	strcpy(out, desc);

  	SPI_finish();

  	PG_RETURN_TEXT_P(cstring_to_text(out));
  }

  /* The same count, with the value passed as a parameter instead of pasted in. */
  PG_FUNCTION_INFO_V1(obs_count_args);

  Datum
  obs_count_args(PG_FUNCTION_ARGS)
  {
  	char	   *name = text_to_cstring(PG_GETARG_TEXT_PP(0));
  	Oid			argtypes[1] = {INT4OID};
  	Datum		values[1];
  	char	   *sql;
  	bool		isnull;
  	int64		n;

  	values[0] = Int32GetDatum(PG_GETARG_INT32(1));

  	SPI_connect();

  	sql = psprintf("select count(*) from %s where a >= $1",
  				   quote_identifier(name));
  	SPI_execute_with_args(sql, 1, argtypes, values, NULL, true, 0);

  	n = DatumGetInt64(SPI_getbinval(SPI_tuptable->vals[0],
  									SPI_tuptable->tupdesc, 1, &isnull));

  	SPI_finish();

  	PG_RETURN_INT64(n);
  }

  /*
   * A plan prepared once and kept for the life of the process.  SPI_keepplan
   * moves the plan out of the memory SPI_finish frees; the static variables are
   * this backend's, like every static variable in a module.
   */
  static SPIPlanPtr obs_saved_plan = NULL;
  static int64 obs_plan_uses = 0;

  PG_FUNCTION_INFO_V1(obs_plan);

  Datum
  obs_plan(PG_FUNCTION_ARGS)
  {
  	Datum		values[1];
  	bool		isnull;
  	int64		n;
  	char	   *desc;
  	char	   *out;

  	values[0] = Int32GetDatum(PG_GETARG_INT32(0));

  	SPI_connect();

  	if (obs_saved_plan == NULL)
  	{
  		Oid			argtypes[1] = {INT4OID};
  		SPIPlanPtr	plan;

  		plan = SPI_prepare("select count(*) from obs_t where a >= $1",
  						   1, argtypes);
  		if (plan == NULL)
  			ereport(ERROR, (errmsg("obs_plan: could not prepare")));
  		if (SPI_keepplan(plan) != 0)
  			ereport(ERROR, (errmsg("obs_plan: could not keep the plan")));
  		obs_saved_plan = plan;
  	}

  	obs_plan_uses++;
  	SPI_execute_plan(obs_saved_plan, values, NULL, true, 0);

  	n = DatumGetInt64(SPI_getbinval(SPI_tuptable->vals[0],
  									SPI_tuptable->tupdesc, 1, &isnull));

  	desc = psprintf("%lld rows, one plan used %lld times, still valid: %s",
  					(long long) n, (long long) obs_plan_uses,
  					SPI_plan_is_valid(obs_saved_plan) ? "yes" : "no");
  	out = (char *) SPI_palloc(strlen(desc) + 1);
  	strcpy(out, desc);

  	SPI_finish();

  	PG_RETURN_TEXT_P(cstring_to_text(out));
  }

  /* A write through SPI, with the read only flag left to the caller. */
  PG_FUNCTION_INFO_V1(obs_insert);

  Datum
  obs_insert(PG_FUNCTION_ARGS)
  {
  	int32		a = PG_GETARG_INT32(0);
  	bool		read_only = PG_GETARG_BOOL(1);
  	char	   *sql;
  	int			ret;
  	int64		n;

  	SPI_connect();

  	sql = psprintf("insert into obs_t values (%d)", a);
  	ret = SPI_execute(sql, read_only, 0);

  	if (ret != SPI_OK_INSERT)
  		ereport(ERROR,
  				(errmsg("obs_insert: expected an insert, got %s",
  						SPI_result_code_string(ret))));

  	n = SPI_processed;

  	SPI_finish();

  	PG_RETURN_INT64(n);
  }

  /*
   * A procedure that commits between its statements.  SPI will only allow that
   * if it was connected in non atomic mode, which is only right if the caller
   * is a CALL that is not inside a transaction block of its own.
   */
  PG_FUNCTION_INFO_V1(obs_batch);

  Datum
  obs_batch(PG_FUNCTION_ARGS)
  {
  	int32		rows = PG_GETARG_INT32(0);
  	bool		nonatomic;
  	int32		i;

  	nonatomic = fcinfo->context != NULL &&
  		IsA(fcinfo->context, CallContext) &&
  		!((CallContext *) fcinfo->context)->atomic;

  	SPI_connect_ext(nonatomic ? SPI_OPT_NONATOMIC : 0);

  	for (i = 1; i <= rows; i++)
  	{
  		char	   *sql = psprintf("insert into obs_t values (%d)", 1000 + i);

  		SPI_execute(sql, false, 0);
  		SPI_commit();
  	}

  	SPI_finish();

  	PG_RETURN_VOID();
  }
  OBSC
  cat > Makefile <<'OBSMK'
  MODULES = obs
  PG_CONFIG = pg_config
  PGXS := $(shell $(PG_CONFIG) --pgxs)
  include $(PGXS)
  OBSMK
goal: |
  The same module again. This time keep a plan, write through SPI with the flag both ways, and compare the error a C function raises with the error its plpgsql twin raises.

  1. `plan.txt` -- three calls in one session, then the same call in a new one
  2. `write.txt` -- the refusal the insert gets with the read only flag true, the rows it inserts with the flag false, the table size afterwards, what the same C function does when it is declared stable, and the proof it wrote anyway
  3. `error.txt` -- the whole error a missing table gives through C, the whole error it gives through plpgsql, and what the next call in the same session returns
  4. `langs.txt` -- four languages with their handler and the library it lives in, then a view whose column is a call to the function, counted by the function, and what the view says
hints:
  - 'A plan kept with SPI_keepplan lives as long as the process, and the static that holds it is per backend.'
  - 'The read only flag is an argument to the execute, and the volatility in the create statement is a different thing.'
  - 'The line the plpgsql error has and the C error does not comes from an error context callback.'
  - 'The four languages are plpgsql, sql, c and internal, and only one of them has a handler.'
solution: |
  cd /home/learner/lab/spi-t2
  rm -f plan.txt write.txt error.txt langs.txt
  make > make.log 2>&1
  sudo make install > install.log 2>&1
  psql -w -X -d learner -q -c "create table obs_t (a int)" -c "insert into obs_t select g from generate_series(1, 20) g" -c "analyze obs_t" > /dev/null
  psql -w -X -d learner -q -c "create function obs_count(text) returns bigint as 'obs', 'obs_count' language c strict" -c "create function obs_plan(int) returns text as 'obs', 'obs_plan' language c strict" -c "create function obs_insert(int, boolean) returns bigint as 'obs', 'obs_insert' language c strict" -c "create function obs_insert_stable(int, boolean) returns bigint as 'obs', 'obs_insert' language c strict stable" > /dev/null
  psql -w -X -d learner -tAc "select obs_plan(15)" -tAc "select obs_plan(10)" -tAc "select obs_plan(1)" > plan.txt
  psql -w -X -d learner -tAc "select obs_plan(15) as a_new_session" >> plan.txt
  psql -w -X -d learner -c "select obs_insert(99, true) as with_read_only_true" 2>&1 | tail -2 > write.txt
  psql -w -X -d learner -tAc "select obs_insert(99, false) as rows_inserted" >> write.txt
  psql -w -X -d learner -tAc "select count(*) as rows_now from obs_t" >> write.txt
  psql -w -X -d learner -tAc "select obs_insert_stable(50, false) as the_same_function_declared_stable" >> write.txt
  psql -w -X -d learner -tAc "select count(*) as rows_with_fifty from obs_t where a = 50" >> write.txt
  psql -w -X -d learner -c "select obs_count('nosuchtable')" > error.txt 2>&1
  psql -w -X -d learner -q -c 'create function obp_count(n text) returns bigint language plpgsql as $fn$ declare r bigint; begin execute format($q$select count(*) from %I$q$, n) into r; return r; end $fn$' > /dev/null
  psql -w -X -d learner -c "select obp_count('nosuchtable')" >> error.txt 2>&1
  psql -w -X -d learner -c "select obs_count('nosuchtable')" -tAc "select obs_count('obs_t') as the_next_call_in_the_same_session" 2>&1 | tail -1 >> error.txt
  psql -w -X -d learner -tAc "select lanname, lanplcallfoid::regproc as handler, coalesce(probin, '') as library from pg_language left join pg_proc on pg_proc.oid = lanplcallfoid where lanname in ('plpgsql', 'c', 'internal', 'sql') order by lanname" > langs.txt
  psql -w -X -d learner -q -c "create view obs_v as select obs_count('obs_t') as n" > /dev/null
  psql -w -X -d learner -tAc "select obs_count('obs_v') as rows_in_the_view" >> langs.txt
  psql -w -X -d learner -tAc "select n as what_the_view_says from obs_v" >> langs.txt
  psql -w -X -d learner -q -c "drop view obs_v" -c "drop table obs_t" -c "drop function obs_count(text)" -c "drop function obs_plan(int)" -c "drop function obs_insert(int, boolean)" -c "drop function obs_insert_stable(int, boolean)" -c "drop function obp_count(text)" > /dev/null
  sudo make uninstall > /dev/null 2>&1
checks:
  - name: "the plan"
    run: cd /home/learner/lab/spi-t2 && test -s plan.txt && cat plan.txt
    expect: |
      6 rows, one plan used 1 times, still valid: yes
      11 rows, one plan used 2 times, still valid: yes
      20 rows, one plan used 3 times, still valid: yes
      6 rows, one plan used 1 times, still valid: yes
  - name: "the write"
    run: cd /home/learner/lab/spi-t2 && test -s write.txt && cat write.txt
    expect: |
      ERROR:  INSERT is not allowed in a non-volatile function
      CONTEXT:  SQL statement "insert into obs_t values (99)"
      1
      21
      1
      1
  - name: "the error"
    run: cd /home/learner/lab/spi-t2 && test -s error.txt && cat error.txt
    expect: |
      ERROR:  relation "nosuchtable" does not exist
      LINE 1: select count(*) from nosuchtable
                                   ^
      QUERY:  select count(*) from nosuchtable
      ERROR:  relation "nosuchtable" does not exist
      LINE 1: select count(*) from nosuchtable
                                   ^
      QUERY:  select count(*) from nosuchtable
      CONTEXT:  PL/pgSQL function obp_count(text) line 1 at EXECUTE
      22
  - name: "the languages"
    run: cd /home/learner/lab/spi-t2 && test -s langs.txt && cat langs.txt
    expect: |
      c|-|
      internal|-|
      plpgsql|plpgsql_call_handler|$libdir/plpgsql
      sql|-|
      1
      22
```

```task
id: p-sp-commit
title: "Committing, and the other engines"
folder: /home/learner/lab/spi-t3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/spi-t3
  cd /home/learner/lab/spi-t3
  rm -f commit.txt others.txt lite.txt clean.txt
  rm -f obs.c Makefile make.log install.log obs.so obs.o obs.bc
  sudo rm -f /usr/lib/postgresql/18/lib/obs.so
  psql -w -X -d learner -q -c "drop view if exists obs_v" -c "drop table if exists obs_t" -c 'drop table if exists "Odd Name"' -c "drop function if exists obs_count(text)" -c "drop function if exists obs_describe(text)" -c "drop function if exists obs_count_args(text, int)" -c "drop function if exists obs_plan(int)" -c "drop function if exists obs_insert(int, boolean)" -c "drop function if exists obs_insert_stable(int, boolean)" -c "drop procedure if exists obs_batch(int)" -c "drop function if exists obp_count(text)" > /dev/null 2>&1
  mysql learner -e "drop procedure if exists obs_count_p; drop table if exists obs_t" > /dev/null 2>&1
  rm -f /var/tmp/sp3.db
  cat > obs.c <<'OBSC'
  /* obs -- running SQL from C with the server programming interface. */
  #include "postgres.h"

  #include "catalog/pg_type.h"
  #include "executor/spi.h"
  #include "fmgr.h"
  #include "nodes/parsenodes.h"
  #include "utils/builtins.h"

  PG_MODULE_MAGIC;

  /*
   * The smallest useful SPI function: connect, run one query, read one value
   * out of the one row it returned, disconnect.
   */
  PG_FUNCTION_INFO_V1(obs_count);

  Datum
  obs_count(PG_FUNCTION_ARGS)
  {
  	char	   *name = text_to_cstring(PG_GETARG_TEXT_PP(0));
  	char	   *sql;
  	int			ret;
  	bool		isnull;
  	int64		n;

  	SPI_connect();

  	sql = psprintf("select count(*) from %s", quote_identifier(name));
  	ret = SPI_execute(sql, true, 0);

  	if (ret != SPI_OK_SELECT)
  		ereport(ERROR,
  				(errmsg("obs_count: expected a select, got %s",
  						SPI_result_code_string(ret))));

  	n = DatumGetInt64(SPI_getbinval(SPI_tuptable->vals[0],
  									SPI_tuptable->tupdesc, 1, &isnull));

  	SPI_finish();

  	PG_RETURN_INT64(n);
  }

  /*
   * What the result looks like, rather than what is in it.  The string is built
   * while SPI is connected, so it has to be copied with SPI_palloc to survive
   * SPI_finish, which frees everything allocated in between.
   */
  PG_FUNCTION_INFO_V1(obs_describe);

  Datum
  obs_describe(PG_FUNCTION_ARGS)
  {
  	char	   *name = text_to_cstring(PG_GETARG_TEXT_PP(0));
  	char	   *sql;
  	char	   *desc;
  	char	   *out;

  	SPI_connect();

  	sql = psprintf("select * from %s", quote_identifier(name));
  	SPI_execute(sql, true, 1);

  	desc = psprintf("%d columns, first is %s of type %s, %lu rows fetched",
  					SPI_tuptable->tupdesc->natts,
  					SPI_fname(SPI_tuptable->tupdesc, 1),
  					SPI_gettype(SPI_tuptable->tupdesc, 1),
  					(unsigned long) SPI_processed);

  	out = (char *) SPI_palloc(strlen(desc) + 1);
  	strcpy(out, desc);

  	SPI_finish();

  	PG_RETURN_TEXT_P(cstring_to_text(out));
  }

  /* The same count, with the value passed as a parameter instead of pasted in. */
  PG_FUNCTION_INFO_V1(obs_count_args);

  Datum
  obs_count_args(PG_FUNCTION_ARGS)
  {
  	char	   *name = text_to_cstring(PG_GETARG_TEXT_PP(0));
  	Oid			argtypes[1] = {INT4OID};
  	Datum		values[1];
  	char	   *sql;
  	bool		isnull;
  	int64		n;

  	values[0] = Int32GetDatum(PG_GETARG_INT32(1));

  	SPI_connect();

  	sql = psprintf("select count(*) from %s where a >= $1",
  				   quote_identifier(name));
  	SPI_execute_with_args(sql, 1, argtypes, values, NULL, true, 0);

  	n = DatumGetInt64(SPI_getbinval(SPI_tuptable->vals[0],
  									SPI_tuptable->tupdesc, 1, &isnull));

  	SPI_finish();

  	PG_RETURN_INT64(n);
  }

  /*
   * A plan prepared once and kept for the life of the process.  SPI_keepplan
   * moves the plan out of the memory SPI_finish frees; the static variables are
   * this backend's, like every static variable in a module.
   */
  static SPIPlanPtr obs_saved_plan = NULL;
  static int64 obs_plan_uses = 0;

  PG_FUNCTION_INFO_V1(obs_plan);

  Datum
  obs_plan(PG_FUNCTION_ARGS)
  {
  	Datum		values[1];
  	bool		isnull;
  	int64		n;
  	char	   *desc;
  	char	   *out;

  	values[0] = Int32GetDatum(PG_GETARG_INT32(0));

  	SPI_connect();

  	if (obs_saved_plan == NULL)
  	{
  		Oid			argtypes[1] = {INT4OID};
  		SPIPlanPtr	plan;

  		plan = SPI_prepare("select count(*) from obs_t where a >= $1",
  						   1, argtypes);
  		if (plan == NULL)
  			ereport(ERROR, (errmsg("obs_plan: could not prepare")));
  		if (SPI_keepplan(plan) != 0)
  			ereport(ERROR, (errmsg("obs_plan: could not keep the plan")));
  		obs_saved_plan = plan;
  	}

  	obs_plan_uses++;
  	SPI_execute_plan(obs_saved_plan, values, NULL, true, 0);

  	n = DatumGetInt64(SPI_getbinval(SPI_tuptable->vals[0],
  									SPI_tuptable->tupdesc, 1, &isnull));

  	desc = psprintf("%lld rows, one plan used %lld times, still valid: %s",
  					(long long) n, (long long) obs_plan_uses,
  					SPI_plan_is_valid(obs_saved_plan) ? "yes" : "no");
  	out = (char *) SPI_palloc(strlen(desc) + 1);
  	strcpy(out, desc);

  	SPI_finish();

  	PG_RETURN_TEXT_P(cstring_to_text(out));
  }

  /* A write through SPI, with the read only flag left to the caller. */
  PG_FUNCTION_INFO_V1(obs_insert);

  Datum
  obs_insert(PG_FUNCTION_ARGS)
  {
  	int32		a = PG_GETARG_INT32(0);
  	bool		read_only = PG_GETARG_BOOL(1);
  	char	   *sql;
  	int			ret;
  	int64		n;

  	SPI_connect();

  	sql = psprintf("insert into obs_t values (%d)", a);
  	ret = SPI_execute(sql, read_only, 0);

  	if (ret != SPI_OK_INSERT)
  		ereport(ERROR,
  				(errmsg("obs_insert: expected an insert, got %s",
  						SPI_result_code_string(ret))));

  	n = SPI_processed;

  	SPI_finish();

  	PG_RETURN_INT64(n);
  }

  /*
   * A procedure that commits between its statements.  SPI will only allow that
   * if it was connected in non atomic mode, which is only right if the caller
   * is a CALL that is not inside a transaction block of its own.
   */
  PG_FUNCTION_INFO_V1(obs_batch);

  Datum
  obs_batch(PG_FUNCTION_ARGS)
  {
  	int32		rows = PG_GETARG_INT32(0);
  	bool		nonatomic;
  	int32		i;

  	nonatomic = fcinfo->context != NULL &&
  		IsA(fcinfo->context, CallContext) &&
  		!((CallContext *) fcinfo->context)->atomic;

  	SPI_connect_ext(nonatomic ? SPI_OPT_NONATOMIC : 0);

  	for (i = 1; i <= rows; i++)
  	{
  		char	   *sql = psprintf("insert into obs_t values (%d)", 1000 + i);

  		SPI_execute(sql, false, 0);
  		SPI_commit();
  	}

  	SPI_finish();

  	PG_RETURN_VOID();
  }
  OBSC
  cat > Makefile <<'OBSMK'
  MODULES = obs
  PG_CONFIG = pg_config
  PGXS := $(shell $(PG_CONFIG) --pgxs)
  include $(PGXS)
  OBSMK
  cat > obs_count_p.sql <<'OBSMY'
  delimiter $$
  create procedure obs_count_p(in t varchar(64), out n bigint)
  begin
    set @q = concat('select count(*) into @c from ', t);
    prepare s from @q;
    execute s;
    deallocate prepare s;
    set n = @c;
  end$$
  delimiter ;
  OBSMY
goal: |
  The module one last time, for the procedure that commits between its statements, and then what the other two engines offer instead of an interface for running SQL from C.

  1. `commit.txt` -- the call outside a transaction block and how many rows it added, the same call inside one and the refusal, how many rows there are above a thousand after that, and the whole table
  2. `others.txt` -- the MySQL procedure as a file, what it counts when it is called, its row in the routines catalogue, and the refusal the compiled form gets
  3. `lite.txt` -- how many columns a SQLite function reports for a table, the table listing that same mechanism gives, and the function kinds the engine registered
  4. `clean.txt` -- how many lines the uninstall printed, what make clean removed, the counts that prove the functions and tables went, the MySQL table count, the missing library and database file, and the files left in the folder
hints:
  - 'A procedure may commit only if it was called outside a transaction block, which it finds out from its call context.'
  - 'The MySQL body has several statements in it, so the client has to be told about the delimiter, which is why it is a file.'
  - 'The SQLite functions that return rows are selected from like tables and take an argument like functions.'
  - 'The uninstall target removes exactly what the install put there, and make clean removes what the build made.'
solution: |
  cd /home/learner/lab/spi-t3
  rm -f commit.txt others.txt lite.txt clean.txt
  make > make.log 2>&1
  sudo make install > install.log 2>&1
  psql -w -X -d learner -q -c "create table obs_t (a int)" -c "insert into obs_t select g from generate_series(1, 20) g" > /dev/null
  psql -w -X -d learner -q -c "create procedure obs_batch(int) language c as 'obs', 'obs_batch'" > /dev/null
  psql -w -X -d learner -c "call obs_batch(3)" > commit.txt
  psql -w -X -d learner -tAc "select count(*) as rows_the_procedure_added from obs_t where a > 1000" >> commit.txt
  psql -w -X -d learner -c "begin" -c "call obs_batch(2)" -c "rollback" 2>&1 | tail -3 >> commit.txt
  psql -w -X -d learner -tAc "select count(*) as rows_above_a_thousand_now from obs_t where a > 1000" >> commit.txt
  psql -w -X -d learner -tAc "select count(*) as every_row from obs_t" >> commit.txt
  cat obs_count_p.sql > others.txt
  mysql learner < obs_count_p.sql
  mysql learner -e "create table obs_t (a int); insert into obs_t values (1), (2), (3)"
  mysql learner -e "call obs_count_p('obs_t', @out); select @out as what_the_procedure_counted" >> others.txt
  mysql learner -e "select routine_name, routine_type, sql_data_access, external_language from information_schema.routines where routine_schema = 'learner'" >> others.txt
  mysql learner -e "create function obs_c returns integer soname 'obs.so'" 2>&1 | tail -1 >> others.txt
  sqlite3 /var/tmp/sp3.db "create table t (a int, b text)" "insert into t values (1, 'x')" "select count(*) as columns_in_t from pragma_table_info('t')" > lite.txt
  sqlite3 /var/tmp/sp3.db -table "select schema, name, ncol, wr, strict from pragma_table_list where schema = 'main'" >> lite.txt
  sqlite3 /var/tmp/sp3.db "select type, count(*) as n from pragma_function_list group by type order by type" >> lite.txt
  psql -w -X -d learner -q -c "drop table obs_t" -c "drop procedure obs_batch(int)" > /dev/null
  sudo make uninstall 2>&1 | grep -c "" > clean.txt
  make clean 2>&1 | tr '\n' ' ' | tr -s ' ' >> clean.txt
  echo >> clean.txt
  mysql learner -e "drop procedure obs_count_p; drop table obs_t"
  rm -f /var/tmp/sp3.db make.log install.log
  psql -w -X -d learner -tAc "select (select count(*) from pg_proc where probin = 'obs') as functions_left, (select count(*) from pg_class where relname = 'obs_t') as tables_left" >> clean.txt
  mysql learner -e "select count(*) as mysql_tables from information_schema.tables where table_schema = 'learner'" >> clean.txt
  ls -1 /usr/lib/postgresql/18/lib/obs.so /var/tmp/sp3.db 2>&1 | tail -2 >> clean.txt
  ls -1 | tr '\n' ' ' >> clean.txt
  echo >> clean.txt
checks:
  - name: "the commits"
    run: cd /home/learner/lab/spi-t3 && test -s commit.txt && cat commit.txt
    expect: |
      CALL
      3
      BEGIN
      ERROR:  invalid transaction termination
      ROLLBACK
      3
      23
  - name: "the other engine"
    run: cd /home/learner/lab/spi-t3 && test -s others.txt && cat others.txt
    expect: |
      delimiter $$
      create procedure obs_count_p(in t varchar(64), out n bigint)
      begin
        set @q = concat('select count(*) into @c from ', t);
        prepare s from @q;
        execute s;
        deallocate prepare s;
        set n = @c;
      end$$
      delimiter ;
      what_the_procedure_counted
      3
      ROUTINE_NAME	ROUTINE_TYPE	SQL_DATA_ACCESS	EXTERNAL_LANGUAGE
      obs_count_p	PROCEDURE	CONTAINS SQL	SQL
      ERROR 1126 (HY000) at line 1: Can't open shared library 'obs.so' (errno: 11 /usr/lib/mysql/plugin/obs.so: cannot open shared object file: No such file or directory)
  - name: "the file engine"
    run: cd /home/learner/lab/spi-t3 && test -s lite.txt && cat lite.txt
    expect: |
      2
      +--------+---------------+------+----+--------+
      | schema |     name      | ncol | wr | strict |
      +--------+---------------+------+----+--------+
      | main   | t             | 2    | 0  | 0      |
      | main   | sqlite_schema | 5    | 0  | 0      |
      +--------+---------------+------+----+--------+
      a|1
      s|180
      w|30
  - name: "nothing left"
    run: cd /home/learner/lab/spi-t3 && test -s clean.txt && cat clean.txt
    expect: |
      3
      rm -f obs.so obs.o \ obs.bc 
      0|0
      mysql_tables
      0
      ls: cannot access '/usr/lib/postgresql/18/lib/obs.so': No such file or directory
      ls: cannot access '/var/tmp/sp3.db': No such file or directory
      Makefile clean.txt commit.txt lite.txt obs.c obs_count_p.sql others.txt 
```
