---
id: memory-contexts-and-errors
title: "Memory contexts and errors"
summary: "Server code never frees anything by hand: it allocates in a context and something else resets it. And it never returns an error code: it raises, and the transaction unwinds. Both of those are one mechanism each, and this lesson is the whole of both."
minutes: 45
objectives:
  - "Name the three lifetimes a server side allocation can have and pick the right one."
  - "Create a context of your own, allocate in it, and free all of it at once."
  - "Raise a report at each level the server has, with a detail and a hint and a code of your own."
  - "Catch an error from C and carry on, and say why the catch needs a subtransaction."
  - "Install an error context callback so your errors say where they came from."
---

Two things about C inside the server are not like C anywhere else.

The first is memory. You call the allocator and you almost never call the deallocator, because everything you allocate belongs to a context, and somebody else resets that context at the end of the tuple or the query or the transaction. Getting this right is a matter of choosing which context, and the cost of getting it wrong is a backend that grows until it is killed.

The second is errors. There is no error return. You raise, and what happens next is that the stack unwinds past every one of your frames to the place that started the statement, the transaction aborts, and your code's cleanup never runs. Which is fine, because the abort cleans up better than you would have.

The lesson before this one met both of these in passing: a string that has to be copied before the disconnect frees it, and an error that never came back, which is the shape every error in [[triggers]] and every refusal a function gives has underneath it. This one is the mechanism underneath them.

The lab is one module of two hundred and forty nine lines with eight entry points, installed into the course cluster. The course MySQL server and a SQLite file come in at the end.

## What a backend's memory looks like

Every context a backend has is in a view:

```console runnable
$ psql -w -X -d learner -tAc "select count(*) as contexts_in_a_fresh_session from pg_backend_memory_contexts"
122
```

```console runnable
$ psql -w -X -d learner -c "select name, type, level from pg_backend_memory_contexts where level <= 2 and name not like 'index info' order by level, name limit 12"
                      name                      |   type   | level 
------------------------------------------------+----------+-------
 TopMemoryContext                               | AllocSet |     1
 CacheMemoryContext                             | AllocSet |     2
 ErrorContext                                   | AllocSet |     2
 GUCMemoryContext                               | AllocSet |     2
 LOCALLOCK hash                                 | AllocSet |     2
 Map from relid to OID of cached composite type | AllocSet |     2
 MdSmgr                                         | AllocSet |     2
 MessageContext                                 | AllocSet |     2
 Operator class cache                           | AllocSet |     2
 Operator lookup cache                          | AllocSet |     2
 PgStat Pending                                 | AllocSet |     2
 PgStat Shared Ref                              | AllocSet |     2
(12 rows)
```

One root and a set of children under it, and the names are a tour of the server: a cache of plans, a context for the current message, one for errors, one per set of settings. The one with eighty seven copies is worth a line of its own:

```console runnable
$ psql -w -X -d learner -tAc "select count(*) as contexts_called_index_info from pg_backend_memory_contexts where name = 'index info'"
87
```

That is one context per index the session has opened, which is what a context is for: a set of allocations with one lifetime and one name, freed in one call when the thing they belong to goes away.

Three of the names in that listing are the three lifetimes anything you allocate can have, and choosing between them is the whole skill. A per tuple context is reset after every row. A per query context goes when the query ends. The top one goes when the process exits, which means never, which means anything you put there and forget is a leak for the life of the connection.

## The module

```console runnable
$ cd /home/learner/lab/mem
```

```console runnable
$ ls -1
Makefile
obm-signal.sql
obm.c
```

```console runnable
$ grep -c '' obm.c
249
```

```console runnable
$ grep -n "^obm_" obm.c | tr '\n' ' '; echo
20:obm_where(PG_FUNCTION_ARGS) 38:obm_keep(PG_FUNCTION_ARGS) 61:obm_free(PG_FUNCTION_ARGS) 78:obm_scratch(PG_FUNCTION_ARGS) 111:obm_cache(PG_FUNCTION_ARGS) 135:obm_say(PG_FUNCTION_ARGS) 175:obm_try(PG_FUNCTION_ARGS) 225:obm_callback(void *arg) 233:obm_context(PG_FUNCTION_ARGS) 
```

Eight entry points, and the first one just says where it is:

```console runnable
$ sed -n '19,27p' obm.c
Datum
obm_where(PG_FUNCTION_ARGS)
{
	MemoryContext me = CurrentMemoryContext;
	const char *up = me->parent ? me->parent->name : "nothing";
	char	   *s = psprintf("%s, inside %s", me->name, up);

	PG_RETURN_TEXT_P(cstring_to_text(s));
}
```

The current context is a global the server moves around as it works, and reading its name is the cheapest way to find out what the server thinks your code is doing.

The second allocates in a context of its own, created once and never reset:

```console runnable
$ sed -n '33,53p' obm.c
static MemoryContext obm_ctx = NULL;

PG_FUNCTION_INFO_V1(obm_keep);

Datum
obm_keep(PG_FUNCTION_ARGS)
{
	int32		bytes = PG_GETARG_INT32(0);
	MemoryContext old;

	if (obm_ctx == NULL)
		obm_ctx = AllocSetContextCreate(TopMemoryContext,
										"obm kept",
										ALLOCSET_SMALL_SIZES);

	old = MemoryContextSwitchTo(obm_ctx);
	(void) palloc0(bytes);
	MemoryContextSwitchTo(old);

	PG_RETURN_TEXT_P(cstring_to_text("allocated in obm kept"));
}
```

That is deliberately the wrong pattern, and the lesson measures it below. The right one is the third:

```console runnable
$ sed -n '78,102p' obm.c
obm_scratch(PG_FUNCTION_ARGS)
{
	int32		rows = PG_GETARG_INT32(0);
	MemoryContext ctx;
	MemoryContext old;
	int64		total = 0;
	int32		i;

	ctx = AllocSetContextCreate(CurrentMemoryContext,
								"obm scratch",
								ALLOCSET_SMALL_SIZES);
	old = MemoryContextSwitchTo(ctx);

	for (i = 1; i <= rows; i++)
	{
		char	   *s = psprintf("row %d of %d", i, rows);

		total += strlen(s);
	}

	MemoryContextSwitchTo(old);
	MemoryContextDelete(ctx);

	PG_RETURN_INT64(total);
}
```

A context created at the top of the call, everything allocated in it, one delete at the bottom. No frees, no bookkeeping, no path through the function that can forget one, and if the function raises halfway through, the context is a child of a context the abort will reset anyway. That shape is most of the server.

The fourth is the one between the two, and it is the one people miss:

```console runnable
$ sed -n '111,126p' obm.c
obm_cache(PG_FUNCTION_ARGS)
{
	int64	   *calls = (int64 *) fcinfo->flinfo->fn_extra;

	if (calls == NULL)
	{
		calls = (int64 *) MemoryContextAlloc(fcinfo->flinfo->fn_mcxt,
											 sizeof(int64));
		*calls = 0;
		fcinfo->flinfo->fn_extra = calls;
	}

	(*calls)++;

	PG_RETURN_INT64(*calls);
}
```

The function manager keeps a structure per function per plan, with a memory context and a pointer you can use for whatever you like. Something expensive to work out from the arguments goes there, computed on the first call and reused for the rest of the query.

The fifth is a report at whichever level was asked for, with every part a message can have:

```console runnable
$ sed -n '155,162p' obm.c
		ereport(ERROR,
				(errcode(ERRCODE_INVALID_PARAMETER_VALUE),
				 errmsg("obm: no such level: %s", level)));

	ereport(elevel,
			(errcode(MAKE_SQLSTATE('O', 'B', '0', '0', '1')),
			 errmsg("obm: a report at %s", level),
			 errdetail("The detail line says more about the same thing."),
```

A message, a detail, a hint, and a code. The code is the five characters a client sees as the SQLSTATE, and the macro makes one up out of five characters because a module is allowed its own.

The sixth catches:

```console runnable
$ sed -n '175,183p' obm.c
obm_try(PG_FUNCTION_ARGS)
{
	char	   *sql = text_to_cstring(PG_GETARG_TEXT_PP(0));
	MemoryContext caller = CurrentMemoryContext;
	ResourceOwner owner = CurrentResourceOwner;
	char	   *out;
	uint64		processed = 0;

	SPI_connect();
```

```console runnable
$ sed -n '185,216p' obm.c

	PG_TRY();
	{
		(void) SPI_execute(sql, true, 0);
		processed = SPI_processed;

		ReleaseCurrentSubTransaction();
		MemoryContextSwitchTo(caller);
		CurrentResourceOwner = owner;

		out = psprintf("ran, %lu rows", (unsigned long) processed);
	}
	PG_CATCH();
	{
		ErrorData  *ed;

		MemoryContextSwitchTo(caller);
		ed = CopyErrorData();
		FlushErrorState();

		RollbackAndReleaseCurrentSubTransaction();
		MemoryContextSwitchTo(caller);
		CurrentResourceOwner = owner;

		out = psprintf("caught %s: %s",
					   unpack_sql_state(ed->sqlerrcode), ed->message);
		FreeErrorData(ed);
	}
	PG_END_TRY();

	SPI_finish();
```

The two macros are a setjmp and a longjmp with the server's error stack wrapped around them, so the catch block runs with the error still in place: it copies what it needs, clears the error state, and then the function carries on. The subtransaction is the part that is not optional. An error can leave the database in a state nobody can describe: half a buffer pinned, a lock taken, a catalogue entry started. The only thing that puts all of that back is a transaction boundary, so a catch that intends to continue has to roll something back, and a subtransaction is the smallest something there is.

The last one installs a callback:

```console runnable
$ sed -n '224,245p' obm.c
static void
obm_callback(void *arg)
{
	errcontext("obm was busy with %s", (char *) arg);
}

PG_FUNCTION_INFO_V1(obm_context);

Datum
obm_context(PG_FUNCTION_ARGS)
{
	char	   *what = text_to_cstring(PG_GETARG_TEXT_PP(0));
	ErrorContextCallback ecb;

	ecb.callback = obm_callback;
	ecb.arg = (void *) what;
	ecb.previous = error_context_stack;
	error_context_stack = &ecb;

	ereport(ERROR,
			(errcode(ERRCODE_RAISE_EXCEPTION),
			 errmsg("obm: the error itself")));
```

That is the line the lesson before this one said was missing.

## Building and installing it

```console runnable
$ cat Makefile
MODULES = obm
PG_CONFIG = pg_config
PGXS := $(shell $(PG_CONFIG) --pgxs)
include $(PGXS)
```

```console runnable
$ make > make.log 2>&1; grep -c '' make.log
3
```

```console runnable
$ sudo make install 2>&1 | grep -E "install -c" | sed -E "s/ -c -m ([0-9]+) / mode \1 /"
/usr/bin/install mode 755  obm.so '/usr/lib/postgresql/18/lib/'
/usr/bin/install mode 644 obm.bc '/usr/lib/postgresql/18/lib/bitcode'/obm/./
```

```console runnable
$ stat -c "%a %U:%G %n" /usr/lib/postgresql/18/lib/obm.so
755 root:root /usr/lib/postgresql/18/lib/obm.so
```

