---
id: autocommit
title: "Autocommit"
summary: "PostgreSQL has no autocommit setting. Search the settings for the word and nothing comes back, because the behaviour everyone calls autocommit is a rule in the protocol and a habit in every client, not a knob on the server. That matters, because the clients disagree about where the boundary goes. This lesson finds four different answers to one question - how much of my work is in a transaction right now - from the same psql binary, depending on whether the statements arrived in one string, in separate options, from a file, or from a file with one extra flag. Then it moves to a driver, where the default is the opposite of psql's, and watches a connection sit in the state that operations teams fear most: holding a transaction open with no query running at all."
minutes: 50
objectives:
  - Show that the server has no autocommit setting and say where the behaviour comes from
  - Explain why several statements in one string stand or fall together
  - Compare a script run statement by statement with the same script in one transaction
  - Turn psql's AUTOCOMMIT off and say what it sends and when
  - Use ON_ERROR_ROLLBACK and name the mechanism it hides
  - Open and close transactions from a driver, and read the connection's transaction status
  - Recognize an idle in transaction connection in pg_stat_activity and say what it is holding
sources:
  - title: "PostgreSQL psql reference"
    url: https://www.postgresql.org/docs/18/app-psql.html
  - title: "PostgreSQL multiple statements in a simple query"
    url: https://www.postgresql.org/docs/18/protocol-flow.html#PROTOCOL-FLOW-MULTI-STATEMENT
resources:
  - kind: reference
    title: "psycopg 3 transactions"
    url: https://www.psycopg.org/psycopg3/docs/basic/transactions.html
  - kind: reference
    title: "PostgreSQL pg_stat_activity"
    url: https://www.postgresql.org/docs/18/monitoring-stats.html#MONITORING-PG-STAT-ACTIVITY-VIEW
  - kind: reference
    title: "MySQL autocommit"
    url: https://dev.mysql.com/doc/refman/8.4/en/innodb-autocommit-commit-rollback.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

Autocommit is the name people give to the behaviour the previous lesson demonstrated: a statement sent with no transaction open gets one opened and closed around it. The name suggests a switch somewhere, and the first thing to establish is that on this server there is no such switch.

What there is instead is a rule in the wire protocol, and then a layer of client behaviour on top of it that varies by client and by how you invoked it. This lesson pins down where the boundary actually falls in four different psql invocations and in a driver, because getting that wrong is how a script that looked atomic turns out to have committed the first half of its work.

```console runnable
$ mkdir -p /home/learner/lab/ac-lab && cd /home/learner/lab/ac-lab && rm -f *.py *.sql ac.db && psql -q -c "DROP TABLE IF EXISTS ac_t" 2>/dev/null; mysql learner -N -B -e "drop table if exists ac_m" 2>/dev/null; echo ready
ready
$ psql -tAc "select count(*) from pg_settings where name like '%autocommit%'"
0
```

No setting by that name, and no setting with that word anywhere in it. There was one, a long time ago, and it was removed precisely because a server-side switch for this is a trap: it changes the meaning of every statement every client sends, and a client that assumes the default is wrong in a way it cannot detect.

## The boundary is the message, not the statement

The rule in the protocol is about messages, not statements. A simple query message may carry several statements separated by semicolons, and when it does, the server wraps the whole message in one implicit transaction. Prove it the same way the previous lesson did, by recording the transaction id each insert ran under.

```console runnable
$ psql -q -c "create table ac_t (id int, x xid8)" -c "insert into ac_t values (1, pg_current_xact_id()); insert into ac_t values (2, pg_current_xact_id())" && psql -q -tA -F '|' -c "select count(*), count(distinct x) from ac_t"
2|1
```

Two inserts in one string, one transaction id. No `BEGIN` was written. The implicit transaction covered both because they arrived together.

That has a consequence worth seeing rather than being told. Put a failing statement at the end of such a string.

```console runnable
$ psql -q -c "truncate ac_t" -c "insert into ac_t values (1, pg_current_xact_id()); select 1/0" 2>&1 | head -2
ERROR:  division by zero
$ psql -q -tAc "select count(*) from ac_t"
0
```

The insert succeeded and then was discarded, because the division that followed it in the same message failed and the implicit transaction around the message rolled back. Nothing in the text said the two were related.

Now send exactly the same three statements as three separate options.

```console runnable
$ psql -q -c "insert into ac_t values (1, pg_current_xact_id())" -c "select 1/0" -c "insert into ac_t values (2, pg_current_xact_id())" 2>&1 | head -2
ERROR:  division by zero
$ psql -q -tA -F '|' -c "select count(*), count(distinct x) from ac_t"
2|2
```

Two rows and two transaction ids. The first insert committed before the error, and the second one ran after it, because each option is its own message and therefore its own implicit transaction. The error did not stop psql and did not reach backwards.

So the same three statements, over the same connection, in the same order, produced no rows one way and two rows the other. The difference is entirely in how they were packaged.

## A file is a sequence of messages

A script file behaves like the second case, not the first: psql reads it statement by statement and sends each one separately.

