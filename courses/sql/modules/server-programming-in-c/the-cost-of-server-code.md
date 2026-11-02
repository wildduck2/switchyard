---
id: the-cost-of-server-code
title: "The cost of server code"
minutes: 50
objectives:
  - Name the four ways a bug in a loaded module hurts a cluster, and which of them no setting can contain.
  - Write a loop in server side C that the server can still cancel.
  - Keep session state in a module so that an error does not poison the connection.
  - Build a module's test suite with the server's own regression runner, read a failing diff, and fix what it found.
---

The module so far has been about doors. A hook puts our function on a path the server was going to walk anyway, SPI lets our code run SQL, a worker is a process of our own, an archive module is a job handed over, a setting is how a module is told what to do, and a language handler is a whole language. Every one of those lessons was about getting our code to run.

This one is about what it costs when the code is wrong.

One of those costs has already been shown in full. A bad pointer in a C function takes the whole cluster down, discards every uncommitted transaction in every session, and costs a crash recovery, and the lesson in [[other-procedural-languages]] walked through one from the segmentation fault to the recovery line in the log. That is the famous one, and it is not the common one. The common ones are quieter. A loop that cannot be cancelled. A session that never works again after one error. An answer that is wrong on the second row and right on the first. Memory that goes up and never comes down.

None of those four is a crash. Every one of them is reached by code that compiles without a warning, passes the test you wrote, and looks right on the screen.

The lab is one module with eight entry points, four of them deliberately wrong and four of them the same thing done properly, and a PostgreSQL cluster of our own, because two of the four readings need a backend cancelled and a third needs a server log we are allowed to read.

## The lab

```console runnable
$ cd /home/learner/lab/oc
```

```console runnable
$ ls -1 . sql expected
.:
Makefile
expected
obc.c
sql

expected:
obc.out

sql:
obc.sql
```

Four files. The module, its makefile, one test script, and the output that script is supposed to produce. The last two are the subject of the second half of the lesson.

```console runnable
$ grep -c "" obc.c
163
```

## The module

```console runnable
$ sed -n '1,27p' obc.c
/* obc -- what a bug in server code costs, and what to test before one ships */
#include "postgres.h"

#include <time.h>

#include "fmgr.h"
#include "funcapi.h"
#include "miscadmin.h"
#include "utils/builtins.h"
#include "utils/memutils.h"

PG_MODULE_MAGIC;

PG_FUNCTION_INFO_V1(obc_spin);
PG_FUNCTION_INFO_V1(obc_spin_ok);
PG_FUNCTION_INFO_V1(obc_cached);
PG_FUNCTION_INFO_V1(obc_fresh);
PG_FUNCTION_INFO_V1(obc_work);
PG_FUNCTION_INFO_V1(obc_work_safe);
PG_FUNCTION_INFO_V1(obc_state);
PG_FUNCTION_INFO_V1(obc_grow);

/* the session state a module keeps between calls */
static bool obc_busy = false;
static bool obc_busy_safe = false;
static int	obc_calls = 0;
static int	obc_kept = 0;
```

The top of the file is the shape every module in this part of the course has had. One include of the server's own header, the headers for the things this module uses, the magic block, and one information macro per entry point.

The four variables under them are the interesting part. They are ordinary C statics, which means one copy per process, which means one copy per session, which means they live from the moment the library is opened until the connection ends. Nothing in the server resets them. A transaction that rolls back does not reset them. That is the whole of the third failure in this lesson.

```console runnable
$ sed -n '29,41p' obc.c
/* a loop with no way out: the server cannot interrupt this */
Datum
obc_spin(PG_FUNCTION_ARGS)
{
	int			secs = PG_GETARG_INT32(0);
	time_t		stop = time(NULL) + secs;
	volatile double x = 0;

	while (time(NULL) < stop)
		x += 1;

	PG_RETURN_INT32(secs);
}
```

A loop that runs for the number of seconds it was given. Nothing in it is wrong as C. The variable is volatile so the compiler cannot delete the loop, and the loop condition reads the clock, and when the time is up the function returns. As far as the compiler and the type system are concerned this function is correct.

```console runnable
$ sed -n '43,58p' obc.c
/* the same loop, with the one line that makes it cancellable */
Datum
obc_spin_ok(PG_FUNCTION_ARGS)
{
	int			secs = PG_GETARG_INT32(0);
	time_t		stop = time(NULL) + secs;
	volatile double x = 0;

	while (time(NULL) < stop)
	{
		CHECK_FOR_INTERRUPTS();
		x += 1;
	}

	PG_RETURN_INT32(secs);
}
```

The same loop with one line added. That line is a macro, and what it does is ask the server whether anybody has asked this backend to stop. Until a backend runs it, a cancel request, a termination request, a statement timeout and a shutdown are all just flags somebody set.

```console runnable
$ sed -n '60,76p' obc.c
/* per call state, cached on the first row and wrong on every later one */
Datum
obc_cached(PG_FUNCTION_ARGS)
{
	int			n = PG_GETARG_INT32(0);
	int		   *cache = (int *) fcinfo->flinfo->fn_extra;

	if (cache == NULL)
	{
		cache = (int *) MemoryContextAlloc(fcinfo->flinfo->fn_mcxt,
										   sizeof(int));
		*cache = n * 2;
		fcinfo->flinfo->fn_extra = cache;
	}

	PG_RETURN_INT32(*cache);
}
```

The function manager keeps one structure per function per plan with a memory context and a spare pointer, and the lesson on memory contexts used that pointer to hold something expensive worked out once and reused for the rest of the query. This function uses it to hold the answer. The answer depends on the argument. That is the bug, and it is two lines above the return.

```console runnable
$ sed -n '78,83p' obc.c
/* the same answer, worked out every time */
Datum
obc_fresh(PG_FUNCTION_ARGS)
{
	PG_RETURN_INT32(PG_GETARG_INT32(0) * 2);
}
```

The same arithmetic with nothing kept.

```console runnable
$ sed -n '85,104p' obc.c
/* a flag taken on the way in and put back on the way out, unless we raise */
Datum
obc_work(PG_FUNCTION_ARGS)
{
	if (obc_busy)
		ereport(ERROR,
				(errcode(ERRCODE_OBJECT_NOT_IN_PREREQUISITE_STATE),
				 errmsg("obc: this module is already busy in this session"),
				 errhint("Open a new connection.")));

	obc_busy = true;
	obc_calls++;

	if (PG_GETARG_BOOL(0))
		ereport(ERROR,
				(errmsg("obc: asked to fail, call number %d", obc_calls)));

	obc_busy = false;
	PG_RETURN_INT32(obc_calls);
}
```

A flag taken on the way in, a counter, a report that may raise, and the flag put back on the way out. Read it as a sequence and it is obviously right. Read it as a sequence that can stop in the middle and the flag is never put back, because the report does not return and the line under it never runs.

```console runnable
$ sed -n '106,133p' obc.c
/* the same thing, where the flag is put back whatever happens */
Datum
obc_work_safe(PG_FUNCTION_ARGS)
{
	if (obc_busy_safe)
		ereport(ERROR,
				(errcode(ERRCODE_OBJECT_NOT_IN_PREREQUISITE_STATE),
				 errmsg("obc: this module is already busy in this session"),
				 errhint("Open a new connection.")));

	obc_busy_safe = true;

	PG_TRY();
	{
		obc_calls++;

		if (PG_GETARG_BOOL(0))
			ereport(ERROR,
					(errmsg("obc: asked to fail, call number %d", obc_calls)));
	}
	PG_FINALLY();
	{
		obc_busy_safe = false;
	}
	PG_END_TRY();

	PG_RETURN_INT32(obc_calls);
}
```

The same function written so that the flag is put back whatever happens. The two macros are a setjmp and a longjmp with the server's error stack wrapped around them, and the second block runs on the way out whether the first block finished or raised. The error still propagates. The only thing this changes is that our own state is consistent on the way past.

```console runnable
$ sed -n '135,163p' obc.c
/* what this session's copy of the module is holding */
Datum
obc_state(PG_FUNCTION_ARGS)
{
	char		buf[128];

	snprintf(buf, sizeof(buf), "busy=%s busy_safe=%s calls=%d kept=%d",
			 obc_busy ? "true" : "false",
			 obc_busy_safe ? "true" : "false",
			 obc_calls, obc_kept);

	PG_RETURN_TEXT_P(cstring_to_text(buf));
}

/* n blocks of a kilobyte each, in a context nothing resets */
Datum
obc_grow(PG_FUNCTION_ARGS)
{
	int			n = PG_GETARG_INT32(0);
	int			i;

	for (i = 0; i < n; i++)
	{
		(void) MemoryContextAlloc(TopMemoryContext, 1024);
		obc_kept++;
	}

	PG_RETURN_INT32(obc_kept);
}
```

The last two entry points are instruments. One reports what this session's copy of the module is holding, which is how the readings below can see a static variable from SQL. The other allocates kilobyte blocks in the longest lived context there is, which is what a leak in server code actually looks like.

```console runnable
$ cat Makefile
MODULES = obc
REGRESS = obc
PG_CONFIG = pg_config
PGXS := $(shell $(PG_CONFIG) --pgxs)
include $(PGXS)
```

The makefile is the one from the earlier lessons with one line added. That line names a test, and the second half of the lesson is about what the server does with it.

## Building it

```console runnable
$ make > make.log 2>&1 ; grep -c "" make.log
3
```

Three lines, which is the C compile, the link, and the bitcode. Nothing to read in them except what they are made of.

```console runnable
$ grep -o -E "[-]W[a-z=0-9-]+" make.log | sort -u | wc -l
22
```

Twenty two warning options, and we asked for none of them. They come from the server's own build flags, which PGXS puts into every module built against it. A module that compiles quietly under these has already been checked for a long list of mistakes.

```console runnable
$ grep -o -E "[-]Werror=[a-z-]+" make.log | sort -u
-Werror=format-security
-Werror=implicit-function-declaration
-Werror=vla
```

Three of them are errors rather than warnings. A variable length array, a call to a function with no declaration, and an unsafe format string are all refused outright. The middle one is worth knowing about, because a call to a function you forgot to include the header for is exactly how a module ends up passing the wrong number of arguments to something in the server.

```console runnable
$ grep -c -i -E "warning:|error:" make.log
0
```

And nothing to report. This is the first thing to run before a module goes anywhere, and the second thing is to read what it printed rather than its exit status.

```console runnable
$ sudo make install > install.log 2>&1 ; grep -c "install -c" install.log
2
```

```console runnable
$ stat -c '%n %a %U:%G' /usr/lib/postgresql/18/lib/obc.so
/usr/lib/postgresql/18/lib/obc.so 755 root:root
```

## A cluster of our own

```console runnable
$ initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1 ; echo "a cluster of our own, so nothing in this lesson reaches the course one"
a cluster of our own, so nothing in this lesson reaches the course one
```

```console runnable
$ pg_ctl -D pgd -l lab.log -o "-p 5496 -c log_line_prefix= -c unix_socket_directories=/home/learner/lab/oc" start
waiting for server to start.... done
server started
```

The server is on a port of its own with a socket directory we can write to and no prefix on its log lines, so the lines in this lesson are the lines the server wrote.

```console runnable
$ Q="psql -w -X -h /home/learner/lab/oc -p 5496 -d postgres"
```

```console runnable
$ $Q -q -c "create function obc_spin(int) returns int as 'obc' language c strict" -c "create function obc_spin_ok(int) returns int as 'obc' language c strict" -c "create function obc_cached(int) returns int as 'obc' language c strict" -c "create function obc_fresh(int) returns int as 'obc' language c strict" -c "create function obc_work(boolean) returns int as 'obc' language c strict" -c "create function obc_work_safe(boolean) returns int as 'obc' language c strict" -c "create function obc_state() returns text as 'obc' language c" -c "create function obc_grow(int) returns int as 'obc' language c strict" ; echo "eight functions, one library"
eight functions, one library
```

Eight functions, all of them in one library, and all of them strict except the one that takes no argument.

