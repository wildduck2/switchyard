---
id: deadlocks
title: "Deadlocks"
summary: "Two sessions that each hold what the other wants next will wait for each other for ever, so the server waits one second, looks for a cycle, finds one, and kills somebody. This lesson provokes that in four statements, reads the report the server writes to its log rather than the shorter one it sends the client, shows that the session it kills is not the one that caused the cycle but the one whose check happens to fire first, fixes it by doing the writes in a fixed order, and then proves the same thing happens with no rows involved at all. MySQL does the same detection without waiting a second first, and SQLite refuses the second writer rather than ever letting a cycle form."
minutes: 50
objectives:
  - Provoke a deadlock between two sessions and read the error
  - Read the fuller deadlock report from the server log
  - Explain which session is chosen as the victim and why
  - Remove a deadlock by fixing the order in which rows are taken
  - Show that table locks deadlock in exactly the same way
  - Tell a deadlock apart from an ordinary lock wait
  - Count deadlocks from the statistics view
sources:
  - title: "PostgreSQL deadlocks"
    url: https://www.postgresql.org/docs/18/explicit-locking.html#LOCKING-DEADLOCKS
  - title: "PostgreSQL lock management settings"
    url: https://www.postgresql.org/docs/18/runtime-config-locks.html
resources:
  - kind: reference
    title: "InnoDB deadlock detection"
    url: https://dev.mysql.com/doc/refman/8.4/en/innodb-deadlock-detection.html
  - kind: reference
    title: "SQLite result and error codes"
    url: https://www.sqlite.org/rescode.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

Every lock in the two previous lessons was taken by somebody who then let go of it. A deadlock is what happens when two sessions each hold something the other one needs next, and neither can get to the point of letting go. Left alone they would both wait for ever.

The server does not leave them alone. One second after a session starts waiting for a lock it stops waiting and looks for a cycle in who is waiting for whom, and if it finds one it kills a transaction to break it. Everything in this lesson follows from those two sentences, and the interesting part is which transaction gets killed.

```console runnable
$ mkdir -p /home/learner/lab/dl-lab && cd /home/learner/lab/dl-lab && pwd
/home/learner/lab/dl-lab
```

```console runnable
$ psql -tA -F'|' -c "select name, setting, unit, context from pg_settings where name in ('deadlock_timeout', 'log_lock_waits', 'max_locks_per_transaction') order by name"
deadlock_timeout|1000|ms|superuser
log_lock_waits|off||superuser
max_locks_per_transaction|64||postmaster
```

Three settings, and the first is the only one that matters here. A session that has been waiting a second checks for a cycle, which is also why a lock wait of under a second costs nothing extra. The second is the switch from the previous lesson, off by default. The third is not a limit on locks at all but the size of the table the server allocates at startup for them, which is why its context is the one that needs a restart.

## A deadlock in four statements

Two rows, two sessions, and each one takes a row and then asks for the other's.

```console runnable
$ psql -q -c "drop table if exists dl_t" -c "create table dl_t (id int primary key, n int)" -c "insert into dl_t select g, 0 from generate_series(1, 2) g" -c "vacuum analyze dl_t" 2>/dev/null && psql -tA -F'|' -c "select id, n from dl_t order by id"
1|0
2|0
```

```console runnable
$ psql -tAc "select deadlocks from pg_stat_database where datname = current_database()" > d0.txt; sudo stat -c %s /var/log/postgresql/postgresql-18-main.log > b0.txt; rm -f a.out b.out; T0=$(date +%s); ( { printf "begin;\nupdate dl_t set n = n + 1 where id = 1;\n"; sleep 2; printf "update dl_t set n = n + 1 where id = 2;\ncommit;\n"; } | psql -q > a.out 2>&1 ) & ( { sleep 0.5; printf "begin;\nupdate dl_t set n = n + 1 where id = 2;\n"; sleep 3; printf "update dl_t set n = n + 1 where id = 1;\ncommit;\n"; } | psql -q > b.out 2>&1 ) & wait; T1=$(date +%s); echo "-- the session that locked row one first printed nothing:"; cat a.out; echo "-- the session that locked row two first was told, with the process and transaction numbers replaced because they differ every time:"; sed -E 's/Process [0-9]+/Process <pid>/g; s/process [0-9]+/process <pid>/g; s/transaction [0-9]+/transaction <xid>/g' b.out; echo "-- it was over in under six seconds:"; [ $(( T1 - T0 )) -lt 6 ] && echo yes || echo "no: $(( T1 - T0 ))"; echo "-- and the table holds:"; psql -tA -F'|' -c "select id, n from dl_t order by id"
-- the session that locked row one first printed nothing:
-- the session that locked row two first was told, with the process and transaction numbers replaced because they differ every time:
ERROR:  deadlock detected
DETAIL:  Process <pid> waits for ShareLock on transaction <xid>; blocked by process <pid>.
Process <pid> waits for ShareLock on transaction <xid>; blocked by process <pid>.
HINT:  See server log for query details.
CONTEXT:  while updating tuple (0,1) in relation "dl_t"
-- it was over in under six seconds:
yes
-- and the table holds:
1|1
2|1
```

Five lines of output, each doing a job.

The first line of the error names the condition. The detail is the cycle itself, written as two sentences that read in a circle: each process is waiting for a transaction that the other process is running. That is what the server found when it looked, and it is the whole definition of the problem.