```console runnable
$ cd /home/learner/lab/ac-lab && printf 'insert into ac_t values (10, pg_current_xact_id());\ninsert into ac_t values (11, pg_current_xact_id());\nselect 1/0;\ninsert into ac_t values (12, pg_current_xact_id());\n' > ac1.sql && cat ac1.sql
insert into ac_t values (10, pg_current_xact_id());
insert into ac_t values (11, pg_current_xact_id());
select 1/0;
insert into ac_t values (12, pg_current_xact_id());
$ cd /home/learner/lab/ac-lab && psql -q -c "truncate ac_t" && psql -q -f ac1.sql 2>&1 | head -2
psql:ac1.sql:3: ERROR:  division by zero
$ psql -q -tA -F '|' -c "select count(*), count(distinct x) from ac_t"
3|3
```

Three rows from four statements, each in a transaction of its own. The error named the file and the line, psql reported it, and then carried straight on to the next statement. This is the default and it is almost never what a migration wants: a schema change script that fails in the middle leaves the database in the state the first half of the script produced.

One flag changes it.

```console runnable
$ cd /home/learner/lab/ac-lab && psql -q -c "truncate ac_t" && psql -q --single-transaction -f ac1.sql 2>&1 | head -3
psql:ac1.sql:3: ERROR:  division by zero
psql:ac1.sql:4: ERROR:  current transaction is aborted, commands ignored until end of transaction block
$ psql -q -tAc "select count(*) from ac_t"
0
```

Zero rows. `--single-transaction`, which also has the short form `-1`, puts a `BEGIN` before the first statement and a `COMMIT` after the last, so the whole file is one transaction. The second error line is the thing to notice: once a transaction has hit an error, every statement after it is refused with that message until the transaction ends. That state has a lesson of its own, two along from here.

A migration runner that does not pass this flag is relying on every statement in the file being independently safe, which is a property nobody checks.

## psql has a switch of its own

psql exposes its side of the arrangement as a variable, along with two others that matter here.

```console runnable
$ printf '\\echo :AUTOCOMMIT :ON_ERROR_ROLLBACK :ON_ERROR_STOP\n' | psql -q -tA
on off off
```

`AUTOCOMMIT` on is the default, and it means psql sends your statements as they are and lets the server wrap them. Turn it off and psql starts sending a `BEGIN` of its own before the first statement that needs one.

```console runnable
$ printf '\\set AUTOCOMMIT off\ninsert into ac_t values (20, pg_current_xact_id());\n' | psql -q && psql -q -tAc "select count(*) from ac_t"
0
$ printf '\\set AUTOCOMMIT off\ninsert into ac_t values (21, pg_current_xact_id());\ncommit;\n' | psql -q && psql -q -tAc "select count(*) from ac_t"
1
```

The first insert is gone and the second is there. Neither script wrote `BEGIN`. With the variable off, the insert opened a transaction that only an explicit `COMMIT` would close, and the first script reached the end of its input instead, so psql disconnected and the server rolled the transaction back.

You can watch psql open the transaction before you have written anything that needs one.

```console runnable
$ printf '\\set AUTOCOMMIT off\nselect pg_current_xact_id_if_assigned() is null as no_id_yet;\nselect count(*) from pg_stat_activity where pid = pg_backend_pid() and xact_start is not null;\nrollback;\n' | psql -q -tA
t
1
```

The first line says no transaction id has been assigned, because nothing has been written. The second says this session nonetheless has a transaction open, because `xact_start` is set. Those two facts together are the whole shape of the thing: a transaction exists, it is holding a snapshot, and it has not spent a transaction id because it has not written. It will hold that snapshot until somebody ends it.

This is the mode most drivers connect in, which is why the driver section below is the one that matters for production.

## The savepoint psql can hide for you

The third variable turns on a convenience that is worth understanding rather than just enabling. First the behaviour without it: an error inside an explicit transaction poisons the rest of the transaction.

```console runnable
$ psql -q -c "truncate ac_t"; printf 'begin;\ninsert into ac_t values (30, pg_current_xact_id());\nselect 1/0;\ninsert into ac_t values (31, pg_current_xact_id());\ncommit;\n' | psql -q 2>&1 | head -2
ERROR:  division by zero
ERROR:  current transaction is aborted, commands ignored until end of transaction block
$ psql -q -tAc "select count(*) from ac_t"
0
```

Both inserts are gone. The second never ran, and the `COMMIT` at the end of an aborted transaction behaves as a rollback, so the first went too.

Now the same script with the variable on.

```console runnable
$ printf '\\set ON_ERROR_ROLLBACK on\nbegin;\ninsert into ac_t values (30, pg_current_xact_id());\nselect 1/0;\ninsert into ac_t values (31, pg_current_xact_id());\ncommit;\n' | psql -q 2>&1 | head -2
ERROR:  division by zero
$ psql -q -tA -F '|' -c "select count(*), count(distinct x) from ac_t"
2|1
```

Both inserts landed, in one transaction, and only the division complained. What psql did was send a savepoint before every statement in the transaction and roll back to it when a statement failed, so the failure never reached the transaction as a whole.

That is genuinely useful at an interactive prompt, where a typo should not cost you twenty minutes of work. It is a poor default for a script, because it quietly converts all or nothing into most of it, and because a savepoint per statement is not free. Savepoints get their own lesson shortly.