```console runnable
$ $Q -c "select count(*) as functions, count(distinct probin) as libraries from pg_proc where probin = 'obc'"
 functions | libraries 
-----------+-----------
         8 |         1
(1 row)
```

## A loop nothing can stop

```console runnable
$ $Q -c "select obc_spin(8)" > spin1.log 2>&1 &
```

A statement that will take eight seconds, started in the background so the next commands can look at it.

```console runnable
$ I=0; P=""; while [ -z "$P" ] && [ $I -lt 40 ]; do P=$($Q -tAc "select pid from pg_stat_activity where query like 'select obc_spin(8)%'"); I=$((I+1)); sleep 0.25; done; [ -n "$P" ] && echo "one backend is running it"
one backend is running it
```

```console runnable
$ $Q -c "select pg_cancel_backend($P) as cancel_said"
 cancel_said 
-------------
 t
(1 row)
```

The function that asks the server to cancel a statement in another backend returned true. That return value says the signal was sent, and nothing more. People read it as the statement having stopped.

```console runnable
$ sleep 2; $Q -c "select state, backend_type, query from pg_stat_activity where pid = $P"
 state  |  backend_type  |       query        
--------+----------------+--------------------
 active | client backend | select obc_spin(8)
(1 row)
```

Two seconds later the backend is still there, still active, and still running the same statement. No wait event, because it is not waiting for anything. It is spinning in our loop.

```console runnable
$ $Q -c "select pg_terminate_backend($P) as terminate_said"
 terminate_said 
----------------
 t
(1 row)
```

So try the heavier one. The function that asks the server to terminate a backend also returned true.

```console runnable
$ sleep 2; $Q -c "select count(*) as still_running from pg_stat_activity where pid = $P"
 still_running 
---------------
             1
(1 row)
```

Two seconds after that, the backend is still running. This is the part to sit with. The second function is the one every runbook reaches for when a query will not go away, and the process ignored it, because asking a backend to stop means setting a flag and sending it a signal, and the handler for that signal sets another flag, and nothing happens until the backend reaches a point where it looks at the flags. Our loop never looks.

```console runnable
$ wait; cat spin1.log
FATAL:  terminating connection due to administrator command
server closed the connection unexpectedly
	This probably means the server terminated abnormally
	before or while processing the request.
connection to server was lost
```

What the client got, once the eight seconds were up. The loop finished, our function returned, the executor reached its own check, found two pending requests, and the backend exited. Nothing was lost. The requests were not ignored, only deferred, for as long as our code wanted.

Eight seconds is a lesson. A loop over a table is a Monday morning.

## One line, and it can

```console runnable
$ T0=$(date +%s); $Q -c "select obc_spin_ok(8)" > spin2.log 2>&1 & I=0; P2=""; while [ -z "$P2" ] && [ $I -lt 40 ]; do P2=$($Q -tAc "select pid from pg_stat_activity where query like 'select obc_spin_ok(8)%'"); I=$((I+1)); sleep 0.25; done; $Q -c "select pg_cancel_backend($P2) as cancel_said" ; wait; cat spin2.log; T1=$(date +%s); [ $((T1-T0)) -le 5 ] && echo "and it ended in five seconds or less, not eight"
 cancel_said 
-------------
 t
(1 row)

ERROR:  canceling statement due to user request
and it ended in five seconds or less, not eight
```

The same eight second loop with the macro in it, cancelled on the first request, and the client got the ordinary message a cancelled statement gets. The timing line at the end is there to say that the eight seconds did not have to run out.

That is the whole difference. A loop in server side C that may run for any length of time has to let the server look at its flags, and the way to do that is one macro per iteration, or one per batch of iterations if an iteration is very short.

## What a timeout is worth

```console runnable
$ T0=$(date +%s); $Q -c "set statement_timeout = '1s'" -c "select obc_spin(6)" 2>&1; T1=$(date +%s); [ $((T1-T0)) -ge 5 ] && echo "the one second timeout arrived after five seconds or more"
SET
ERROR:  canceling statement due to statement timeout
the one second timeout arrived after five seconds or more
```

A one second statement timeout, and a statement that ran for six. The error message is the right one and it arrived five seconds late, because a statement timeout is not a watchdog that kills a process. It is a timer whose handler sets the same flag a cancel sets, and it is collected at the same place.

```console runnable
$ T0=$(date +%s); $Q -c "set statement_timeout = '1s'" -c "select obc_spin_ok(6)" 2>&1; T1=$(date +%s); [ $((T1-T0)) -le 4 ] && echo "and this one arrived in four seconds or less"
SET
ERROR:  canceling statement due to statement timeout
and this one arrived in four seconds or less
```

The same timeout against the loop that checks, and it arrived on time.

A setting cannot protect a cluster from a module that does not cooperate. This is the general rule for everything in this part of the course, and it is worth saying once in plain words: inside the server there is no enforcement, only convention. The server asks, and your code answers when it gets round to it.

## A session that never recovers

```console runnable
$ $Q -c "select obc_work(false) as call_number" -c "select obc_state()"
 call_number 
-------------
           1
(1 row)

                 obc_state                 
-------------------------------------------
 busy=false busy_safe=false calls=1 kept=0
(1 row)
```

One call, which returned the call number, and the module's own report of what it is holding afterwards. The flag is back down, the counter is one. This is a session where nothing has gone wrong.

```console runnable
$ $Q -c "select obc_work(false)" -c "select obc_work(true)" -c "select obc_state()" -c "select obc_work(false)" 2>&1
 obc_work 
----------
        1
(1 row)

ERROR:  obc: asked to fail, call number 2
                obc_state                 
------------------------------------------
 busy=true busy_safe=false calls=2 kept=0
(1 row)

ERROR:  obc: this module is already busy in this session
HINT:  Open a new connection.
```

Four statements in one session. The first call worked. The second was asked to fail and did. The report in the middle is the evidence: the flag is still up, because the line that would have put it down was never reached. And the fourth call, which has nothing to do with the second, is refused by our own error, in a session the client has every reason to believe is healthy.

```console runnable
$ $Q -c "select obc_work(true)" -c "discard all" -c "select obc_state()" -c "select obc_work(false)" 2>&1
ERROR:  obc: asked to fail, call number 1
DISCARD ALL
                obc_state                 
------------------------------------------
 busy=true busy_safe=false calls=1 kept=0
(1 row)

ERROR:  obc: this module is already busy in this session
HINT:  Open a new connection.
```

The statement that resets a session as far as a connection pool is concerned does not help. It frees plans and temporary tables and resets settings, all of which are things the server knows about. A static variable in a shared library is not one of those things.

```console runnable
$ $Q -c "begin" -c "select obc_work(true)" -c "rollback" -c "select obc_state()" 2>&1
BEGIN
ERROR:  obc: asked to fail, call number 1
ROLLBACK
                obc_state                 
------------------------------------------
 busy=true busy_safe=false calls=1 kept=0
(1 row)
```

Nor does a rollback. The transaction went away and the flag did not, because the flag was never part of the transaction. Nothing in a module's C variables is, unless the module arranges it.

```console runnable
$ $Q -c "select obc_state() as a_new_session"
               a_new_session               
-------------------------------------------
 busy=false busy_safe=false calls=0 kept=0
(1 row)
```

A new connection is a new process, so the module's state starts again from its initial values. For a pooled application that is the one cure, and it means a wedged session is a connection that has to be thrown away rather than returned to the pool.

## Putting the flag back whatever happens

```console runnable
$ sed -n '116,130p' obc.c
	obc_busy_safe = true;

	PG_TRY();
	{
		obc_calls++;

		if (PG_GETARG_BOOL(0))
			ereport(ERROR,
					(errmsg("obc: asked to fail, call number %d", obc_calls)));
	}
	PG_FINALLY();
	{
		obc_busy_safe = false;
	}
	PG_END_TRY();
```

Thirteen lines of the other function, which is the shape to copy.

```console runnable
$ $Q -c "select obc_work_safe(false) as first" -c "select obc_work_safe(true)" -c "select obc_state()" -c "select obc_work_safe(false) as still_working" 2>&1
 first 
-------
     1
(1 row)

ERROR:  obc: asked to fail, call number 2
                 obc_state                 
-------------------------------------------
 busy=false busy_safe=false calls=2 kept=0
(1 row)

 still_working 
---------------
             3
(1 row)
```

The same four statements against it. The call worked, the failure failed with the same message, and the report shows the flag back down, because the second block ran on the way out. The fourth call works. The counter went up for the failed call too, which is correct, since it did run.

There is a cheaper way to say this. Any state a module keeps outside the server's own structures has to be restored on the error path, and the only reliable way to do that is a block that runs on the way out. A module whose cleanup is the last line of its happy path is a module that works until the first error.

## A wrong answer nobody notices

```console runnable
$ $Q -c "select a, obc_cached(a) as cached, obc_fresh(a) as fresh from (values (1), (2), (3)) t(a)"
 a | cached | fresh 
---+--------+-------
 1 |      2 |     2
 2 |      2 |     4
 3 |      2 |     6
(3 rows)
```

Three rows. One column is right, the other is right once. The cache was filled on the first row and read on the second and the third, and the value it holds depends on the argument, which is different on every row.

Nothing failed. No error, no warning, no line in the log. If this function computed a tax rate, every row after the first in every query would be wrong, and the first row of every query would be right, which is exactly the pattern that makes a bug like this survive a demo.

```console runnable
$ $Q -c "select obc_cached(1) as one_expression, obc_cached(2) as another_expression"
 one_expression | another_expression 
----------------+--------------------
              2 |                  4
(1 row)
```

The same function twice in one statement, and both answers are right, because the structure the cache lives in is per function per expression, and there are two expressions here. A test written as one row with two calls passes.

```console runnable
$ $Q -c "select obc_cached(5) as first_query" -c "select obc_cached(7) as second_query"
 first_query 
-------------
          10
(1 row)

 second_query 
--------------
           14
(1 row)
```

Two statements in one session, two correct answers, because each statement built its own structure. A test written as two statements passes too.

Nothing about this is hard to see once you know where to look. It is hard to see in a test suite that does not run the function over more than one row of one expression, which is most test suites.

## Memory that never comes back

```console runnable
$ $Q -c "select pg_size_pretty(total_bytes) as top_before from pg_backend_memory_contexts where name = 'TopMemoryContext'" -c "select obc_grow(4000) as blocks_kept" -c "select pg_size_pretty(total_bytes) as top_after from pg_backend_memory_contexts where name = 'TopMemoryContext'"
 top_before 
------------
 97 kB
(1 row)

 blocks_kept 
-------------
        4000
(1 row)

 top_after 
-----------
 4161 kB
(1 row)
```

Four thousand allocations of a kilobyte each in the longest lived context in the backend, and the context went from under a hundred kilobytes to four megabytes. No free, because this is a leak, and the pointer is not lost: it is in the context, which is why nothing will ever reclaim it while this connection is open.

```console runnable
$ $Q -c "select pg_size_pretty(total_bytes) as top_in_a_new_session from pg_backend_memory_contexts where name = 'TopMemoryContext'"
 top_in_a_new_session 
----------------------
 97 kB
(1 row)
```

A new session is back to the baseline, which is the only thing that ever fixes it.

```console runnable
$ $Q -c "select pg_size_pretty(total_bytes) as before_two_thousand_calls from pg_backend_memory_contexts where name = 'TopMemoryContext'" -c "select count(*) as calls from (select obc_fresh(g) from generate_series(1, 2000) g) s" -c "select pg_size_pretty(total_bytes) as after_them from pg_backend_memory_contexts where name = 'TopMemoryContext'"
 before_two_thousand_calls 
---------------------------
 97 kB
(1 row)

 calls 
-------
  2000
(1 row)

 after_them 
------------
 97 kB
(1 row)
```

And the same session making two thousand calls into the function that allocates nothing of its own, with the memory where it started. A function that allocates per call in the context the server gave it costs nothing at all, because that context is reset after every row. The lesson on memory contexts has the full story; the reading here is only that the difference between the two is which context, and that you can watch it from SQL.

## A test suite for a module

Everything above was a reading taken by hand. That is how a bug is found once. The rest of this lesson is about finding it twice.