The hint is worth taking literally, because the message the client gets does not name the statements involved - the log does, and the next section reads it.

The context line is the most useful line for finding the bug, because it names the row. The tuple is a position in a page, as the row versions lesson explained, and the relation is the table, so the pair tells you precisely which row the victim was trying to change when it was killed.

And the outcome is in the last two lines. One transaction was rolled back, the other went on and committed both of its updates, so the table holds one increment on each row rather than two on each. The work the victim had already done is gone - this is an ordinary transaction abort, with everything that implies - and the other session never learned that anything had happened.

## The report in the log, which is the part you want

```console runnable
$ sudo tail -c +$(( $(cat b0.txt) + 1 )) /var/log/postgresql/postgresql-18-main.log | sed -E 's/^[0-9-]{10} [0-9:.]+ UTC \[[0-9]+\] /<time> [<pid>] /; s/Process [0-9]+/Process <pid>/g; s/process [0-9]+/process <pid>/g; s/transaction [0-9]+/transaction <xid>/g' | grep -E "(learner@learner|^	)" | head -20
<time> [<pid>] learner@learner ERROR:  deadlock detected
<time> [<pid>] learner@learner DETAIL:  Process <pid> waits for ShareLock on transaction <xid>; blocked by process <pid>.
	Process <pid> waits for ShareLock on transaction <xid>; blocked by process <pid>.
	Process <pid>: update dl_t set n = n + 1 where id = 1;
	Process <pid>: update dl_t set n = n + 1 where id = 2;
<time> [<pid>] learner@learner HINT:  See server log for query details.
<time> [<pid>] learner@learner CONTEXT:  while updating tuple (0,1) in relation "dl_t"
<time> [<pid>] learner@learner STATEMENT:  update dl_t set n = n + 1 where id = 1;
```

The same event, with two extra lines in the middle that the client was not told, and they are the two lines that solve the problem: the statement each process was running. Every deadlock you will ever have to fix is a pair of statements taking two things in opposite orders, and these lines are where you read the pair off a real server rather than guessing it from the application's code.

Three practical notes about getting at this. A deadlock is always logged, whatever the logging settings are, because it is an error. The numbers in it differ on every run, so they are replaced above with markers. And the way to read only what just happened, rather than scrolling through a day of log, is to note how many bytes long the log file is beforehand and ask for everything after that point, which is what the command above does.

## The counter nobody looks at

```console runnable
$ echo "-- deadlocks on this database since the lesson began:"; expr $(psql -tAc "select deadlocks from pg_stat_database where datname = current_database()") - $(cat d0.txt)
-- deadlocks on this database since the lesson began:
1
```

One row of statistics per database counts them, and it is the cheapest possible monitoring check for this whole subject: a number that is normally zero and whose growth is a bug in the application. It never resets by itself, so what matters is the difference between two readings rather than the absolute number, and a daily graph of it is worth more than reading the log, which [[monitoring]] builds.

## The victim is not the one that caused it

The obvious story is that the server kills whoever completed the cycle. It is not true, and the same four statements prove it with one setting changed.

```console runnable
$ psql -q -c "drop table if exists dl_t" -c "create table dl_t (id int primary key, n int)" -c "insert into dl_t select g, 0 from generate_series(1, 2) g" -c "vacuum analyze dl_t" 2>/dev/null; rm -f a.out b.out; T0=$(date +%s); ( { printf "set deadlock_timeout = '5s';\nbegin;\nupdate dl_t set n = n + 1 where id = 1;\n"; sleep 2; printf "update dl_t set n = n + 1 where id = 2;\ncommit;\n"; } | psql -q > a.out 2>&1 ) & ( { sleep 0.5; printf "set deadlock_timeout = '5s';\nbegin;\nupdate dl_t set n = n + 1 where id = 2;\n"; sleep 3; printf "update dl_t set n = n + 1 where id = 1;\ncommit;\n"; } | psql -q > b.out 2>&1 ) & wait; T1=$(date +%s); echo "-- the same two sessions in the same order, both checking only after five seconds"; echo "-- the session that locked row one first:"; head -1 a.out; echo "-- the session that locked row two first:"; head -1 b.out; echo "-- seconds from the start, at least seven and under nine:"; [ $(( T1 - T0 )) -ge 7 ] && [ $(( T1 - T0 )) -lt 9 ] && echo yes || echo "no: $(( T1 - T0 ))"; echo "-- and the table holds:"; psql -tA -F'|' -c "select id, n from dl_t order by id"
-- the same two sessions in the same order, both checking only after five seconds
-- the session that locked row one first:
ERROR:  deadlock detected
-- the session that locked row two first:
-- seconds from the start, at least seven and under nine:
yes
-- and the table holds:
1|1
2|1
```

Exactly the same two sessions, in exactly the same order, and the other one died.

The reason is in the mechanism rather than in any policy about fairness. A waiting session checks for a cycle once, when it has waited for the configured interval. In the first run the session that locked row one started waiting at two seconds and checked at three, when there was no cycle yet because the other session had not asked for anything - so it went back to waiting and never looked again. The other session started waiting at three and a half seconds, checked at four and a half, found the cycle and became the victim.

With both sessions waiting five seconds before checking, the first one to wait is also the first to check, and by the time it checks the cycle exists. It finds it and it dies.

So the victim is whichever session happens to check first after the cycle is complete, which depends on when each one started waiting and on what each one's setting is. The application cannot predict it, which has one firm consequence: any transaction that could deadlock has to be written so that it can be retried, because there is no way to arrange to be the survivor. [[from-application-code]] is where the retry loop belongs.

