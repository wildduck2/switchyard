---
id: asynchronous-and-pipelined-queries
title: "Asynchronous and pipelined queries"
objective: "Send queries without waiting with the asynchronous and pipeline interfaces, and say what that saves."
objectives:
  - "Drive a connection and a query without blocking, using the socket and the poll functions the library exposes."
  - "Read a result one row or one chunk at a time instead of all at once, and say what each mode costs the client."
  - "Send several statements before reading any answer, and read the round trips that saves out of a trace."
  - "Say what an error does to a pipeline, what a sync point is for, and what the other two engines put in this place."
---

The lesson before this one read libpq as a set of functions. Every one of them blocked.
`PQconnectdb` returns when the connection is up or has failed; `PQexec` returns when the
statement has run and the whole result is in the client's memory. That is the whole of
what most programs need, and it is also three separate things a program might not be
able to afford.

A program with a user interface cannot afford the first, because a blocked call freezes
whatever drew the window. A program reading a hundred million rows cannot afford the
second half of the second, because the whole result arrives in the client's memory
before the first row can be looked at. And a program that runs a thousand small
statements cannot afford the round trip the second one pays, once per statement, on a
network where a round trip is a millisecond rather than a microsecond.

libpq answers all three, and the answers are separate. The asynchronous interface
splits every blocking call into a send and a wait so the program keeps control. The row
modes change how much of a result the library holds at once. Pipeline mode is the only
one of the three that changes what crosses the wire, and it is the only one that makes a
thousand statements cheaper.

This lesson reads all three out of one program, and ends with the trace that says
exactly what the third one saved.

## The lab

A cluster of its own on a port of its own, with its socket in the folder it works in,
an empty `log_line_prefix` so the log reproduces, and `log_statement` set to `all`
because the last reading of the lesson is the server's own account of what a pipeline
looked like from its side.

```console runnable
$ cd /home/learner/lab && if [ -d apq/pgd ]; then pg_ctl -D apq/pgd -m immediate stop > /dev/null 2>&1; fi; rm -rf apq && mkdir -p apq && cd apq && cp ../aq.c . && initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1 && printf '%s\n' "port = 6143" "unix_socket_directories = '/home/learner/lab/apq'" "listen_addresses = '127.0.0.1'" "log_line_prefix = ''" "autovacuum = off" "log_statement = 'all'" >> pgd/postgresql.conf && pg_ctl -D pgd -l lab.log start > /dev/null 2>&1 && for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h /home/learner/lab/apq -p 6143 -d postgres -q && break; sleep 1; done; psql -w -X -h /home/learner/lab/apq -p 6143 -d postgres -tAc "select current_setting('port') as the_port, current_setting('server_version') as version, current_setting('log_statement') as log_statement"
6143|18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)|all
```

Two tables. `t` has five rows, which is the size to read a row-at-a-time interface at,
because every row can be printed. `b` has a thousand, which is the size to count at.

```console runnable
$ psql -w -X -h /home/learner/lab/apq -p 6143 -d postgres -c "create table t (id int primary key, name text)" -c "insert into t select i, 'row ' || i from generate_series(1, 5) as i" -c "create table b (id int primary key, name text)" -c "insert into b select i, 'row ' || i from generate_series(1, 1000) as i" -c "select count(*) as rows_in_t from t" -c "select count(*) as rows_in_b from b"
CREATE TABLE
INSERT 0 5
CREATE TABLE
INSERT 0 1000
 rows_in_t 
-----------
         5
(1 row)

 rows_in_b 
-----------
      1000
(1 row)
```

## The program

`aq.c` is five hundred and fifty three lines of C in eleven modes. It compiles with
`-O2` and `-Wall` and no warnings, and every line it prints on standard output begins
with an equals sign, so that what the program says can be told apart from what psql or
the shell says.

```console runnable
$ gcc -O2 -Wall -o aq aq.c -I"$(pg_config --includedir)" -lpq && echo "compiled with no warnings" && ./aq version; ./aq 2>&1; echo "[exit $?]"
compiled with no warnings
= PQlibVersion 180006
usage: aq <mode> [args]
[exit 2]
```

The eleven modes, read out of the file's own header comment:

```console runnable
$ grep -E "^ \*   [a-z]" aq.c | sed -E "s/^ \*   //"
version
connect   <conninfo>
async     <conninfo> <sql>
single    <conninfo> <sql>
chunk     <conninfo> <sql> <n>
pipe      <conninfo> <n>
pipeerr   <conninfo>
pipeflush <conninfo>
nonblock  <conninfo> <sql>
trace     <conninfo> <n> <exec|async|pipe> <path>
refuse    <conninfo>
```

`connect` drives a connection by hand. `async` sends one statement and waits for it
without blocking. `single` and `chunk` turn on the two row modes. `nonblock` turns off
blocking on the sending side as well. `pipe`, `pipeerr`, `pipeflush` and `refuse` are
pipeline mode and its three interesting edges. `trace` runs the same work three
different ways and writes a protocol trace of each, which is where the round trips are
counted.

## Three ways to make a connection

The library has three entry points for making a connection, and the header lists them
next to each other:

```console runnable
$ grep -nE "PQconnectStart|PQconnectPoll\(|PQconnectdb\(|PQsocketPoll\(|PQgetCurrentTimeUSec" /usr/include/postgresql/libpq-fe.h | sed -E "s/[[:space:]]+/ /g"
57:/* Indicates presence of PQsocketPoll, PQgetCurrentTimeUSec */
325:extern PGconn *PQconnectStart(const char *conninfo);
326:extern PGconn *PQconnectStartParams(const char *const *keywords,
328:extern PostgresPollingStatusType PQconnectPoll(PGconn *conn);
331:extern PGconn *PQconnectdb(const char *conninfo);
712:extern int PQsocketPoll(int sock, int forRead, int forWrite,
716:extern pg_usec_time_t PQgetCurrentTimeUSec(void);
```

`PQconnectdb` is the blocking one: it returns a connection that is up, or one that is
bad. `PQconnectStart` and `PQconnectPoll` are the same thing taken apart -- the first
opens a socket and returns immediately, and the second is called over and over until it
says the connection is ready. The previous lessons already used the pair, for a reason
that had nothing to do with blocking: `PQtrace` has to be turned on before the handshake,
and with `PQconnectdb` the handshake is over before the call returns.

`PQsocketPoll` is the fourth function, and it is what makes the pair usable. A program
driving a connection by hand has to wait for the socket, and waiting for a file
descriptor is `select` or `poll` or `epoll` depending on the platform. `PQsocketPoll`
is libpq's own one-socket wrapper over that, added so that a program does not have to
write the platform code itself. `PQgetCurrentTimeUSec` exists to build the deadline it
takes.

## A connection you drive yourself

The `connect` mode calls `PQconnectStart`, then loops: call `PQconnectPoll`, look at
what it answered, wait on the socket for reading or for writing as it asked, and go
round again. It records every distinct answer and every distinct connection status it
saw, in the order it first saw them.

```console runnable
$ ./aq connect "host=127.0.0.1 port=6143 dbname=postgres user=learner sslmode=disable"
= PQconnectStart returned a connection
= first status CONNECTION_STARTED
= poll answers seen PGRES_POLLING_WRITING PGRES_POLLING_READING PGRES_POLLING_OK
= connection statuses seen CONNECTION_STARTED CONNECTION_MADE CONNECTION_AWAITING_RESPONSE CONNECTION_OK
= last poll answer PGRES_POLLING_OK
= final status CONNECTION_OK
= socket a real descriptor yes
```

Read the two lists. The poll answers are `PGRES_POLLING_WRITING`, then
`PGRES_POLLING_READING`, then `PGRES_POLLING_OK`. That is the shape of the handshake
from the first lesson of this module seen from the other side: first the client has
something to send, which is the startup packet, and the library asks to be told when the
socket is writable; then it has nothing to send and is waiting for the server, so it
asks to be told when the socket is readable; then it is done.

The connection statuses are `CONNECTION_STARTED`, `CONNECTION_MADE`,
`CONNECTION_AWAITING_RESPONSE` and `CONNECTION_OK`. Started is the socket created,
made is the socket connected, awaiting response is the startup packet sent, and OK is
the `ReadyForQuery` read. The eighteen backend messages of the first lesson all arrive
during that last step.

These are exactly the two things a program with a window needs. The poll answer says
which event to register the descriptor for, and the status is what to show in the
status bar. Nothing in the loop blocks: the only wait is the program's own, on a
descriptor it holds, alongside every other descriptor it cares about.

## The same state machine, failing

The same loop against a database that does not exist:

```console runnable
$ ./aq connect "host=127.0.0.1 port=6143 dbname=nosuch user=learner sslmode=disable"
= PQconnectStart returned a connection
= first status CONNECTION_STARTED
= poll answers seen PGRES_POLLING_WRITING PGRES_POLLING_READING PGRES_POLLING_FAILED
= connection statuses seen CONNECTION_STARTED CONNECTION_MADE CONNECTION_AWAITING_RESPONSE CONNECTION_BAD
= last poll answer PGRES_POLLING_FAILED
= final status CONNECTION_BAD
= socket a real descriptor yes
= error connection to server at "127.0.0.1", port 6143 failed: FATAL:  database "nosuch" does not exist
```

Three readings. The poll answers are the same two and then `PGRES_POLLING_FAILED`
rather than OK -- the socket was writable, then readable, and what arrived on it was an
`ErrorResponse` rather than a `ReadyForQuery`. The connection statuses end in
`CONNECTION_BAD` rather than `CONNECTION_OK`. And the error is in `PQerrorMessage` on
the same connection object, which is still a connection object and still has to be
handed to `PQfinish`.

The socket is still a real descriptor at the end, which is the detail worth keeping: a
failed connection is not nothing, it is an object holding a message and a closed
socket, and the program that forgets to finish it leaks.

## One send, many results

The `async` mode is `PQsendQuery` followed by a wait and then `PQgetResult` in a loop.
`PQsendQuery` returns 1 when the statement went out, and after that the program owns
the waiting: `PQisBusy` answers whether the result is still incomplete,
`PQconsumeInput` reads whatever has arrived on the socket without blocking, and
`PQsocketPoll` is the wait between them.

```console runnable
$ ./aq async "host=127.0.0.1 port=6143 dbname=postgres user=learner sslmode=disable" "select 1 as a"
= PQsendQuery returned 1
= socket a real descriptor yes
= the program waited on the socket at least once yes
= PQisBusy now 0
= async result 1 PGRES_TUPLES_OK, 1 rows, 1 columns, tag 'SELECT 1'
= async result 1 first value '1'
= async PQgetResult returned null after 1 results
= transaction status PQTRANS_IDLE
```

One result, the same result `PQexec` would have returned, read with the same functions
the lesson before this one used. `PQisBusy` was 1 at first -- the line says the program
waited on the socket at least once -- and 0 by the time the loop ended. The
transaction status is idle.

Nothing there is new except the control. Here is the part that is:

```console runnable
$ ./aq async "host=127.0.0.1 port=6143 dbname=postgres user=learner sslmode=disable" "select 1 as a; select 2 as b; select 3 as c"
= PQsendQuery returned 1
= socket a real descriptor yes
= the program waited on the socket at least once yes
= PQisBusy now 0
= async result 1 PGRES_TUPLES_OK, 1 rows, 1 columns, tag 'SELECT 1'
= async result 1 first value '1'
= async result 2 PGRES_TUPLES_OK, 1 rows, 1 columns, tag 'SELECT 1'
= async result 2 first value '2'
= async result 3 PGRES_TUPLES_OK, 1 rows, 1 columns, tag 'SELECT 1'
= async result 3 first value '3'
= async PQgetResult returned null after 3 results
= transaction status PQTRANS_IDLE
```

Three results from one send. `PQexec` with the same string returns only the last one,
which was the first real limitation of the simple query protocol in the first lesson of
this module. The asynchronous interface has no such limitation, because `PQgetResult`
is the loop itself: it hands back one result per statement in the string and then null
to say there are no more. The count is in the last line -- null after three results.

This is why psql prints both answers to a two-statement `-c` and a C program using
`PQexec` prints one. psql is not doing anything clever; it is using this interface.

```console runnable
$ psql -w -X -h /home/learner/lab/apq -p 6143 -d postgres -c "select 1 as a; select 2 as b"
 a 
---
 1
(1 row)

 b 
---
 2
(1 row)
```

An insert, a count and a delete in one send, read the same way:

```console runnable
$ ./aq async "host=127.0.0.1 port=6143 dbname=postgres user=learner sslmode=disable" "insert into t values (6, 'row 6'); select count(*) as rows from t; delete from t where id = 6" | grep -E "^= async result"
= async result 1 PGRES_COMMAND_OK, 0 rows, 0 columns, tag 'INSERT 0 1'
= async result 2 PGRES_TUPLES_OK, 1 rows, 1 columns, tag 'SELECT 1'
= async result 2 first value '6'
= async result 3 PGRES_COMMAND_OK, 0 rows, 0 columns, tag 'DELETE 1'
```

Three results again, of three different kinds: a `PGRES_COMMAND_OK` with the tag
`INSERT 0 1`, a `PGRES_TUPLES_OK` with one row whose value is 6, and a
`PGRES_COMMAND_OK` with `DELETE 1`. The three statements still ran in one implicit
transaction, exactly as the first lesson showed; what changed is that the program can
see all three answers instead of the last.

## A row at a time

`PQsetSingleRowMode` is called after `PQsendQuery` and before the first
`PQgetResult`. It changes what `PQgetResult` returns: one result per row, with status
`PGRES_SINGLE_TUPLE`, and then one final result with the usual `PGRES_TUPLES_OK` and
no rows at all.

```console runnable
$ ./aq single "host=127.0.0.1 port=6143 dbname=postgres user=learner sslmode=disable" "select id, name from t order by id"
= PQsendQuery returned 1
= PQsetSingleRowMode returned 1
= single result 1 PGRES_SINGLE_TUPLE, 1 rows, 2 columns, tag ''
= single result 1 first value '1'
= single result 2 PGRES_SINGLE_TUPLE, 1 rows, 2 columns, tag ''
= single result 2 first value '2'
= single result 3 PGRES_SINGLE_TUPLE, 1 rows, 2 columns, tag ''
= single result 3 first value '3'
= single result 4 PGRES_SINGLE_TUPLE, 1 rows, 2 columns, tag ''
= single result 4 first value '4'
= single result 5 PGRES_SINGLE_TUPLE, 1 rows, 2 columns, tag ''
= single result 5 first value '5'
= single result 6 PGRES_TUPLES_OK, 0 rows, 2 columns, tag 'SELECT 5'
= single PQgetResult returned null after 6 results
```

Five rows, five results of one row each, then a sixth result with zero rows whose tag
is `SELECT 5`. The tag is on the last one because the tag is the server's
`CommandComplete` and that message comes after the data rows. Each of the five results
reports two columns, so the row description is attached to every one of them -- the
library hands back a complete `PGresult`, just a one-row one.

What that buys is memory. Over the thousand-row table:

```console runnable
$ ./aq single "host=127.0.0.1 port=6143 dbname=postgres user=learner sslmode=disable" "select id, name from b order by id" > single.txt; grep -c "PGRES_SINGLE_TUPLE" single.txt; grep -cE "^= single result [0-9]+ PGRES_SINGLE_TUPLE, 1 rows" single.txt; tail -2 single.txt
1000
1000
= single result 1001 PGRES_TUPLES_OK, 0 rows, 2 columns, tag 'SELECT 1000'
= single PQgetResult returned null after 1001 results
```

A thousand single-tuple results, every one of them one row, and then result number one
thousand and one with the tag `SELECT 1000`. At no point did the client hold more than
one row. A program reading a hundred million rows in the default mode needs memory for
a hundred million rows; in this mode it needs memory for one.

What it costs is a `PGresult` allocated and freed per row, which is why it is a mode
and not the default. And it does not reduce what crosses the wire by one byte: the
server sent the same `DataRow` messages either way.

A query that matches nothing still produces the final result and nothing else:

```console runnable
$ ./aq single "host=127.0.0.1 port=6143 dbname=postgres user=learner sslmode=disable" "select id, name from t where id > 99"
= PQsendQuery returned 1
= PQsetSingleRowMode returned 1
= single result 1 PGRES_TUPLES_OK, 0 rows, 2 columns, tag 'SELECT 0'
= single PQgetResult returned null after 1 results
```

One result, zero rows, tag `SELECT 0`. There is no row to hand back, so there is no
`PGRES_SINGLE_TUPLE` at all -- which is the shape a loop has to handle, because a
single-row loop that assumes at least one row is wrong on an empty table.

## Chunks of rows

`PQsetChunkedRowsMode` is the same idea with a count. It takes a chunk size and hands
back that many rows per result.

```console runnable
$ ./aq chunk "host=127.0.0.1 port=6143 dbname=postgres user=learner sslmode=disable" "select id, name from t order by id" 2
= PQsendQuery returned 1
= PQsetChunkedRowsMode(2) returned 1
= chunk result 1 PGRES_TUPLES_CHUNK, 2 rows, 2 columns, tag ''
= chunk result 1 first value '1'
= chunk result 2 PGRES_TUPLES_CHUNK, 2 rows, 2 columns, tag ''
= chunk result 2 first value '3'
= chunk result 3 PGRES_TUPLES_CHUNK, 1 rows, 2 columns, tag 'SELECT 5'
= chunk result 3 first value '5'
= chunk result 4 PGRES_TUPLES_OK, 0 rows, 2 columns, tag ''
= chunk PQgetResult returned null after 4 results
```

Five rows at a chunk size of two give three chunks of two, two and one, and then the
final zero-row result. Read where the tag is this time: it is on the third chunk, the
one that completed the result, and the final `PGRES_TUPLES_OK` has an empty tag. That
is the opposite of single-row mode, and it is not an inconsistency -- in both cases the
tag is attached to the result that was being built when `CommandComplete` arrived. In
single-row mode the rows were all handed over before it came; in chunked mode the last
chunk was still open.

A chunk larger than the result is one chunk:

```console runnable
$ ./aq chunk "host=127.0.0.1 port=6143 dbname=postgres user=learner sslmode=disable" "select id, name from t order by id" 10
= PQsendQuery returned 1
= PQsetChunkedRowsMode(10) returned 1
= chunk result 1 PGRES_TUPLES_CHUNK, 5 rows, 2 columns, tag 'SELECT 5'
= chunk result 1 first value '1'
= chunk result 2 PGRES_TUPLES_OK, 0 rows, 2 columns, tag ''
= chunk PQgetResult returned null after 2 results
```

One chunk of five carrying the tag, then the final empty one. So a chunk size of ten
over five rows is not an error and not padding; it is the whole result in one chunk.

The two modes and their two statuses are a recent pair, and the header says which
release each arrived in by the macro it defines:

```console runnable
$ grep -nE "PGRES_SINGLE_TUPLE|PGRES_TUPLES_CHUNK|PQsetSingleRowMode|PQsetChunkedRowsMode" /usr/include/postgresql/libpq-fe.h | sed -E "s/[[:space:]]+/ /g"
51:/* Indicates presence of PQsetChunkedRowsMode, PGRES_TUPLES_CHUNK */
138: PGRES_SINGLE_TUPLE, /* single tuple from larger resultset */
142: PGRES_TUPLES_CHUNK /* chunk of tuples from larger resultset */
528:extern int PQsetSingleRowMode(PGconn *conn);
529:extern int PQsetChunkedRowsMode(PGconn *conn, int chunkSize);
```

`PGRES_SINGLE_TUPLE` is the older one. `PQsetChunkedRowsMode` and
`PGRES_TUPLES_CHUNK` are the newer, and they exist because a result per row is a lot of
allocation for a program that would be happy with a result per thousand rows.

## Not waiting to write either

Everything so far was asynchronous on the receiving side. `PQsetnonblocking` is the
sending side: with it on, a send function that cannot write everything to the socket
buffers the rest and returns anyway, and `PQflush` is what the program calls, when the
socket is writable, until the buffer is empty.

```console runnable
$ ./aq nonblock "host=127.0.0.1 port=6143 dbname=postgres user=learner sslmode=disable" "select 1 as one"
= PQisnonblocking before 0
= PQsetnonblocking(1) returned 0
= PQisnonblocking after 1
= PQsendQuery returned 1
= PQflush returned 0
= nonblock result 1 PGRES_TUPLES_OK, 1 rows, 1 columns, tag 'SELECT 1'
= nonblock result 1 first value '1'
= nonblock PQgetResult returned null after 1 results
= PQsetnonblocking(0) returned 0
= PQisnonblocking back to 0
```

Three things to read. `PQisnonblocking` is 0 before and 1 after, so the mode is a
property of the connection and not of a call. `PQsetnonblocking` returned 0 -- and 0 is
success here, unlike `PQsendQuery` and the pipeline functions where 1 is success and 0
is failure, which is a genuine inconsistency in the interface and a real source of
bugs.

And `PQflush` returned 0 immediately, meaning there was nothing left to send. A
twenty-five byte statement fits in the socket's send buffer in one write, so the
non-blocking path never had anything to do. `PQflush` returning 1 needs a send big
enough to fill the buffer -- a copy of a large file, or a pipeline of ten thousand
statements -- and the program that handles that correctly is the only kind that needs
this mode at all.

## The pipeline, whole

Pipeline mode is the third answer and the only one that changes the conversation.
`PQenterPipelineMode` puts the connection in it; after that the send functions queue
statements and do not wait for anything; `PQpipelineSync` sends a `Sync` message and is
the one round trip; and then the results come back in order, one per statement, with a
`PGRES_PIPELINE_SYNC` result marking the sync point.

```console runnable
$ ./aq pipe "host=127.0.0.1 port=6143 dbname=postgres user=learner sslmode=disable" 3
= pipeline status before PQ_PIPELINE_OFF
= PQenterPipelineMode returned 1
= pipeline status inside PQ_PIPELINE_ON
= sent 3 queries with no result read
= PQpipelineSync returned 1
= pipe result 1 PGRES_TUPLES_OK, 1 rows, 1 columns, tag 'SELECT 1'
= pipe result 1 first value '10'
= pipe result 2 PGRES_TUPLES_OK, 1 rows, 1 columns, tag 'SELECT 1'
= pipe result 2 first value '20'
= pipe result 3 PGRES_TUPLES_OK, 1 rows, 1 columns, tag 'SELECT 1'
= pipe result 3 first value '30'
= pipe result 4 PGRES_PIPELINE_SYNC, 0 rows, 0 columns, tag ''
= pipe read 4 results up to the sync
= PQexitPipelineMode returned 1
= pipeline status after PQ_PIPELINE_OFF
```

Read it in order. The pipeline status is `PQ_PIPELINE_OFF` before, `PQ_PIPELINE_ON`
inside, and off again after. Three queries were sent with no result read -- that line
is the whole of what pipeline mode is. Then the sync. Then four results: three
`PGRES_TUPLES_OK` carrying 10, 20 and 30, which are the three parameters multiplied by
ten in the order they were sent, and a fourth result whose status is
`PGRES_PIPELINE_SYNC` and which carries no rows and no columns because it is not an
answer to a statement, it is the marker for the sync.

One detail of the reading loop matters enough to say out loud. In pipeline mode
`PQgetResult` returns null between the results of one statement and the next, not only
at the very end. So the loop cannot stop at the first null: it treats null as a
separator and stops when it sees the sync result. That is why the program's loop counts
nulls and gives up only after a great many of them.

## Three statements, three round trips

The `trace` mode runs the same three statements three different ways and writes a
protocol trace of each, with timestamps suppressed and object ids masked so the traces
are comparable between runs. First, three ordinary `PQexecParams` calls:

```console runnable
$ ./aq trace "host=127.0.0.1 port=6143 dbname=postgres user=learner sslmode=disable" 3 exec tr-exec.txt; head -12 tr-exec.txt
= mode exec, 3 statements, 3 results
F	27	Parse	 "" "select $1::int as n" 0
F	19	Bind	 "" "" 0 1 1 '1' 1 0
F	6	Describe	 P ""
F	9	Execute	 "" 0
F	4	Sync
B	4	ParseComplete
B	4	BindComplete
B	26	RowDescription	 1 "n" NNNN 0 NNNN 4 -1 0
B	11	DataRow	 1 1 '1'
B	13	CommandComplete	 "SELECT 1"
B	5	ReadyForQuery	 I
F	27	Parse	 "" "select $1::int as n" 0
```

The first twelve lines are one statement whole: `Parse`, `Bind`, `Describe`, `Execute`
and `Sync` from the client, then `ParseComplete`, `BindComplete`, `RowDescription`,
`DataRow`, `CommandComplete` and `ReadyForQuery` from the server, and then line twelve
is the `Parse` of the next statement. That is the extended query protocol from the
second lesson of this module, three times over, and the shape to notice is that a block
of `F` lines is followed by a block of `B` lines and then another block of `F` lines.
Each of those turnarounds is a round trip.

## Three statements, one round trip

The same three statements in a pipeline:

```console runnable
$ ./aq trace "host=127.0.0.1 port=6143 dbname=postgres user=learner sslmode=disable" 3 pipe tr-pipe.txt; head -14 tr-pipe.txt
= mode pipe, 3 statements, 4 results
F	27	Parse	 "" "select $1::int as n" 0
F	19	Bind	 "" "" 0 1 1 '1' 1 0
F	6	Describe	 P ""
F	9	Execute	 "" 0
F	27	Parse	 "" "select $1::int as n" 0
F	19	Bind	 "" "" 0 1 1 '2' 1 0
F	6	Describe	 P ""
F	9	Execute	 "" 0
F	27	Parse	 "" "select $1::int as n" 0
F	19	Bind	 "" "" 0 1 1 '3' 1 0
F	6	Describe	 P ""
F	9	Execute	 "" 0
F	4	Sync
B	4	ParseComplete
```

Twelve `F` lines with no `B` line anywhere among them, and then one `Sync`. All three
statements were written to the socket before anything was read. The server replies to
all three after that, and the client reads all of it in one go.

The census says it in numbers:

```console runnable
$ for F in tr-exec.txt tr-pipe.txt; do printf '%s lines %s F %s B %s Sync %s ReadyForQuery %s\n' "$F" "$(grep -c . $F)" "$(grep -c "^F" $F)" "$(grep -c "^B" $F)" "$(grep -cw Sync $F)" "$(grep -cw ReadyForQuery $F)"; done
tr-exec.txt lines 33 F 15 B 18 Sync 3 ReadyForQuery 3
tr-pipe.txt lines 29 F 13 B 16 Sync 1 ReadyForQuery 1
```

Thirty-three lines against twenty-nine, fifteen frontend messages against thirteen,
eighteen backend against sixteen -- and three `Sync` and three `ReadyForQuery` against
one of each. The message counts barely moved, because the same `Parse`, `Bind`,
`Describe` and `Execute` went out either way and the same answers came back. What
changed is the number of times the client stopped and waited, and that is the `Sync`
count: three against one.

Two of the three round trips went away, and nothing else did. On a loopback socket a
round trip is tens of microseconds and this is a curiosity. Across a data centre it is
half a millisecond, and across a continent it is eighty.

## Ten of them

The saving is not a constant, it is the whole of what repetition costs:

```console runnable
$ ./aq trace "host=127.0.0.1 port=6143 dbname=postgres user=learner sslmode=disable" 10 exec tr-e10.txt; ./aq trace "host=127.0.0.1 port=6143 dbname=postgres user=learner sslmode=disable" 10 pipe tr-p10.txt; for F in tr-e10.txt tr-p10.txt; do printf '%s lines %s Sync %s ReadyForQuery %s\n' "$F" "$(grep -c . $F)" "$(grep -cw Sync $F)" "$(grep -cw ReadyForQuery $F)"; done
= mode exec, 10 statements, 10 results
= mode pipe, 10 statements, 11 results
tr-e10.txt lines 110 Sync 10 ReadyForQuery 10
tr-p10.txt lines 92 Sync 1 ReadyForQuery 1
```

Ten statements as ten calls are a hundred and ten trace lines, ten `Sync` messages and
ten `ReadyForQuery` messages: ten round trips. The same ten in one pipeline are
ninety-two lines, one `Sync` and one `ReadyForQuery`: one round trip. The line count
fell by eighteen, which is the nine `Sync` and nine `ReadyForQuery` messages that are
no longer there, and the round trips fell by nine.

That is the function to keep in mind. The cost of n statements is n round trips without
a pipeline and one with one, and the saving grows with n without limit, because the
client never stops.

## What the asynchronous interface does not save

It is worth being exact about which of the three answers did that, because it is easy
to assume the asynchronous interface is the one that makes things faster. Here is the
same three statements sent with `PQsendQueryParams` and read with `PQgetResult`, one
statement at a time:

```console runnable
$ ./aq trace "host=127.0.0.1 port=6143 dbname=postgres user=learner sslmode=disable" 3 async tr-async.txt; printf '%s lines %s Sync %s ReadyForQuery %s\n' "tr-async.txt" "$(grep -c . tr-async.txt)" "$(grep -cw Sync tr-async.txt)" "$(grep -cw ReadyForQuery tr-async.txt)"; diff -q tr-exec.txt tr-async.txt && echo "byte for byte the same trace as three PQexecParams calls"
= mode async, 3 statements, 3 results
tr-async.txt lines 33 Sync 3 ReadyForQuery 3
byte for byte the same trace as three PQexecParams calls
```

Thirty-three lines, three `Sync` messages, three `ReadyForQuery` messages -- and the
trace is byte for byte identical to the one three `PQexecParams` calls produced. Of
course it is: `PQexecParams` is `PQsendQueryParams` followed by `PQgetResult`, and the
wire cannot tell who called what.

So the asynchronous interface buys control, not round trips. The program keeps its
window responsive and can watch other descriptors while it waits, but it waits exactly
as many times. Only pipeline mode changes the number.

## One bad statement in a pipeline

The interesting question about a pipeline is what happens when a statement in the
middle of it fails, since by the time the client finds out it has already sent the ones
after it. The `pipeerr` mode sends three statements of which the second does not parse,
and prints the pipeline status after every result:

```console runnable
$ ./aq pipeerr "host=127.0.0.1 port=6143 dbname=postgres user=learner sslmode=disable"
= PQenterPipelineMode returned 1
= three queries sent, the second of them bad
= PQpipelineSync returned 1
= err result 1 PGRES_TUPLES_OK, 1 rows, 1 columns, tag 'SELECT 1'
= err result 1 first value '1'
= err pipeline status after result 1 PQ_PIPELINE_ON
= err result 2 PGRES_FATAL_ERROR, 0 rows, 0 columns, tag ''
= err result 2 sqlstate 42703, message column "nosuch" does not exist
= err pipeline status after result 2 PQ_PIPELINE_ABORTED
= err result 3 PGRES_PIPELINE_ABORTED, 0 rows, 0 columns, tag ''
= err pipeline status after result 3 PQ_PIPELINE_ABORTED
= err result 4 PGRES_PIPELINE_SYNC, 0 rows, 0 columns, tag ''
= err pipeline status after result 4 PQ_PIPELINE_ON
= err read 4 results up to the sync
= pipeline status after the sync PQ_PIPELINE_ON
= PQpipelineSync returned 1
= again result 1 PGRES_TUPLES_OK, 1 rows, 1 columns, tag 'SELECT 1'
= again result 1 first value '4'
= again result 2 PGRES_PIPELINE_SYNC, 0 rows, 0 columns, tag ''
= again read 2 results up to the sync
= PQexitPipelineMode returned 1
```

Read the four results and the status beside each. The first statement succeeded and the
status is still `PQ_PIPELINE_ON`. The second is a `PGRES_FATAL_ERROR` with sqlstate
`42703` and the message about a column that does not exist, and the status after it is
`PQ_PIPELINE_ABORTED`. The third result is `PGRES_PIPELINE_ABORTED` -- a status that
exists to say *this statement never ran*, because the pipeline was aborted before it
got there. And the fourth is the sync, after which the status is `PQ_PIPELINE_ON`
again.

That is the whole error model in five lines. An error aborts the rest of the pipeline up
to the next sync point, every statement in between gets a result saying it was skipped,
and the sync point is what clears the abort. The second half of the output proves the
last part: a fourth statement sent after that sync runs normally and returns 4.

So a sync point is not a flush and not a commit. It is a recovery boundary. A program
that wants one failure not to discard the next hundred statements puts a sync between
them, and pays one round trip for it -- which is the trade-off the interface asks the
caller to make, because it cannot know how much work a failure should take down with
it.

## Reading without a sync point

`PQsendFlushRequest` is the other way to get results back. It asks the server to flush
whatever it has produced so far, without ending the pipeline.

```console runnable
$ ./aq pipeflush "host=127.0.0.1 port=6143 dbname=postgres user=learner sslmode=disable"
= PQenterPipelineMode returned 1
= PQsendFlushRequest returned 1
= PQflush returned 0
= flush result 1 PGRES_TUPLES_OK, 1 rows, 1 columns, tag 'SELECT 1'
= flush result 1 first value '7'
= pipeline status with no sync sent PQ_PIPELINE_ON
= PQsendPipelineSync returned 1
= PQflush returned 0
= flush result 1 PGRES_PIPELINE_SYNC, 0 rows, 0 columns, tag ''
= flush read 1 results up to the sync
= PQexitPipelineMode returned 1
```

The flush request went out, `PQflush` reported nothing left to send, and the result for
the one queued statement came back -- value 7. And the pipeline status afterwards is
still `PQ_PIPELINE_ON`: no sync was sent, so there is no recovery boundary here and the
pipeline is still open. The program then sends an actual sync with
`PQsendPipelineSync`, which is the non-flushing variant of `PQpipelineSync`, follows it
with its own `PQflush`, and reads the sync result.

The difference between the two sync functions is one line of work: `PQpipelineSync`
sends the message and flushes; `PQsendPipelineSync` only queues it, leaving the flush to
the caller. That matters for a program building one large batch out of several smaller
ones, which wants the sync points in the stream but wants to write to the socket once.

## What pipeline mode refuses

Four refusals, and each one says something about what the mode is:

```console runnable
$ ./aq refuse "host=127.0.0.1 port=6143 dbname=postgres user=learner sslmode=disable"
= PQenterPipelineMode returned 1
= PQexec in pipeline mode status PGRES_FATAL_ERROR
= PQexec in pipeline mode said synchronous command execution functions are not allowed in pipeline mode
= PQexitPipelineMode with a query pending returned 0
= and said cannot exit pipeline mode while busy
= refuse result 1 PGRES_TUPLES_OK, 1 rows, 1 columns, tag 'SELECT 1'
= refuse result 1 first value '1'
= refuse result 2 PGRES_PIPELINE_SYNC, 0 rows, 0 columns, tag ''
= refuse read 2 results up to the sync
= PQexitPipelineMode once the results are read returned 1
= PQenterPipelineMode twice: first 1, again 1
= PQsetSingleRowMode with nothing sent returned 0
= PQsendQuery in pipeline mode returned 0
= and said PQsendQuery not allowed in pipeline mode
```

`PQexec` inside pipeline mode fails, with the error *synchronous command execution
functions are not allowed in pipeline mode*. It has to: `PQexec` means send and then
wait for the answer, and a pipeline has answers queued behind other answers.

`PQexitPipelineMode` with a statement still queued fails with *cannot exit pipeline mode
while busy*. Leaving the mode with results outstanding would strand them. Once the
sync has been sent and its results read, the same call succeeds.

`PQenterPipelineMode` called twice returns 1 both times -- it is idempotent, so a
library wrapping this does not have to track whether it already entered.

`PQsetSingleRowMode` with nothing sent returns 0, because the row mode applies to a
query that is in flight and there is none.

And `PQsendQuery` in pipeline mode returns 0 with *PQsendQuery not allowed in pipeline
mode*. That one is the protocol showing through: `PQsendQuery` sends a simple `Query`
message, and a pipeline is built out of the extended query protocol's messages. A
`Query` message carries its own implicit transaction and its own `ReadyForQuery`, and
there is nowhere in a pipeline to put either.

## psql drives it too

psql has eight backslash commands that drive this interface by hand, which makes it the
cheapest way to see a pipeline without writing C. `\startpipeline` enters the mode,
`\bind` supplies the parameters for the statement being built, `\sendpipeline` queues
it, and `\endpipeline` syncs, reads everything and leaves.

```console runnable
$ printf '%s\n' '\startpipeline' 'select 1 as a \bind \sendpipeline' 'select 2 as b \bind \sendpipeline' 'select $1::int * 7 as seven_times \bind 6 \sendpipeline' '\endpipeline' | psql -w -X -h /home/learner/lab/apq -p 6143 -d postgres
 a 
---
 1
(1 row)

 b 
---
 2
(1 row)

 seven_times 
-------------
          42
(1 row)
```

Three statements queued and then three results printed in order, the third being the
parameter 6 multiplied by seven. The `\bind` with no argument is a statement with no
parameters; the `\bind 6` is one parameter.

`\syncpipeline` adds a sync point in the middle, and `\getresults` reads a given number
of pending results without ending anything:

```console runnable
$ printf '%s\n' '\startpipeline' 'select 11 as a \bind \sendpipeline' '\syncpipeline' '\getresults 1' 'select 12 as b \bind \sendpipeline' '\endpipeline' | psql -w -X -h /home/learner/lab/apq -p 6143 -d postgres
 a  
----
 11
(1 row)

 b  
----
 12
(1 row)
```

The first statement's result is printed by the `\getresults 1`, the second by the
`\endpipeline`. Both arrive, in order.

`\flushrequest` is the `PQsendFlushRequest` of the C program:

```console runnable
$ printf '%s\n' '\startpipeline' 'select 21 as a \bind \sendpipeline' '\flushrequest' '\getresults' '\endpipeline' | psql -w -X -h /home/learner/lab/apq -p 6143 -d postgres
 a  
----
 21
(1 row)
```

One statement, flushed and read, with the pipeline still open and `\endpipeline`
closing it afterwards.

Outside pipeline mode, `\sendpipeline` says so:

```console runnable
$ printf '%s\n' 'select 1 as a \bind \sendpipeline' | psql -w -X -h /home/learner/lab/apq -p 6143 -d postgres 2>&1
\sendpipeline not allowed outside of pipeline mode
 a 
---
 1
(1 row)
```

The message is *\sendpipeline not allowed outside of pipeline mode*, and then psql ran
the statement the ordinary way, which is the fallback rather than a second error.

The eight commands as psql's own help lists them:

```console runnable
$ psql -w -X -h /home/learner/lab/apq -p 6143 -d postgres -c "\\?" 2>&1 | grep -E "pipeline|getresults|flushrequest|\\\\bind" | sed -E "s/^ +//"
\bind [PARAM]...       set query parameters
\bind_named STMT_NAME [PARAM]...
\endpipeline           exit pipeline mode
\flushrequest          send request to the server to flush its output buffer
\getresults [NUM_RES]  read NUM_RES pending results, or all if no argument
\sendpipeline          send an extended query to an ongoing pipeline
\startpipeline         enter pipeline mode
\syncpipeline          add a synchronisation point to an ongoing pipeline
```

`\bind_named` is the named-statement version from the second lesson of this module, and
it is in the list because a pipeline of named statements is the common shape: parse
once, bind and execute many times, one round trip for the lot.

## What the server logged

Everything in this lesson went through one cluster with `log_statement` set to `all`,
so the log is the server's own account of it:

```console runnable
$ wc -l < lab.log; grep -c "execute <unnamed>" lab.log; grep -c "statement:" lab.log; grep -c "DETAIL:  parameters" lab.log
101
42
18
0
```

A hundred and one lines, forty-two of them `execute <unnamed>` and eighteen
`statement:`. The split is the one the lesson before this one established: a
parameterized or prepared call is logged as an execute and a simple query as a
statement. No `DETAIL:  parameters` line appears at all, because parameters are logged
by `log_min_duration_statement` and not by this setting.

Now the reading that matters. Three statements as three separate calls, then the same
three in one pipeline, and the difference the log shows:

```console runnable
$ > lab2.log; cp lab.log lab2.log; ./aq trace "host=127.0.0.1 port=6143 dbname=postgres user=learner sslmode=disable" 3 exec /dev/null > /dev/null; ./aq trace "host=127.0.0.1 port=6143 dbname=postgres user=learner sslmode=disable" 3 pipe /dev/null > /dev/null; diff lab2.log lab.log | grep -c "^> LOG:  execute"; diff lab2.log lab.log | grep "^> LOG:" | sed -E "s/^> //" | sort | uniq -c | sed -E "s/^ +//"
6
6 LOG:  execute <unnamed>: select $1::int as n
```

Six execute lines, and all six are the same line. The server logged the pipelined
statements exactly as it logged the separate ones -- same text, same unnamed statement,
no marker of any kind saying three of them arrived before any answer went out.

That is not an omission. From the server's side a pipeline is not a feature at all: it
is the same `Parse`, `Bind`, `Describe` and `Execute` messages it always reads, arriving
without a `Sync` in between. The server was always allowed to receive them that way.
Pipeline mode is a client-side decision about when to stop and wait, which is why it
needed no protocol change and works against any server that speaks version 3.

## MySQL, where there is nothing to pipeline

The other server engine's protocol does not have this. A client sends one command and
must read its whole reply before sending another; a client that tries anyway gets the
error *Commands out of sync*. There is no mode and no sync point.

What it has instead is multiple result sets from one command, which is a different
thing wearing similar clothes:

```console runnable
$ mysql learner -e "select 1 as a; select 2 as b" 2>&1
a
1
b
2
```

Two result sets from one send, the same shape the asynchronous interface gave for a
multi-statement string here. That is the multi-statement capability negotiated in the
handshake, and like the string here it is one command the server runs in order -- not
several commands in flight.

Its row-at-a-time answer is a client flag rather than a call:

```console runnable
$ mysql learner --help 2>&1 | grep -E "^  -(q|n), --(quick|unbuffered)"; mysql learner -q -e "select id from (select 1 as id union all select 2) as s order by id" 2>&1
  -n, --unbuffered    Flush buffer after each query.
  -q, --quick         Don't cache result, print it row by row. This may slow
id
1
2
```

`--quick` is *don't cache result, print it row by row*, which is that library's
`mysql_use_result` in place of `mysql_store_result`: rows are read from the connection
as the program asks for them instead of being pulled into the client first. That is
`PQsetSingleRowMode` with a different name, and the help text names its cost in the
same breath -- it may slow the server down, because the connection stays busy while the
client decides.

`--unbuffered` is the other half, flushing the client's output after each query.

Its counters count commands, and commands are what it has instead of statements in
flight:

```console runnable
$ mysql learner -e "show session status like 'Com_select'" 2>&1; mysql learner -e "select 1 as a; select 2 as b; show session status like 'Com_select'" 2>&1 | tail -2
Variable_name	Value
Com_select	1
Variable_name	Value
Com_select	3
```

One select on a fresh connection reads `Com_select` as 1; two selects and then the same
reading give 3. Each `mysql -e` is a new session so the counter starts from nothing,
and every statement is one command whether or not anything was pipelined -- because
nothing can be.

And there is nothing to compile a client against in this node, which the lesson before
this one established and which still holds:

```console runnable
$ for X in mysql_config mariadb_config; do printf '%s %s\n' "$X" "$(command -v $X || echo MISSING)"; done; ls /usr/include/mysql/mysql.h 2>&1; ldd /usr/bin/mysql | grep -ic mysqlclient
mysql_config MISSING
mariadb_config MISSING
ls: cannot access '/usr/include/mysql/mysql.h': No such file or directory
0
```

Neither configuration program is on the path, the header is absent, and the client's
own linkage mentions its client library zero times because the library is built into
it. So the asynchronous C API that engine does have cannot be read here, and the
client's own flags are what there is.

## SQLite, where there is no round trip

The file based engine has no protocol, so there is no round trip to save and nothing to
pipeline. The whole of this lesson's subject is absent, and the absence is the reading.

```console runnable
$ sqlite3 :memory: "select sqlite_version() as version"; sqlite3 :memory: "select 1 as a; select 2 as b"
3.46.1
1
2
```

A version with no server running, and two statements in one call printing both answers
one after the other. There is no notion of a pending result, because the second
statement cannot begin until the first function call has returned.

What it does have is the row-at-a-time interface as its only interface:

```console runnable
$ sqlite3 :memory: "create table u (i int)" "insert into u values (1), (2), (3)" "select i from u" "select sql, busy, run from sqlite_stmt"
1
2
3
select sql, busy, run from sqlite_stmt|1|1
```

`sqlite3_prepare` compiles a statement and `sqlite3_step` returns one row per call, and
`sqlite_stmt` is the shell's view of the statements the connection currently holds. The
one row it reports is the query asking the question -- busy 1 and run 1, because it is
itself the statement in flight. There is no mode to turn on: what libpq calls
single-row mode is the only thing this engine has ever done.

The batching that does exist here is the transaction, because what a pipeline saves
across a network a transaction saves across a disk:

```console runnable
$ cd /home/learner/lab/apq && rm -f s.db && sqlite3 s.db "pragma journal_mode" "create table u (i int)" "begin; insert into u select value from generate_series(1, 1000); commit;" "select count(*) as rows from u" "pragma journal_mode"; ls s.db*
delete
1000
delete
s.db
```

The journal mode is `delete`, a thousand rows go in inside one `begin` and `commit`,
and the journal mode is still `delete` afterwards with one file on disk. Outside a
transaction each of those inserts would be its own transaction and its own journal
write and its own sync. The cost that pipeline mode attacks is latency on a wire; the
cost in its place here is a flush to a device, and the answer to it is the same shape:
do not stop between items.

Its concurrency is file locks and threads rather than connections:

```console runnable
$ sqlite3 :memory: "pragma compile_options" | grep -iE "thread" | tr "\n" " "; echo; sqlite3 :memory: "pragma compile_options" | wc -l
DEFAULT_WORKER_THREADS=0 MAX_WORKER_THREADS=8 MUTEX_PTHREADS THREADSAFE=1 
59
```

Four of its fifty-nine compile options mention threads, and that is the whole of the
question, because what the other two engines solve with a protocol this one solves
inside one process.

## The three engines side by side

This server has one protocol and three separate client-side answers built on it. The
asynchronous interface splits every blocking call into a send and a wait and changes
nothing on the wire. The row modes change how much of a result the library holds, and
change nothing on the wire either. Pipeline mode changes when the client stops waiting,
and turns n round trips into one, with a sync point as the recovery boundary and an
abort status for the statements a failure skipped -- and it needed no protocol change,
because the server was always willing to read messages that arrived without a `Sync`
between them.

The other server engine has a protocol that forbids it: one command, one whole reply,
*Commands out of sync* for a client that tries otherwise. It has multiple result sets
from one command, which looks similar and is not, and a row-at-a-time client flag that
is the same trade under another name.

The file based engine has no protocol, so it has no round trip and nothing to pipeline.
Its only interface is already one row per call, and the batching it needs is the
transaction.

What is the same is the question all three are answering, which is where a program is
allowed to wait. On a wire the cost is latency and the answer is to send more before
reading. On a disk the cost is a flush and the answer is a transaction. In memory
there is no cost and no answer is needed. The interface a library offers is a map of
where its waits are, and libpq's three answers are three different waits.

## Clearing up

```console runnable
$ cd /home/learner/lab/apq && pg_ctl -D pgd -m fast stop && cd /home/learner/lab && rm -rf apq && ls -A /home/learner/lab | wc -l
waiting for server to shut down.... done
server stopped
1
```

```console runnable
$ ps -eo args | grep "[p]ostgres -D" | wc -l; ps -eo args | grep -c "[p]ostgres"
1
9
```

The lab cluster is stopped and its folder is gone, with only the source file left in
the lab, and the course cluster's nine processes are the only ones still running.

```quiz
id: q-aq-which-one-saves-round-trips
question: The trace of three `PQsendQueryParams` calls read with `PQgetResult` was byte for byte identical to the trace of three `PQexecParams` calls. What does that establish?
options:
  - text: That the asynchronous interface buys control over waiting and not a single round trip, so only pipeline mode changes what the conversation costs
    correct: true
    explain: Both traces hold three `Sync` messages and three `ReadyForQuery` messages, because `PQexecParams` is `PQsendQueryParams` followed by `PQgetResult` and the wire cannot tell who called what. The pipeline trace of the same three statements holds one of each.
  - text: That the asynchronous interface is not actually asynchronous in this build
    why: It is. The program held the socket, called `PQisBusy` and `PQconsumeInput` itself and never blocked in libpq. Being asynchronous is about who waits, not about how many times.
  - text: That tracing suppresses the difference, since the trace is the library's own view
    why: The trace is the library's view of every message it wrote and read, and the `Sync` count is exactly what a round trip is. A packet capture would show the same three turnarounds.
  - text: That three statements always cost three round trips on this protocol
    why: The pipeline run sent the same twelve frontend messages with one `Sync` and took one round trip. The protocol never required a `Sync` between statements.
```
```quiz
id: q-aq-null-is-a-separator
question: In pipeline mode the program's reading loop treats a null from `PQgetResult` as a separator and keeps going, instead of stopping at the first one. Why?
options:
  - text: Because in pipeline mode null marks the end of one statement's results, not the end of everything, so stopping there would abandon every statement after the first
    correct: true
    explain: Outside pipeline mode a null means the send is finished. Inside it, each queued statement's results are terminated by a null and the next statement's results follow. The loop stops on the `PGRES_PIPELINE_SYNC` result instead, which is what marks the sync point.
  - text: Because `PQgetResult` returns null while the next result is still arriving
    why: That is what `PQisBusy` answers. A null from `PQgetResult` is never a please-wait; the library blocks or reports a result.
  - text: Because a null is how an aborted statement is reported
    why: An aborted statement gets a real result whose status is `PGRES_PIPELINE_ABORTED`. That is the point of having that status.
  - text: Because the sync result arrives before the statement results and null separates the two groups
    why: The sync result arrived last, as result number four after the three statement results. It marks the end of the pipeline up to that sync, not the beginning.
```
```quiz
id: q-aq-what-aborted-means
question: A pipeline of three statements whose second failed gave a third result with status `PGRES_PIPELINE_ABORTED`. What is that result saying?
options:
  - text: That the third statement was sent but never ran, because the error in the second aborted the pipeline up to the next sync point
    correct: true
    explain: By the time the client learned about the failure it had already written the third statement to the socket. The server discards the rest of the pipeline until it reaches a `Sync`, and the client gets one skipped result per statement so the results still line up one to one with what it sent.
  - text: That the third statement failed for the same reason as the second
    why: It did not run at all, so it has no error of its own. The failing result is the second one, with sqlstate `42703` and the message about a column that does not exist.
  - text: That the whole pipeline was rolled back, including the first statement
    why: The first statement's result is a normal `PGRES_TUPLES_OK` carrying its value. A pipeline is not a transaction unless the statements in it open one.
  - text: That the client must resend the third statement before the sync will complete
    why: The sync result arrived immediately after. Resending happens afterwards, in a new pipeline or after the sync, and the second half of the reading shows a fourth statement running normally.
```
```quiz
id: q-aq-what-a-sync-is-for
question: After the aborted pipeline's `PGRES_PIPELINE_SYNC` result, the pipeline status went from `PQ_PIPELINE_ABORTED` back to `PQ_PIPELINE_ON`. What does that make a sync point?
options:
  - text: A recovery boundary, which is what the abort stops at and what clears it, costing one round trip wherever it is placed
    correct: true
    explain: An error discards every queued statement up to the next sync and no further. So a program decides how much work one failure may take down with it by where it puts its syncs, and pays one round trip for each. The fourth statement sent after that sync ran normally and returned 4.
  - text: A commit, since the statements before it are durable afterwards
    why: Nothing in the reading opened a transaction. A sync ends the implicit transaction of each statement in the usual way, exactly as an ordinary statement's `Sync` does, and `PQpipelineSync` has no transactional meaning of its own.
  - text: A flush, since the results arrived right after it
    why: Flushing is `PQsendFlushRequest`, and the flush reading shows results arriving with no sync sent and the status still `PQ_PIPELINE_ON` afterwards. A flush moves bytes; a sync draws a line.
  - text: The end of pipeline mode, since the status returned to the ordinary one
    why: The status `PQ_PIPELINE_ON` is pipeline mode, not the ordinary one. Leaving is `PQexitPipelineMode`, which took the status to `PQ_PIPELINE_OFF`.
```
```quiz
id: q-aq-where-the-tag-is
question: In single-row mode the command tag `SELECT 5` was on the last result, which held no rows. In chunked mode it was on the last chunk, which held one row. Why the difference?
options:
  - text: In both cases the tag went on whichever result was being built when `CommandComplete` arrived, and that message comes after the data rows
    correct: true
    explain: In single-row mode every row had already been handed over by the time the tag arrived, so it went on a fresh zero-row result. In chunked mode the last chunk was still open with one row in it, so the tag went there and the final result was left with an empty tag.
  - text: Chunked mode attaches the tag to the chunk that completes the result and single-row mode does not attach it at all
    why: It does attach it, to result number six, whose tag reads `SELECT 5`. Both modes report the tag exactly once.
  - text: The tag counts rows, so it can only be on a result that holds some
    why: The single-row reading has it on a result holding none, and the chunked reading has the final zero-row result with an empty tag. What it counts is what the statement produced, not what that one result holds.
  - text: The two modes read different server messages, which is why the shapes differ
    why: The server sent exactly the same messages both times. The difference is entirely in how the library groups the rows it read.
```
```quiz
id: q-aq-why-sendquery-is-refused
question: A call to `PQsendQuery` in pipeline mode returned 0 with the message that it is not allowed there. What is the reason behind the refusal?
options:
  - text: It sends a simple `Query` message, which carries its own implicit transaction and its own `ReadyForQuery`, and a pipeline has nowhere to put either
    correct: true
    explain: A pipeline is built out of the extended query protocol's messages, which are the ones that can be sent without a `Sync` between them. A `Query` ends with a `ReadyForQuery` by definition, and that is the round trip pipeline mode exists to avoid.
  - text: It is a blocking call, like `PQexec`, so it cannot be used asynchronously
    why: It is the asynchronous send; `PQexec` is the blocking one and it is refused with a different message, about synchronous command execution functions.
  - text: It cannot take parameters, and a pipeline requires every statement to be parameterized
    why: The pipeline readings include statements with no parameters at all, sent with `PQsendQueryParams` and a parameter count of zero.
  - text: The refusal is advisory and the statement is still queued
    why: The return value is 0 and nothing was queued. The statement would have to be resent through one of the extended-query send functions.
```
```quiz
id: q-aq-the-log-cannot-tell
question: Three statements run as three separate calls and then the same three in one pipeline produced six execute lines in the log, and all six were identical. What follows from that?
options:
  - text: That a pipeline is a client-side decision about when to stop and wait, which is why it needed no protocol change and works against any version 3 server
    correct: true
    explain: The server reads the same `Parse`, `Bind`, `Describe` and `Execute` messages either way; the only difference is that no `Sync` arrived between them, which it was always allowed to accept. There is nothing for it to log differently.
  - text: That the server merges pipelined statements into one before logging them
    why: There are six lines for six statements. Nothing was merged, and each one was logged as it was parsed.
  - text: That `log_statement` is too coarse to show pipelining and a finer setting would
    why: No setting distinguishes them, because the distinction does not exist on the server side. `log_min_duration_statement` adds parameters and durations, not a pipeline marker.
  - text: That the pipelined statements were in fact sent one at a time by the library
    why: The trace of the same run holds twelve consecutive frontend messages with no backend message among them and a single `Sync`. They went out before anything was read.
```
```quiz
id: q-aq-setnonblocking-returns-zero
question: A call to `PQsetnonblocking(conn, 1)` returned 0, and the lesson calls that success. Why is that worth pointing out?
options:
  - text: Because the neighbouring functions use 1 for success and 0 for failure, so the same value means the opposite thing two lines apart
    correct: true
    explain: The calls `PQsendQuery`, `PQenterPipelineMode`, `PQpipelineSync` and `PQsetSingleRowMode` all return 1 on success and 0 on failure. `PQsetnonblocking` returns 0 on success and -1 on failure, and `PQisnonblocking` reading 1 afterwards is the independent confirmation that the mode is on.
  - text: Because 0 means the connection was already non-blocking and nothing was done
    why: The function `PQisnonblocking` read 0 before the call and 1 after it, so something was done. The return value does not report that distinction at all.
  - text: Because the call is advisory and 0 means the library will decide for itself
    why: The mode is a property of the connection from that point on, and the send functions behave differently under it. Nothing about it is advisory.
  - text: Because a non-zero return would have meant the number of bytes still buffered
    why: That is roughly what `PQflush` answers, as 0 for nothing left and 1 for more to send. `PQsetnonblocking` returns only success or failure.
```
```quiz
id: q-aq-mysql-quick
question: The other server engine's client has a `--quick` flag described as not caching the result and printing it row by row, with a warning that it may slow the server down. What is that the equivalent of?
options:
  - text: The single-row mode of this lesson, since both read rows from the connection as the program asks for them instead of pulling the whole result into the client first
    correct: true
    explain: In that library it is `mysql_use_result` in place of `mysql_store_result`. The cost is the same in both engines and the help text names it, since the connection stays busy while the client decides what to do with each row.
  - text: Pipeline mode, since both avoid waiting between statements
    why: It changes nothing about statements or waiting between them. That engine's protocol has no pipelining at all and answers a client that tries with the error about commands being out of sync.
  - text: The asynchronous interface, since the client is no longer blocked
    why: The client still blocks on each row. What changed is where the rows are held, not who waits.
  - text: The chunked rows mode, since it names a number of rows to fetch at a time
    why: It names no number. Chunked mode is the one that takes a count, and the flag is the row-at-a-time trade without one.
```