The server's own tests are files of SQL and files of expected output, compared by a program called pg_regress, and PGXS gives every module built against it the same machinery for free. One line in the makefile, two directories, and the tests run against a cluster that is already up.

```console runnable
$ cat sql/obc.sql
-- a test for this module: statements, and what they are supposed to print
create function obc_cached(int) returns int as 'obc' language c strict;
create function obc_fresh(int) returns int as 'obc' language c strict;
-- twice twenty one
select obc_fresh(21) as twice;
-- the same two functions over three rows, which is where a cache shows
select a, obc_cached(a) as cached, obc_fresh(a) as fresh from (values (1), (2), (3)) t(a);
-- a null argument, which strict handles for us
select obc_cached(null) is null as null_in_null_out;
```

The test is a script of statements. It creates what it needs, runs the function the way the lesson above ran it, and asks the questions whose answers would change if the module were wrong: the plain call, the same function over three rows beside a function that cannot be wrong, and a null argument.

```console runnable
$ cat expected/obc.out
-- a test for this module: statements, and what they are supposed to print
create function obc_cached(int) returns int as 'obc' language c strict;
create function obc_fresh(int) returns int as 'obc' language c strict;
-- twice twenty one
select obc_fresh(21) as twice;
 twice 
-------
    42
(1 row)

-- the same two functions over three rows, which is where a cache shows
select a, obc_cached(a) as cached, obc_fresh(a) as fresh from (values (1), (2), (3)) t(a);
 a | cached | fresh 
---+--------+-------
 1 |      2 |     2
 2 |      4 |     4
 3 |      6 |     6
(3 rows)

-- a null argument, which strict handles for us
select obc_cached(null) is null as null_in_null_out;
 null_in_null_out 
------------------
 t
(1 row)
```

And the expected output is the script with the answers written under each statement. This file is written by a person. That is the point of it, and it is the only part of the whole arrangement that holds any judgement: it says what the module is supposed to print, not what it does print.

```console runnable
$ grep -n -E "MODULES|REGRESS" Makefile
1:MODULES = obc
2:REGRESS = obc
```

Two lines in the makefile. The first says which library to build and the second says which test to run.

## A test that fails

```console runnable
$ PGHOST=/home/learner/lab/oc PGPORT=5496 make installcheck > ic1.log 2>&1 ; echo "exit status $?"
exit status 2
```

```console runnable
$ sed -n '2,8p' ic1.log | sed -E 's/[0-9]+ ms/<ms>/'
# +++ regress install-check in  +++
# using postmaster on /home/learner/lab/oc, port 5496
not ok 1     - obc                                         <ms>
1..1
# 1 of 1 tests failed.
# The differences that caused some tests to fail can be viewed in the file "/home/learner/lab/oc/regression.diffs".
# A copy of the test summary that you see above is saved in the file "/home/learner/lab/oc/regression.out".
```

One test, not ok, and two files to look at. The exit status is what a continuous integration system reads, and the summary is what a person reads.

```console runnable
$ cat regression.diffs
diff -U3 /home/learner/lab/oc/expected/obc.out /home/learner/lab/oc/results/obc.out
--- /home/learner/lab/oc/expected/obc.out	2026-11-02 06:37:43.507845004 +0000
+++ /home/learner/lab/oc/results/obc.out	2026-11-02 06:38:01.289845013 +0000
@@ -13,8 +13,8 @@
  a | cached | fresh 
 ---+--------+-------
  1 |      2 |     2
- 2 |      4 |     4
- 3 |      6 |     6
+ 2 |      2 |     4
+ 3 |      2 |     6
 (3 rows)
 
 -- a null argument, which strict handles for us
```

The diff, which is the whole value of the arrangement. Two lines of expected output and two lines of what happened, side by side, with the column that was right left alone. A person who had never seen this module would be looking at the right function within a minute.

```console runnable
$ sed -E 's/[0-9]+ ms/<ms>/' regression.out
# using postmaster on /home/learner/lab/oc, port 5496
not ok 1     - obc                                         <ms>
1..1
# 1 of 1 tests failed.
# The differences that caused some tests to fail can be viewed in the file "/home/learner/lab/oc/regression.diffs".
# A copy of the test summary that you see above is saved in the file "/home/learner/lab/oc/regression.out".
```

The same summary again, kept in a file, which matters when the run that failed was three days ago on a machine you do not have.

## The fix, and a test that passes

```console runnable
$ sed -n '60,76p' obc.c
/* per call state, cached on the first row and wrong on every later one */
Datum
obc_cached(PG_FUNCTION_ARGS)
{
	int			n = PG_GETARG_INT32(0);
	int		   *cache = (int *) fcinfo->flinfo->fn_extra;

	if (cache == NULL)
	{
		cache = (int *) MemoryContextAlloc(fcinfo->flinfo->fn_mcxt,
										   sizeof(int));
		*cache = n * 2;
		fcinfo->flinfo->fn_extra = cache;
	}

	PG_RETURN_INT32(*cache);
}
```

The function as it stands, with the computed value inside the allocation.

```console runnable
$ sed -i '/^\t\t\*cache = n \* 2;$/d' obc.c ; sed -i 's/^\tPG_RETURN_INT32(\*cache);$/\t*cache = n * 2;\n\tPG_RETURN_INT32(*cache);/' obc.c ; sed -n '60,76p' obc.c
/* per call state, cached on the first row and wrong on every later one */
Datum
obc_cached(PG_FUNCTION_ARGS)
{
	int			n = PG_GETARG_INT32(0);
	int		   *cache = (int *) fcinfo->flinfo->fn_extra;

	if (cache == NULL)
	{
		cache = (int *) MemoryContextAlloc(fcinfo->flinfo->fn_mcxt,
										   sizeof(int));
		fcinfo->flinfo->fn_extra = cache;
	}

	*cache = n * 2;
	PG_RETURN_INT32(*cache);
}
```

And the fix, which is to move one line out of the block that runs once into the body that runs every time. The structure is still allocated once, which is what it is for. What is kept in it no longer pretends to be the answer.

```console runnable
$ make > make2.log 2>&1 ; sudo make install > install2.log 2>&1 ; grep -c "install -c" install2.log
2
```

```console runnable
$ PGHOST=/home/learner/lab/oc PGPORT=5496 make installcheck > ic2.log 2>&1 ; echo "exit status $?"
exit status 0
```

```console runnable
$ sed -n '2,8p' ic2.log | sed -E 's/[0-9]+ ms/<ms>/'
# +++ regress install-check in  +++
# using postmaster on /home/learner/lab/oc, port 5496
ok 1         - obc                                         <ms>
1..1
# All 1 tests passed.
```

Exit status zero, one test, all passed.

```console runnable
$ ls -1 results ; ls -1 regression.diffs 2>&1
obc.out
ls: cannot access 'regression.diffs': No such file or directory
```

And the files afterwards: the results directory with what the run produced, and no diff file at all, because a run that matches deletes it. That is worth knowing, since a stale diff file from a previous failure is the kind of thing that sends somebody hunting for a bug that was fixed yesterday.

## What else to run before it ships

The suite above would have caught one of this module's four bugs. The other three need the things on this list, and all of them are one statement each.

```console runnable
$ $Q -c "select a, obc_cached(a) as cached, obc_fresh(a) as fresh from (values (1), (2), (3)) t(a)"
 a | cached | fresh 
---+--------+-------
 1 |      2 |     2
 2 |      4 |     4
 3 |      6 |     6
(3 rows)
```

The function over more than one row, which is the reading the suite now makes every time.

```console runnable
$ $Q -c "select obc_cached(null) is null as null_in_null_out, obc_fresh(null) is null as and_for_the_other"
 null_in_null_out | and_for_the_other 
------------------+-------------------
 t                | t
(1 row)
```

A null argument. Both functions are declared strict, so the server never called them and the answer is null, and that is a line of defence a module gets for free and loses the moment somebody writes a function that is not strict.

```console runnable
$ $Q -c "begin" -c "select obc_fresh(1) as before_an_error" -c "select 1/0" -c "rollback" -c "select obc_fresh(2) as after_the_rollback" 2>&1
BEGIN
 before_an_error 
-----------------
               2
(1 row)

ERROR:  division by zero
ROLLBACK
 after_the_rollback 
--------------------
                  4
(1 row)
```

A call, an error from somewhere else entirely, a rollback, and another call. This is how the wedged session in this lesson would have been found, and it is three statements.

```console runnable
$ $Q -c "select pg_reload_conf() as reloaded" -c "select obc_fresh(3) as after_a_reload"
 reloaded 
----------
 t
(1 row)

 after_a_reload 
----------------
              6
(1 row)
```

A reload while the session is open, then a call. A module that reads a setting in its entry point and never again will give the same answer after a reload, which is correct, and a module that is supposed to follow a setting will not, which is not.

```console runnable
$ grep -E "^(ERROR|FATAL|WARNING|PANIC)" lab.log | sort | uniq -c | sed -E 's/^ +//'
2 ERROR:  canceling statement due to statement timeout
1 ERROR:  canceling statement due to user request
1 ERROR:  division by zero
2 ERROR:  obc: asked to fail, call number 1
2 ERROR:  obc: asked to fail, call number 2
2 ERROR:  obc: this module is already busy in this session
1 FATAL:  terminating connection due to administrator command
```

The log, grouped. Every error in this lesson, counted, with nothing in it that we did not do on purpose. A module that is well behaved produces exactly the lines you expected and no others, and reading this list at the end of a test run is how you find the ones you did not expect.

```console runnable
$ grep -c -E "was terminated by signal|reinitializing" lab.log
0
```

And nothing was terminated by a signal and nothing was reinitialized, which is the one line that says this whole lesson cost the cluster nothing. The crash in the lesson on a C function would have put two lines here.

## What MySQL has

There is no server side C interface here, for the reason the last three lessons have given: there is nowhere for your code to stand inside the server.

```console runnable
$ ls -1 /usr/include/mysql.h 2>&1
ls: cannot access '/usr/include/mysql.h': No such file or directory
```

```console runnable
$ mysql learner -e "create function cobc returns integer soname 'obc.so'" 2>&1
ERROR 1126 (HY000) at line 1: Can't open shared library 'obc.so' (errno: 11 /usr/lib/mysql/plugin/obc.so: cannot open shared object file: No such file or directory)
```

No header to compile against, and the compiled route ends at a directory the server reads and nothing in it.

So the four costs in this lesson do not arise, and the interesting question is what happens to the one failure a stored routine can still produce. A loop.

```console runnable
$ printf '%s\n' 'delimiter $$' 'create procedure mloop() begin declare i int default 0; while i < 100000000 do set i = i + 1; end while; select i as reached; end$$' | mysql learner ; mysql learner -N -e "select routine_name, routine_type from information_schema.routines where routine_schema = 'learner'"
mloop	PROCEDURE
```

A procedure with a counting loop long enough to be caught in the act.

```console runnable
$ mysql learner -e "call mloop()" > mloop.log 2>&1 & I=0; MI=""; while [ -z "$MI" ] && [ $I -lt 40 ]; do MI=$(mysql learner -N -e "select id from information_schema.processlist where info like 'call mloop()%' limit 1"); I=$((I+1)); sleep 0.25; done; mysql learner -e "kill query $MI" ; wait; cat mloop.log
ERROR 1317 (70100) at line 1: Query execution was interrupted
```

Called, then asked to stop from another connection, and it stopped. The loop is written in the server's own language, so the server is executing it statement by statement and gets to look at its own flags between statements. There is no way to write a loop here that ignores a cancel, because there is no way to write a loop here that the server is not running.

```console runnable
$ mysql learner -e "select sleep(10) as slept" > msleep.log 2>&1 & I=0; MI2=""; while [ -z "$MI2" ] && [ $I -lt 40 ]; do MI2=$(mysql learner -N -e "select id from information_schema.processlist where info like 'select sleep(10)%' limit 1"); I=$((I+1)); sleep 0.25; done; mysql learner -e "kill query $MI2" ; wait; cat msleep.log
slept
1
```

The same request against a sleeping statement, which came back early with its result rather than an error, because this engine's sleep function reports an interruption by returning one.