## The fix is an order, and nothing else

```console runnable
$ psql -q -c "drop table if exists dl_t" -c "create table dl_t (id int primary key, n int)" -c "insert into dl_t select g, 0 from generate_series(1, 2) g" -c "vacuum analyze dl_t" 2>/dev/null; rm -f a.out b.out; ( { printf "begin;\nupdate dl_t set n = n + 1 where id = 1;\n"; sleep 2; printf "update dl_t set n = n + 1 where id = 2;\ncommit;\n"; } | psql -q > a.out 2>&1 ) & ( { sleep 0.5; printf "begin;\nupdate dl_t set n = n + 1 where id = 1;\n"; sleep 3; printf "update dl_t set n = n + 1 where id = 2;\ncommit;\n"; } | psql -q > b.out 2>&1 ) & wait; echo "-- both sessions took row one first, and neither said anything:"; cat a.out b.out; echo "-- end of their output, and both increments are in the table:"; psql -tA -F'|' -c "select id, n from dl_t order by id"
-- both sessions took row one first, and neither said anything:
-- end of their output, and both increments are in the table:
1|2
2|2
```

The same two sessions, the same two rows, both increments in place and not a word of complaint.

The only change is that both of them took row one before row two. Neither session waits any less in total - the second one still waits for the first to commit - but a queue is not a cycle, and a queue always ends.

That is the whole of deadlock prevention, and it generalises further than it looks. Sort the keys before locking them. Update parent rows before child rows, or child before parent, as long as every transaction in the application makes the same choice. Lock tables in a documented order. A deadlock is not a sign that there is too much contention, it is a sign that two pieces of code disagree about an order, and the fix is in the code rather than in the server.

## It does not need rows at all

```console runnable
$ psql -q -c "drop table if exists dl_a" -c "drop table if exists dl_b" -c "create table dl_a (id int)" -c "create table dl_b (id int)" 2>/dev/null; rm -f a.out b.out; ( { printf "begin;\nlock table dl_a;\n"; sleep 2; printf "lock table dl_b;\ncommit;\n"; } | psql -q > a.out 2>&1 ) & ( { sleep 0.5; printf "begin;\nlock table dl_b;\n"; sleep 3; printf "lock table dl_a;\ncommit;\n"; } | psql -q > b.out 2>&1 ) & wait; echo "-- two tables, two sessions, opposite order, no rows involved at all:"; cat b.out | sed -E 's/[Pp]rocess [0-9]+/process <pid>/g; s/relation [0-9]+/relation <oid>/g; s/database [0-9]+/database <oid>/g'
-- two tables, two sessions, opposite order, no rows involved at all:
ERROR:  deadlock detected
DETAIL:  process <pid> waits for AccessExclusiveLock on relation <oid> of database <oid>; blocked by process <pid>.
process <pid> waits for AccessExclusiveLock on relation <oid> of database <oid>; blocked by process <pid>.
HINT:  See server log for query details.
```

No rows, no updates, two empty tables and two hand-written table locks in opposite orders. The detail reads the same way except that each process is waiting for a lock on a relation rather than for another transaction to finish.

This is the version that catches migrations. Two deployment scripts that each touch two tables in different orders will deadlock the moment they run at the same time, and because a migration takes the strongest lock, as the previous lesson measured, there is no gentler lock to be had that would avoid it. The fix is the same one: pick an order for the tables and write it down.

## A wait is not a deadlock

```console runnable
$ psql -q -c "drop table if exists dl_t" -c "create table dl_t (id int primary key, n int)" -c "insert into dl_t select g, 0 from generate_series(1, 2) g" -c "vacuum analyze dl_t" 2>/dev/null; psql -q -c "alter system set log_lock_waits = on" -c "select pg_reload_conf()" > /dev/null; sudo stat -c %s /var/log/postgresql/postgresql-18-main.log > b1.txt; ( { printf "begin;\nupdate dl_t set n = n + 1 where id = 1;\n"; sleep 4; printf "commit;\n"; } | psql -q > /dev/null 2>&1 ) & for i in $(seq 1 200); do [ "$(psql -tAc "select count(*) from pg_locks l join pg_stat_activity a using (pid) where l.locktype = 'transactionid' and a.pid <> pg_backend_pid() and a.backend_type = 'client backend'")" = "1" ] && break; sleep 0.1; done; echo "-- a second session updating the same row, with no cycle anywhere:"; psql -q -tAc "update dl_t set n = n + 10 where id = 1 returning n"; wait; echo "-- and with lock waits logged, the log said:"; sudo tail -c +$(( $(cat b1.txt) + 1 )) /var/log/postgresql/postgresql-18-main.log | sed -E 's/^[0-9-]{10} [0-9:.]+ UTC \[[0-9]+\] /<time> [<pid>] /; s/[Pp]rocess [0-9]+/process <pid>/g; s/transaction [0-9]+/transaction <xid>/g; s/after [0-9.]+ ms/after <n> ms/g; s/lock: [0-9]+/lock: <pid>/g; s/queue: [0-9]+/queue: <pid>/g' | grep -E "(learner@learner|^	)" | head -8; psql -q -c "alter system reset log_lock_waits" -c "select pg_reload_conf()" > /dev/null; psql -tAc "show log_lock_waits"
-- a second session updating the same row, with no cycle anywhere:
11
-- and with lock waits logged, the log said:
<time> [<pid>] learner@learner LOG:  process <pid> still waiting for ShareLock on transaction <xid> after <n> ms
<time> [<pid>] learner@learner DETAIL:  Process holding the lock: <pid>. Wait queue: <pid>.
<time> [<pid>] learner@learner CONTEXT:  while updating tuple (0,1) in relation "dl_t"
<time> [<pid>] learner@learner STATEMENT:  update dl_t set n = n + 10 where id = 1 returning n
<time> [<pid>] learner@learner LOG:  process <pid> acquired ShareLock on transaction <xid> after <n> ms
<time> [<pid>] learner@learner CONTEXT:  while updating tuple (0,1) in relation "dl_t"
<time> [<pid>] learner@learner STATEMENT:  update dl_t set n = n + 10 where id = 1 returning n
off
```