## From a driver

psql is a client written for people. A driver is a client written for programs, and it makes the opposite default choice. This sandbox has psycopg, the usual PostgreSQL driver for Python.

```console runnable
$ cd /home/learner/lab/ac-lab && psql -q -c "truncate ac_t" && printf 'import psycopg\nc = psycopg.connect("dbname=learner")\nprint("autocommit", c.autocommit)\nprint("status", c.info.transaction_status.name)\nc.execute("insert into ac_t values (1, pg_current_xact_id())")\nprint("status", c.info.transaction_status.name)\nc.close()\n' > drv.py && cat drv.py
import psycopg
c = psycopg.connect("dbname=learner")
print("autocommit", c.autocommit)
print("status", c.info.transaction_status.name)
c.execute("insert into ac_t values (1, pg_current_xact_id())")
print("status", c.info.transaction_status.name)
c.close()
$ cd /home/learner/lab/ac-lab && python3 drv.py && psql -q -tAc "select count(*) from ac_t"
autocommit False
status IDLE
status INTRANS
0
```

Read that in order. The connection reports autocommit as false, which is the default and is required of a driver by the Python database API. Immediately after connecting its transaction status is `IDLE`, meaning connected with no transaction open. After one insert the status is `INTRANS`, meaning a transaction is open. Then the program closed the connection without committing, and the row is not in the table.

No error was raised and nothing in the program looked wrong. The row simply never existed, in the same way the psql script with `AUTOCOMMIT off` lost its insert. A program that forgets to commit loses its writes silently.

Add the commit.

```console runnable
$ cd /home/learner/lab/ac-lab && printf 'import psycopg\nc = psycopg.connect("dbname=learner")\nc.execute("insert into ac_t values (2, pg_current_xact_id())")\nc.commit()\nprint("status", c.info.transaction_status.name)\nc.close()\n' > drv2.py && python3 drv2.py && psql -q -tAc "select count(*) from ac_t"
status IDLE
1
```

The status is back to `IDLE` after the commit, and the row is there. `IDLE` is the state to want on a pooled connection that is not in use.

Setting autocommit on the connection gives you psql's default behaviour instead.

```console runnable
$ cd /home/learner/lab/ac-lab && printf 'import psycopg\nc = psycopg.connect("dbname=learner", autocommit=True)\nc.execute("insert into ac_t values (3, pg_current_xact_id())")\nprint("status", c.info.transaction_status.name)\nc.close()\n' > drv3.py && python3 drv3.py && psql -q -tAc "select count(*) from ac_t"
status IDLE
2
```

The status after the insert is `IDLE` rather than `INTRANS`, and the row survived a close with no commit, because there was nothing left open to lose.

The idiomatic way to get a transaction with a guaranteed end is the connection as a context manager, which commits when the block finishes normally.

```console runnable
$ cd /home/learner/lab/ac-lab && printf 'import psycopg\nwith psycopg.connect("dbname=learner") as c:\n    c.execute("insert into ac_t values (4, pg_current_xact_id())")\nprint("the block ended")\n' > drv4.py && python3 drv4.py && psql -q -tAc "select count(*) from ac_t"
the block ended
3
```

No `commit()` call anywhere, and the row is there. Now the same block with an exception raised inside it.

```console runnable
$ cd /home/learner/lab/ac-lab && printf 'import psycopg\ntry:\n    with psycopg.connect("dbname=learner") as c:\n        c.execute("insert into ac_t values (5, pg_current_xact_id())")\n        raise RuntimeError("the application failed here")\nexcept RuntimeError as e:\n    print("raised:", e)\n' > drv5.py && python3 drv5.py && psql -q -tAc "select count(*) from ac_t"
raised: the application failed here
3
```

Still three rows. The exception was an ordinary Python error with nothing to do with the database, and the block rolled the transaction back on the way out. That is the pattern to reach for: the transaction boundary is the block, and any way of leaving the block that is not success rolls it back.

There is a third status, and it is the one that confuses people reading a traceback.

```console runnable
$ cd /home/learner/lab/ac-lab && printf 'import psycopg\nc = psycopg.connect("dbname=learner")\ntry:\n    c.execute("select 1/0")\nexcept Exception as e:\n    print(type(e).__name__, c.info.transaction_status.name)\ntry:\n    c.execute("select 1")\nexcept Exception as e:\n    print(type(e).__name__)\nc.rollback()\nprint("after rollback", c.info.transaction_status.name)\n' > drv6.py && python3 drv6.py
DivisionByZero INERROR
InFailedSqlTransaction
after rollback IDLE
```

The first error is the real one. The second is the aborted state again, reported by the driver as a different exception class, and it is what a program sees for every statement it tries after the first failure until something rolls back. Code that catches database errors and carries on without rolling back turns one failure into a connection that refuses everything, and the traceback it eventually prints names the second error rather than the first.

## What it looks like from the server

A driver connection with autocommit off, holding a transaction open while the application does something else, has a name in `pg_stat_activity`.

