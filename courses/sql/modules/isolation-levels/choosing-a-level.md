---
id: choosing-a-level
title: "Choosing a level"
summary: "The module has shown four failures and the levels that stop each of them. This lesson turns that into a decision. It builds the anomaly-by-level table by running real scripts rather than quoting a standard, prices each level in the resources it holds, shows the one combination that silently voids the guarantee, and then sets the level the three ways an application actually sets it - on the transaction, through the driver per request, and as a connection option - including the one that leaks through a pool. It ends with the same decision on MySQL, whose default level has the same name and different behaviour, and on SQLite, where the whole choice is which of two words you begin with."
minutes: 50
objectives:
  - Produce the anomaly-by-level table from real runs rather than from a standard
  - Explain why read uncommitted is accepted and not implemented
  - Price each level in what it holds - a snapshot against vacuum, predicate locks against a budget
  - Show that one participant at a lower level voids the guarantee for everyone
  - Use a read-only transaction as the option that costs nothing and cannot fail
  - Set the level on the transaction, through the driver per request, and as a connection option
  - Make the same decision on MySQL, whose repeatable read is not this one, and on SQLite, which has no levels at all
sources:
  - title: "PostgreSQL transaction isolation"
    url: https://www.postgresql.org/docs/18/transaction-iso.html
  - title: "PostgreSQL SET TRANSACTION"
    url: https://www.postgresql.org/docs/18/sql-set-transaction.html
resources:
  - kind: reference
    title: "PostgreSQL client connection defaults"
    url: https://www.postgresql.org/docs/18/runtime-config-client.html
  - kind: reference
    title: "MySQL SET TRANSACTION"
    url: https://dev.mysql.com/doc/refman/8.4/en/set-transaction.html
  - kind: reference
    title: "SQLite transaction behaviour"
    url: https://www.sqlite.org/lang_transaction.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

Six lessons have each ended with a rule about one failure. This one puts them side by side and turns them into a choice you can make per transaction, with the cost of each choice attached, because every one of these levels is cheap in the situation it was designed for and expensive somewhere else.

The answer is not a level for the application. It is a level for the transaction, and most applications want two or three different ones.

```console runnable
$ mkdir -p /home/learner/lab/cl-lab && cd /home/learner/lab/cl-lab && rm -f *.log *.sql *.sh *.py cl.db cl.db-wal cl.db-shm && psql -q -c "DROP TABLE IF EXISTS cl_a" -c "DROP TABLE IF EXISTS cl_b" -c "DROP TABLE IF EXISTS cl_c" -c "create table cl_a (id int primary key, v int)" -c "insert into cl_a values (1, 0), (2, 0)" -c "create table cl_b (id int primary key)" 2>/dev/null; mysql learner -N -B -e "drop table if exists cl_m" 2>/dev/null; echo ready
ready
```

## What the server will accept

```console runnable
$ psql -tA -F '|' -c "select name, setting, boot_val, context from pg_settings where name = 'default_transaction_isolation'"
default_transaction_isolation|read committed|read committed|user
```

```console runnable
$ psql -tA -F '|' -c "select enumvals from pg_settings where name = 'default_transaction_isolation'"
{serializable,"repeatable read","read committed","read uncommitted"}
```

Four names, listed strictest first, and the last one is a courtesy. A transaction opened at read uncommitted gets read committed behaviour, and reports the name it was asked for.

```console runnable
$ psql -tA -c "BEGIN ISOLATION LEVEL READ UNCOMMITTED" -c "show transaction_isolation" -c "ROLLBACK"
BEGIN
read uncommitted
ROLLBACK
```

So there are three levels to choose between, not four, and the name reported back is not evidence of what the transaction is doing. A monitoring query that groups by this setting can show a read uncommitted bucket on a server that has never performed a dirty read.

## The table, produced rather than quoted

Every textbook has this table. Building it is more convincing than reading it, and it takes four small scripts - one per failure - each of which takes the level as an argument and prints whether the failure happened.

The first is the non-repeatable read: one transaction reads the same row twice with a write committed in between.

```console runnable
$ printf '%s\n' 'L=$1' 'psql -q -c "update cl_a set v = 0"' '((printf "BEGIN ISOLATION LEVEL $L;\nselect v from cl_a where id = 1;\n"; sleep 3; printf "select v from cl_a where id = 1;\nCOMMIT;\n") | psql -q -tA > nr.log 2>&1) &' 'until psql -tAc "select count(*) from pg_stat_activity where state = '\''idle in transaction'\''" | grep -qx 1; do sleep 0.1; done' 'psql -q -c "update cl_a set v = 1 where id = 1"' 'wait' 'if [ "$(sort -u nr.log | grep -c '\'''\'')" = 1 ]; then echo prevented; else echo allowed; fi' > nr.sh && cat nr.sh
L=$1
psql -q -c "update cl_a set v = 0"
((printf "BEGIN ISOLATION LEVEL $L;\nselect v from cl_a where id = 1;\n"; sleep 3; printf "select v from cl_a where id = 1;\nCOMMIT;\n") | psql -q -tA > nr.log 2>&1) &
until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done
psql -q -c "update cl_a set v = 1 where id = 1"
wait
if [ "$(sort -u nr.log | grep -c '')" = 1 ]; then echo prevented; else echo allowed; fi
```

The last line is the whole test. The log holds the two values the transaction read, so if sorting them uniquely leaves one line the two reads agreed and the failure did not happen. The write is issued only once the reading transaction is idle inside its transaction, which is how the ordering is made certain rather than likely.

The second is the phantom, in its report shape - the same count twice across a committed insert.

