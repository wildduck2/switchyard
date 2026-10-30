---
id: pg-recvlogical
title: "pg_recvlogical"
summary: "Stream a slot to a file with the program that ships with the server, and measure the two intervals that decide how much of the stream arrives twice."
minutes: 50
objectives:
  - "Create, read and drop a logical slot with pg_recvlogical instead of SQL"
  - "Read the verbose feedback lines and say which position the server advances the slot from"
  - "Measure what the fsync interval and the status interval each do to the slot"
  - "Explain why a stopped stream replays, and what that means for the output file"
  - "Compare the arrangement with reading a MySQL binary log and with a cursor row in SQLite"
---

The last lesson read a slot by calling functions in an ordinary SQL session. That is the clearest way to see what a slot is and the worst way to actually consume one, because every call is a new connection, a new decoding context and a new promise. A real consumer holds one connection open and is told about changes as they commit.

pg_recvlogical is that consumer, in the smallest form the server ships with. It opens a replication connection, asks a slot for changes, writes whatever the output plugin produces into a file, and keeps going until you stop it. It is the program behind every example in this module that needs a stream rather than a reading, and it is useful by itself for watching what a plugin produces.

It also has the one thing a SQL session has not got, which is a decision about when to tell the server how far it has got. Two command line options govern that decision, their defaults are ten seconds, and almost everything surprising about streaming a slot follows from them. Half of this lesson is about measuring what they do.

The lab is one cluster under /home/learner/lab/rv on port 5984 at the logical log level, with two tables, orders with an id and an amount and audit with an id and a note. After that there is the course MySQL server on 3306, where the same job needs no slot at all, and a SQLite file under lite where the position is a row you keep yourself.

## The program, and what it takes

```console runnable
$ pg_recvlogical --version
pg_recvlogical (PostgreSQL) 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
```

The program has three actions and they are mutually exclusive, one to create a slot, one to drop one, and one to stream.

```console runnable
$ pg_recvlogical --help
pg_recvlogical controls PostgreSQL logical decoding streams.

Usage:
  pg_recvlogical [OPTION]...

Action to be performed:
      --create-slot      create a new replication slot (for the slot's name see --slot)
      --drop-slot        drop the replication slot (for the slot's name see --slot)
      --start            start streaming in a replication slot (for the slot's name see --slot)

Options:
      --enable-failover  enable replication slot synchronization to standby servers when
                         creating a replication slot
  -E, --endpos=LSN       exit after receiving the specified LSN
  -f, --file=FILE        receive log into this file, - for stdout
  -F  --fsync-interval=SECS
                         time between fsyncs to the output file (default: 10)
      --if-not-exists    do not error if slot already exists when creating a slot
  -I, --startpos=LSN     where in an existing slot should the streaming start
  -n, --no-loop          do not loop on connection lost
  -o, --option=NAME[=VALUE]
                         pass option NAME with optional value VALUE to the
                         output plugin
  -P, --plugin=PLUGIN    use output plugin PLUGIN (default: test_decoding)
  -s, --status-interval=SECS
                         time between status packets sent to server (default: 10)
  -S, --slot=SLOTNAME    name of the logical replication slot
  -t, --enable-two-phase enable decoding of prepared transactions when creating a slot
      --two-phase        (same as --enable-two-phase, deprecated)
  -v, --verbose          output verbose messages
  -V, --version          output version information, then exit
  -?, --help             show this help, then exit

Connection options:
  -d, --dbname=DBNAME    database to connect to
  -h, --host=HOSTNAME    database server host or socket directory
  -p, --port=PORT        database server port number
  -U, --username=NAME    connect as specified database user
  -w, --no-password      never prompt for password
  -W, --password         force password prompt (should happen automatically)

Report bugs to <pgsql-bugs@lists.postgresql.org>.
PostgreSQL home page: <https://www.postgresql.org/>
```

Most of those options are about the stream rather than the slot. The slot is named with -S and nothing else identifies it. -P names the output plugin and matters only when creating, because the plugin is recorded in the slot. -f is where the output goes, with a single dash for standard output. -o passes an option through to the plugin, which is the same variadic list the reading functions took in the last lesson. -I and -E say where to start and where to stop. -n stops the program from reconnecting when the connection breaks, which is what you want in a script and not what you want in a service.

The two that this lesson is really about are -F and -s. The fsync interval is how often the program flushes its output file to disk. The status interval is how often it sends the server a status message saying where it has got to. Both default to ten seconds, and the section after the next three will measure what each of them is actually doing.

--enable-failover and --enable-two-phase are creation flags, the same two booleans the create function took, and neither does anything on an existing slot.

```console runnable
$ psql -w -p 5984 -d shop -c "select name, setting, unit from pg_settings where name in ('max_wal_senders', 'wal_sender_timeout', 'wal_level') order by name"
        name        | setting | unit 
--------------------+---------+------
 max_wal_senders    | 10      | 
 wal_level          | logical | 
 wal_sender_timeout | 60000   | ms
(3 rows)
```

A streaming pg_recvlogical is a replication connection and occupies one of max_wal_senders, alongside any standbys. wal_sender_timeout is how long the server will wait to hear something from it before giving up on the connection, which is the first reason the status interval exists at all. The level has to be logical, as the first lesson in this module established.

## Creating a slot without SQL

```console runnable
$ pg_recvlogical -d shop -p 5984 --slot feed --create-slot -P test_decoding
```

Nothing is printed, which is worth knowing because it means success is silent.

```console runnable
$ psql -w -p 5984 -d shop -c "select slot_name, plugin, slot_type, database, temporary, active from pg_replication_slots" -x
-[ RECORD 1 ]------------
slot_name | feed
plugin    | test_decoding
slot_type | logical
database  | shop
temporary | f
active    | f
```

That is the same row the SQL function produced in the last lesson, with the same plugin and the same type and the same database. There is nothing special about a slot created by this program, and SQL can read it, drop it and advance it.

```console runnable
$ pg_recvlogical -d shop -p 5984 --slot feed --create-slot -P test_decoding 2>&1
pg_recvlogical: error: could not send replication command "CREATE_REPLICATION_SLOT "feed" LOGICAL "test_decoding" ( SNAPSHOT 'nothing')": ERROR:  replication slot "feed" already exists
```

The refusal is the one from the last lesson, wrapped in the replication command that carried it. The quoted text is worth reading because it is the actual protocol command, and it includes SNAPSHOT 'nothing', which is how this program says it does not want the exported snapshot a new subscriber would need. It wants a slot and a starting position and nothing else.

```console runnable
$ pg_recvlogical -d shop -p 5984 --slot feed --create-slot -P test_decoding --if-not-exists 2>&1
```

With --if-not-exists the same call is silent and succeeds, which is what a service start script wants.

## A first stream into a file

Three statements against one row, the same three as the last lesson.

```console runnable
$ psql -w -q -p 5984 -d shop -c "insert into orders values (1, 10.00)"
```

```console runnable
$ psql -w -q -p 5984 -d shop -c "update orders set amount = 11.00 where id = 1"
```

```console runnable
$ psql -w -q -p 5984 -d shop -c "delete from orders where id = 1"
```

```console runnable
$ P1=$(psql -w -A -t -p 5984 -d shop -c "select pg_current_wal_lsn()")
```

That is the position the stream will be told to stop at. Without a stopping point the program waits for more changes for ever, which is the right behaviour for a service and no use in a lesson.

```console runnable
$ pg_recvlogical -d shop -p 5984 --slot feed --start -f /home/learner/lab/rv/out/a.txt --endpos "$P1" --no-loop -o include-xids=0 -v 2>&1 | grep -vE "confirming write" | sed -E 's|0/[0-9A-F]{6,}|<a position>|g'
pg_recvlogical: starting log streaming at 0/0 (slot feed)
pg_recvlogical: streaming initiated
pg_recvlogical: end position <a position> reached by WAL record at <a position>
```

