---
id: write-skew
title: "Write skew"
summary: "Write skew is the failure where two transactions each read a set of rows, each check a rule, each write something different, and between them break the rule neither one broke on its own. It is not a lost update - nothing is overwritten - and repeatable read does not stop it, because neither write lands on a row that changed. This lesson breaks a balance rule and a booking rule, shows the one isolation level that refuses them, shows why a locking read fixes the first shape and cannot fix the second, and then hands the invariant to the server as a unique constraint and as an exclusion constraint. It ends on MySQL, where a locking read also locks the rows that are not there, and SQLite, where the answer is how the transaction began."
minutes: 50
objectives:
  - Break an invariant spanning two rows and show that both transactions were individually correct
  - Show that read committed and repeatable read both allow it and serializable does not
  - Fix it with a locking read, and meet the error that stops you locking an aggregate
  - Break an invariant about a row that does not exist yet, and explain why a locking read cannot fix that one
  - Materialise the conflict on a row that does exist
  - Hand the invariant to a unique constraint and to an exclusion constraint over ranges
  - Compare MySQL, where a locking read takes gap locks, and SQLite, where it depends on how the transaction began
sources:
  - title: "PostgreSQL serializable isolation"
    url: https://www.postgresql.org/docs/18/transaction-iso.html#XACT-SERIALIZABLE
  - title: "PostgreSQL constraints"
    url: https://www.postgresql.org/docs/18/ddl-constraints.html#DDL-CONSTRAINTS-EXCLUSION
resources:
  - kind: reference
    title: "PostgreSQL range types"
    url: https://www.postgresql.org/docs/18/rangetypes.html
  - kind: reference
    title: "PostgreSQL btree_gist"
    url: https://www.postgresql.org/docs/18/btree-gist.html
  - kind: reference
    title: "MySQL InnoDB locking"
    url: https://dev.mysql.com/doc/refman/8.4/en/innodb-locking.html
  - kind: reference
    title: "SQLite BEGIN"
    url: https://www.sqlite.org/lang_transaction.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

The previous lesson's failure was two transactions fighting over one row, and every fix for it was about that row - lock it, or make the write conditional on it, or let the server compute the new value from it. Write skew is the failure where there is no such row.

The shape is this. Two transactions read the same set of rows. Each checks a rule against what it read. Each decides it may proceed, and each writes something - but they write different things, so neither write lands on anything the other changed. Both commit. And the rule, which held before and which each transaction checked, does not hold afterwards.

That makes it the hardest of these failures to find after the fact, because there is nothing to find. No error, no lock wait, no overwritten row, and two transactions whose individual behaviour was faultless. It is also the one failure that repeatable read does not help with at all, which surprises people who have learned that repeatable read is the strict one.

## An invariant no single row violates

Two accounts belonging to one person, and a rule about the pair of them.

```console runnable
$ mkdir -p /home/learner/lab/ws-lab && cd /home/learner/lab/ws-lab && rm -f *.log *.sql *.txt d1 ws.db ws.db-wal ws.db-shm && psql -q -c "DROP TABLE IF EXISTS ws_a" -c "DROP TABLE IF EXISTS ws_b" -c "DROP TABLE IF EXISTS ws_r" -c "DROP TABLE IF EXISTS ws_u" -c "DROP TABLE IF EXISTS ws_x" 2>/dev/null; mysql learner -N -B -e "drop table if exists ws_mm" 2>/dev/null; echo ready
ready
```

```console runnable
$ psql -q -c "create table ws_a (id int primary key, owner text, balance int)" -c "insert into ws_a values (1, 'alice', 100), (2, 'alice', 100)" && psql -tA -F '|' -c "select id, owner, balance from ws_a order by id"
1|alice|100
2|alice|100
```

The rule is that the combined balance may not go below zero. Either account may be overdrawn as long as the other covers it, which is why the rule is about the pair and not about either row.

```console runnable
$ psql -tAc "select sum(balance) from ws_a"
200
```

The first thing to establish is that the database cannot be asked to enforce this for us the easy way. A CHECK constraint is evaluated against one row, and the rule needs two.

```console runnable
$ psql -c "create table ws_bad (balance int check ((select sum(balance) from ws_a) >= 0))" 2>&1 | head -2
ERROR:  cannot use subquery in check constraint
LINE 1: create table ws_bad (balance int check ((select sum(balance)...
```

The refusal is categorical rather than a limitation of this version. A constraint that could read other rows would have to be re-checked whenever any of those rows changed, which is not something a per-row check can promise. So the rule lives in the application, as a query followed by a decision - which is exactly the pattern this lesson is about. The kinds of rule the server will hold for you are the subject of [[constraints]], and two of them turn up at the end of this lesson.

## Both withdrawals are approved

Two transactions, each withdrawing a hundred and fifty from a different account, each checking the combined balance first. A hundred and fifty is more than either account holds and less than the two together, so each transaction is individually entitled to proceed.

```console runnable
$ ((printf "BEGIN;\nselect sum(balance) from ws_a;\n"; sleep 4; printf "update ws_a set balance = balance - 150 where id = 1;\nCOMMIT;\n") | psql -tA > a1.log 2>&1) &
$ ((printf "BEGIN;\nselect sum(balance) from ws_a;\n"; sleep 8; printf "update ws_a set balance = balance - 150 where id = 2;\nCOMMIT;\n") | psql -tA > a2.log 2>&1) &
$ until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 2; do sleep 0.1; done; echo "both have read"
both have read
```

```console runnable
$ wait; cat a1.log
BEGIN
200
UPDATE 1
COMMIT
```

```console runnable
$ cat a2.log
BEGIN
200
UPDATE 1
COMMIT
```

Both read two hundred. Both withdrew. Both committed.

```console runnable
$ psql -tA -F '|' -c "select id, balance from ws_a order by id"
1|-50
2|-50
```

```console runnable
$ psql -tAc "select sum(balance) from ws_a"
-100
```

The combined balance is minus a hundred, a state the rule forbids and that neither transaction could have produced alone. Run the first one by itself and the combined balance is fifty; run the second one afterwards and it reads fifty, finds that fifty minus a hundred and fifty is below zero, and declines.

Compare this with the lost update of the previous lesson, because the two are often confused. There, two writes hit the same row and one was overwritten - the final value was wrong because a change disappeared. Here both changes survive. Nothing was overwritten, nothing was lost, and both rows hold exactly what the transaction that wrote them intended. The damage is in the relationship between the two rows, which is a thing no single row can be wrong about.

## Repeatable read does not help

This is the part worth testing rather than reasoning about, because the intuition is wrong. Repeatable read stopped the lost update by refusing a write to a row that changed after the snapshot was taken. Here, neither write lands on a row the other transaction touched.

```console runnable
$ psql -q -c "update ws_a set balance = 100" && echo reset
reset
```