```console runnable
$ printf '%s\n' 'L=$1' 'psql -q -c "delete from cl_b"' '((printf "BEGIN ISOLATION LEVEL $L;\nselect count(*) from cl_b;\n"; sleep 3; printf "select count(*) from cl_b;\nCOMMIT;\n") | psql -q -tA > ph.log 2>&1) &' 'until psql -tAc "select count(*) from pg_stat_activity where state = '\''idle in transaction'\''" | grep -qx 1; do sleep 0.1; done' 'psql -q -c "insert into cl_b values (1)"' 'wait' 'if [ "$(sort -u ph.log | grep -c '\'''\'')" = 1 ]; then echo prevented; else echo allowed; fi' > ph.sh && cat ph.sh
L=$1
psql -q -c "delete from cl_b"
((printf "BEGIN ISOLATION LEVEL $L;\nselect count(*) from cl_b;\n"; sleep 3; printf "select count(*) from cl_b;\nCOMMIT;\n") | psql -q -tA > ph.log 2>&1) &
until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done
psql -q -c "insert into cl_b values (1)"
wait
if [ "$(sort -u ph.log | grep -c '')" = 1 ]; then echo prevented; else echo allowed; fi
```

The third is the lost update, with the arithmetic genuinely in the client so that no expression over the column can rescue it. Two identical copies run at once, each reading, pausing, and writing what it read plus one.

```console runnable
$ printf '%s\n' 'L=$1' 'psql -q -c "update cl_a set v = 0"' 'printf '\''%s\n'\'' "BEGIN ISOLATION LEVEL $L;" '\''select v as cur from cl_a where id = 1 \gset'\'' '\''select pg_sleep(3);'\'' '\''update cl_a set v = :cur + 1 where id = 1;'\'' '\''COMMIT;'\'' > lu.sql' '(psql -q -tA -f lu.sql > lu1.log 2>&1) &' '(psql -q -tA -f lu.sql > lu2.log 2>&1) &' 'wait' 'if cat lu1.log lu2.log | grep -q ERROR; then echo prevented; else echo allowed; fi' > lu.sh && cat lu.sh
L=$1
psql -q -c "update cl_a set v = 0"
printf '%s\n' "BEGIN ISOLATION LEVEL $L;" 'select v as cur from cl_a where id = 1 \gset' 'select pg_sleep(3);' 'update cl_a set v = :cur + 1 where id = 1;' 'COMMIT;' > lu.sql
(psql -q -tA -f lu.sql > lu1.log 2>&1) &
(psql -q -tA -f lu.sql > lu2.log 2>&1) &
wait
if cat lu1.log lu2.log | grep -q ERROR; then echo prevented; else echo allowed; fi
```

The test here is different, and the difference matters. For this failure and the next, prevented means the server reported an error rather than that the right answer came out - a level that catches a lost update catches it by refusing the transaction, which is only a fix if somebody retries.

The fourth is the write skew of two lessons ago - both transactions read the total, each checks the same rule, each writes a different row.

```console runnable
$ printf '%s\n' 'L=$1' 'psql -q -c "update cl_a set v = 100"' 'printf '\''%s\n'\'' "BEGIN ISOLATION LEVEL $L;" '\''select sum(v) as tot from cl_a \gset'\'' '\''select pg_sleep(3);'\'' '\''update cl_a set v = v - 150 where id = :w and (:tot - 150) >= 0;'\'' '\''COMMIT;'\'' > ws.sql' '(psql -q -tA -v w=1 -f ws.sql > ws1.log 2>&1) &' '(psql -q -tA -v w=2 -f ws.sql > ws2.log 2>&1) &' 'wait' 'if cat ws1.log ws2.log | grep -q ERROR; then echo prevented; else echo allowed; fi' > ws.sh && cat ws.sh
L=$1
psql -q -c "update cl_a set v = 100"
printf '%s\n' "BEGIN ISOLATION LEVEL $L;" 'select sum(v) as tot from cl_a \gset' 'select pg_sleep(3);' 'update cl_a set v = v - 150 where id = :w and (:tot - 150) >= 0;' 'COMMIT;' > ws.sql
(psql -q -tA -v w=1 -f ws.sql > ws1.log 2>&1) &
(psql -q -tA -v w=2 -f ws.sql > ws2.log 2>&1) &
wait
if cat ws1.log ws2.log | grep -q ERROR; then echo prevented; else echo allowed; fi
```

Twelve runs, and the table falls out.

```console runnable
$ for L in "READ COMMITTED" "REPEATABLE READ" "SERIALIZABLE"; do for A in nr ph lu ws; do printf "%-16s %-3s %s\n" "$L" "$A" "$(sh $A.sh "$L")"; done; done
READ COMMITTED   nr  allowed
READ COMMITTED   ph  allowed
READ COMMITTED   lu  allowed
READ COMMITTED   ws  allowed
REPEATABLE READ  nr  prevented
REPEATABLE READ  ph  prevented
REPEATABLE READ  lu  prevented
REPEATABLE READ  ws  allowed
SERIALIZABLE     nr  prevented
SERIALIZABLE     ph  prevented
SERIALIZABLE     lu  prevented
SERIALIZABLE     ws  prevented
```

That is the table every reference prints, produced here by thirty-six transactions rather than quoted. Each level down the list prevents everything the one above it does and one thing more, and the practical gap is between the last two rows: the first three failures are about one transaction's view of one row or one query, and the fourth is about a rule spanning rows, which is the only one that needs the server to track what was read.

One thing about the scripts is worth more than the table they produced. Each of them forces the interleaving rather than hoping for it - the first two wait until the reading transaction is idle inside its transaction before the write is issued, and the second two give both copies the same sleep so neither can write until both have read. A version that simply launches two transactions at the same instant and looks at what happened is testing the scheduler: on a run where one of them takes its snapshot after the other has already committed there is no conflict to detect, and the cell comes back the opposite of what the level promises. Such a test passes on your machine and fails in production, or the reverse, and the table it prints is noise.

## What each level costs

A level is not free, and the costs are not symmetrical. Read committed costs nothing and gives the least. The other two charge for what they give, in resources held for the length of the transaction.

The snapshot is the first bill, and it is not paid by the transaction that holds it.

```console runnable
$ psql -q -c "create table cl_c as select g as id from generate_series(1, 1000) g" && psql -tAc "select count(*) from cl_c"
1000
```