That is the trade in one line. Nothing you can write in this engine can wedge a connection the way nine lines of C can, and nothing you can write in this engine can run inside the server either.

## What SQLite has

```console runnable
$ ls -1 /usr/include/sqlite3ext.h 2>&1
ls: cannot access '/usr/include/sqlite3ext.h': No such file or directory
```

No extension header in this image either, and the same reasoning applies twice over, because here there is no server at all. A function written in C for this engine is registered against one connection by the program that opened it, and the library runs in that program, on its thread, in its address space. A loop that will not stop is a loop in your own application, and a leak is your application's memory, and a crash is your application's crash. The cost does not move anywhere, because there is nowhere for it to move to.

```console runnable
$ sqlite3 oc.db "create table t (id integer primary key, v text)" "insert into t values (1, 'a'), (2, 'b')" "select count(*) as rows_in_it from t"
2
```

```console runnable
$ sqlite3 oc.db "pragma integrity_check" "pragma quick_check"
ok
ok
```

What this engine does give you is a way to ask whether the file is still sound, which is the thing a server keeps checksums and a write ahead log for. The first form reads every page and every index and reports every problem it finds. The second skips the index to row cross check, which is most of the time.

```console runnable
$ sqlite3 oc.db "select count(*) as functions_in_the_library from pragma_function_list"
211
```

And two hundred and eleven functions, every one of them C, in the library, with nothing in a catalogue and nothing for the engine to load. The engine's own test suite is famously larger than the engine, which is the only honest comparison with the section above: when your code is the library, testing is all you have.

## Clearing up

```console runnable
$ pg_ctl -D pgd -m fast stop
waiting for server to shut down.... done
server stopped
```

```console runnable
$ mysql learner -e "drop procedure mloop" ; mysql learner -N -e "select count(*) as routines_left from information_schema.routines where routine_schema = 'learner'"
0
```

```console runnable
$ /bin/rm -rf /home/learner/lab/oc/pgd /home/learner/lab/oc/oc.db
```

```console runnable
$ sudo make uninstall > /dev/null 2>&1 ; ls -1 /usr/lib/postgresql/18/lib/obc.so 2>&1
ls: cannot access '/usr/lib/postgresql/18/lib/obc.so': No such file or directory
```

```console runnable
$ make clean > /dev/null 2>&1 ; ls -1
Makefile
expected
ic1.log
ic2.log
initdb.log
install.log
install2.log
lab.log
make.log
make2.log
mloop.log
msleep.log
obc.c
spin1.log
spin2.log
sql
```

The module, the cluster, the test output and the procedure in the other engine are all gone. What is left in the folder is the module's source, its makefile, the test and its expected output, and the logs this lesson read.

```console runnable
$ ps -eo args | grep "[p]ostgres -D /home/learner" | wc -l
0
```

```console runnable
$ pgrep -c -x postgres
9
```

```console runnable
$ ls -1 /dev/shm | wc -l
2
```

No cluster of ours running, nine processes in the course cluster, which is what it had before this lesson started, and two shared memory segments, which are also its own.

## What to remember

A bug in a loaded module is not like a bug in SQL. It is in the server's process, with the server's privileges, holding the server's memory, and the only thing standing between it and every other session is what the module does on purpose.

A cancel, a terminate, a statement timeout and a shutdown are all flags. Nothing happens until the backend looks at them, and a loop in server side C that does not look cannot be stopped by anyone.

A static variable in a module is per process and per session, and nothing in the server resets it. A rollback does not, a reset of the session does not, and a connection pool handing the connection to the next caller certainly does not.

State a module keeps has to be restored on the error path, in a block that runs on the way out, because the line after the one that raised will never run.

The function manager's spare pointer is for what does not change while the query runs. Putting an answer that depends on an argument there gives the right answer on the first row of every query and the wrong one on the rest, which is the hardest kind of bug to notice and the easiest kind to ship.

A leak in server code is not a lost pointer. It is an allocation in a context whose lifetime is longer than the thing it was for, and the cure is to allocate in the context the server already resets.

PGXS gives a module the server's own warning flags and the server's own test runner. One line in the makefile, a file of SQL and a file of expected output, and the test that would have caught the wrong answer runs every time instead of once.

The expected output is written by a person, which is where the judgement in a test suite lives. A run that fails leaves a diff and a summary on disk; a run that passes deletes the diff.

Neither of the other two engines has a way for your code to run inside the server, so none of these four costs can arise in them. In MySQL a loop is the server's to interrupt, and in SQLite the server is your own program.
```quiz
id: q-cost-flags
question: A backend is spinning in a loop inside a C function. What does pg_terminate_backend do to it?
options:
  - text: It sets a flag and sends a signal, and nothing more happens until the backend looks at the flag
    correct: true
    explain: The function returns true because the request was delivered. The loop has to reach a check for anything to come of it, which is why the connection only drops once the function returns.
  - text: It kills the process, and the cluster recovers
    why: That is what a signal nine would do, and it would cost a crash recovery. The server never does that to a backend of its own on request.
  - text: It raises an error inside the function
    why: There is no mechanism for that. The server cannot interrupt C that is not asking to be interrupted.
  - text: It returns false, because the backend is busy
    why: The return value says the request was sent, not that the statement stopped. It is true here.
```
```quiz
id: q-cost-check
question: What makes a long loop in server side C cancellable?
options:
  - text: A CHECK_FOR_INTERRUPTS in the loop, which is where the server collects every pending request
    correct: true
    explain: One macro per iteration, or per batch of iterations if they are very short. A cancel, a terminate, a statement timeout and a shutdown all arrive through it.
  - text: A statement timeout on the session
    why: The timeout handler sets the same flag a cancel sets, and it is collected in the same place. A loop that does not check ignores it too.
  - text: Running the function in a parallel worker
    why: A worker is a process with the same rule. The loop would ignore its own cancellation.
  - text: Declaring the function volatile
    why: Volatility tells the planner how often it may call the function. It has nothing to do with interrupts.
```
```quiz
id: q-cost-static
question: An error leaves a module's static flag set. What clears it?
options:
  - text: Nothing short of a new connection, unless the module restores it on the error path itself
    correct: true
    explain: A static is per process and per session. A rollback and a reset of the session both leave it exactly as it was, which is how a pooled connection stays wedged for everybody who gets it next.
  - text: A rollback of the transaction
    why: The flag was never part of the transaction. The rollback undoes what the server knows about, and a variable in a shared library is not that.
  - text: DISCARD ALL
    why: It frees plans and temporary tables and resets settings. A static variable in a loaded library is none of those.
  - text: The next successful call to the module
    why: In this lesson the next call is the one that is refused. A module cannot assume anything about state it did not restore.
```
```quiz
id: q-cost-finally
question: Where does a module put the code that restores its own state?
options:
  - text: In a PG_FINALLY block, which runs on the way out whether the body finished or raised
    correct: true
    explain: The error still propagates. The only thing the block changes is that the module's own variables are consistent when the next statement arrives.
  - text: At the end of the function, after the work
    why: That line is never reached when something in the middle raises, which is the bug this lesson's first version has.
  - text: In a subtransaction, which rolls the state back
    why: A subtransaction rolls back database state. It knows nothing about a C variable.
  - text: In an exit callback registered at module load
    why: That runs when the process ends, which is far too late to help the next statement in the session.
```
```quiz
id: q-cost-fnextra
question: What belongs in the function manager's spare pointer?
options:
  - text: Something that does not change while the query runs, worked out once and reused
    correct: true
    explain: The structure is per function per expression per plan, so it survives from one row to the next. An answer that depends on an argument does not belong in it.
  - text: The result of the call, so the next row does not have to work it out
    why: That is the bug in this lesson, and it is right on the first row of every query and wrong on the rest.
  - text: Anything the module wants to keep for the life of the session
    why: The structure goes away when the query does. Session state lives in a static or a context of the module's own.
  - text: A copy of the arguments
    why: The arguments arrive on every call anyway, and they differ per row.
```
```quiz
id: q-cost-leak
question: What is a leak in server side C?
options:
  - text: An allocation in a context whose lifetime is longer than the thing it was for
    correct: true
    explain: The pointer is not lost, it is right there in the context. Nothing resets that context while the connection is open, so the backend grows until somebody notices.
  - text: A pointer that was never freed
    why: Almost nothing in the server is freed by hand. The question is always which context the allocation went into.
  - text: Memory the operating system did not reclaim after the backend exited
    why: When the process ends every byte of it goes back. A leak is a problem for a long lived session.
  - text: A context that was deleted twice
    why: A context is not reference counted and deleting what has already gone is simply nothing to do.
```
```quiz
id: q-cost-regress
question: What does REGRESS in a PGXS makefile give you?
options:
  - text: make installcheck, which runs each named script against a cluster that is already up and compares its output with the expected file
    correct: true
    explain: The scripts live in sql, the expected output in expected, and a failing run leaves a diff and a summary on disk for whoever reads it later.
  - text: A unit test runner for the C functions in the module
    why: Nothing calls into the module's C directly. Every test is SQL run through a client.
  - text: A cluster of its own for the tests
    why: installcheck uses a running cluster, which is why the host and port in the environment matter.
  - text: Coverage measurement for the module
    why: Coverage is a build option for the server itself and has nothing to do with this line.
```
```quiz
id: q-cost-expected
question: Where is the judgement in a regression suite of this kind?
options:
  - text: In the expected file, which a person writes to say what the module is supposed to print
    correct: true
    explain: Copying the output of a run into the expected file turns the suite into a record of what the module does, which is worth something for spotting change but nothing for spotting a bug.
  - text: In the diff, which the runner produces
    why: The diff is mechanical. It only tells you two files differ, and which lines.
  - text: In the exit status, which continuous integration reads
    why: That is the signal, not the judgement. It says a comparison failed.
  - text: In the test script, which chooses the statements
    why: The script decides what gets exercised, which matters, but it says nothing about what is correct.
```
```quiz
id: q-cost-others
question: Why can a loop in a MySQL stored procedure always be interrupted?
options:
  - text: Because the server is executing it, statement by statement, and gets to look at its own flags between statements
    correct: true
    explain: There is no way to write a loop there that the server is not running, which is the same reason there is no way to write anything there that runs inside the server as C.
  - text: Because the engine runs every routine with a watchdog thread
    why: There is no watchdog. The cancellation is collected by the code that is already running the loop.
  - text: Because the loop is compiled to SQL first
    why: Nothing is compiled. The body is interpreted, which is exactly why the interruption lands.
  - text: Because a routine runs in a thread of its own that can be killed
    why: A session is a thread, and killing a thread outright is not how the engine stops a query. It sets a flag the executing code reads.
```