```console runnable
$ ((printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\nselect sum(balance) from ws_a;\n"; sleep 4; printf "update ws_a set balance = balance - 150 where id = 1;\nCOMMIT;\n") | psql -tA > c1.log 2>&1) &
$ ((printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\nselect sum(balance) from ws_a;\n"; sleep 8; printf "update ws_a set balance = balance - 150 where id = 2;\nCOMMIT;\n") | psql -tA > c2.log 2>&1) &
$ until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 2; do sleep 0.1; done; echo "both have read"
both have read
```

```console runnable
$ wait; cat c1.log
BEGIN
200
UPDATE 1
COMMIT
```

```console runnable
$ cat c2.log
BEGIN
200
UPDATE 1
COMMIT
```

```console runnable
$ psql -tAc "select sum(balance) from ws_a"
-100
```

Identical to the read committed run, down to the command tags. Repeatable read gave each transaction a stable view of the database, which is exactly what it promises and exactly what is not needed here - both transactions had a perfectly consistent view of the world at the moment they read it, and the world changed underneath them in a way neither one's write touched.

Put the rule as a single sentence: repeatable read protects a row you read from being written by someone else and then written by you. It says nothing about a row you read and did not write.

## Serializable does

```console runnable
$ psql -q -c "update ws_a set balance = 100" && echo reset
reset
```

```console runnable
$ ((printf "BEGIN ISOLATION LEVEL SERIALIZABLE;\nselect sum(balance) from ws_a;\n"; sleep 4; printf "update ws_a set balance = balance - 150 where id = 1;\nCOMMIT;\n") | psql -tA > d1.log 2>&1) &
$ ((printf "BEGIN ISOLATION LEVEL SERIALIZABLE;\nselect sum(balance) from ws_a;\n"; sleep 8; printf "update ws_a set balance = balance - 150 where id = 2;\nCOMMIT;\n") | psql -tA > d2.log 2>&1) &
$ until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 2; do sleep 0.1; done; echo "both have read"
both have read
```

```console runnable
$ wait; cat d2.log
BEGIN
200
ERROR:  could not serialize access due to read/write dependencies among transactions
DETAIL:  Reason code: Canceled on identification as a pivot, during write.
HINT:  The transaction might succeed if retried.
ROLLBACK
```

```console runnable
$ psql -tAc "select sum(balance) from ws_a"
50
```

Fifty, which is what the serial order produces. This is the same error and the same reason code as the serializable lesson, and it is the only level that notices, because it is the only level that records what a transaction read as well as what it wrote. That is what makes write skew the canonical argument for this level: it is the anomaly that exists precisely in the gap between tracking writes and tracking reads.

## The locking read, and the aggregate that will not have it

Serializable has a cost, needs a retry loop, and has to be on for every transaction involved. The alternative is to make the two transactions contend on purpose, by locking the rows the rule is about before reading them, which is the subject of [[locking]].

The obvious attempt does not work.

```console runnable
$ psql -tA -c "BEGIN" -c "select sum(balance) from ws_a for update" -c "ROLLBACK" 2>&1 | head -3
BEGIN
ERROR:  FOR UPDATE is not allowed with aggregate functions
ROLLBACK
```

A locking read has to mark particular rows, and an aggregate does not return rows - it returns one summary of many. So the lock has to be taken by a query that returns the rows themselves, and the aggregate computed afterwards.

```console runnable
$ printf '%s\n' 'BEGIN;' 'select id from ws_a order by id for update;' 'select sum(balance) as tot from ws_a \gset' 'select pg_sleep(1);' 'update ws_a set balance = balance - 150 where id = :w and (:tot - 150) >= 0;' 'COMMIT;' > guard.sql && cat guard.sql
BEGIN;
select id from ws_a order by id for update;
select sum(balance) as tot from ws_a \gset
select pg_sleep(1);
update ws_a set balance = balance - 150 where id = :w and (:tot - 150) >= 0;
COMMIT;
```

Four things in that script are deliberate. The locking read returns the ids and nothing else, because its purpose is the lock rather than the data. The ORDER BY is there so that every transaction takes the rows in the same order, which is how you avoid two transactions deadlocking by locking the same rows in opposite orders. The sum is computed after the lock is held, so it cannot be stale. And the rule is written into the WHERE clause of the update, so an attempt that should not write does not write.

The account each copy withdraws from comes from a variable on the command line.

```console runnable
$ psql -q -c "update ws_a set balance = 100" && for w in 1 2; do (psql -tA -v w=$w -f guard.sql > g$w.log 2>&1) & done; wait; grep -h "^UPDATE" g1.log g2.log | sort | uniq -c | sed -E 's/^ +//'
1 UPDATE 0
1 UPDATE 1
```

```console runnable
$ psql -tAc "select sum(balance) from ws_a"
50
```

One withdrawal applied and one did not, and the combined balance is fifty. The second transaction's locking read waited for the first to commit, then computed the sum from the rows as they now were, found that fifty minus a hundred and fifty is negative, and matched no rows. No error, no retry, and the rule held at the default isolation level.

That is the pessimistic fix for write skew, and its cost is in the first line of the script: every transaction that touches this rule locks every row the rule is about, so they run one at a time. For two accounts that is nothing. For a rule over a table of ten thousand rows it is a table-wide queue.

## The other shape, a row that does not exist yet

The balance rule is about rows that are all there from the start. The second shape of write skew is about a row that is not there, which is the shape most people meet first - two people booking the same room.

```console runnable
$ psql -q -c "create table ws_b (id int generated by default as identity primary key, room text, day date)" && psql -tAc "select count(*) from ws_b"
0
```

The application's logic is the obvious one. Count the bookings for that room on that day, and if there are none, insert one.

```console runnable
$ ((printf "BEGIN;\nselect count(*) from ws_b where room = 'r1' and day = '2026-01-01';\n"; sleep 4; printf "insert into ws_b (id, room, day) values (1, 'r1', '2026-01-01');\nCOMMIT;\n") | psql -tA > e1.log 2>&1) &
$ ((printf "BEGIN;\nselect count(*) from ws_b where room = 'r1' and day = '2026-01-01';\n"; sleep 8; printf "insert into ws_b (id, room, day) values (2, 'r1', '2026-01-01');\nCOMMIT;\n") | psql -tA > e2.log 2>&1) &
$ until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 2; do sleep 0.1; done; echo "both have read"
both have read
```

```console runnable
$ wait; cat e1.log
BEGIN
0
INSERT 0 1
COMMIT
```

```console runnable
$ cat e2.log
BEGIN
0
INSERT 0 1
COMMIT
```

```console runnable
$ psql -tA -F '|' -c "select id, room, day from ws_b order by id"
1|r1|2026-01-01
2|r1|2026-01-01
```

Two bookings for one room on one day. Both transactions counted zero, which was true when they counted, and both inserted, and the rows they inserted are different rows so there was nothing to conflict about. The invariant here is not about any row's contents at all - it is about how many rows match a predicate, which is why this version is called a phantom.