```console runnable
$ ((printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\nselect 1;\n"; sleep 10; printf "COMMIT;\n") | psql -q -tA > hold.log 2>&1) &
$ until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done; psql -q -c "delete from cl_c" && psql -c "vacuum (verbose) cl_c" 2>&1 | grep "dead but not yet removable"
tuples: 0 removed, 1000 remain, 1000 are dead but not yet removable
```

A thousand rows deleted and none reclaimed. The transaction holding things up never touched this table and never will - it ran one statement that selected a constant - but its snapshot might still need to see any row in the database, so nothing deleted after it started can be removed anywhere.

```console runnable
$ psql -tA -F '|' -c "select backend_xmin is not null as holds_a_snapshot, state from pg_stat_activity where state = 'idle in transaction'"
t|idle in transaction
```

That column is how you find the culprit: the oldest non-null value in it is the transaction that is keeping dead rows alive. The moment it ends, the space comes back.

```console runnable
$ wait; psql -c "vacuum (verbose) cl_c" 2>&1 | grep "dead but not yet removable"
tuples: 1000 removed, 0 remain, 0 are dead but not yet removable
```

So a repeatable read transaction has a deadline that is not set by anything it does. Its cost is the write traffic of the whole database multiplied by how long it stays open, which is the real argument against opening one at the start of a request and committing at the end.

The second bill is the bookkeeping serializable does, and it comes with a budget.

```console runnable
$ psql -tA -F '|' -c "select name, setting, context from pg_settings where name in ('max_pred_locks_per_transaction', 'max_pred_locks_per_relation', 'max_pred_locks_per_page') order by name"
max_pred_locks_per_page|2|sighup
max_pred_locks_per_relation|-2|sighup
max_pred_locks_per_transaction|64|postmaster
```

Sixty-four notes per transaction, sized when the server starts, which is why the last one cannot be raised without a restart. The negative values on the other two mean derived rather than absolute. A transaction that reads more than its budget does not fail - its notes are escalated to a coarser grain, which makes conflicts with it more likely, silently.

```console runnable
$ ((printf "BEGIN ISOLATION LEVEL SERIALIZABLE;\nselect count(*) from cl_a;\n"; sleep 5; printf "COMMIT;\n") | psql -q -tA > sip.log 2>&1) &
$ until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done; psql -tA -F '|' -c "select locktype, mode, count(*) from pg_locks where mode = 'SIReadLock' group by 1, 2"
relation|SIReadLock|1
```

```console runnable
$ wait; psql -tAc "select count(*) from pg_locks where mode = 'SIReadLock'"
0
```

One note for a sequential scan of a whole table, gone when the transaction ends. A narrow read through an index records page-level notes instead, which is the practical reason an index helps more at this level than at the others - the notes it leaves are smaller, so fewer concurrent writers collide with them.

The third cost is not a resource at all. Serializable is a promise between transactions, and it is only kept by the ones that make it.

```console runnable
$ psql -q -c "update cl_a set v = 100" && printf '%s\n' 'select sum(v) as tot from cl_a \gset' 'select pg_sleep(3);' 'update cl_a set v = v - 150 where id = :w and (:tot - 150) >= 0;' 'COMMIT;' > body.sql && cat body.sql
select sum(v) as tot from cl_a \gset
select pg_sleep(3);
update cl_a set v = v - 150 where id = :w and (:tot - 150) >= 0;
COMMIT;
```

```console runnable
$ (( printf "BEGIN ISOLATION LEVEL SERIALIZABLE;\n"; cat body.sql ) | psql -q -tA -v w=1 > x1.log 2>&1) &
$ (( printf "BEGIN ISOLATION LEVEL READ COMMITTED;\n"; cat body.sql ) | psql -q -tA -v w=2 > x2.log 2>&1) &
$ wait; echo "errors reported: $(cat x1.log x2.log | grep -c ERROR)"; psql -tAc "select sum(v) from cl_a"
errors reported: 0
-100
```

Identical bodies, one BEGIN different, and the rule is broken with nothing reported. The serializable side kept its notes faithfully; the transaction it needed to be checked against was keeping none. So this level is not something to switch on for the one piece of code somebody was worried about, and a single background job, admin script or reporting tool at the default level is a hole in the guarantee that nothing will tell you about.

## The option that costs nothing

A transaction that only reads can never be the cause of a conflict, and at serializable it can be marked so the server knows that in advance.

```console runnable
$ psql -q -c "update cl_a set v = 0" && echo reset
reset
```

```console runnable
$ for i in 1 2 3 4 5; do (psql -q -tA -c "BEGIN ISOLATION LEVEL SERIALIZABLE READ ONLY" -c "select sum(v) from cl_a" -c "select pg_sleep(1)" -c "select sum(v) from cl_a" -c "COMMIT" > ro$i.log 2>&1) & done; for i in 1 2 3; do (psql -q -c "update cl_a set v = v + 1" > /dev/null 2>&1) & done; wait; echo "errors across five readers: $(cat ro1.log ro2.log ro3.log ro4.log ro5.log | grep -c ERROR)"
errors across five readers: 0
```

Five readers at the strictest level, each reading twice a second apart, against three concurrent writers, and nothing failed. That is the general rule the module has been building towards from the reader's side: readers get the guarantee free, and writers buy it with a retry loop.

The fully guaranteed version of that adds one more word.

```console runnable
$ psql -tA -c "BEGIN ISOLATION LEVEL SERIALIZABLE READ ONLY DEFERRABLE" -c "show transaction_isolation" -c "show transaction_read_only" -c "show transaction_deferrable" -c "COMMIT"
BEGIN
serializable
on
on
COMMIT
```

Read only alone starts immediately and is still cancellable in principle; adding the third word makes the transaction wait at the start for a snapshot that cannot possibly conflict, in exchange for never being cancelled and never causing anyone else to be. For a long report that must not fail and does not mind starting late, it is the right answer and it is three words.

## Setting it

There are four places to put the level, and they differ in how hard they are to forget.

On the transaction is the clearest, and it has a deadline.