Nothing here is a deadlock. One session waited four seconds for a row the other session was holding, got it, and finished, and the second number proves it is the same row rather than a different one.

The log says so in two lines, and the pair is the shape to recognise. The waiting line is written when the wait passes the same interval the deadlock check uses, which is why the setting that logs waits has no threshold of its own. The acquired line is written when the wait ends. A wait that is logged as still waiting and never logged as acquired is a session that gave up or was killed, and a wait that is logged with both lines is an application that is slow rather than broken.

This is the most useful switch in the lesson for a server that nobody is watching. It is off by default, it costs one log line per wait longer than a second, and it is the difference between knowing that the application waits on locks all day and guessing.

## MySQL detects it without waiting first

```console runnable
$ mysql learner -N -B -e "drop table if exists dl_m" && mysql learner -N -B -e "create table dl_m (id int primary key, n int) engine = innodb" && mysql learner -N -B -e "insert into dl_m select 1, 0 union select 2, 0" && mysql learner -N -B -e "select @@innodb_deadlock_detect, @@innodb_lock_wait_timeout"
1	50
```

The first value is the switch for deadlock detection, which is on, and the second is the ordinary lock wait timeout from the row locks lesson. There is no equivalent of the one second interval, because InnoDB does not go looking for a cycle on a timer - it maintains the graph of who is waiting for whom as the waits happen, and notices a cycle as soon as it is closed.

```console runnable
$ rm -f am.out bm.out; ( { printf "begin;\nupdate dl_m set n = n + 1 where id = 1;\n"; sleep 2; printf "update dl_m set n = n + 1 where id = 2;\ncommit;\n"; } | mysql learner -N -B > am.out 2>&1 ) & ( { sleep 0.5; printf "begin;\nupdate dl_m set n = n + 1 where id = 2;\n"; sleep 3; printf "update dl_m set n = n + 1 where id = 1;\ncommit;\n"; } | mysql learner -N -B > bm.out 2>&1 ) & wait; echo "-- first session:"; cat am.out; echo "-- second session:"; cat bm.out; echo "-- and the table holds:"; mysql learner -N -B -e "select id, n from dl_m order by id"
-- first session:
-- second session:
ERROR 1213 (40001) at line 3: Deadlock found when trying to get lock; try restarting transaction
-- and the table holds:
1	1
2	1
```

The same four statements and the same outcome, with a numbered error and a class in brackets that an application can match on - and that class is the standard one for a serialization failure, which is a hint about how to treat it: this is a transaction that should be retried, not an error to report.

```console runnable
$ mysql learner -N -B -e "show engine innodb status\G" | sed -n '/LATEST DETECTED DEADLOCK/,/WE ROLL BACK/p' | grep -E "^(\*\*\*|update |WE ROLL BACK|RECORD LOCKS)" | sed -E 's/space id [0-9]+ page no [0-9]+ n bits [0-9]+/space id <n> page no <n> n bits <n>/; s/trx id [0-9]+/trx id <xid>/'
*** (1) TRANSACTION:
update dl_m set n = n + 1 where id = 2
*** (1) HOLDS THE LOCK(S):
RECORD LOCKS space id <n> page no <n> n bits <n> index PRIMARY of table `learner`.`dl_m` trx id <xid> lock_mode X locks rec but not gap
*** (1) WAITING FOR THIS LOCK TO BE GRANTED:
RECORD LOCKS space id <n> page no <n> n bits <n> index PRIMARY of table `learner`.`dl_m` trx id <xid> lock_mode X locks rec but not gap waiting
*** (2) TRANSACTION:
update dl_m set n = n + 1 where id = 1
*** (2) HOLDS THE LOCK(S):
RECORD LOCKS space id <n> page no <n> n bits <n> index PRIMARY of table `learner`.`dl_m` trx id <xid> lock_mode X locks rec but not gap
*** (2) WAITING FOR THIS LOCK TO BE GRANTED:
RECORD LOCKS space id <n> page no <n> n bits <n> index PRIMARY of table `learner`.`dl_m` trx id <xid> lock_mode X locks rec but not gap waiting
*** WE ROLL BACK TRANSACTION (2)
```

And this is the part worth copying into your notes, because it is the InnoDB equivalent of the log report and it is in an odd place. A statement that prints the engine's whole internal status carries a section describing the last deadlock, with both transactions, the statement each was running, the record each held and the record each wanted, and the verdict on the final line. There is one section, holding the latest deadlock only, so a second deadlock overwrites it.