## A locking read locks rows, and there were none

The fix that worked for the balance rule is the first thing people reach for here, and it does nothing.

```console runnable
$ psql -q -c "delete from ws_b" && echo cleared
cleared
```

```console runnable
$ ((printf "BEGIN;\nselect id from ws_b where room = 'r1' and day = '2026-01-01' for update;\n"; sleep 4; printf "insert into ws_b (id, room, day) values (1, 'r1', '2026-01-01');\nCOMMIT;\n") | psql -tA > f1.log 2>&1) &
$ ((printf "BEGIN;\nselect id from ws_b where room = 'r1' and day = '2026-01-01' for update;\n"; sleep 8; printf "insert into ws_b (id, room, day) values (2, 'r1', '2026-01-01');\nCOMMIT;\n") | psql -tA > f2.log 2>&1) &
$ until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 2; do sleep 0.1; done; echo "both have read"
both have read
```

```console runnable
$ wait; cat f2.log
BEGIN
INSERT 0 1
COMMIT
```

```console runnable
$ psql -tAc "select count(*) from ws_b"
2
```

Two rows again. The second transaction's log does not even have a line for its locking read, because the read returned no rows at all - and a locking read on zero rows takes zero row locks. There was nothing to lock. FOR UPDATE marks rows that exist; it has no opinion about rows that might be inserted later.

That is worth proving directly rather than inferring, because it is the single most common misconception about locking reads. One session holds a locking read over an empty range, and this session inserts straight into it.

```console runnable
$ ((printf "BEGIN;\nselect id from ws_b where room = 'r9' for update;\n"; sleep 4; printf "COMMIT;\n") | psql -q -tA > /dev/null 2>&1) &
$ until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done; T0=$(date +%s); psql -tAc "insert into ws_b (id, room, day) values (99, 'r9', '2026-01-09')"; T1=$(date +%s); echo "it waited at least three seconds: $((T1 - T0 >= 3))"
INSERT 0 1
it waited at least three seconds: 0
```

No wait at all. In PostgreSQL a locking read over a range that matches nothing is a lock over nothing, and the insert goes through while the other transaction is still open. Remember that number - the MySQL section does the same thing and gets a different answer.

```console runnable
$ wait; psql -q -c "delete from ws_b" && echo cleared
cleared
```

## Serializable catches the phantom too

```console runnable
$ ((printf "BEGIN ISOLATION LEVEL SERIALIZABLE;\nselect count(*) from ws_b where room = 'r1' and day = '2026-01-01';\n"; sleep 4; printf "insert into ws_b (id, room, day) values (1, 'r1', '2026-01-01');\nCOMMIT;\n") | psql -tA > h1.log 2>&1) &
$ ((printf "BEGIN ISOLATION LEVEL SERIALIZABLE;\nselect count(*) from ws_b where room = 'r1' and day = '2026-01-01';\n"; sleep 8; printf "insert into ws_b (id, room, day) values (2, 'r1', '2026-01-01');\nCOMMIT;\n") | psql -tA > h2.log 2>&1) &
$ until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 2; do sleep 0.1; done; echo "both have read"
both have read
```

```console runnable
$ wait; cat h2.log
BEGIN
0
ERROR:  could not serialize access due to read/write dependencies among transactions
DETAIL:  Reason code: Canceled on identification as a pivot, during write.
HINT:  The transaction might succeed if retried.
ROLLBACK
```

```console runnable
$ psql -tAc "select count(*) from ws_b"
1
```

One booking. The predicate locks from the serializable lesson are what make this possible: the server remembered the pages the counting query read, so an insert into those pages by another transaction registered as a dependency. This is the case where serializable earns its keep most clearly, because it is the only one of the fixes in this lesson that needs no change to the application's SQL whatsoever.

## Materialising the conflict

If serializable is not available or not wanted, the way to use a lock for a row that does not exist is to lock a row that does. Something in the schema already represents the thing being contended for - the room - so lock that.

```console runnable
$ psql -q -c "delete from ws_b" -c "create table ws_r (room text primary key)" -c "insert into ws_r values ('r1')" && echo created
created
```

```console runnable
$ printf '%s\n' 'BEGIN;' "select room from ws_r where room = 'r1' for update;" "select count(*) as n from ws_b where room = 'r1' and day = '2026-01-02' \gset" 'select pg_sleep(1);' "insert into ws_b (room, day) select 'r1', '2026-01-02' where :n = 0;" 'COMMIT;' > mat.sql && cat mat.sql
BEGIN;
select room from ws_r where room = 'r1' for update;
select count(*) as n from ws_b where room = 'r1' and day = '2026-01-02' \gset
select pg_sleep(1);
insert into ws_b (room, day) select 'r1', '2026-01-02' where :n = 0;
COMMIT;
```

The count and the insert are unchanged from the losing version. The only new line is the first one, which locks the room's row in a table the booking logic otherwise never writes to.

```console runnable
$ for w in 1 2; do (psql -tA -f mat.sql > m$w.log 2>&1) & done; wait; grep -h "^INSERT" m1.log m2.log | sort | uniq -c | sed -E 's/^ +//'
1 INSERT 0 0
1 INSERT 0 1
```

```console runnable
$ psql -tAc "select count(*) from ws_b where day = '2026-01-02'"
1
```

One inserted a row and one inserted nothing. The second waited on the room's row, and by the time it got it the first booking was committed, so its count returned one and the conditional insert matched nothing.

This is called materialising the conflict: the transactions had no row in common, so a row was introduced for them to have in common. It works at the default isolation level and needs no retry, and it has the same cost as any pessimistic lock - every booking for a room queues behind every other booking for that room, including the ones for different days that would never have clashed. The grain of the lock is the grain of the row you chose to lock, which is an argument for locking something as specific as the logic allows.

It also has a trap worth naming. The lock only works if every path that writes a booking takes it. A background importer, an admin tool or a new endpoint that inserts without locking the room is invisible to the sessions that do lock it, and the invariant is gone. That is the same weakness the serializable lesson described for mixed isolation levels, in a different costume.

## Letting the server hold the invariant

Both fixes so far put the rule in the application and used a lock to stop two copies of the application racing. The better answer, when it is available, is to make the rule part of the schema, so that no application code can break it however it is written.

For this invariant it is available, because one booking per room per day is exactly what a unique constraint says.

```console runnable
$ psql -q -c "create table ws_u (room text, day date, unique (room, day))" && echo created
created
```

The application logic is the losing version again - count, then insert, with no lock and no isolation level.

```console runnable
$ ((printf "BEGIN;\nselect count(*) from ws_u where room = 'r1' and day = '2026-01-01';\n"; sleep 4; printf "insert into ws_u values ('r1', '2026-01-01');\nCOMMIT;\n") | psql -tA > u1.log 2>&1) &
$ ((printf "BEGIN;\nselect count(*) from ws_u where room = 'r1' and day = '2026-01-01';\n"; sleep 8; printf "insert into ws_u values ('r1', '2026-01-01');\nCOMMIT;\n") | psql -tA > u2.log 2>&1) &
$ until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 2; do sleep 0.1; done; echo "both have read"
both have read
```