```console runnable
$ psql -tA -c "BEGIN" -c "select 1" -c "SET TRANSACTION ISOLATION LEVEL SERIALIZABLE" -c "ROLLBACK" 2>&1
BEGIN
1
ERROR:  SET TRANSACTION ISOLATION LEVEL must be called before any query
ROLLBACK
```

The first query is what takes the snapshot, so the level has to be settled before it. After that the server refuses, with a statement error that aborts the transaction - so a code path that sets the level a little too late does not run at the wrong level, it fails.

A session-wide setting is the one to be careful with, because it outlives the transaction.

```console runnable
$ psql -tA -c "SET SESSION CHARACTERISTICS AS TRANSACTION ISOLATION LEVEL REPEATABLE READ" -c "show default_transaction_isolation" -c "BEGIN" -c "show transaction_isolation" -c "COMMIT" -c "BEGIN" -c "show transaction_isolation" -c "COMMIT"
SET
repeatable read
BEGIN
repeatable read
COMMIT
BEGIN
repeatable read
COMMIT
```

Both transactions got it, and so would every later one on that connection. Under a pool that is a bug with a long fuse: the next borrower of the connection inherits a level it never asked for, the symptom is a serialization error in code that does not mention isolation, and it appears under load and not in testing.

The connection option is the version that cannot leak, because it is settled when the connection opens and belongs to that connection only.

```console runnable
$ PGOPTIONS="-c default_transaction_isolation=serializable" psql -tAc "show default_transaction_isolation"
serializable
```

```console runnable
$ psql -tAc "show default_transaction_isolation"
read committed
```

The pool's connections can all be opened with it, and nothing a borrower does changes what the next one gets. A role default reaches the same place with one difference worth knowing - it is applied at connection time, so a session that resets the setting goes back to the server's value and not to the role's.

## From the driver, per request

The driver exposes the level as a property of the connection, and the interesting part is what it starts as.

```console runnable
$ printf '%s\n' 'import psycopg' 'conn = psycopg.connect("")' 'print("driver default:", conn.isolation_level)' 'print("server says:", conn.execute("show transaction_isolation").fetchone()[0])' 'conn.rollback()' 'conn.isolation_level = psycopg.IsolationLevel.SERIALIZABLE' 'print("after setting it:", conn.isolation_level.name)' 'print("server says:", conn.execute("show transaction_isolation").fetchone()[0])' 'conn.rollback()' 'conn.isolation_level = None' 'print("handed back to the server:", conn.execute("show transaction_isolation").fetchone()[0])' > iso.py && cat iso.py
import psycopg
conn = psycopg.connect("")
print("driver default:", conn.isolation_level)
print("server says:", conn.execute("show transaction_isolation").fetchone()[0])
conn.rollback()
conn.isolation_level = psycopg.IsolationLevel.SERIALIZABLE
print("after setting it:", conn.isolation_level.name)
print("server says:", conn.execute("show transaction_isolation").fetchone()[0])
conn.rollback()
conn.isolation_level = None
print("handed back to the server:", conn.execute("show transaction_isolation").fetchone()[0])
```

```console runnable
$ python3 iso.py
driver default: None
server says: read committed
after setting it: SERIALIZABLE
server says: serializable
handed back to the server: read committed
```

Nothing means nothing has overridden the server's choice, which is what you want a library's default to be. Setting it to nothing again gives the connection back to the server's setting, which is the thing a pool should do on release.

That property is settable between transactions, which is what makes a level per request practical.

```console runnable
$ printf '%s\n' 'import psycopg' 'LEVEL = {"report": psycopg.IsolationLevel.REPEATABLE_READ,' '         "booking": psycopg.IsolationLevel.SERIALIZABLE,' '         "click": None}' 'conn = psycopg.connect("", autocommit=True)' 'for job in ("report", "booking", "click"):' '    conn.isolation_level = LEVEL[job]' '    with conn.transaction():' '        print(job, "ran at", conn.execute("show transaction_isolation").fetchone()[0])' > perreq.py && cat perreq.py
import psycopg
LEVEL = {"report": psycopg.IsolationLevel.REPEATABLE_READ,
         "booking": psycopg.IsolationLevel.SERIALIZABLE,
         "click": None}
conn = psycopg.connect("", autocommit=True)
for job in ("report", "booking", "click"):
    conn.isolation_level = LEVEL[job]
    with conn.transaction():
        print(job, "ran at", conn.execute("show transaction_isolation").fetchone()[0])
```

```console runnable
$ python3 perreq.py
report ran at repeatable read
booking ran at serializable
click ran at read committed
```

One connection, three levels, decided by what the request is. That mapping is the deliverable of this module - a short table in the code that says which kind of work runs where, rather than a server-wide setting nobody remembers changing.

The procedure for filling it in is three questions. Does the transaction issue more than one query and add the answers up? Then it needs a snapshot that does not move, which is repeatable read, and it is free if it only reads. Does it read a value, decide something in the application, and write it back? Then it needs either a locking read, a conditional write, or repeatable read with a retry loop - and the first two work at the default level. Does it check a rule that spans rows and then write? Then it needs serializable with a retry loop, or a constraint, or a lock it takes deliberately - and if serializable is the answer, everything else that writes those tables has to be at serializable too. Anything that does not match one of the three runs at the default and needs no thought.

## MySQL names the same level and means another

```console runnable
$ mysql learner -N -B -e "create table cl_m (id int primary key, v int) engine=innodb; insert into cl_m values (1, 0)" && echo created
created
```

```console runnable
$ mysql learner -N -B -e "select @@global.transaction_isolation, @@session.transaction_isolation"
REPEATABLE-READ	REPEATABLE-READ
```

The default is the second row of the table, not the first, which sounds like a stricter starting point and is not quite. The lost update that PostgreSQL refuses at this level is permitted here.