Three lines of verbose output, with the feedback lines filtered out for now. The first says the stream starts at 0/0, which is not a position at all, it is the program saying it has no opinion and the slot should decide. The last says the stream ended because a WAL record reached the position asked for.

```console runnable
$ cat /home/learner/lab/rv/out/a.txt
BEGIN
table public.orders: INSERT: id[bigint]:1 amount[numeric]:10.00
COMMIT
BEGIN
table public.orders: UPDATE: id[bigint]:1 amount[numeric]:11.00
COMMIT
BEGIN
table public.orders: DELETE: id[bigint]:1
COMMIT
```

Nine lines for three statements, identical to what the function returned in the last lesson, because it is the same plugin decoding the same records. The program added nothing but the file.

```console runnable
$ psql -w -p 5984 -d shop -c "select active, confirmed_flush_lsn = '$P1' as flushed_to_the_end from pg_replication_slots where slot_name = 'feed'"
 active | flushed_to_the_end 
--------+--------------------
 f      | t
(1 row)
```

The slot is no longer active, because the program has exited, and its confirmed flush position is exactly the position given to --endpos. Reaching a stopping point is one of the two things that makes this program tell the server anything, and it is the only one that is exact.

```console runnable
$ grep -E "starting logical decoding|consistent point|Streaming transactions|no running transactions" /home/learner/lab/rv/p1.log | tail -6 | sed -E 's|0/[0-9A-F]{6,}|<a position>|g'
LOG:  logical decoding found consistent point at <a position>
DETAIL:  There are no running transactions.
LOG:  starting logical decoding for slot "feed"
DETAIL:  Streaming transactions committing after <a position>, reading WAL from <a position>.
LOG:  logical decoding found consistent point at <a position>
DETAIL:  There are no running transactions.
```

The server wrote four lines about that stream, in two pairs. Finding a consistent point is the decoder working out a position from which it can read the catalog safely, which it has to do once per connection. The second pair names the slot and then gives two positions that are not the same, and the difference matters. Transactions committing after the first position will be handed over. Reading starts from the second, which is earlier, because a transaction that committed after the first position may have started before it and its records have to be read to produce its changes.

## The file is appended to, not replaced

```console runnable
$ psql -w -q -p 5984 -d shop -c "insert into orders values (2, 20.00)"
```

```console runnable
$ P2=$(psql -w -A -t -p 5984 -d shop -c "select pg_current_wal_lsn()")
```

```console runnable
$ pg_recvlogical -d shop -p 5984 --slot feed --start -f /home/learner/lab/rv/out/a.txt --endpos "$P2" --no-loop -o include-xids=0
```

```console runnable
$ wc -l < /home/learner/lab/rv/out/a.txt
12
```

```console runnable
$ tail -3 /home/learner/lab/rv/out/a.txt
BEGIN
table public.orders: INSERT: id[bigint]:2 amount[numeric]:20.00
COMMIT
```

The file now holds twelve lines, the nine from before and three new ones. pg_recvlogical opens its output file for appending and never truncates it. That is the only sane choice for a program that is expected to be restarted, and it has a consequence that the section on intervals will make concrete, because a restart that replays changes appends them a second time and nothing in the file says so.

## Three ways to be refused

```console runnable
$ pg_recvlogical -d shop -p 5984 --slot feed --start --endpos "$P2" --no-loop 2>&1
pg_recvlogical: error: no target file specified
pg_recvlogical: hint: Try "pg_recvlogical --help" for more information.
```

There is no default output file and no implicit standard output. A single dash is how you ask for standard output, and leaving -f out entirely is an error before any connection is made.

```console runnable
$ pg_recvlogical -d shop -p 5984 --slot feed --start -f - -o nosuchoption=1 --endpos "$P2" --no-loop 2>&1
pg_recvlogical: error: could not send replication command "START_REPLICATION SLOT "feed" LOGICAL 0/0 ("nosuchoption" '1')": ERROR:  option "nosuchoption" = "1" is unknown
CONTEXT:  slot "feed", output plugin "test_decoding", in the startup callback
pg_recvlogical: error: disconnected
```

An option the plugin does not recognise is refused by the plugin, not by the program and not by the parser. The whole START_REPLICATION command is quoted back, including the option list, and then the CONTEXT line names the slot, the plugin, and the callback the plugin was in when it complained. That context line is how you tell a plugin error from a server error when a stream will not start.

```console runnable
$ pg_recvlogical -d shop -p 5984 --slot nosuch --start -f - --endpos "$P2" --no-loop 2>&1
pg_recvlogical: error: could not send replication command "START_REPLICATION SLOT "nosuch" LOGICAL 0/0": ERROR:  replication slot "nosuch" does not exist
pg_recvlogical: error: disconnected
```

A slot that does not exist is refused in the same shape. In all three cases the program then reports that it disconnected, which is the last thing it does before exiting.

## While it is running

Everything so far started, read and exited. A consumer stays up, so the rest of the Postgres half runs the program in the background and looks at it from outside.

```console runnable
$ psql -w -q -p 5984 -d shop -c "insert into audit values (1, 'one')"
```

```console runnable
$ touch /home/learner/lab/rv/out/live.txt
```

```console runnable
$ pg_recvlogical -d shop -p 5984 --slot feed --start -f /home/learner/lab/rv/out/live.txt -o include-xids=0 -F 3600 -s 3600 -v > /home/learner/lab/rv/out/live.err 2>&1 < /dev/null &
```

Two things about that command. The output file is created first, because the wait after it counts lines and a file that does not exist yet is an error rather than a count. And both intervals are set to an hour on purpose, which turns off everything the next two sections are going to measure, so that what the program does without them is visible first.

```console runnable
$ timeout 60 sh -c 'until [ "$(wc -l < /home/learner/lab/rv/out/live.txt)" -ge 3 ]; do sleep 1; done'
```

```console runnable
$ cat /home/learner/lab/rv/out/live.txt
BEGIN
table public.audit: INSERT: id[bigint]:1 note[text]:'one'
COMMIT
```

The change arrived while the program sat there waiting for more. This is the difference between a stream and a reading, and it is the whole reason the program exists.

```console runnable
$ psql -w -p 5984 -d shop -c "select s.application_name, s.state, a.backend_type from pg_stat_replication s join pg_stat_activity a using (pid)"
 application_name |   state   | backend_type 
------------------+-----------+--------------
 pg_recvlogical   | streaming | walsender
(1 row)
```

From the server's point of view this is a replication client, exactly like a standby. The application name is the program's own, the state is streaming, and the backend serving it is a walsender. Every monitoring query from the replication module applies to it unchanged.

```console runnable
$ psql -w -p 5984 -d shop -c "select slot_name, active, active_pid = (select pid from pg_stat_replication) as is_the_walsender from pg_replication_slots where slot_name = 'feed'"
 slot_name | active | is_the_walsender 
-----------+--------+------------------
 feed      | t      | t
(1 row)
```

The slot is active and the process holding it is that walsender.

```console runnable
$ pg_recvlogical -d shop -p 5984 --slot feed --start -f - --endpos "$P2" --no-loop 2>&1 | sed -E 's/PID [0-9]+/PID <a number>/'
pg_recvlogical: error: could not send replication command "START_REPLICATION SLOT "feed" LOGICAL 0/0": ERROR:  replication slot "feed" is active for PID <a number>
pg_recvlogical: error: disconnected
```

A second reader is refused, by the same error a second subscriber would get, naming the process id of the first. A slot has one reader because it is one position, which is the fourth refusal and the most common one in practice, because it is what the obvious reaction to a stuck consumer produces.