```console runnable
$ wait; cat u2.log
BEGIN
0
ERROR:  duplicate key value violates unique constraint "ws_u_room_day_key"
DETAIL:  Key (room, day)=(r1, 2026-01-01) already exists.
ROLLBACK
```

```console runnable
$ psql -tAc "select count(*) from ws_u"
1
```

One booking, and the loser was told exactly what happened, with the key that clashed printed in the detail line. The mechanism is the unique index: the second insert blocked on the first one's uninserted index entry, waited for it to commit, and then found the entry present. A unique constraint is the only thing in this lesson that enforces a multi-row invariant without the application cooperating at all - the error arrives whether the application checked first or not, and it arrives at every isolation level.

The error code is 23505, which is not the 40001 of a serialization failure, and the difference matters for a retry loop. A duplicate key means somebody else already did this and your request is finished, not that you should try again.

## An invariant a unique constraint cannot express

Bookings are rarely whole days. Make them ranges and the rule becomes no two bookings for the same room may overlap, which no unique constraint can express - there is no value to compare for equality, because two different ranges can still clash.

The constraint type for that is EXCLUDE, which takes a list of columns and an operator for each, and refuses any new row for which all of those operators are true against an existing row. Equality on the room and overlap on the range is the rule, exactly as stated. It needs an index type that can handle both, which is what the extension provides for the equality part.

```console runnable
$ psql -q -c "create extension if not exists btree_gist" -c "create table ws_x (room text, during daterange, exclude using gist (room with =, during with &&))" && echo created
created
```

Two transactions, each checking for an overlap and each inserting a range that overlaps the other's but equals nothing.

```console runnable
$ ((printf "BEGIN;\nselect count(*) from ws_x where room = 'r1' and during && daterange('2026-02-01', '2026-02-05');\n"; sleep 4; printf "insert into ws_x values ('r1', daterange('2026-02-01', '2026-02-05'));\nCOMMIT;\n") | psql -tA > x1.log 2>&1) &
$ ((printf "BEGIN;\nselect count(*) from ws_x where room = 'r1' and during && daterange('2026-02-03', '2026-02-07');\n"; sleep 8; printf "insert into ws_x values ('r1', daterange('2026-02-03', '2026-02-07'));\nCOMMIT;\n") | psql -tA > x2.log 2>&1) &
$ until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 2; do sleep 0.1; done; echo "both have read"
both have read
```

```console runnable
$ wait; cat x1.log
BEGIN
0
INSERT 0 1
COMMIT
```

```console runnable
$ cat x2.log
BEGIN
0
ERROR:  conflicting key value violates exclusion constraint "ws_x_room_during_excl"
DETAIL:  Key (room, during)=(r1, [2026-02-03,2026-02-07)) conflicts with existing key (room, during)=(r1, [2026-02-01,2026-02-05)).
ROLLBACK
```

```console runnable
$ psql -tA -F '|' -c "select room, during from ws_x"
r1|[2026-02-01,2026-02-05)
```

The detail line names both ranges and says which existing row the new one clashes with, which is more than any application-level check would have told you. Note the bracket notation in the stored value - a range written with those two dates includes the first and excludes the last, which is why two bookings that meet end to end do not overlap and are both accepted.

An exclusion constraint is the strongest answer to this shape of write skew. It needs no isolation level, no lock written by the application, and no cooperation from any code path, and it turns a rule that used to live in a comment into a thing the database will not allow. The cost is a GiST index, which is bigger and slower to update than a B-tree and which has its own module in [[the-other-index-types]], and the requirement that the rule be expressible as a set of operators over columns.

## MySQL locks the gap

Everything in the PostgreSQL half of this lesson about locking reads rested on one fact: a locking read locks the rows it returned, and nothing else. In InnoDB that is not true, and it changes the available answers.

```console runnable
$ mysql learner -N -B -e "create table ws_mm (id int primary key, room int, day int, key rd (room, day)) engine=innodb; insert into ws_mm values (1, 1, 1)" && echo created
created
```

```console runnable
$ mysql learner -N -B -e "select @@transaction_isolation"
REPEATABLE-READ
```

The level is the default, REPEATABLE-READ, which in PostgreSQL would be no protection at all against either shape in this lesson. Now the same experiment as before: one session holds a locking read over a range that matches nothing, and another inserts into it.

```console runnable
$ ((printf "begin;\nselect id from ws_mm where room = 1 and day = 5 for update;\n"; sleep 4; printf "commit;\n") | mysql learner -N -B > y1.log 2>&1) &
$ until mysql learner -N -B -e "select count(*) from information_schema.innodb_trx" | grep -qx 1; do sleep 0.1; done; T0=$(date +%s); mysql learner -N -B -e "insert into ws_mm values (2, 1, 5)"; T1=$(date +%s); echo "it waited at least three seconds: $((T1 - T0 >= 3))"
it waited at least three seconds: 1
```

```console runnable
$ wait; mysql learner -N -B -e "select count(*) from ws_mm"
2
```

It waited. The locking read matched no rows, and InnoDB locked the gap in the index where such a row would have gone - a next-key lock, which covers an index entry and the space before it. So the insert had to wait for the reading transaction to commit, and the phantom the PostgreSQL version allowed is not possible here.

That is why MySQL applications solve this shape with SELECT FOR UPDATE at the default level and rarely reach for SERIALIZABLE. It is also why the same code ported to PostgreSQL silently loses its protection, which is one of the genuinely dangerous differences between the two engines. The lock is on a gap in an index, so the index matters: without a usable index on the columns in the WHERE clause, InnoDB locks far more than the gap you had in mind, up to every gap in the table.

The protection comes from the locking read and not from the level.

```console runnable
$ ((printf "begin;\nselect id from ws_mm where room = 1 and day = 6;\n"; sleep 4; printf "commit;\n") | mysql learner -N -B > y2.log 2>&1) &
$ until mysql learner -N -B -e "select count(*) from information_schema.innodb_trx" | grep -qx 1; do sleep 0.1; done; T0=$(date +%s); mysql learner -N -B -e "insert into ws_mm values (3, 1, 6)"; T1=$(date +%s); echo "it waited at least three seconds: $((T1 - T0 >= 3))"
it waited at least three seconds: 0
```

```console runnable
$ wait; mysql learner -N -B -e "select count(*) from ws_mm"
3
```

No wait. The same query without the two extra words is a plain consistent read, takes no locks of any kind, and the insert goes straight past it. So on MySQL the booking logic is safe if it says FOR UPDATE and unsafe if it does not, with no error either way to tell you which you wrote.

## SQLite decides it at BEGIN