```task
id: p-cost-cancel
title: "A loop nothing can stop"
folder: /home/learner/lab/oc-t1
timeout: 300
setup: |
  pg_ctl -D /home/learner/lab/oc-t1/pgd -m fast stop > /dev/null 2>&1
  mkdir -p /home/learner/lab/oc-t1/sql /home/learner/lab/oc-t1/expected
  cd /home/learner/lab/oc-t1
  rm -f module.txt build.txt cancel.txt check.txt
  rm -f obc.c Makefile make.log make2.log install.log install2.log ic1.log ic2.log initdb.log lab.log start.log spin1.log spin2.log mloop.log msleep.log regression.out regression.diffs obc.so obc.o obc.bc oc.db
  rm -rf /home/learner/lab/oc-t1/pgd /home/learner/lab/oc-t1/results
  sudo rm -f /usr/lib/postgresql/18/lib/obc.so
  sudo rm -rf /usr/lib/postgresql/18/lib/bitcode/obc
  mysql learner -e "drop procedure if exists mloop" > /dev/null 2>&1
  cat > obc.c <<'OBCSRC'
  /* obc -- what a bug in server code costs, and what to test before one ships */
  #include "postgres.h"

  #include <time.h>

  #include "fmgr.h"
  #include "funcapi.h"
  #include "miscadmin.h"
  #include "utils/builtins.h"
  #include "utils/memutils.h"

  PG_MODULE_MAGIC;

  PG_FUNCTION_INFO_V1(obc_spin);
  PG_FUNCTION_INFO_V1(obc_spin_ok);
  PG_FUNCTION_INFO_V1(obc_cached);
  PG_FUNCTION_INFO_V1(obc_fresh);
  PG_FUNCTION_INFO_V1(obc_work);
  PG_FUNCTION_INFO_V1(obc_work_safe);
  PG_FUNCTION_INFO_V1(obc_state);
  PG_FUNCTION_INFO_V1(obc_grow);

  /* the session state a module keeps between calls */
  static bool obc_busy = false;
  static bool obc_busy_safe = false;
  static int	obc_calls = 0;
  static int	obc_kept = 0;

  /* a loop with no way out: the server cannot interrupt this */
  Datum
  obc_spin(PG_FUNCTION_ARGS)
  {
  	int			secs = PG_GETARG_INT32(0);
  	time_t		stop = time(NULL) + secs;
  	volatile double x = 0;

  	while (time(NULL) < stop)
  		x += 1;

  	PG_RETURN_INT32(secs);
  }

  /* the same loop, with the one line that makes it cancellable */
  Datum
  obc_spin_ok(PG_FUNCTION_ARGS)
  {
  	int			secs = PG_GETARG_INT32(0);
  	time_t		stop = time(NULL) + secs;
  	volatile double x = 0;

  	while (time(NULL) < stop)
  	{
  		CHECK_FOR_INTERRUPTS();
  		x += 1;
  	}

  	PG_RETURN_INT32(secs);
  }

  /* per call state, cached on the first row and wrong on every later one */
  Datum
  obc_cached(PG_FUNCTION_ARGS)
  {
  	int			n = PG_GETARG_INT32(0);
  	int		   *cache = (int *) fcinfo->flinfo->fn_extra;

  	if (cache == NULL)
  	{
  		cache = (int *) MemoryContextAlloc(fcinfo->flinfo->fn_mcxt,
  										   sizeof(int));
  		*cache = n * 2;
  		fcinfo->flinfo->fn_extra = cache;
  	}

  	PG_RETURN_INT32(*cache);
  }

  /* the same answer, worked out every time */
  Datum
  obc_fresh(PG_FUNCTION_ARGS)
  {
  	PG_RETURN_INT32(PG_GETARG_INT32(0) * 2);
  }

  /* a flag taken on the way in and put back on the way out, unless we raise */
  Datum
  obc_work(PG_FUNCTION_ARGS)
  {
  	if (obc_busy)
  		ereport(ERROR,
  				(errcode(ERRCODE_OBJECT_NOT_IN_PREREQUISITE_STATE),
  				 errmsg("obc: this module is already busy in this session"),
  				 errhint("Open a new connection.")));

  	obc_busy = true;
  	obc_calls++;

  	if (PG_GETARG_BOOL(0))
  		ereport(ERROR,
  				(errmsg("obc: asked to fail, call number %d", obc_calls)));

  	obc_busy = false;
  	PG_RETURN_INT32(obc_calls);
  }

  /* the same thing, where the flag is put back whatever happens */
  Datum
  obc_work_safe(PG_FUNCTION_ARGS)
  {
  	if (obc_busy_safe)
  		ereport(ERROR,
  				(errcode(ERRCODE_OBJECT_NOT_IN_PREREQUISITE_STATE),
  				 errmsg("obc: this module is already busy in this session"),
  				 errhint("Open a new connection.")));

  	obc_busy_safe = true;

  	PG_TRY();
  	{
  		obc_calls++;

  		if (PG_GETARG_BOOL(0))
  			ereport(ERROR,
  					(errmsg("obc: asked to fail, call number %d", obc_calls)));
  	}
  	PG_FINALLY();
  	{
  		obc_busy_safe = false;
  	}
  	PG_END_TRY();

  	PG_RETURN_INT32(obc_calls);
  }

  /* what this session's copy of the module is holding */
  Datum
  obc_state(PG_FUNCTION_ARGS)
  {
  	char		buf[128];

  	snprintf(buf, sizeof(buf), "busy=%s busy_safe=%s calls=%d kept=%d",
  			 obc_busy ? "true" : "false",
  			 obc_busy_safe ? "true" : "false",
  			 obc_calls, obc_kept);

  	PG_RETURN_TEXT_P(cstring_to_text(buf));
  }

  /* n blocks of a kilobyte each, in a context nothing resets */
  Datum
  obc_grow(PG_FUNCTION_ARGS)
  {
  	int			n = PG_GETARG_INT32(0);
  	int			i;

  	for (i = 0; i < n; i++)
  	{
  		(void) MemoryContextAlloc(TopMemoryContext, 1024);
  		obc_kept++;
  	}

  	PG_RETURN_INT32(obc_kept);
  }
  OBCSRC
  cat > Makefile <<'OBCMAKE'
  MODULES = obc
  REGRESS = obc
  PG_CONFIG = pg_config
  PGXS := $(shell $(PG_CONFIG) --pgxs)
  include $(PGXS)
  OBCMAKE
  cat > sql/obc.sql <<'OBCTEST'
  -- a test for this module: statements, and what they are supposed to print
  create function obc_cached(int) returns int as 'obc' language c strict;
  create function obc_fresh(int) returns int as 'obc' language c strict;
  -- twice twenty one
  select obc_fresh(21) as twice;
  -- the same two functions over three rows, which is where a cache shows
  select a, obc_cached(a) as cached, obc_fresh(a) as fresh from (values (1), (2), (3)) t(a);
  -- a null argument, which strict handles for us
  select obc_cached(null) is null as null_in_null_out;
  OBCTEST
  cat > expected/obc.out <<'OBCEXP'
  -- a test for this module: statements, and what they are supposed to print
  create function obc_cached(int) returns int as 'obc' language c strict;
  create function obc_fresh(int) returns int as 'obc' language c strict;
  -- twice twenty one
  select obc_fresh(21) as twice;
   twice 
  -------
      42
  (1 row)

  -- the same two functions over three rows, which is where a cache shows
  select a, obc_cached(a) as cached, obc_fresh(a) as fresh from (values (1), (2), (3)) t(a);
   a | cached | fresh 
  ---+--------+-------
   1 |      2 |     2
   2 |      4 |     4
   3 |      6 |     6
  (3 rows)

  -- a null argument, which strict handles for us
  select obc_cached(null) is null as null_in_null_out;
   null_in_null_out 
  ------------------
   t
  (1 row)

  OBCEXP
goal: |
  The lab folder holds the module from the lesson, its makefile, a test script and the output that script is supposed to produce. This task is the module, the build, and the loop the server cannot stop.

  1. `module.txt` -- the line count of the module, how many information macros it has, its static variables with their line numbers, the first line of every entry point, the lines that mention the interrupt check or the spare pointer or the two error macros or the longest lived context, and the line count of the makefile
  2. `build.txt` -- how many lines make printed, how many distinct warning options the build used, the three that are errors rather than warnings, how many warnings and errors the compiler reported, how many files the install put in place, and the mode and owner of the library
  3. `cancel.txt` -- the port of a cluster of your own and how many functions name the library, then what the cancel said, the state and the statement of that backend two seconds later, what the terminate said, how many are still running two seconds after that, and what the client got in the end
  4. `check.txt` -- the same cancel against the loop that checks and what the client got, with a line saying it ended early, then a one second statement timeout against each of the two loops, each with a line saying when the error arrived
hints:
  - 'A cluster of your own needs its own port and a socket directory you can write to.'
  - 'Poll pg_stat_activity for the pid rather than sleeping and hoping.'
  - 'Two seconds is long enough to prove the backend ignored the request, since the loop runs for eight.'
  - 'Compare two readings of date +%s to say whether an error arrived early or late.'
solution: |
  cd /home/learner/lab/oc-t1
  rm -f module.txt build.txt cancel.txt check.txt
  grep -c "" obc.c > module.txt
  grep -c "PG_FUNCTION_INFO_V1" obc.c >> module.txt
  grep -n "^static" obc.c >> module.txt
  grep -n "^obc_" obc.c >> module.txt
  grep -n "CHECK_FOR_INTERRUPTS\|PG_TRY\|PG_FINALLY\|fn_extra\|TopMemoryContext" obc.c >> module.txt
  grep -c "" Makefile >> module.txt
  make > make.log 2>&1
  grep -c "" make.log > build.txt
  grep -o -E "[-]W[a-z=0-9-]+" make.log | sort -u | wc -l >> build.txt
  grep -o -E "[-]Werror=[a-z-]+" make.log | sort -u >> build.txt
  grep -c -i -E "warning:|error:" make.log >> build.txt
  sudo make install > install.log 2>&1
  grep -c "install -c" install.log >> build.txt
  stat -c '%a %U:%G' /usr/lib/postgresql/18/lib/obc.so >> build.txt
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  pg_ctl -D pgd -l lab.log -o "-p 5497 -c log_line_prefix= -c unix_socket_directories=/home/learner/lab/oc-t1" start > start.log 2>&1
  Q="psql -w -X -h /home/learner/lab/oc-t1 -p 5497 -d postgres"
  $Q -q -c "create function obc_spin(int) returns int as 'obc' language c strict" -c "create function obc_spin_ok(int) returns int as 'obc' language c strict" > /dev/null
  $Q -tAc "select current_setting('port') as port" > cancel.txt
  $Q -tAc "select count(*) from pg_proc where probin = 'obc'" >> cancel.txt
  $Q -c "select obc_spin(8)" > spin1.log 2>&1 &
  I=0; P=""; while [ -z "$P" ] && [ $I -lt 40 ]; do P=$($Q -tAc "select pid from pg_stat_activity where query like 'select obc_spin(8)%'"); I=$((I+1)); sleep 0.25; done
  $Q -c "select pg_cancel_backend($P) as cancel_said" >> cancel.txt
  sleep 2
  $Q -c "select state, backend_type, query from pg_stat_activity where pid = $P" >> cancel.txt
  $Q -c "select pg_terminate_backend($P) as terminate_said" >> cancel.txt
  sleep 2
  $Q -c "select count(*) as still_running from pg_stat_activity where pid = $P" >> cancel.txt
  wait
  cat spin1.log >> cancel.txt
  T0=$(date +%s)
  $Q -c "select obc_spin_ok(8)" > spin2.log 2>&1 &
  I=0; P2=""; while [ -z "$P2" ] && [ $I -lt 40 ]; do P2=$($Q -tAc "select pid from pg_stat_activity where query like 'select obc_spin_ok(8)%'"); I=$((I+1)); sleep 0.25; done
  $Q -tAc "select pg_cancel_backend($P2) as cancel_said" > check.txt
  wait
  cat spin2.log >> check.txt
  T1=$(date +%s)
  [ $((T1-T0)) -le 5 ] && echo "it ended in five seconds or less, not eight" >> check.txt
  T0=$(date +%s)
  $Q -c "set statement_timeout = '1s'" -c "select obc_spin(6)" >> check.txt 2>&1
  T1=$(date +%s)
  [ $((T1-T0)) -ge 5 ] && echo "the one second timeout arrived after five seconds or more" >> check.txt
  T0=$(date +%s)
  $Q -c "set statement_timeout = '1s'" -c "select obc_spin_ok(6)" >> check.txt 2>&1
  T1=$(date +%s)
  [ $((T1-T0)) -le 4 ] && echo "and this one arrived in four seconds or less" >> check.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  /bin/rm -rf /home/learner/lab/oc-t1/pgd
  sudo make uninstall > /dev/null 2>&1
checks:
  - name: "the module"
    run: cd /home/learner/lab/oc-t1 && test -s module.txt && cat module.txt
    expect: |
      163
      8
      24:static bool obc_busy = false;
      25:static bool obc_busy_safe = false;
      26:static int	obc_calls = 0;
      27:static int	obc_kept = 0;
      31:obc_spin(PG_FUNCTION_ARGS)
      45:obc_spin_ok(PG_FUNCTION_ARGS)
      62:obc_cached(PG_FUNCTION_ARGS)
      80:obc_fresh(PG_FUNCTION_ARGS)
      87:obc_work(PG_FUNCTION_ARGS)
      108:obc_work_safe(PG_FUNCTION_ARGS)
      137:obc_state(PG_FUNCTION_ARGS)
      151:obc_grow(PG_FUNCTION_ARGS)
      53:		CHECK_FOR_INTERRUPTS();
      65:	int		   *cache = (int *) fcinfo->flinfo->fn_extra;
      72:		fcinfo->flinfo->fn_extra = cache;
      118:	PG_TRY();
      126:	PG_FINALLY();
      158:		(void) MemoryContextAlloc(TopMemoryContext, 1024);
      5
  - name: "the build"
    run: cd /home/learner/lab/oc-t1 && test -s build.txt && cat build.txt
    expect: |
      3
      22
      -Werror=format-security
      -Werror=implicit-function-declaration
      -Werror=vla
      0
      2
      755 root:root
  - name: "the cancel"
    run: cd /home/learner/lab/oc-t1 && test -s cancel.txt && cat cancel.txt
    expect: |
      5497
      2
       cancel_said 
      -------------
       t
      (1 row)

       state  |  backend_type  |       query        
      --------+----------------+--------------------
       active | client backend | select obc_spin(8)
      (1 row)

       terminate_said 
      ----------------
       t
      (1 row)

       still_running 
      ---------------
                   1
      (1 row)

      FATAL:  terminating connection due to administrator command
      server closed the connection unexpectedly
      	This probably means the server terminated abnormally
      	before or while processing the request.
      connection to server was lost
  - name: "the loop that checks"
    run: cd /home/learner/lab/oc-t1 && test -s check.txt && cat check.txt
    expect: |
      t
      ERROR:  canceling statement due to user request
      it ended in five seconds or less, not eight
      SET
      ERROR:  canceling statement due to statement timeout
      the one second timeout arrived after five seconds or more
      SET
      ERROR:  canceling statement due to statement timeout
      and this one arrived in four seconds or less
```