```console runnable
$ ((printf "set session transaction isolation level repeatable read;\nbegin;\nselect v into @c from cl_m where id = 1;\ndo sleep(3);\nupdate cl_m set v = @c + 1 where id = 1;\ncommit;\n") | mysql learner -N -B > y1.log 2>&1) &
$ ((printf "set session transaction isolation level repeatable read;\nbegin;\nselect v into @c from cl_m where id = 1;\ndo sleep(3);\nupdate cl_m set v = @c + 1 where id = 1;\ncommit;\n") | mysql learner -N -B > y2.log 2>&1) &
$ wait; echo "errors: $(cat y1.log y2.log | grep -c ERROR)"; mysql learner -N -B -e "select v from cl_m where id = 1"
errors: 0
1
```

Two increments, no error, and a counter holding one. The same script against PostgreSQL at the same level name produces a serialization failure, which is the single most dangerous difference between the two engines for ported code: the level is spelled the same, the reads behave the same, and the write that PostgreSQL refuses is accepted here against the latest committed version.

So the decision procedure above comes out differently on this engine. Repeatable read does not catch a read-modify-write, which pushes the answer towards a locking read - and a locking read on InnoDB also locks the gaps, so it covers the phantom case the previous lesson showed PostgreSQL leaving open. The practical shape is the default level plus deliberate locking reads, with serializable rarely needed.

```console runnable
$ mysql learner -N -B -e "select @@transaction_isolation" && mysql learner -N -B -e "set session transaction isolation level read committed; select @@transaction_isolation"
REPEATABLE-READ
READ-COMMITTED
```

Note that the second connection's change did not outlive it - a session setting here is per connection exactly as it is in PostgreSQL, with the same consequence under a pool.

## SQLite has one choice and it is not a level

```console runnable
$ sqlite3 cl.db "pragma journal_mode=wal; create table t (id integer primary key, v int); insert into t values (1, 0);"
wal
```

```console runnable
$ sqlite3 cl.db "pragma busy_timeout; pragma journal_mode;"
0
wal
```

No levels, and the second number is the one people forget - a fresh connection does not wait at all for a lock. The choice this engine offers is which word the transaction begins with, and it decides the same question the levels decide: what happens when a transaction that has been reading tries to write.

```console runnable
$ printf '%s\n' 'B=$1' 'sqlite3 cl.db "update t set v = 0 where id = 1" > /dev/null' '((printf "$B;\nselect v from t where id = 1;\n.system touch k\n.system sleep 3\nupdate t set v = v + 1 where id = 1;\ncommit;\n") | sqlite3 -cmd ".timeout 9000" cl.db > a.log 2>&1) &' 'until [ -f k ]; do sleep 0.1; done; rm -f k' 'sqlite3 -cmd ".timeout 9000" cl.db "update t set v = v + 1 where id = 1"' 'wait' 'if grep -q locked a.log; then echo "refused: $(grep -o '\''database is locked (5)'\'' a.log)"; else echo "both landed, v = $(sqlite3 cl.db '\''select v from t where id = 1'\'')"; fi' > two.sh && cat two.sh
B=$1
sqlite3 cl.db "update t set v = 0 where id = 1" > /dev/null
((printf "$B;\nselect v from t where id = 1;\n.system touch k\n.system sleep 3\nupdate t set v = v + 1 where id = 1;\ncommit;\n") | sqlite3 -cmd ".timeout 9000" cl.db > a.log 2>&1) &
until [ -f k ]; do sleep 0.1; done; rm -f k
sqlite3 -cmd ".timeout 9000" cl.db "update t set v = v + 1 where id = 1"
wait
if grep -q locked a.log; then echo "refused: $(grep -o 'database is locked (5)' a.log)"; else echo "both landed, v = $(sqlite3 cl.db 'select v from t where id = 1')"; fi
```

```console runnable
$ sh two.sh "begin"
refused: database is locked (5)
```

```console runnable
$ sh two.sh "begin immediate"
both landed, v = 2
```

One word, and the difference between a transaction that fails under concurrency and one that waits and then succeeds. The deferred form begins as a reader and is refused when it tries to become a writer after someone else has committed, because letting it write would mean overwriting a change it cannot see - and the nine-second timeout does not help, since waiting cannot make a snapshot current. The immediate form takes the write lock before reading, so it blocks at the start and then reads the current value.

So the rule for this engine is short enough to remember without a table. A transaction that will write begins immediate and has a busy timeout set; one that only reads does not. That is the whole of isolation here, and it is the same decision the levels make, with two options instead of three.

```quiz
id: cl-read-uncommitted
question: "A transaction opened at read uncommitted reports read uncommitted and never performs a dirty read. Why?"
options:
  - text: The name is accepted for compatibility and mapped to read committed, and the reported name is the one that was asked for
    correct: true
  - text: Dirty reads only happen when the writing transaction is at the same level
    correct: false
  - text: The level works, but only for tables with no indexes
    correct: false
  - text: It is a bug in the reporting function; the behaviour is correct
    correct: false
explain: "There are three levels to choose between, not four, and the reported name is not evidence of behaviour. A monitoring query grouping by this setting can show a read uncommitted bucket on a server that has never done a dirty read."
```

```quiz
id: cl-matrix-shape
question: "What is the practical gap between repeatable read and serializable in the table?"
options:
  - text: The first three failures are about one transaction's view of a row or a query; the fourth is a rule spanning rows, which needs the server to track what was read
    correct: true
  - text: Serializable also prevents dirty reads, which repeatable read does not
    correct: false
  - text: Repeatable read prevents nothing that read committed does not
    correct: false
  - text: Serializable takes locks and repeatable read does not
    correct: false
explain: "Each level prevents everything the one above it does and one thing more. Only the last row needs the server to record reads as well as writes, which is why only it catches a failure where neither write landed on a changed row."
```

```quiz
id: cl-bad-test
question: "A concurrency test launches two transactions at the same instant and reports that serializable allowed write skew. What is the most likely explanation?"
options:
  - text: The test did not force the interleaving, so one transaction took its snapshot after the other committed - a serial order, not a conflict
    correct: true
  - text: Serializable does permit write skew when both transactions write different rows
    correct: false
  - text: The two transactions were on the same connection
    correct: false
  - text: Predicate locks were escalated, so the conflict was missed
    correct: false
explain: "A test that does not force the interleaving is testing the scheduler. Wait for a specific observable state - both transactions idle inside their transactions, say - before letting either one write, and the result is the same every run."
```