```console runnable
$ psql -w -X -d learner -q -c "create function obm_where() returns text as 'obm', 'obm_where' language c" -c "create function obm_keep(int) returns text as 'obm', 'obm_keep' language c strict" -c "create function obm_free() returns boolean as 'obm', 'obm_free' language c" -c "create function obm_scratch(int) returns bigint as 'obm', 'obm_scratch' language c strict" -c "create function obm_cache() returns bigint as 'obm', 'obm_cache' language c" -c "create function obm_say(text) returns text as 'obm', 'obm_say' language c strict" -c "create function obm_try(text) returns text as 'obm', 'obm_try' language c strict" -c "create function obm_context(text) returns text as 'obm', 'obm_context' language c strict"
```

```console runnable
$ psql -w -X -d learner -tAc "select proname, provolatile, proisstrict from pg_proc where probin = 'obm' order by proname"
obm_cache|v|f
obm_context|v|t
obm_free|v|f
obm_keep|v|t
obm_say|v|t
obm_scratch|v|t
obm_try|v|t
obm_where|v|f
```

Eight functions, every one of them volatile, three of them not strict because they take no argument.

## Where a function runs

```console runnable
$ psql -w -X -d learner -tAc "select obm_where()"
ExprContext, inside ExecutorState
```

```console runnable
$ psql -w -X -d learner -tAc "select obm_where() from generate_series(1, 2)"
ExprContext, inside ExecutorState
ExprContext, inside ExecutorState
```

The context is an expression context, inside the executor's own, and it is reset after every row, which is why a function that allocates a few hundred bytes per call and frees none of them costs nothing at all. Most functions in the server never think about memory because of that one fact.

## State that lasts exactly one query

```console runnable
$ psql -w -X -d learner -c "select obm_cache() as calls from generate_series(1, 5)"
 calls 
-------
     1
     2
     3
     4
     5
(5 rows)
```

One to five, because the function manager made one structure for that one call in that one plan and handed it back each time. Two calls in the same query:

```console runnable
$ psql -w -X -d learner -c "select obm_cache() as one, obm_cache() as the_other from generate_series(1, 3)"
 one | the_other 
-----+-----------
   1 |         1
   2 |         2
   3 |         3
(3 rows)
```

Two counters, because there are two expressions and each gets its own structure. And a new query:

```console runnable
$ psql -w -X -d learner -tAc "select obm_cache() as a_new_query"
1
```

Back to one. That is the middle lifetime: longer than a row, shorter than a session, and the right place for anything derived from the arguments that does not change while the query runs.

## A context for one call

```console runnable
$ psql -w -X -d learner -tAc "select obm_scratch(1000) as bytes_of_strings_built"
14893
```

Fourteen thousand bytes of strings built one at a time with no free anywhere in the function, and afterwards:

```console runnable
$ psql -w -X -d learner -tAc "select count(*) as contexts_called_obm_scratch from pg_backend_memory_contexts where name = 'obm scratch'"
0
```

No context by that name, because the delete at the bottom of the function took the whole thing. That is what you are buying: the function's memory discipline is one line, and it is correct even if the function raises before reaching it.

## A context that is never reset

```console runnable
$ psql -w -X -d learner -c "select obm_keep(4096)" -c "select name, type, level, (total_bytes > 0) as has_memory from pg_backend_memory_contexts where name = 'obm kept'"
       obm_keep        
-----------------------
 allocated in obm kept
(1 row)

   name   |   type   | level | has_memory 
----------+----------+-------+------------
 obm kept | AllocSet |     2 | t
(1 row)
```

A context of ours, a child of the longest lived context there is, holding what one call put in it. Two thousand more calls:

```console runnable
$ psql -w -X -d learner -c "select count(*) as calls from (select obm_keep(4096) from generate_series(1, 2000)) s" -c "select (total_bytes > 8000000) as over_eight_megabytes, (total_nblocks > 10) as several_blocks, (free_bytes < total_bytes) as mostly_used from pg_backend_memory_contexts where name = 'obm kept'"
 calls 
-------
  2000
(1 row)

 over_eight_megabytes | several_blocks | mostly_used 
----------------------+----------------+-------------
 t                    | t              | t
(1 row)
```

Eight megabytes in this backend, from two thousand calls of a function that looks harmless, and nothing will ever reclaim it while the connection is open. This is what a leak in server code is: not a lost pointer, because the pointer is right there in the context, but an allocation in a context whose lifetime is longer than the thing it was for.

The cure is the delete:

```console runnable
$ psql -w -X -d learner -c "select obm_keep(4096) is not null as allocated" -c "select obm_free() as freed" -c "select count(*) as kept_contexts_now from pg_backend_memory_contexts where name = 'obm kept'" -c "select obm_free() as a_second_free"
 allocated 
-----------
 t
(1 row)

 freed 
-------
 t
(1 row)

 kept_contexts_now 
-------------------
                 0
(1 row)

 a_second_free 
---------------
 f
(1 row)
```

One call frees everything in it, the row goes, and a second call has nothing to do. A context is not reference counted and does not need to be: whoever created it knows when it is finished.

## The levels

```console runnable
$ psql -w -X -d learner -c "show client_min_messages" -c "show log_min_messages"
 client_min_messages 
---------------------
 notice
(1 row)

 log_min_messages 
------------------
 warning
(1 row)
```

Two settings decide where a report goes, and both have to be read to understand what you saw. Below the first threshold, a report reaches nobody:

```console runnable
$ psql -w -X -d learner -c "select obm_say('debug')" 2>&1 | head -3
      obm_say      
-------------------
 the call returned
```

The call returned and nothing was printed, because a debug report needs somebody to ask for it:

```console runnable
$ psql -w -X -d learner -c "set client_min_messages = debug1" -c "select obm_say('debug')" 2>&1 | head -5
SET
DEBUG:  obm: a report at debug
DETAIL:  The detail line says more about the same thing.
HINT:  The hint line says what to do about it.
      obm_say      
```

```console runnable
$ psql -w -X -d learner -c "select obm_say('log')" 2>&1 | head -3
      obm_say      
-------------------
 the call returned
```

A log report is the other half of the pair: it is for the file rather than for the client, so the client sees nothing even though the server wrote the line. Three levels do reach the client by default:

```console runnable
$ psql -w -X -d learner -c "select obm_say('info')" 2>&1 | head -6
INFO:  obm: a report at info
DETAIL:  The detail line says more about the same thing.
HINT:  The hint line says what to do about it.
      obm_say      
-------------------
 the call returned
```

```console runnable
$ psql -w -X -d learner -c "select obm_say('notice')" 2>&1 | head -6
NOTICE:  obm: a report at notice
DETAIL:  The detail line says more about the same thing.
HINT:  The hint line says what to do about it.
      obm_say      
-------------------
 the call returned
```

```console runnable
$ psql -w -X -d learner -c "select obm_say('warning')" 2>&1 | head -6
WARNING:  obm: a report at warning
DETAIL:  The detail line says more about the same thing.
HINT:  The hint line says what to do about it.
      obm_say      
-------------------
 the call returned
```

Those three differ only in the word at the front and in whether a client library treats them as something to show a user. All three return, and the function's return value arrives as usual.

Then the one that does not return:

```console runnable
$ psql -w -X -d learner -c "select obm_say('error')" 2>&1 | head -4
ERROR:  obm: a report at error
DETAIL:  The detail line says more about the same thing.
HINT:  The hint line says what to do about it.
```

The detail and the hint came with it, the function's return value did not, and the statement is over. A level the function does not know about is an error too, and the code shows what a module's own refusal looks like:

```console runnable
$ psql -w -X -d learner -c "select obm_say('nosuchlevel')" 2>&1 | head -2
ERROR:  obm: no such level: nosuchlevel
```

## The code and the location

```console runnable
$ psql -w -X -d learner -c "\set VERBOSITY verbose" -c "select obm_say('error')" 2>&1 | head -5
ERROR:  OB001: obm: a report at error
DETAIL:  The detail line says more about the same thing.
HINT:  The hint line says what to do about it.
LOCATION:  obm_say, obm.c:159
```

Verbose mode prints two more things. The five characters after the level are the SQLSTATE, which is our own, made up in the module out of letters, and which is the only part of an error a program should ever branch on. The location is the function and the line in the C file, which is there because the report macro captures them for free, and which is the fastest way from a complaint in a log to the line that wrote it.

The SQLSTATE being ours means a handler can ask for it by name:

```console runnable
$ psql -w -X -d learner -c "do \$d\$ begin perform obm_say('error'); exception when sqlstate 'OB001' then raise notice 'the handler got %', sqlerrm; end \$d\$" 2>&1 | head -3
NOTICE:  the handler got obm: a report at error
DO
```

A plpgsql handler of the kind [[functions-and-procedures]] is built out of caught an error raised in C, by its code, and did something about it. Nothing in the handler knows or cares that the error came from a shared library.

## The same machinery from plpgsql

```console runnable
$ psql -w -X -d learner -c "do \$d\$ begin raise notice using message = 'obp: a report at notice', detail = 'The detail line says more about the same thing.', hint = 'The hint line says what to do about it.'; end \$d\$" 2>&1 | head -4
NOTICE:  obp: a report at notice
DETAIL:  The detail line says more about the same thing.
HINT:  The hint line says what to do about it.
DO
```

```console runnable
$ psql -w -X -d learner -c "\set VERBOSITY verbose" -c "do \$d\$ begin raise exception using message = 'obp: a report at error', errcode = 'OB001'; end \$d\$" 2>&1 | head -4
ERROR:  OB001: obp: a report at error
CONTEXT:  PL/pgSQL function inline_code_block line 1 at RAISE
LOCATION:  exec_stmt_raise, pl_exec.c:3909
```

The same message, the same detail, the same hint, the same five characters. The statement in plpgsql that raises is a thin wrapper over the report macro our C calls, which is why the two are indistinguishable from the client: the detail and the hint and the code are not decorations plpgsql added, they are fields of the server's error structure, and a module fills them in the same way.

And the catching side:

```console runnable
$ psql -w -X -d learner -c "do \$d\$ declare st text; m text; cx text; begin perform obm_context('a job of some kind'); exception when others then get stacked diagnostics st = returned_sqlstate, m = message_text, cx = pg_exception_context; raise notice 'state %', st; raise notice 'message %', m; raise notice 'context %', cx; end \$d\$" 2>&1 | head -8
NOTICE:  state P0001
NOTICE:  message obm: the error itself
NOTICE:  context obm was busy with a job of some kind
SQL statement "SELECT obm_context('a job of some kind')"
PL/pgSQL function inline_code_block line 1 at PERFORM
DO
```

The state is the code the module chose for a raised exception, the message is ours, and the context is the callback our module installed followed by the statement that called it and the line of the block that ran the statement. A plpgsql handler reads that out of the same structure the C catch block copies.

## Catching in C

```console runnable
$ psql -w -X -d learner -tAc "select obm_try('select 1')"
ran, 1 rows
```

```console runnable
$ psql -w -X -d learner -tAc "select obm_try('select count(*) from pg_class')"
ran, 1 rows
```

```console runnable
$ psql -w -X -d learner -tAc "select obm_try('select 1/0')"
caught 22012: division by zero
```

```console runnable
$ psql -w -X -d learner -tAc "select obm_try('select * from nosuchtable')"
caught 42P01: relation "nosuchtable" does not exist
```

Two statements that worked and two that did not, with the code and the message read out of the error and the function returning normally in all four cases. The one with the read only flag is the third kind:

