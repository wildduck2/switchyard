---
id: calling-out-of-the-database
title: Calling out of the database
summary: A function that makes a network call, measured against a local server, with the six separate problems it has and the one pattern that replaces it.
minutes: 50
objectives:
  - Say why no trusted language can open a socket, and which languages can
  - Watch a call that happened survive the rollback of the transaction that made it
  - Count how many times a function in a query actually reaches the outside world
  - See what a blocked call does to a transaction and to a cancel
  - Replace the call with a queue table, a notification and a worker
  - Say what the other two engines do with the same problem
---

Every lesson in this module so far has been about what a language can do inside the database. This one is about one thing people do with those languages that they should almost never do, which is reach out of the database while a transaction is open. The usual version is a trigger that posts to a web service when a row changes, and it is the single most common way a working system with a procedural language in it turns into a system nobody can keep running.

The case against it is not one objection but six, and each one of them can be measured rather than asserted. That is what this lesson does. The thing being called is a nine line server on the loopback address, so nothing leaves the machine, and the measurement is a count of lines in the file it writes.

What replaces the call is one pattern, which is to write down what should happen inside the transaction and let something outside the transaction do it. That pattern has a name in several forms, and all of them come down to a table, a notification and a worker. The last third of the lesson builds it.

The lab is the course database with one table of three rows, a queue table, every function body written into a file first so it can be read before it is created, and the little server, beside the course MySQL and a SQLite file at the end.

## Something to call

Here is the whole of the far end. It answers every request with the two letters ok, it sleeps for three seconds if the path begins with one particular word, and it appends one line to a file for each request it serves.

```console runnable
$ cat srv.py
import http.server
import socketserver
import sys
import time


class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path.startswith("/slow"):
            time.sleep(3)
        body = b"ok"
        self.send_response(200)
        self.send_header("Content-Type", "text/plain")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)
        with open(sys.argv[2], "a") as f:
            f.write("one request for " + self.path + "\n")

    def log_message(self, *a):
        pass


socketserver.TCPServer.allow_reuse_address = True
with socketserver.TCPServer(("127.0.0.1", int(sys.argv[1])), H) as s:
    s.serve_forever()
```

```console runnable
$ python3 srv.py 9099 /home/learner/disc/co2/requests.log > /dev/null 2>&1 & P1=$! ; for P2 in 1 2 3 4 5 6 7 8 9 10; do curl -s -o /dev/null http://127.0.0.1:9099/ping && break; sleep 0.3; done ; echo "the server is listening"
the server is listening
```

```console runnable
$ curl -s http://127.0.0.1:9099/hello; echo ""
ok
```

```console runnable
$ grep -c "/hello" requests.log
1
```

Nothing in this lesson leaves the machine. The count of lines in that file is the measurement everything else in the lesson rests on, because it is the only honest answer to the question of how many times the outside world was touched.

## None of the trusted languages can do it

The first lesson of this module was about the trusted flag, and this is the clearest thing it buys. With both trusted languages installed, here are three ways of trying to open a socket.

```console runnable
$ psql -w -q -d learner -c "create extension plperl" -c "create extension pltcl" > /dev/null 2>&1 ; echo "both trusted languages are installed"
both trusted languages are installed
```

```console runnable
$ cat tsock.sql psock.sql pmod.sql
create function co_tsock() returns text language pltcl as $x$
  set s [socket 127.0.0.1 9099]
  return ok
$x$;
create function co_psock() returns text language plperl as $x$
  socket(my $s, 2, 1, 6) or return "no socket";
  return "ok";
$x$;
create function co_pmod() returns text language plperl as $x$
  use IO::Socket::INET;
  return "ok";
$x$;
```

```console runnable
$ psql -w -d learner -c "$(cat tsock.sql)"
CREATE FUNCTION
```

```console runnable
$ psql -w -d learner -tAc "select co_tsock()" 2>&1 | sed -n '1,3p'
ERROR:  invalid command name "socket"
CONTEXT:  while executing
"socket 127.0.0.1 9099"
```

Tcl's socket command does not exist in a trusted interpreter at all, so the function is created and the first call says the command name is invalid.

```console runnable
$ psql -w -d learner -c "$(cat psock.sql)" 2>&1 | sed -n '1,2p'
ERROR:  'socket' trapped by operation mask at line 2.
CONTEXT:  compilation of PL/Perl function "co_psock"
```

```console runnable
$ psql -w -d learner -c "$(cat pmod.sql)" 2>&1 | sed -n '1,3p'
ERROR:  Unable to load IO/Socket/INET.pm into plperl at line 2.
BEGIN failed--compilation aborted at line 2.
CONTEXT:  compilation of PL/Perl function "co_pmod"
```

Perl has two routes and both are closed before the function exists. The raw socket call is in the operation mask, and the module that everybody would actually use cannot be loaded into the restricted interpreter. Both refusals arrive during compilation, so neither function can be created.

```console runnable
$ psql -w -q -d learner -c "drop extension plperl cascade" -c "drop extension pltcl cascade" > /dev/null 2>&1 ; echo "and both are removed again"
and both are removed again
```

So a function that calls out needs an untrusted language, which means a superuser decided to install one, which means the decision in this lesson was already made by somebody before the first line of the function was written.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select name, comment from pg_available_extensions where name in ('plperlu', 'pltclu', 'plpython3u') order by name"
plperlu|PL/PerlU untrusted procedural language
plpython3u|PL/Python3U untrusted procedural language
pltclu|PL/TclU untrusted procedural language
```

Those are the three on this machine, and the one with no trusted sibling is the one the lesson before this one used.

## The call itself

```console runnable
$ psql -w -d learner -c "create extension plpython3u"
CREATE EXTENSION
```

```console runnable
$ cat f1.sql
create function co_fetch(path text) returns text language plpython3u as $x$
  import urllib.request
  with urllib.request.urlopen("http://127.0.0.1:9099" + path) as r:
    return "status %d body %s" % (r.status, r.read().decode())
$x$;
```

```console runnable
$ psql -w -d learner -c "$(cat f1.sql)"
CREATE FUNCTION
```

```console runnable
$ psql -w -d learner -tAc "select co_fetch('/one')"
status 200 body ok
```

```console runnable
$ grep -c "/one" requests.log
1
```

Four lines of Python, one request, and it works. Everything from here to the end of the lesson is about what else just happened.

## It cannot be undone

```console runnable
$ psql -w -d learner -c "begin" -c "select co_fetch('/rolled-back')" -c "rollback"
BEGIN
      co_fetch      
--------------------
 status 200 body ok
(1 row)

ROLLBACK
```

```console runnable
$ grep "/rolled-back" requests.log
one request for /rolled-back
```

The transaction rolled back. The request did not. Nothing the server does can take back a request that has already been answered, and nothing in the function or the statement or the transaction gives it any way to try.

That is the whole of the first objection, and it is not a corner case. It is what happens every time the transaction that made the call fails for any reason, including a serialization failure, a deadlock, a constraint violation three statements later, or a client that disconnected. The module on [[transactions]] spent a lot of effort on the guarantee that work either all happens or none of it does, and a call out of the database is work the guarantee does not cover.

## The shape it usually takes

Nobody writes the call in a bare select. They write it in a trigger, because a trigger is the natural place to put something that should happen when a row changes.

```console runnable
$ cat h1.sql
create function co_hook() returns trigger language plpgsql as $x$
begin
  perform co_fetch('/hook-' || new.id);
  return new;
end
$x$;
```

```console runnable
$ psql -w -d learner -c "$(cat h1.sql)" -c "create trigger co_tr1 after insert on co_t1 for each row execute function co_hook()"
CREATE FUNCTION
CREATE TRIGGER
```

```console runnable
$ psql -w -d learner -c "begin" -c "insert into co_t1 values (4, 'four')" -c "rollback"
BEGIN
INSERT 0 1
ROLLBACK
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select count(*) as rows_in_the_table from co_t1"
3
```

```console runnable
$ grep "/hook-4" requests.log
one request for /hook-4
```

The row is not in the table. The request is in the log. Somebody was told about a row that does not exist, which is worse than not being told about a row that does, because there is no way to notice it happened.

```console runnable
$ psql -w -q -d learner -c "drop trigger co_tr1 on co_t1" > /dev/null ; echo "the trigger is dropped"
the trigger is dropped
```

## Once for every row

```console runnable
$ psql -w -d learner -tAc "select co_fetch('/row') from co_t1"
status 200 body ok
status 200 body ok
status 200 body ok
```

```console runnable
$ grep -c "/row" requests.log
3
```

Three rows, three requests. A statement that touches a thousand rows makes a thousand requests, and a row trigger makes them one at a time, in a row by row loop, while the transaction is open.

```console runnable
$ psql -w -d learner -tAc "select count(*) as calls from (select co_fetch('/never') from co_t1 where false) as s"
0
```

```console runnable
$ grep -c "/never" requests.log
0
```

And a statement that touches no rows makes no requests, which sounds obvious and matters because it means the number of calls is a property of the plan rather than of anything written down.

```console runnable
$ psql -w -q -d learner -c "set track_functions = 'pl'" -c "select co_fetch('/tracked') from co_t1" > /dev/null ; echo "three more calls, this time with function statistics switched on"
three more calls, this time with function statistics switched on
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select funcname, calls from pg_stat_user_functions where schemaname = 'public' and funcname = 'co_fetch'"
co_fetch|3
```

With function statistics switched on, the server's own counter agrees with the request log, which is the one way to find out after the fact how often a function in production is actually being called. The module on [[monitoring]] has the rest of that view.

## And the volatility label decides how many times

```console runnable
$ cat f2.sql
create function co_fetchi(path text) returns text language plpython3u immutable as $x$
  import urllib.request
  with urllib.request.urlopen("http://127.0.0.1:9099" + path) as r:
    return "status %d" % r.status