```quiz
id: cl-snapshot-cost
question: "A repeatable read transaction runs one query selecting a constant and then sits idle for ten minutes. What does it cost?"
options:
  - text: Vacuum cannot remove any row deleted after its snapshot, anywhere in the database, however unrelated
    correct: true
  - text: Nothing, since it touched no tables
    correct: false
  - text: Only the tables it read cannot be vacuumed
    correct: false
  - text: It holds row locks on everything it read
    correct: false
explain: "Its snapshot might still need to see any row, so nothing deleted after it started can be removed. The cost is the write traffic of the whole database multiplied by how long it stays open - which is why you do not open one at the start of a request and commit at the end."
```

```quiz
id: cl-find-the-holder
question: "Which column finds the transaction that is keeping dead rows alive?"
options:
  - text: backend_xmin in pg_stat_activity - the oldest non-null value is the holder
    correct: true
  - text: The transaction with the longest value in the duration column
    correct: false
  - text: Any row in pg_locks with a granted lock on the bloated table
    correct: false
  - text: pg_stat_database, which reports the oldest snapshot per database
    correct: false
explain: "The holder may never have touched the bloated table, so a lock query will not find it. The snapshot column will, and the space comes back the moment that transaction ends."
```

```quiz
id: cl-pred-lock-budget
question: "A serializable transaction reads more rows than its predicate lock budget allows. What happens?"
options:
  - text: Its notes are escalated to a coarser grain, which makes conflicts with it more likely, and nothing reports it
    correct: true
  - text: The transaction fails with a serialization error
    correct: false
  - text: The transaction is silently downgraded to repeatable read
    correct: false
  - text: The budget grows as needed, since it is a soft limit
    correct: false
explain: "The symptom is failures between transactions that look unrelated, in a workload whose reads got bigger. The per-transaction budget is sized when the server starts, which is why raising it needs a restart."
```

```quiz
id: cl-mixed-levels
question: "One of two transactions that break an invariant runs at serializable and the other at read committed. What is reported?"
options:
  - text: Nothing - the serializable side kept its notes faithfully and the transaction it needed checking against kept none
    correct: true
  - text: The read committed transaction is cancelled, since it is the one without the guarantee
    correct: false
  - text: The serializable transaction is cancelled, since it is the one that was checked
    correct: false
  - text: Both commit but the server logs a warning
    correct: false
explain: "Serializable is a promise between transactions and only the ones that make it keep it. A single background job, admin script or reporting tool at the default level is a hole in the guarantee that nothing will tell you about."
```

```quiz
id: cl-session-characteristics
question: "A request handler runs SET SESSION CHARACTERISTICS to get repeatable read and returns the pooled connection without resetting it. What is the symptom?"
options:
  - text: A serialization error in later code that never mentions isolation, under load and not in testing
    correct: true
  - text: Nothing - the setting is reset when the transaction commits
    correct: false
  - text: The connection is closed by the server on release
    correct: false
  - text: An error on the next BEGIN, saying the level is already set
    correct: false
  - text: Every later transaction on every connection runs at the new level
    correct: false
explain: "The next borrower inherits a level it never asked for. The connection option is the version that cannot leak, because it is settled when the connection opens; from a driver, setting the level property back to nothing on release does the same job."
```

```quiz
id: cl-mysql-rr
question: "The read-modify-write script that fails at repeatable read on PostgreSQL is run at repeatable read on MySQL. What happens?"
options:
  - text: Both transactions commit, no error, and one increment is lost
    correct: true
  - text: The same serialization failure, since the level name is defined by the standard
    correct: false
  - text: A deadlock, reported to one of the two
    correct: false
  - text: A lock wait, after which both increments land
    correct: false
explain: "The level is spelled the same and the reads behave the same, but the write PostgreSQL refuses is accepted here against the latest committed version. That pushes the decision towards a locking read - which on InnoDB also locks the gaps, covering the phantom case PostgreSQL leaves open."
```

```mistakes
- mistake: Choosing one isolation level for the whole application.
  fix: Choose per transaction. A report, a booking and a click want different levels, and the mapping belongs in the code as a short table.
- mistake: Treating read uncommitted as a fourth option.
  fix: It is accepted and mapped to read committed. There are three levels, and the name a transaction reports is not evidence of its behaviour.
- mistake: Testing a level by launching two transactions at once and seeing what happens.
  fix: That tests the scheduler. Wait for an observable state - both idle inside their transactions - before letting either write.
- mistake: Opening a repeatable read transaction at the start of a request and committing at the end.
  fix: Its snapshot stops vacuum everywhere for as long as it is open. Keep the transaction as short as the work it actually needs.
- mistake: Looking in pg_locks for the transaction causing table bloat.
  fix: The holder may never have touched that table. Look for the oldest non-null backend_xmin in pg_stat_activity.
- mistake: Switching one piece of code to serializable because that is where the risk was.
  fix: Every transaction that writes those tables has to be at serializable too, or the guarantee is void with nothing reported.
- mistake: Setting the level with SET SESSION CHARACTERISTICS in a pooled application.
  fix: It outlives the transaction and the request. Use a per-transaction level, the connection option, or reset the driver's property on release.
- mistake: Setting the level after the first query of the transaction.
  fix: The first query takes the snapshot, so the server refuses and the transaction aborts. Set it on the BEGIN.
- mistake: Assuming a read-only report at serializable needs a retry loop.
  fix: A read-only transaction cannot cause a conflict and is not cancelled. Adding DEFERRABLE also guarantees it is never a victim, at the cost of waiting to start.
- mistake: Porting repeatable read code from MySQL to PostgreSQL or the reverse and expecting the same behaviour.
  fix: The name matches and the write rule does not. MySQL permits the read-modify-write PostgreSQL refuses, so the ported code either loses updates silently or starts raising errors.
```