The choice of victim is a policy here rather than an accident of timing: InnoDB rolls back the transaction that has done the least work, measured in rows changed and undo records written. That is a better rule than the first to notice, and it is still not something an application may rely on.

## SQLite does not let a cycle form

```console runnable
$ rm -f as.out bs.out dl.db dl.db-journal; sqlite3 dl.db "create table t (id integer primary key, n int); insert into t values (1, 0), (2, 0); select count(*) from t;"
2
```

```console runnable
$ ( { printf "begin deferred;\nselect count(*) from t;\n"; sleep 2; printf "update t set n = 1 where id = 1;\n"; sleep 3; printf "commit;\n"; } | sqlite3 dl.db > as.out 2>&1 ) & ( { sleep 0.5; printf ".timeout 10000\nbegin deferred;\nselect count(*) from t;\n"; sleep 2.5; printf "update t set n = 2 where id = 2;\ncommit;\n"; } | sqlite3 dl.db > bs.out 2>&1 ) & wait; echo "-- the first connection read, then wrote, then committed:"; cat as.out; echo "-- the second read the same rows, then tried to write a different row:"; cat bs.out; echo "-- and the table holds:"; sqlite3 dl.db "select id, n from t order by id"
-- the first connection read, then wrote, then committed:
2
-- the second read the same rows, then tried to write a different row:
2
Runtime error near line 4: database is locked (5)
-- and the table holds:
1|1
2|0
```

Both connections opened a transaction and read the same two rows. Then the first one wrote, which it was allowed to do, and the second one tried to write a different row and was refused on the spot.

The refusal is the interesting part. The second connection had asked for a ten second retry period, and it did not wait for a moment of it. The library can tell the difference between a lock it might get if it waits and a lock it can never get while holding what it is holding, and in the second case waiting could only end in a deadlock, so it does not wait. The two connections had each promised to see a consistent view of the database, and only one of them can also write.

So there is nothing to detect and no victim to choose, and the price is an error on the second writer every time two read-then-write transactions overlap. An application has to retry from the beginning, which is the same conclusion the other two engines reach by a different route.

## What to take from this

A deadlock is two transactions each holding what the other needs next. The server waits a second, finds the cycle, and kills one of them.

The error the client gets names the condition, the cycle and the row. The report in the log adds the two statements, and those are what you actually need, so the habit worth having is to go to the log rather than to reason about the error.

The victim is whichever session checks first after the cycle closes. That is not a policy and cannot be relied on, so every transaction that could be in a cycle has to be retryable - and that is the only part of this that belongs in the application.

The fix is never a lock setting. It is an order: sort the keys, take the tables in a documented sequence, and make every piece of code agree. And the counter in the statistics view, which should be flat at zero, is how you find out that some piece of code does not.

```quiz
id: dd-what-a-deadlock-is
question: What is a deadlock?
options:
  - text: Two transactions each holding something the other one needs next, so neither can reach the point of letting go
    correct: true
  - text: A transaction that has waited longer than the lock timeout
  - text: A table locked in the strongest mode by a migration
  - text: Two sessions updating the same row at the same time
explain: Two sessions updating the same row is an ordinary wait, and it ends when the first one commits. A cycle never ends on its own, which is why the server breaks it.
```

```quiz
id: dd-when-it-is-detected
question: What does deadlock_timeout at its default of one second control?
options:
  - text: How long a session waits for a lock before it stops and looks for a cycle
    correct: true
  - text: How long a deadlocked transaction is given to finish before it is killed
  - text: The longest a session may wait for any lock
  - text: How often the server scans for deadlocks across all sessions
explain: Nothing scans in the background. The check is done by the waiting session itself, which is also why a lock wait shorter than a second costs nothing extra.
```

```quiz
id: dd-which-line-names-the-row
question: In the deadlock error the client receives, which part names the row the victim was trying to change?
options:
  - text: The context line, which gives a tuple position and the table
    correct: true
  - text: The detail, which lists the two processes
  - text: The hint, which points at the log
  - text: None of it - only the log names anything
explain: The tuple is a position in a page and the relation is the table, so the pair identifies the row precisely. The statements, however, are only in the log.
```

```quiz
id: dd-what-the-log-adds
question: What does the deadlock report in the server log contain that the client's error does not?
options:
  - text: The statement each process was running
    correct: true
  - text: The name of the table
  - text: The time the deadlock happened
  - text: Nothing - the two are identical
explain: Every deadlock is a pair of statements taking two things in opposite orders, so those two lines are the fix. A deadlock is always logged, whatever the logging settings are, because it is an error.
```

```quiz
id: dd-the-victim
question: Which session does the server choose as the victim?
options:
  - text: Whichever one happens to check for a cycle first after the cycle is complete
    correct: true
  - text: The one that completed the cycle
  - text: The one that has done the least work
  - text: The one that started its transaction most recently
explain: A waiting session checks once, when it has waited for its configured interval. Changing that interval in both sessions makes the other one the victim with no other change at all.
```

```quiz
id: dd-the-consequence
question: Given that the victim cannot be predicted, what follows for the application?
options:
  - text: Any transaction that could be in a cycle has to be written so it can be retried from the beginning
    correct: true
  - text: The important transaction should set a shorter deadlock_timeout so it survives
  - text: Deadlocks should be prevented by raising the lock timeout
  - text: The application should catch the error and continue with the same transaction
explain: There is no way to arrange to be the survivor, and the victim's transaction is aborted like any other, so continuing inside it is not possible. The retry belongs in the application.
```