## What the slot learns, and when

```console runnable
$ psql -w -q -p 5984 -d shop -c "insert into audit values (2, 'two')"
```

```console runnable
$ timeout 60 sh -c 'until [ "$(wc -l < /home/learner/lab/rv/out/live.txt)" -ge 6 ]; do sleep 1; done'
```

```console runnable
$ tail -3 /home/learner/lab/rv/out/live.txt
BEGIN
table public.audit: INSERT: id[bigint]:2 note[text]:'two'
COMMIT
```

Six lines in the file now, two transactions, both received by a program that is still running.

```console runnable
$ A1=$(psql -w -A -t -p 5984 -d shop -c "select confirmed_flush_lsn from pg_replication_slots where slot_name = 'feed'")
```

```console runnable
$ pkill -INT -x pg_recvlogical
```

```console runnable
$ timeout 60 sh -c 'until [ "$(pgrep -c -x pg_recvlogical)" = "0" ]; do sleep 1; done'
```

```console runnable
$ psql -w -p 5984 -d shop -c "select active, confirmed_flush_lsn = '$A1' as exactly_where_it_was from pg_replication_slots where slot_name = 'feed'"
 active | exactly_where_it_was 
--------+----------------------
 f      | t
(1 row)
```

The program is gone and the slot is not active, and its confirmed flush position is exactly where it was before the interrupt, with two transactions already written to disk on the other side of it. The server was never told.

```console runnable
$ cat /home/learner/lab/rv/out/live.err
pg_recvlogical: starting log streaming at 0/0 (slot feed)
pg_recvlogical: streaming initiated
pg_recvlogical: confirming write up to 0/0, flush to 0/0 (slot feed)
pg_recvlogical: received interrupt signal, exiting
```

The verbose log says why. Four lines for the whole life of that stream, of which one is a status message, sent at startup before any change had arrived, promising a write position of 0/0 and a flush position of 0/0. After that the status interval was an hour, so nothing else was ever sent, and the interrupt that stopped the program sent nothing either. The program says it received an interrupt signal and exits, and that is all it does.

This is the fact to take out of the lesson. Stopping a logical stream does not confirm what it received. The slot moves when the program says so on a timer, or when it reaches a stopping point, and at no other moment.

## And so it comes twice

```console runnable
$ P3=$(psql -w -A -t -p 5984 -d shop -c "select pg_current_wal_lsn()")
```

```console runnable
$ pg_recvlogical -d shop -p 5984 --slot feed --start -f /home/learner/lab/rv/out/live.txt -o include-xids=0 --endpos "$P3" --no-loop
```

```console runnable
$ wc -l < /home/learner/lab/rv/out/live.txt
12
```

```console runnable
$ grep -c "note\[text\]:'two'" /home/learner/lab/rv/out/live.txt
2
```

```console runnable
$ psql -w -p 5984 -d shop -c "select confirmed_flush_lsn = '$P3' as at_the_end from pg_replication_slots where slot_name = 'feed'"
 at_the_end 
------------
 t
(1 row)
```

Twelve lines where there were six, and the second row arrives a second time. Everything the first stream received and did not confirm was sent again, into a file that is opened for appending, so the duplicate is now in the output with nothing marking it. The slot is at the new stopping point because this stream reached one.

That is what at least once means in this context, and it is not a weakness of this program in particular. Any consumer of a logical slot can be stopped between receiving a change and confirming it, and the server has no way to know which of the two happened. The only question is how much of the stream is in that window, and that is what the next two sections measure.

## How often it promises

```console runnable
$ psql -w -q -p 5984 -d shop -c "insert into audit values (3, 'three')"
```

```console runnable
$ psql -w -A -t -p 5984 -d shop -c "select confirmed_flush_lsn from pg_replication_slots where slot_name = 'feed'" > /home/learner/lab/rv/out/b1.txt
```

```console runnable
$ touch /home/learner/lab/rv/out/fast.txt
```

```console runnable
$ pg_recvlogical -d shop -p 5984 --slot feed --start -f /home/learner/lab/rv/out/fast.txt -o include-xids=0 -F 1 -s 1 > /home/learner/lab/rv/out/fast.err 2>&1 < /dev/null &
```

Same stream, with both intervals at one second instead of an hour.

```console runnable
$ timeout 60 sh -c 'until [ "$(wc -l < /home/learner/lab/rv/out/fast.txt)" -ge 3 ]; do sleep 1; done'
```

```console runnable
$ timeout 40 sh -c 'until [ "$(psql -w -A -t -p 5984 -d shop -c "select confirmed_flush_lsn from pg_replication_slots")" != "$(cat /home/learner/lab/rv/out/b1.txt)" ]; do sleep 1; done'
```

```console runnable
$ psql -w -p 5984 -d shop -c "select active, confirmed_flush_lsn > '$(cat /home/learner/lab/rv/out/b1.txt)' as moved_while_streaming from pg_replication_slots where slot_name = 'feed'"
 active | moved_while_streaming 
--------+-----------------------
 t      | t
(1 row)
```

The slot moved while the program was still running. Nothing exited, nothing reached a stopping point, and nobody called a function. The status message the program sends on its timer is what moved it.

```console runnable
$ pkill -KILL -x pg_recvlogical
```

```console runnable
$ timeout 60 sh -c 'until [ "$(pgrep -c -x pg_recvlogical)" = "0" ]; do sleep 1; done'
```

```console runnable
$ psql -w -p 5984 -d shop -c "select confirmed_flush_lsn > '$(cat /home/learner/lab/rv/out/b1.txt)' as still_ahead_after_a_kill from pg_replication_slots where slot_name = 'feed'"
 still_ahead_after_a_kill 
--------------------------
 t
(1 row)
```

And the position survives being killed outright, because it was confirmed a second after it was received rather than not at all. The same SIGKILL that lost two transactions in the earlier section now loses nothing, and the only difference between the two runs is a number on the command line.

So the duplicate window is the interval, not the manner of death. With the defaults it is the last ten seconds of changes, which is a reasonable answer for a program that has to assume it will be killed, and a number worth lowering in a consumer that cannot cheaply tolerate a repeat.

## Written, and promised

The two intervals are not interchangeable, and the next run shows which one the server actually listens to.

```console runnable
$ psql -w -q -p 5984 -d shop -c "insert into audit values (4, 'four')"
```

```console runnable
$ psql -w -A -t -p 5984 -d shop -c "select confirmed_flush_lsn from pg_replication_slots where slot_name = 'feed'" > /home/learner/lab/rv/out/b2.txt
```

```console runnable
$ touch /home/learner/lab/rv/out/slow.txt
```

```console runnable
$ pg_recvlogical -d shop -p 5984 --slot feed --start -f /home/learner/lab/rv/out/slow.txt -o include-xids=0 -F 3600 -s 1 -v > /home/learner/lab/rv/out/slow.err 2>&1 < /dev/null &
```

The status interval is one second and the fsync interval is an hour. The program will talk constantly and flush nothing.

```console runnable
$ timeout 60 sh -c 'until [ "$(wc -l < /home/learner/lab/rv/out/slow.txt)" -ge 3 ]; do sleep 1; done'
```

```console runnable
$ timeout 12 sh -c 'until [ "$(psql -w -A -t -p 5984 -d shop -c "select confirmed_flush_lsn from pg_replication_slots")" != "$(cat /home/learner/lab/rv/out/b2.txt)" ]; do sleep 1; done'
```

```console runnable
$ psql -w -p 5984 -d shop -c "select confirmed_flush_lsn = '$(cat /home/learner/lab/rv/out/b2.txt)' as unmoved from pg_replication_slots where slot_name = 'feed'"
 unmoved 
---------
 t
(1 row)
```