```console runnable
$ (python3 -c "import psycopg, time; c = psycopg.connect('dbname=learner'); c.execute('select count(*) from ac_t'); time.sleep(4); c.close()" > /dev/null 2>&1) &
$ until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done; psql -tA -F '|' -c "select state, xact_start is not null, query from pg_stat_activity where state = 'idle in transaction'"
idle in transaction|t|select count(*) from ac_t
$ wait; echo "the driver session has gone"
the driver session has gone
```

`idle in transaction` means the connection is running nothing and holding a transaction anyway. The `query` column shows the last statement it ran, which is often mistaken for a statement that is still running - it finished long ago, and what the connection is doing now is nothing at all.

What it is holding is not nothing. It is holding a snapshot, which blocks vacuum from cleaning up rows newer than it anywhere in the database, and any locks its statements took, and a connection slot. A sleeping four seconds is harmless; the same shape with a slow HTTP call inside the transaction, on every request, is how a healthy database develops table bloat and a lock queue at the same time. A later lesson in this module bounds it with two timeouts, and [[monitoring]] covers finding it on a running server.

The same program with autocommit on sits in a different state.

```console runnable
$ (python3 -c "import psycopg, time; c = psycopg.connect('dbname=learner', autocommit=True); c.execute('select count(*) from ac_t'); time.sleep(4); c.close()" > /dev/null 2>&1) &
$ until psql -tAc "select count(*) from pg_stat_activity where state = 'idle' and backend_type = 'client backend' and pid <> pg_backend_pid()" | grep -qx 1; do sleep 0.1; done; psql -tA -F '|' -c "select state, xact_start is null, query from pg_stat_activity where backend_type = 'client backend' and pid <> pg_backend_pid()"
idle|t|select count(*) from ac_t
$ wait; echo "that one held nothing open"
that one held nothing open
```

`idle` rather than `idle in transaction`, and `xact_start` is null. The `query` column still shows the same last statement, which is the proof that the column tells you nothing about whether anything is running. The state column is the one to read.

psycopg gives you a block for the case where you want autocommit on and a transaction around a particular piece of work.

```console runnable
$ cd /home/learner/lab/ac-lab && printf 'import psycopg\nc = psycopg.connect("dbname=learner", autocommit=True)\nwith c.transaction():\n    c.execute("insert into ac_t values (6, pg_current_xact_id())")\nprint("committed", c.execute("select count(*) from ac_t").fetchone()[0])\ntry:\n    with c.transaction():\n        c.execute("insert into ac_t values (7, pg_current_xact_id())")\n        raise RuntimeError("no")\nexcept RuntimeError:\n    pass\nprint("after the failed block", c.execute("select count(*) from ac_t").fetchone()[0])\n' > drv7.py && python3 drv7.py
committed 4
after the failed block 4
```

Four rows both times. The first block committed its insert, the second rolled its own back, and outside the blocks every statement still commits on its own. That combination - autocommit on by default, an explicit block where a group is needed - keeps connections out of `idle in transaction` without giving up grouping where it matters.

## Other engines

MySQL puts the switch on the server as a session variable, which is what people are usually remembering when they look for one in PostgreSQL.

```console runnable
$ mysql learner -N -B -e "select @@autocommit"
1
$ mysql learner -N -B -e "create table ac_m (id int) engine=innodb; insert into ac_m values (1); select count(*) from ac_m"
1
```

On by default, so the insert is committed when it returns. Turn it off for the connection and the same statement behaves like psql with `AUTOCOMMIT off`.

```console runnable
$ mysql learner -N -B --init-command="set autocommit=0" -e "insert into ac_m values (2); select count(*) from ac_m"
2
$ mysql learner -N -B -e "select count(*) from ac_m"
1
```

Two rows inside the session that inserted, one row from the next session. The insert was never committed and the client exited, so it was rolled back. Note where the setting was put: `--init-command` runs it on every connection, which is how a connection pool would do it, and is how an application ends up with autocommit off without a line of its own code saying so.

```console runnable
$ mysql learner -N -B --init-command="set autocommit=0" -e "insert into ac_m values (2); commit; select count(*) from ac_m" && mysql learner -N -B -e "select count(*) from ac_m"
2
2
```

With the commit, both sessions agree. The difference from PostgreSQL is not the behaviour but where it is configured: a MySQL session variable the server reports, against a PostgreSQL arrangement that lives entirely in the client and that the server cannot tell you about.

SQLite commits each statement that is not inside an explicit transaction, the same as the others, and its command line tool keeps going after an error by default.

```console runnable
$ cd /home/learner/lab/ac-lab && sqlite3 ac.db "create table t (id int); insert into t values (1); insert into t values (2); select count(*) from t"
2
$ cd /home/learner/lab/ac-lab && printf 'insert into t values (3);\nselect 1/0zz;\ninsert into t values (4);\n' > ac2.sql && sqlite3 ac.db < ac2.sql 2>&1 | head -4
Parse error near line 2: unrecognized token: "0zz"
  select 1/0zz;
           ^--- error here
$ cd /home/learner/lab/ac-lab && sqlite3 ac.db "select count(*) from t"
4
```

Four rows: the two from before plus both inserts in the script, with the parse error between them reported and ignored. That is the same default psql has for a file, and it has the same consequence for a migration.