## What to remember

- The three answers are separate and only one of them changes the wire. The asynchronous interface changes who waits, the row modes change how much the library holds, and pipeline mode changes how many times the client stops.
- `PQconnectStart` and `PQconnectPoll` are `PQconnectdb` taken apart. The poll answers -- `PGRES_POLLING_WRITING`, then `PGRES_POLLING_READING`, then `PGRES_POLLING_OK` -- tell a program which event to register its descriptor for, and the connection statuses tell it what to show while it waits.
- `PQsocketPoll` is libpq's own one-socket wrapper over `select` or `poll`, with `PQgetCurrentTimeUSec` for the deadline it takes. They exist so a program driving a connection by hand need not write the platform code.
- A failed asynchronous connection ends with `PGRES_POLLING_FAILED` and `CONNECTION_BAD`, and is still a connection object holding a message that still has to be handed to `PQfinish`.
- `PQsendQuery` plus a loop of `PQisBusy`, `PQconsumeInput` and `PQgetResult` is `PQexec` with the waiting moved into the caller. The trace is identical, so nothing on the wire changed.
- `PQgetResult` is why the asynchronous interface sees every result of a multi-statement send and `PQexec` sees only the last. psql prints both answers to a two-statement `-c` because psql uses this interface, not because it does anything clever.
- `PQsetSingleRowMode` is called after the send and before the first `PQgetResult`, and makes `PQgetResult` return one `PGRES_SINGLE_TUPLE` result per row and then a final zero-row `PGRES_TUPLES_OK`. A thousand rows are a thousand results and the client never holds more than one.
- A query that matches nothing in single-row mode produces the final result and no single-tuple result at all, which is the case a loop assuming at least one row gets wrong.
- `PQsetChunkedRowsMode` is the same with a count, giving that many rows per result. A chunk size larger than the result is one chunk, not an error.
- The command tag lands on whichever result was open when `CommandComplete` arrived. In single-row mode that is the final zero-row result; in chunked mode it is the last chunk, and the final result's tag is empty.
- Neither row mode reduces what crosses the wire by one byte. The server sent the same `DataRow` messages; only the client's memory changed.
- `PQsetnonblocking` is the sending side, and it returns 0 for success where its neighbours return 1. `PQflush` returns 0 when nothing is left to send, and a small statement never makes it return anything else.
- Pipeline mode is `PQenterPipelineMode`, then send functions that queue and never wait, then `PQpipelineSync`, then results in order with a `PGRES_PIPELINE_SYNC` result marking the sync point, then `PQexitPipelineMode`.
- In pipeline mode `PQgetResult` returns null between one statement's results and the next, so the reading loop treats null as a separator and stops on the sync result instead.
- The saving is in the `Sync` count and nowhere else. Three statements as three calls trace thirty-three lines with three `Sync` and three `ReadyForQuery`; the same three pipelined trace twenty-nine lines with one of each.
- Ten statements are ten round trips as ten calls and one round trip as one pipeline. The cost of n statements is n round trips without a pipeline and one with one, and the saving grows with n without limit.
- An error aborts the rest of the pipeline up to the next sync. The failing statement gets its real error, every statement after it gets a `PGRES_PIPELINE_ABORTED` result saying it never ran, and the sync result clears the abort.
- So a sync point is a recovery boundary and not a flush or a commit. Where a program puts its syncs is how it decides how much work one failure may take down with it, at one round trip each.
- `PQsendFlushRequest` gets results back without ending the pipeline -- the status stays `PQ_PIPELINE_ON` afterwards. `PQsendPipelineSync` queues a sync without flushing, leaving the write to the caller.
- Pipeline mode refuses `PQexec` because a synchronous call cannot have answers queued behind other answers, refuses `PQexitPipelineMode` while busy because leaving would strand results, and refuses `PQsendQuery` because a simple `Query` message carries its own `ReadyForQuery`.
- `PQenterPipelineMode` is idempotent, returning 1 whether or not the connection was already in the mode, so a wrapper need not track it.
- psql drives the whole interface with `\startpipeline`, `\bind`, `\bind_named`, `\sendpipeline`, `\syncpipeline`, `\flushrequest`, `\getresults` and `\endpipeline`, which is the cheapest way to see a pipeline without writing C.
- The server log cannot tell a pipeline from the same statements sent separately. Six statements gave six identical execute lines, because from the server's side a pipeline is the same messages arriving without a `Sync` between them.
- That is why pipeline mode needed no protocol change and works against any server speaking version 3. It is a client-side decision about when to stop and wait.
- The other server engine's protocol forbids pipelining -- one command, one whole reply, and the error about commands being out of sync for a client that tries otherwise. Its multiple result sets from one command look similar and are not.
- Its `--quick` flag is `mysql_use_result` in place of `mysql_store_result`, which is single-row mode under another name, and its help text names the cost, since the connection stays busy while the client decides.
- The file based engine has no protocol, so there is no round trip and nothing to pipeline. Its only interface is one row per `sqlite3_step`, so what libpq calls single-row mode is the only thing that engine has ever done.
- The batching that exists there is the transaction, because what a pipeline saves across a network a transaction saves across a disk. The cost changes from latency on a wire to a flush to a device, and the answer has the same shape.
- All three interfaces answer one question, which is where a program is allowed to wait. The interface a library offers is a map of where its waits are.

## Practical tasks