That wait gave up after twelve seconds, and the slot has not moved, although the program has been sending status messages every second the whole time.

```console runnable
$ head -4 /home/learner/lab/rv/out/slow.err | sed -E 's|0/[0-9A-F]{6,}|<a position>|g'
pg_recvlogical: starting log streaming at 0/0 (slot feed)
pg_recvlogical: streaming initiated
pg_recvlogical: confirming write up to 0/0, flush to 0/0 (slot feed)
pg_recvlogical: confirming write up to <a position>, flush to 0/0 (slot feed)
```

The reason is in the fourth line. The program is reporting two positions, one for what it has written and one for what it has flushed, and the flush position is still 0/0 because the fsync interval has not elapsed. The server advances a slot from the flush position only, and a flush position of 0/0 is a promise about nothing.

```console runnable
$ pkill -KILL -x pg_recvlogical
```

```console runnable
$ timeout 60 sh -c 'until [ "$(pgrep -c -x pg_recvlogical)" = "0" ]; do sleep 1; done'
```

That stream is stopped like the others, and it leaves the slot exactly where it found it, with four lines of decoded output on disk and nothing on the server to say so.

The division of labour is therefore exact. -s decides how often the program speaks. -F decides what it is allowed to say. A slot follows the slower of the two, and a consumer that lowers one and not the other has changed nothing.

The underlying rule is the same one the durability module spends its time on, in [[durability-and-recovery]]. A consumer may only promise what it has made durable, because the promise is what lets the server throw away the log behind it. pg_recvlogical does those two things in that order, every time, which is why it can hand you a change twice and cannot hand you nothing.

## Starting somewhere else

```console runnable
$ P4=$(psql -w -A -t -p 5984 -d shop -c "select confirmed_flush_lsn from pg_replication_slots where slot_name = 'feed'")
```

That is where the slot is now, which is behind, because the stream in the last section confirmed nothing before it was killed.

```console runnable
$ psql -w -q -p 5984 -d shop -c "insert into audit values (5, 'five')"
```

```console runnable
$ P5=$(psql -w -A -t -p 5984 -d shop -c "select pg_current_wal_lsn()")
```

```console runnable
$ pg_recvlogical -d shop -p 5984 --slot feed --start -f - --endpos "$P5" --no-loop -o include-xids=0
BEGIN
table public.audit: INSERT: id[bigint]:4 note[text]:'four'
COMMIT
BEGIN
table public.audit: INSERT: id[bigint]:5 note[text]:'five'
COMMIT
```

Two transactions, and the first of them is the one the last section received and never confirmed. It has now been delivered twice in this lesson, once into a file and once onto the screen, which is the point made again with different numbers.

```console runnable
$ pg_recvlogical -d shop -p 5984 --slot feed --start -f - --endpos "$P5" --no-loop -o include-xids=0
```

The same call a second time returns nothing. This stream did reach a stopping point, so it confirmed, so there is nothing left.

```console runnable
$ pg_recvlogical -d shop -p 5984 --slot feed --start -f - -I "$P4" --endpos "$P5" --no-loop -o include-xids=0
```

```console runnable
$ pg_recvlogical -d shop -p 5984 --slot feed --start -f - -I '0/1000000' --endpos "$P5" --no-loop -o include-xids=0
```

Both of those asked to start from a position the slot has already passed, one of them from the position the slot held a moment ago and one from a position far in the past, and both returned nothing at all.

```console runnable
$ grep -c "has been already streamed" /home/learner/lab/rv/p1.log
2
```

```console runnable
$ grep "has been already streamed" /home/learner/lab/rv/p1.log | tail -1 | sed -E 's| 0/[0-9A-F]{6,}$| <where the slot already is>|'
LOG:  0/1000000 has been already streamed, forwarding to <where the slot already is>
```

The server logged what it did with each request. The position asked for has already been streamed, so the server forwards the request to where the slot actually is and streams from there. Nothing is refused and nothing is replayed, which makes --startpos useless for going back and perfectly good for skipping forward, which is its actual purpose.

```console runnable
$ psql -w -p 5984 -d shop -c "select restart_lsn <= confirmed_flush_lsn as the_slot_holds_the_log_behind_it from pg_replication_slots where slot_name = 'feed'"
 the_slot_holds_the_log_behind_it 
----------------------------------
 t
(1 row)
```

The log behind the slot is still being held, which is what the first lesson in this module measured, and it is tempting to think that makes a rewind possible. It does not. The slot's position is the server's answer to where this consumer is, and like the advance function in the last lesson it only ever moves forward. A consumer that needs to go back needs a copy of the slot made before the fact, or a new slot and a new initial copy.

## Dropping it

```console runnable
$ pg_recvlogical -d shop -p 5984 --slot feed --drop-slot
```

```console runnable
$ psql -w -p 5984 -d shop -c "select count(*) as slots from pg_replication_slots"
 slots 
-------
     0
(1 row)
```

```console runnable
$ pg_recvlogical -d shop -p 5984 --slot feed --drop-slot 2>&1
pg_recvlogical: error: could not send replication command "DROP_REPLICATION_SLOT "feed"": ERROR:  replication slot "feed" does not exist
```

Dropping is silent too, and dropping a slot that is not there is an error through the same replication command. A slot is the only thing this program leaves behind on the server, and it is the thing that holds the log, so a pg_recvlogical you have forgotten about is a disk filling up with no process to point at. The last lesson of this module is about exactly that.

## The same job in MySQL

MySQL has a program for this as well, and the arrangement around it is the opposite one. There is no slot, no position on the server, and no way for the server to refuse a second reader.

```console runnable
$ mysql -e "drop user if exists 'labstream'@'127.0.0.1'"; mysql -e "create user 'labstream'@'127.0.0.1' identified by 'labpass'"; mysql -e "grant replication slave on *.* to 'labstream'@'127.0.0.1'"
```

```console runnable
$ mysql -NB -e "select user, host, plugin from mysql.user where user = 'labstream'"
labstream	127.0.0.1	caching_sha2_password
```

The account needs only the replication privilege, and its authentication plugin is the one that makes a plain connection ask for the server's public key, which is what the extra option in the reader's command line is for.

```console runnable
$ mysql -e "drop database if exists streamlab"; mysql -e "create database streamlab"; mysql streamlab -e "create table audit (id bigint primary key, note text)"
```

```console runnable
$ M1=$(mysql -NB -e "show binary log status" | cut -f1)
```

```console runnable
$ M2=$(mysql -NB -e "show binary log status" | cut -f2)
```

A reader has to be told which file to start from and at what offset, because there is nothing on the server that knows. Those two values are what a replica keeps in a table, as the replication module showed, and here they are kept in two shell variables.

```console runnable
$ mysql streamlab -e "insert into audit values (1, 'one'), (2, 'two')"
```

```console runnable
$ mysql streamlab -e "update audit set note = 'ONE' where id = 1"
```

```console runnable
$ MYSQL_PWD=labpass mysqlbinlog --read-from-remote-server --host=127.0.0.1 --port=3306 --user=labstream --get-server-public-key --to-last-log --start-position=$M2 --base64-output=DECODE-ROWS --verbose $M1 > /home/learner/lab/rv/out/mb1.txt 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ grep "^###" /home/learner/lab/rv/out/mb1.txt
### INSERT INTO `streamlab`.`audit`
### SET
###   @1=1
###   @2='one'
### INSERT INTO `streamlab`.`audit`
### SET
###   @1=2
###   @2='two'
### UPDATE `streamlab`.`audit`
### WHERE
###   @1=1
###   @2='one'
### SET
###   @1=1
###   @2='ONE'
```