```console runnable
$ psql -w -X -d learner -q -c "create table obm_t (a int)" -c "insert into obm_t values (1)" > /dev/null
```

```console runnable
$ psql -w -X -d learner -tAc "select obm_try('insert into obm_t values (2)')"
caught 0A000: INSERT is not allowed in a non-volatile function
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) as rows_in_obm_t from obm_t"
1
```

Caught, the row not inserted, and the function still able to run the next statement. Nothing about the session is damaged: the subtransaction took the failure, the rollback put the state back, and the error state was flushed before anything else ran.

Two warnings about this, both from the server's own code. The first is that a catch which does not roll anything back is only safe for a failure that touched nothing, which in practice means almost none of them. The second is that a loop which catches an error per row pays for a subtransaction per row, and a subtransaction is not free, which is why a plpgsql loop with an exception block in it is slower than the same loop without one by a margin people notice.

## A line that says where

```console runnable
$ psql -w -X -d learner -tAc "select obm_try('select 1') as the_session_is_still_fine"
ran, 1 rows
```

That is the whole difference between our module's errors and plpgsql's, from the lesson before: three lines of C that push a callback onto a stack, and the server calls every callback on the stack when it builds a message. The callback runs while the error is being reported, so it can describe whatever the module was doing at the time, which is how a parser or a loader or a background job turns a bare message into one you can act on.

## The one that ends the session

```console runnable
$ psql -w -X -d learner -c "select obm_context('a job of some kind')" 2>&1 | head -3
ERROR:  obm: the error itself
CONTEXT:  obm was busy with a job of some kind
```

```console runnable
$ psql -w -X -d learner -c "select obm_say('fatal')" 2>&1 | head -6
FATAL:  obm: a report at fatal
DETAIL:  The detail line says more about the same thing.
HINT:  The hint line says what to do about it.
server closed the connection unexpectedly
	This probably means the server terminated abnormally
	before or while processing the request.
```

A report above the error level does not just end the statement. It ends the backend, the client sees the connection go, and the next connection is a new process which is fine. There is one level above that which takes the whole cluster down and restarts it, and no module has any business using it: it exists for the server's own checks on things that cannot be true.

```console runnable
$ psql -w -X -d learner -tAc "select 1 as the_next_connection"
1
```

The cluster is where it was.

## What MySQL has

MySQL has no memory contexts you can see and nothing to put in one, because there is no interface that would let your code allocate inside the server in the first place. What it does have, and in a form that is almost line for line the standard, is the error side.

```console runnable
$ pgrep -c -x postgres
9
```

```console runnable
$ cat obm-signal.sql
delimiter $$
create procedure obm_raise(in n int)
begin
  declare obm_trouble condition for sqlstate 'OB001';
  if n < 0 then
    signal obm_trouble set message_text = 'obm: a report at error', mysql_errno = 1644;
  end if;
  select n as the_value_was_fine;
end$$
create procedure obm_catch(in n int)
begin
  declare st char(5);
  declare msg text;
  declare eno int;
  declare continue handler for sqlstate 'OB001'
  begin
    get diagnostics condition 1 st = returned_sqlstate, msg = message_text, eno = mysql_errno;
    select st as caught_state, eno as caught_number, msg as caught_message;
  end;
  call obm_raise(n);
end$$
delimiter ;
```

```console runnable
$ mysql learner < obm-signal.sql
```

```console runnable
$ mysql learner -e "call obm_raise(1)"
the_value_was_fine
1
```

A condition name declared for a SQLSTATE, a statement that raises it with a message and a number of its own, and a handler that catches that SQLSTATE, reads three fields out of the diagnostics area, and continues. Every one of those has a counterpart in the Postgres part of this lesson: the condition name is the macro that makes a SQLSTATE, the raise is the report, the handler is the catch block, and the diagnostics area is the error structure the catch copies.

What this engine has that Postgres does not is the same condition arriving at two different levels depending on a setting:

```console runnable
$ mysql learner -e "call obm_raise(-1)" 2>&1 | tail -1
ERROR 1644 (OB001) at line 1: obm: a report at error
```

```console runnable
$ mysql learner -e "call obm_catch(-1)"
caught_state	caught_number	caught_message
OB001	1644	obm: a report at error
```

The same value, the same column, the same code, and it is an error or a warning according to the strictness of the session. In Postgres a report's level is decided by the code that raises it and the settings only decide who is told; here the level itself moves.

```console runnable
$ mysql learner -e "create table obm_t (a tinyint); insert into obm_t values (1); update obm_t set a = 200" 2>&1 | tail -1
ERROR 1264 (22003) at line 1: Out of range value for column 'a' at row 1
```

A thousand and twenty four conditions are kept per statement, which is the other difference: this engine accumulates a list you read afterwards, where Postgres reports each one as it happens. And the one reading about memory is that there is nothing to read, because the instrumentation that would show it is switched off in this build.

## What SQLite has

SQLite has no report levels at all. A statement either works or it fails, and there is nothing between: no notices, no warnings, no detail line, no hint.

```console runnable
$ mysql learner -e "set sql_mode = ''; update obm_t set a = 200; show warnings" 2>&1 | tail -2
Level	Code	Message
Warning	1264	Out of range value for column 'a' at row 1
```

The two things it does have are a function that raises from inside a trigger, with your own message:

```console runnable
$ mysql learner -e "show variables like 'max_error_count'; show variables like 'performance_schema'"
Variable_name	Value
max_error_count	1024
Variable_name	Value
performance_schema	OFF
```

And the same function used to skip rather than to fail:

```console runnable
$ sqlite3 /var/tmp/mem.db "create table t (a int check (a > 0))" "insert into t values (-1)" 2>&1 | tail -1
Error: stepping, CHECK constraint failed: a > 0 (19)
```

```console runnable
$ sqlite3 /var/tmp/mem.db "create trigger t_guard before insert on t begin select raise(abort, 'obm: the trigger said no') where new.a > 100; end" "insert into t values (500)" 2>&1 | tail -1
Error: stepping, obm: the trigger said no (19)
```

The row went nowhere and nothing failed, which is the only form of a warning this engine has: a thing that silently did not happen. The levels are not on the message, they are on the statement that caused it, as the five conflict resolutions a write can be given, and this is two of them reached from a trigger.

Memory is the same story as the error levels, which is to say that there is one knob and it is a size:

```console runnable
$ sqlite3 /var/tmp/mem.db "create trigger t_skip before insert on t begin select raise(ignore) where new.a = 7; end" "insert into t values (7)" "select count(*) as rows_in_t from t"
0
```

A cache of two thousand pages for this connection, and no limit on the heap unless you set one. There is nothing like a context because there is nothing like a backend: the library allocates in your process, with your allocator if you gave it one, and the lifetimes it manages are its own.

## Clearing up

```console runnable
$ sqlite3 /var/tmp/mem.db "insert into t values (3)" "select count(*) as rows_now from t" "select count(*) as triggers from sqlite_master where type = 'trigger'"
1
2
```

```console runnable
$ sqlite3 /var/tmp/mem.db "pragma cache_size" "pragma soft_heap_limit" "pragma hard_heap_limit"
-2000
0
0
```

```console runnable
$ psql -w -X -d learner -q -c "drop table obm_t" -c "drop function obm_where()" -c "drop function obm_keep(int)" -c "drop function obm_free()" -c "drop function obm_scratch(int)" -c "drop function obm_cache()" -c "drop function obm_say(text)" -c "drop function obm_try(text)" -c "drop function obm_context(text)"
```

```console runnable
$ sudo make uninstall 2>&1 | grep -c ""
3
```

```console runnable
$ make clean 2>&1 | tr '\n' ' ' | tr -s ' '; echo
rm -f obm.so obm.o \ obm.bc 
```

```console runnable
$ mysql learner -e "drop procedure obm_catch; drop procedure obm_raise; drop table obm_t"
```

```console runnable
$ rm -f /var/tmp/mem.db make.log
```

```console runnable
$ psql -w -X -d learner -tAc "select (select count(*) from pg_proc where probin = 'obm') as functions_left, (select count(*) from pg_class where relname = 'obm_t') as tables_left"
0|0
```

```console runnable
$ mysql learner -e "select count(*) as mysql_routines from information_schema.routines where routine_schema = 'learner'"
mysql_routines
0
```

```console runnable
$ ls -1 /usr/lib/postgresql/18/lib/obm.so /var/tmp/mem.db 2>&1 | tail -2
ls: cannot access '/usr/lib/postgresql/18/lib/obm.so': No such file or directory
ls: cannot access '/var/tmp/mem.db': No such file or directory
```

```console runnable
$ ls -1 | tr '\n' ' '; echo
Makefile obm-signal.sql obm.c 
```

Nothing left in any of the three engines, and the three files the lab started with.

## What to remember

Server code allocates in a context and almost never frees. Choosing the context is the decision: per tuple for anything that dies with the row, the function manager's context for anything that lives as long as the query, a context of your own for anything in between, and the top context for things that should outlive everything, which is almost nothing.

A context of your own is three lines: create it, switch to it, delete it. The delete frees everything in it at once, and it is correct even if the function raised halfway through, because the context is a child of one the abort will reset.

An allocation in a context whose lifetime is longer than the thing it was for is a leak, and it shows up as a named context in the view with megabytes in it. Nothing reclaims it while the connection is open.

The function manager keeps a context and a spare pointer per function per plan. That is where a value computed from the arguments goes when the same function is called for every row of a query.

A report has a level, a message, a detail, a hint and a five character code, and a module may make up its own code. Everything below the error level returns; the error level does not return; the level above it ends the connection; the one above that restarts the cluster and is none of your business.

Where a report goes is decided by two settings, one for the client and one for the log. A report nobody is listening for costs almost nothing and is the right way to leave tracing in a module.

Catching an error in C is two macros and a copy of the error structure, and it is only safe around a subtransaction, because an abort is the only thing that puts back the state a failure left. That is also why a per row exception handler is slower than no handler at all.

The context line in an error message comes from a callback the running code pushed onto a stack. Installing one is three lines, and without it a module's errors say nothing about where they came from.