```task
id: p-aq-driving-a-connection-and-a-result
title: "Driving a connection and a result"
folder: /home/learner/lab/aq-t1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/aq-t1
  cd /home/learner/lab/aq-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f conn.txt rows.txt chunks.txt modes.txt aq initdb.log lab.log lab2.log s.txt s.db tr-exec.txt tr-pipe.txt tr-e10.txt tr-p10.txt tr-async.txt
  cat > aq.c <<'CEOF'
  /* aq.c -- the asynchronous and pipeline interfaces of libpq.
   *
   * modes:
   *   version
   *   connect   <conninfo>
   *   async     <conninfo> <sql>
   *   single    <conninfo> <sql>
   *   chunk     <conninfo> <sql> <n>
   *   pipe      <conninfo> <n>
   *   pipeerr   <conninfo>
   *   pipeflush <conninfo>
   *   nonblock  <conninfo> <sql>
   *   trace     <conninfo> <n> <exec|async|pipe> <path>
   *   refuse    <conninfo>
   *
   * every line it prints on stdout begins with "= ".
   */
  #include <stdio.h>
  #include <stdlib.h>
  #include <string.h>
  #include <libpq-fe.h>
  static const char *tf(int b)
  {
      return b ? "yes" : "no";
  }
  static const char *polling_name(PostgresPollingStatusType p)
  {
      switch (p) {
      case PGRES_POLLING_FAILED:
          return "PGRES_POLLING_FAILED";
      case PGRES_POLLING_READING:
          return "PGRES_POLLING_READING";
      case PGRES_POLLING_WRITING:
          return "PGRES_POLLING_WRITING";
      case PGRES_POLLING_OK:
          return "PGRES_POLLING_OK";
      default:
          return "PGRES_POLLING_ACTIVE";
      }
  }
  static const char *conn_name(ConnStatusType s)
  {
      switch (s) {
      case CONNECTION_OK:
          return "CONNECTION_OK";
      case CONNECTION_BAD:
          return "CONNECTION_BAD";
      case CONNECTION_STARTED:
          return "CONNECTION_STARTED";
      case CONNECTION_MADE:
          return "CONNECTION_MADE";
      case CONNECTION_AWAITING_RESPONSE:
          return "CONNECTION_AWAITING_RESPONSE";
      case CONNECTION_AUTH_OK:
          return "CONNECTION_AUTH_OK";
      case CONNECTION_SSL_STARTUP:
          return "CONNECTION_SSL_STARTUP";
      case CONNECTION_NEEDED:
          return "CONNECTION_NEEDED";
      case CONNECTION_CHECK_WRITABLE:
          return "CONNECTION_CHECK_WRITABLE";
      case CONNECTION_CONSUME:
          return "CONNECTION_CONSUME";
      case CONNECTION_GSS_STARTUP:
          return "CONNECTION_GSS_STARTUP";
      case CONNECTION_CHECK_TARGET:
          return "CONNECTION_CHECK_TARGET";
      case CONNECTION_CHECK_STANDBY:
          return "CONNECTION_CHECK_STANDBY";
      case CONNECTION_ALLOCATED:
          return "CONNECTION_ALLOCATED";
      case CONNECTION_AUTHENTICATING:
          return "CONNECTION_AUTHENTICATING";
      default:
          return "CONNECTION_OTHER";
      }
  }
  static const char *pipe_name(PGconn *c)
  {
      switch (PQpipelineStatus(c)) {
      case PQ_PIPELINE_OFF:
          return "PQ_PIPELINE_OFF";
      case PQ_PIPELINE_ON:
          return "PQ_PIPELINE_ON";
      case PQ_PIPELINE_ABORTED:
          return "PQ_PIPELINE_ABORTED";
      default:
          return "PQ_PIPELINE_OTHER";
      }
  }
  /* one line for the shape of a result, with the first value when there is one */
  static void res1(const char *tag, int n, PGresult *r)
  {
      ExecStatusType s = PQresultStatus(r);
      printf("= %s result %d %s, %d rows, %d columns, tag '%s'\n",
             tag, n, PQresStatus(s), PQntuples(r), PQnfields(r), PQcmdStatus(r));
      if (PQntuples(r) > 0 && PQnfields(r) > 0)
          printf("= %s result %d first value '%s'\n", tag, n, PQgetvalue(r, 0, 0));
      if (s == PGRES_FATAL_ERROR) {
          const char *code = PQresultErrorField(r, PG_DIAG_SQLSTATE);
          const char *msg = PQresultErrorField(r, PG_DIAG_MESSAGE_PRIMARY);
          printf("= %s result %d sqlstate %s, message %s\n",
                 tag, n, code ? code : "<null>", msg ? msg : "<null>");
      }
  }
  /* read every result of one non-pipelined send, printing each */
  static int drain(PGconn *c, const char *tag, int verbose)
  {
      PGresult *r;
      int n = 0;
      while ((r = PQgetResult(c)) != NULL) {
          n++;
          if (verbose)
              res1(tag, n, r);
          PQclear(r);
      }
      printf("= %s PQgetResult returned null after %d results\n", tag, n);
      return n;
  }
  /* wait until the socket has something to read */
  static void wait_read(PGconn *c)
  {
      int sock = PQsocket(c);
      if (sock >= 0)
          PQsocketPoll(sock, 1, 0, -1);
  }
  static PGconn *open_conn(const char *info)
  {
      PGconn *c = PQconnectdb(info);
      if (PQstatus(c) != CONNECTION_OK) {
          printf("= status %s\n", conn_name(PQstatus(c)));
          printf("= error %s", PQerrorMessage(c));
          PQfinish(c);
          return NULL;
      }
      return c;
  }
  /* --- the modes ------------------------------------------------------- */
  static int do_connect(const char *info)
  {
      char polls[512] = "";
      char conns[512] = "";
      PGconn *c = PQconnectStart(info);
      PostgresPollingStatusType p;
      int guard = 0;
      if (c == NULL) {
          printf("= PQconnectStart returned nothing\n");
          return 1;
      }
      printf("= PQconnectStart returned a connection\n");
      printf("= first status %s\n", conn_name(PQstatus(c)));
      if (PQstatus(c) == CONNECTION_BAD) {
          printf("= error %s", PQerrorMessage(c));
          PQfinish(c);
          return 1;
      }
      snprintf(conns, sizeof(conns), "%s", conn_name(PQstatus(c)));
      for (;;) {
          p = PQconnectPoll(c);
          if (strstr(polls, polling_name(p)) == NULL) {
              if (polls[0] != '\0')
                  strncat(polls, " ", sizeof(polls) - strlen(polls) - 1);
              strncat(polls, polling_name(p), sizeof(polls) - strlen(polls) - 1);
          }
          if (strstr(conns, conn_name(PQstatus(c))) == NULL) {
              strncat(conns, " ", sizeof(conns) - strlen(conns) - 1);
              strncat(conns, conn_name(PQstatus(c)), sizeof(conns) - strlen(conns) - 1);
          }
          if (p == PGRES_POLLING_OK || p == PGRES_POLLING_FAILED)
              break;
          if (++guard > 200)
              break;
          if (p == PGRES_POLLING_READING)
              PQsocketPoll(PQsocket(c), 1, 0, -1);
          else if (p == PGRES_POLLING_WRITING)
              PQsocketPoll(PQsocket(c), 0, 1, -1);
      }
      printf("= poll answers seen %s\n", polls);
      printf("= connection statuses seen %s\n", conns);
      printf("= last poll answer %s\n", polling_name(p));
      printf("= final status %s\n", conn_name(PQstatus(c)));
      printf("= socket a real descriptor %s\n", tf(PQsocket(c) >= 0));
      if (PQstatus(c) != CONNECTION_OK)
          printf("= error %s", PQerrorMessage(c));
      PQfinish(c);
      return 0;
  }
  static int do_async(const char *info, const char *sql)
  {
      PGconn *c = open_conn(info);
      int busy_seen = 0;
      if (c == NULL)
          return 1;
      printf("= PQsendQuery returned %d\n", PQsendQuery(c, sql));
      printf("= socket a real descriptor %s\n", tf(PQsocket(c) >= 0));
      while (PQisBusy(c)) {
          busy_seen = 1;
          wait_read(c);
          if (!PQconsumeInput(c)) {
              printf("= PQconsumeInput failed %s", PQerrorMessage(c));
              break;
          }
      }
      printf("= the program waited on the socket at least once %s\n", tf(busy_seen));
      printf("= PQisBusy now %d\n", PQisBusy(c));
      drain(c, "async", 1);
      printf("= transaction status %s\n",
             PQtransactionStatus(c) == PQTRANS_IDLE ? "PQTRANS_IDLE" : "PQTRANS_OTHER");
      PQfinish(c);
      return 0;
  }
  static int do_single(const char *info, const char *sql)
  {
      PGconn *c = open_conn(info);
      PGresult *r;
      int n = 0;
      if (c == NULL)
          return 1;
      printf("= PQsendQuery returned %d\n", PQsendQuery(c, sql));
      printf("= PQsetSingleRowMode returned %d\n", PQsetSingleRowMode(c));
      while ((r = PQgetResult(c)) != NULL) {
          n++;
          res1("single", n, r);
          PQclear(r);
      }
      printf("= single PQgetResult returned null after %d results\n", n);
      PQfinish(c);
      return 0;
  }
  static int do_chunk(const char *info, const char *sql, int k)
  {
      PGconn *c = open_conn(info);
      PGresult *r;
      int n = 0;
      if (c == NULL)
          return 1;
      printf("= PQsendQuery returned %d\n", PQsendQuery(c, sql));
      printf("= PQsetChunkedRowsMode(%d) returned %d\n", k, PQsetChunkedRowsMode(c, k));
      while ((r = PQgetResult(c)) != NULL) {
          n++;
          res1("chunk", n, r);
          PQclear(r);
      }
      printf("= chunk PQgetResult returned null after %d results\n", n);
      PQfinish(c);
      return 0;
  }
  /* read results in pipeline mode until the sync point, treating null as a separator */
  static int pipe_drain(PGconn *c, const char *tag, int status_after)
  {
      int n = 0, nulls = 0;
      for (;;) {
          PGresult *r = PQgetResult(c);
          if (r == NULL) {
              if (++nulls > 64)
                  break;
              continue;
          }
          n++;
          res1(tag, n, r);
          if (status_after)
              printf("= %s pipeline status after result %d %s\n", tag, n, pipe_name(c));
          if (PQresultStatus(r) == PGRES_PIPELINE_SYNC) {
              PQclear(r);
              break;
          }
          PQclear(r);
      }
      printf("= %s read %d results up to the sync\n", tag, n);
      return n;
  }
  static int do_pipe(const char *info, int k)
  {
      PGconn *c = open_conn(info);
      int i, sent = 0;
      const char *sql = "select $1::int * 10 as ten_times";
      if (c == NULL)
          return 1;
      printf("= pipeline status before %s\n", pipe_name(c));
      printf("= PQenterPipelineMode returned %d\n", PQenterPipelineMode(c));
      printf("= pipeline status inside %s\n", pipe_name(c));
      for (i = 1; i <= k; i++) {
          char buf[16];
          const char *vals[1];
          snprintf(buf, sizeof(buf), "%d", i);
          vals[0] = buf;
          if (PQsendQueryParams(c, sql, 1, NULL, vals, NULL, NULL, 0))
              sent++;
      }
      printf("= sent %d queries with no result read\n", sent);
      printf("= PQpipelineSync returned %d\n", PQpipelineSync(c));
      pipe_drain(c, "pipe", 0);
      printf("= PQexitPipelineMode returned %d\n", PQexitPipelineMode(c));
      printf("= pipeline status after %s\n", pipe_name(c));
      PQfinish(c);
      return 0;
  }
  static int do_pipeerr(const char *info)
  {
      PGconn *c = open_conn(info);
      const char *sqls[3] = {
          "select 1 as first",
          "select nosuch from pg_class",
          "select 3 as third"
      };
      int i;
      if (c == NULL)
          return 1;
      printf("= PQenterPipelineMode returned %d\n", PQenterPipelineMode(c));
      for (i = 0; i < 3; i++)
          PQsendQueryParams(c, sqls[i], 0, NULL, NULL, NULL, NULL, 0);
      printf("= three queries sent, the second of them bad\n");
      printf("= PQpipelineSync returned %d\n", PQpipelineSync(c));
      pipe_drain(c, "err", 1);
      printf("= pipeline status after the sync %s\n", pipe_name(c));
      PQsendQueryParams(c, "select 4 as fourth", 0, NULL, NULL, NULL, NULL, 0);
      printf("= PQpipelineSync returned %d\n", PQpipelineSync(c));
      pipe_drain(c, "again", 0);
      printf("= PQexitPipelineMode returned %d\n", PQexitPipelineMode(c));
      PQfinish(c);
      return 0;
  }
  static int do_pipeflush(const char *info)
  {
      PGconn *c = open_conn(info);
      PGresult *r;
      if (c == NULL)
          return 1;
      printf("= PQenterPipelineMode returned %d\n", PQenterPipelineMode(c));
      PQsendQueryParams(c, "select 7 as seven", 0, NULL, NULL, NULL, NULL, 0);
      printf("= PQsendFlushRequest returned %d\n", PQsendFlushRequest(c));
      printf("= PQflush returned %d\n", PQflush(c));
      while (PQisBusy(c)) {
          wait_read(c);
          if (!PQconsumeInput(c))
              break;
      }
      r = PQgetResult(c);
      if (r != NULL) {
          res1("flush", 1, r);
          PQclear(r);
      }
      printf("= pipeline status with no sync sent %s\n", pipe_name(c));
      printf("= PQsendPipelineSync returned %d\n", PQsendPipelineSync(c));
      printf("= PQflush returned %d\n", PQflush(c));
      pipe_drain(c, "flush", 0);
      printf("= PQexitPipelineMode returned %d\n", PQexitPipelineMode(c));
      PQfinish(c);
      return 0;
  }
  static int do_nonblock(const char *info, const char *sql)
  {
      PGconn *c = open_conn(info);
      if (c == NULL)
          return 1;
      printf("= PQisnonblocking before %d\n", PQisnonblocking(c));
      printf("= PQsetnonblocking(1) returned %d\n", PQsetnonblocking(c, 1));
      printf("= PQisnonblocking after %d\n", PQisnonblocking(c));
      printf("= PQsendQuery returned %d\n", PQsendQuery(c, sql));
      printf("= PQflush returned %d\n", PQflush(c));
      while (PQisBusy(c)) {
          wait_read(c);
          if (!PQconsumeInput(c))
              break;
      }
      drain(c, "nonblock", 1);
      printf("= PQsetnonblocking(0) returned %d\n", PQsetnonblocking(c, 0));
      printf("= PQisnonblocking back to %d\n", PQisnonblocking(c));
      PQfinish(c);
      return 0;
  }
  static int do_trace(const char *info, int k, const char *mode, const char *path)
  {
      PGconn *c = open_conn(info);
      FILE *f;
      int i, results = 0;
      const char *sql = "select $1::int as n";
      if (c == NULL)
          return 1;
      f = fopen(path, "w");
      if (f == NULL) {
          printf("= could not open the trace file\n");
          PQfinish(c);
          return 1;
      }
      PQtrace(c, f);
      PQsetTraceFlags(c, PQTRACE_SUPPRESS_TIMESTAMPS | PQTRACE_REGRESS_MODE);
      if (strcmp(mode, "exec") == 0) {
          for (i = 1; i <= k; i++) {
              char buf[16];
              const char *vals[1];
              PGresult *r;
              snprintf(buf, sizeof(buf), "%d", i);
              vals[0] = buf;
              r = PQexecParams(c, sql, 1, NULL, vals, NULL, NULL, 0);
              if (r != NULL) {
                  results++;
                  PQclear(r);
              }
          }
      } else if (strcmp(mode, "async") == 0) {
          for (i = 1; i <= k; i++) {
              char buf[16];
              const char *vals[1];
              PGresult *r;
              snprintf(buf, sizeof(buf), "%d", i);
              vals[0] = buf;
              PQsendQueryParams(c, sql, 1, NULL, vals, NULL, NULL, 0);
              while ((r = PQgetResult(c)) != NULL) {
                  results++;
                  PQclear(r);
              }
          }
      } else {
          PGresult *r;
          int nulls = 0;
          PQenterPipelineMode(c);
          for (i = 1; i <= k; i++) {
              char buf[16];
              const char *vals[1];
              snprintf(buf, sizeof(buf), "%d", i);
              vals[0] = buf;
              PQsendQueryParams(c, sql, 1, NULL, vals, NULL, NULL, 0);
          }
          PQpipelineSync(c);
          for (;;) {
              r = PQgetResult(c);
              if (r == NULL) {
                  if (++nulls > 64)
                      break;
                  continue;
              }
              results++;
              if (PQresultStatus(r) == PGRES_PIPELINE_SYNC) {
                  PQclear(r);
                  break;
              }
              PQclear(r);
          }
          PQexitPipelineMode(c);
      }
      PQuntrace(c);
      fclose(f);
      printf("= mode %s, %d statements, %d results\n", mode, k, results);
      PQfinish(c);
      return 0;
  }
  static int do_refuse(const char *info)
  {
      PGconn *c = open_conn(info);
      PGresult *r;
      if (c == NULL)
          return 1;
      printf("= PQenterPipelineMode returned %d\n", PQenterPipelineMode(c));
      r = PQexec(c, "select 1");
      printf("= PQexec in pipeline mode status %s\n", PQresStatus(PQresultStatus(r)));
      printf("= PQexec in pipeline mode said %s", PQerrorMessage(c));
      PQclear(r);
      PQsendQueryParams(c, "select 1 as one", 0, NULL, NULL, NULL, NULL, 0);
      printf("= PQexitPipelineMode with a query pending returned %d\n", PQexitPipelineMode(c));
      printf("= and said %s", PQerrorMessage(c));
      PQpipelineSync(c);
      pipe_drain(c, "refuse", 0);
      printf("= PQexitPipelineMode once the results are read returned %d\n", PQexitPipelineMode(c));
      printf("= PQenterPipelineMode twice: first %d", PQenterPipelineMode(c));
      printf(", again %d\n", PQenterPipelineMode(c));
      printf("= PQsetSingleRowMode with nothing sent returned %d\n", PQsetSingleRowMode(c));
      printf("= PQsendQuery in pipeline mode returned %d\n", PQsendQuery(c, "select 1"));
      printf("= and said %s", PQerrorMessage(c));
      PQexitPipelineMode(c);
      PQfinish(c);
      return 0;
  }
  int main(int argc, char **argv)
  {
      if (argc < 2) {
          fprintf(stderr, "usage: aq <mode> [args]\n");
          return 2;
      }
      if (strcmp(argv[1], "version") == 0) {
          printf("= PQlibVersion %d\n", PQlibVersion());
          return 0;
      }
      if (argc < 3) {
          fprintf(stderr, "usage: aq <mode> <conninfo> [args]\n");
          return 2;
      }
      if (strcmp(argv[1], "connect") == 0)
          return do_connect(argv[2]);
      if (strcmp(argv[1], "async") == 0 && argc >= 4)
          return do_async(argv[2], argv[3]);
      if (strcmp(argv[1], "single") == 0 && argc >= 4)
          return do_single(argv[2], argv[3]);
      if (strcmp(argv[1], "chunk") == 0 && argc >= 5)
          return do_chunk(argv[2], argv[3], atoi(argv[4]));
      if (strcmp(argv[1], "pipe") == 0 && argc >= 4)
          return do_pipe(argv[2], atoi(argv[3]));
      if (strcmp(argv[1], "pipeerr") == 0)
          return do_pipeerr(argv[2]);
      if (strcmp(argv[1], "pipeflush") == 0)
          return do_pipeflush(argv[2]);
      if (strcmp(argv[1], "nonblock") == 0 && argc >= 4)
          return do_nonblock(argv[2], argv[3]);
      if (strcmp(argv[1], "trace") == 0 && argc >= 6)
          return do_trace(argv[2], atoi(argv[3]), argv[4], argv[5]);
      if (strcmp(argv[1], "refuse") == 0)
          return do_refuse(argv[2]);
      fprintf(stderr, "unknown mode or missing arguments\n");
      return 2;
  }
  CEOF
goal: |
  Build the program, drive a connection and a result by hand, and read the two row modes.
  
  Write four files in this folder.
  
  In `conn.txt`: the port, the library version, the whole of what `connect` reports for a
  good connection and for a database that does not exist, the whole of what `async`
  reports for one statement, and the result lines only for three statements sent as one
  string.
  
  In `rows.txt`: the whole of what `single` reports for the five row table and for a
  query that matches nothing; then, for the thousand row table, how many single tuple
  results came back and the last two lines of that run.
  
  In `chunks.txt`: the whole of what `chunk` reports at a chunk size of two, the result
  lines only at a chunk size of ten, and the whole of what `nonblock` reports.
  
  In `modes.txt`: the program's own list of modes out of the comment at the top of its
  source; the header lines for the three connect functions and the socket poll function;
  and the header lines for the two row modes and their two result statuses.
  
hints:
  - 'The program''s modes are listed in the comment at the top of `aq.c`, one per line after a star and three spaces.'
  - 'A connection that fails still prints its error, so `connect` against a database that is not there is one command and not two.'
  - 'The thousand row run is too long to keep, so send it to a file of your own and read two numbers out of it.'
  - 'The header is at the path `pg_config --includedir` prints, under `postgresql/libpq-fe.h`.'
solution: |
  cd /home/learner/lab/aq-t1
  W=/home/learner/lab/aq-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 6144" "unix_socket_directories = '$W'" "listen_addresses = '127.0.0.1'" "log_line_prefix = ''" "autovacuum = off" "log_statement = 'all'" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 6144 -d postgres -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 6144 -d postgres"
  C="host=127.0.0.1 port=6144 dbname=postgres user=learner sslmode=disable"
  gcc -O2 -Wall -o aq aq.c -I"$(pg_config --includedir)" -lpq && echo "compiled with no warnings" >> conn.txt
  $Q -q -c "create table t (id int primary key, name text)" -c "insert into t select i, 'row ' || i from generate_series(1, 5) as i"
  $Q -q -c "create table b (id int primary key, name text)" -c "insert into b select i, 'row ' || i from generate_series(1, 1000) as i"
  $Q -tAc "select current_setting('port') as the_port" >> conn.txt
  ./aq version >> conn.txt
  ./aq connect "$C" >> conn.txt
  ./aq connect "host=127.0.0.1 port=6144 dbname=nosuch user=learner sslmode=disable" >> conn.txt
  ./aq async "$C" "select 1 as a" >> conn.txt
  ./aq async "$C" "select 1 as a; select 2 as b; select 3 as c" | grep -E "^= async result" >> conn.txt
  ./aq single "$C" "select id, name from t order by id" >> rows.txt
  ./aq single "$C" "select id, name from t where id > 99" >> rows.txt
  ./aq single "$C" "select id, name from b order by id" > s.txt
  grep -c "PGRES_SINGLE_TUPLE" s.txt >> rows.txt
  tail -2 s.txt >> rows.txt
  ./aq chunk "$C" "select id, name from t order by id" 2 >> chunks.txt
  ./aq chunk "$C" "select id, name from t order by id" 10 | grep -E "^= chunk result" >> chunks.txt
  ./aq nonblock "$C" "select 1 as one" >> chunks.txt
  grep -E "^ \\*   [a-z]" aq.c | sed -E "s/^ \\*   //" >> modes.txt
  grep -nE "PQconnectStart|PQconnectPoll\\(|PQconnectdb\\(|PQsocketPoll\\(" /usr/include/postgresql/libpq-fe.h | sed -E "s/[[:space:]]+/ /g" >> modes.txt
  grep -nE "PGRES_SINGLE_TUPLE|PGRES_TUPLES_CHUNK|PQsetSingleRowMode|PQsetChunkedRowsMode" /usr/include/postgresql/libpq-fe.h | sed -E "s/[[:space:]]+/ /g" >> modes.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "a connection and a send"
    run: cd /home/learner/lab/aq-t1 && test -s conn.txt && cat conn.txt
    expect: |
      compiled with no warnings
      6144
      = PQlibVersion 180006
      = PQconnectStart returned a connection
      = first status CONNECTION_STARTED
      = poll answers seen PGRES_POLLING_WRITING PGRES_POLLING_READING PGRES_POLLING_OK
      = connection statuses seen CONNECTION_STARTED CONNECTION_MADE CONNECTION_AWAITING_RESPONSE CONNECTION_OK
      = last poll answer PGRES_POLLING_OK
      = final status CONNECTION_OK
      = socket a real descriptor yes
      = PQconnectStart returned a connection
      = first status CONNECTION_STARTED
      = poll answers seen PGRES_POLLING_WRITING PGRES_POLLING_READING PGRES_POLLING_FAILED
      = connection statuses seen CONNECTION_STARTED CONNECTION_MADE CONNECTION_AWAITING_RESPONSE CONNECTION_BAD
      = last poll answer PGRES_POLLING_FAILED
      = final status CONNECTION_BAD
      = socket a real descriptor yes
      = error connection to server at "127.0.0.1", port 6144 failed: FATAL:  database "nosuch" does not exist
      = PQsendQuery returned 1
      = socket a real descriptor yes
      = the program waited on the socket at least once yes
      = PQisBusy now 0
      = async result 1 PGRES_TUPLES_OK, 1 rows, 1 columns, tag 'SELECT 1'
      = async result 1 first value '1'
      = async PQgetResult returned null after 1 results
      = transaction status PQTRANS_IDLE
      = async result 1 PGRES_TUPLES_OK, 1 rows, 1 columns, tag 'SELECT 1'
      = async result 1 first value '1'
      = async result 2 PGRES_TUPLES_OK, 1 rows, 1 columns, tag 'SELECT 1'
      = async result 2 first value '2'
      = async result 3 PGRES_TUPLES_OK, 1 rows, 1 columns, tag 'SELECT 1'
      = async result 3 first value '3'
  - name: "a row at a time"
    run: cd /home/learner/lab/aq-t1 && test -s rows.txt && cat rows.txt
    expect: |
      = PQsendQuery returned 1
      = PQsetSingleRowMode returned 1
      = single result 1 PGRES_SINGLE_TUPLE, 1 rows, 2 columns, tag ''
      = single result 1 first value '1'
      = single result 2 PGRES_SINGLE_TUPLE, 1 rows, 2 columns, tag ''
      = single result 2 first value '2'
      = single result 3 PGRES_SINGLE_TUPLE, 1 rows, 2 columns, tag ''
      = single result 3 first value '3'
      = single result 4 PGRES_SINGLE_TUPLE, 1 rows, 2 columns, tag ''
      = single result 4 first value '4'
      = single result 5 PGRES_SINGLE_TUPLE, 1 rows, 2 columns, tag ''
      = single result 5 first value '5'
      = single result 6 PGRES_TUPLES_OK, 0 rows, 2 columns, tag 'SELECT 5'
      = single PQgetResult returned null after 6 results
      = PQsendQuery returned 1
      = PQsetSingleRowMode returned 1
      = single result 1 PGRES_TUPLES_OK, 0 rows, 2 columns, tag 'SELECT 0'
      = single PQgetResult returned null after 1 results
      1000
      = single result 1001 PGRES_TUPLES_OK, 0 rows, 2 columns, tag 'SELECT 1000'
      = single PQgetResult returned null after 1001 results
  - name: "chunks, and not waiting to write"
    run: cd /home/learner/lab/aq-t1 && test -s chunks.txt && cat chunks.txt
    expect: |
      = PQsendQuery returned 1
      = PQsetChunkedRowsMode(2) returned 1
      = chunk result 1 PGRES_TUPLES_CHUNK, 2 rows, 2 columns, tag ''
      = chunk result 1 first value '1'
      = chunk result 2 PGRES_TUPLES_CHUNK, 2 rows, 2 columns, tag ''
      = chunk result 2 first value '3'
      = chunk result 3 PGRES_TUPLES_CHUNK, 1 rows, 2 columns, tag 'SELECT 5'
      = chunk result 3 first value '5'
      = chunk result 4 PGRES_TUPLES_OK, 0 rows, 2 columns, tag ''
      = chunk PQgetResult returned null after 4 results
      = chunk result 1 PGRES_TUPLES_CHUNK, 5 rows, 2 columns, tag 'SELECT 5'
      = chunk result 1 first value '1'
      = chunk result 2 PGRES_TUPLES_OK, 0 rows, 2 columns, tag ''
      = PQisnonblocking before 0
      = PQsetnonblocking(1) returned 0
      = PQisnonblocking after 1
      = PQsendQuery returned 1
      = PQflush returned 0
      = nonblock result 1 PGRES_TUPLES_OK, 1 rows, 1 columns, tag 'SELECT 1'
      = nonblock result 1 first value '1'
      = nonblock PQgetResult returned null after 1 results
      = PQsetnonblocking(0) returned 0
      = PQisnonblocking back to 0
  - name: "the modes and the header"
    run: cd /home/learner/lab/aq-t1 && test -s modes.txt && cat modes.txt
    expect: |
      version
      connect   <conninfo>
      async     <conninfo> <sql>
      single    <conninfo> <sql>
      chunk     <conninfo> <sql> <n>
      pipe      <conninfo> <n>
      pipeerr   <conninfo>
      pipeflush <conninfo>
      nonblock  <conninfo> <sql>
      trace     <conninfo> <n> <exec|async|pipe> <path>
      refuse    <conninfo>
      325:extern PGconn *PQconnectStart(const char *conninfo);
      326:extern PGconn *PQconnectStartParams(const char *const *keywords,
      328:extern PostgresPollingStatusType PQconnectPoll(PGconn *conn);
      331:extern PGconn *PQconnectdb(const char *conninfo);
      712:extern int PQsocketPoll(int sock, int forRead, int forWrite,
      51:/* Indicates presence of PQsetChunkedRowsMode, PGRES_TUPLES_CHUNK */
      138: PGRES_SINGLE_TUPLE, /* single tuple from larger resultset */
      142: PGRES_TUPLES_CHUNK /* chunk of tuples from larger resultset */
      528:extern int PQsetSingleRowMode(PGconn *conn);
      529:extern int PQsetChunkedRowsMode(PGconn *conn, int chunkSize);
```