```console runnable
$ sqlite3 ws.db "pragma journal_mode=wal; create table b (id integer primary key, room text, day text);"
wal
```

The default transaction form reads first and becomes a writer later, which is the situation the previous lesson ended on. For write skew it produces the same refusal.

```console runnable
$ ((printf "begin;\nselect count(*) from b where room = 'r1' and day = '2026-01-01';\n.system touch d1\n.system sleep 3\ninsert into b (room, day) select 'r1', '2026-01-01' where (select count(*) from b where room = 'r1' and day = '2026-01-01') = 0;\ncommit;\n") | sqlite3 -cmd ".timeout 5000" ws.db > s1.log 2>&1) &
$ until [ -f d1 ]; do sleep 0.1; done; printf "begin;\nselect count(*) from b where room = 'r1' and day = '2026-01-01';\ninsert into b (room, day) select 'r1', '2026-01-01' where (select count(*) from b where room = 'r1' and day = '2026-01-01') = 0;\ncommit;\n" | sqlite3 -cmd ".timeout 5000" ws.db
0
```

```console runnable
$ wait; cat s1.log
0
Runtime error near line 5: database is locked (5)
```

```console runnable
$ sqlite3 ws.db "select count(*) from b"
1
```

One booking, and the losing transaction was refused rather than allowed to double-book. SQLite will not let a transaction that has been reading since before another commit become a writer, and that is enough to stop write skew between two read-then-write transactions - not because it analysed anything, but because it declines the whole situation.

The refusal is not a graceful fix, though. It arrives as the same locked message every other SQLite write refusal uses, no busy timeout helps it, and the only recovery is to roll back and run the transaction again from the start. The graceful version is to say at the beginning that this transaction intends to write.

```console runnable
$ sqlite3 ws.db "delete from b" && echo cleared
cleared
```

```console runnable
$ ((printf "begin immediate;\n.system touch d2\nselect count(*) from b where room = 'r2' and day = '2026-01-01';\n.system sleep 3\ninsert into b (room, day) select 'r2', '2026-01-01' where (select count(*) from b where room = 'r2' and day = '2026-01-01') = 0;\ncommit;\n") | sqlite3 -cmd ".timeout 9000" ws.db > s2.log 2>&1) &
$ until [ -f d2 ]; do sleep 0.1; done; T0=$(date +%s); printf "begin immediate;\nselect count(*) from b where room = 'r2' and day = '2026-01-01';\ninsert into b (room, day) select 'r2', '2026-01-01' where (select count(*) from b where room = 'r2' and day = '2026-01-01') = 0;\ncommit;\n" | sqlite3 -cmd ".timeout 9000" ws.db; T1=$(date +%s); echo "it waited at least two seconds: $((T1 - T0 >= 2))"
1
it waited at least two seconds: 1
```

```console runnable
$ wait; cat s2.log
0
```

```console runnable
$ sqlite3 ws.db "select count(*) from b"
1
```

The second transaction waited at its BEGIN, read one rather than zero once it got in, and its conditional insert added nothing. One booking, no error, and no retry. In a database with one writer, BEGIN IMMEDIATE is the whole of the concurrency control - it is the locking read, the materialised conflict and the serializable level all at once, because there is only ever one transaction in a position to write.

```quiz
id: ws-not-a-lost-update
question: "Two transactions each read a two-row invariant and each write a different one of the rows, and the invariant ends up broken. Why is this not a lost update?"
options:
  - text: Nothing was overwritten - both writes survive and each row holds exactly what its writer intended
    correct: true
  - text: Because the two transactions were at different isolation levels
    correct: false
  - text: Because the writes were updates rather than inserts
    correct: false
  - text: It is a lost update - the second write overwrote the first transaction's view of the data
    correct: false
explain: "A lost update is a change that disappeared. Here both changes are present and both rows are individually correct. The damage is in the relationship between them, which no single row can be wrong about - and that is why the row-level fixes for a lost update do not apply."
```

```quiz
id: ws-repeatable-read
question: "The same pair is run at repeatable read instead of read committed. What changes?"
options:
  - text: Nothing - neither write lands on a row the other transaction changed, so there is nothing for the level to refuse
    correct: true
  - text: The second transaction gets a serialization failure, as it would for a lost update
    correct: false
  - text: The second transaction's read returns the first one's uncommitted value, so its check fails
    correct: false
  - text: The writes queue, so the second transaction re-reads the invariant and declines
    correct: false
explain: "Repeatable read protects a row you read from being written by someone else and then by you. It says nothing about a row you read and did not write, which is exactly the situation here. This is the anomaly that lives in the gap between tracking writes and tracking reads."
```

```quiz
id: ws-check-constraint
question: "Why can a CHECK constraint not enforce a rule about the sum of a column across rows?"
options:
  - text: A check is evaluated against one row, and a constraint able to read other rows would have to be re-checked whenever any of them changed
    correct: true
  - text: Because aggregates are not allowed in any constraint, though a trigger can do it safely
    correct: false
  - text: Because the sum would be computed from the transaction's snapshot rather than the committed data
    correct: false
  - text: It can, but only if the column is indexed
    correct: false
explain: "The server refuses the subquery outright. That is what pushes the rule out into the application as a query followed by a decision, which is the pattern write skew exploits."
```

```quiz
id: ws-for-update-aggregate
question: "What happens when you write SELECT sum(balance) FROM t FOR UPDATE?"
options:
  - text: An error - a locking read has to mark particular rows and an aggregate returns a summary rather than rows
    correct: true
  - text: It locks every row the aggregate read, which is what you wanted
    correct: false
  - text: It takes a table-level lock instead, since no individual rows can be identified
    correct: false
  - text: It works but locks nothing, so the lock is silently useless
    correct: false
explain: "The fix is to take the lock with a query that returns the rows - selecting the key column with FOR UPDATE and an ORDER BY so every transaction locks in the same order - and to compute the aggregate afterwards, when the lock is already held."
```

```quiz
id: ws-phantom-no-rows
question: "Two sessions run SELECT ... FOR UPDATE for a booking that does not exist, then both insert it. What does the locking read protect?"
options:
  - text: Nothing - it returned no rows, and a locking read on zero rows takes zero row locks
    correct: true
  - text: The range of rows matching the predicate, so the second insert waits
    correct: false
  - text: The index pages the query scanned, which conflicts with any insert into them
    correct: false
  - text: The whole table, because a predicate matching nothing cannot be narrowed to rows
    correct: false
explain: "FOR UPDATE marks rows that exist and has no opinion about rows that might be inserted later. Proving it is one experiment - hold a locking read over an empty range in one session and insert into it from another, and the insert does not wait at all."
```