MySQL has the whole standard error vocabulary and no memory interface at all: conditions, a raise, handlers, and a diagnostics area, with the same condition arriving as an error or a warning according to a setting. SQLite has no levels, one function that raises from a trigger, and one that silently skips the row instead.
```quiz
id: q-mem-free
question: "How does server side C free the memory it allocated?"
options:
  - text: "It usually does not: the allocation belongs to a memory context, and something else resets or deletes that context"
    correct: true
    explain: "The decision a function makes is which context to allocate in, not when to free. A per tuple context is reset after every row and a per query one at the end of the query, so most functions never free anything."
  - text: "With a free call matching every allocation, as in ordinary C"
    why: "There is a free, and it is used for large buffers, but the ordinary pattern is to let the context go away."
  - text: "The garbage collector reclaims anything the backend no longer points at"
    why: "There is no garbage collector in the server. Lifetimes are explicit, they are just explicit per context rather than per allocation."
  - text: "At the end of the transaction, always"
    why: "That is the lifetime of some contexts. Others are reset per row or per query, and one is never reset at all."
```
```quiz
id: q-mem-scratch
question: "A function builds thousands of strings and wants none of them afterwards. What is the ordinary shape?"
options:
  - text: "Create a context at the top of the call, switch to it, allocate everything in it, switch back and delete it"
    correct: true
    explain: "Three lines of bookkeeping and no frees. It is also correct if the function raises halfway through, because the context is a child of one the transaction abort will reset."
  - text: "Allocate in the current context and free each string as soon as it is finished with"
    why: "That works and is what you would write outside the server, but every path through the function has to get it right, including the ones that raise."
  - text: "Allocate in the top context and delete it at the end of the session"
    why: "That is the leak the lesson measures. The top context is never reset, so the memory is held for the life of the connection."
  - text: "Nothing: the current context is reset per row, so there is nothing to think about"
    why: "That is true for a few hundred bytes. For thousands of strings per row the per tuple context grows for the duration of the row, which for one enormous row is the same problem."
```
```quiz
id: q-mem-leak
question: "What does a leak in server side C look like?"
options:
  - text: "A named context in the backend's own view, growing, holding allocations whose context outlives what they were for"
    correct: true
    explain: "Nothing is lost: the pointers are all in the context. The mistake is the lifetime, and because the context has a name you can see exactly which code did it."
  - text: "A pointer nobody holds any more, invisible to the server"
    why: "That is a leak in ordinary C. Here the context holds every chunk, which is why the view can show you the total."
  - text: "A context that was deleted while something still pointed into it"
    why: "That is a different bug, and a worse one, but it is a dangling pointer rather than a leak."
  - text: "Memory that the operating system has not given back after a free"
    why: "That happens and is mostly harmless. The leak worth finding is the one with a name in the view."
```
```quiz
id: q-mem-fnextra
question: "A function is called once per row of a query and needs something expensive that depends only on its arguments. Where does it keep it?"
options:
  - text: "In the context the function manager keeps for that function in that plan, with the pointer in the spare field beside it"
    correct: true
    explain: "That structure lives as long as the query, so the first call computes and the rest reuse. A static would be per process and shared between unrelated queries; the per tuple context would be reset before the next row."
  - text: "In a static variable, so it is computed once per process"
    why: "The arguments may be different in the next query, and a static is shared by every caller in the backend. That is a cache with no key."
  - text: "In the current memory context, recomputing it if the pointer is null"
    why: "The current context is reset after the row, so the pointer is dangling and the test tells you nothing."
  - text: "In shared memory, so every backend benefits"
    why: "Shared memory has to be reserved before any connection exists, and nothing here is worth sharing between sessions."
```
```quiz
id: q-mem-levels
question: "A module reports at the log level and the client sees nothing. Why?"
options:
  - text: "Because a log report is for the server log, and whether it reaches the client is decided by a different setting from the one that governs notices"
    correct: true
    explain: "Two settings decide where a report goes: one for the client and one for the file. The log level is above the usual client threshold and below the usual log threshold, which is exactly how a module leaves tracing in without talking to users."
  - text: "Because the log level is below the debug level and nothing is ever shown"
    why: "The log level is high in the log's ordering and low in the client's, which is the oddity worth knowing about it."
  - text: "Because a report only reaches the client if it is an error"
    why: "Info, notice and warning all reach the client by default."
  - text: "Because the module did not flush the message"
    why: "There is nothing to flush. The level and two settings decide it."
```
```quiz
id: q-mem-sqlstate
question: "Why does a module make up its own five character SQLSTATE?"
options:
  - text: "So that a caller can catch exactly that error by its code, rather than by matching its message text"
    correct: true
    explain: "The code is the only part of an error a program should branch on. A plpgsql handler can name the module's code and catch nothing else, and the message stays free to change."
  - text: "Because an error without one is refused by the server"
    why: "An error with no code gets a generic internal one. Making one up is for the caller's benefit."
  - text: "Because the code is what appears in the log and the message is not"
    why: "Both appear. The code appears in the client's message too, in verbose mode."
  - text: "So that the error can be suppressed by a setting"
    why: "Codes are not a filtering mechanism; the level is."
```
```quiz
id: q-mem-noreturn
question: "A C function reports at the error level. What happens to the rest of the function?"
options:
  - text: "None of it runs: the stack unwinds past it to whatever started the statement, and the transaction aborts"
    correct: true
    explain: "The report does not return, so there is no cleanup path to write after it. The abort releases the memory, the locks, the SPI connection and everything else the server handed out."
  - text: "It runs to the end and the error is reported when it returns"
    why: "There is no deferred reporting. The longjmp happens inside the report."
  - text: "It stops, and the function has to free what it allocated in a handler"
    why: "That is what the contexts are for. The abort resets them."
  - text: "It stops, and the server calls the module's cleanup function"
    why: "There is no such callback. What you can install is a context callback for the message, which is a different thing."
```
```quiz
id: q-mem-catch
question: "Why does catching an error in C need a subtransaction around it?"
options:
  - text: "Because an abort is the only thing that puts back the state a failure left, and a subtransaction is the smallest abort there is"
    correct: true
    explain: "A failure can leave a buffer pinned, a lock held, a catalogue change half made. Copying the message and carrying on without rolling anything back is only safe for a failure that touched nothing at all."
  - text: "Because the catch macros do not compile outside a transaction"
    why: "They compile anywhere. The requirement is about correctness after the catch, not about the macros."
  - text: "Because the error state cannot be cleared inside the outer transaction"
    why: "Clearing the error state is one call and works anywhere. It is the database state that needs the rollback."
  - text: "Because otherwise the error is reported to the client as well"
    why: "A caught error is not reported. The subtransaction is about what the failed statement did, not about who hears."
```
```quiz
id: q-mem-context
question: "Where does the context line in an error message come from?"
options:
  - text: "From callbacks that running code pushed onto a stack, which the server calls while it builds the message"
    correct: true
    explain: "Three lines install one: a structure with a function, an argument and the previous top of the stack. plpgsql installs one per frame, which is why its errors name the function and the line, and a module with none says nothing about where it was."
  - text: "From the server, which records the call stack of every error"
    why: "The server records the C file and line of the report, which is the location rather than the context. The context is whatever running code chose to describe."
  - text: "From the SQLSTATE, which maps to a description"
    why: "The code is five characters and has no text attached to it."
  - text: "From the statement being executed, added by the protocol"
    why: "The statement does appear in some context lines, but it appears because plpgsql or SPI pushed a callback that put it there."
```