## Practice

```task
id: xc-build-the-table
title: Four cells of the table
goal: |
  Work in `/home/learner/lab/cl-lab/one`. The table `xc_a (id int primary key, v int)` holds two rows
  of a hundred each.

  Write a script that takes an isolation level as its argument and runs a lost update at that level -
  two concurrent copies that each read row 1, pause, and write the value they read plus one, with the
  arithmetic in the client. It prints `allowed` if neither copy reported an error and `prevented` if
  one did.

  Write a second script that takes a level and runs a write skew at it - two copies that each read the
  total and each take a hundred and fifty from a different row if the total allows it. It prints the
  same two words by the same test. Give the two copies different pauses, so that both have read before
  either writes and the second writes well after the first has committed.

  Run the first script at read committed and at repeatable read, and the second at repeatable read and
  at serializable, keeping each answer.

  Write four files, each holding one word:

  - `lu-rc.txt`: the lost update at read committed.
  - `lu-rr.txt`: the lost update at repeatable read.
  - `ws-rr.txt`: the write skew at repeatable read.
  - `ws-ser.txt`: the write skew at serializable.
folder: /home/learner/lab/cl-lab/one
setup: |
  mkdir -p /home/learner/lab/cl-lab/one
  rm -f /home/learner/lab/cl-lab/one/*.txt /home/learner/lab/cl-lab/one/*.log /home/learner/lab/cl-lab/one/*.sql /home/learner/lab/cl-lab/one/*.sh
  psql -q -c "DROP TABLE IF EXISTS xc_a" -c "create table xc_a (id int primary key, v int)" -c "insert into xc_a values (1, 100), (2, 100)" 2>/dev/null
hints:
  - 'Build the transaction body with printf so the level can be substituted into the BEGIN line.'
  - 'A client-side read needs a psql variable, which the meta-command that stores a result sets.'
  - 'For the write skew, give the two copies different pauses - the second twice the first - so the second write lands after the first has committed.'
checks:
  - name: Read committed loses the update
    run: cd /home/learner/lab/cl-lab/one && test -s lu-rc.txt && cat lu-rc.txt
    expect: |
      allowed
  - name: Repeatable read refuses it
    run: cd /home/learner/lab/cl-lab/one && test -s lu-rr.txt && cat lu-rr.txt
    expect: |
      prevented
  - name: Repeatable read allows the write skew
    run: cd /home/learner/lab/cl-lab/one && test -s ws-rr.txt && cat ws-rr.txt
    expect: |
      allowed
  - name: Serializable refuses it
    run: cd /home/learner/lab/cl-lab/one && test -s ws-ser.txt && cat ws-ser.txt
    expect: |
      prevented
solution: |
  cd /home/learner/lab/cl-lab/one
  printf '%s\n' 'L=$1' 'psql -q -c "update xc_a set v = 0"' 'printf '"'"'%s\n'"'"' "BEGIN ISOLATION LEVEL $L;" '"'"'select v as cur from xc_a where id = 1 \gset'"'"' '"'"'select pg_sleep(3);'"'"' '"'"'update xc_a set v = :cur + 1 where id = 1;'"'"' '"'"'COMMIT;'"'"' > lu.sql' '(psql -q -tA -f lu.sql > a1.log 2>&1) &' '(psql -q -tA -f lu.sql > a2.log 2>&1) &' 'wait' 'if cat a1.log a2.log | grep -q ERROR; then echo prevented; else echo allowed; fi' > lu.sh
  printf '%s\n' 'L=$1' 'psql -q -c "update xc_a set v = 100"' 'printf '"'"'%s\n'"'"' "BEGIN ISOLATION LEVEL $L;" '"'"'select sum(v) as tot from xc_a \gset'"'"' '"'"'select pg_sleep(:s);'"'"' '"'"'update xc_a set v = v - 150 where id = :w and (:tot - 150) >= 0;'"'"' '"'"'COMMIT;'"'"' > ws.sql' '(psql -q -tA -v w=1 -v s=3 -f ws.sql > b1.log 2>&1) &' '(psql -q -tA -v w=2 -v s=6 -f ws.sql > b2.log 2>&1) &' 'wait' 'if cat b1.log b2.log | grep -q ERROR; then echo prevented; else echo allowed; fi' > ws.sh
  sh lu.sh "READ COMMITTED" > lu-rc.txt
  sh lu.sh "REPEATABLE READ" > lu-rr.txt
  sh ws.sh "REPEATABLE READ" > ws-rr.txt
  sh ws.sh "SERIALIZABLE" > ws-ser.txt
  cat lu-rc.txt lu-rr.txt ws-rr.txt ws-ser.txt
```