```quiz
id: ws-materialising
question: "A booking service at read committed locks the room's row in a rooms table before counting and inserting bookings. What is the weakness?"
options:
  - text: It only works if every code path that writes a booking takes the same lock
    correct: true
  - text: The lock is released at the end of the statement, so it does not cover the insert
    correct: false
  - text: It cannot work at read committed, because the count is taken from a snapshot
    correct: false
  - text: Locking a row in another table has no effect on inserts into the bookings table
    correct: false
explain: "An importer, an admin tool or a new endpoint that inserts without locking the room is invisible to the sessions that do lock it. It is the same weakness as mixing isolation levels, in a different costume, and the same argument for pushing the rule into the schema instead."
```

```quiz
id: ws-unique-constraint
question: "A unique constraint on (room, day) is added, and the application still counts before inserting with no lock and no isolation level. What does the loser get?"
options:
  - text: SQLSTATE 23505, a duplicate key error naming the clashing key, at any isolation level
    correct: true
  - text: SQLSTATE 40001, which the application's retry loop will handle
    correct: false
  - text: Nothing - the constraint is checked at commit time and the second commit silently does nothing
    correct: false
  - text: A lock wait, after which its insert succeeds because the count was taken earlier
    correct: false
explain: "The second insert blocks on the first one's uninserted index entry, waits for the commit and then finds it present. It is the only fix here that needs no cooperation from application code - and the code is not 40001, so a retry loop must treat it differently: somebody else already did this."
```

```quiz
id: ws-exclusion
question: "The rule becomes no two bookings for a room may overlap in time. Why can a unique constraint not express it?"
options:
  - text: There is no value to compare for equality - two different ranges can still clash, which needs an overlap operator
    correct: true
  - text: Because ranges cannot be indexed
    correct: false
  - text: Because a unique constraint can only cover a single column
    correct: false
  - text: It can, if both the start and the end of the range are included in the constraint
    correct: false
explain: "An EXCLUDE constraint takes an operator per column - equality on the room and overlap on the range - and refuses a row for which all of them hold against an existing row. The cost is a GiST index and the requirement that the rule be expressible as operators over columns."
```

```quiz
id: ws-mysql-gap
question: "The same locking read over an empty range, in InnoDB at its default level, with another session inserting into that range. What happens and why?"
options:
  - text: The insert waits, because InnoDB locks the gap in the index where such a row would go
    correct: true
  - text: The insert goes straight through, exactly as in PostgreSQL
    correct: false
  - text: The insert fails immediately with a lock error rather than waiting
    correct: false
  - text: The insert waits only if the transaction is at SERIALIZABLE
    correct: false
explain: "Next-key locking covers an index entry and the space before it, so MySQL applications solve this shape with FOR UPDATE at the default level and rarely need SERIALIZABLE. The same code ported to PostgreSQL silently loses that protection, which is one of the genuinely dangerous differences between the two."
```

```mistakes
- mistake: Reaching for repeatable read because it stopped the lost update.
  fix: It changes nothing here. Neither write lands on a row the other changed, so there is nothing for the level to refuse. Serializable is the level that notices.
- mistake: Writing a CHECK constraint with a subquery to enforce a rule across rows.
  fix: The server refuses it. Use an exclusion or unique constraint if the rule can be expressed that way, and otherwise a lock or the serializable level.
- mistake: Locking with SELECT sum(...) FOR UPDATE.
  fix: That is an error. Lock with a query that returns the rows, ordered so every transaction locks in the same order, then compute the aggregate with the lock held.
- mistake: Taking a locking read on a predicate that matches nothing and assuming the gap is protected.
  fix: In PostgreSQL it locks nothing at all and a concurrent insert does not wait. Materialise the conflict on a row that exists, add a constraint, or use serializable.
- mistake: Locking rows in different orders in different code paths.
  fix: Two transactions locking the same rows in opposite orders deadlock. Order the locking read by the key.
- mistake: Materialising the conflict in the main code path and leaving an importer or admin tool that writes without the lock.
  fix: The invariant is only as strong as the least careful writer. A schema constraint is the version no code path can skip.
- mistake: Treating a duplicate key error as a serialization failure and retrying the transaction.
  fix: 23505 means somebody else already did this, so the request is finished. Only 40001 means try again.
- mistake: Expecting a unique constraint to prevent overlapping ranges.
  fix: Equality cannot express overlap. Use EXCLUDE with the overlap operator, which needs the btree_gist extension for the equality column.
- mistake: Porting MySQL booking code that relies on SELECT FOR UPDATE to PostgreSQL unchanged.
  fix: InnoDB's next-key locks protect the gap and PostgreSQL's row locks do not. The ported code loses its protection with no error to say so.
- mistake: Using a plain BEGIN in SQLite for a transaction that checks a rule and then writes.
  fix: It will be refused with a locked message once another transaction commits first. BEGIN IMMEDIATE with a busy timeout turns the refusal into a wait.
```

## Practice