```task
id: p-cost-state
title: "State, a wrong answer and memory"
folder: /home/learner/lab/oc-t2
timeout: 300
setup: |
  pg_ctl -D /home/learner/lab/oc-t2/pgd -m fast stop > /dev/null 2>&1
  mkdir -p /home/learner/lab/oc-t2/sql /home/learner/lab/oc-t2/expected
  cd /home/learner/lab/oc-t2
  rm -f state.txt safe.txt wrong.txt memory.txt
  rm -f obc.c Makefile make.log make2.log install.log install2.log ic1.log ic2.log initdb.log lab.log start.log spin1.log spin2.log mloop.log msleep.log regression.out regression.diffs obc.so obc.o obc.bc oc.db
  rm -rf /home/learner/lab/oc-t2/pgd /home/learner/lab/oc-t2/results
  sudo rm -f /usr/lib/postgresql/18/lib/obc.so
  sudo rm -rf /usr/lib/postgresql/18/lib/bitcode/obc
  mysql learner -e "drop procedure if exists mloop" > /dev/null 2>&1
  cat > obc.c <<'OBCSRC'
  /* obc -- what a bug in server code costs, and what to test before one ships */
  #include "postgres.h"

  #include <time.h>

  #include "fmgr.h"
  #include "funcapi.h"
  #include "miscadmin.h"
  #include "utils/builtins.h"
  #include "utils/memutils.h"

  PG_MODULE_MAGIC;

  PG_FUNCTION_INFO_V1(obc_spin);
  PG_FUNCTION_INFO_V1(obc_spin_ok);
  PG_FUNCTION_INFO_V1(obc_cached);
  PG_FUNCTION_INFO_V1(obc_fresh);
  PG_FUNCTION_INFO_V1(obc_work);
  PG_FUNCTION_INFO_V1(obc_work_safe);
  PG_FUNCTION_INFO_V1(obc_state);
  PG_FUNCTION_INFO_V1(obc_grow);

  /* the session state a module keeps between calls */
  static bool obc_busy = false;
  static bool obc_busy_safe = false;
  static int	obc_calls = 0;
  static int	obc_kept = 0;

  /* a loop with no way out: the server cannot interrupt this */
  Datum
  obc_spin(PG_FUNCTION_ARGS)
  {
  	int			secs = PG_GETARG_INT32(0);
  	time_t		stop = time(NULL) + secs;
  	volatile double x = 0;

  	while (time(NULL) < stop)
  		x += 1;

  	PG_RETURN_INT32(secs);
  }

  /* the same loop, with the one line that makes it cancellable */
  Datum
  obc_spin_ok(PG_FUNCTION_ARGS)
  {
  	int			secs = PG_GETARG_INT32(0);
  	time_t		stop = time(NULL) + secs;
  	volatile double x = 0;

  	while (time(NULL) < stop)
  	{
  		CHECK_FOR_INTERRUPTS();
  		x += 1;
  	}

  	PG_RETURN_INT32(secs);
  }

  /* per call state, cached on the first row and wrong on every later one */
  Datum
  obc_cached(PG_FUNCTION_ARGS)
  {
  	int			n = PG_GETARG_INT32(0);
  	int		   *cache = (int *) fcinfo->flinfo->fn_extra;

  	if (cache == NULL)
  	{
  		cache = (int *) MemoryContextAlloc(fcinfo->flinfo->fn_mcxt,
  										   sizeof(int));
  		*cache = n * 2;
  		fcinfo->flinfo->fn_extra = cache;
  	}

  	PG_RETURN_INT32(*cache);
  }

  /* the same answer, worked out every time */
  Datum
  obc_fresh(PG_FUNCTION_ARGS)
  {
  	PG_RETURN_INT32(PG_GETARG_INT32(0) * 2);
  }

  /* a flag taken on the way in and put back on the way out, unless we raise */
  Datum
  obc_work(PG_FUNCTION_ARGS)
  {
  	if (obc_busy)
  		ereport(ERROR,
  				(errcode(ERRCODE_OBJECT_NOT_IN_PREREQUISITE_STATE),
  				 errmsg("obc: this module is already busy in this session"),
  				 errhint("Open a new connection.")));

  	obc_busy = true;
  	obc_calls++;

  	if (PG_GETARG_BOOL(0))
  		ereport(ERROR,
  				(errmsg("obc: asked to fail, call number %d", obc_calls)));

  	obc_busy = false;
  	PG_RETURN_INT32(obc_calls);
  }

  /* the same thing, where the flag is put back whatever happens */
  Datum
  obc_work_safe(PG_FUNCTION_ARGS)
  {
  	if (obc_busy_safe)
  		ereport(ERROR,
  				(errcode(ERRCODE_OBJECT_NOT_IN_PREREQUISITE_STATE),
  				 errmsg("obc: this module is already busy in this session"),
  				 errhint("Open a new connection.")));

  	obc_busy_safe = true;

  	PG_TRY();
  	{
  		obc_calls++;

  		if (PG_GETARG_BOOL(0))
  			ereport(ERROR,
  					(errmsg("obc: asked to fail, call number %d", obc_calls)));
  	}
  	PG_FINALLY();
  	{
  		obc_busy_safe = false;
  	}
  	PG_END_TRY();

  	PG_RETURN_INT32(obc_calls);
  }

  /* what this session's copy of the module is holding */
  Datum
  obc_state(PG_FUNCTION_ARGS)
  {
  	char		buf[128];

  	snprintf(buf, sizeof(buf), "busy=%s busy_safe=%s calls=%d kept=%d",
  			 obc_busy ? "true" : "false",
  			 obc_busy_safe ? "true" : "false",
  			 obc_calls, obc_kept);

  	PG_RETURN_TEXT_P(cstring_to_text(buf));
  }

  /* n blocks of a kilobyte each, in a context nothing resets */
  Datum
  obc_grow(PG_FUNCTION_ARGS)
  {
  	int			n = PG_GETARG_INT32(0);
  	int			i;

  	for (i = 0; i < n; i++)
  	{
  		(void) MemoryContextAlloc(TopMemoryContext, 1024);
  		obc_kept++;
  	}

  	PG_RETURN_INT32(obc_kept);
  }
  OBCSRC
  cat > Makefile <<'OBCMAKE'
  MODULES = obc
  REGRESS = obc
  PG_CONFIG = pg_config
  PGXS := $(shell $(PG_CONFIG) --pgxs)
  include $(PGXS)
  OBCMAKE
  cat > sql/obc.sql <<'OBCTEST'
  -- a test for this module: statements, and what they are supposed to print
  create function obc_cached(int) returns int as 'obc' language c strict;
  create function obc_fresh(int) returns int as 'obc' language c strict;
  -- twice twenty one
  select obc_fresh(21) as twice;
  -- the same two functions over three rows, which is where a cache shows
  select a, obc_cached(a) as cached, obc_fresh(a) as fresh from (values (1), (2), (3)) t(a);
  -- a null argument, which strict handles for us
  select obc_cached(null) is null as null_in_null_out;
  OBCTEST
  cat > expected/obc.out <<'OBCEXP'
  -- a test for this module: statements, and what they are supposed to print
  create function obc_cached(int) returns int as 'obc' language c strict;
  create function obc_fresh(int) returns int as 'obc' language c strict;
  -- twice twenty one
  select obc_fresh(21) as twice;
   twice 
  -------
      42
  (1 row)

  -- the same two functions over three rows, which is where a cache shows
  select a, obc_cached(a) as cached, obc_fresh(a) as fresh from (values (1), (2), (3)) t(a);
   a | cached | fresh 
  ---+--------+-------
   1 |      2 |     2
   2 |      4 |     4
   3 |      6 |     6
  (3 rows)

  -- a null argument, which strict handles for us
  select obc_cached(null) is null as null_in_null_out;
   null_in_null_out 
  ------------------
   t
  (1 row)

  OBCEXP
goal: |
  The same module again, for the three failures that are not a crash and not a wedged backend: state that survives an error, an answer that is wrong after the first row, and memory that never comes back.

  1. `state.txt` -- how many files the install put in place, one clean call with the module's report of what it holds, then four statements in one session where the second fails and the fourth is refused, the same again with a reset of the session in the middle, the same again inside a transaction that rolls back, and the report in a new session
  2. `safe.txt` -- the line count of the module and the thirteen lines of the function that puts its flag back whatever happens, then the same four statements against it
  3. `wrong.txt` -- how many functions name the library, the cached function and the plain one over three rows, the cached one twice in one statement, and the cached one in two statements of one session
  4. `memory.txt` -- the longest lived context before and after four thousand allocations with the count they reported, the same context in a new session, and the same context before and after two thousand calls into the function that allocates nothing
hints:
  - 'Several -c arguments make one session, which is what every reading here depends on.'
  - 'The report function takes no argument and is the only way to see a static from SQL.'
  - 'The cache is per expression per plan, so two calls in one statement are two caches.'
  - 'pg_backend_memory_contexts is per backend, so read it in the same session that did the allocating.'
solution: |
  cd /home/learner/lab/oc-t2
  rm -f state.txt safe.txt wrong.txt memory.txt
  make > make.log 2>&1
  sudo make install > install.log 2>&1
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  pg_ctl -D pgd -l lab.log -o "-p 5498 -c log_line_prefix= -c unix_socket_directories=/home/learner/lab/oc-t2" start > start.log 2>&1
  Q="psql -w -X -h /home/learner/lab/oc-t2 -p 5498 -d postgres"
  $Q -q -c "create function obc_cached(int) returns int as 'obc' language c strict" -c "create function obc_fresh(int) returns int as 'obc' language c strict" -c "create function obc_work(boolean) returns int as 'obc' language c strict" -c "create function obc_work_safe(boolean) returns int as 'obc' language c strict" -c "create function obc_state() returns text as 'obc' language c" -c "create function obc_grow(int) returns int as 'obc' language c strict" > /dev/null
  grep -c "install -c" install.log > state.txt
  $Q -c "select obc_work(false) as call_number" -c "select obc_state()" >> state.txt 2>&1
  $Q -c "select obc_work(false)" -c "select obc_work(true)" -c "select obc_state()" -c "select obc_work(false)" >> state.txt 2>&1
  $Q -c "select obc_work(true)" -c "discard all" -c "select obc_state()" -c "select obc_work(false)" >> state.txt 2>&1
  $Q -c "begin" -c "select obc_work(true)" -c "rollback" -c "select obc_state()" >> state.txt 2>&1
  $Q -c "select obc_state() as a_new_session" >> state.txt 2>&1
  grep -c "" obc.c > safe.txt
  sed -n '116,130p' obc.c >> safe.txt
  $Q -c "select obc_work_safe(false) as first" -c "select obc_work_safe(true)" -c "select obc_state()" -c "select obc_work_safe(false) as still_working" >> safe.txt 2>&1
  $Q -tAc "select count(*) from pg_proc where probin = 'obc'" > wrong.txt
  $Q -c "select a, obc_cached(a) as cached, obc_fresh(a) as fresh from (values (1), (2), (3)) t(a)" >> wrong.txt 2>&1
  $Q -c "select obc_cached(1) as one_expression, obc_cached(2) as another_expression" >> wrong.txt 2>&1
  $Q -c "select obc_cached(5) as first_query" -c "select obc_cached(7) as second_query" >> wrong.txt 2>&1
  $Q -tAc "select pg_size_pretty(total_bytes) from pg_backend_memory_contexts where name = 'TopMemoryContext'" > memory.txt
  $Q -c "select pg_size_pretty(total_bytes) as top_before from pg_backend_memory_contexts where name = 'TopMemoryContext'" -c "select obc_grow(4000) as blocks_kept" -c "select pg_size_pretty(total_bytes) as top_after from pg_backend_memory_contexts where name = 'TopMemoryContext'" >> memory.txt 2>&1
  $Q -c "select pg_size_pretty(total_bytes) as top_in_a_new_session from pg_backend_memory_contexts where name = 'TopMemoryContext'" >> memory.txt 2>&1
  $Q -c "select pg_size_pretty(total_bytes) as before_two_thousand_calls from pg_backend_memory_contexts where name = 'TopMemoryContext'" -c "select count(*) as calls from (select obc_fresh(g) from generate_series(1, 2000) g) s" -c "select pg_size_pretty(total_bytes) as after_them from pg_backend_memory_contexts where name = 'TopMemoryContext'" >> memory.txt 2>&1
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  /bin/rm -rf /home/learner/lab/oc-t2/pgd
  sudo make uninstall > /dev/null 2>&1
checks:
  - name: "the session state"
    run: cd /home/learner/lab/oc-t2 && test -s state.txt && cat state.txt
    expect: |
      2
       call_number 
      -------------
                 1
      (1 row)

                       obc_state                 
      -------------------------------------------
       busy=false busy_safe=false calls=1 kept=0
      (1 row)

       obc_work 
      ----------
              1
      (1 row)

      ERROR:  obc: asked to fail, call number 2
                      obc_state                 
      ------------------------------------------
       busy=true busy_safe=false calls=2 kept=0
      (1 row)

      ERROR:  obc: this module is already busy in this session
      HINT:  Open a new connection.
      ERROR:  obc: asked to fail, call number 1
      DISCARD ALL
                      obc_state                 
      ------------------------------------------
       busy=true busy_safe=false calls=1 kept=0
      (1 row)

      ERROR:  obc: this module is already busy in this session
      HINT:  Open a new connection.
      BEGIN
      ERROR:  obc: asked to fail, call number 1
      ROLLBACK
                      obc_state                 
      ------------------------------------------
       busy=true busy_safe=false calls=1 kept=0
      (1 row)

                     a_new_session               
      -------------------------------------------
       busy=false busy_safe=false calls=0 kept=0
      (1 row)
  - name: "the safe version"
    run: cd /home/learner/lab/oc-t2 && test -s safe.txt && cat safe.txt
    expect: |
      163
      	obc_busy_safe = true;

      	PG_TRY();
      	{
      		obc_calls++;

      		if (PG_GETARG_BOOL(0))
      			ereport(ERROR,
      					(errmsg("obc: asked to fail, call number %d", obc_calls)));
      	}
      	PG_FINALLY();
      	{
      		obc_busy_safe = false;
      	}
      	PG_END_TRY();
       first 
      -------
           1
      (1 row)

      ERROR:  obc: asked to fail, call number 2
                       obc_state                 
      -------------------------------------------
       busy=false busy_safe=false calls=2 kept=0
      (1 row)

       still_working 
      ---------------
                   3
      (1 row)
  - name: "the wrong answer"
    run: cd /home/learner/lab/oc-t2 && test -s wrong.txt && cat wrong.txt
    expect: |
      6
       a | cached | fresh 
      ---+--------+-------
       1 |      2 |     2
       2 |      2 |     4
       3 |      2 |     6
      (3 rows)

       one_expression | another_expression 
      ----------------+--------------------
                    2 |                  4
      (1 row)

       first_query 
      -------------
                10
      (1 row)

       second_query 
      --------------
                 14
      (1 row)
  - name: "the memory"
    run: cd /home/learner/lab/oc-t2 && test -s memory.txt && cat memory.txt
    expect: |
      97 kB
       top_before 
      ------------
       97 kB
      (1 row)

       blocks_kept 
      -------------
              4000
      (1 row)

       top_after 
      -----------
       4161 kB
      (1 row)

       top_in_a_new_session 
      ----------------------
       97 kB
      (1 row)

       before_two_thousand_calls 
      ---------------------------
       97 kB
      (1 row)

       calls 
      -------
        2000
      (1 row)

       after_them 
      ------------
       97 kB
      (1 row)
```