$x$;
```

```console runnable
$ psql -w -d learner -c "$(cat f2.sql)"
CREATE FUNCTION
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select proname, provolatile, proparallel from pg_proc where proname in ('co_fetch', 'co_fetchi') and pronamespace = 'public'::regnamespace order by proname"
co_fetch|v|u
co_fetchi|i|u
```

The only difference between those two functions is one word in the declaration. The catalogue shows it as one letter, and both are parallel unsafe, which is the server's default for a function it knows nothing about.

```console runnable
$ psql -w -d learner -tAc "select co_fetchi('/imm') from co_t1"
status 200
status 200
status 200
```

```console runnable
$ grep -c "/imm" requests.log
1
```

Three rows and one request. The server was told the function always returns the same answer for the same argument, so it evaluated it once and used the value three times. That is a correct optimisation of an incorrect declaration, and the number of times the outside world is touched is now a planner decision. Mislabelling volatility is a mistake in any function, and in a function that calls out it is a mistake whose consequences are somewhere else entirely.

## A read only transaction does not stop it

```console runnable
$ psql -w -d learner -c "begin read only" -c "select co_fetch('/readonly')" -c "insert into co_t1 values (99, 'ninety nine')" -c "commit" 2>&1
BEGIN
      co_fetch      
--------------------
 status 200 body ok
(1 row)

ERROR:  cannot execute INSERT in a read-only transaction
ROLLBACK
```

```console runnable
$ grep -c "/readonly" requests.log
1
```

The server refused the insert and ran the call. A read only transaction is a promise about the database, not about the world, so it is no protection at all against a function with a socket in it. The same is true on a standby, where the function will happily call out while the server refuses every write.

## It holds the transaction open

```console runnable
$ psql -w -q -d learner -c "begin" -c "insert into co_t1 values (9, 'nine')" -c "select co_fetch('/slow')" -c "commit" > /dev/null 2>&1 & P3=$! ; echo "a session is in the middle of the call"
a session is in the middle of the call
```

```console runnable
$ for P4 in 1 2 3 4 5 6 7 8 9 10; do [ "$(psql -w -d learner -tAc "select count(*) from pg_stat_activity where backend_xid is not null and pid <> pg_backend_pid()")" = "1" ] && break; sleep 0.2; done ; psql -w -d learner -tA -F '|' -c "select count(*) as backends_holding_an_xid from pg_stat_activity where backend_xid is not null and pid <> pg_backend_pid()"
1
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select state, coalesce(wait_event_type, 'none') as waiting_on, query like '%co_fetch%' as it_is_the_call from pg_stat_activity where backend_xid is not null and pid <> pg_backend_pid()"
active|none|t
```

```console runnable
$ wait $P3 ; psql -w -d learner -tAc "select count(*) from co_t1"
4
```

While the call is in flight there is a backend with an open transaction id, which means the rows it has written are locked, its snapshot is held, and vacuum cannot clean up anything newer than it anywhere in the cluster. The state column says active, and the column that would normally say what the backend is waiting for says nothing at all, because the server has no idea: a backend blocked in a socket read inside a function body is, as far as the server is concerned, busy computing.

So a far end that takes two seconds to answer is a two second transaction, a far end that takes thirty is a thirty second transaction, and a far end that never answers is a transaction that never ends. The module on [[mvcc-and-vacuum]] explains what a long open transaction costs the rest of the database, and the module on [[locking]] what it costs anybody wanting the same rows.

## And it cannot be cancelled

```console runnable
$ PGOPTIONS='-c statement_timeout=1s' psql -w -q -d learner -c "\timing on" -c "select pg_sleep(4)" 2>&1 | awk '/^Time:/ {print ($2 < 3000) ? "and it stopped in under three seconds" : "and it ran for longer than three seconds"; next} {print}'
ERROR:  canceling statement due to statement timeout
and it stopped in under three seconds
```

The server's own sleep is interruptible, so the statement timeout stopped it in about a second. Now the same wait inside a function body.

```console runnable
$ cat f4.sql
create function co_pysleep(n int) returns int language plpython3u as $x$
  import time
  time.sleep(n)
  return n
$x$;
```

```console runnable
$ psql -w -d learner -c "$(cat f4.sql)"
CREATE FUNCTION
```

```console runnable
$ PGOPTIONS='-c statement_timeout=1s' psql -w -q -d learner -c "\timing on" -c "select co_pysleep(4)" 2>&1 | awk '/^Time:/ {print ($2 < 3000) ? "and it stopped in under three seconds" : "and it ran for longer than three seconds"; next} {print}'
ERROR:  canceling statement due to statement timeout
and it ran for longer than three seconds
```

The same error, four seconds later. The timeout fired on time and the server noticed it on time, and then had to wait, because a cancel is a flag the backend checks between operations and nothing in the body checks it. The error message is identical, so a log full of timeout errors says nothing about whether the timeouts were doing any good.

That is the objection that turns a slow far end into an incident. The statement timeout, the lock timeout, the client pressing control C and the administrator terminating the backend all end up in the same place: the backend finishes the call first.

## When the far end is not there

```console runnable
$ cat f3.sql
create function co_down() returns text language plpython3u as $x$
  import urllib.request
  with urllib.request.urlopen("http://127.0.0.1:9098/down") as r:
    return "status %d" % r.status
$x$;
```

```console runnable
$ psql -w -d learner -c "$(cat f3.sql)"
CREATE FUNCTION
```

```console runnable
$ psql -w -d learner -tAc "select co_down()" 2>&1 | grep -v "^  "
ERROR:  urllib.error.URLError: <urlopen error [Errno 111] Connection refused>
CONTEXT:  Traceback (most recent call last):
PL/Python function "co_down"
```

The error is Python's, wrapped in the server's error with the traceback the lesson on the Python language described, and the error number in the middle of it is the operating system saying nothing was listening.

```console runnable
$ psql -w -d learner -c "begin" -c "insert into co_t1 values (5, 'five')" -c "select co_down()" -c "select count(*) from co_t1" -c "commit" 2>&1 | grep -v "^  "
BEGIN
INSERT 0 1
ERROR:  urllib.error.URLError: <urlopen error [Errno 111] Connection refused>
CONTEXT:  Traceback (most recent call last):
PL/Python function "co_down"
ERROR:  current transaction is aborted, commands ignored until end of transaction block
ROLLBACK
```

```console runnable
$ psql -w -d learner -tAc "select count(*) from co_t1"
4
```

The insert before the call is gone with the rest of the transaction, which is the one thing in this lesson that works the way it should. The cost is that the far end being down is now a database error on a write path, so a service the database did not need in order to store a row has become a service it cannot store a row without.

## The settings that would have bounded it

```console runnable
$ psql -w -d learner -tA -F '|' -c "select name, setting, unit from pg_settings where name in ('statement_timeout', 'lock_timeout', 'idle_in_transaction_session_timeout', 'transaction_timeout') order by name"
idle_in_transaction_session_timeout|0|ms
lock_timeout|0|ms
statement_timeout|0|ms
transaction_timeout|0|ms
```

All four are zero in a stock server, which means no bound at all. Setting the first two is worth doing for other reasons, and the previous two sections are the reason they will not save a call out of the database: the first does not interrupt the call, the second is about waiting for locks rather than for sockets, the third only fires between statements, and the fourth, which is new in recent versions, is the only one that would eventually stop a transaction that is doing exactly what this one is doing. The module on [[configuration]] has all four in their proper place.

## What to do instead

The replacement is to write the intention down inside the transaction and let something else carry it out afterwards. The table it goes in is the whole of the design.

```console runnable
$ psql -w -d learner -c "\d co_outbox"
                        Table "public.co_outbox"
 Column |  Type   | Collation | Nullable |           Default            
--------+---------+-----------+----------+------------------------------
 id     | integer |           | not null | generated always as identity
 path   | text    |           |          | 
 state  | text    |           |          | 'new'::text
```

```console runnable
$ cat h2.sql
create function co_queue() returns trigger language plpgsql as $x$
begin
  insert into co_outbox (path) values ('/queued-' || new.id);
  perform pg_notify('co_ch', 'row ' || new.id);
  return new;