```task
id: p-mem-lifetimes
title: "The three lifetimes"
folder: /home/learner/lab/mem-t1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/mem-t1
  cd /home/learner/lab/mem-t1
  rm -f module.txt lifetimes.txt contexts.txt backend.txt
  rm -f obm.c Makefile make.log install.log obm.so obm.o obm.bc
  sudo rm -f /usr/lib/postgresql/18/lib/obm.so
  psql -w -X -d learner -q -c "drop table if exists obm_t" -c "drop function if exists obm_where()" -c "drop function if exists obm_keep(int)" -c "drop function if exists obm_free()" -c "drop function if exists obm_scratch(int)" -c "drop function if exists obm_cache()" -c "drop function if exists obm_say(text)" -c "drop function if exists obm_try(text)" -c "drop function if exists obm_context(text)" > /dev/null 2>&1
  cat > obm.c <<'OBMC'
  #include "postgres.h"

  #include "access/xact.h"
  #include "executor/spi.h"
  #include "fmgr.h"
  #include "nodes/memnodes.h"
  #include "utils/builtins.h"
  #include "utils/elog.h"
  #include "utils/memutils.h"

  PG_MODULE_MAGIC;

  /*
   * obm_where: which memory context is current while a function runs, and
   * what the context above it is called.
   */
  PG_FUNCTION_INFO_V1(obm_where);

  Datum
  obm_where(PG_FUNCTION_ARGS)
  {
  	MemoryContext me = CurrentMemoryContext;
  	const char *up = me->parent ? me->parent->name : "nothing";
  	char	   *s = psprintf("%s, inside %s", me->name, up);

  	PG_RETURN_TEXT_P(cstring_to_text(s));
  }

  /*
   * obm_keep: a context of our own, created once per process under the
   * longest lived context there is, and never reset.
   */
  static MemoryContext obm_ctx = NULL;

  PG_FUNCTION_INFO_V1(obm_keep);

  Datum
  obm_keep(PG_FUNCTION_ARGS)
  {
  	int32		bytes = PG_GETARG_INT32(0);
  	MemoryContext old;

  	if (obm_ctx == NULL)
  		obm_ctx = AllocSetContextCreate(TopMemoryContext,
  										"obm kept",
  										ALLOCSET_SMALL_SIZES);

  	old = MemoryContextSwitchTo(obm_ctx);
  	(void) palloc0(bytes);
  	MemoryContextSwitchTo(old);

  	PG_RETURN_TEXT_P(cstring_to_text("allocated in obm kept"));
  }

  /*
   * obm_free: one call frees everything in that context at once.
   */
  PG_FUNCTION_INFO_V1(obm_free);

  Datum
  obm_free(PG_FUNCTION_ARGS)
  {
  	if (obm_ctx == NULL)
  		PG_RETURN_BOOL(false);

  	MemoryContextDelete(obm_ctx);
  	obm_ctx = NULL;
  	PG_RETURN_BOOL(true);
  }

  /*
   * obm_scratch: the ordinary pattern. A context for the duration of one
   * call, everything allocated in it, one delete at the end.
   */
  PG_FUNCTION_INFO_V1(obm_scratch);

  Datum
  obm_scratch(PG_FUNCTION_ARGS)
  {
  	int32		rows = PG_GETARG_INT32(0);
  	MemoryContext ctx;
  	MemoryContext old;
  	int64		total = 0;
  	int32		i;

  	ctx = AllocSetContextCreate(CurrentMemoryContext,
  								"obm scratch",
  								ALLOCSET_SMALL_SIZES);
  	old = MemoryContextSwitchTo(ctx);

  	for (i = 1; i <= rows; i++)
  	{
  		char	   *s = psprintf("row %d of %d", i, rows);

  		total += strlen(s);
  	}

  	MemoryContextSwitchTo(old);
  	MemoryContextDelete(ctx);

  	PG_RETURN_INT64(total);
  }

  /*
   * obm_cache: state in the context the function manager keeps for one
   * function in one plan.
   */
  PG_FUNCTION_INFO_V1(obm_cache);

  Datum
  obm_cache(PG_FUNCTION_ARGS)
  {
  	int64	   *calls = (int64 *) fcinfo->flinfo->fn_extra;

  	if (calls == NULL)
  	{
  		calls = (int64 *) MemoryContextAlloc(fcinfo->flinfo->fn_mcxt,
  											 sizeof(int64));
  		*calls = 0;
  		fcinfo->flinfo->fn_extra = calls;
  	}

  	(*calls)++;

  	PG_RETURN_INT64(*calls);
  }

  /*
   * obm_say: one report, at whichever level was asked for, with every part
   * of a message the server knows about.
   */
  PG_FUNCTION_INFO_V1(obm_say);

  Datum
  obm_say(PG_FUNCTION_ARGS)
  {
  	char	   *level = text_to_cstring(PG_GETARG_TEXT_PP(0));
  	int			elevel;

  	if (strcmp(level, "debug") == 0)
  		elevel = DEBUG1;
  	else if (strcmp(level, "log") == 0)
  		elevel = LOG;
  	else if (strcmp(level, "info") == 0)
  		elevel = INFO;
  	else if (strcmp(level, "notice") == 0)
  		elevel = NOTICE;
  	else if (strcmp(level, "warning") == 0)
  		elevel = WARNING;
  	else if (strcmp(level, "error") == 0)
  		elevel = ERROR;
  	else if (strcmp(level, "fatal") == 0)
  		elevel = FATAL;
  	else
  		ereport(ERROR,
  				(errcode(ERRCODE_INVALID_PARAMETER_VALUE),
  				 errmsg("obm: no such level: %s", level)));

  	ereport(elevel,
  			(errcode(MAKE_SQLSTATE('O', 'B', '0', '0', '1')),
  			 errmsg("obm: a report at %s", level),
  			 errdetail("The detail line says more about the same thing."),
  			 errhint("The hint line says what to do about it.")));

  	PG_RETURN_TEXT_P(cstring_to_text("the call returned"));
  }

  /*
   * obm_try: run a statement and catch whatever it raises. The subtransaction
   * is what makes the catch safe for a statement that touched the database.
   */
  PG_FUNCTION_INFO_V1(obm_try);

  Datum
  obm_try(PG_FUNCTION_ARGS)
  {
  	char	   *sql = text_to_cstring(PG_GETARG_TEXT_PP(0));
  	MemoryContext caller = CurrentMemoryContext;
  	ResourceOwner owner = CurrentResourceOwner;
  	char	   *out;
  	uint64		processed = 0;

  	SPI_connect();
  	BeginInternalSubTransaction(NULL);

  	PG_TRY();
  	{
  		(void) SPI_execute(sql, true, 0);
  		processed = SPI_processed;

  		ReleaseCurrentSubTransaction();
  		MemoryContextSwitchTo(caller);
  		CurrentResourceOwner = owner;

  		out = psprintf("ran, %lu rows", (unsigned long) processed);
  	}
  	PG_CATCH();
  	{
  		ErrorData  *ed;

  		MemoryContextSwitchTo(caller);
  		ed = CopyErrorData();
  		FlushErrorState();

  		RollbackAndReleaseCurrentSubTransaction();
  		MemoryContextSwitchTo(caller);
  		CurrentResourceOwner = owner;

  		out = psprintf("caught %s: %s",
  					   unpack_sql_state(ed->sqlerrcode), ed->message);
  		FreeErrorData(ed);
  	}
  	PG_END_TRY();

  	SPI_finish();

  	PG_RETURN_TEXT_P(cstring_to_text(out));
  }

  /*
   * obm_context: the line a message gets when running code pushes a callback
   * onto the error context stack.
   */
  static void
  obm_callback(void *arg)
  {
  	errcontext("obm was busy with %s", (char *) arg);
  }

  PG_FUNCTION_INFO_V1(obm_context);

  Datum
  obm_context(PG_FUNCTION_ARGS)
  {
  	char	   *what = text_to_cstring(PG_GETARG_TEXT_PP(0));
  	ErrorContextCallback ecb;

  	ecb.callback = obm_callback;
  	ecb.arg = (void *) what;
  	ecb.previous = error_context_stack;
  	error_context_stack = &ecb;

  	ereport(ERROR,
  			(errcode(ERRCODE_RAISE_EXCEPTION),
  			 errmsg("obm: the error itself")));

  	error_context_stack = ecb.previous;
  	PG_RETURN_NULL();
  }
  OBMC
  cat > Makefile <<'OBMMK'
  MODULES = obm
  PG_CONFIG = pg_config
  PGXS := $(shell $(PG_CONFIG) --pgxs)
  include $(PGXS)
  OBMMK
goal: |
  The lab folder holds the module from the lesson and its makefile. Build it, install it, create the five functions that are about memory, and measure the three lifetimes an allocation can have.

  1. `module.txt` -- the line counts of the source and the makefile, the first line of every entry point, the twelve lines that create a context and use it, how many commands make ran, the install lines, the mode and owner of the library, and the five function rows with their volatility and strictness
  2. `lifetimes.txt` -- which context a function runs in, a counter over five rows of one query, two counters in one query, and the same counter in a new query
  3. `contexts.txt` -- the bytes a scratch context built and the proof it is gone, a context of our own with its type and level and whether it holds memory, the same context after two thousand calls, and what one free does to it and what a second free finds
  4. `backend.txt` -- how many contexts a fresh session has, how many of them are called index info, the contexts at the top level, and how many are deeper than two
hints:
  - 'A context created, switched to, and deleted in one call leaves nothing behind for the view to show.'
  - 'The function manager keeps a context and a spare pointer per function per plan, which is where a per query counter lives.'
  - 'Two calls to the same function in one query are two expressions, and each gets its own structure.'
  - 'The view is pg_backend_memory_contexts, and the columns worth reading are name, type, level, total_bytes and total_nblocks.'
solution: |
  cd /home/learner/lab/mem-t1
  rm -f module.txt lifetimes.txt contexts.txt backend.txt
  grep -c '' obm.c Makefile > module.txt
  grep -n "^obm_" obm.c | tr '\n' ' ' >> module.txt
  echo >> module.txt
  sed -n '78,89p' obm.c >> module.txt
  make > make.log 2>&1
  grep -c '' make.log >> module.txt
  sudo make install 2>&1 | grep -E "install -c" | sed -E "s/ -c -m ([0-9]+) / mode \1 /" >> module.txt
  stat -c "%a %U:%G %n" /usr/lib/postgresql/18/lib/obm.so >> module.txt
  psql -w -X -d learner -q -c "create function obm_where() returns text as 'obm', 'obm_where' language c" -c "create function obm_keep(int) returns text as 'obm', 'obm_keep' language c strict" -c "create function obm_free() returns boolean as 'obm', 'obm_free' language c" -c "create function obm_scratch(int) returns bigint as 'obm', 'obm_scratch' language c strict" -c "create function obm_cache() returns bigint as 'obm', 'obm_cache' language c" > /dev/null
  psql -w -X -d learner -tAc "select proname, provolatile, proisstrict from pg_proc where probin = 'obm' order by proname" >> module.txt
  psql -w -X -d learner -tAc "select obm_where()" > lifetimes.txt
  psql -w -X -d learner -tAc "select obm_cache() as calls from generate_series(1, 5)" >> lifetimes.txt
  psql -w -X -d learner -tAc "select obm_cache() as one, obm_cache() as the_other from generate_series(1, 3)" >> lifetimes.txt
  psql -w -X -d learner -tAc "select obm_cache() as a_new_query" >> lifetimes.txt
  psql -w -X -d learner -tAc "select obm_scratch(1000) as bytes_of_strings_built" > contexts.txt
  psql -w -X -d learner -tAc "select count(*) as contexts_called_obm_scratch from pg_backend_memory_contexts where name = 'obm scratch'" >> contexts.txt
  psql -w -X -d learner -c "select obm_keep(4096)" -c "select name, type, level, (total_bytes > 0) as has_memory from pg_backend_memory_contexts where name = 'obm kept'" >> contexts.txt
  psql -w -X -d learner -tAc "select count(*) as calls from (select obm_keep(4096) from generate_series(1, 2000)) s" -tAc "select (total_bytes > 8000000) as over_eight_megabytes, (total_nblocks > 10) as several_blocks from pg_backend_memory_contexts where name = 'obm kept'" >> contexts.txt
  psql -w -X -d learner -c "select obm_keep(4096) is not null as allocated" -c "select obm_free() as freed" -c "select count(*) as kept_contexts_now from pg_backend_memory_contexts where name = 'obm kept'" -c "select obm_free() as a_second_free" >> contexts.txt
  psql -w -X -d learner -tAc "select count(*) as contexts_in_a_fresh_session from pg_backend_memory_contexts" > backend.txt
  psql -w -X -d learner -tAc "select count(*) as contexts_called_index_info from pg_backend_memory_contexts where name = 'index info'" >> backend.txt
  psql -w -X -d learner -c "select name, type, level from pg_backend_memory_contexts where level = 1 order by name" >> backend.txt
  psql -w -X -d learner -tAc "select count(*) as contexts_above_level_two from pg_backend_memory_contexts where level > 2" >> backend.txt
  psql -w -X -d learner -q -c "drop function obm_where()" -c "drop function obm_keep(int)" -c "drop function obm_free()" -c "drop function obm_scratch(int)" -c "drop function obm_cache()" > /dev/null
  sudo make uninstall > /dev/null 2>&1
checks:
  - name: "the module"
    run: cd /home/learner/lab/mem-t1 && test -s module.txt && cat module.txt
    expect: |
      obm.c:249
      Makefile:4
      20:obm_where(PG_FUNCTION_ARGS) 38:obm_keep(PG_FUNCTION_ARGS) 61:obm_free(PG_FUNCTION_ARGS) 78:obm_scratch(PG_FUNCTION_ARGS) 111:obm_cache(PG_FUNCTION_ARGS) 135:obm_say(PG_FUNCTION_ARGS) 175:obm_try(PG_FUNCTION_ARGS) 225:obm_callback(void *arg) 233:obm_context(PG_FUNCTION_ARGS) 
      obm_scratch(PG_FUNCTION_ARGS)
      {
      	int32		rows = PG_GETARG_INT32(0);
      	MemoryContext ctx;
      	MemoryContext old;
      	int64		total = 0;
      	int32		i;

      	ctx = AllocSetContextCreate(CurrentMemoryContext,
      								"obm scratch",
      								ALLOCSET_SMALL_SIZES);
      	old = MemoryContextSwitchTo(ctx);
      3
      /usr/bin/install mode 755  obm.so '/usr/lib/postgresql/18/lib/'
      /usr/bin/install mode 644 obm.bc '/usr/lib/postgresql/18/lib/bitcode'/obm/./
      755 root:root /usr/lib/postgresql/18/lib/obm.so
      obm_cache|v|f
      obm_free|v|f
      obm_keep|v|t
      obm_scratch|v|t
      obm_where|v|f
  - name: "the lifetimes"
    run: cd /home/learner/lab/mem-t1 && test -s lifetimes.txt && cat lifetimes.txt
    expect: |
      ExprContext, inside ExecutorState
      1
      2
      3
      4
      5
      1|1
      2|2
      3|3
      1
  - name: "the contexts"
    run: cd /home/learner/lab/mem-t1 && test -s contexts.txt && cat contexts.txt
    expect: |
      14893
      0
             obm_keep        
      -----------------------
       allocated in obm kept
      (1 row)

         name   |   type   | level | has_memory 
      ----------+----------+-------+------------
       obm kept | AllocSet |     2 | t
      (1 row)

      2000
      t|t
       allocated 
      -----------
       t
      (1 row)

       freed 
      -------
       t
      (1 row)

       kept_contexts_now 
      -------------------
                       0
      (1 row)

       a_second_free 
      ---------------
       f
      (1 row)
  - name: "the backend"
    run: cd /home/learner/lab/mem-t1 && test -s backend.txt && cat backend.txt
    expect: |
      122
      87
             name       |   type   | level 
      ------------------+----------+-------
       TopMemoryContext | AllocSet |     1
      (1 row)

      99
```