```console runnable
$ cd /home/learner/lab/ac-lab && sqlite3 -bail ac.db < ac2.sql 2>&1 | head -2
Parse error near line 2: unrecognized token: "0zz"
  select 1/0zz;
$ cd /home/learner/lab/ac-lab && sqlite3 ac.db "select count(*) from t"
5
```

With `-bail` the tool stopped at the error, so only the insert before it ran and the count went up by one rather than two. Note that `-bail` is not `--single-transaction`: it stops the script, it does not undo the statements that already committed. Wrapping the file in `begin` and `commit` is the only thing that does that, in any of the three.

Clean up.

```console runnable
$ cd /home/learner/lab/ac-lab && rm -f *.py *.sql ac.db && psql -q -c "DROP TABLE IF EXISTS ac_t" && mysql learner -N -B -e "drop table if exists ac_m" && echo tidy
tidy
```

```quiz
id: ac-no-setting
question: "A search of pg_settings for autocommit returns nothing. What does that mean?"
options:
  - text: The behaviour comes from the protocol and from the client, and the server has no switch for it
    correct: true
  - text: Autocommit is off and cannot be turned on
    correct: false
  - text: The setting exists but is hidden from non-superusers
    correct: false
  - text: The setting is per database rather than per session
    correct: false
explain: "A statement arriving with no transaction open is wrapped in one by the server, always. Whether your statements arrive that way is decided by the client: psql sends them bare unless you set AUTOCOMMIT off, a driver sends a BEGIN first unless you set autocommit on."
```

```quiz
id: ac-one-string
question: "A single psql -c string holds an insert followed by select 1/0, and psql prints a division error. How many rows did the insert leave?"
options:
  - text: None, because the whole string was one implicit transaction and it rolled back
    correct: true
  - text: One, because the insert succeeded before the error
    correct: false
  - text: None, because psql refuses to send a string containing an error
    correct: false
  - text: One, and it will disappear when the connection closes
    correct: false
explain: "Several statements in one string arrive as one message, and the server wraps a message in one implicit transaction. The insert really ran and was really discarded. The same statements as separate -c options are separate messages and the insert survives."
```

```quiz
id: ac-file
question: "A migration file has twelve statements and the seventh fails. It was run with psql -f and no other flags. What is the state of the database?"
options:
  - text: The first six are committed, the seventh failed, and statements eight to twelve ran as well
    correct: true
  - text: Nothing was applied, because psql wraps a file in a transaction
    correct: false
  - text: The first six are committed and psql stopped at the seventh
    correct: false
  - text: All twelve were applied because errors in a file are warnings
    correct: false
explain: "Each statement in a file is its own message and its own transaction, and psql reports an error and carries on. To stop at the first error you need ON_ERROR_STOP; to apply all or nothing you need --single-transaction. They are different flags and you usually want both."
```

```quiz
id: ac-single-transaction
question: "What does --single-transaction do to a file that psql is running?"
options:
  - text: Sends BEGIN before the first statement and COMMIT after the last, so the file is one transaction
    correct: true
  - text: Sends the whole file as one message to the server
    correct: false
  - text: Stops at the first error
    correct: false
  - text: Wraps each statement in its own transaction, which is also the default
    correct: false
explain: "It is a client-side wrapper, not a change in how the file is sent. Statements still arrive one at a time; they just arrive inside a transaction psql opened. Once one of them fails, the rest are refused with the aborted-transaction message and the commit at the end behaves as a rollback."
```

```quiz
id: ac-psql-off
question: "With AUTOCOMMIT off, a psql script runs one insert and reaches the end of its input. What is in the table?"
options:
  - text: Nothing, because psql opened a transaction that nobody committed and the disconnect rolled it back
    correct: true
  - text: The row, because psql commits on exit
    correct: false
  - text: Nothing, because AUTOCOMMIT off makes psql discard writes
    correct: false
  - text: The row, because the insert was its own transaction
    correct: false
explain: "AUTOCOMMIT off means psql sends a BEGIN of its own before the first statement that needs one. Nothing closed that transaction, the connection ended, and the server rolled it back. The same script with a commit at the end keeps the row."
```

```quiz
id: ac-on-error-rollback
question: "What does ON_ERROR_ROLLBACK actually do?"
options:
  - text: psql sends a savepoint before each statement in a transaction and rolls back to it if the statement fails
    correct: true
  - text: It makes the server ignore errors inside a transaction
    correct: false
  - text: It rolls the whole transaction back as soon as a statement fails
    correct: false
  - text: It retries the failed statement once
    correct: false
explain: "The server behaviour is unchanged - an error still aborts a transaction. What changes is that psql has marked a savepoint it can return to, so the failed statement is undone and the transaction survives. Useful at a prompt, poor in a script, and not free: it is a savepoint per statement."
```

```quiz
id: ac-driver-default
question: "A psycopg connection reports autocommit as False and transaction_status as INTRANS after one insert, and the program then closes the connection. What happened to the row?"
options:
  - text: It was rolled back, with no error raised anywhere
    correct: true
  - text: It was committed, because closing a connection flushes it
    correct: false
  - text: It is still pending and will appear when the pool reuses the connection
    correct: false
  - text: The close raised an exception that the program ignored
    correct: false
explain: "A driver with autocommit off opens a transaction for you and leaves it open. Closing without committing discards it silently - the row never existed and nothing in the program looked wrong. This is the commonest way a write disappears from code that has no bug in its SQL."
```