end
$x$;
```

```console runnable
$ psql -w -d learner -c "$(cat h2.sql)" -c "create trigger co_tr2 after insert on co_t1 for each row execute function co_queue()"
CREATE FUNCTION
CREATE TRIGGER
```

One insert into an ordinary table, and one notification, and nothing that touches the network. Now the same rolled back transaction as before.

```console runnable
$ psql -w -d learner -c "begin" -c "insert into co_t1 values (6, 'six')" -c "rollback"
BEGIN
INSERT 0 1
ROLLBACK
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select (select count(*) from co_t1) as rows_in_the_table, (select count(*) from co_outbox) as rows_in_the_outbox"
4|0
```

Nothing in the table and nothing in the queue. The intention was rolled back with the work that caused it, which is the behaviour the direct call could not have.

```console runnable
$ psql -w -d learner -c "insert into co_t1 values (7, 'seven')"
INSERT 0 1
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select path, state from co_outbox order by id"
/queued-7|new
```

```console runnable
$ grep -c "/queued-7" requests.log
0
```

A row in the queue, and no request. The call has not happened yet, and whether it happens is now somebody else's problem rather than the transaction's.

## The wake up

A worker could poll the queue, and for a queue with anything in it most of the time that is fine. What makes polling unnecessary is that the server already has a way to tell a listening session something happened, and it is transactional in exactly the way the call was not.

```console runnable
$ psql -w -d learner -c "listen co_ch" -c "begin" -c "insert into co_t1 values (8, 'eight')" -c "rollback" -c "select 1 as after_the_rollback" 2>&1 | sed -E 's/process with PID [0-9]+/process with PID <pid>/'
LISTEN
BEGIN
INSERT 0 1
ROLLBACK
 after_the_rollback 
--------------------
                  1
(1 row)
```

```console runnable
$ psql -w -d learner -c "listen co_ch" -c "insert into co_t1 values (10, 'ten')" -c "select 1 as after_the_commit" 2>&1 | sed -E 's/process with PID [0-9]+/process with PID <pid>/'
LISTEN
INSERT 0 1
Asynchronous notification "co_ch" with payload "row 10" received from server process with PID <pid>.
 after_the_commit 
------------------
                1
(1 row)
```

The rolled back transaction told nobody. The committed one delivered the payload to the session that was listening, after the commit and not before. So a worker that listens is woken by work that really exists, and never by work that was undone.

What this does not do is deliver to a worker that was not connected at the time, which is why the queue table is the record and the notification is only the doorbell.

## The worker

```console runnable
$ psql -w -d learner -tA -F '|' -c "select id, path, state from co_outbox order by id"
2|/queued-7|new
4|/queued-10|new
```

```console runnable
$ psql -w -q -d learner -tAc "update co_outbox set state = 'claimed' where id = (select id from co_outbox where state = 'new' order by id for update skip locked limit 1) returning path" | tee claimed.txt
/queued-7
```

One statement claims one row. The clause that makes this safe for more than one worker is the one that skips rows another transaction has locked, which the module on [[locking]] introduced: two workers running this statement at the same time take different rows rather than queueing behind each other.

```console runnable
$ curl -s -o /dev/null -w '%{http_code}\n' "http://127.0.0.1:9099$(cat claimed.txt)"
200
```

```console runnable
$ psql -w -q -d learner -c "update co_outbox set state = 'done' where state = 'claimed'" > /dev/null ; psql -w -d learner -tA -F '|' -c "select path, state from co_outbox order by id"
/queued-7|done
/queued-10|new
```

```console runnable
$ grep -c "/queued" requests.log
1
```

Claimed, called, marked done, with the request in the log. The claim and the marking are tiny transactions that touch one row, and the call sits between them with no transaction open at all. Everything the first half of this lesson measured is gone: a rollback cannot lose a call that has not happened yet, a slow far end holds nothing, a cancel works, and a far end that is down leaves a row in the queue to try again rather than an error on somebody's insert.

What the pattern costs is honest bookkeeping. The state column has to distinguish a row nobody has claimed from a row somebody claimed and died holding, which is a timestamp and a sweep. And the call can happen twice, because the worker can die between the call and the marking, so the far end has to be prepared to see the same thing twice.

## The middle ground

If the call really must happen inside the transaction, the one thing worth doing is to make it happen once for the statement rather than once per row. A statement level trigger with a transition table is how.

```console runnable
$ cat h3.sql
create function co_batch() returns trigger language plpgsql as $x$
declare
  n int;
begin
  select count(*) into n from new_rows;
  perform co_fetch('/batch-of-' || n);
  return null;
end
$x$;
```

```console runnable
$ psql -w -q -d learner -c "drop trigger co_tr2 on co_t1" > /dev/null ; psql -w -d learner -c "$(cat h3.sql)" -c "create trigger co_tr3 after insert on co_t1 referencing new table as new_rows for each statement execute function co_batch()"
CREATE FUNCTION
CREATE TRIGGER
```

```console runnable
$ psql -w -d learner -c "insert into co_t1 values (11, 'eleven'), (12, 'twelve'), (13, 'thirteen')"
INSERT 0 3
```

```console runnable
$ grep "/batch-of" requests.log
one request for /batch-of-3
```

Three rows in one statement and one request. Everything else in this lesson still applies, including the rollback and the cancel, but the far end is now hit once per statement instead of once per row, and the body sees the rows as a relation it can read rather than one row at a time. The module on [[triggers]] has the transition tables themselves.

## Reading from somewhere else is a call out too

A call out of the database does not have to be a web service, and the supplied modules include two for talking to another PostgreSQL server.

```console runnable
$ psql -w -d learner -c "create extension dblink"
CREATE EXTENSION
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select * from dblink('dbname=learner', 'select current_database(), count(*) from co_t1') as t(db text, n bigint)"
learner|9
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select (select p from dblink('dbname=learner', 'select pg_backend_pid()') as t(p int)) <> pg_backend_pid() as it_was_another_backend"
t
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select name, comment from pg_available_extensions where name in ('dblink', 'postgres_fdw') order by name"
dblink|connect to other PostgreSQL databases from within a database
postgres_fdw|foreign-data wrapper for remote PostgreSQL servers
```

That query opened a connection to a server, ran a statement on it and read the result, and the pid proves it really was another backend. Everything in the first half of this lesson applies to it unchanged: it cannot be rolled back on the far side unless the far side is in the same two phase commit, it holds the local transaction open while it waits, and it cannot be cancelled while it is blocked. The module on [[the-supplied-modules]] covers both of them properly, and the only thing to carry from here is that a foreign table that looks like a table in a query is a network call in the plan.

## The same question in MySQL

MySQL has no procedural language other than its own, so the direct call is not available to begin with, and what it has instead is the same queue table.

```console runnable
$ mysql learner -e "drop table if exists co_outbox; create table co_outbox (id int auto_increment primary key, path text, state varchar(10) default 'new') engine = innodb; start transaction; insert into co_outbox (path) values ('/rolled-back'); rollback; select count(*) as n from co_outbox"
n
0
```

```console runnable
$ mysql learner -e "insert into co_outbox (path) values ('/kept'); select path, state from co_outbox"
path	state
/kept	new
```

Its storage engine is transactional, so the queue row is rolled back with the work exactly as in PostgreSQL, and the pattern transfers without a change.

```console runnable
$ mysql learner -e "notify co_ch" 2>&1 | sed -n '1p'
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'notify co_ch' at line 1
```

```console runnable
$ mysql learner -e "select count(*) as loadable_functions from mysql.func"
loadable_functions
0
```

What it does not have is a notification mechanism, so a worker there polls. And its own route to the outside world is a loadable function written in C, with an empty register in a stock server, which the module on [[other-engines]] sets beside the rest.

```console runnable
$ mysql learner -e "drop table co_outbox; select count(*) as tables_left from information_schema.tables where table_schema = 'learner' and table_name = 'co_outbox'"
tables_left
0
```

## And in SQLite

```console runnable
$ sqlite3 co.db "select http_get('http://127.0.0.1:9099/x')" 2>&1 | sed -n '1,2p'
Error: in prepare, no such function: http_get
  select http_get('http://127.0.0.1:9099/x')