Fifteen lines for two statements, and no decoding step anywhere, because the binary log is already row changes. The insert carries the new values for both rows, and the update carries the old row in its WHERE half and the new row in its SET half. The program is formatting what the server wrote, not interpreting records.

```console runnable
$ MYSQL_PWD=labpass mysqlbinlog --read-from-remote-server --host=127.0.0.1 --port=3306 --user=labstream --get-server-public-key --to-last-log --start-position=$M2 --base64-output=DECODE-ROWS --verbose $M1 2>/dev/null | grep "^###" | md5sum
030adc7a9cf2a56dd68efa66900de473  -
```

```console runnable
$ MYSQL_PWD=labpass mysqlbinlog --read-from-remote-server --host=127.0.0.1 --port=3306 --user=labstream --get-server-public-key --to-last-log --start-position=$M2 --base64-output=DECODE-ROWS --verbose $M1 2>/dev/null | grep "^###" | md5sum
030adc7a9cf2a56dd68efa66900de473  -
```

The same range read twice gives the same bytes, because nothing on the server is tracking a reader. There is no peek and no get here, there is only reading.

```console runnable
$ mysql -NB -e "select count(*) as readers_the_server_remembers from performance_schema.replication_connection_configuration"
0
```

That is the sentence about the whole difference. The view that holds what a reader is doing has no rows on this server, because a source remembers nothing about anybody reading its log. The position is the reader's, kept wherever the reader keeps things.

```console runnable
$ MYSQL_PWD=labpass mysqlbinlog --read-from-remote-server --host=127.0.0.1 --port=3306 --user=labstream --get-server-public-key --stop-never --start-position=$M2 --base64-output=DECODE-ROWS --verbose $M1 > /home/learner/lab/rv/out/mb2.txt 2>/dev/null < /dev/null &
```

```console runnable
$ timeout 60 sh -c 'until [ "$(grep -c "^###" /home/learner/lab/rv/out/mb2.txt)" -ge 15 ]; do sleep 1; done'
```

```console runnable
$ mysql -NB -e "select user, command, state from information_schema.processlist where command like 'Binlog Dump%'"
labstream	Binlog Dump	Source has sent all binlog to replica; waiting for more updates
```

With --stop-never the program behaves like pg_recvlogical, staying connected and waiting. The server shows it as a binary log dump thread, in the state that says it has sent everything and is waiting for more, which is the same thing pg_stat_replication said about the other program with different words.

```console runnable
$ mysql streamlab -e "insert into audit values (3, 'three')"
```

```console runnable
$ timeout 60 sh -c 'until [ "$(grep -c "^###" /home/learner/lab/rv/out/mb2.txt)" -ge 19 ]; do sleep 1; done'
```

```console runnable
$ grep -c "^###" /home/learner/lab/rv/out/mb2.txt
19
```

The new row arrives on the open connection.

```console runnable
$ pkill -TERM -x mysqlbinlog
```

```console runnable
$ timeout 60 sh -c 'until [ "$(pgrep -c -x mysqlbinlog)" = "0" ]; do sleep 1; done'
```

```console runnable
$ mysql -e "drop user 'labstream'@'127.0.0.1'"; mysql -e "drop database streamlab"
```

And stopping it leaves nothing to clean up. No slot, no position, no log held back, and nothing to drop. That is the trade in one line. A position on the server is what lets the server protect the log a consumer has not read, refuse a second consumer, and fill its own disk for a consumer that went away. A position with the consumer costs the server nothing and protects nothing.

## And in SQLite

There is no stream here at all. What there is is a change log fed by a trigger and a file holding one number, which is enough to show the one thing this lesson is about.

```console runnable
$ cat /home/learner/lab/rv/lite/consume.sh
#!/bin/sh
D=/home/learner/lab/rv/lite
P=$(cat $D/pos.txt 2>/dev/null || echo 0)
sqlite3 $D/app.db "select seq || '|' || op || '|' || id from changelog where seq > $P order by seq" >> $D/out.txt
sqlite3 $D/app.db "select max(seq) from changelog" > $D/pos.txt
```

Three lines of shell. Read the position, append everything above it to the output, write down the new position. The order of those last two lines is the whole subject.

```console runnable
$ sqlite3 /home/learner/lab/rv/lite/app.db "insert into orders values (1, 10.0), (2, 20.0), (3, 30.0);"
```

```console runnable
$ sqlite3 /home/learner/lab/rv/lite/app.db "select seq, op, id from changelog order by seq"
1|I|1
2|I|2
3|I|3
```

```console runnable
$ sh /home/learner/lab/rv/lite/consume.sh
```

```console runnable
$ cat /home/learner/lab/rv/lite/out.txt
1|I|1
2|I|2
3|I|3
```

```console runnable
$ cat /home/learner/lab/rv/lite/pos.txt
3
```

```console runnable
$ sh /home/learner/lab/rv/lite/consume.sh
```

```console runnable
$ wc -l < /home/learner/lab/rv/lite/out.txt
3
```

Three rows consumed, the position written down, and a second run that adds nothing because there is nothing above the position.

```console runnable
$ sqlite3 /home/learner/lab/rv/lite/app.db "insert into orders values (4, 40.0);"
```

```console runnable
$ cat /home/learner/lab/rv/lite/crash.sh
#!/bin/sh
D=/home/learner/lab/rv/lite
P=$(cat $D/pos.txt 2>/dev/null || echo 0)
sqlite3 $D/app.db "select seq || '|' || op || '|' || id from changelog where seq > $P order by seq" >> $D/out.txt
```

Now the same script with the last line removed, which is what a consumer that dies after writing its output looks like.

```console runnable
$ sh /home/learner/lab/rv/lite/crash.sh
```

```console runnable
$ cat /home/learner/lab/rv/lite/pos.txt
3
```

```console runnable
$ sh /home/learner/lab/rv/lite/consume.sh
```

```console runnable
$ cat /home/learner/lab/rv/lite/out.txt
1|I|1
2|I|2
3|I|3
4|I|4
4|I|4
```

```console runnable
$ grep -c "|I|4" /home/learner/lab/rv/lite/out.txt
2
```

The row is in the output twice. That is pg_recvlogical with the fsync done and the status message not sent, and it is the failure the whole middle of this lesson measured.

```console runnable
$ sqlite3 /home/learner/lab/rv/lite/app.db "insert into orders values (5, 50.0);"
```

```console runnable
$ cat /home/learner/lab/rv/lite/ahead.sh
#!/bin/sh
D=/home/learner/lab/rv/lite
sqlite3 $D/app.db "select max(seq) from changelog" > $D/pos.txt
```

```console runnable
$ sh /home/learner/lab/rv/lite/ahead.sh
```

The other half on its own, which is a consumer that writes down its position before it writes its output.

```console runnable
$ cat /home/learner/lab/rv/lite/pos.txt
5
```

```console runnable
$ sh /home/learner/lab/rv/lite/consume.sh
```

```console runnable
$ grep -c "|I|5" /home/learner/lab/rv/lite/out.txt
0
```

```console runnable
$ cat /home/learner/lab/rv/lite/out.txt
1|I|1
2|I|2
3|I|3
4|I|4
4|I|4
```

The row for id 5 never arrives and never will. Nothing is in the output, nothing is in the log, and the position says it has been dealt with.

Those are the only two orders available, and they are not symmetrical. Write first and you can repeat yourself. Promise first and you can lose. pg_recvlogical always does it in the first order, which is why the lesson is about duplicates and not about gaps, and why no amount of configuration will turn it into exactly once.

The third option is the one SQLite has and Postgres has not, which is to do both in one transaction in one file, so that the position and the output cannot disagree. That is what the rolled back get in the last lesson could not do, because the slot lives outside any transaction, and it is the reason a consumer of a slot has to keep its own idea of what it has applied if it needs more than at least once.