```task
id: p-cost-tests
title: "A test suite, a diff and a fix"
folder: /home/learner/lab/oc-t3
timeout: 300
setup: |
  pg_ctl -D /home/learner/lab/oc-t3/pgd -m fast stop > /dev/null 2>&1
  mkdir -p /home/learner/lab/oc-t3/sql /home/learner/lab/oc-t3/expected
  cd /home/learner/lab/oc-t3
  rm -f suite.txt fixed.txt after.txt others.txt
  rm -f obc.c Makefile make.log make2.log install.log install2.log ic1.log ic2.log initdb.log lab.log start.log spin1.log spin2.log mloop.log msleep.log regression.out regression.diffs obc.so obc.o obc.bc oc.db
  rm -rf /home/learner/lab/oc-t3/pgd /home/learner/lab/oc-t3/results
  sudo rm -f /usr/lib/postgresql/18/lib/obc.so
  sudo rm -rf /usr/lib/postgresql/18/lib/bitcode/obc
  mysql learner -e "drop procedure if exists mloop" > /dev/null 2>&1
  cat > obc.c <<'OBCSRC'
  /* obc -- what a bug in server code costs, and what to test before one ships */
  #include "postgres.h"

  #include <time.h>

  #include "fmgr.h"
  #include "funcapi.h"
  #include "miscadmin.h"
  #include "utils/builtins.h"
  #include "utils/memutils.h"

  PG_MODULE_MAGIC;

  PG_FUNCTION_INFO_V1(obc_spin);
  PG_FUNCTION_INFO_V1(obc_spin_ok);
  PG_FUNCTION_INFO_V1(obc_cached);
  PG_FUNCTION_INFO_V1(obc_fresh);
  PG_FUNCTION_INFO_V1(obc_work);
  PG_FUNCTION_INFO_V1(obc_work_safe);
  PG_FUNCTION_INFO_V1(obc_state);
  PG_FUNCTION_INFO_V1(obc_grow);

  /* the session state a module keeps between calls */
  static bool obc_busy = false;
  static bool obc_busy_safe = false;
  static int	obc_calls = 0;
  static int	obc_kept = 0;

  /* a loop with no way out: the server cannot interrupt this */
  Datum
  obc_spin(PG_FUNCTION_ARGS)
  {
  	int			secs = PG_GETARG_INT32(0);
  	time_t		stop = time(NULL) + secs;
  	volatile double x = 0;

  	while (time(NULL) < stop)
  		x += 1;

  	PG_RETURN_INT32(secs);
  }

  /* the same loop, with the one line that makes it cancellable */
  Datum
  obc_spin_ok(PG_FUNCTION_ARGS)
  {
  	int			secs = PG_GETARG_INT32(0);
  	time_t		stop = time(NULL) + secs;
  	volatile double x = 0;

  	while (time(NULL) < stop)
  	{
  		CHECK_FOR_INTERRUPTS();
  		x += 1;
  	}

  	PG_RETURN_INT32(secs);
  }

  /* per call state, cached on the first row and wrong on every later one */
  Datum
  obc_cached(PG_FUNCTION_ARGS)
  {
  	int			n = PG_GETARG_INT32(0);
  	int		   *cache = (int *) fcinfo->flinfo->fn_extra;

  	if (cache == NULL)
  	{
  		cache = (int *) MemoryContextAlloc(fcinfo->flinfo->fn_mcxt,
  										   sizeof(int));
  		*cache = n * 2;
  		fcinfo->flinfo->fn_extra = cache;
  	}

  	PG_RETURN_INT32(*cache);
  }

  /* the same answer, worked out every time */
  Datum
  obc_fresh(PG_FUNCTION_ARGS)
  {
  	PG_RETURN_INT32(PG_GETARG_INT32(0) * 2);
  }

  /* a flag taken on the way in and put back on the way out, unless we raise */
  Datum
  obc_work(PG_FUNCTION_ARGS)
  {
  	if (obc_busy)
  		ereport(ERROR,
  				(errcode(ERRCODE_OBJECT_NOT_IN_PREREQUISITE_STATE),
  				 errmsg("obc: this module is already busy in this session"),
  				 errhint("Open a new connection.")));

  	obc_busy = true;
  	obc_calls++;

  	if (PG_GETARG_BOOL(0))
  		ereport(ERROR,
  				(errmsg("obc: asked to fail, call number %d", obc_calls)));

  	obc_busy = false;
  	PG_RETURN_INT32(obc_calls);
  }

  /* the same thing, where the flag is put back whatever happens */
  Datum
  obc_work_safe(PG_FUNCTION_ARGS)
  {
  	if (obc_busy_safe)
  		ereport(ERROR,
  				(errcode(ERRCODE_OBJECT_NOT_IN_PREREQUISITE_STATE),
  				 errmsg("obc: this module is already busy in this session"),
  				 errhint("Open a new connection.")));

  	obc_busy_safe = true;

  	PG_TRY();
  	{
  		obc_calls++;

  		if (PG_GETARG_BOOL(0))
  			ereport(ERROR,
  					(errmsg("obc: asked to fail, call number %d", obc_calls)));
  	}
  	PG_FINALLY();
  	{
  		obc_busy_safe = false;
  	}
  	PG_END_TRY();

  	PG_RETURN_INT32(obc_calls);
  }

  /* what this session's copy of the module is holding */
  Datum
  obc_state(PG_FUNCTION_ARGS)
  {
  	char		buf[128];

  	snprintf(buf, sizeof(buf), "busy=%s busy_safe=%s calls=%d kept=%d",
  			 obc_busy ? "true" : "false",
  			 obc_busy_safe ? "true" : "false",
  			 obc_calls, obc_kept);

  	PG_RETURN_TEXT_P(cstring_to_text(buf));
  }

  /* n blocks of a kilobyte each, in a context nothing resets */
  Datum
  obc_grow(PG_FUNCTION_ARGS)
  {
  	int			n = PG_GETARG_INT32(0);
  	int			i;

  	for (i = 0; i < n; i++)
  	{
  		(void) MemoryContextAlloc(TopMemoryContext, 1024);
  		obc_kept++;
  	}

  	PG_RETURN_INT32(obc_kept);
  }
  OBCSRC
  cat > Makefile <<'OBCMAKE'
  MODULES = obc
  REGRESS = obc
  PG_CONFIG = pg_config
  PGXS := $(shell $(PG_CONFIG) --pgxs)
  include $(PGXS)
  OBCMAKE
  cat > sql/obc.sql <<'OBCTEST'
  -- a test for this module: statements, and what they are supposed to print
  create function obc_cached(int) returns int as 'obc' language c strict;
  create function obc_fresh(int) returns int as 'obc' language c strict;
  -- twice twenty one
  select obc_fresh(21) as twice;
  -- the same two functions over three rows, which is where a cache shows
  select a, obc_cached(a) as cached, obc_fresh(a) as fresh from (values (1), (2), (3)) t(a);
  -- a null argument, which strict handles for us
  select obc_cached(null) is null as null_in_null_out;
  OBCTEST
  cat > expected/obc.out <<'OBCEXP'
  -- a test for this module: statements, and what they are supposed to print
  create function obc_cached(int) returns int as 'obc' language c strict;
  create function obc_fresh(int) returns int as 'obc' language c strict;
  -- twice twenty one
  select obc_fresh(21) as twice;
   twice 
  -------
      42
  (1 row)

  -- the same two functions over three rows, which is where a cache shows
  select a, obc_cached(a) as cached, obc_fresh(a) as fresh from (values (1), (2), (3)) t(a);
   a | cached | fresh 
  ---+--------+-------
   1 |      2 |     2
   2 |      4 |     4
   3 |      6 |     6
  (3 rows)

  -- a null argument, which strict handles for us
  select obc_cached(null) is null as null_in_null_out;
   null_in_null_out 
  ------------------
   t
  (1 row)

  OBCEXP
goal: |
  Now the half of the lesson that finds a bug twice: the module's own test suite, the diff it produces, the fix, and the same questions in the other two engines.

  1. `suite.txt` -- the line count of the test script, the whole of the expected output, the two lines of the makefile that name the library and the test, the exit status of the test run, the three lines of its summary with the timing masked, and the diff with its timestamps masked
  2. `fixed.txt` -- the cached function before the fix, the same function after one line is moved, how many files the second install put in place, the exit status of the second test run, the three lines of its summary, the results directory, and what is left of the diff file
  3. `after.txt` -- how many functions name the library, the three rows now that the module is fixed, a null argument to both functions, a call and an unrelated error and a rollback and another call, a reload and a call, every error in the server log grouped and counted, and how many lines say anything was terminated by a signal or reinitialized
  4. `others.txt` -- the MySQL header that is not there and the refusal the compiled route gets, a procedure with a long loop and what happened when it was asked to stop, the same request against a sleeping statement, the SQLite header that is not there, a small database with its two integrity checks and how many functions the library has, then the routines left, the clusters of yours still running and the processes in the course cluster
hints:
  - 'installcheck takes the host and the port from the environment, which is how it finds a cluster of yours.'
  - 'A run that matches deletes the diff file, so capture it while it is there.'
  - 'The fix is one line moved out of the block that runs once.'
  - 'The MySQL procedure body needs a delimiter, which the client will read from standard input.'
solution: |
  cd /home/learner/lab/oc-t3
  rm -f suite.txt fixed.txt after.txt others.txt
  make > make.log 2>&1
  sudo make install > install.log 2>&1
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  pg_ctl -D pgd -l lab.log -o "-p 5499 -c log_line_prefix= -c unix_socket_directories=/home/learner/lab/oc-t3" start > start.log 2>&1
  Q="psql -w -X -h /home/learner/lab/oc-t3 -p 5499 -d postgres"
  grep -c "" sql/obc.sql > suite.txt
  cat expected/obc.out >> suite.txt
  grep -n -E "MODULES|REGRESS" Makefile >> suite.txt
  PGHOST=/home/learner/lab/oc-t3 PGPORT=5499 make installcheck > ic1.log 2>&1
  echo "exit status $?" >> suite.txt
  sed -n '4,6p' ic1.log | sed -E 's/[0-9]+ ms/<ms>/' >> suite.txt
  sed -E '2,3d' regression.diffs >> suite.txt
  sed -n '60,76p' obc.c > fixed.txt
  sed -i '/^\t\t\*cache = n \* 2;$/d' obc.c
  sed -i 's/^\tPG_RETURN_INT32(\*cache);$/\t*cache = n * 2;\n\tPG_RETURN_INT32(*cache);/' obc.c
  sed -n '60,76p' obc.c >> fixed.txt
  make > make2.log 2>&1
  sudo make install > install2.log 2>&1
  grep -c "install -c" install2.log >> fixed.txt
  PGHOST=/home/learner/lab/oc-t3 PGPORT=5499 make installcheck > ic2.log 2>&1
  echo "exit status $?" >> fixed.txt
  sed -n '4,6p' ic2.log | sed -E 's/[0-9]+ ms/<ms>/' >> fixed.txt
  ls -1 results >> fixed.txt
  ls -1 regression.diffs >> fixed.txt 2>&1
  $Q -q -c "create function obc_cached(int) returns int as 'obc' language c strict" -c "create function obc_fresh(int) returns int as 'obc' language c strict" > /dev/null
  $Q -tAc "select count(*) from pg_proc where probin = 'obc'" > after.txt
  $Q -c "select a, obc_cached(a) as cached, obc_fresh(a) as fresh from (values (1), (2), (3)) t(a)" >> after.txt 2>&1
  $Q -c "select obc_cached(null) is null as null_in_null_out, obc_fresh(null) is null as and_for_the_other" >> after.txt 2>&1
  $Q -c "begin" -c "select obc_fresh(1) as before_an_error" -c "select 1/0" -c "rollback" -c "select obc_fresh(2) as after_the_rollback" >> after.txt 2>&1
  $Q -c "select pg_reload_conf() as reloaded" -c "select obc_fresh(3) as after_a_reload" >> after.txt 2>&1
  grep -E "^(ERROR|FATAL|WARNING|PANIC)" lab.log | sort | uniq -c | sed -E 's/^ +//' >> after.txt
  grep -c -E "was terminated by signal|reinitializing" lab.log >> after.txt
  ls -1 /usr/include/mysql.h > others.txt 2>&1
  mysql learner -e "create function cobc returns integer soname 'obc.so'" >> others.txt 2>&1
  printf '%s\n' 'delimiter $$' 'create procedure mloop() begin declare i int default 0; while i < 100000000 do set i = i + 1; end while; select i as reached; end$$' | mysql learner
  mysql learner -N -e "select routine_name, routine_type from information_schema.routines where routine_schema = 'learner'" >> others.txt
  mysql learner -e "call mloop()" > mloop.log 2>&1 &
  I=0; MI=""; while [ -z "$MI" ] && [ $I -lt 40 ]; do MI=$(mysql learner -N -e "select id from information_schema.processlist where info like 'call mloop()%' limit 1"); I=$((I+1)); sleep 0.25; done
  mysql learner -e "kill query $MI"
  wait
  cat mloop.log >> others.txt
  mysql learner -e "select sleep(10) as slept" > msleep.log 2>&1 &
  I=0; MI2=""; while [ -z "$MI2" ] && [ $I -lt 40 ]; do MI2=$(mysql learner -N -e "select id from information_schema.processlist where info like 'select sleep(10)%' limit 1"); I=$((I+1)); sleep 0.25; done
  mysql learner -e "kill query $MI2"
  wait
  cat msleep.log >> others.txt
  ls -1 /usr/include/sqlite3ext.h >> others.txt 2>&1
  sqlite3 oc.db "create table t (id integer primary key, v text)" "insert into t values (1, 'a'), (2, 'b')" "select count(*) as rows_in_it from t" >> others.txt
  sqlite3 oc.db "pragma integrity_check" "pragma quick_check" >> others.txt
  sqlite3 oc.db "select count(*) as functions_in_the_library from pragma_function_list" >> others.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  mysql learner -e "drop procedure mloop"
  mysql learner -N -e "select count(*) as routines_left from information_schema.routines where routine_schema = 'learner'" >> others.txt
  /bin/rm -rf /home/learner/lab/oc-t3/pgd /home/learner/lab/oc-t3/oc.db
  ps -eo args | grep "[p]ostgres -D /home/learner" | wc -l >> others.txt
  pgrep -c -x postgres >> others.txt
  sudo make uninstall > /dev/null 2>&1
checks:
  - name: "the suite"
    run: cd /home/learner/lab/oc-t3 && test -s suite.txt && cat suite.txt
    expect: |
      9
      -- a test for this module: statements, and what they are supposed to print
      create function obc_cached(int) returns int as 'obc' language c strict;
      create function obc_fresh(int) returns int as 'obc' language c strict;
      -- twice twenty one
      select obc_fresh(21) as twice;
       twice 
      -------
          42
      (1 row)

      -- the same two functions over three rows, which is where a cache shows
      select a, obc_cached(a) as cached, obc_fresh(a) as fresh from (values (1), (2), (3)) t(a);
       a | cached | fresh 
      ---+--------+-------
       1 |      2 |     2
       2 |      4 |     4
       3 |      6 |     6
      (3 rows)

      -- a null argument, which strict handles for us
      select obc_cached(null) is null as null_in_null_out;
       null_in_null_out 
      ------------------
       t
      (1 row)

      1:MODULES = obc
      2:REGRESS = obc
      exit status 2
      not ok 1     - obc                                         <ms>
      1..1
      # 1 of 1 tests failed.
      diff -U3 /home/learner/lab/oc-t3/expected/obc.out /home/learner/lab/oc-t3/results/obc.out
      @@ -13,8 +13,8 @@
        a | cached | fresh 
       ---+--------+-------
        1 |      2 |     2
      - 2 |      4 |     4
      - 3 |      6 |     6
      + 2 |      2 |     4
      + 3 |      2 |     6
       (3 rows)

       -- a null argument, which strict handles for us
  - name: "the fix"
    run: cd /home/learner/lab/oc-t3 && test -s fixed.txt && cat fixed.txt
    expect: |
      /* per call state, cached on the first row and wrong on every later one */
      Datum
      obc_cached(PG_FUNCTION_ARGS)
      {
      	int			n = PG_GETARG_INT32(0);
      	int		   *cache = (int *) fcinfo->flinfo->fn_extra;

      	if (cache == NULL)
      	{
      		cache = (int *) MemoryContextAlloc(fcinfo->flinfo->fn_mcxt,
      										   sizeof(int));
      		*cache = n * 2;
      		fcinfo->flinfo->fn_extra = cache;
      	}

      	PG_RETURN_INT32(*cache);
      }
      /* per call state, cached on the first row and wrong on every later one */
      Datum
      obc_cached(PG_FUNCTION_ARGS)
      {
      	int			n = PG_GETARG_INT32(0);
      	int		   *cache = (int *) fcinfo->flinfo->fn_extra;

      	if (cache == NULL)
      	{
      		cache = (int *) MemoryContextAlloc(fcinfo->flinfo->fn_mcxt,
      										   sizeof(int));
      		fcinfo->flinfo->fn_extra = cache;
      	}

      	*cache = n * 2;
      	PG_RETURN_INT32(*cache);
      }
      2
      exit status 0
      ok 1         - obc                                         <ms>
      1..1
      # All 1 tests passed.
      obc.out
      ls: cannot access 'regression.diffs': No such file or directory
  - name: "what else to run"
    run: cd /home/learner/lab/oc-t3 && test -s after.txt && cat after.txt
    expect: |
      2
       a | cached | fresh 
      ---+--------+-------
       1 |      2 |     2
       2 |      4 |     4
       3 |      6 |     6
      (3 rows)

       null_in_null_out | and_for_the_other 
      ------------------+-------------------
       t                | t
      (1 row)

      BEGIN
       before_an_error 
      -----------------
                     2
      (1 row)

      ERROR:  division by zero
      ROLLBACK
       after_the_rollback 
      --------------------
                        4
      (1 row)

       reloaded 
      ----------
       t
      (1 row)

       after_a_reload 
      ----------------
                    6
      (1 row)

      1 ERROR:  division by zero
      0
  - name: "the other engines"
    run: cd /home/learner/lab/oc-t3 && test -s others.txt && cat others.txt
    expect: |
      ls: cannot access '/usr/include/mysql.h': No such file or directory
      ERROR 1126 (HY000) at line 1: Can't open shared library 'obc.so' (errno: 11 /usr/lib/mysql/plugin/obc.so: cannot open shared object file: No such file or directory)
      mloop	PROCEDURE
      ERROR 1317 (70100) at line 1: Query execution was interrupted
      slept
      1
      ls: cannot access '/usr/include/sqlite3ext.h': No such file or directory
      2
      ok
      ok
      211
      0
      0
      9
```