```

SQLite has no network functions and no way to add one from SQL, and it does not need one, because the engine is a library inside an application that can already make its own calls.

```console runnable
$ sqlite3 -table co.db "create table co_outbox (id integer primary key, path text, state text default 'new'); begin; insert into co_outbox (path) values ('/rolled-back'); rollback; select count(*) as n from co_outbox"
+---+
| n |
+---+
| 0 |
+---+
```

The queue table works there too, for the same reason it works everywhere: it is a table.

## Clearing up

```console runnable
$ kill $P1 ; echo "the server is stopped"
the server is stopped
```

```console runnable
$ psql -w -q -d learner -c "drop trigger co_tr3 on co_t1" -c "drop extension plpython3u cascade" -c "drop extension dblink cascade" -c "drop function co_queue()" -c "drop function co_batch()" -c "drop function co_hook()" -c "drop table co_t1, co_outbox" > /dev/null 2>&1 ; echo "and the lab is removed"
and the lab is removed
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select count(*) as languages, (select count(*) from pg_proc where proname like 'co#_%' escape '#' and pronamespace = 'public'::regnamespace) as lab_functions, (select count(*) from pg_class where relname like 'co#_%' escape '#') as lab_relations from pg_language"
4|0|0
```

## What to remember

A function that makes a network call needs an untrusted language, so installing one is the decision that makes this possible. No trusted language can open a socket: Tcl has no socket command at all, and both of Perl's routes are refused during compilation.

The call cannot be undone. A transaction that rolls back after the call has been answered has no way to take it back, so a trigger that posts on insert will post about rows that were never inserted.

The call happens once per row, so a statement touching a thousand rows makes a thousand requests, and a statement touching none makes none. How many times it happens is a planner decision, and mislabelling the function as immutable makes the planner call it once and reuse the answer.

A read only transaction and a standby refuse writes and do not stop the call at all.

While the call is in flight the transaction is open, its rows are locked, its snapshot is held, and the server reports the backend as active with nothing to wait for, because it cannot see inside the body.

The call cannot be cancelled. A statement timeout, a lock timeout, a control C and a terminate all wait for the call to finish first, and the timeout error then looks exactly like one that worked.

When the far end is down the error is the language's, wrapped in the server's, on a write path, which turns a service the database did not need into one it cannot write without.

The replacement is to write the intention into a table inside the transaction, send a notification, and let a worker outside the transaction make the call. The queue row is rolled back with the work, the notification is delivered only on commit, and the worker claims a row with a statement that skips rows other workers hold.

The cost of the pattern is that the call can happen twice and a claimed row can be abandoned, so the far end has to tolerate a repeat and the queue needs a sweep.

If the call must be inside the transaction, a statement level trigger with a transition table makes it happen once per statement instead of once per row.

Reading from another server through one of the supplied modules is also a call out of the database, with the same three problems, and a foreign table in a query is a network call in the plan.

MySQL cannot make the direct call at all and uses the same queue table, with polling instead of notification. SQLite has no network function and no way to add one from SQL, because the application holding the library makes its own calls.

```quiz
id: co-q1
question: Why can a function in a trusted language not make a network call?
options:
  - text: Because the socket calls are not reachable from the restricted interpreter, which is what trusted means
    correct: true
    explain: Tcl's socket command does not exist in a trusted interpreter at all, so the error is that the command name is invalid. Perl has the call and the operation mask refuses it during compilation, and the module everybody would use cannot be loaded into the restricted interpreter either. Both Perl refusals arrive before the function exists.
  - text: Because the server blocks outgoing connections from backend processes
    why: The server blocks nothing. An untrusted language in the same backend makes the call without any difficulty.
  - text: Because a trusted language cannot be used inside a transaction
    why: Trusted languages run inside transactions all the time. What they cannot do is reach outside the database.
  - text: Because the call would need a privilege that has to be granted first
    why: There is no privilege for it. The restriction is in the interpreter, and the only way round it is an untrusted language installed by a superuser.
```

```quiz
id: co-q2
question: A trigger calls a web service on insert. The transaction then rolls back. What is the state of the world?
options:
  - text: The row is gone and the request still happened
    correct: true
    explain: Nothing the server does can take back a request that has already been answered. The far end was told about a row that does not exist, and there is nothing in the function or the statement or the transaction that could have prevented it or that records that it happened.
  - text: Both the row and the request are undone, since the call was part of the transaction
    why: The transaction covers the database and nothing else. The request left the machine and was answered before the rollback.
  - text: The row is gone and the call is retried after the rollback
    why: There is no retry anywhere. The call happened once, during the transaction, and that is the end of it.
  - text: The rollback fails, because the transaction has an effect that cannot be undone
    why: The rollback succeeds normally. The server does not know the function did anything outside the database.
```

```quiz
id: co-q3
question: A row trigger makes one request per row. What decides how many requests a statement makes?
options:
  - text: The plan, since the function is evaluated for the rows the executor actually produces
    correct: true
    explain: Three rows give three requests and a statement whose filter matches nothing gives none, because the function is called where the executor evaluates it. Nothing written in the trigger or the statement states the number, which is why the only honest count comes from the far end or from the server's own function statistics.
  - text: The trigger definition, which says once per row
    why: It says the trigger fires once per row, which is not the same as the number of rows a statement will produce. A statement matching no rows fires it no times.
  - text: The transaction, since each transaction makes one call
    why: A transaction can make as many calls as it has rows. There is nothing per transaction about it.
  - text: The far end, which can refuse repeats
    why: The far end sees whatever arrives. The count is decided before anything is sent.
```

```quiz
id: co-q4
question: The same calling function is declared immutable instead of volatile, and selected over three rows. How many requests are made?
options:
  - text: One, because the server evaluated it once and reused the answer
    correct: true
    explain: The declaration told the planner the function always returns the same answer for the same argument, so folding the call is a correct optimisation of an incorrect declaration. The number of times the outside world is touched became a planner decision, which is a mislabelling whose consequences are somewhere else entirely.
  - text: Three, because the label only affects indexes and generated columns
    why: It affects when the planner may evaluate a call. With the immutable label the three rows produce one request.
  - text: None, because an immutable function may not have side effects
    why: The server does not check for side effects and could not. It simply trusts the label.
  - text: Three, with the extra two served from a result cache
    why: There is no result cache involved. The call was evaluated once and the value was used for every row.
```

```quiz
id: co-q5
question: What does a read only transaction do to a function that makes a network call?
options:
  - text: Nothing, since a read only transaction is a promise about the database and not about the world
    correct: true
    explain: The same transaction refuses an insert with an error and runs the call without complaint. The same is true on a standby, which will refuse every write and let the function reach the far end exactly as before.
  - text: It refuses the call, because the call is a write
    why: The server has no idea the function writes anything. It sees a function returning text.
  - text: It allows the call but rolls it back at the end
    why: There is nothing to roll back outside the database, in a read only transaction or any other kind.
  - text: It allows the call only on the primary and not on a standby
    why: A standby makes the call just as readily. Nothing about the restriction looks at what the function does.
```

```quiz
id: co-q6
question: While a call is waiting for the far end, what does the server report about that backend, and what is it holding?
options:
  - text: Active with nothing to wait for, holding an open transaction id, its locks and its snapshot
    correct: true
    explain: A backend blocked in a socket read inside a function body is, as far as the server can tell, busy computing, so the column that would name what it is waiting for says nothing. Meanwhile the rows it has written stay locked and its snapshot holds back cleanup everywhere in the cluster for as long as the far end takes to answer.
  - text: Idle in transaction, holding its locks until the call returns
    why: Idle in transaction means the server is waiting for the client. Here the backend is running a statement.
  - text: Active and waiting on a client read event, with the wait visible in the activity view
    why: The server records the waits it knows about. It has no idea about a socket opened inside a function body, so the wait column is empty.
  - text: Active, with no transaction id until the call returns and the row is written
    why: The row was written before the call, so the transaction id already exists and is held for the whole wait.
```

```quiz
id: co-q7
question: A statement timeout of one second is set and a function body sleeps for four. What happens?
options:
  - text: The same timeout error arrives, four seconds later
    correct: true
    explain: A cancel is a flag the backend checks between operations, and nothing inside the body checks it, so the server notices the timeout on time and then has to wait for the call to finish. The error text is identical to the one from an interruptible wait, which is why a log full of timeout errors says nothing about whether the timeouts did any good.
  - text: The statement is cancelled after one second, as it would be for the server's own sleep
    why: The server's own sleep is interruptible and stops in about a second. A sleep inside a function body is not, and the same test proves it.
  - text: The timeout does not fire at all, since it does not apply inside a function
    why: It fires, and the error arrives. The only thing that is late is the arrival.
  - text: The backend is killed, losing the session
    why: The session survives. The statement ends with an ordinary error once the call is over.
```

```quiz
id: co-q8
question: What does writing the intention into a queue table with a notification give that the direct call cannot?
options:
  - text: The queue row is rolled back with the work, and the notification is delivered only on commit
    correct: true
    explain: A rolled back transaction leaves nothing in the table and tells nobody, because both the insert and the notification are ordinary transactional work. The committed one leaves a row and delivers the payload to a listening session after the commit, so a worker is woken by work that really exists and never by work that was undone.
  - text: It guarantees the call happens exactly once
    why: It guarantees the call is not made for work that was undone. The worker can still die between the call and the marking, so the far end must tolerate a repeat.
  - text: It makes the call faster, since the notification carries the payload to the far end
    why: The notification wakes a worker inside the database. Nothing about it reaches the far end.
  - text: It delivers to a worker that was not connected at the time
    why: A notification only reaches sessions that are listening, which is why the table is the record and the notification is only the doorbell.