```quiz
id: dd-the-fix
question: Two pieces of code deadlock over the same two rows. What is the fix?
options:
  - text: Make both of them take the rows in the same order, for example by sorting the keys
    correct: true
  - text: Raise deadlock_timeout so the check does not fire
  - text: Lower the isolation level
  - text: Take a table lock instead, so there is only one lock to take
explain: Neither session waits any less with a fixed order - the second still waits for the first to commit - but a queue is not a cycle, and a queue always ends. A deadlock is two pieces of code disagreeing about an order.
```

```quiz
id: dd-table-locks-too
question: Can two sessions deadlock without touching a single row?
options:
  - text: Yes - two table locks taken in opposite orders deadlock in exactly the same way
    correct: true
  - text: No, a deadlock needs row locks
  - text: No, table locks are taken in a fixed order by the server
  - text: Only if the tables are related by a foreign key
explain: This is the version that catches deployment scripts. Two migrations touching the same two tables in different orders will deadlock, and since a migration takes the strongest lock there is no gentler lock to fall back on.
```

```quiz
id: dd-elsewhere
question: How do MySQL and SQLite handle the same situation?
options:
  - text: InnoDB keeps a wait-for graph and notices the cycle immediately, rolling back the transaction that did the least work; SQLite refuses the second writer rather than letting a cycle form
    correct: true
  - text: Both wait one second and then check, exactly as PostgreSQL does
  - text: Both wait for ever, and the application has to use a timeout
  - text: InnoDB refuses the second writer and SQLite detects cycles
explain: SQLite will not even honour a retry period in that case, because waiting could only end in a deadlock. All three engines leave the application with the same job, which is to retry.
```

```mistakes
- claim: A deadlock means the server is overloaded or badly tuned.
  fix: It means two pieces of code take the same two things in different orders. The fix is an order in the application, not a setting on the server.
- claim: Raising deadlock_timeout makes deadlocks less likely.
  fix: It makes them last longer before they are broken. The cycle is still there and both sessions are still stuck in it.
- claim: The session that completed the cycle is the one that gets killed.
  fix: The victim is whoever checks first after the cycle closes. The same four statements with a longer check interval kill the other session.
- claim: The important transaction can be protected by setting a different timeout.
  fix: A different interval changes who checks first, which can make the important transaction the victim rather than the survivor. There is no way to be chosen.
- claim: The error the client gets tells you which statements deadlocked.
  fix: It names the processes, the transactions and the row, and then points you at the log. Only the log carries the two statements.
- claim: Deadlocks only appear in the log if logging is turned up.
  fix: A deadlock is an error, so it is always logged. The setting that has to be turned on is the one for ordinary lock waits, which are not errors.
- claim: An error about waiting for a lock is a deadlock.
  fix: A lock timeout and a statement timeout are different errors with different messages. A deadlock says deadlock detected and comes with a cycle in the detail.
- claim: Two transactions that update the same single row can deadlock.
  fix: They cannot. One waits for the other and then proceeds. A cycle needs at least two things taken in opposite orders.
- claim: The victim's earlier statements survive, since only the last one failed.
  fix: The whole transaction is rolled back, like any other aborted transaction. Everything it had done is gone.
- claim: A retry loop is a workaround, and the real fix is to avoid deadlocks entirely.
  fix: Both are needed. Ordering removes the deadlocks you know about, and a retry loop is what keeps the application correct when a new one appears.
```

## Practice

Three tasks, each in its own folder with its own tables.

```task
id: xd-provoke-and-read
title: Provoke one and read it
goal: |
  Work in `/home/learner/lab/dl-lab/one`. The table `da_t (id int primary key, n int)` holds two rows
  with ids one and two, both with `n` at zero.

  Note the database's deadlock count before you start. Then run two background sessions that deadlock.
  The first opens a transaction, adds one to row one, waits a couple of seconds, adds one to row two
  and commits. The second starts half a second later, adds one to row two, waits three seconds, adds
  one to row one and commits.

  Record in `quiet.txt` everything the first session printed, and in `error.txt` everything the second
  session printed, with the process numbers replaced by the text `<pid>` and the transaction numbers
  by `<xid>`, since both differ on every run.

  Record in `table.txt` the two rows as `id|n` in id order, and in `delta.txt` the number of deadlocks
  the database has counted since you noted it.
folder: /home/learner/lab/dl-lab/one
setup: |
  mkdir -p /home/learner/lab/dl-lab/one
  rm -f /home/learner/lab/dl-lab/one/*.txt
  psql -q -c "drop table if exists da_t" 2>/dev/null
  psql -q -c "create table da_t (id int primary key, n int)" -c "insert into da_t select g, 0 from generate_series(1, 2) g" -c "vacuum analyze da_t"
hints:
  - 'Drive each session by piping a sequence of statements into psql with a shell sleep in the middle, so the two orders really overlap.'
  - 'The count is in pg_stat_database for the current database, and it never resets, so read it before and after.'
  - 'A sed expression with three substitutions handles both capitalisations of the word process and the transaction numbers.'
solution: |
  cd /home/learner/lab/dl-lab/one
  psql -tAc "select deadlocks from pg_stat_database where datname = current_database()" > d0.txt
  ( { printf "begin;\nupdate da_t set n = n + 1 where id = 1;\n"; sleep 2; printf "update da_t set n = n + 1 where id = 2;\ncommit;\n"; } | psql -q > quiet.txt 2>&1 ) & ( { sleep 0.5; printf "begin;\nupdate da_t set n = n + 1 where id = 2;\n"; sleep 3; printf "update da_t set n = n + 1 where id = 1;\ncommit;\n"; } | psql -q > raw.txt 2>&1 ) & wait
  sed -E 's/Process [0-9]+/Process <pid>/g; s/process [0-9]+/process <pid>/g; s/transaction [0-9]+/transaction <xid>/g' raw.txt > error.txt
  psql -tA -F'|' -c "select id, n from da_t order by id" > table.txt
  expr $(psql -tAc "select deadlocks from pg_stat_database where datname = current_database()") - $(cat d0.txt) > delta.txt
checks:
  - name: The survivor was told nothing at all
    run: cd /home/learner/lab/dl-lab/one && test -f quiet.txt && wc -c < quiet.txt | tr -d ' '
    expect: |
      0
  - name: The victim got the condition, the cycle, the hint and the row
    run: cd /home/learner/lab/dl-lab/one && test -s error.txt && cat error.txt
    expect: |
      ERROR:  deadlock detected
      DETAIL:  Process <pid> waits for ShareLock on transaction <xid>; blocked by process <pid>.
      Process <pid> waits for ShareLock on transaction <xid>; blocked by process <pid>.
      HINT:  See server log for query details.
      CONTEXT:  while updating tuple (0,1) in relation "da_t"
  - name: One increment on each row, not two
    run: cd /home/learner/lab/dl-lab/one && test -s table.txt && cat table.txt
    expect: |
      1|1
      2|1
  - name: And the database counted exactly one
    run: cd /home/learner/lab/dl-lab/one && test -s delta.txt && cat delta.txt
    expect: |
      1
```