## What to remember

pg_recvlogical opens a replication connection, asks a slot for changes and writes the plugin's output to a file. Creating, streaming and dropping a slot with it leaves exactly the same catalog row as doing it in SQL.

The output file is opened for appending and is never truncated, so a restart that replays changes puts them in the file a second time with nothing marking the join.

A slot moves when the program sends a status message on its timer, or when a stream reaches the position given to --endpos. Stopping the program does not move it. An interrupt confirms nothing, and everything received since the last status message arrives again on the next connection.

-s is how often the program speaks and -F is how often it flushes. The server advances a slot from the flushed position only, so a short status interval with a long fsync interval moves nothing. Both default to ten seconds, which is the size of the duplicate window.

--startpos cannot go back. A position the slot has already passed is silently forwarded to where the slot is, and the server writes a line saying so. The option is for skipping forward, not for replaying.

One slot has one reader. A second pg_recvlogical on the same slot is refused with the process id of the first, which is also what happens when somebody tries to fix a stuck consumer by starting another one.

Everything pg_stat_replication says about a standby it says about this program too, because it is the same kind of connection, with a walsender on the other end and the slot's active_pid pointing at it.

MySQL inverts the arrangement. There is no slot, the server remembers nothing about a reader, the same range reads the same twice, and the position lives with the reader. Nothing is held back for a reader that goes away, and nothing is refused to a second one.

The two failure orders are the whole subject. Write the output and then record the position and a crash between them repeats work. Record the position and then write the output and a crash between them loses it. Only a database that can do both in one transaction, like the SQLite half of this lesson, avoids the choice.

```quiz
id: rv-q1
question: A pg_recvlogical has written six lines into its output file and is then stopped with an interrupt. Where is the slot's confirmed flush position?
options:
  - text: Exactly where it was before the stream started, if no status message had been sent
    correct: true
    explain: The lesson measured it. With the status interval set to an hour, the only status message sent was the one at startup, for 0/0, and the interrupt sent nothing. The slot was byte for byte where it had been, with two transactions already in the file.
  - text: At the position of the last change written to the file
    why: Writing to the file tells the server nothing. The server only knows what a status message tells it.
  - text: At the position of the last change, because the program flushes on exit
    why: The verbose log for that stream has four lines and none of them is a status message after the first. Nothing was flushed to the server.
  - text: Undefined, because the slot was still marked active
    why: The slot was read after the process was gone and reported active as false. The position was perfectly well defined and perfectly stale.
```

```quiz
id: rv-q2
question: pg_recvlogical is running with --fsync-interval 3600 and --status-interval 1, and its verbose output repeats a line saying it is confirming a write position and a flush position of 0/0. Why does the slot not move?
options:
  - text: The server advances a slot from the flush position, and the flush position is still 0/0
    correct: true
    explain: That is the measurement in the lesson. The program spoke every second for twelve seconds and the slot did not move, because what it was reporting as flushed was nothing. The write position is information, the flush position is the promise.
  - text: Because the status interval has to be lower than the fsync interval
    why: It was lower. One second against an hour. The order of the two numbers is not the problem.
  - text: Because a slot only moves when the program exits
    why: The run with both intervals at one second moved the slot while the program was still streaming.
  - text: Because 0/0 means the slot has nothing to confirm yet
    why: Three lines of decoded output had already been written to the file when the wait gave up.
```

```quiz
id: rv-q3
question: What does reaching the position given to --endpos do to the slot?
options:
  - text: It flushes and confirms exactly that position, whatever the two intervals are set to
    correct: true
    explain: The first stream in the lesson used the default intervals, ran for well under a second, and left the slot's confirmed flush position equal to the position given, which was then checked with an equality test.
  - text: It leaves the slot where the last status message left it
    why: The run was far shorter than the ten second default, so no status message on a timer could have been sent, and the position was still exact.
  - text: It confirms the position of the last transaction handed over, which may be earlier
    why: The equality in the lesson is against the position given to --endpos, not against the last commit.
  - text: Nothing, because --endpos only controls when the program exits
    why: It controls when the program exits and it is one of the two moments the program confirms.
```

```quiz
id: rv-q4
question: A consumer was stopped and restarted, and its output file now holds a transaction twice. What should be fixed?
options:
  - text: Nothing in the program. The consumer has to tolerate a repeat, or record what it has applied itself
    correct: true
    explain: The window can be made smaller with the two intervals but it cannot be closed. The lesson's SQLite section is the reason, because the only arrangement that avoids the choice is one where the position and the output are written in the same transaction, and a slot is not in your transaction.
  - text: Pass a flag to make the program truncate its output file on start
    why: There is no such flag and there should not be, since truncating would throw away changes that were confirmed.
  - text: Use --startpos to resume from the last line in the file
    why: A position the slot has already passed is silently forwarded to where the slot is. The option cannot resume from behind.
  - text: Set both intervals to zero so that every change is confirmed immediately
    why: Lowering them shrinks the window, which the lesson measured at one second, but a change can still arrive between the write and the status message.
```

```quiz
id: rv-q5
question: pg_recvlogical is started with --startpos set to a position the slot passed an hour ago. What happens?
options:
  - text: The server forwards the request to the slot's own position and streams from there, and writes a line saying it did
    correct: true
    explain: Two such requests were made in the lesson, one from the slot's recent position and one from 0/1000000, and both returned nothing. The server log holds a line for each, saying the position has already been streamed and naming where it forwarded to.
  - text: The stream starts at the position given and replays everything after it
    why: Both attempts returned nothing at all, although the log behind the slot was still being held.
  - text: The program refuses to start and names the slot's minimum position
    why: That is what pg_replication_slot_advance does when asked to go backwards. This program is not refused, it is quietly moved forward.
  - text: The slot is rewound to that position
    why: A slot only ever moves forward. Nothing in the server will move one back.
```

```quiz
id: rv-q6
question: A consumer looks stuck, so somebody starts a second pg_recvlogical against the same slot. What does the second one say?
options:
  - text: That the replication slot is active for a process id
    correct: true
    explain: It is the same refusal a second subscriber gets, and the lesson produced it deliberately while the first stream was running. A slot is one position and has one reader.
  - text: Both stream, and each gets every change
    why: That would need two positions. A copy of the slot, as the last lesson showed, is how you get a second cursor.
  - text: The second one waits until the first disconnects
    why: There is no queue. The command is refused and the program reports that it disconnected.
  - text: The first one is disconnected and the second takes over
    why: Nothing takes a slot away from a live reader. That is what makes the refusal annoying and what makes the position safe.
```

```quiz
id: rv-q7
question: What does the server log line about a stream starting say that the catalog does not?
options:
  - text: Two positions, the commit boundary changes will be sent after and the earlier position reading starts from
    correct: true
    explain: The detail line gives both. They differ because a transaction that committed after the boundary may have started before it, so its records have to be read from earlier in the log to produce its changes.
  - text: The name of the output plugin the slot was created with
    why: That is in the catalog, in the plugin column.
  - text: How many changes the stream is about to hand over
    why: Nothing knows that in advance. A logical stream has no end until a commit record arrives.
  - text: The process id of the consumer
    why: That is in the slot's active_pid, which the lesson compared against pg_stat_replication.
```

```quiz
id: rv-q8
question: What does a MySQL source remember about a client reading its binary log with mysqlbinlog?
options:
  - text: Nothing. There is no slot and no recorded position, and the same range reads the same twice
    correct: true
    explain: The lesson read one range twice and got the same checksum both times, and the view that would hold a reader's configuration had no rows at all. The position belongs to the reader.
  - text: A position per reader, in a table in the mysql schema
    why: A replica keeps its own position in a table on the replica. A source keeps nothing.
  - text: A slot, created automatically when the reader connects
    why: There is no equivalent of a slot. That is why nothing is held back for a reader that goes away.
  - text: The file and offset of the last event the reader acknowledged
    why: There is no acknowledgement in this direction. The reader asks for a file and an offset every time it connects.
```