```

```quiz
id: co-q9
question: What does the queue and worker pattern cost?
options:
  - text: The call can happen twice, and a claimed row can be left behind by a worker that died
    correct: true
    explain: The worker claims a row, makes the call and marks it done in separate small transactions, so a crash between the call and the marking leaves the row claimed and the call will be made again. The far end has to tolerate a repeat, and the queue needs a timestamp and a sweep to pick up abandoned claims.
  - text: It cannot be used by more than one worker at a time
    why: The claim statement skips rows another transaction has locked, so two workers take different rows rather than queueing behind each other.
  - text: The notification can be lost, which loses the work
    why: The row stays in the table whatever happens to the notification, which is exactly why the table is the record.
  - text: It holds a transaction open for the whole call, like the direct version
    why: The call sits between two tiny transactions with none open at all, which is the main thing the pattern buys.
```

```task
id: p-co-basics
title: "A call out, and what a rollback does not undo"
folder: /home/learner/lab/co-basics
timeout: 300
setup: |
  mkdir -p /home/learner/lab/co-basics
  rm -f /home/learner/lab/co-basics/trusted.txt /home/learner/lab/co-basics/thecall.txt /home/learner/lab/co-basics/rollback.txt /home/learner/lab/co-basics/counts.txt /home/learner/lab/co-basics/requests.log /home/learner/lab/co-basics/tsock.sql /home/learner/lab/co-basics/psock.sql /home/learner/lab/co-basics/pmod.sql /home/learner/lab/co-basics/f1.sql /home/learner/lab/co-basics/h1.sql
  cat > /home/learner/lab/co-basics/srv.py <<'SRVA'
  import http.server
  import socketserver
  import sys


  class H(http.server.BaseHTTPRequestHandler):
      def do_GET(self):
          body = b"ok"
          self.send_response(200)
          self.send_header("Content-Type", "text/plain")
          self.send_header("Content-Length", str(len(body)))
          self.end_headers()
          self.wfile.write(body)
          with open(sys.argv[2], "a") as f:
              f.write("one request for " + self.path + "\n")

      def log_message(self, *a):
          pass


  socketserver.TCPServer.allow_reuse_address = True
  with socketserver.TCPServer(("127.0.0.1", int(sys.argv[1])), H) as s:
      s.serve_forever()
  SRVA
goal: |
  A small server is already in the folder. Start it, then find out which
  languages can call out at all, and what a rollback does not undo.

  1. `trusted.txt` -- the three refusals the trusted languages give, and the
     three untrusted languages waiting to be installed
  2. `thecall.txt` -- the body of a function that fetches a URL, with what the
     call returns beside what the far end logged
  3. `rollback.txt` -- the same call inside a rolled back transaction with the
     request it still made, and an insert that fires a calling trigger and is
     rolled back
  4. `counts.txt` -- three rows with one call each, a statement that matches
     nothing, the call count the server kept, and nothing left behind
hints:
  - 'Only an untrusted language can make the call, and installing one takes a superuser.'
  - 'The request log is the only honest record of what was really sent, so read it rather than trusting the statement.'
  - 'A rollback undoes the row and nothing else.'
  - 'A statement whose filter matches nothing calls the function no times at all.'
solution: |
  cd /home/learner/lab/co-basics
  rm -f trusted.txt thecall.txt rollback.txt counts.txt requests.log tsock.sql psock.sql pmod.sql f1.sql h1.sql
  psql -w -q -d learner -c "drop extension if exists plpython3u cascade" -c "drop extension if exists plperl cascade" -c "drop extension if exists pltcl cascade" -c "drop table if exists ya_t1" > /dev/null 2>&1
  python3 srv.py 9091 /home/learner/lab/co-basics/requests.log > /dev/null 2>&1 &
  P1=$!
  for P2 in 1 2 3 4 5 6 7 8 9 10; do curl -s -o /dev/null http://127.0.0.1:9091/ping && break; sleep 0.3; done
  psql -w -q -d learner -c "create extension plperl" -c "create extension pltcl" > /dev/null
  cat > tsock.sql <<'YA1'
  create function ya_tsock() returns text language pltcl as $x$
    set s [socket 127.0.0.1 9091]
    return ok
  $x$;
  YA1
  cat > psock.sql <<'YA2'
  create function ya_psock() returns text language plperl as $x$
    socket(my $s, 2, 1, 6) or return "no socket";
    return "ok";
  $x$;
  YA2
  cat > pmod.sql <<'YA3'
  create function ya_pmod() returns text language plperl as $x$
    use IO::Socket::INET;
    return "ok";
  $x$;
  YA3
  echo "a tcl body that opens a socket is created, and then called:" >> trusted.txt
  psql -w -q -d learner -c "$(cat tsock.sql)" > /dev/null
  psql -w -d learner -tAc "select ya_tsock()" 2>&1 | sed -n '1p' >> trusted.txt
  echo "a perl body that opens one is refused at creation:" >> trusted.txt
  psql -w -d learner -c "$(cat psock.sql)" 2>&1 | sed -n '1,2p' >> trusted.txt
  echo "and so is one that loads the module everybody would use:" >> trusted.txt
  psql -w -d learner -c "$(cat pmod.sql)" 2>&1 | sed -n '1,3p' >> trusted.txt
  psql -w -q -d learner -c "drop extension plperl cascade" -c "drop extension pltcl cascade" > /dev/null 2>&1
  echo "the three languages that can do it:" >> trusted.txt
  psql -w -d learner -tA -F '|' -c "select name, comment from pg_available_extensions where name in ('plperlu', 'pltclu', 'plpython3u') order by name" >> trusted.txt
  cat > f1.sql <<'YA4'
  create function ya_fetch(path text) returns text language plpython3u as $x$
    import urllib.request
    with urllib.request.urlopen("http://127.0.0.1:9091" + path) as r:
      return "status %d body %s" % (r.status, r.read().decode())
  $x$;
  YA4
  echo "the body:" >> thecall.txt
  cat f1.sql >> thecall.txt
  psql -w -q -d learner -c "create extension plpython3u" > /dev/null
  psql -w -d learner -c "$(cat f1.sql)" >> thecall.txt
  psql -w -q -d learner -c "create table ya_t1 (id int, note text)" -c "insert into ya_t1 values (1, 'one'), (2, 'two'), (3, 'three')" > /dev/null
  echo "what the call returns:" >> thecall.txt
  psql -w -d learner -tAc "select ya_fetch('/one')" >> thecall.txt
  echo "and what the far end logged:" >> thecall.txt
  grep -c "/one" requests.log >> thecall.txt
  echo "a call inside a transaction that is rolled back:" >> rollback.txt
  psql -w -d learner -c "begin" -c "select ya_fetch('/rolled-back')" -c "rollback" >> rollback.txt
  echo "the request it made:" >> rollback.txt
  grep "/rolled-back" requests.log >> rollback.txt
  cat > h1.sql <<'YA5'
  create function ya_hook() returns trigger language plpgsql as $x$
  begin
    perform ya_fetch('/hook-' || new.id);
    return new;
  end
  $x$;
  YA5
  psql -w -q -d learner -c "$(cat h1.sql)" -c "create trigger ya_tr1 after insert on ya_t1 for each row execute function ya_hook()" > /dev/null
  echo "an insert that fires it, rolled back:" >> rollback.txt
  psql -w -d learner -c "begin" -c "insert into ya_t1 values (4, 'four')" -c "rollback" >> rollback.txt
  echo "the rows in the table:" >> rollback.txt
  psql -w -d learner -tAc "select count(*) from ya_t1" >> rollback.txt
  echo "and the request the trigger made:" >> rollback.txt
  grep "/hook-4" requests.log >> rollback.txt
  psql -w -q -d learner -c "drop trigger ya_tr1 on ya_t1" > /dev/null
  echo "three rows, one call each:" >> counts.txt
  psql -w -d learner -tAc "select ya_fetch('/row') from ya_t1" >> counts.txt
  echo "requests logged:" >> counts.txt
  grep -c "/row" requests.log >> counts.txt
  echo "a statement that matches nothing:" >> counts.txt
  psql -w -d learner -tAc "select count(*) as calls from (select ya_fetch('/never') from ya_t1 where false) as s" >> counts.txt
  echo "requests logged:" >> counts.txt
  grep -c "/never" requests.log >> counts.txt
  psql -w -q -d learner -c "set track_functions = 'pl'" -c "select ya_fetch('/tracked') from ya_t1" > /dev/null
  echo "the same three calls with function statistics switched on:" >> counts.txt
  psql -w -d learner -tA -F '|' -c "select funcname, calls from pg_stat_user_functions where schemaname = 'public' and funcname = 'ya_fetch'" >> counts.txt
  kill $P1
  echo "the server is stopped" >> counts.txt
  psql -w -q -d learner -c "drop extension plpython3u cascade" -c "drop function ya_hook()" -c "drop table ya_t1" > /dev/null 2>&1
  echo "what is left:" >> counts.txt
  psql -w -d learner -tA -F '|' -c "select count(*) as languages, (select count(*) from pg_proc where proname like 'ya#_%' escape '#' and pronamespace = 'public'::regnamespace) as lab_functions, (select count(*) from pg_class where relname like 'ya#_%' escape '#') as lab_relations from pg_language" >> counts.txt