```quiz
id: ac-idle-in-transaction
question: "pg_stat_activity shows a connection in state idle in transaction, with a select in its query column. What is that connection doing?"
options:
  - text: Nothing at all, while holding a snapshot and any locks its earlier statements took
    correct: true
  - text: Running the select shown in the query column
    correct: false
  - text: Waiting for a lock held by another session
    correct: false
  - text: Committing, which can take a while on a busy server
    correct: false
explain: "The query column shows the last statement the connection ran, not a running one. The state column is the one that answers the question. An idle in transaction connection is holding a snapshot that stops vacuum cleaning up anywhere in the database, which is why it is worth a timeout."
```

```quiz
id: ac-sqlite-bail
question: "A SQLite script has three statements and the second has a syntax error. It is run with sqlite3 -bail. What is in the database?"
options:
  - text: The first statement's effect, committed, and nothing from the third
    correct: true
  - text: Nothing, because -bail undoes the script
    correct: false
  - text: The first and third statements' effects
    correct: false
  - text: Nothing, because a syntax error anywhere stops the file being read
    correct: false
explain: "-bail stops the script at the first error; it does not undo what already ran, and each statement outside an explicit transaction committed as it went. Only wrapping the file in begin and commit makes it all or nothing, in SQLite exactly as in PostgreSQL."
```

```mistakes
- mistake: Looking for an autocommit setting on the PostgreSQL server.
  fix: There is not one, and there has not been since version 7.4. The wrapping is done by the server for any statement that arrives outside a transaction; whether yours arrive that way is a property of your client and its configuration.
- mistake: Putting several statements in one psql -c string and assuming they are independent.
  fix: One string is one message and one implicit transaction, so a failure at the end discards everything before it. Use separate -c options when you want them independent, and be deliberate about which you want.
- mistake: Running a migration file with psql -f and no flags.
  fix: Each statement commits on its own and an error does not stop the run, so a failure halfway leaves a half-migrated database. Use --single-transaction for all or nothing, and ON_ERROR_STOP so the exit status tells you it failed.
- mistake: Assuming ON_ERROR_STOP and --single-transaction do the same thing.
  fix: One stops the script at the first error, the other makes the script one transaction. Without the first you keep going after a failure; without the second you keep what already committed. A migration runner wants both.
- mistake: Leaving ON_ERROR_ROLLBACK on in a script because it is convenient at the prompt.
  fix: It turns all or nothing into most of it, by taking a savepoint before every statement. That is the right trade for a person typing and the wrong one for a deploy, and the savepoints cost something on a long transaction.
- mistake: Writing application code that executes and never commits, because psql did not need one.
  fix: Drivers default to autocommit off, which is the opposite of psql. The write is rolled back when the connection closes and nothing raises. Either commit explicitly, use the connection as a context manager, or set autocommit on and group with an explicit block.
- mistake: Catching a database error in application code and carrying on without a rollback.
  fix: The transaction is aborted and every later statement on that connection fails with the aborted-transaction error. The traceback you eventually see names that error, not the one that caused it. Roll back in the handler, or let a context manager do it.
- mistake: Reading the query column of pg_stat_activity to find out what a connection is running.
  fix: It holds the last statement, which may have finished minutes ago. Read the state column instead, where active means running, idle means connected and doing nothing, and idle in transaction means doing nothing while holding a transaction.
- mistake: Opening a transaction before a slow external call and closing it after.
  fix: The connection is idle in transaction for the whole call, holding a snapshot that blocks cleanup across the database and any locks it has taken. Do the external work first, then open the transaction around the writes alone.
- mistake: Expecting SQLite's -bail to undo the statements that already ran.
  fix: It stops the script, nothing more. Those statements each committed as they went. Wrap the file in begin and commit if you want it to be one unit, which is the same answer in all three engines.
```

## Practice