```task
id: p-mem-levels
title: "Every level, and the code"
folder: /home/learner/lab/mem-t2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/mem-t2
  cd /home/learner/lab/mem-t2
  rm -f levels.txt codes.txt plpgsql.txt ending.txt
  rm -f obm.c Makefile make.log install.log obm.so obm.o obm.bc
  sudo rm -f /usr/lib/postgresql/18/lib/obm.so
  psql -w -X -d learner -q -c "drop table if exists obm_t" -c "drop function if exists obm_where()" -c "drop function if exists obm_keep(int)" -c "drop function if exists obm_free()" -c "drop function if exists obm_scratch(int)" -c "drop function if exists obm_cache()" -c "drop function if exists obm_say(text)" -c "drop function if exists obm_try(text)" -c "drop function if exists obm_context(text)" > /dev/null 2>&1
  cat > obm.c <<'OBMC'
  #include "postgres.h"

  #include "access/xact.h"
  #include "executor/spi.h"
  #include "fmgr.h"
  #include "nodes/memnodes.h"
  #include "utils/builtins.h"
  #include "utils/elog.h"
  #include "utils/memutils.h"

  PG_MODULE_MAGIC;

  /*
   * obm_where: which memory context is current while a function runs, and
   * what the context above it is called.
   */
  PG_FUNCTION_INFO_V1(obm_where);

  Datum
  obm_where(PG_FUNCTION_ARGS)
  {
  	MemoryContext me = CurrentMemoryContext;
  	const char *up = me->parent ? me->parent->name : "nothing";
  	char	   *s = psprintf("%s, inside %s", me->name, up);

  	PG_RETURN_TEXT_P(cstring_to_text(s));
  }

  /*
   * obm_keep: a context of our own, created once per process under the
   * longest lived context there is, and never reset.
   */
  static MemoryContext obm_ctx = NULL;

  PG_FUNCTION_INFO_V1(obm_keep);

  Datum
  obm_keep(PG_FUNCTION_ARGS)
  {
  	int32		bytes = PG_GETARG_INT32(0);
  	MemoryContext old;

  	if (obm_ctx == NULL)
  		obm_ctx = AllocSetContextCreate(TopMemoryContext,
  										"obm kept",
  										ALLOCSET_SMALL_SIZES);

  	old = MemoryContextSwitchTo(obm_ctx);
  	(void) palloc0(bytes);
  	MemoryContextSwitchTo(old);

  	PG_RETURN_TEXT_P(cstring_to_text("allocated in obm kept"));
  }

  /*
   * obm_free: one call frees everything in that context at once.
   */
  PG_FUNCTION_INFO_V1(obm_free);

  Datum
  obm_free(PG_FUNCTION_ARGS)
  {
  	if (obm_ctx == NULL)
  		PG_RETURN_BOOL(false);

  	MemoryContextDelete(obm_ctx);
  	obm_ctx = NULL;
  	PG_RETURN_BOOL(true);
  }

  /*
   * obm_scratch: the ordinary pattern. A context for the duration of one
   * call, everything allocated in it, one delete at the end.
   */
  PG_FUNCTION_INFO_V1(obm_scratch);

  Datum
  obm_scratch(PG_FUNCTION_ARGS)
  {
  	int32		rows = PG_GETARG_INT32(0);
  	MemoryContext ctx;
  	MemoryContext old;
  	int64		total = 0;
  	int32		i;

  	ctx = AllocSetContextCreate(CurrentMemoryContext,
  								"obm scratch",
  								ALLOCSET_SMALL_SIZES);
  	old = MemoryContextSwitchTo(ctx);

  	for (i = 1; i <= rows; i++)
  	{
  		char	   *s = psprintf("row %d of %d", i, rows);

  		total += strlen(s);
  	}

  	MemoryContextSwitchTo(old);
  	MemoryContextDelete(ctx);

  	PG_RETURN_INT64(total);
  }

  /*
   * obm_cache: state in the context the function manager keeps for one
   * function in one plan.
   */
  PG_FUNCTION_INFO_V1(obm_cache);

  Datum
  obm_cache(PG_FUNCTION_ARGS)
  {
  	int64	   *calls = (int64 *) fcinfo->flinfo->fn_extra;

  	if (calls == NULL)
  	{
  		calls = (int64 *) MemoryContextAlloc(fcinfo->flinfo->fn_mcxt,
  											 sizeof(int64));
  		*calls = 0;
  		fcinfo->flinfo->fn_extra = calls;
  	}

  	(*calls)++;

  	PG_RETURN_INT64(*calls);
  }

  /*
   * obm_say: one report, at whichever level was asked for, with every part
   * of a message the server knows about.
   */
  PG_FUNCTION_INFO_V1(obm_say);

  Datum
  obm_say(PG_FUNCTION_ARGS)
  {
  	char	   *level = text_to_cstring(PG_GETARG_TEXT_PP(0));
  	int			elevel;

  	if (strcmp(level, "debug") == 0)
  		elevel = DEBUG1;
  	else if (strcmp(level, "log") == 0)
  		elevel = LOG;
  	else if (strcmp(level, "info") == 0)
  		elevel = INFO;
  	else if (strcmp(level, "notice") == 0)
  		elevel = NOTICE;
  	else if (strcmp(level, "warning") == 0)
  		elevel = WARNING;
  	else if (strcmp(level, "error") == 0)
  		elevel = ERROR;
  	else if (strcmp(level, "fatal") == 0)
  		elevel = FATAL;
  	else
  		ereport(ERROR,
  				(errcode(ERRCODE_INVALID_PARAMETER_VALUE),
  				 errmsg("obm: no such level: %s", level)));

  	ereport(elevel,
  			(errcode(MAKE_SQLSTATE('O', 'B', '0', '0', '1')),
  			 errmsg("obm: a report at %s", level),
  			 errdetail("The detail line says more about the same thing."),
  			 errhint("The hint line says what to do about it.")));

  	PG_RETURN_TEXT_P(cstring_to_text("the call returned"));
  }

  /*
   * obm_try: run a statement and catch whatever it raises. The subtransaction
   * is what makes the catch safe for a statement that touched the database.
   */
  PG_FUNCTION_INFO_V1(obm_try);

  Datum
  obm_try(PG_FUNCTION_ARGS)
  {
  	char	   *sql = text_to_cstring(PG_GETARG_TEXT_PP(0));
  	MemoryContext caller = CurrentMemoryContext;
  	ResourceOwner owner = CurrentResourceOwner;
  	char	   *out;
  	uint64		processed = 0;

  	SPI_connect();
  	BeginInternalSubTransaction(NULL);

  	PG_TRY();
  	{
  		(void) SPI_execute(sql, true, 0);
  		processed = SPI_processed;

  		ReleaseCurrentSubTransaction();
  		MemoryContextSwitchTo(caller);
  		CurrentResourceOwner = owner;

  		out = psprintf("ran, %lu rows", (unsigned long) processed);
  	}
  	PG_CATCH();
  	{
  		ErrorData  *ed;

  		MemoryContextSwitchTo(caller);
  		ed = CopyErrorData();
  		FlushErrorState();

  		RollbackAndReleaseCurrentSubTransaction();
  		MemoryContextSwitchTo(caller);
  		CurrentResourceOwner = owner;

  		out = psprintf("caught %s: %s",
  					   unpack_sql_state(ed->sqlerrcode), ed->message);
  		FreeErrorData(ed);
  	}
  	PG_END_TRY();

  	SPI_finish();

  	PG_RETURN_TEXT_P(cstring_to_text(out));
  }

  /*
   * obm_context: the line a message gets when running code pushes a callback
   * onto the error context stack.
   */
  static void
  obm_callback(void *arg)
  {
  	errcontext("obm was busy with %s", (char *) arg);
  }

  PG_FUNCTION_INFO_V1(obm_context);

  Datum
  obm_context(PG_FUNCTION_ARGS)
  {
  	char	   *what = text_to_cstring(PG_GETARG_TEXT_PP(0));
  	ErrorContextCallback ecb;

  	ecb.callback = obm_callback;
  	ecb.arg = (void *) what;
  	ecb.previous = error_context_stack;
  	error_context_stack = &ecb;

  	ereport(ERROR,
  			(errcode(ERRCODE_RAISE_EXCEPTION),
  			 errmsg("obm: the error itself")));

  	error_context_stack = ecb.previous;
  	PG_RETURN_NULL();
  }
  OBMC
  cat > Makefile <<'OBMMK'
  MODULES = obm
  PG_CONFIG = pg_config
  PGXS := $(shell $(PG_CONFIG) --pgxs)
  include $(PGXS)
  OBMMK
goal: |
  The same module, for the error side. Report at every level the server has, read the code and the location, compare the whole thing with the plpgsql statement that does the same job, and end a session.

  1. `levels.txt` -- the twenty lines of C that choose a level, the two settings that decide where a report goes, what a debug report does by default and what it does when asked for, what a log report shows the client, and the three levels that reach the client anyway
  2. `codes.txt` -- the error with its detail and hint, the refusal a level the module does not know gets, the same error in verbose mode with its code and location, and a plpgsql handler catching it by that code
  3. `plpgsql.txt` -- the same message raised from plpgsql with a detail and a hint, the same code raised from plpgsql in verbose mode, and the state and message and context a handler reads out of our C function's error
  4. `ending.txt` -- the five lines of C that install a context callback, the error it produces with its context line, what the level above error does to the connection, what the next connection gets, and how many server processes are running afterwards
hints:
  - 'The two settings are client_min_messages and log_min_messages, and both are read with the show statement.'
  - 'Verbose mode is a psql setting, and it adds the code before the message and the location after the hint.'
  - 'The plpgsql statement that raises takes the same fields as the C macro, named rather than positional.'
  - 'A fatal report ends the backend, and psql says the connection closed; the next connection is a new process.'
solution: |
  cd /home/learner/lab/mem-t2
  rm -f levels.txt codes.txt plpgsql.txt ending.txt
  make > make.log 2>&1
  sudo make install > install.log 2>&1
  psql -w -X -d learner -q -c "create function obm_say(text) returns text as 'obm', 'obm_say' language c strict" -c "create function obm_context(text) returns text as 'obm', 'obm_context' language c strict" > /dev/null
  sed -n '135,154p' obm.c > levels.txt
  psql -w -X -d learner -c "show client_min_messages" -c "show log_min_messages" >> levels.txt
  psql -w -X -d learner -c "select obm_say('debug')" 2>&1 | head -3 >> levels.txt
  psql -w -X -d learner -c "set client_min_messages = debug1" -c "select obm_say('debug')" 2>&1 | head -4 >> levels.txt
  psql -w -X -d learner -c "select obm_say('log')" 2>&1 | head -3 >> levels.txt
  for L in info notice warning; do psql -w -X -d learner -c "select obm_say('$L')" 2>&1 | head -6 >> levels.txt; done
  psql -w -X -d learner -c "select obm_say('error')" 2>&1 | head -3 > codes.txt
  psql -w -X -d learner -c "select obm_say('nosuchlevel')" 2>&1 | head -1 >> codes.txt
  psql -w -X -d learner -c "\set VERBOSITY verbose" -c "select obm_say('error')" 2>&1 | head -4 >> codes.txt
  psql -w -X -d learner -c "do \$d\$ begin perform obm_say('error'); exception when sqlstate 'OB001' then raise notice 'the handler got %', sqlerrm; end \$d\$" 2>&1 | head -2 >> codes.txt
  psql -w -X -d learner -c "do \$d\$ begin raise notice using message = 'obp: a report at notice', detail = 'The detail line says more about the same thing.', hint = 'The hint line says what to do about it.'; end \$d\$" 2>&1 | head -4 > plpgsql.txt
  psql -w -X -d learner -c "\set VERBOSITY verbose" -c "do \$d\$ begin raise exception using message = 'obp: a report at error', errcode = 'OB001'; end \$d\$" 2>&1 | head -3 >> plpgsql.txt
  psql -w -X -d learner -c "do \$d\$ declare st text; m text; cx text; begin perform obm_context('a job of some kind'); exception when others then get stacked diagnostics st = returned_sqlstate, m = message_text, cx = pg_exception_context; raise notice 'state %', st; raise notice 'message %', m; raise notice 'context %', cx; end \$d\$" 2>&1 | head -6 >> plpgsql.txt
  sed -n '224,228p' obm.c > ending.txt
  psql -w -X -d learner -c "select obm_context('a job of some kind')" 2>&1 | head -2 >> ending.txt
  psql -w -X -d learner -c "select obm_say('fatal')" 2>&1 | head -4 >> ending.txt
  psql -w -X -d learner -tAc "select 1 as the_next_connection" >> ending.txt
  pgrep -c -x postgres >> ending.txt
  psql -w -X -d learner -q -c "drop function obm_say(text)" -c "drop function obm_context(text)" > /dev/null
  sudo make uninstall > /dev/null 2>&1
checks:
  - name: "the levels"
    run: cd /home/learner/lab/mem-t2 && test -s levels.txt && cat levels.txt
    expect: |
      obm_say(PG_FUNCTION_ARGS)
      {
      	char	   *level = text_to_cstring(PG_GETARG_TEXT_PP(0));
      	int			elevel;

      	if (strcmp(level, "debug") == 0)
      		elevel = DEBUG1;
      	else if (strcmp(level, "log") == 0)
      		elevel = LOG;
      	else if (strcmp(level, "info") == 0)
      		elevel = INFO;
      	else if (strcmp(level, "notice") == 0)
      		elevel = NOTICE;
      	else if (strcmp(level, "warning") == 0)
      		elevel = WARNING;
      	else if (strcmp(level, "error") == 0)
      		elevel = ERROR;
      	else if (strcmp(level, "fatal") == 0)
      		elevel = FATAL;
      	else
       client_min_messages 
      ---------------------
       notice
      (1 row)

       log_min_messages 
      ------------------
       warning
      (1 row)

            obm_say      
      -------------------
       the call returned
      SET
      DEBUG:  obm: a report at debug
      DETAIL:  The detail line says more about the same thing.
      HINT:  The hint line says what to do about it.
            obm_say      
      -------------------
       the call returned
      INFO:  obm: a report at info
      DETAIL:  The detail line says more about the same thing.
      HINT:  The hint line says what to do about it.
            obm_say      
      -------------------
       the call returned
      NOTICE:  obm: a report at notice
      DETAIL:  The detail line says more about the same thing.
      HINT:  The hint line says what to do about it.
            obm_say      
      -------------------
       the call returned
      WARNING:  obm: a report at warning
      DETAIL:  The detail line says more about the same thing.
      HINT:  The hint line says what to do about it.
            obm_say      
      -------------------
       the call returned
  - name: "the codes"
    run: cd /home/learner/lab/mem-t2 && test -s codes.txt && cat codes.txt
    expect: |
      ERROR:  obm: a report at error
      DETAIL:  The detail line says more about the same thing.
      HINT:  The hint line says what to do about it.
      ERROR:  obm: no such level: nosuchlevel
      ERROR:  OB001: obm: a report at error
      DETAIL:  The detail line says more about the same thing.
      HINT:  The hint line says what to do about it.
      LOCATION:  obm_say, obm.c:159
      NOTICE:  the handler got obm: a report at error
      DO
  - name: "the plpgsql twin"
    run: cd /home/learner/lab/mem-t2 && test -s plpgsql.txt && cat plpgsql.txt
    expect: |
      NOTICE:  obp: a report at notice
      DETAIL:  The detail line says more about the same thing.
      HINT:  The hint line says what to do about it.
      DO
      ERROR:  OB001: obp: a report at error
      CONTEXT:  PL/pgSQL function inline_code_block line 1 at RAISE
      LOCATION:  exec_stmt_raise, pl_exec.c:3909
      NOTICE:  state P0001
      NOTICE:  message obm: the error itself
      NOTICE:  context obm was busy with a job of some kind
      SQL statement "SELECT obm_context('a job of some kind')"
      PL/pgSQL function inline_code_block line 1 at PERFORM
      DO
  - name: "the ending"
    run: cd /home/learner/lab/mem-t2 && test -s ending.txt && cat ending.txt
    expect: |
      static void
      obm_callback(void *arg)
      {
      	errcontext("obm was busy with %s", (char *) arg);
      }
      ERROR:  obm: the error itself
      CONTEXT:  obm was busy with a job of some kind
      FATAL:  obm: a report at fatal
      DETAIL:  The detail line says more about the same thing.
      HINT:  The hint line says what to do about it.
      server closed the connection unexpectedly
      1
      9
```