checks:
  - name: "what the trusted languages refuse"
    run: cd /home/learner/lab/co-basics && test -s trusted.txt && cat trusted.txt
    expect: |
      a tcl body that opens a socket is created, and then called:
      ERROR:  invalid command name "socket"
      a perl body that opens one is refused at creation:
      ERROR:  'socket' trapped by operation mask at line 2.
      CONTEXT:  compilation of PL/Perl function "ya_psock"
      and so is one that loads the module everybody would use:
      ERROR:  Unable to load IO/Socket/INET.pm into plperl at line 2.
      BEGIN failed--compilation aborted at line 2.
      CONTEXT:  compilation of PL/Perl function "ya_pmod"
      the three languages that can do it:
      plperlu|PL/PerlU untrusted procedural language
      plpython3u|PL/Python3U untrusted procedural language
      pltclu|PL/TclU untrusted procedural language
  - name: "the call, and what the far end logged"
    run: cd /home/learner/lab/co-basics && test -s thecall.txt && cat thecall.txt
    expect: |
      the body:
      create function ya_fetch(path text) returns text language plpython3u as $x$
        import urllib.request
        with urllib.request.urlopen("http://127.0.0.1:9091" + path) as r:
          return "status %d body %s" % (r.status, r.read().decode())
      $x$;
      CREATE FUNCTION
      what the call returns:
      status 200 body ok
      and what the far end logged:
      1
  - name: "what a rollback does not undo"
    run: cd /home/learner/lab/co-basics && test -s rollback.txt && cat rollback.txt
    expect: |
      a call inside a transaction that is rolled back:
      BEGIN
            ya_fetch      
      --------------------
       status 200 body ok
      (1 row)

      ROLLBACK
      the request it made:
      one request for /rolled-back
      an insert that fires it, rolled back:
      BEGIN
      INSERT 0 1
      ROLLBACK
      the rows in the table:
      3
      and the request the trigger made:
      one request for /hook-4
  - name: "how many times it really ran"
    run: cd /home/learner/lab/co-basics && test -s counts.txt && cat counts.txt
    expect: |
      three rows, one call each:
      status 200 body ok
      status 200 body ok
      status 200 body ok
      requests logged:
      3
      a statement that matches nothing:
      0
      requests logged:
      0
      the same three calls with function statistics switched on:
      ya_fetch|3
      the server is stopped
      what is left:
      4|0|0
```

```task
id: p-co-problems
title: "What a call out does to the transaction"
folder: /home/learner/lab/co-problems
timeout: 300
setup: |
  mkdir -p /home/learner/lab/co-problems
  rm -f /home/learner/lab/co-problems/volatility.txt /home/learner/lab/co-problems/readonly.txt /home/learner/lab/co-problems/held.txt /home/learner/lab/co-problems/timeouts.txt /home/learner/lab/co-problems/requests.log /home/learner/lab/co-problems/f1.sql /home/learner/lab/co-problems/f2.sql /home/learner/lab/co-problems/f3.sql /home/learner/lab/co-problems/f4.sql
  cat > /home/learner/lab/co-problems/srv.py <<'SRVB'
  import http.server
  import socketserver
  import sys
  import time


  class H(http.server.BaseHTTPRequestHandler):
      def do_GET(self):
          if self.path.startswith("/slow"):
              time.sleep(3)
          body = b"ok"
          self.send_response(200)
          self.send_header("Content-Type", "text/plain")
          self.send_header("Content-Length", str(len(body)))
          self.end_headers()
          self.wfile.write(body)
          with open(sys.argv[2], "a") as f:
              f.write("one request for " + self.path + "\n")

      def log_message(self, *a):
          pass


  socketserver.TCPServer.allow_reuse_address = True
  with socketserver.TCPServer(("127.0.0.1", int(sys.argv[1])), H) as s:
      s.serve_forever()
  SRVB
goal: |
  Start the server, then measure what a call out does to the transaction
  around it.

  1. `volatility.txt` -- the same body under two volatility labels, with the
     number of requests each one makes over three rows
  2. `readonly.txt` -- a read only transaction that runs the call and refuses
     the insert
  3. `held.txt` -- a session in the middle of a slow call, what the server says
     it is doing, and the rows it leaves once it finishes
  4. `timeouts.txt` -- a one second timeout against the server sleep function
     and against a sleep inside a body, a far end that is not there with the
     insert it loses, the four settings that would have bounded any of it, and
     nothing left behind
hints:
  - 'The volatility label is what tells the planner it may evaluate a call once instead of once per row.'
  - 'A read only transaction is a promise about the database, so ask for a write in the same transaction to prove it.'
  - 'Background the slow call, then look at the activity view while it is still running.'
  - 'Bucket the elapsed time into a sentence rather than printing a number of milliseconds that changes every run.'
solution: |
  cd /home/learner/lab/co-problems
  rm -f volatility.txt readonly.txt held.txt timeouts.txt requests.log f1.sql f2.sql f3.sql f4.sql
  psql -w -q -d learner -c "drop extension if exists plpython3u cascade" -c "drop extension if exists plperl cascade" -c "drop extension if exists pltcl cascade" -c "drop table if exists yb_t1" > /dev/null 2>&1
  python3 srv.py 9092 /home/learner/lab/co-problems/requests.log > /dev/null 2>&1 &
  P1=$!
  for P2 in 1 2 3 4 5 6 7 8 9 10; do curl -s -o /dev/null http://127.0.0.1:9092/ping && break; sleep 0.3; done
  psql -w -q -d learner -c "create extension plpython3u" -c "create table yb_t1 (id int, note text)" -c "insert into yb_t1 values (1, 'one'), (2, 'two'), (3, 'three')" > /dev/null
  cat > f1.sql <<'YB1'
  create function yb_fetch(path text) returns text language plpython3u as $x$
    import urllib.request
    with urllib.request.urlopen("http://127.0.0.1:9092" + path) as r:
      return "status %d" % r.status
  $x$;
  YB1
  cat > f2.sql <<'YB2'
  create function yb_fetchi(path text) returns text language plpython3u immutable as $x$
    import urllib.request
    with urllib.request.urlopen("http://127.0.0.1:9092" + path) as r:
      return "status %d" % r.status
  $x$;
  YB2
  psql -w -q -d learner -c "$(cat f1.sql)" -c "$(cat f2.sql)" > /dev/null
  echo "the same body under two labels:" >> volatility.txt
  psql -w -d learner -tA -F '|' -c "select proname, provolatile, proparallel from pg_proc where proname in ('yb_fetch', 'yb_fetchi') and pronamespace = 'public'::regnamespace order by proname" >> volatility.txt
  echo "the volatile one over three rows:" >> volatility.txt
  psql -w -d learner -tAc "select yb_fetch('/vol') from yb_t1" >> volatility.txt
  echo "requests logged:" >> volatility.txt
  grep -c "/vol" requests.log >> volatility.txt
  echo "the immutable one over the same three rows:" >> volatility.txt
  psql -w -d learner -tAc "select yb_fetchi('/imm') from yb_t1" >> volatility.txt
  echo "requests logged:" >> volatility.txt
  grep -c "/imm" requests.log >> volatility.txt
  echo "a read only transaction:" >> readonly.txt
  psql -w -d learner -c "begin read only" -c "select yb_fetch('/readonly')" -c "insert into yb_t1 values (99, 'ninety nine')" -c "commit" >> readonly.txt 2>&1
  echo "requests logged:" >> readonly.txt
  grep -c "/readonly" requests.log >> readonly.txt
  psql -w -q -d learner -c "begin" -c "insert into yb_t1 values (9, 'nine')" -c "select yb_fetch('/slow')" -c "commit" > /dev/null 2>&1 &
  P3=$!
  for P4 in 1 2 3 4 5 6 7 8 9 10; do [ "$(psql -w -d learner -tAc "select count(*) from pg_stat_activity where backend_xid is not null and pid <> pg_backend_pid()")" = "1" ] && break; sleep 0.2; done
  echo "a session in the middle of a slow call:" >> held.txt
  psql -w -d learner -tA -F '|' -c "select count(*) as backends_holding_an_xid from pg_stat_activity where backend_xid is not null and pid <> pg_backend_pid()" >> held.txt
  echo "what the server says it is doing:" >> held.txt
  psql -w -d learner -tA -F '|' -c "select state, coalesce(wait_event_type, 'none') as waiting_on, query like '%yb_fetch%' as it_is_the_call from pg_stat_activity where backend_xid is not null and pid <> pg_backend_pid()" >> held.txt
  wait $P3
  echo "the rows in the table once it finished:" >> held.txt
  psql -w -d learner -tAc "select count(*) from yb_t1" >> held.txt
  cat > f4.sql <<'YB4'
  create function yb_pysleep(n int) returns int language plpython3u as $x$
    import time
    time.sleep(n)
    return n
  $x$;
  YB4
  psql -w -q -d learner -c "$(cat f4.sql)" > /dev/null
  echo "a one second timeout against the server's own sleep:" >> timeouts.txt
  PGOPTIONS='-c statement_timeout=1s' psql -w -q -d learner -c "\timing on" -c "select pg_sleep(4)" 2>&1 | awk '/^Time:/ {print ($2 < 3000) ? "and it stopped in under three seconds" : "and it ran for longer than three seconds"; next} {print}' >> timeouts.txt
  echo "and against a sleep inside a function body:" >> timeouts.txt
  PGOPTIONS='-c statement_timeout=1s' psql -w -q -d learner -c "\timing on" -c "select yb_pysleep(4)" 2>&1 | awk '/^Time:/ {print ($2 < 3000) ? "and it stopped in under three seconds" : "and it ran for longer than three seconds"; next} {print}' >> timeouts.txt
  cat > f3.sql <<'YB3'
  create function yb_down() returns text language plpython3u as $x$
    import urllib.request
    with urllib.request.urlopen("http://127.0.0.1:9090/down") as r:
      return "status %d" % r.status
  $x$;
  YB3
  psql -w -q -d learner -c "$(cat f3.sql)" > /dev/null
  echo "a far end that is not there:" >> timeouts.txt
  psql -w -d learner -tAc "select yb_down()" 2>&1 | grep -v "^  " >> timeouts.txt
  echo "the same call with an insert in front of it:" >> timeouts.txt
  psql -w -d learner -c "begin" -c "insert into yb_t1 values (5, 'five')" -c "select yb_down()" -c "commit" 2>&1 | grep -v "^  " >> timeouts.txt
  echo "the rows in the table:" >> timeouts.txt
  psql -w -d learner -tAc "select count(*) from yb_t1" >> timeouts.txt
  echo "the settings that would have bounded any of it:" >> timeouts.txt
  psql -w -d learner -tA -F '|' -c "select name, setting, unit from pg_settings where name in ('statement_timeout', 'lock_timeout', 'idle_in_transaction_session_timeout', 'transaction_timeout') order by name" >> timeouts.txt
  kill $P1
  echo "the server is stopped" >> timeouts.txt
  psql -w -q -d learner -c "drop extension plpython3u cascade" -c "drop table yb_t1" > /dev/null 2>&1
  echo "what is left:" >> timeouts.txt
  psql -w -d learner -tA -F '|' -c "select count(*) as languages, (select count(*) from pg_proc where proname like 'yb#_%' escape '#' and pronamespace = 'public'::regnamespace) as lab_functions, (select count(*) from pg_class where relname like 'yb#_%' escape '#') as lab_relations from pg_language" >> timeouts.txt