```task
id: p-aq-the-pipeline-and-its-round-trips
title: "The pipeline and its round trips"
folder: /home/learner/lab/aq-t2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/aq-t2
  cd /home/learner/lab/aq-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f pipe.txt trace.txt saving.txt log.txt aq initdb.log lab.log lab2.log s.txt s.db tr-exec.txt tr-pipe.txt tr-e10.txt tr-p10.txt tr-async.txt
  cat > aq.c <<'CEOF'
  /* aq.c -- the asynchronous and pipeline interfaces of libpq.
   *
   * modes:
   *   version
   *   connect   <conninfo>
   *   async     <conninfo> <sql>
   *   single    <conninfo> <sql>
   *   chunk     <conninfo> <sql> <n>
   *   pipe      <conninfo> <n>
   *   pipeerr   <conninfo>
   *   pipeflush <conninfo>
   *   nonblock  <conninfo> <sql>
   *   trace     <conninfo> <n> <exec|async|pipe> <path>
   *   refuse    <conninfo>
   *
   * every line it prints on stdout begins with "= ".
   */
  #include <stdio.h>
  #include <stdlib.h>
  #include <string.h>
  #include <libpq-fe.h>
  static const char *tf(int b)
  {
      return b ? "yes" : "no";
  }
  static const char *polling_name(PostgresPollingStatusType p)
  {
      switch (p) {
      case PGRES_POLLING_FAILED:
          return "PGRES_POLLING_FAILED";
      case PGRES_POLLING_READING:
          return "PGRES_POLLING_READING";
      case PGRES_POLLING_WRITING:
          return "PGRES_POLLING_WRITING";
      case PGRES_POLLING_OK:
          return "PGRES_POLLING_OK";
      default:
          return "PGRES_POLLING_ACTIVE";
      }
  }
  static const char *conn_name(ConnStatusType s)
  {
      switch (s) {
      case CONNECTION_OK:
          return "CONNECTION_OK";
      case CONNECTION_BAD:
          return "CONNECTION_BAD";
      case CONNECTION_STARTED:
          return "CONNECTION_STARTED";
      case CONNECTION_MADE:
          return "CONNECTION_MADE";
      case CONNECTION_AWAITING_RESPONSE:
          return "CONNECTION_AWAITING_RESPONSE";
      case CONNECTION_AUTH_OK:
          return "CONNECTION_AUTH_OK";
      case CONNECTION_SSL_STARTUP:
          return "CONNECTION_SSL_STARTUP";
      case CONNECTION_NEEDED:
          return "CONNECTION_NEEDED";
      case CONNECTION_CHECK_WRITABLE:
          return "CONNECTION_CHECK_WRITABLE";
      case CONNECTION_CONSUME:
          return "CONNECTION_CONSUME";
      case CONNECTION_GSS_STARTUP:
          return "CONNECTION_GSS_STARTUP";
      case CONNECTION_CHECK_TARGET:
          return "CONNECTION_CHECK_TARGET";
      case CONNECTION_CHECK_STANDBY:
          return "CONNECTION_CHECK_STANDBY";
      case CONNECTION_ALLOCATED:
          return "CONNECTION_ALLOCATED";
      case CONNECTION_AUTHENTICATING:
          return "CONNECTION_AUTHENTICATING";
      default:
          return "CONNECTION_OTHER";
      }
  }
  static const char *pipe_name(PGconn *c)
  {
      switch (PQpipelineStatus(c)) {
      case PQ_PIPELINE_OFF:
          return "PQ_PIPELINE_OFF";
      case PQ_PIPELINE_ON:
          return "PQ_PIPELINE_ON";
      case PQ_PIPELINE_ABORTED:
          return "PQ_PIPELINE_ABORTED";
      default:
          return "PQ_PIPELINE_OTHER";
      }
  }
  /* one line for the shape of a result, with the first value when there is one */
  static void res1(const char *tag, int n, PGresult *r)
  {
      ExecStatusType s = PQresultStatus(r);
      printf("= %s result %d %s, %d rows, %d columns, tag '%s'\n",
             tag, n, PQresStatus(s), PQntuples(r), PQnfields(r), PQcmdStatus(r));
      if (PQntuples(r) > 0 && PQnfields(r) > 0)
          printf("= %s result %d first value '%s'\n", tag, n, PQgetvalue(r, 0, 0));
      if (s == PGRES_FATAL_ERROR) {
          const char *code = PQresultErrorField(r, PG_DIAG_SQLSTATE);
          const char *msg = PQresultErrorField(r, PG_DIAG_MESSAGE_PRIMARY);
          printf("= %s result %d sqlstate %s, message %s\n",
                 tag, n, code ? code : "<null>", msg ? msg : "<null>");
      }
  }
  /* read every result of one non-pipelined send, printing each */
  static int drain(PGconn *c, const char *tag, int verbose)
  {
      PGresult *r;
      int n = 0;
      while ((r = PQgetResult(c)) != NULL) {
          n++;
          if (verbose)
              res1(tag, n, r);
          PQclear(r);
      }
      printf("= %s PQgetResult returned null after %d results\n", tag, n);
      return n;
  }
  /* wait until the socket has something to read */
  static void wait_read(PGconn *c)
  {
      int sock = PQsocket(c);
      if (sock >= 0)
          PQsocketPoll(sock, 1, 0, -1);
  }
  static PGconn *open_conn(const char *info)
  {
      PGconn *c = PQconnectdb(info);
      if (PQstatus(c) != CONNECTION_OK) {
          printf("= status %s\n", conn_name(PQstatus(c)));
          printf("= error %s", PQerrorMessage(c));
          PQfinish(c);
          return NULL;
      }
      return c;
  }
  /* --- the modes ------------------------------------------------------- */
  static int do_connect(const char *info)
  {
      char polls[512] = "";
      char conns[512] = "";
      PGconn *c = PQconnectStart(info);
      PostgresPollingStatusType p;
      int guard = 0;
      if (c == NULL) {
          printf("= PQconnectStart returned nothing\n");
          return 1;
      }
      printf("= PQconnectStart returned a connection\n");
      printf("= first status %s\n", conn_name(PQstatus(c)));
      if (PQstatus(c) == CONNECTION_BAD) {
          printf("= error %s", PQerrorMessage(c));
          PQfinish(c);
          return 1;
      }
      snprintf(conns, sizeof(conns), "%s", conn_name(PQstatus(c)));
      for (;;) {
          p = PQconnectPoll(c);
          if (strstr(polls, polling_name(p)) == NULL) {
              if (polls[0] != '\0')
                  strncat(polls, " ", sizeof(polls) - strlen(polls) - 1);
              strncat(polls, polling_name(p), sizeof(polls) - strlen(polls) - 1);
          }
          if (strstr(conns, conn_name(PQstatus(c))) == NULL) {
              strncat(conns, " ", sizeof(conns) - strlen(conns) - 1);
              strncat(conns, conn_name(PQstatus(c)), sizeof(conns) - strlen(conns) - 1);
          }
          if (p == PGRES_POLLING_OK || p == PGRES_POLLING_FAILED)
              break;
          if (++guard > 200)
              break;
          if (p == PGRES_POLLING_READING)
              PQsocketPoll(PQsocket(c), 1, 0, -1);
          else if (p == PGRES_POLLING_WRITING)
              PQsocketPoll(PQsocket(c), 0, 1, -1);
      }
      printf("= poll answers seen %s\n", polls);
      printf("= connection statuses seen %s\n", conns);
      printf("= last poll answer %s\n", polling_name(p));
      printf("= final status %s\n", conn_name(PQstatus(c)));
      printf("= socket a real descriptor %s\n", tf(PQsocket(c) >= 0));
      if (PQstatus(c) != CONNECTION_OK)
          printf("= error %s", PQerrorMessage(c));
      PQfinish(c);
      return 0;
  }
  static int do_async(const char *info, const char *sql)
  {
      PGconn *c = open_conn(info);
      int busy_seen = 0;
      if (c == NULL)
          return 1;
      printf("= PQsendQuery returned %d\n", PQsendQuery(c, sql));
      printf("= socket a real descriptor %s\n", tf(PQsocket(c) >= 0));
      while (PQisBusy(c)) {
          busy_seen = 1;
          wait_read(c);
          if (!PQconsumeInput(c)) {
              printf("= PQconsumeInput failed %s", PQerrorMessage(c));
              break;
          }
      }
      printf("= the program waited on the socket at least once %s\n", tf(busy_seen));
      printf("= PQisBusy now %d\n", PQisBusy(c));
      drain(c, "async", 1);
      printf("= transaction status %s\n",
             PQtransactionStatus(c) == PQTRANS_IDLE ? "PQTRANS_IDLE" : "PQTRANS_OTHER");
      PQfinish(c);
      return 0;
  }
  static int do_single(const char *info, const char *sql)
  {
      PGconn *c = open_conn(info);
      PGresult *r;
      int n = 0;
      if (c == NULL)
          return 1;
      printf("= PQsendQuery returned %d\n", PQsendQuery(c, sql));
      printf("= PQsetSingleRowMode returned %d\n", PQsetSingleRowMode(c));
      while ((r = PQgetResult(c)) != NULL) {
          n++;
          res1("single", n, r);
          PQclear(r);
      }
      printf("= single PQgetResult returned null after %d results\n", n);
      PQfinish(c);
      return 0;
  }
  static int do_chunk(const char *info, const char *sql, int k)
  {
      PGconn *c = open_conn(info);
      PGresult *r;
      int n = 0;
      if (c == NULL)
          return 1;
      printf("= PQsendQuery returned %d\n", PQsendQuery(c, sql));
      printf("= PQsetChunkedRowsMode(%d) returned %d\n", k, PQsetChunkedRowsMode(c, k));
      while ((r = PQgetResult(c)) != NULL) {
          n++;
          res1("chunk", n, r);
          PQclear(r);
      }
      printf("= chunk PQgetResult returned null after %d results\n", n);
      PQfinish(c);
      return 0;
  }
  /* read results in pipeline mode until the sync point, treating null as a separator */
  static int pipe_drain(PGconn *c, const char *tag, int status_after)
  {
      int n = 0, nulls = 0;
      for (;;) {
          PGresult *r = PQgetResult(c);
          if (r == NULL) {
              if (++nulls > 64)
                  break;
              continue;
          }
          n++;
          res1(tag, n, r);
          if (status_after)
              printf("= %s pipeline status after result %d %s\n", tag, n, pipe_name(c));
          if (PQresultStatus(r) == PGRES_PIPELINE_SYNC) {
              PQclear(r);
              break;
          }
          PQclear(r);
      }
      printf("= %s read %d results up to the sync\n", tag, n);
      return n;
  }
  static int do_pipe(const char *info, int k)
  {
      PGconn *c = open_conn(info);
      int i, sent = 0;
      const char *sql = "select $1::int * 10 as ten_times";
      if (c == NULL)
          return 1;
      printf("= pipeline status before %s\n", pipe_name(c));
      printf("= PQenterPipelineMode returned %d\n", PQenterPipelineMode(c));
      printf("= pipeline status inside %s\n", pipe_name(c));
      for (i = 1; i <= k; i++) {
          char buf[16];
          const char *vals[1];
          snprintf(buf, sizeof(buf), "%d", i);
          vals[0] = buf;
          if (PQsendQueryParams(c, sql, 1, NULL, vals, NULL, NULL, 0))
              sent++;
      }
      printf("= sent %d queries with no result read\n", sent);
      printf("= PQpipelineSync returned %d\n", PQpipelineSync(c));
      pipe_drain(c, "pipe", 0);
      printf("= PQexitPipelineMode returned %d\n", PQexitPipelineMode(c));
      printf("= pipeline status after %s\n", pipe_name(c));
      PQfinish(c);
      return 0;
  }
  static int do_pipeerr(const char *info)
  {
      PGconn *c = open_conn(info);
      const char *sqls[3] = {
          "select 1 as first",
          "select nosuch from pg_class",
          "select 3 as third"
      };
      int i;
      if (c == NULL)
          return 1;
      printf("= PQenterPipelineMode returned %d\n", PQenterPipelineMode(c));
      for (i = 0; i < 3; i++)
          PQsendQueryParams(c, sqls[i], 0, NULL, NULL, NULL, NULL, 0);
      printf("= three queries sent, the second of them bad\n");
      printf("= PQpipelineSync returned %d\n", PQpipelineSync(c));
      pipe_drain(c, "err", 1);
      printf("= pipeline status after the sync %s\n", pipe_name(c));
      PQsendQueryParams(c, "select 4 as fourth", 0, NULL, NULL, NULL, NULL, 0);
      printf("= PQpipelineSync returned %d\n", PQpipelineSync(c));
      pipe_drain(c, "again", 0);
      printf("= PQexitPipelineMode returned %d\n", PQexitPipelineMode(c));
      PQfinish(c);
      return 0;
  }
  static int do_pipeflush(const char *info)
  {
      PGconn *c = open_conn(info);
      PGresult *r;
      if (c == NULL)
          return 1;
      printf("= PQenterPipelineMode returned %d\n", PQenterPipelineMode(c));
      PQsendQueryParams(c, "select 7 as seven", 0, NULL, NULL, NULL, NULL, 0);
      printf("= PQsendFlushRequest returned %d\n", PQsendFlushRequest(c));
      printf("= PQflush returned %d\n", PQflush(c));
      while (PQisBusy(c)) {
          wait_read(c);
          if (!PQconsumeInput(c))
              break;
      }
      r = PQgetResult(c);
      if (r != NULL) {
          res1("flush", 1, r);
          PQclear(r);
      }
      printf("= pipeline status with no sync sent %s\n", pipe_name(c));
      printf("= PQsendPipelineSync returned %d\n", PQsendPipelineSync(c));
      printf("= PQflush returned %d\n", PQflush(c));
      pipe_drain(c, "flush", 0);
      printf("= PQexitPipelineMode returned %d\n", PQexitPipelineMode(c));
      PQfinish(c);
      return 0;
  }
  static int do_nonblock(const char *info, const char *sql)
  {
      PGconn *c = open_conn(info);
      if (c == NULL)
          return 1;
      printf("= PQisnonblocking before %d\n", PQisnonblocking(c));
      printf("= PQsetnonblocking(1) returned %d\n", PQsetnonblocking(c, 1));
      printf("= PQisnonblocking after %d\n", PQisnonblocking(c));
      printf("= PQsendQuery returned %d\n", PQsendQuery(c, sql));
      printf("= PQflush returned %d\n", PQflush(c));
      while (PQisBusy(c)) {
          wait_read(c);
          if (!PQconsumeInput(c))
              break;
      }
      drain(c, "nonblock", 1);
      printf("= PQsetnonblocking(0) returned %d\n", PQsetnonblocking(c, 0));
      printf("= PQisnonblocking back to %d\n", PQisnonblocking(c));
      PQfinish(c);
      return 0;
  }
  static int do_trace(const char *info, int k, const char *mode, const char *path)
  {
      PGconn *c = open_conn(info);
      FILE *f;
      int i, results = 0;
      const char *sql = "select $1::int as n";
      if (c == NULL)
          return 1;
      f = fopen(path, "w");
      if (f == NULL) {
          printf("= could not open the trace file\n");
          PQfinish(c);
          return 1;
      }
      PQtrace(c, f);
      PQsetTraceFlags(c, PQTRACE_SUPPRESS_TIMESTAMPS | PQTRACE_REGRESS_MODE);
      if (strcmp(mode, "exec") == 0) {
          for (i = 1; i <= k; i++) {
              char buf[16];
              const char *vals[1];
              PGresult *r;
              snprintf(buf, sizeof(buf), "%d", i);
              vals[0] = buf;
              r = PQexecParams(c, sql, 1, NULL, vals, NULL, NULL, 0);
              if (r != NULL) {
                  results++;
                  PQclear(r);
              }
          }
      } else if (strcmp(mode, "async") == 0) {
          for (i = 1; i <= k; i++) {
              char buf[16];
              const char *vals[1];
              PGresult *r;
              snprintf(buf, sizeof(buf), "%d", i);
              vals[0] = buf;
              PQsendQueryParams(c, sql, 1, NULL, vals, NULL, NULL, 0);
              while ((r = PQgetResult(c)) != NULL) {
                  results++;
                  PQclear(r);
              }
          }
      } else {
          PGresult *r;
          int nulls = 0;
          PQenterPipelineMode(c);
          for (i = 1; i <= k; i++) {
              char buf[16];
              const char *vals[1];
              snprintf(buf, sizeof(buf), "%d", i);
              vals[0] = buf;
              PQsendQueryParams(c, sql, 1, NULL, vals, NULL, NULL, 0);
          }
          PQpipelineSync(c);
          for (;;) {
              r = PQgetResult(c);
              if (r == NULL) {
                  if (++nulls > 64)
                      break;
                  continue;
              }
              results++;
              if (PQresultStatus(r) == PGRES_PIPELINE_SYNC) {
                  PQclear(r);
                  break;
              }
              PQclear(r);
          }
          PQexitPipelineMode(c);
      }
      PQuntrace(c);
      fclose(f);
      printf("= mode %s, %d statements, %d results\n", mode, k, results);
      PQfinish(c);
      return 0;
  }
  static int do_refuse(const char *info)
  {
      PGconn *c = open_conn(info);
      PGresult *r;
      if (c == NULL)
          return 1;
      printf("= PQenterPipelineMode returned %d\n", PQenterPipelineMode(c));
      r = PQexec(c, "select 1");
      printf("= PQexec in pipeline mode status %s\n", PQresStatus(PQresultStatus(r)));
      printf("= PQexec in pipeline mode said %s", PQerrorMessage(c));
      PQclear(r);
      PQsendQueryParams(c, "select 1 as one", 0, NULL, NULL, NULL, NULL, 0);
      printf("= PQexitPipelineMode with a query pending returned %d\n", PQexitPipelineMode(c));
      printf("= and said %s", PQerrorMessage(c));
      PQpipelineSync(c);
      pipe_drain(c, "refuse", 0);
      printf("= PQexitPipelineMode once the results are read returned %d\n", PQexitPipelineMode(c));
      printf("= PQenterPipelineMode twice: first %d", PQenterPipelineMode(c));
      printf(", again %d\n", PQenterPipelineMode(c));
      printf("= PQsetSingleRowMode with nothing sent returned %d\n", PQsetSingleRowMode(c));
      printf("= PQsendQuery in pipeline mode returned %d\n", PQsendQuery(c, "select 1"));
      printf("= and said %s", PQerrorMessage(c));
      PQexitPipelineMode(c);
      PQfinish(c);
      return 0;
  }
  int main(int argc, char **argv)
  {
      if (argc < 2) {
          fprintf(stderr, "usage: aq <mode> [args]\n");
          return 2;
      }
      if (strcmp(argv[1], "version") == 0) {
          printf("= PQlibVersion %d\n", PQlibVersion());
          return 0;
      }
      if (argc < 3) {
          fprintf(stderr, "usage: aq <mode> <conninfo> [args]\n");
          return 2;
      }
      if (strcmp(argv[1], "connect") == 0)
          return do_connect(argv[2]);
      if (strcmp(argv[1], "async") == 0 && argc >= 4)
          return do_async(argv[2], argv[3]);
      if (strcmp(argv[1], "single") == 0 && argc >= 4)
          return do_single(argv[2], argv[3]);
      if (strcmp(argv[1], "chunk") == 0 && argc >= 5)
          return do_chunk(argv[2], argv[3], atoi(argv[4]));
      if (strcmp(argv[1], "pipe") == 0 && argc >= 4)
          return do_pipe(argv[2], atoi(argv[3]));
      if (strcmp(argv[1], "pipeerr") == 0)
          return do_pipeerr(argv[2]);
      if (strcmp(argv[1], "pipeflush") == 0)
          return do_pipeflush(argv[2]);
      if (strcmp(argv[1], "nonblock") == 0 && argc >= 4)
          return do_nonblock(argv[2], argv[3]);
      if (strcmp(argv[1], "trace") == 0 && argc >= 6)
          return do_trace(argv[2], atoi(argv[3]), argv[4], argv[5]);
      if (strcmp(argv[1], "refuse") == 0)
          return do_refuse(argv[2]);
      fprintf(stderr, "unknown mode or missing arguments\n");
      return 2;
  }
  CEOF
goal: |
  Read a pipeline, count the round trips it saves, and ask the log whether it can tell.
  
  Write four files in this folder.
  
  In `pipe.txt`: the log_statement setting, then the whole of what `pipe` reports for
  three statements, which is the pipeline status before and inside and after, the count
  sent with nothing read, the sync, and the four results.
  
  In `trace.txt`: the line `trace` prints for three statements as three ordinary calls
  and the first twelve lines of that trace; then the same for three statements in one
  pipeline and the first fourteen lines of that trace.
  
  In `saving.txt`: a line per trace giving its line count and its frontend and backend
  message counts and its sync and ready counts; then the same two counts for ten
  statements each way; then the same for three statements sent through the asynchronous
  interface, and whether that trace is the same file as the one three ordinary calls
  produced.
  
  In `log.txt`: how many execute lines the log holds so far; then, after three statements
  each way, how many execute lines were added and what those added lines are with their
  counts; and how many parameter detail lines the log holds.
  
hints:
  - 'The `trace` mode takes a count, a word that is one of exec, async or pipe, and a path to write the trace to.'
  - 'A round trip is a `Sync` message, so `grep -cw Sync` on a trace is the number to compare.'
  - 'Copy the log aside before the two runs and `diff` it afterwards to get the lines they added.'
  - 'A trace written to `/dev/null` still runs the statements, which is what the log reading needs.'
solution: |
  cd /home/learner/lab/aq-t2
  W=/home/learner/lab/aq-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 6145" "unix_socket_directories = '$W'" "listen_addresses = '127.0.0.1'" "log_line_prefix = ''" "autovacuum = off" "log_statement = 'all'" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 6145 -d postgres -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 6145 -d postgres"
  C="host=127.0.0.1 port=6145 dbname=postgres user=learner sslmode=disable"
  gcc -O2 -Wall -o aq aq.c -I"$(pg_config --includedir)" -lpq && echo "compiled with no warnings" >> pipe.txt
  $Q -q -c "create table t (id int primary key, name text)" -c "insert into t select i, 'row ' || i from generate_series(1, 5) as i"
  $Q -q -c "create table b (id int primary key, name text)" -c "insert into b select i, 'row ' || i from generate_series(1, 1000) as i"
  $Q -tAc "select current_setting('log_statement') as log_statement" >> pipe.txt
  ./aq pipe "$C" 3 >> pipe.txt
  ./aq trace "$C" 3 exec tr-exec.txt >> trace.txt
  head -12 tr-exec.txt >> trace.txt
  ./aq trace "$C" 3 pipe tr-pipe.txt >> trace.txt
  head -14 tr-pipe.txt >> trace.txt
  for F in tr-exec.txt tr-pipe.txt; do printf '%s lines %s F %s B %s Sync %s ReadyForQuery %s\n' "$F" "$(grep -c . $F)" "$(grep -c "^F" $F)" "$(grep -c "^B" $F)" "$(grep -cw Sync $F)" "$(grep -cw ReadyForQuery $F)" >> saving.txt; done
  ./aq trace "$C" 10 exec tr-e10.txt >> saving.txt
  ./aq trace "$C" 10 pipe tr-p10.txt >> saving.txt
  for F in tr-e10.txt tr-p10.txt; do printf '%s lines %s Sync %s ReadyForQuery %s\n' "$F" "$(grep -c . $F)" "$(grep -cw Sync $F)" "$(grep -cw ReadyForQuery $F)" >> saving.txt; done
  ./aq trace "$C" 3 async tr-async.txt >> saving.txt
  printf 'tr-async.txt lines %s Sync %s ReadyForQuery %s\n' "$(grep -c . tr-async.txt)" "$(grep -cw Sync tr-async.txt)" "$(grep -cw ReadyForQuery tr-async.txt)" >> saving.txt
  diff -q tr-exec.txt tr-async.txt > /dev/null && echo "the same trace as three PQexecParams calls" >> saving.txt
  grep -c "execute <unnamed>" lab.log >> log.txt
  cp lab.log lab2.log
  ./aq trace "$C" 3 exec /dev/null > /dev/null
  ./aq trace "$C" 3 pipe /dev/null > /dev/null
  diff lab2.log lab.log | grep -c "^> LOG:  execute" >> log.txt
  diff lab2.log lab.log | grep "^> LOG:" | sed -E "s/^> //" | sort | uniq -c | sed -E "s/^ +//" >> log.txt
  grep -c "DETAIL:  parameters" lab.log >> log.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "the pipeline, whole"
    run: cd /home/learner/lab/aq-t2 && test -s pipe.txt && cat pipe.txt
    expect: |
      compiled with no warnings
      all
      = pipeline status before PQ_PIPELINE_OFF
      = PQenterPipelineMode returned 1
      = pipeline status inside PQ_PIPELINE_ON
      = sent 3 queries with no result read
      = PQpipelineSync returned 1
      = pipe result 1 PGRES_TUPLES_OK, 1 rows, 1 columns, tag 'SELECT 1'
      = pipe result 1 first value '10'
      = pipe result 2 PGRES_TUPLES_OK, 1 rows, 1 columns, tag 'SELECT 1'
      = pipe result 2 first value '20'
      = pipe result 3 PGRES_TUPLES_OK, 1 rows, 1 columns, tag 'SELECT 1'
      = pipe result 3 first value '30'
      = pipe result 4 PGRES_PIPELINE_SYNC, 0 rows, 0 columns, tag ''
      = pipe read 4 results up to the sync
      = PQexitPipelineMode returned 1
      = pipeline status after PQ_PIPELINE_OFF
  - name: "two traces of the same work"
    run: cd /home/learner/lab/aq-t2 && test -s trace.txt && cat trace.txt
    expect: |
      = mode exec, 3 statements, 3 results
      F	27	Parse	 "" "select $1::int as n" 0
      F	19	Bind	 "" "" 0 1 1 '1' 1 0
      F	6	Describe	 P ""
      F	9	Execute	 "" 0
      F	4	Sync
      B	4	ParseComplete
      B	4	BindComplete
      B	26	RowDescription	 1 "n" NNNN 0 NNNN 4 -1 0
      B	11	DataRow	 1 1 '1'
      B	13	CommandComplete	 "SELECT 1"
      B	5	ReadyForQuery	 I
      F	27	Parse	 "" "select $1::int as n" 0
      = mode pipe, 3 statements, 4 results
      F	27	Parse	 "" "select $1::int as n" 0
      F	19	Bind	 "" "" 0 1 1 '1' 1 0
      F	6	Describe	 P ""
      F	9	Execute	 "" 0
      F	27	Parse	 "" "select $1::int as n" 0
      F	19	Bind	 "" "" 0 1 1 '2' 1 0
      F	6	Describe	 P ""
      F	9	Execute	 "" 0
      F	27	Parse	 "" "select $1::int as n" 0
      F	19	Bind	 "" "" 0 1 1 '3' 1 0
      F	6	Describe	 P ""
      F	9	Execute	 "" 0
      F	4	Sync
      B	4	ParseComplete
  - name: "what it saved"
    run: cd /home/learner/lab/aq-t2 && test -s saving.txt && cat saving.txt
    expect: |
      tr-exec.txt lines 33 F 15 B 18 Sync 3 ReadyForQuery 3
      tr-pipe.txt lines 29 F 13 B 16 Sync 1 ReadyForQuery 1
      = mode exec, 10 statements, 10 results
      = mode pipe, 10 statements, 11 results
      tr-e10.txt lines 110 Sync 10 ReadyForQuery 10
      tr-p10.txt lines 92 Sync 1 ReadyForQuery 1
      = mode async, 3 statements, 3 results
      tr-async.txt lines 33 Sync 3 ReadyForQuery 3
      the same trace as three PQexecParams calls
  - name: "what the server logged"
    run: cd /home/learner/lab/aq-t2 && test -s log.txt && cat log.txt
    expect: |
      32
      6
      6 LOG:  execute <unnamed>: select $1::int as n
      0
```