```task
id: xw-the-invariant
title: One rule, two rows, three levels
goal: |
  Work in `/home/learner/lab/ws-lab/one`. The table `xw_a (id int primary key, balance int)` holds two
  rows of a hundred each, and the rule is that the two balances together must not go below zero.

  Run two transactions at read committed that each read the combined balance, pause while the other is
  also reading, and then take a hundred and fifty out of a different row each. Record the combined
  balance afterwards.

  Put both balances back to a hundred and run the same pair at repeatable read. Record the combined
  balance afterwards.

  Put both balances back and run the same pair at serializable, keeping the second transaction's
  output. Record the line that starts with the word ERROR, and the combined balance afterwards.

  Write four files:

  - `rc.txt`: one line, the combined balance after the read committed pair.
  - `rr.txt`: one line, the combined balance after the repeatable read pair.
  - `err.txt`: one line, the ERROR line from the second serializable transaction.
  - `ss.txt`: one line, the combined balance after the serializable pair.
folder: /home/learner/lab/ws-lab/one
setup: |
  mkdir -p /home/learner/lab/ws-lab/one
  rm -f /home/learner/lab/ws-lab/one/*.txt /home/learner/lab/ws-lab/one/*.log
  psql -q -c "DROP TABLE IF EXISTS xw_a" -c "create table xw_a (id int primary key, balance int)" -c "insert into xw_a values (1, 100), (2, 100)" 2>/dev/null
hints:
  - 'Background both transactions and poll pg_stat_activity for two sessions in the idle in transaction state, so both have read before either writes.'
  - 'Give the two transactions different pauses so the first commits while the second is still waiting.'
  - 'The error line starts at the beginning of the line, so grep for a pattern anchored with a caret.'
checks:
  - name: Read committed allowed both withdrawals
    run: cd /home/learner/lab/ws-lab/one && test -s rc.txt && cat rc.txt
    expect: |
      -100
  - name: Repeatable read allowed them as well
    run: cd /home/learner/lab/ws-lab/one && test -s rr.txt && cat rr.txt
    expect: |
      -100
  - name: Serializable cancelled the second transaction
    run: cd /home/learner/lab/ws-lab/one && test -s err.txt && cat err.txt
    expect: |
      ERROR:  could not serialize access due to read/write dependencies among transactions
  - name: The rule held at serializable
    run: cd /home/learner/lab/ws-lab/one && test -s ss.txt && cat ss.txt
    expect: |
      50
solution: |
  cd /home/learner/lab/ws-lab/one
  ((printf "BEGIN;\nselect sum(balance) from xw_a;\n"; sleep 4; printf "update xw_a set balance = balance - 150 where id = 1;\nCOMMIT;\n") | psql -q -tA > /dev/null 2>&1) &
  ((printf "BEGIN;\nselect sum(balance) from xw_a;\n"; sleep 8; printf "update xw_a set balance = balance - 150 where id = 2;\nCOMMIT;\n") | psql -q -tA > /dev/null 2>&1) &
  until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 2; do sleep 0.1; done
  wait
  psql -tAc "select sum(balance) from xw_a" > rc.txt
  psql -q -c "update xw_a set balance = 100"
  ((printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\nselect sum(balance) from xw_a;\n"; sleep 4; printf "update xw_a set balance = balance - 150 where id = 1;\nCOMMIT;\n") | psql -q -tA > /dev/null 2>&1) &
  ((printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\nselect sum(balance) from xw_a;\n"; sleep 8; printf "update xw_a set balance = balance - 150 where id = 2;\nCOMMIT;\n") | psql -q -tA > /dev/null 2>&1) &
  until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 2; do sleep 0.1; done
  wait
  psql -tAc "select sum(balance) from xw_a" > rr.txt
  psql -q -c "update xw_a set balance = 100"
  ((printf "BEGIN ISOLATION LEVEL SERIALIZABLE;\nselect sum(balance) from xw_a;\n"; sleep 4; printf "update xw_a set balance = balance - 150 where id = 1;\nCOMMIT;\n") | psql -q -tA > /dev/null 2>&1) &
  ((printf "BEGIN ISOLATION LEVEL SERIALIZABLE;\nselect sum(balance) from xw_a;\n"; sleep 8; printf "update xw_a set balance = balance - 150 where id = 2;\nCOMMIT;\n") | psql -tA > s2.log 2>&1) &
  until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 2; do sleep 0.1; done
  wait
  grep -E "^ERROR" s2.log > err.txt
  psql -tAc "select sum(balance) from xw_a" > ss.txt
  cat rc.txt rr.txt err.txt ss.txt
```

```task
id: xw-no-row-to-lock
title: The booking that is not there yet
goal: |
  Work in `/home/learner/lab/ws-lab/two`. The table `xw_b (id int primary key, room text, day date)` is
  empty, and the rule is one booking per room per day.

  Run two transactions that each count the bookings for room r1 on 2026-03-01, pause while the other
  is also counting, and then insert a booking with a different id each. Record how many rows the table
  holds afterwards.

  Empty the table and run the same pair again, this time with a locking read in place of the count -
  select the id column for the same room and day with FOR UPDATE. Record how many rows the table holds
  afterwards.

  Empty the table and run the first pair again at serializable, keeping the second transaction's
  output. Record the ERROR line, and how many rows the table holds afterwards.

  Write four files:

  - `both.txt`: one line, the row count after the first pair.
  - `locked.txt`: one line, the row count after the pair that used a locking read.
  - `err.txt`: one line, the ERROR line from the second serializable transaction.
  - `one.txt`: one line, the row count after the serializable pair.
folder: /home/learner/lab/ws-lab/two
setup: |
  mkdir -p /home/learner/lab/ws-lab/two
  rm -f /home/learner/lab/ws-lab/two/*.txt /home/learner/lab/ws-lab/two/*.log
  psql -q -c "DROP TABLE IF EXISTS xw_b" -c "create table xw_b (id int primary key, room text, day date)" 2>/dev/null
hints:
  - 'A locking read that returns no rows takes no row locks, so expect the second pair to behave exactly like the first.'
  - 'Use different ids in the two transactions, so that nothing but the rule stops the second insert.'
  - 'Poll for two sessions in the idle in transaction state before letting either one write.'
checks:
  - name: Both bookings were accepted
    run: cd /home/learner/lab/ws-lab/two && test -s both.txt && cat both.txt
    expect: |
      2
  - name: The locking read protected nothing
    run: cd /home/learner/lab/ws-lab/two && test -s locked.txt && cat locked.txt
    expect: |
      2
  - name: Serializable cancelled the second transaction
    run: cd /home/learner/lab/ws-lab/two && test -s err.txt && cat err.txt
    expect: |
      ERROR:  could not serialize access due to read/write dependencies among transactions
  - name: Only one booking survived at serializable
    run: cd /home/learner/lab/ws-lab/two && test -s one.txt && cat one.txt
    expect: |
      1
solution: |
  cd /home/learner/lab/ws-lab/two
  ((printf "BEGIN;\nselect count(*) from xw_b where room = 'r1' and day = '2026-03-01';\n"; sleep 4; printf "insert into xw_b values (1, 'r1', '2026-03-01');\nCOMMIT;\n") | psql -q -tA > /dev/null 2>&1) &
  ((printf "BEGIN;\nselect count(*) from xw_b where room = 'r1' and day = '2026-03-01';\n"; sleep 8; printf "insert into xw_b values (2, 'r1', '2026-03-01');\nCOMMIT;\n") | psql -q -tA > /dev/null 2>&1) &
  until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 2; do sleep 0.1; done
  wait
  psql -tAc "select count(*) from xw_b" > both.txt
  psql -q -c "delete from xw_b"
  ((printf "BEGIN;\nselect id from xw_b where room = 'r1' and day = '2026-03-01' for update;\n"; sleep 4; printf "insert into xw_b values (1, 'r1', '2026-03-01');\nCOMMIT;\n") | psql -q -tA > /dev/null 2>&1) &
  ((printf "BEGIN;\nselect id from xw_b where room = 'r1' and day = '2026-03-01' for update;\n"; sleep 8; printf "insert into xw_b values (2, 'r1', '2026-03-01');\nCOMMIT;\n") | psql -q -tA > /dev/null 2>&1) &
  until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 2; do sleep 0.1; done
  wait
  psql -tAc "select count(*) from xw_b" > locked.txt
  psql -q -c "delete from xw_b"
  ((printf "BEGIN ISOLATION LEVEL SERIALIZABLE;\nselect count(*) from xw_b where room = 'r1' and day = '2026-03-01';\n"; sleep 4; printf "insert into xw_b values (1, 'r1', '2026-03-01');\nCOMMIT;\n") | psql -q -tA > /dev/null 2>&1) &
  ((printf "BEGIN ISOLATION LEVEL SERIALIZABLE;\nselect count(*) from xw_b where room = 'r1' and day = '2026-03-01';\n"; sleep 8; printf "insert into xw_b values (2, 'r1', '2026-03-01');\nCOMMIT;\n") | psql -tA > p2.log 2>&1) &
  until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 2; do sleep 0.1; done
  wait
  grep -E "^ERROR" p2.log > err.txt
  psql -tAc "select count(*) from xw_b" > one.txt
  cat both.txt locked.txt err.txt one.txt
```