checks:
  - name: "the volatility label and the request count"
    run: cd /home/learner/lab/co-problems && test -s volatility.txt && cat volatility.txt
    expect: |
      the same body under two labels:
      yb_fetch|v|u
      yb_fetchi|i|u
      the volatile one over three rows:
      status 200
      status 200
      status 200
      requests logged:
      3
      the immutable one over the same three rows:
      status 200
      status 200
      status 200
      requests logged:
      1
  - name: "a read only transaction"
    run: cd /home/learner/lab/co-problems && test -s readonly.txt && cat readonly.txt
    expect: |
      a read only transaction:
      BEGIN
        yb_fetch  
      ------------
       status 200
      (1 row)

      ERROR:  cannot execute INSERT in a read-only transaction
      ROLLBACK
      requests logged:
      1
  - name: "what it holds while it waits"
    run: cd /home/learner/lab/co-problems && test -s held.txt && cat held.txt
    expect: |
      a session in the middle of a slow call:
      1
      what the server says it is doing:
      active|none|t
      the rows in the table once it finished:
      4
  - name: "the timeouts and the far end that is gone"
    run: cd /home/learner/lab/co-problems && test -s timeouts.txt && cat timeouts.txt
    expect: |
      a one second timeout against the server's own sleep:
      ERROR:  canceling statement due to statement timeout
      and it stopped in under three seconds
      and against a sleep inside a function body:
      ERROR:  canceling statement due to statement timeout
      and it ran for longer than three seconds
      a far end that is not there:
      ERROR:  urllib.error.URLError: <urlopen error [Errno 111] Connection refused>
      CONTEXT:  Traceback (most recent call last):
      PL/Python function "yb_down"
      the same call with an insert in front of it:
      BEGIN
      INSERT 0 1
      ERROR:  urllib.error.URLError: <urlopen error [Errno 111] Connection refused>
      CONTEXT:  Traceback (most recent call last):
      PL/Python function "yb_down"
      ROLLBACK
      the rows in the table:
      4
      the settings that would have bounded any of it:
      idle_in_transaction_session_timeout|0|ms
      lock_timeout|0|ms
      statement_timeout|0|ms
      transaction_timeout|0|ms
      the server is stopped
      what is left:
      4|0|0
```

```task
id: p-co-outbox
title: "The queue, the worker and the others"
folder: /home/learner/lab/co-outbox
timeout: 300
setup: |
  mkdir -p /home/learner/lab/co-outbox
  rm -f /home/learner/lab/co-outbox/outbox.txt /home/learner/lab/co-outbox/notify.txt /home/learner/lab/co-outbox/worker.txt /home/learner/lab/co-outbox/others.txt /home/learner/lab/co-outbox/requests.log /home/learner/lab/co-outbox/claimed.txt /home/learner/lab/co-outbox/yc.db /home/learner/lab/co-outbox/h2.sql /home/learner/lab/co-outbox/h3.sql /home/learner/lab/co-outbox/f1.sql
  cat > /home/learner/lab/co-outbox/srv.py <<'SRVC'
  import http.server
  import socketserver
  import sys


  class H(http.server.BaseHTTPRequestHandler):
      def do_GET(self):
          body = b"ok"
          self.send_response(200)
          self.send_header("Content-Type", "text/plain")
          self.send_header("Content-Length", str(len(body)))
          self.end_headers()
          self.wfile.write(body)
          with open(sys.argv[2], "a") as f:
              f.write("one request for " + self.path + "\n")

      def log_message(self, *a):
          pass


  socketserver.TCPServer.allow_reuse_address = True
  with socketserver.TCPServer(("127.0.0.1", int(sys.argv[1])), H) as s:
      s.serve_forever()
  SRVC
goal: |
  Write the intention into a table instead of making the call, wake a worker
  with a notification, then ask the other two engines the same question.

  1. `outbox.txt` -- the trigger that queues instead of calling, an insert that
     is rolled back and one that commits, and the requests the far end saw
  2. `notify.txt` -- a listening session told nothing by the rollback and told
     the payload by the commit, with the outbox afterwards
  3. `worker.txt` -- the row a worker claims with the call it then makes, the
     outbox once it is marked done, and a trigger called once for a statement of
     three rows
  4. `others.txt` -- a query that runs in another backend, an outbox in MySQL
     rolled back and committed with what it says about a notification, what
     SQLite says about a call out, and nothing left behind
hints:
  - 'The queue row and the notification are both ordinary transactional work, so a rollback takes both.'
  - 'A notification reaches only a session that is already listening, and it arrives after the commit.'
  - 'Claim the row with for update skip locked so two workers never take the same one.'
  - 'A statement trigger with a transition table counts the rows itself, so one statement makes one call.'