```task
id: xa-four-answers-to-one-question
title: Where the boundary falls, four ways
goal: |
  Work in `/home/learner/lab/ac-lab/one`. The table `xa_a (id int, x xid8)` is empty, and
  `pg_current_xact_id()` returns the transaction id the calling statement is running under.

  Send two inserts as one psql `-c` string and record the row count and the distinct id count.
  Then empty the table, send an insert followed by `select 1/0` as one `-c` string, and record how
  many rows survived.

  Then empty the table again and send an insert, the failing select, and a second insert as three
  separate `-c` options, and record the two counts.

  Then write a file holding two inserts, a `select 1/0` and a third insert. Empty the table, run the
  file with `-f`, and record the two counts. Empty it once more, run the same file with
  `--single-transaction`, and record how many rows are left.

  Write four files:

  - `message.txt`: two lines - the count and distinct id count for the two inserts in one string, then the row count after the string that ended in an error.
  - `options.txt`: one line, the count and distinct id count for the three separate options.
  - `file.txt`: one line, the count and distinct id count after running the file.
  - `onetx.txt`: one line, the row count after running the file in one transaction.
folder: /home/learner/lab/ac-lab/one
setup: |
  mkdir -p /home/learner/lab/ac-lab/one
  rm -f /home/learner/lab/ac-lab/one/*.txt /home/learner/lab/ac-lab/one/*.sql
  psql -q -c "DROP TABLE IF EXISTS xa_a" -c "create table xa_a (id int, x xid8)" 2>/dev/null
hints:
  - 'Two counts on one line come from select count(*), count(distinct x) with -F to set the separator.'
  - 'A psql command that ends in an error exits non-zero, so do not chain the next command onto it with &&.'
  - 'printf with \n between the statements writes the file in one command.'
checks:
  - name: One string is one transaction, and an error in it discards the lot
    run: cd /home/learner/lab/ac-lab/one && test -s message.txt && cat message.txt
    expect: |
      2|1
      0
  - name: Separate options are separate transactions
    run: cd /home/learner/lab/ac-lab/one && test -s options.txt && cat options.txt
    expect: |
      2|2
  - name: A file runs statement by statement
    run: cd /home/learner/lab/ac-lab/one && test -s file.txt && cat file.txt
    expect: |
      3|3
  - name: The same file in one transaction keeps nothing
    run: cd /home/learner/lab/ac-lab/one && test -s onetx.txt && cat onetx.txt
    expect: |
      0
solution: |
  cd /home/learner/lab/ac-lab/one
  psql -q -c "insert into xa_a values (1, pg_current_xact_id()); insert into xa_a values (2, pg_current_xact_id())"
  psql -q -tA -F '|' -c "select count(*), count(distinct x) from xa_a" > message.txt
  psql -q -c "truncate xa_a" -c "insert into xa_a values (1, pg_current_xact_id()); select 1/0" > /dev/null 2>&1
  psql -q -tAc "select count(*) from xa_a" >> message.txt
  psql -q -c "truncate xa_a"
  psql -q -c "insert into xa_a values (1, pg_current_xact_id())" -c "select 1/0" -c "insert into xa_a values (2, pg_current_xact_id())" > /dev/null 2>&1
  psql -q -tA -F '|' -c "select count(*), count(distinct x) from xa_a" > options.txt
  printf 'insert into xa_a values (10, pg_current_xact_id());\ninsert into xa_a values (11, pg_current_xact_id());\nselect 1/0;\ninsert into xa_a values (12, pg_current_xact_id());\n' > xa.sql
  psql -q -c "truncate xa_a"
  psql -q -f xa.sql > /dev/null 2>&1
  psql -q -tA -F '|' -c "select count(*), count(distinct x) from xa_a" > file.txt
  psql -q -c "truncate xa_a"
  psql -q --single-transaction -f xa.sql > /dev/null 2>&1
  psql -q -tAc "select count(*) from xa_a" > onetx.txt
  cat message.txt options.txt file.txt onetx.txt
```

```task
id: xa-the-two-psql-variables
title: The switch psql keeps, and the savepoint it hides
goal: |
  Work in `/home/learner/lab/ac-lab/two`. The table `xa_b (id int, x xid8)` is empty.

  Record the values of psql's `AUTOCOMMIT`, `ON_ERROR_ROLLBACK` and `ON_ERROR_STOP` variables, in
  that order on one line, as psql itself reports them.

  Then run a script that turns `AUTOCOMMIT` off and inserts one row, and record how many rows the
  table holds afterwards. Run a second script that does the same and ends with a `commit`, and
  record the count again.

  Then empty the table and run a script that opens a transaction, inserts a row, runs `select 1/0`,
  inserts another row and commits. Record how many rows survived. Run the same script again with
  `ON_ERROR_ROLLBACK` turned on, and record the row count and the distinct transaction id count.

  Write four files:

  - `vars.txt`: one line, the three variable values separated by spaces.
  - `switch.txt`: two lines, the count after the script with no commit and then after the one with a commit.
  - `without.txt`: one line, the row count after the failing transaction.
  - `with.txt`: one line, the row count and distinct id count with ON_ERROR_ROLLBACK on.
folder: /home/learner/lab/ac-lab/two
setup: |
  mkdir -p /home/learner/lab/ac-lab/two
  rm -f /home/learner/lab/ac-lab/two/*.txt
  psql -q -c "DROP TABLE IF EXISTS xa_b" -c "create table xa_b (id int, x xid8)" 2>/dev/null
hints:
  - 'A backslash echo of several colon-prefixed variable names prints them all on one line.'
  - 'Pipe a printf into psql to send a script that contains backslash commands as well as SQL.'
  - 'The second run of the failing script has to start from an empty table, or the counts include the first run.'
checks:
  - name: The three variables and their defaults
    run: cd /home/learner/lab/ac-lab/two && test -s vars.txt && cat vars.txt
    expect: |
      on off off
  - name: Without a commit the row is lost, with one it is kept
    run: cd /home/learner/lab/ac-lab/two && test -s switch.txt && cat switch.txt
    expect: |
      0
      1
  - name: An error in a transaction takes the whole transaction
    run: cd /home/learner/lab/ac-lab/two && test -s without.txt && cat without.txt
    expect: |
      0
  - name: With the savepoint, both inserts land in one transaction
    run: cd /home/learner/lab/ac-lab/two && test -s with.txt && cat with.txt
    expect: |
      2|1
solution: |
  cd /home/learner/lab/ac-lab/two
  printf '\\echo :AUTOCOMMIT :ON_ERROR_ROLLBACK :ON_ERROR_STOP\n' | psql -q -tA > vars.txt
  printf '\\set AUTOCOMMIT off\ninsert into xa_b values (20, pg_current_xact_id());\n' | psql -q
  psql -q -tAc "select count(*) from xa_b" > switch.txt
  printf '\\set AUTOCOMMIT off\ninsert into xa_b values (21, pg_current_xact_id());\ncommit;\n' | psql -q
  psql -q -tAc "select count(*) from xa_b" >> switch.txt
  psql -q -c "truncate xa_b"
  printf 'begin;\ninsert into xa_b values (30, pg_current_xact_id());\nselect 1/0;\ninsert into xa_b values (31, pg_current_xact_id());\ncommit;\n' | psql -q > /dev/null 2>&1
  psql -q -tAc "select count(*) from xa_b" > without.txt
  printf '\\set ON_ERROR_ROLLBACK on\nbegin;\ninsert into xa_b values (30, pg_current_xact_id());\nselect 1/0;\ninsert into xa_b values (31, pg_current_xact_id());\ncommit;\n' | psql -q > /dev/null 2>&1
  psql -q -tA -F '|' -c "select count(*), count(distinct x) from xa_b" > with.txt
  cat vars.txt switch.txt without.txt with.txt
```