```task
id: xc-price-the-levels
title: What the two strict levels hold
goal: |
  Work in `/home/learner/lab/cl-lab/two`. The table `xc_b` holds five hundred rows and `xc_c` holds
  two.

  Open a repeatable read transaction in the background that runs one query selecting a constant and
  then stays open for ten seconds. While it is open, delete every row of `xc_b` and vacuum it with
  verbose output, keeping the line about rows that are dead but not yet removable. Also record whether
  that idle transaction is holding a snapshot, as a single letter from the relevant column of the
  activity view. After it ends, vacuum again and keep the same line.

  Separately, open a serializable transaction in the background that counts the rows of `xc_c` and
  stays open. While it is open, record how many predicate locks exist and what kind, as the lock type
  and mode and count joined by bars.

  Write four files, each holding one line:

  - `held.txt`: the verbose vacuum line from while the transaction was open.
  - `snap.txt`: the letter saying whether the idle transaction holds a snapshot.
  - `freed.txt`: the verbose vacuum line from after it ended.
  - `pred.txt`: the predicate lock row.
folder: /home/learner/lab/cl-lab/two
setup: |
  mkdir -p /home/learner/lab/cl-lab/two
  rm -f /home/learner/lab/cl-lab/two/*.txt /home/learner/lab/cl-lab/two/*.log
  psql -q -c "DROP TABLE IF EXISTS xc_b" -c "DROP TABLE IF EXISTS xc_c" -c "create table xc_b as select g as id from generate_series(1, 500) g" -c "create table xc_c as select g as id from generate_series(1, 2) g" 2>/dev/null
hints:
  - 'Grep the vacuum output for the phrase about rows that cannot be removed yet, which appears in both runs with different numbers.'
  - 'The activity view has a column holding the oldest transaction id a backend still needs to see; test it for being non-null.'
  - 'A sequential scan at serializable records one relation-level note, and it is gone the moment the transaction ends.'
checks:
  - name: Nothing could be reclaimed while the snapshot was held
    run: cd /home/learner/lab/cl-lab/two && test -s held.txt && cat held.txt
    expect: |
      tuples: 0 removed, 500 remain, 500 are dead but not yet removable
  - name: The idle transaction was holding a snapshot
    run: cd /home/learner/lab/cl-lab/two && test -s snap.txt && cat snap.txt
    expect: |
      t
  - name: Everything was reclaimed once it ended
    run: cd /home/learner/lab/cl-lab/two && test -s freed.txt && cat freed.txt
    expect: |
      tuples: 500 removed, 0 remain, 0 are dead but not yet removable
  - name: One relation-level predicate lock
    run: cd /home/learner/lab/cl-lab/two && test -s pred.txt && cat pred.txt
    expect: |
      relation|SIReadLock|1
solution: |
  cd /home/learner/lab/cl-lab/two
  ((printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\nselect 1;\n"; sleep 10; printf "COMMIT;\n") | psql -q -tA > hold.log 2>&1) &
  until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done
  psql -q -c "delete from xc_b"
  psql -c "vacuum (verbose) xc_b" 2>&1 | grep "dead but not yet removable" > held.txt
  psql -tAc "select backend_xmin is not null from pg_stat_activity where state = 'idle in transaction'" > snap.txt
  wait
  psql -c "vacuum (verbose) xc_b" 2>&1 | grep "dead but not yet removable" > freed.txt
  ((printf "BEGIN ISOLATION LEVEL SERIALIZABLE;\nselect count(*) from xc_c;\n"; sleep 5; printf "COMMIT;\n") | psql -q -tA > sip.log 2>&1) &
  until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done
  psql -tA -F '|' -c "select locktype, mode, count(*) from pg_locks where mode = 'SIReadLock' group by 1, 2" > pred.txt
  wait
  cat held.txt snap.txt freed.txt pred.txt
```

```task
id: xc-set-it-three-ways
title: Three places to put the level
goal: |
  Work in `/home/learner/lab/cl-lab/three`. There is a MySQL table `xc_m (id int primary key, v int)`
  holding one row with a value of zero.

  Open a transaction, run a query, and then try to set its isolation level. Record the line of the
  refusal that starts with the word ERROR.

  Open a connection whose options ask for serializable as the default level, and record what it reports
  that default to be. Then open an ordinary connection and record the same thing, to show the first did
  not change anything for anyone else.

  In MySQL, run two concurrent copies of a read-modify-write at repeatable read - each reads the value
  into a user variable, pauses, and writes the variable plus one - and record the value the row ends up
  with.

  Write four files, each holding one line:

  - `late.txt`: the ERROR line from setting the level too late.
  - `opt.txt`: the default level reported by the connection that asked for it.
  - `other.txt`: the default level reported by an ordinary connection.
  - `mysql.txt`: the row's value after the two MySQL copies.
folder: /home/learner/lab/cl-lab/three
setup: |
  mkdir -p /home/learner/lab/cl-lab/three
  rm -f /home/learner/lab/cl-lab/three/*.txt /home/learner/lab/cl-lab/three/*.log
  mysql learner -N -B -e "drop table if exists xc_m; create table xc_m (id int primary key, v int) engine=innodb; insert into xc_m values (1, 0)" 2>/dev/null
hints:
  - 'The environment variable that carries server options to a new connection takes the same syntax as the server command line.'
  - 'The MySQL read has to land in a user variable so the arithmetic happens outside the server.'
  - 'MySQL permits at its repeatable read exactly what PostgreSQL refuses, so expect the counter to be short.'
checks:
  - name: The level cannot be set after the first query
    run: cd /home/learner/lab/cl-lab/three && test -s late.txt && cat late.txt
    expect: |
      ERROR:  SET TRANSACTION ISOLATION LEVEL must be called before any query
  - name: The connection option took effect
    run: cd /home/learner/lab/cl-lab/three && test -s opt.txt && cat opt.txt
    expect: |
      serializable
  - name: It changed nothing for anyone else
    run: cd /home/learner/lab/cl-lab/three && test -s other.txt && cat other.txt
    expect: |
      read committed
  - name: MySQL lost one of the two increments
    run: cd /home/learner/lab/cl-lab/three && test -s mysql.txt && cat mysql.txt
    expect: |
      1
solution: |
  cd /home/learner/lab/cl-lab/three
  psql -tA -c "BEGIN" -c "select 1" -c "SET TRANSACTION ISOLATION LEVEL SERIALIZABLE" -c "ROLLBACK" 2>&1 | grep "^ERROR" > late.txt
  PGOPTIONS="-c default_transaction_isolation=serializable" psql -tAc "show default_transaction_isolation" > opt.txt
  psql -tAc "show default_transaction_isolation" > other.txt
  ((printf "set session transaction isolation level repeatable read;\nbegin;\nselect v into @c from xc_m where id = 1;\ndo sleep(3);\nupdate xc_m set v = @c + 1 where id = 1;\ncommit;\n") | mysql learner -N -B > m1.log 2>&1) &
  ((printf "set session transaction isolation level repeatable read;\nbegin;\nselect v into @c from xc_m where id = 1;\ndo sleep(3);\nupdate xc_m set v = @c + 1 where id = 1;\ncommit;\n") | mysql learner -N -B > m2.log 2>&1) &
  wait
  mysql learner -N -B -e "select v from xc_m where id = 1" > mysql.txt
  cat late.txt opt.txt other.txt mysql.txt
```