solution: |
  cd /home/learner/lab/co-outbox
  rm -f outbox.txt notify.txt worker.txt others.txt requests.log claimed.txt yc.db h2.sql h3.sql f1.sql
  psql -w -q -d learner -c "drop extension if exists plpython3u cascade" -c "drop extension if exists dblink cascade" -c "drop table if exists yc_t1, yc_outbox" > /dev/null 2>&1
  python3 srv.py 9093 /home/learner/lab/co-outbox/requests.log > /dev/null 2>&1 &
  P1=$!
  for P2 in 1 2 3 4 5 6 7 8 9 10; do curl -s -o /dev/null http://127.0.0.1:9093/ping && break; sleep 0.3; done
  psql -w -q -d learner -c "create extension plpython3u" -c "create table yc_t1 (id int, note text)" -c "insert into yc_t1 values (1, 'one'), (2, 'two'), (3, 'three')" -c "create table yc_outbox (id int generated always as identity, path text, state text default 'new')" > /dev/null
  cat > f1.sql <<'YC1'
  create function yc_fetch(path text) returns text language plpython3u as $x$
    import urllib.request
    with urllib.request.urlopen("http://127.0.0.1:9093" + path) as r:
      return "status %d" % r.status
  $x$;
  YC1
  cat > h2.sql <<'YC2'
  create function yc_queue() returns trigger language plpgsql as $x$
  begin
    insert into yc_outbox (path) values ('/queued-' || new.id);
    perform pg_notify('yc_ch', 'row ' || new.id);
    return new;
  end
  $x$;
  YC2
  psql -w -q -d learner -c "$(cat f1.sql)" > /dev/null
  echo "the trigger that writes the intention down instead of making the call:" >> outbox.txt
  cat h2.sql >> outbox.txt
  psql -w -q -d learner -c "$(cat h2.sql)" -c "create trigger yc_tr2 after insert on yc_t1 for each row execute function yc_queue()" > /dev/null
  echo "an insert that is rolled back:" >> outbox.txt
  psql -w -d learner -c "begin" -c "insert into yc_t1 values (6, 'six')" -c "rollback" >> outbox.txt
  echo "the rows in the table and in the outbox:" >> outbox.txt
  psql -w -d learner -tA -F '|' -c "select (select count(*) from yc_t1) as rows_in_the_table, (select count(*) from yc_outbox) as rows_in_the_outbox" >> outbox.txt
  echo "an insert that commits:" >> outbox.txt
  psql -w -d learner -c "insert into yc_t1 values (7, 'seven')" >> outbox.txt
  echo "the outbox:" >> outbox.txt
  psql -w -d learner -tA -F '|' -c "select path, state from yc_outbox order by id" >> outbox.txt
  echo "requests the far end saw:" >> outbox.txt
  grep -c "/queued" requests.log >> outbox.txt
  echo "a listening session, with the insert rolled back:" >> notify.txt
  psql -w -d learner -c "listen yc_ch" -c "begin" -c "insert into yc_t1 values (8, 'eight')" -c "rollback" -c "select 1 as after_the_rollback" 2>&1 | sed -E 's/process with PID [0-9]+/process with PID <pid>/' >> notify.txt
  echo "and with the insert committed:" >> notify.txt
  psql -w -d learner -c "listen yc_ch" -c "insert into yc_t1 values (10, 'ten')" -c "select 1 as after_the_commit" 2>&1 | sed -E 's/process with PID [0-9]+/process with PID <pid>/' >> notify.txt
  echo "the outbox now:" >> notify.txt
  psql -w -d learner -tA -F '|' -c "select id, path, state from yc_outbox order by id" >> notify.txt
  echo "the row the worker claims:" >> worker.txt
  psql -w -q -d learner -tAc "update yc_outbox set state = 'claimed' where id = (select id from yc_outbox where state = 'new' order by id for update skip locked limit 1) returning path" | tee claimed.txt >> worker.txt
  echo "what the call to the far end returns:" >> worker.txt
  curl -s -o /dev/null -w '%{http_code}\n' "http://127.0.0.1:9093$(cat claimed.txt)" >> worker.txt
  psql -w -q -d learner -c "update yc_outbox set state = 'done' where state = 'claimed'" > /dev/null
  echo "the outbox afterwards:" >> worker.txt
  psql -w -d learner -tA -F '|' -c "select path, state from yc_outbox order by id" >> worker.txt
  cat > h3.sql <<'YC3'
  create function yc_batch() returns trigger language plpgsql as $x$
  declare
    n int;
  begin
    select count(*) into n from new_rows;
    perform yc_fetch('/batch-of-' || n);
    return null;
  end
  $x$;
  YC3
  echo "a trigger that is called once for the whole statement:" >> worker.txt
  cat h3.sql >> worker.txt
  psql -w -q -d learner -c "drop trigger yc_tr2 on yc_t1" > /dev/null
  psql -w -q -d learner -c "$(cat h3.sql)" -c "create trigger yc_tr3 after insert on yc_t1 referencing new table as new_rows for each statement execute function yc_batch()" > /dev/null
  echo "three rows in one statement:" >> worker.txt
  psql -w -d learner -c "insert into yc_t1 values (11, 'eleven'), (12, 'twelve'), (13, 'thirteen')" >> worker.txt
  echo "and what the far end logged:" >> worker.txt
  grep "/batch-of" requests.log >> worker.txt
  psql -w -q -d learner -c "create extension dblink" > /dev/null
  echo "a query that runs in another backend:" >> others.txt
  psql -w -d learner -tA -F '|' -c "select * from dblink('dbname=learner', 'select current_database(), count(*) from yc_t1') as t(db text, n bigint)" >> others.txt
  echo "and it really was another one:" >> others.txt
  psql -w -d learner -tA -F '|' -c "select (select p from dblink('dbname=learner', 'select pg_backend_pid()') as t(p int)) <> pg_backend_pid() as it_was_another_backend" >> others.txt
  echo "an outbox in MySQL, rolled back:" >> others.txt
  mysql learner -e "drop table if exists yc_outbox; create table yc_outbox (id int auto_increment primary key, path text, state varchar(10) default 'new') engine = innodb; start transaction; insert into yc_outbox (path) values ('/rolled-back'); rollback; select count(*) as n from yc_outbox" >> others.txt
  echo "and committed:" >> others.txt
  mysql learner -e "insert into yc_outbox (path) values ('/kept'); select path, state from yc_outbox" >> others.txt
  echo "what it says about a notification:" >> others.txt
  mysql learner -e "notify yc_ch" 2>&1 | sed -n '1p' >> others.txt
  echo "the loadable functions it has:" >> others.txt
  mysql learner -e "select count(*) as loadable_functions from mysql.func" >> others.txt
  mysql learner -e "drop table yc_outbox" > /dev/null 2>&1
  echo "what SQLite says about a call out:" >> others.txt
  sqlite3 yc.db "select http_get('http://127.0.0.1:9093/x')" 2>&1 | sed -n '1,2p' >> others.txt
  echo "and its own outbox, rolled back:" >> others.txt
  sqlite3 -table yc.db "create table yc_outbox (id integer primary key, path text, state text default 'new'); begin; insert into yc_outbox (path) values ('/rolled-back'); rollback; select count(*) as n from yc_outbox" >> others.txt
  kill $P1
  echo "the server is stopped" >> others.txt
  psql -w -q -d learner -c "drop trigger yc_tr3 on yc_t1" -c "drop extension plpython3u cascade" -c "drop extension dblink cascade" -c "drop function yc_queue()" -c "drop function yc_batch()" -c "drop table yc_t1, yc_outbox" > /dev/null 2>&1
  echo "what is left:" >> others.txt
  psql -w -d learner -tA -F '|' -c "select count(*) as languages, (select count(*) from pg_proc where proname like 'yc#_%' escape '#' and pronamespace = 'public'::regnamespace) as lab_functions, (select count(*) from pg_class where relname like 'yc#_%' escape '#') as lab_relations from pg_language" >> others.txt
checks:
  - name: "the queue instead of the call"
    run: cd /home/learner/lab/co-outbox && test -s outbox.txt && cat outbox.txt
    expect: |
      the trigger that writes the intention down instead of making the call:
      create function yc_queue() returns trigger language plpgsql as $x$
      begin
        insert into yc_outbox (path) values ('/queued-' || new.id);
        perform pg_notify('yc_ch', 'row ' || new.id);
        return new;
      end
      $x$;
      an insert that is rolled back:
      BEGIN
      INSERT 0 1
      ROLLBACK
      the rows in the table and in the outbox:
      3|0
      an insert that commits:
      INSERT 0 1
      the outbox:
      /queued-7|new
      requests the far end saw:
      0
  - name: "the notification on commit"
    run: cd /home/learner/lab/co-outbox && test -s notify.txt && cat notify.txt
    expect: |
      a listening session, with the insert rolled back:
      LISTEN
      BEGIN
      INSERT 0 1
      ROLLBACK
       after_the_rollback 
      --------------------
                        1
      (1 row)

      and with the insert committed:
      LISTEN
      INSERT 0 1
      Asynchronous notification "yc_ch" with payload "row 10" received from server process with PID <pid>.
       after_the_commit 
      ------------------
                      1
      (1 row)

      the outbox now:
      2|/queued-7|new
      4|/queued-10|new
  - name: "the worker, and the statement trigger"
    run: cd /home/learner/lab/co-outbox && test -s worker.txt && cat worker.txt
    expect: |
      the row the worker claims:
      /queued-7
      what the call to the far end returns:
      200
      the outbox afterwards:
      /queued-7|done
      /queued-10|new
      a trigger that is called once for the whole statement:
      create function yc_batch() returns trigger language plpgsql as $x$
      declare
        n int;
      begin
        select count(*) into n from new_rows;
        perform yc_fetch('/batch-of-' || n);
        return null;
      end
      $x$;
      three rows in one statement:
      INSERT 0 3
      and what the far end logged:
      one request for /batch-of-3
  - name: "another backend, and the other engines"
    run: cd /home/learner/lab/co-outbox && test -s others.txt && cat others.txt
    expect: |
      a query that runs in another backend:
      learner|8
      and it really was another one:
      t
      an outbox in MySQL, rolled back:
      n
      0
      and committed:
      path	state
      /kept	new
      what it says about a notification:
      ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'notify yc_ch' at line 1
      the loadable functions it has:
      loadable_functions
      0
      what SQLite says about a call out:
      Error: in prepare, no such function: http_get
        select http_get('http://127.0.0.1:9093/x')
      and its own outbox, rolled back:
      +---+
      | n |
      +---+
      | 0 |
      +---+
      the server is stopped
      what is left:
      4|0|0
```