```quiz
id: rv-q9
question: A script consumes a change log by writing its output and then recording its position, and crashes between the two. A second script records its position first and then writes its output, and crashes between the two. What is the difference?
options:
  - text: The first repeats work and the second loses it
    correct: true
    explain: The lesson ran both halves against the same SQLite change log. The output half on its own produced the row for id 4 twice. The position half on its own meant the row for id 5 never arrived and never would.
  - text: Both repeat work, because neither recorded the position
    why: The second one did record it, before writing anything, which is exactly why the change it never wrote is now unreachable.
  - text: Both lose work, because a crash between two steps always loses the step that did not run
    why: The first one's step that did not run was the position, so the work was done twice rather than lost.
  - text: There is no difference as long as both run again
    why: Running again fixes the first case by repeating and cannot fix the second, because nothing anywhere records that the change was skipped.
```

```task
id: rv-stream
title: A slot and a stream, without SQL
folder: /home/learner/lab/rv-stream
timeout: 300
setup: |
  mkdir -p /home/learner/lab/rv-stream
  rm -f /home/learner/lab/rv-stream/slot.txt /home/learner/lab/rv-stream/changes.txt /home/learner/lab/rv-stream/flushed.txt /home/learner/lab/rv-stream/nofile.txt
goal: |
  Build one cluster on port 5992 at the logical log level with a database called shop and a table orders with a bigint id and a numeric amount. Create a logical slot called feed with pg_recvlogical rather than with SQL, write an insert, an update and a delete against one row, and stream them to a file with a stopping point. Write four files:

  1. `slot.txt` -- one line with three words, the slot's plugin, its type and the database it belongs to
  2. `changes.txt` -- the stream's output, with transaction identifiers left out
  3. `flushed.txt` -- one word, whether the slot's confirmed flush position is equal to the position the stream was told to stop at
  4. `nofile.txt` -- both lines the program prints when --start is given nowhere to write
hints:
  - The create action needs the slot name and the plugin and prints nothing at all when it works.
  - Turn off the transaction identifiers with the plugin option the last lesson used, so that the output is the same every run.
  - The stopping point can be the cluster's current write position, read with pg_current_wal_lsn before the stream starts.
  - A single dash asks for standard output. Leaving the file option out altogether is the error the fourth file wants.
solution: |
  cd /home/learner/lab/rv-stream
  rm -f slot.txt changes.txt flushed.txt nofile.txt p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "wal_level = logical" "port = 5992" "unix_socket_directories = '/home/learner/lab/rv-stream'" >> p/postgresql.conf
  pg_ctl -D p -l p.log start
  export PGHOST=/home/learner/lab/rv-stream
  timeout 90 sh -c 'until psql -w -p 5992 -d postgres -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -q -p 5992 -d postgres -c "create database shop"
  psql -w -q -p 5992 -d shop -c "create table orders (id bigint primary key, amount numeric(10,2))"
  pg_recvlogical -d shop -p 5992 --slot feed --create-slot -P test_decoding
  psql -w -A -t -p 5992 -d shop -c "select plugin || ' ' || slot_type || ' ' || database from pg_replication_slots where slot_name = 'feed'" > slot.txt
  psql -w -q -p 5992 -d shop -c "insert into orders values (1, 10.00)"
  psql -w -q -p 5992 -d shop -c "update orders set amount = 11.00 where id = 1"
  psql -w -q -p 5992 -d shop -c "delete from orders where id = 1"
  E=$(psql -w -A -t -p 5992 -d shop -c "select pg_current_wal_lsn()")
  pg_recvlogical -d shop -p 5992 --slot feed --start -f changes.txt --endpos "$E" --no-loop -o include-xids=0
  psql -w -A -t -p 5992 -d shop -c "select confirmed_flush_lsn = '$E' from pg_replication_slots where slot_name = 'feed'" > flushed.txt
  pg_recvlogical -d shop -p 5992 --slot feed --start --endpos "$E" --no-loop > nofile.txt 2>&1
  cat slot.txt changes.txt flushed.txt nofile.txt
checks:
  - name: "the slot the program created"
    run: cd /home/learner/lab/rv-stream && test -s slot.txt && cat slot.txt
    expect: |
      test_decoding logical shop
  - name: "three statements, nine lines"
    run: cd /home/learner/lab/rv-stream && test -s changes.txt && cat changes.txt
    expect: |
      BEGIN
      table public.orders: INSERT: id[bigint]:1 amount[numeric]:10.00
      COMMIT
      BEGIN
      table public.orders: UPDATE: id[bigint]:1 amount[numeric]:11.00
      COMMIT
      BEGIN
      table public.orders: DELETE: id[bigint]:1
      COMMIT
  - name: "the stopping point confirmed the slot"
    run: cd /home/learner/lab/rv-stream && test -s flushed.txt && cat flushed.txt
    expect: |
      t
  - name: "nowhere to write"
    run: cd /home/learner/lab/rv-stream && test -s nofile.txt && cat nofile.txt
    expect: |
      pg_recvlogical: error: no target file specified
      pg_recvlogical: hint: Try "pg_recvlogical --help" for more information.
```