```task
id: xd-the-order-and-the-victim
title: Fix it, then change who dies
goal: |
  Work in `/home/learner/lab/dl-lab/two`. The table `db_t (id int primary key, n int)` holds two rows
  with ids one and two, both with `n` at zero.

  First run the two sessions again, but with both of them taking row one before row two. Record
  everything either session printed in `fixed.txt`, and the two rows as `id|n` in id order in
  `both.txt`.

  Then reset both rows to zero and run the original deadlocking pair again - the first session taking
  row one first, the second taking row two first - except that both sessions set their own
  `deadlock_timeout` to five seconds before they begin.

  Record the first line the session that took row one printed in `first.txt`, and everything the
  session that took row two printed in `second.txt`.

  Finally record in `when.txt` the word yes if the whole run took at least seven seconds and less than
  nine, and the number of seconds otherwise.
folder: /home/learner/lab/dl-lab/two
setup: |
  mkdir -p /home/learner/lab/dl-lab/two
  rm -f /home/learner/lab/dl-lab/two/*.txt
  psql -q -c "drop table if exists db_t" 2>/dev/null
  psql -q -c "create table db_t (id int primary key, n int)" -c "insert into db_t select g, 0 from generate_series(1, 2) g" -c "vacuum analyze db_t"
hints:
  - 'A set command at the start of the piped statements applies to that session only, so each side can have its own interval.'
  - 'Take the start and end times with the date command and compare the difference in the shell.'
  - 'The ordered pair prints nothing at all, so the file should exist and be empty.'
solution: |
  cd /home/learner/lab/dl-lab/two
  ( { printf "begin;\nupdate db_t set n = n + 1 where id = 1;\n"; sleep 2; printf "update db_t set n = n + 1 where id = 2;\ncommit;\n"; } | psql -q > f1.txt 2>&1 ) & ( { sleep 0.5; printf "begin;\nupdate db_t set n = n + 1 where id = 1;\n"; sleep 3; printf "update db_t set n = n + 1 where id = 2;\ncommit;\n"; } | psql -q > f2.txt 2>&1 ) & wait
  cat f1.txt f2.txt > fixed.txt
  psql -tA -F'|' -c "select id, n from db_t order by id" > both.txt
  psql -q -c "update db_t set n = 0" > /dev/null
  T0=$(date +%s)
  ( { printf "set deadlock_timeout = '5s';\nbegin;\nupdate db_t set n = n + 1 where id = 1;\n"; sleep 2; printf "update db_t set n = n + 1 where id = 2;\ncommit;\n"; } | psql -q > s1.txt 2>&1 ) & ( { sleep 0.5; printf "set deadlock_timeout = '5s';\nbegin;\nupdate db_t set n = n + 1 where id = 2;\n"; sleep 3; printf "update db_t set n = n + 1 where id = 1;\ncommit;\n"; } | psql -q > second.txt 2>&1 ) & wait
  T1=$(date +%s)
  head -1 s1.txt > first.txt
  if [ $(( T1 - T0 )) -ge 7 ] && [ $(( T1 - T0 )) -lt 9 ]; then echo yes > when.txt; else echo $(( T1 - T0 )) > when.txt; fi
checks:
  - name: The ordered pair said nothing
    run: cd /home/learner/lab/dl-lab/two && test -f fixed.txt && wc -c < fixed.txt | tr -d ' '
    expect: |
      0
  - name: Both increments landed on both rows
    run: cd /home/learner/lab/dl-lab/two && test -s both.txt && cat both.txt
    expect: |
      1|2
      2|2
  - name: With a five second check the first session is the victim
    run: cd /home/learner/lab/dl-lab/two && test -s first.txt && cat first.txt
    expect: |
      ERROR:  deadlock detected
  - name: The other session survived, and it took the longer wait to find out
    run: cd /home/learner/lab/dl-lab/two && test -f second.txt && test -s when.txt && wc -c < second.txt | tr -d ' ' && cat when.txt
    expect: |
      0
      yes
```