```task
id: p-aq-errors-flushing-and-the-other-engines
title: "Errors, flushing and the other engines"
folder: /home/learner/lab/aq-t3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/aq-t3
  cd /home/learner/lab/aq-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f err.txt flush.txt psql.txt other.txt aq initdb.log lab.log lab2.log s.txt s.db tr-exec.txt tr-pipe.txt tr-e10.txt tr-p10.txt tr-async.txt
  cat > aq.c <<'CEOF'
  /* aq.c -- the asynchronous and pipeline interfaces of libpq.
   *
   * modes:
   *   version
   *   connect   <conninfo>
   *   async     <conninfo> <sql>
   *   single    <conninfo> <sql>
   *   chunk     <conninfo> <sql> <n>
   *   pipe      <conninfo> <n>
   *   pipeerr   <conninfo>
   *   pipeflush <conninfo>
   *   nonblock  <conninfo> <sql>
   *   trace     <conninfo> <n> <exec|async|pipe> <path>
   *   refuse    <conninfo>
   *
   * every line it prints on stdout begins with "= ".
   */
  #include <stdio.h>
  #include <stdlib.h>
  #include <string.h>
  #include <libpq-fe.h>
  static const char *tf(int b)
  {
      return b ? "yes" : "no";
  }
  static const char *polling_name(PostgresPollingStatusType p)
  {
      switch (p) {
      case PGRES_POLLING_FAILED:
          return "PGRES_POLLING_FAILED";
      case PGRES_POLLING_READING:
          return "PGRES_POLLING_READING";
      case PGRES_POLLING_WRITING:
          return "PGRES_POLLING_WRITING";
      case PGRES_POLLING_OK:
          return "PGRES_POLLING_OK";
      default:
          return "PGRES_POLLING_ACTIVE";
      }
  }
  static const char *conn_name(ConnStatusType s)
  {
      switch (s) {
      case CONNECTION_OK:
          return "CONNECTION_OK";
      case CONNECTION_BAD:
          return "CONNECTION_BAD";
      case CONNECTION_STARTED:
          return "CONNECTION_STARTED";
      case CONNECTION_MADE:
          return "CONNECTION_MADE";
      case CONNECTION_AWAITING_RESPONSE:
          return "CONNECTION_AWAITING_RESPONSE";
      case CONNECTION_AUTH_OK:
          return "CONNECTION_AUTH_OK";
      case CONNECTION_SSL_STARTUP:
          return "CONNECTION_SSL_STARTUP";
      case CONNECTION_NEEDED:
          return "CONNECTION_NEEDED";
      case CONNECTION_CHECK_WRITABLE:
          return "CONNECTION_CHECK_WRITABLE";
      case CONNECTION_CONSUME:
          return "CONNECTION_CONSUME";
      case CONNECTION_GSS_STARTUP:
          return "CONNECTION_GSS_STARTUP";
      case CONNECTION_CHECK_TARGET:
          return "CONNECTION_CHECK_TARGET";
      case CONNECTION_CHECK_STANDBY:
          return "CONNECTION_CHECK_STANDBY";
      case CONNECTION_ALLOCATED:
          return "CONNECTION_ALLOCATED";
      case CONNECTION_AUTHENTICATING:
          return "CONNECTION_AUTHENTICATING";
      default:
          return "CONNECTION_OTHER";
      }
  }
  static const char *pipe_name(PGconn *c)
  {
      switch (PQpipelineStatus(c)) {
      case PQ_PIPELINE_OFF:
          return "PQ_PIPELINE_OFF";
      case PQ_PIPELINE_ON:
          return "PQ_PIPELINE_ON";
      case PQ_PIPELINE_ABORTED:
          return "PQ_PIPELINE_ABORTED";
      default:
          return "PQ_PIPELINE_OTHER";
      }
  }
  /* one line for the shape of a result, with the first value when there is one */
  static void res1(const char *tag, int n, PGresult *r)
  {
      ExecStatusType s = PQresultStatus(r);
      printf("= %s result %d %s, %d rows, %d columns, tag '%s'\n",
             tag, n, PQresStatus(s), PQntuples(r), PQnfields(r), PQcmdStatus(r));
      if (PQntuples(r) > 0 && PQnfields(r) > 0)
          printf("= %s result %d first value '%s'\n", tag, n, PQgetvalue(r, 0, 0));
      if (s == PGRES_FATAL_ERROR) {
          const char *code = PQresultErrorField(r, PG_DIAG_SQLSTATE);
          const char *msg = PQresultErrorField(r, PG_DIAG_MESSAGE_PRIMARY);
          printf("= %s result %d sqlstate %s, message %s\n",
                 tag, n, code ? code : "<null>", msg ? msg : "<null>");
      }
  }
  /* read every result of one non-pipelined send, printing each */
  static int drain(PGconn *c, const char *tag, int verbose)
  {
      PGresult *r;
      int n = 0;
      while ((r = PQgetResult(c)) != NULL) {
          n++;
          if (verbose)
              res1(tag, n, r);
          PQclear(r);
      }
      printf("= %s PQgetResult returned null after %d results\n", tag, n);
      return n;
  }
  /* wait until the socket has something to read */
  static void wait_read(PGconn *c)
  {
      int sock = PQsocket(c);
      if (sock >= 0)
          PQsocketPoll(sock, 1, 0, -1);
  }
  static PGconn *open_conn(const char *info)
  {
      PGconn *c = PQconnectdb(info);
      if (PQstatus(c) != CONNECTION_OK) {
          printf("= status %s\n", conn_name(PQstatus(c)));
          printf("= error %s", PQerrorMessage(c));
          PQfinish(c);
          return NULL;
      }
      return c;
  }
  /* --- the modes ------------------------------------------------------- */
  static int do_connect(const char *info)
  {
      char polls[512] = "";
      char conns[512] = "";
      PGconn *c = PQconnectStart(info);
      PostgresPollingStatusType p;
      int guard = 0;
      if (c == NULL) {
          printf("= PQconnectStart returned nothing\n");
          return 1;
      }
      printf("= PQconnectStart returned a connection\n");
      printf("= first status %s\n", conn_name(PQstatus(c)));
      if (PQstatus(c) == CONNECTION_BAD) {
          printf("= error %s", PQerrorMessage(c));
          PQfinish(c);
          return 1;
      }
      snprintf(conns, sizeof(conns), "%s", conn_name(PQstatus(c)));
      for (;;) {
          p = PQconnectPoll(c);
          if (strstr(polls, polling_name(p)) == NULL) {
              if (polls[0] != '\0')
                  strncat(polls, " ", sizeof(polls) - strlen(polls) - 1);
              strncat(polls, polling_name(p), sizeof(polls) - strlen(polls) - 1);
          }
          if (strstr(conns, conn_name(PQstatus(c))) == NULL) {
              strncat(conns, " ", sizeof(conns) - strlen(conns) - 1);
              strncat(conns, conn_name(PQstatus(c)), sizeof(conns) - strlen(conns) - 1);
          }
          if (p == PGRES_POLLING_OK || p == PGRES_POLLING_FAILED)
              break;
          if (++guard > 200)
              break;
          if (p == PGRES_POLLING_READING)
              PQsocketPoll(PQsocket(c), 1, 0, -1);
          else if (p == PGRES_POLLING_WRITING)
              PQsocketPoll(PQsocket(c), 0, 1, -1);
      }
      printf("= poll answers seen %s\n", polls);
      printf("= connection statuses seen %s\n", conns);
      printf("= last poll answer %s\n", polling_name(p));
      printf("= final status %s\n", conn_name(PQstatus(c)));
      printf("= socket a real descriptor %s\n", tf(PQsocket(c) >= 0));
      if (PQstatus(c) != CONNECTION_OK)
          printf("= error %s", PQerrorMessage(c));
      PQfinish(c);
      return 0;
  }
  static int do_async(const char *info, const char *sql)
  {
      PGconn *c = open_conn(info);
      int busy_seen = 0;
      if (c == NULL)
          return 1;
      printf("= PQsendQuery returned %d\n", PQsendQuery(c, sql));
      printf("= socket a real descriptor %s\n", tf(PQsocket(c) >= 0));
      while (PQisBusy(c)) {
          busy_seen = 1;
          wait_read(c);
          if (!PQconsumeInput(c)) {
              printf("= PQconsumeInput failed %s", PQerrorMessage(c));
              break;
          }
      }
      printf("= the program waited on the socket at least once %s\n", tf(busy_seen));
      printf("= PQisBusy now %d\n", PQisBusy(c));
      drain(c, "async", 1);
      printf("= transaction status %s\n",
             PQtransactionStatus(c) == PQTRANS_IDLE ? "PQTRANS_IDLE" : "PQTRANS_OTHER");
      PQfinish(c);
      return 0;
  }
  static int do_single(const char *info, const char *sql)
  {
      PGconn *c = open_conn(info);
      PGresult *r;
      int n = 0;
      if (c == NULL)
          return 1;
      printf("= PQsendQuery returned %d\n", PQsendQuery(c, sql));
      printf("= PQsetSingleRowMode returned %d\n", PQsetSingleRowMode(c));
      while ((r = PQgetResult(c)) != NULL) {
          n++;
          res1("single", n, r);
          PQclear(r);
      }
      printf("= single PQgetResult returned null after %d results\n", n);
      PQfinish(c);
      return 0;
  }
  static int do_chunk(const char *info, const char *sql, int k)
  {
      PGconn *c = open_conn(info);
      PGresult *r;
      int n = 0;
      if (c == NULL)
          return 1;
      printf("= PQsendQuery returned %d\n", PQsendQuery(c, sql));
      printf("= PQsetChunkedRowsMode(%d) returned %d\n", k, PQsetChunkedRowsMode(c, k));
      while ((r = PQgetResult(c)) != NULL) {
          n++;
          res1("chunk", n, r);
          PQclear(r);
      }
      printf("= chunk PQgetResult returned null after %d results\n", n);
      PQfinish(c);
      return 0;
  }
  /* read results in pipeline mode until the sync point, treating null as a separator */
  static int pipe_drain(PGconn *c, const char *tag, int status_after)
  {
      int n = 0, nulls = 0;
      for (;;) {
          PGresult *r = PQgetResult(c);
          if (r == NULL) {
              if (++nulls > 64)
                  break;
              continue;
          }
          n++;
          res1(tag, n, r);
          if (status_after)
              printf("= %s pipeline status after result %d %s\n", tag, n, pipe_name(c));
          if (PQresultStatus(r) == PGRES_PIPELINE_SYNC) {
              PQclear(r);
              break;
          }
          PQclear(r);
      }
      printf("= %s read %d results up to the sync\n", tag, n);
      return n;
  }
  static int do_pipe(const char *info, int k)
  {
      PGconn *c = open_conn(info);
      int i, sent = 0;
      const char *sql = "select $1::int * 10 as ten_times";
      if (c == NULL)
          return 1;
      printf("= pipeline status before %s\n", pipe_name(c));
      printf("= PQenterPipelineMode returned %d\n", PQenterPipelineMode(c));
      printf("= pipeline status inside %s\n", pipe_name(c));
      for (i = 1; i <= k; i++) {
          char buf[16];
          const char *vals[1];
          snprintf(buf, sizeof(buf), "%d", i);
          vals[0] = buf;
          if (PQsendQueryParams(c, sql, 1, NULL, vals, NULL, NULL, 0))
              sent++;
      }
      printf("= sent %d queries with no result read\n", sent);
      printf("= PQpipelineSync returned %d\n", PQpipelineSync(c));
      pipe_drain(c, "pipe", 0);
      printf("= PQexitPipelineMode returned %d\n", PQexitPipelineMode(c));
      printf("= pipeline status after %s\n", pipe_name(c));
      PQfinish(c);
      return 0;
  }
  static int do_pipeerr(const char *info)
  {
      PGconn *c = open_conn(info);
      const char *sqls[3] = {
          "select 1 as first",
          "select nosuch from pg_class",
          "select 3 as third"
      };
      int i;
      if (c == NULL)
          return 1;
      printf("= PQenterPipelineMode returned %d\n", PQenterPipelineMode(c));
      for (i = 0; i < 3; i++)
          PQsendQueryParams(c, sqls[i], 0, NULL, NULL, NULL, NULL, 0);
      printf("= three queries sent, the second of them bad\n");
      printf("= PQpipelineSync returned %d\n", PQpipelineSync(c));
      pipe_drain(c, "err", 1);
      printf("= pipeline status after the sync %s\n", pipe_name(c));
      PQsendQueryParams(c, "select 4 as fourth", 0, NULL, NULL, NULL, NULL, 0);
      printf("= PQpipelineSync returned %d\n", PQpipelineSync(c));
      pipe_drain(c, "again", 0);
      printf("= PQexitPipelineMode returned %d\n", PQexitPipelineMode(c));
      PQfinish(c);
      return 0;
  }
  static int do_pipeflush(const char *info)
  {
      PGconn *c = open_conn(info);
      PGresult *r;
      if (c == NULL)
          return 1;
      printf("= PQenterPipelineMode returned %d\n", PQenterPipelineMode(c));
      PQsendQueryParams(c, "select 7 as seven", 0, NULL, NULL, NULL, NULL, 0);
      printf("= PQsendFlushRequest returned %d\n", PQsendFlushRequest(c));
      printf("= PQflush returned %d\n", PQflush(c));
      while (PQisBusy(c)) {
          wait_read(c);
          if (!PQconsumeInput(c))
              break;
      }
      r = PQgetResult(c);
      if (r != NULL) {
          res1("flush", 1, r);
          PQclear(r);
      }
      printf("= pipeline status with no sync sent %s\n", pipe_name(c));
      printf("= PQsendPipelineSync returned %d\n", PQsendPipelineSync(c));
      printf("= PQflush returned %d\n", PQflush(c));
      pipe_drain(c, "flush", 0);
      printf("= PQexitPipelineMode returned %d\n", PQexitPipelineMode(c));
      PQfinish(c);
      return 0;
  }
  static int do_nonblock(const char *info, const char *sql)
  {
      PGconn *c = open_conn(info);
      if (c == NULL)
          return 1;
      printf("= PQisnonblocking before %d\n", PQisnonblocking(c));
      printf("= PQsetnonblocking(1) returned %d\n", PQsetnonblocking(c, 1));
      printf("= PQisnonblocking after %d\n", PQisnonblocking(c));
      printf("= PQsendQuery returned %d\n", PQsendQuery(c, sql));
      printf("= PQflush returned %d\n", PQflush(c));
      while (PQisBusy(c)) {
          wait_read(c);
          if (!PQconsumeInput(c))
              break;
      }
      drain(c, "nonblock", 1);
      printf("= PQsetnonblocking(0) returned %d\n", PQsetnonblocking(c, 0));
      printf("= PQisnonblocking back to %d\n", PQisnonblocking(c));
      PQfinish(c);
      return 0;
  }
  static int do_trace(const char *info, int k, const char *mode, const char *path)
  {
      PGconn *c = open_conn(info);
      FILE *f;
      int i, results = 0;
      const char *sql = "select $1::int as n";
      if (c == NULL)
          return 1;
      f = fopen(path, "w");
      if (f == NULL) {
          printf("= could not open the trace file\n");
          PQfinish(c);
          return 1;
      }
      PQtrace(c, f);
      PQsetTraceFlags(c, PQTRACE_SUPPRESS_TIMESTAMPS | PQTRACE_REGRESS_MODE);
      if (strcmp(mode, "exec") == 0) {
          for (i = 1; i <= k; i++) {
              char buf[16];
              const char *vals[1];
              PGresult *r;
              snprintf(buf, sizeof(buf), "%d", i);
              vals[0] = buf;
              r = PQexecParams(c, sql, 1, NULL, vals, NULL, NULL, 0);
              if (r != NULL) {
                  results++;
                  PQclear(r);
              }
          }
      } else if (strcmp(mode, "async") == 0) {
          for (i = 1; i <= k; i++) {
              char buf[16];
              const char *vals[1];
              PGresult *r;
              snprintf(buf, sizeof(buf), "%d", i);
              vals[0] = buf;
              PQsendQueryParams(c, sql, 1, NULL, vals, NULL, NULL, 0);
              while ((r = PQgetResult(c)) != NULL) {
                  results++;
                  PQclear(r);
              }
          }
      } else {
          PGresult *r;
          int nulls = 0;
          PQenterPipelineMode(c);
          for (i = 1; i <= k; i++) {
              char buf[16];
              const char *vals[1];
              snprintf(buf, sizeof(buf), "%d", i);
              vals[0] = buf;
              PQsendQueryParams(c, sql, 1, NULL, vals, NULL, NULL, 0);
          }
          PQpipelineSync(c);
          for (;;) {
              r = PQgetResult(c);
              if (r == NULL) {
                  if (++nulls > 64)
                      break;
                  continue;
              }
              results++;
              if (PQresultStatus(r) == PGRES_PIPELINE_SYNC) {
                  PQclear(r);
                  break;
              }
              PQclear(r);
          }
          PQexitPipelineMode(c);
      }
      PQuntrace(c);
      fclose(f);
      printf("= mode %s, %d statements, %d results\n", mode, k, results);
      PQfinish(c);
      return 0;
  }
  static int do_refuse(const char *info)
  {
      PGconn *c = open_conn(info);
      PGresult *r;
      if (c == NULL)
          return 1;
      printf("= PQenterPipelineMode returned %d\n", PQenterPipelineMode(c));
      r = PQexec(c, "select 1");
      printf("= PQexec in pipeline mode status %s\n", PQresStatus(PQresultStatus(r)));
      printf("= PQexec in pipeline mode said %s", PQerrorMessage(c));
      PQclear(r);
      PQsendQueryParams(c, "select 1 as one", 0, NULL, NULL, NULL, NULL, 0);
      printf("= PQexitPipelineMode with a query pending returned %d\n", PQexitPipelineMode(c));
      printf("= and said %s", PQerrorMessage(c));
      PQpipelineSync(c);
      pipe_drain(c, "refuse", 0);
      printf("= PQexitPipelineMode once the results are read returned %d\n", PQexitPipelineMode(c));
      printf("= PQenterPipelineMode twice: first %d", PQenterPipelineMode(c));
      printf(", again %d\n", PQenterPipelineMode(c));
      printf("= PQsetSingleRowMode with nothing sent returned %d\n", PQsetSingleRowMode(c));
      printf("= PQsendQuery in pipeline mode returned %d\n", PQsendQuery(c, "select 1"));
      printf("= and said %s", PQerrorMessage(c));
      PQexitPipelineMode(c);
      PQfinish(c);
      return 0;
  }
  int main(int argc, char **argv)
  {
      if (argc < 2) {
          fprintf(stderr, "usage: aq <mode> [args]\n");
          return 2;
      }
      if (strcmp(argv[1], "version") == 0) {
          printf("= PQlibVersion %d\n", PQlibVersion());
          return 0;
      }
      if (argc < 3) {
          fprintf(stderr, "usage: aq <mode> <conninfo> [args]\n");
          return 2;
      }
      if (strcmp(argv[1], "connect") == 0)
          return do_connect(argv[2]);
      if (strcmp(argv[1], "async") == 0 && argc >= 4)
          return do_async(argv[2], argv[3]);
      if (strcmp(argv[1], "single") == 0 && argc >= 4)
          return do_single(argv[2], argv[3]);
      if (strcmp(argv[1], "chunk") == 0 && argc >= 5)
          return do_chunk(argv[2], argv[3], atoi(argv[4]));
      if (strcmp(argv[1], "pipe") == 0 && argc >= 4)
          return do_pipe(argv[2], atoi(argv[3]));
      if (strcmp(argv[1], "pipeerr") == 0)
          return do_pipeerr(argv[2]);
      if (strcmp(argv[1], "pipeflush") == 0)
          return do_pipeflush(argv[2]);
      if (strcmp(argv[1], "nonblock") == 0 && argc >= 4)
          return do_nonblock(argv[2], argv[3]);
      if (strcmp(argv[1], "trace") == 0 && argc >= 6)
          return do_trace(argv[2], atoi(argv[3]), argv[4], argv[5]);
      if (strcmp(argv[1], "refuse") == 0)
          return do_refuse(argv[2]);
      fprintf(stderr, "unknown mode or missing arguments\n");
      return 2;
  }
  CEOF
goal: |
  Read what an error does to a pipeline, what a flush request does instead of a sync,
  psql's own eight commands, and what the other two engines have in this place.
  
  Write four files in this folder.
  
  In `err.txt`: the whole of what `pipeerr` reports, which is four results with the
  pipeline status after each and then a statement sent after the sync; and the whole of
  what `refuse` reports, which is five refusals.
  
  In `flush.txt`: the whole of what `pipeflush` reports.
  
  In `psql.txt`: the eight commands as psql's own help lists them; then three statements
  queued and read in one pipeline; then one with a sync point and a partial read in the
  middle; then one with a flush request; then what a send outside pipeline mode says.
  
  In `other.txt`: the other server's two result sets from one send, its two row-at-a-time
  flags, one query through the first of them, the last two lines of two selects and a
  command counter, whether its two configuration programs are on the path and how many
  lines of its client's linkage mention its client library; then the file based engine's
  version, two statements in one call, three rows and the row its statement table holds,
  and a journal mode with a thousand rows loaded in one transaction and the files that
  leaves, and how many of its compile options mention threads and how many there are.
  
hints:
  - 'The backslash commands go into psql on its standard input, one per line, so `printf` with several arguments is the shape.'
  - 'A backslash inside a single-quoted string reaches psql as written, which is what these commands need.'
  - 'The command counter is a session one, so it counts only the statements of the connection that asks for it.'
  - 'The file based engine''s statement table is called `sqlite_stmt` and the query reading it is the statement it reports.'
solution: |
  cd /home/learner/lab/aq-t3
  W=/home/learner/lab/aq-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 6146" "unix_socket_directories = '$W'" "listen_addresses = '127.0.0.1'" "log_line_prefix = ''" "autovacuum = off" "log_statement = 'all'" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 6146 -d postgres -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 6146 -d postgres"
  C="host=127.0.0.1 port=6146 dbname=postgres user=learner sslmode=disable"
  gcc -O2 -Wall -o aq aq.c -I"$(pg_config --includedir)" -lpq && echo "compiled with no warnings" >> err.txt
  $Q -q -c "create table t (id int primary key, name text)" -c "insert into t select i, 'row ' || i from generate_series(1, 5) as i"
  $Q -q -c "create table b (id int primary key, name text)" -c "insert into b select i, 'row ' || i from generate_series(1, 1000) as i"
  ./aq pipeerr "$C" >> err.txt
  ./aq refuse "$C" >> err.txt
  ./aq pipeflush "$C" >> flush.txt
  $Q -c "\\?" 2>&1 | grep -E "pipeline|getresults|flushrequest|\\\bind" | sed -E "s/^ +//" >> psql.txt
  printf '%s\n' '\startpipeline' 'select 1 as a \bind \sendpipeline' 'select 2 as b \bind \sendpipeline' '\endpipeline' | $Q >> psql.txt
  printf '%s\n' '\startpipeline' 'select 11 as a \bind \sendpipeline' '\syncpipeline' '\getresults 1' 'select 12 as b \bind \sendpipeline' '\endpipeline' | $Q >> psql.txt
  printf '%s\n' '\startpipeline' 'select 21 as a \bind \sendpipeline' '\flushrequest' '\getresults' '\endpipeline' | $Q >> psql.txt
  printf '%s\n' 'select 1 as a \bind \sendpipeline' | $Q >> psql.txt 2>&1
  mysql learner -e "select 1 as a; select 2 as b" >> other.txt 2>&1
  mysql learner --help 2>&1 | grep -E "^  -(q|n), --(quick|unbuffered)" >> other.txt
  mysql learner -q -e "select id from (select 1 as id union all select 2) as s order by id" >> other.txt 2>&1
  mysql learner -e "select 1 as a; select 2 as b; show session status like 'Com_select'" 2>&1 | tail -2 >> other.txt
  for X in mysql_config mariadb_config; do printf '%s %s\n' "$X" "$(command -v $X || echo MISSING)" >> other.txt; done
  ldd /usr/bin/mysql | grep -ic mysqlclient >> other.txt
  sqlite3 :memory: "select sqlite_version() as version" >> other.txt
  sqlite3 :memory: "select 1 as a; select 2 as b" >> other.txt
  sqlite3 :memory: "create table u (i int)" "insert into u values (1), (2), (3)" "select i from u" "select sql, busy, run from sqlite_stmt" >> other.txt
  rm -f s.db
  sqlite3 s.db "pragma journal_mode" "create table u (i int)" "begin; insert into u select value from generate_series(1, 1000); commit;" "select count(*) as rows from u" >> other.txt
  ls s.db* >> other.txt
  sqlite3 :memory: "pragma compile_options" | grep -icE "thread" >> other.txt
  sqlite3 :memory: "pragma compile_options" | wc -l >> other.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "an error in a pipeline, and five refusals"
    run: cd /home/learner/lab/aq-t3 && test -s err.txt && cat err.txt
    expect: |
      compiled with no warnings
      = PQenterPipelineMode returned 1
      = three queries sent, the second of them bad
      = PQpipelineSync returned 1
      = err result 1 PGRES_TUPLES_OK, 1 rows, 1 columns, tag 'SELECT 1'
      = err result 1 first value '1'
      = err pipeline status after result 1 PQ_PIPELINE_ON
      = err result 2 PGRES_FATAL_ERROR, 0 rows, 0 columns, tag ''
      = err result 2 sqlstate 42703, message column "nosuch" does not exist
      = err pipeline status after result 2 PQ_PIPELINE_ABORTED
      = err result 3 PGRES_PIPELINE_ABORTED, 0 rows, 0 columns, tag ''
      = err pipeline status after result 3 PQ_PIPELINE_ABORTED
      = err result 4 PGRES_PIPELINE_SYNC, 0 rows, 0 columns, tag ''
      = err pipeline status after result 4 PQ_PIPELINE_ON
      = err read 4 results up to the sync
      = pipeline status after the sync PQ_PIPELINE_ON
      = PQpipelineSync returned 1
      = again result 1 PGRES_TUPLES_OK, 1 rows, 1 columns, tag 'SELECT 1'
      = again result 1 first value '4'
      = again result 2 PGRES_PIPELINE_SYNC, 0 rows, 0 columns, tag ''
      = again read 2 results up to the sync
      = PQexitPipelineMode returned 1
      = PQenterPipelineMode returned 1
      = PQexec in pipeline mode status PGRES_FATAL_ERROR
      = PQexec in pipeline mode said synchronous command execution functions are not allowed in pipeline mode
      = PQexitPipelineMode with a query pending returned 0
      = and said cannot exit pipeline mode while busy
      = refuse result 1 PGRES_TUPLES_OK, 1 rows, 1 columns, tag 'SELECT 1'
      = refuse result 1 first value '1'
      = refuse result 2 PGRES_PIPELINE_SYNC, 0 rows, 0 columns, tag ''
      = refuse read 2 results up to the sync
      = PQexitPipelineMode once the results are read returned 1
      = PQenterPipelineMode twice: first 1, again 1
      = PQsetSingleRowMode with nothing sent returned 0
      = PQsendQuery in pipeline mode returned 0
      = and said PQsendQuery not allowed in pipeline mode
  - name: "reading without a sync"
    run: cd /home/learner/lab/aq-t3 && test -s flush.txt && cat flush.txt
    expect: |
      = PQenterPipelineMode returned 1
      = PQsendFlushRequest returned 1
      = PQflush returned 0
      = flush result 1 PGRES_TUPLES_OK, 1 rows, 1 columns, tag 'SELECT 1'
      = flush result 1 first value '7'
      = pipeline status with no sync sent PQ_PIPELINE_ON
      = PQsendPipelineSync returned 1
      = PQflush returned 0
      = flush result 1 PGRES_PIPELINE_SYNC, 0 rows, 0 columns, tag ''
      = flush read 1 results up to the sync
      = PQexitPipelineMode returned 1
  - name: "psql drives it too"
    run: cd /home/learner/lab/aq-t3 && test -s psql.txt && cat psql.txt
    expect: |
      \bind [PARAM]...       set query parameters
      \bind_named STMT_NAME [PARAM]...
      \endpipeline           exit pipeline mode
      \flushrequest          send request to the server to flush its output buffer
      \getresults [NUM_RES]  read NUM_RES pending results, or all if no argument
      \sendpipeline          send an extended query to an ongoing pipeline
      \startpipeline         enter pipeline mode
      \syncpipeline          add a synchronisation point to an ongoing pipeline
       a 
      ---
       1
      (1 row)
      
       b 
      ---
       2
      (1 row)
      
       a  
      ----
       11
      (1 row)
      
       b  
      ----
       12
      (1 row)
      
       a  
      ----
       21
      (1 row)
      
      \sendpipeline not allowed outside of pipeline mode
       a 
      ---
       1
      (1 row)
  - name: "the other two engines"
    run: cd /home/learner/lab/aq-t3 && test -s other.txt && cat other.txt
    expect: |
      a
      1
      b
      2
        -n, --unbuffered    Flush buffer after each query.
        -q, --quick         Don't cache result, print it row by row. This may slow
      id
      1
      2
      Variable_name	Value
      Com_select	3
      mysql_config MISSING
      mariadb_config MISSING
      0
      3.46.1
      1
      2
      1
      2
      3
      select sql, busy, run from sqlite_stmt|1|1
      delete
      1000
      s.db
      4
      59
```