```task
id: p-mem-catch
title: "Catching, and the other engines"
folder: /home/learner/lab/mem-t3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/mem-t3
  cd /home/learner/lab/mem-t3
  rm -f catching.txt rolled.txt others.txt lite.txt
  rm -f obm.c Makefile make.log install.log obm.so obm.o obm.bc
  sudo rm -f /usr/lib/postgresql/18/lib/obm.so
  psql -w -X -d learner -q -c "drop table if exists obm_t" -c "drop function if exists obm_where()" -c "drop function if exists obm_keep(int)" -c "drop function if exists obm_free()" -c "drop function if exists obm_scratch(int)" -c "drop function if exists obm_cache()" -c "drop function if exists obm_say(text)" -c "drop function if exists obm_try(text)" -c "drop function if exists obm_context(text)" > /dev/null 2>&1
  mysql learner -e "drop procedure if exists obm_catch; drop procedure if exists obm_raise; drop table if exists obm_t" > /dev/null 2>&1
  rm -f /var/tmp/mem3.db
  cat > obm.c <<'OBMC'
  #include "postgres.h"

  #include "access/xact.h"
  #include "executor/spi.h"
  #include "fmgr.h"
  #include "nodes/memnodes.h"
  #include "utils/builtins.h"
  #include "utils/elog.h"
  #include "utils/memutils.h"

  PG_MODULE_MAGIC;

  /*
   * obm_where: which memory context is current while a function runs, and
   * what the context above it is called.
   */
  PG_FUNCTION_INFO_V1(obm_where);

  Datum
  obm_where(PG_FUNCTION_ARGS)
  {
  	MemoryContext me = CurrentMemoryContext;
  	const char *up = me->parent ? me->parent->name : "nothing";
  	char	   *s = psprintf("%s, inside %s", me->name, up);

  	PG_RETURN_TEXT_P(cstring_to_text(s));
  }

  /*
   * obm_keep: a context of our own, created once per process under the
   * longest lived context there is, and never reset.
   */
  static MemoryContext obm_ctx = NULL;

  PG_FUNCTION_INFO_V1(obm_keep);

  Datum
  obm_keep(PG_FUNCTION_ARGS)
  {
  	int32		bytes = PG_GETARG_INT32(0);
  	MemoryContext old;

  	if (obm_ctx == NULL)
  		obm_ctx = AllocSetContextCreate(TopMemoryContext,
  										"obm kept",
  										ALLOCSET_SMALL_SIZES);

  	old = MemoryContextSwitchTo(obm_ctx);
  	(void) palloc0(bytes);
  	MemoryContextSwitchTo(old);

  	PG_RETURN_TEXT_P(cstring_to_text("allocated in obm kept"));
  }

  /*
   * obm_free: one call frees everything in that context at once.
   */
  PG_FUNCTION_INFO_V1(obm_free);

  Datum
  obm_free(PG_FUNCTION_ARGS)
  {
  	if (obm_ctx == NULL)
  		PG_RETURN_BOOL(false);

  	MemoryContextDelete(obm_ctx);
  	obm_ctx = NULL;
  	PG_RETURN_BOOL(true);
  }

  /*
   * obm_scratch: the ordinary pattern. A context for the duration of one
   * call, everything allocated in it, one delete at the end.
   */
  PG_FUNCTION_INFO_V1(obm_scratch);

  Datum
  obm_scratch(PG_FUNCTION_ARGS)
  {
  	int32		rows = PG_GETARG_INT32(0);
  	MemoryContext ctx;
  	MemoryContext old;
  	int64		total = 0;
  	int32		i;

  	ctx = AllocSetContextCreate(CurrentMemoryContext,
  								"obm scratch",
  								ALLOCSET_SMALL_SIZES);
  	old = MemoryContextSwitchTo(ctx);

  	for (i = 1; i <= rows; i++)
  	{
  		char	   *s = psprintf("row %d of %d", i, rows);

  		total += strlen(s);
  	}

  	MemoryContextSwitchTo(old);
  	MemoryContextDelete(ctx);

  	PG_RETURN_INT64(total);
  }

  /*
   * obm_cache: state in the context the function manager keeps for one
   * function in one plan.
   */
  PG_FUNCTION_INFO_V1(obm_cache);

  Datum
  obm_cache(PG_FUNCTION_ARGS)
  {
  	int64	   *calls = (int64 *) fcinfo->flinfo->fn_extra;

  	if (calls == NULL)
  	{
  		calls = (int64 *) MemoryContextAlloc(fcinfo->flinfo->fn_mcxt,
  											 sizeof(int64));
  		*calls = 0;
  		fcinfo->flinfo->fn_extra = calls;
  	}

  	(*calls)++;

  	PG_RETURN_INT64(*calls);
  }

  /*
   * obm_say: one report, at whichever level was asked for, with every part
   * of a message the server knows about.
   */
  PG_FUNCTION_INFO_V1(obm_say);

  Datum
  obm_say(PG_FUNCTION_ARGS)
  {
  	char	   *level = text_to_cstring(PG_GETARG_TEXT_PP(0));
  	int			elevel;

  	if (strcmp(level, "debug") == 0)
  		elevel = DEBUG1;
  	else if (strcmp(level, "log") == 0)
  		elevel = LOG;
  	else if (strcmp(level, "info") == 0)
  		elevel = INFO;
  	else if (strcmp(level, "notice") == 0)
  		elevel = NOTICE;
  	else if (strcmp(level, "warning") == 0)
  		elevel = WARNING;
  	else if (strcmp(level, "error") == 0)
  		elevel = ERROR;
  	else if (strcmp(level, "fatal") == 0)
  		elevel = FATAL;
  	else
  		ereport(ERROR,
  				(errcode(ERRCODE_INVALID_PARAMETER_VALUE),
  				 errmsg("obm: no such level: %s", level)));

  	ereport(elevel,
  			(errcode(MAKE_SQLSTATE('O', 'B', '0', '0', '1')),
  			 errmsg("obm: a report at %s", level),
  			 errdetail("The detail line says more about the same thing."),
  			 errhint("The hint line says what to do about it.")));

  	PG_RETURN_TEXT_P(cstring_to_text("the call returned"));
  }

  /*
   * obm_try: run a statement and catch whatever it raises. The subtransaction
   * is what makes the catch safe for a statement that touched the database.
   */
  PG_FUNCTION_INFO_V1(obm_try);

  Datum
  obm_try(PG_FUNCTION_ARGS)
  {
  	char	   *sql = text_to_cstring(PG_GETARG_TEXT_PP(0));
  	MemoryContext caller = CurrentMemoryContext;
  	ResourceOwner owner = CurrentResourceOwner;
  	char	   *out;
  	uint64		processed = 0;

  	SPI_connect();
  	BeginInternalSubTransaction(NULL);

  	PG_TRY();
  	{
  		(void) SPI_execute(sql, true, 0);
  		processed = SPI_processed;

  		ReleaseCurrentSubTransaction();
  		MemoryContextSwitchTo(caller);
  		CurrentResourceOwner = owner;

  		out = psprintf("ran, %lu rows", (unsigned long) processed);
  	}
  	PG_CATCH();
  	{
  		ErrorData  *ed;

  		MemoryContextSwitchTo(caller);
  		ed = CopyErrorData();
  		FlushErrorState();

  		RollbackAndReleaseCurrentSubTransaction();
  		MemoryContextSwitchTo(caller);
  		CurrentResourceOwner = owner;

  		out = psprintf("caught %s: %s",
  					   unpack_sql_state(ed->sqlerrcode), ed->message);
  		FreeErrorData(ed);
  	}
  	PG_END_TRY();

  	SPI_finish();

  	PG_RETURN_TEXT_P(cstring_to_text(out));
  }

  /*
   * obm_context: the line a message gets when running code pushes a callback
   * onto the error context stack.
   */
  static void
  obm_callback(void *arg)
  {
  	errcontext("obm was busy with %s", (char *) arg);
  }

  PG_FUNCTION_INFO_V1(obm_context);

  Datum
  obm_context(PG_FUNCTION_ARGS)
  {
  	char	   *what = text_to_cstring(PG_GETARG_TEXT_PP(0));
  	ErrorContextCallback ecb;

  	ecb.callback = obm_callback;
  	ecb.arg = (void *) what;
  	ecb.previous = error_context_stack;
  	error_context_stack = &ecb;

  	ereport(ERROR,
  			(errcode(ERRCODE_RAISE_EXCEPTION),
  			 errmsg("obm: the error itself")));

  	error_context_stack = ecb.previous;
  	PG_RETURN_NULL();
  }
  OBMC
  cat > Makefile <<'OBMMK'
  MODULES = obm
  PG_CONFIG = pg_config
  PGXS := $(shell $(PG_CONFIG) --pgxs)
  include $(PGXS)
  OBMMK
  cat > obm-signal.sql <<'OBMMY'
  delimiter $$
  create procedure obm_raise(in n int)
  begin
    declare obm_trouble condition for sqlstate 'OB001';
    if n < 0 then
      signal obm_trouble set message_text = 'obm: a report at error', mysql_errno = 1644;
    end if;
    select n as the_value_was_fine;
  end$$
  create procedure obm_catch(in n int)
  begin
    declare st char(5);
    declare msg text;
    declare eno int;
    declare continue handler for sqlstate 'OB001'
    begin
      get diagnostics condition 1 st = returned_sqlstate, msg = message_text, eno = mysql_errno;
      select st as caught_state, eno as caught_number, msg as caught_message;
    end;
    call obm_raise(n);
  end$$
  delimiter ;
  OBMMY
goal: |
  The module one last time, for the function that catches, and then what the other two engines have instead of memory contexts and report levels.

  1. `catching.txt` -- the twenty one lines of C that catch an error, two statements that ran, and two that raised with the code and message read out of the error
  2. `rolled.txt` -- a write caught inside a read only execute and the row count that proves it did not happen, a drop caught the same way and the proof the table survived, and the statement after all that
  3. `others.txt` -- the MySQL file with the condition and the raise and the handler, the call that works, the one that raises, the one that is caught with three fields read out of the diagnostics, the same value arriving as an error and then as a warning, and the two settings
  4. `lite.txt` -- the SQLite check constraint message, the message a trigger raises, the row a trigger silently skipped, the counts afterwards, the three memory pragmas, and then the uninstall and the counts and the missing files that prove nothing is left
hints:
  - 'The catch is two macros around a subtransaction, and the rollback is what makes continuing safe.'
  - 'The read only flag on the execute is what refuses the write, and the error code for that refusal is a feature not supported.'
  - 'The MySQL handler reads returned_sqlstate, mysql_errno and message_text out of the diagnostics area.'
  - 'In SQLite the two forms are a raise that aborts with your message and a raise that silently ignores the row.'
solution: |
  cd /home/learner/lab/mem-t3
  rm -f catching.txt rolled.txt others.txt lite.txt
  make > make.log 2>&1
  sudo make install > install.log 2>&1
  psql -w -X -d learner -q -c "create function obm_try(text) returns text as 'obm', 'obm_try' language c strict" > /dev/null
  sed -n '185,205p' obm.c > catching.txt
  psql -w -X -d learner -tAc "select obm_try('select 1')" >> catching.txt
  psql -w -X -d learner -tAc "select obm_try('select count(*) from pg_class')" >> catching.txt
  psql -w -X -d learner -tAc "select obm_try('select 1/0')" >> catching.txt
  psql -w -X -d learner -tAc "select obm_try('select * from nosuchtable')" >> catching.txt
  psql -w -X -d learner -q -c "create table obm_t (a int)" -c "insert into obm_t values (1)" > /dev/null
  psql -w -X -d learner -tAc "select obm_try('insert into obm_t values (2)')" > rolled.txt
  psql -w -X -d learner -tAc "select count(*) as rows_in_obm_t from obm_t" >> rolled.txt
  psql -w -X -d learner -tAc "select obm_try('drop table obm_t')" >> rolled.txt
  psql -w -X -d learner -tAc "select count(*) as the_table_is_still_there from pg_class where relname = 'obm_t'" >> rolled.txt
  psql -w -X -d learner -tAc "select obm_try('select 1') as the_session_is_still_fine" >> rolled.txt
  cat obm-signal.sql > others.txt
  mysql learner < obm-signal.sql
  mysql learner -e "call obm_raise(1)" >> others.txt
  mysql learner -e "call obm_raise(-1)" 2>&1 | tail -1 >> others.txt
  mysql learner -e "call obm_catch(-1)" >> others.txt
  mysql learner -e "create table obm_t (a tinyint); insert into obm_t values (1); update obm_t set a = 200" 2>&1 | tail -1 >> others.txt
  mysql learner -e "set sql_mode = ''; update obm_t set a = 200; show warnings" 2>&1 | tail -2 >> others.txt
  mysql learner -e "show variables like 'max_error_count'; show variables like 'performance_schema'" >> others.txt
  sqlite3 /var/tmp/mem3.db "create table t (a int check (a > 0))" "insert into t values (-1)" 2>&1 | tail -1 > lite.txt
  sqlite3 /var/tmp/mem3.db "create trigger t_guard before insert on t begin select raise(abort, 'obm: the trigger said no') where new.a > 100; end" "insert into t values (500)" 2>&1 | tail -1 >> lite.txt
  sqlite3 /var/tmp/mem3.db "create trigger t_skip before insert on t begin select raise(ignore) where new.a = 7; end" "insert into t values (7)" "select count(*) as rows_in_t from t" >> lite.txt
  sqlite3 /var/tmp/mem3.db "insert into t values (3)" "select count(*) as rows_now from t" "select count(*) as triggers from sqlite_master where type = 'trigger'" >> lite.txt
  sqlite3 /var/tmp/mem3.db "pragma cache_size" "pragma soft_heap_limit" "pragma hard_heap_limit" >> lite.txt
  psql -w -X -d learner -q -c "drop table obm_t" -c "drop function obm_try(text)" > /dev/null
  sudo make uninstall 2>&1 | grep -c "" >> lite.txt
  make clean > /dev/null 2>&1
  mysql learner -e "drop procedure obm_catch; drop procedure obm_raise; drop table obm_t"
  rm -f /var/tmp/mem3.db make.log install.log
  psql -w -X -d learner -tAc "select (select count(*) from pg_proc where probin = 'obm') as functions_left, (select count(*) from pg_class where relname = 'obm_t') as tables_left" >> lite.txt
  mysql learner -e "select count(*) as mysql_routines from information_schema.routines where routine_schema = 'learner'" >> lite.txt
  ls -1 /usr/lib/postgresql/18/lib/obm.so /var/tmp/mem3.db 2>&1 | tail -2 >> lite.txt
  ls -1 | tr '\n' ' ' >> lite.txt
  echo >> lite.txt
checks:
  - name: "the catching"
    run: cd /home/learner/lab/mem-t3 && test -s catching.txt && cat catching.txt
    expect: |

      	PG_TRY();
      	{
      		(void) SPI_execute(sql, true, 0);
      		processed = SPI_processed;

      		ReleaseCurrentSubTransaction();
      		MemoryContextSwitchTo(caller);
      		CurrentResourceOwner = owner;

      		out = psprintf("ran, %lu rows", (unsigned long) processed);
      	}
      	PG_CATCH();
      	{
      		ErrorData  *ed;

      		MemoryContextSwitchTo(caller);
      		ed = CopyErrorData();
      		FlushErrorState();

      		RollbackAndReleaseCurrentSubTransaction();
      ran, 1 rows
      ran, 1 rows
      caught 22012: division by zero
      caught 42P01: relation "nosuchtable" does not exist
  - name: "what rolled back"
    run: cd /home/learner/lab/mem-t3 && test -s rolled.txt && cat rolled.txt
    expect: |
      caught 0A000: INSERT is not allowed in a non-volatile function
      1
      caught 0A000: DROP TABLE is not allowed in a non-volatile function
      1
      ran, 1 rows
  - name: "the other engine"
    run: cd /home/learner/lab/mem-t3 && test -s others.txt && cat others.txt
    expect: |
      delimiter $$
      create procedure obm_raise(in n int)
      begin
        declare obm_trouble condition for sqlstate 'OB001';
        if n < 0 then
          signal obm_trouble set message_text = 'obm: a report at error', mysql_errno = 1644;
        end if;
        select n as the_value_was_fine;
      end$$
      create procedure obm_catch(in n int)
      begin
        declare st char(5);
        declare msg text;
        declare eno int;
        declare continue handler for sqlstate 'OB001'
        begin
          get diagnostics condition 1 st = returned_sqlstate, msg = message_text, eno = mysql_errno;
          select st as caught_state, eno as caught_number, msg as caught_message;
        end;
        call obm_raise(n);
      end$$
      delimiter ;
      the_value_was_fine
      1
      ERROR 1644 (OB001) at line 1: obm: a report at error
      caught_state	caught_number	caught_message
      OB001	1644	obm: a report at error
      ERROR 1264 (22003) at line 1: Out of range value for column 'a' at row 1
      Level	Code	Message
      Warning	1264	Out of range value for column 'a' at row 1
      Variable_name	Value
      max_error_count	1024
      Variable_name	Value
      performance_schema	OFF
  - name: "the file engine"
    run: cd /home/learner/lab/mem-t3 && test -s lite.txt && cat lite.txt
    expect: |
      Error: stepping, CHECK constraint failed: a > 0 (19)
      Error: stepping, obm: the trigger said no (19)
      0
      1
      2
      -2000
      0
      0
      3
      0|0
      mysql_routines
      0
      ls: cannot access '/usr/lib/postgresql/18/lib/obm.so': No such file or directory
      ls: cannot access '/var/tmp/mem3.db': No such file or directory
      Makefile catching.txt lite.txt obm-signal.sql obm.c others.txt rolled.txt 
```