```task
id: xd-tables-and-plain-waits
title: Two tables, and a wait that is not a cycle
goal: |
  Work in `/home/learner/lab/dl-lab/three`. Two empty tables `dc_a` and `dc_b` exist, and a table
  `dc_t (id int primary key, n int)` holds two rows with `n` at zero.

  First deadlock two sessions with nothing but table locks - one taking `dc_a` then `dc_b`, the other
  taking `dc_b` then `dc_a` - and record everything the victim printed in `tables.txt`, with the
  process numbers replaced by `<pid>`, the relation numbers by `<oid>` and the database numbers by
  `<oid>`.

  Then turn lock wait logging on and reload, note the length of the server log, and make one session
  wait about four seconds for a row another session is holding, with no cycle anywhere. The log needs
  root to read, so use sudo for that.

  From the part of the log written during that wait, record in `lines.txt` two numbers, one per line -
  how many lines say the process is still waiting, and how many mention a deadlock.

  Record in `delta.txt` the change in the database's deadlock count across that wait, and then turn
  the setting back off, reload, and record what it reads in `off.txt`.
folder: /home/learner/lab/dl-lab/three
setup: |
  mkdir -p /home/learner/lab/dl-lab/three
  rm -f /home/learner/lab/dl-lab/three/*.txt
  psql -q -c "drop table if exists dc_a" -c "drop table if exists dc_b" -c "drop table if exists dc_t" 2>/dev/null
  psql -q -c "create table dc_a (id int)" -c "create table dc_b (id int)" -c "create table dc_t (id int primary key, n int)" -c "insert into dc_t select g, 0 from generate_series(1, 2) g" -c "vacuum analyze dc_t"
hints:
  - 'The setting is changed with alter system and takes effect on a configuration reload, with no restart needed.'
  - 'Note the byte length of the log file before the wait and read everything past that point afterwards.'
  - 'Wait for the holder to be in place by polling pg_locks for a transactionid lock held by another client backend, rather than sleeping a fixed time.'
solution: |
  cd /home/learner/lab/dl-lab/three
  ( { printf "begin;\nlock table dc_a;\n"; sleep 2; printf "lock table dc_b;\ncommit;\n"; } | psql -q > t1.txt 2>&1 ) & ( { sleep 0.5; printf "begin;\nlock table dc_b;\n"; sleep 3; printf "lock table dc_a;\ncommit;\n"; } | psql -q > t2.txt 2>&1 ) & wait
  sed -E 's/[Pp]rocess [0-9]+/process <pid>/g; s/relation [0-9]+/relation <oid>/g; s/database [0-9]+/database <oid>/g' t2.txt > tables.txt
  psql -q -c "alter system set log_lock_waits = on" -c "select pg_reload_conf()" > /dev/null
  psql -tAc "select deadlocks from pg_stat_database where datname = current_database()" > d0.txt
  sudo stat -c %s /var/log/postgresql/postgresql-18-main.log > b0.txt
  ( { printf "begin;\nupdate dc_t set n = n + 1 where id = 1;\n"; sleep 4; printf "commit;\n"; } | psql -q > /dev/null 2>&1 ) & for i in $(seq 1 200); do [ "$(psql -tAc "select count(*) from pg_locks l join pg_stat_activity a using (pid) where l.locktype = 'transactionid' and a.pid <> pg_backend_pid() and a.backend_type = 'client backend'")" = "1" ] && break; sleep 0.1; done; psql -q -tAc "update dc_t set n = n + 10 where id = 1 returning n" > /dev/null; wait
  sudo tail -c +$(( $(cat b0.txt) + 1 )) /var/log/postgresql/postgresql-18-main.log > new.log
  grep -c "still waiting" new.log > lines.txt
  grep -c "deadlock" new.log >> lines.txt || :
  expr $(psql -tAc "select deadlocks from pg_stat_database where datname = current_database()") - $(cat d0.txt) > delta.txt
  psql -q -c "alter system reset log_lock_waits" -c "select pg_reload_conf()" > /dev/null
  psql -tAc "show log_lock_waits" > off.txt
checks:
  - name: Two table locks in opposite orders are a cycle like any other
    run: cd /home/learner/lab/dl-lab/three && test -s tables.txt && cat tables.txt
    expect: |
      ERROR:  deadlock detected
      DETAIL:  process <pid> waits for AccessExclusiveLock on relation <oid> of database <oid>; blocked by process <pid>.
      process <pid> waits for AccessExclusiveLock on relation <oid> of database <oid>; blocked by process <pid>.
      HINT:  See server log for query details.
  - name: One logged wait, and no deadlock in sight
    run: cd /home/learner/lab/dl-lab/three && test -s lines.txt && cat lines.txt
    expect: |
      1
      0
  - name: A plain wait did not move the deadlock counter
    run: cd /home/learner/lab/dl-lab/three && test -s delta.txt && cat delta.txt
    expect: |
      0
  - name: And the setting was put back
    run: cd /home/learner/lab/dl-lab/three && test -s off.txt && cat off.txt
    expect: |
      off
```