```task
id: xa-from-a-driver
title: A connection that forgets to commit
goal: |
  Work in `/home/learner/lab/ac-lab/three`. The table `xa_c (id int, x xid8)` is empty, and the
  `psycopg` module is installed.

  Write a Python script that connects with the default settings, prints the connection's
  `autocommit` attribute, prints its transaction status, runs one insert, prints the status again,
  and closes the connection without committing. Keep the three printed lines, and then record how
  many rows the table holds.

  Write a second script that connects, inserts a row, commits and closes, and record the count again.

  Finally put a connection in the background that runs one select and then sleeps for four seconds
  without committing, wait for it to reach the state the server gives a connection that is holding a
  transaction and running nothing, and record that state together with whether its transaction start
  time is set. Do not sleep for a fixed time to wait for it.

  Write four files:

  - `status.txt`: three lines, the autocommit attribute and the two transaction statuses.
  - `nocommit.txt`: one line, the row count after the first script.
  - `committed.txt`: one line, the row count after the second.
  - `state.txt`: one line, the state and whether the transaction start time is set, separated by a pipe.
folder: /home/learner/lab/ac-lab/three
setup: |
  mkdir -p /home/learner/lab/ac-lab/three
  rm -f /home/learner/lab/ac-lab/three/*.txt /home/learner/lab/ac-lab/three/*.py
  psql -q -c "DROP TABLE IF EXISTS xa_c" -c "create table xa_c (id int, x xid8)" 2>/dev/null
hints:
  - 'psycopg.connect takes a connection string, and dbname=learner is enough here.'
  - 'c.info.transaction_status is an enum, so print its name attribute to get IDLE or INTRANS.'
  - 'Poll pg_stat_activity in an until loop until one row has state equal to idle in transaction.'
checks:
  - name: The driver default and the two statuses
    run: cd /home/learner/lab/ac-lab/three && test -s status.txt && cat status.txt
    expect: |
      False
      IDLE
      INTRANS
  - name: The uncommitted insert is gone
    run: cd /home/learner/lab/ac-lab/three && test -s nocommit.txt && cat nocommit.txt
    expect: |
      0
  - name: The committed one is there
    run: cd /home/learner/lab/ac-lab/three && test -s committed.txt && cat committed.txt
    expect: |
      1
  - name: The state a driver holding a transaction sits in
    run: cd /home/learner/lab/ac-lab/three && test -s state.txt && cat state.txt
    expect: |
      idle in transaction|t
solution: |
  cd /home/learner/lab/ac-lab/three
  printf 'import psycopg\nc = psycopg.connect("dbname=learner")\nprint(c.autocommit)\nprint(c.info.transaction_status.name)\nc.execute("insert into xa_c values (1, pg_current_xact_id())")\nprint(c.info.transaction_status.name)\nc.close()\n' > a.py
  python3 a.py > status.txt
  psql -q -tAc "select count(*) from xa_c" > nocommit.txt
  printf 'import psycopg\nc = psycopg.connect("dbname=learner")\nc.execute("insert into xa_c values (2, pg_current_xact_id())")\nc.commit()\nc.close()\n' > b.py
  python3 b.py
  psql -q -tAc "select count(*) from xa_c" > committed.txt
  (python3 -c "import psycopg, time; c = psycopg.connect('dbname=learner'); c.execute('select count(*) from xa_c'); time.sleep(4); c.close()" > /dev/null 2>&1) &
  until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done
  psql -q -tA -F '|' -c "select state, xact_start is not null from pg_stat_activity where state = 'idle in transaction'" > state.txt
  wait
  cat status.txt nocommit.txt committed.txt state.txt
```