```task
id: xw-hand-it-to-the-server
title: Constraints, a gap lock and a refusal
goal: |
  Work in `/home/learner/lab/ws-lab/three`. There is a PostgreSQL table
  `xw_u (room text, day date, unique (room, day))`, a PostgreSQL table
  `xw_x (room text, during daterange, exclude using gist (room with =, during with &&))`, a MySQL table
  `xw_mm (id int primary key, room int, day int, key rd (room, day))` holding one row, and no SQLite
  database yet.

  Run two transactions that each count the bookings in `xw_u` for room r1 on 2026-04-01 and then insert
  that booking, with no lock and no isolation level. Record the ERROR line the loser produced.

  Do the same against `xw_x` with two overlapping date ranges for room r1 - one covering the first to
  the fifth of May 2026 and one the third to the seventh. Record the ERROR line the loser produced.

  In MySQL, hold a locking read in one session over room 1 and day 5, which matches no row, and from
  another session insert exactly that row. Record whether the insert had to wait at least three seconds.

  Create a SQLite database in write-ahead logging mode with a bookings table. Open a transaction with
  the default form that counts the bookings for one room and day and then pauses; while it pauses,
  insert that booking to completion from another connection; then let the first transaction try its own
  insert. Record the error it produced.

  Write four files:

  - `unique.txt`: one line, the ERROR line from the duplicate insert.
  - `excl.txt`: one line, the ERROR line from the overlapping insert.
  - `gap.txt`: one line, 1 if the MySQL insert waited at least three seconds and 0 if not.
  - `sqlite.txt`: one line, the error the deferred SQLite transaction produced.
folder: /home/learner/lab/ws-lab/three
setup: |
  mkdir -p /home/learner/lab/ws-lab/three
  rm -f /home/learner/lab/ws-lab/three/*.txt /home/learner/lab/ws-lab/three/*.log /home/learner/lab/ws-lab/three/xw.db /home/learner/lab/ws-lab/three/xw.db-wal /home/learner/lab/ws-lab/three/xw.db-shm /home/learner/lab/ws-lab/three/ready
  psql -q -c "create extension if not exists btree_gist" -c "DROP TABLE IF EXISTS xw_u" -c "DROP TABLE IF EXISTS xw_x" -c "create table xw_u (room text, day date, unique (room, day))" -c "create table xw_x (room text, during daterange, exclude using gist (room with =, during with &&))" 2>/dev/null
  mysql learner -N -B -e "drop table if exists xw_mm; create table xw_mm (id int primary key, room int, day int, key rd (room, day)) engine=innodb; insert into xw_mm values (1, 1, 1)" 2>/dev/null
hints:
  - 'The two constraint errors are the only output worth keeping from the losing transaction, and both lines start at the beginning of the line.'
  - 'Poll information_schema.innodb_trx for one open transaction before timing the MySQL insert.'
  - 'Have the SQLite script touch a file after its count so the other connection knows when to start.'
checks:
  - name: The unique constraint refused the second booking
    run: cd /home/learner/lab/ws-lab/three && test -s unique.txt && cat unique.txt
    expect: |
      ERROR:  duplicate key value violates unique constraint "xw_u_room_day_key"
  - name: The exclusion constraint refused the overlap
    run: cd /home/learner/lab/ws-lab/three && test -s excl.txt && cat excl.txt
    expect: |
      ERROR:  conflicting key value violates exclusion constraint "xw_x_room_during_excl"
  - name: InnoDB locked the gap and the insert waited
    run: cd /home/learner/lab/ws-lab/three && test -s gap.txt && cat gap.txt
    expect: |
      1
  - name: SQLite refused the deferred transaction's insert
    run: cd /home/learner/lab/ws-lab/three && test -s sqlite.txt && cat sqlite.txt
    match: 'Runtime error near line [0-9]+: database is locked \(5\)'
solution: |
  cd /home/learner/lab/ws-lab/three
  ((printf "BEGIN;\nselect count(*) from xw_u where room = 'r1' and day = '2026-04-01';\n"; sleep 4; printf "insert into xw_u values ('r1', '2026-04-01');\nCOMMIT;\n") | psql -q -tA > /dev/null 2>&1) &
  ((printf "BEGIN;\nselect count(*) from xw_u where room = 'r1' and day = '2026-04-01';\n"; sleep 8; printf "insert into xw_u values ('r1', '2026-04-01');\nCOMMIT;\n") | psql -tA > u2.log 2>&1) &
  until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 2; do sleep 0.1; done
  wait
  grep -E "^ERROR" u2.log > unique.txt
  ((printf "BEGIN;\nselect count(*) from xw_x where room = 'r1' and during && daterange('2026-05-01', '2026-05-05');\n"; sleep 4; printf "insert into xw_x values ('r1', daterange('2026-05-01', '2026-05-05'));\nCOMMIT;\n") | psql -q -tA > /dev/null 2>&1) &
  ((printf "BEGIN;\nselect count(*) from xw_x where room = 'r1' and during && daterange('2026-05-03', '2026-05-07');\n"; sleep 8; printf "insert into xw_x values ('r1', daterange('2026-05-03', '2026-05-07'));\nCOMMIT;\n") | psql -tA > x2.log 2>&1) &
  until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 2; do sleep 0.1; done
  wait
  grep -E "^ERROR" x2.log > excl.txt
  ((printf "begin;\nselect id from xw_mm where room = 1 and day = 5 for update;\n"; sleep 4; printf "commit;\n") | mysql learner -N -B > y1.log 2>&1) &
  until mysql learner -N -B -e "select count(*) from information_schema.innodb_trx" | grep -qx 1; do sleep 0.1; done; T0=$(date +%s); mysql learner -N -B -e "insert into xw_mm values (2, 1, 5)"; T1=$(date +%s); echo $((T1 - T0 >= 3)) > gap.txt
  wait
  sqlite3 xw.db "pragma journal_mode=wal; create table b (id integer primary key, room text, day text);" > /dev/null
  ((printf "begin;\nselect count(*) from b where room = 'r1' and day = '2026-04-01';\n.system touch ready\n.system sleep 3\ninsert into b (room, day) select 'r1', '2026-04-01' where (select count(*) from b where room = 'r1' and day = '2026-04-01') = 0;\ncommit;\n") | sqlite3 -cmd ".timeout 5000" xw.db > s.log 2>&1) &
  until [ -f ready ]; do sleep 0.1; done; sqlite3 -cmd ".timeout 5000" xw.db "insert into b (room, day) values ('r1', '2026-04-01')"
  wait
  grep "database is locked" s.log > sqlite.txt
  cat unique.txt excl.txt gap.txt sqlite.txt
```