```task
id: rv-twice
title: A stream that was stopped, and the change that came twice
folder: /home/learner/lab/rv-twice
timeout: 300
setup: |
  mkdir -p /home/learner/lab/rv-twice
  rm -f /home/learner/lab/rv-twice/before.txt /home/learner/lab/rv-twice/unmoved.txt /home/learner/lab/rv-twice/after.txt /home/learner/lab/rv-twice/count.txt
goal: |
  Build one cluster on port 5993 at the logical log level with a database called shop and a table audit with a bigint id and a text note. Create a slot called feed, write two rows, and stream them into a file with both intervals set to an hour so that nothing is ever confirmed. Kill the stream, then run it again with a stopping point, and show what the output file holds. Write four files:

  1. `before.txt` -- a copy of the output file as it stood when the stream was killed
  2. `unmoved.txt` -- one word, whether the slot's confirmed flush position is exactly what it was before the stream was killed
  3. `after.txt` -- a copy of the output file after the second stream has finished
  4. `count.txt` -- one line, how many times the second row appears in that file
hints:
  - Create the output file before starting the stream in the background, so that a wait on its line count has a file to count.
  - An hour for the fsync interval and an hour for the status interval is enough to stop the program from confirming anything.
  - Wait for the line count to reach six rather than sleeping, then read the slot's position, then kill the program by name.
  - The output file is opened for appending, so the second stream does not need a new one. Count the matching lines with grep.
solution: |
  cd /home/learner/lab/rv-twice
  rm -f before.txt unmoved.txt after.txt count.txt feed.txt feed.err p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "wal_level = logical" "port = 5993" "unix_socket_directories = '/home/learner/lab/rv-twice'" >> p/postgresql.conf
  pg_ctl -D p -l p.log start
  export PGHOST=/home/learner/lab/rv-twice
  timeout 90 sh -c 'until psql -w -p 5993 -d postgres -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -q -p 5993 -d postgres -c "create database shop"
  psql -w -q -p 5993 -d shop -c "create table audit (id bigint primary key, note text)"
  pg_recvlogical -d shop -p 5993 --slot feed --create-slot -P test_decoding
  psql -w -q -p 5993 -d shop -c "insert into audit values (1, 'one')"
  psql -w -q -p 5993 -d shop -c "insert into audit values (2, 'two')"
  touch feed.txt
  pg_recvlogical -d shop -p 5993 --slot feed --start -f feed.txt -o include-xids=0 -F 3600 -s 3600 > feed.err 2>&1 &
  timeout 60 sh -c 'until [ "$(wc -l < /home/learner/lab/rv-twice/feed.txt)" -ge 6 ]; do sleep 1; done'
  B=$(psql -w -A -t -p 5993 -d shop -c "select confirmed_flush_lsn from pg_replication_slots where slot_name = 'feed'")
  pkill -KILL -x pg_recvlogical
  timeout 60 sh -c 'until [ "$(pgrep -c -x pg_recvlogical)" = "0" ]; do sleep 1; done'
  cp feed.txt before.txt
  psql -w -A -t -p 5993 -d shop -c "select confirmed_flush_lsn = '$B' from pg_replication_slots where slot_name = 'feed'" > unmoved.txt
  E=$(psql -w -A -t -p 5993 -d shop -c "select pg_current_wal_lsn()")
  pg_recvlogical -d shop -p 5993 --slot feed --start -f feed.txt -o include-xids=0 --endpos "$E" --no-loop
  cp feed.txt after.txt
  grep -c "note\[text\]:'two'" after.txt > count.txt
  cat before.txt unmoved.txt after.txt count.txt
checks:
  - name: "what the stream had received"
    run: cd /home/learner/lab/rv-twice && test -s before.txt && cat before.txt
    expect: |
      BEGIN
      table public.audit: INSERT: id[bigint]:1 note[text]:'one'
      COMMIT
      BEGIN
      table public.audit: INSERT: id[bigint]:2 note[text]:'two'
      COMMIT
  - name: "the slot was never told"
    run: cd /home/learner/lab/rv-twice && test -s unmoved.txt && cat unmoved.txt
    expect: |
      t
  - name: "and so the file holds it twice"
    run: cd /home/learner/lab/rv-twice && test -s after.txt && cat after.txt
    expect: |
      BEGIN
      table public.audit: INSERT: id[bigint]:1 note[text]:'one'
      COMMIT
      BEGIN
      table public.audit: INSERT: id[bigint]:2 note[text]:'two'
      COMMIT
      BEGIN
      table public.audit: INSERT: id[bigint]:1 note[text]:'one'
      COMMIT
      BEGIN
      table public.audit: INSERT: id[bigint]:2 note[text]:'two'
      COMMIT
  - name: "counted"
    run: cd /home/learner/lab/rv-twice && test -s count.txt && cat count.txt
    expect: |
      2
```

```task
id: rv-start
title: One reader, and no going back
folder: /home/learner/lab/rv-start
timeout: 300
setup: |
  mkdir -p /home/learner/lab/rv-start
  rm -f /home/learner/lab/rv-start/active.txt /home/learner/lab/rv-start/forwarded.txt /home/learner/lab/rv-start/option.txt /home/learner/lab/rv-start/gone.txt
goal: |
  Build one cluster on port 5994 at the logical log level with a database called shop and a table audit with a bigint id and a text note. Create a slot called feed and collect four refusals, one from the server and three from the program. Write four files:

  1. `active.txt` -- both lines a second pg_recvlogical prints while the first one is streaming, with the process id replaced by the words PID <a number>
  2. `forwarded.txt` -- the one line the server logs when a stream asks to start from 0/1000000 on a slot that is further ahead, with the position it forwarded to replaced by the words <where the slot already is>
  3. `option.txt` -- all three lines the program prints when a plugin option it does not know is passed
  4. `gone.txt` -- the one line the program prints when asked to drop a slot that does not exist
hints:
  - The first stream has to be running when the second one starts, so put it in the background and wait for its output file to have three lines in it.
  - Replace the process id with sed before writing the file, since it is different on every run.
  - Consume everything with a stopping point first, so that the slot is ahead of the position the next stream asks for.
  - The server logs the forwarding at LOG level with the default settings, so an empty log line prefix is enough to make the line exact.
solution: |
  cd /home/learner/lab/rv-start
  rm -f active.txt forwarded.txt option.txt gone.txt feed.txt feed.err p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "wal_level = logical" "port = 5994" "unix_socket_directories = '/home/learner/lab/rv-start'" >> p/postgresql.conf
  pg_ctl -D p -l p.log start
  export PGHOST=/home/learner/lab/rv-start
  timeout 90 sh -c 'until psql -w -p 5994 -d postgres -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -q -p 5994 -d postgres -c "create database shop"
  psql -w -q -p 5994 -d shop -c "create table audit (id bigint primary key, note text)"
  pg_recvlogical -d shop -p 5994 --slot feed --create-slot -P test_decoding
  psql -w -q -p 5994 -d shop -c "insert into audit values (1, 'one')"
  touch feed.txt
  pg_recvlogical -d shop -p 5994 --slot feed --start -f feed.txt -o include-xids=0 > feed.err 2>&1 &
  timeout 60 sh -c 'until [ "$(wc -l < /home/learner/lab/rv-start/feed.txt)" -ge 3 ]; do sleep 1; done'
  pg_recvlogical -d shop -p 5994 --slot feed --start -f - --no-loop 2>&1 | sed -E 's/PID [0-9]+/PID <a number>/' > active.txt
  pkill -INT -x pg_recvlogical
  timeout 60 sh -c 'until [ "$(pgrep -c -x pg_recvlogical)" = "0" ]; do sleep 1; done'
  psql -w -q -p 5994 -d shop -c "insert into audit values (2, 'two')"
  E=$(psql -w -A -t -p 5994 -d shop -c "select pg_current_wal_lsn()")
  pg_recvlogical -d shop -p 5994 --slot feed --start -f - --endpos "$E" --no-loop -o include-xids=0 > /dev/null
  pg_recvlogical -d shop -p 5994 --slot feed --start -f - -I '0/1000000' --endpos "$E" --no-loop -o include-xids=0
  grep "has been already streamed" p.log | tail -1 | sed -E 's| 0/[0-9A-F]{6,}$| <where the slot already is>|' > forwarded.txt
  pg_recvlogical -d shop -p 5994 --slot feed --start -f - -o nosuchoption=1 --endpos "$E" --no-loop > option.txt 2>&1
  pg_recvlogical -d shop -p 5994 --slot other --drop-slot > gone.txt 2>&1
  cat active.txt forwarded.txt option.txt gone.txt
checks:
  - name: "one slot, one reader"
    run: cd /home/learner/lab/rv-start && test -s active.txt && cat active.txt
    expect: |
      pg_recvlogical: error: could not send replication command "START_REPLICATION SLOT "feed" LOGICAL 0/0": ERROR:  replication slot "feed" is active for PID <a number>
      pg_recvlogical: error: disconnected
  - name: "a position the slot has passed"
    run: cd /home/learner/lab/rv-start && test -s forwarded.txt && cat forwarded.txt
    expect: |
      LOG:  0/1000000 has been already streamed, forwarding to <where the slot already is>
  - name: "an option the plugin does not know"
    run: cd /home/learner/lab/rv-start && test -s option.txt && cat option.txt
    expect: |
      pg_recvlogical: error: could not send replication command "START_REPLICATION SLOT "feed" LOGICAL 0/0 ("nosuchoption" '1')": ERROR:  option "nosuchoption" = "1" is unknown
      CONTEXT:  slot "feed", output plugin "test_decoding", in the startup callback
      pg_recvlogical: error: disconnected
  - name: "a slot that is not there"
    run: cd /home/learner/lab/rv-start && test -s gone.txt && cat gone.txt
    expect: |
      pg_recvlogical: error: could not send replication command "DROP_REPLICATION_SLOT "other"": ERROR:  replication slot "other" does not exist
```
