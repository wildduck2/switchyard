---
id: serializable
title: "Serializable"
summary: "Serializable is the level at which the server promises that whatever your transactions did concurrently, the result is one you could have got by running them one after another. It keeps that promise by watching what every transaction reads as well as what it writes, and cancelling one of them when the pattern of reads and writes could not have happened in any serial order. This lesson builds the anomaly that repeatable read allows and serializable catches, reads the error and the reason code the server prints, finds the predicate locks it is holding while it watches, shows the read-only transaction that can never be cancelled and the one transaction at a lower level that defeats the whole scheme, and ends with the same two transactions in MySQL and SQLite, which stop them by waiting rather than by watching."
minutes: 50
objectives:
  - Build a pair of transactions that both commit at repeatable read and break an invariant neither one can see
  - Run the same pair at serializable and read the error, its reason code and its hint
  - Find the predicate locks a serializable transaction holds, and see the granularity change with the plan
  - Use a read-only deferrable transaction and explain what it waits for and why it cannot be cancelled
  - Show that one transaction at a lower level removes the guarantee for everyone
  - Write a retry loop whose second attempt sees the other transaction's work
  - Contrast MySQL, which gets the same outcome through a deadlock, and SQLite, which gets it through one writer
sources:
  - title: "PostgreSQL serializable isolation"
    url: https://www.postgresql.org/docs/18/transaction-iso.html#XACT-SERIALIZABLE
  - title: "PostgreSQL enforcing consistency with serializable transactions"
    url: https://www.postgresql.org/docs/18/applevel-consistency.html#SERIALIZABLE-CONSISTENCY
resources:
  - kind: reference
    title: "PostgreSQL pg_locks"
    url: https://www.postgresql.org/docs/18/view-pg-locks.html
  - kind: reference
    title: "PostgreSQL lock management settings"
    url: https://www.postgresql.org/docs/18/runtime-config-locks.html
  - kind: reference
    title: "MySQL InnoDB deadlocks"
    url: https://dev.mysql.com/doc/refman/8.4/en/innodb-deadlocks.html
  - kind: reference
    title: "SQLite isolation"
    url: https://www.sqlite.org/isolation.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

The previous lesson's failure had a shape to it. One transaction read a row, another transaction wrote that same row, and the first one was told its snapshot was out of date when it tried to write the row it had read. The overlap was a single row, and the server noticed because a row carries its versions with it.

This lesson is about the failure that has no overlapping row. Two transactions read the same set of rows, each writes a different row, and nothing either of them writes was read by the other. At repeatable read both commit, because neither one's write landed on anything that changed. And yet the database ends up in a state that neither transaction would have produced if it had run on its own. The usual name for it is write skew, and it is the reason the serializable level exists.

Serializable keeps a promise the other levels do not make: whatever ran concurrently, the committed result is one that some serial order of those same transactions would have produced. To keep it, the server has to track reads, not just writes - it has to remember which rows a transaction looked at, so it can tell when someone else changed the answer afterwards. That tracking is visible, it is measurable, and it has a cost. The whole lesson is that promise, that machinery, and the error it produces when the promise cannot be kept.

## A rule two transactions can break between them

The scenario is the smallest real one there is. A doctors table, with a flag for who is on call, and a rule nobody enforces in the schema - at least one person must be on call.

```console runnable
$ mkdir -p /home/learner/lab/ss-lab && cd /home/learner/lab/ss-lab && rm -f *.log *.txt r1 r2 ss.db ss.db-wal ss.db-shm && psql -q -c "DROP TABLE IF EXISTS ss_d" -c "DROP TABLE IF EXISTS ss_b" -c "DROP TABLE IF EXISTS ss_r" 2>/dev/null; mysql learner -N -B -e "drop table if exists ss_m" 2>/dev/null; echo ready
ready
```

Two people, both on call.

```console runnable
$ psql -q -c "create table ss_d (id int primary key, name text, on_call boolean)" -c "insert into ss_d values (1, 'alice', true), (2, 'bruno', true)" && psql -tA -F '|' -c "select id, name, on_call from ss_d order by id"
1|alice|t
2|bruno|t
```

The rule, written as the query any application would write before letting someone go off call.

```console runnable
$ psql -tAc "select count(*) from ss_d where on_call"
2
```

Two is more than one, so either of them may take themselves off call. That is the logic: count, check the count is greater than one, write. Run it twice at once and the two counts are both taken before either write lands.

Both transactions are backgrounded so that their reads happen together and their writes happen four seconds apart. The first runs its read, sleeps four seconds, takes alice off call and commits. The second runs its read at the same moment, sleeps eight seconds, takes bruno off call and commits. Both are at repeatable read, the level the previous lesson spent its time on.

```console runnable
$ ((printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\nselect count(*) from ss_d where on_call;\n"; sleep 4; printf "update ss_d set on_call = false where id = 1;\nCOMMIT;\n") | psql -tA > a1.log 2>&1) &
$ ((printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\nselect count(*) from ss_d where on_call;\n"; sleep 8; printf "update ss_d set on_call = false where id = 2;\nCOMMIT;\n") | psql -tA > a2.log 2>&1) &
$ until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 2; do sleep 0.1; done; echo "both have read"
both have read
```

The poll is the part that makes this reproducible. It waits until two sessions are sitting in the idle in transaction state, which is what a session looks like after it has run a statement inside a transaction and is waiting for the next one. When it returns, both transactions have taken their snapshots and both have read the count. Nothing has been written yet.

The first transaction's log.

```console runnable
$ wait; cat a1.log
BEGIN
2
UPDATE 1
COMMIT
```

It read two, decided that was enough, wrote one row and committed. Every step of that is correct.

The second transaction's log.

```console runnable
$ cat a2.log
BEGIN
2
UPDATE 1
COMMIT
```

Identical, and also correct in every step. It read two, decided that was enough, wrote a different row and committed. No error. No lock contention worth mentioning - the two updates touched different rows, so neither one waited for the other.

And the table.

```console runnable
$ psql -tA -F '|' -c "select count(*) filter (where on_call) as on_call, count(*) as total from ss_d"
0|2
```

Nobody is on call. Two transactions, each of which checked the rule and found it satisfied, each of which was told its commit succeeded, and the rule is broken. There is no serial order that produces this: run the first alone and it commits with one person left on call, then run the second and its count reads one, which is not greater than one, so it does not write. Run them in the other order and you get the mirror image. One write in either order; two writes in neither.

This is the anomaly. Note what it is not. It is not a lost update - no write was overwritten, and both writes are still there. It is not a dirty read or a non-repeatable read - every read in both transactions returned a correct, committed, consistent snapshot. Each transaction is individually flawless. The damage is in the pair.

## The same pair, one word different

Put everyone back on call.

```console runnable
$ psql -q -c "update ss_d set on_call = true" && psql -tAc "select count(*) from ss_d where on_call"
2
```

Now run exactly the same two transactions, with SERIALIZABLE in place of REPEATABLE READ and nothing else changed.

```console runnable
$ ((printf "BEGIN ISOLATION LEVEL SERIALIZABLE;\nselect count(*) from ss_d where on_call;\n"; sleep 4; printf "update ss_d set on_call = false where id = 1;\nCOMMIT;\n") | psql -tA > b1.log 2>&1) &
$ ((printf "BEGIN ISOLATION LEVEL SERIALIZABLE;\nselect count(*) from ss_d where on_call;\n"; sleep 8; printf "update ss_d set on_call = false where id = 2;\nCOMMIT;\n") | psql -tA > b2.log 2>&1) &
$ until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 2; do sleep 0.1; done; echo "both have read"
both have read
```

The first one is untouched by the change.

```console runnable
$ wait; cat b1.log
BEGIN
2
UPDATE 1
COMMIT
```

The second one is not.

```console runnable
$ cat b2.log
BEGIN
2
ERROR:  could not serialize access due to read/write dependencies among transactions
DETAIL:  Reason code: Canceled on identification as a pivot, during write.
HINT:  The transaction might succeed if retried.
ROLLBACK
```

Read where the error landed. There is no UPDATE 1 line above it, which means the statement that failed is the update itself, not the commit. The server did not wait until commit time to work this out. At the moment the second transaction tried to write, the server already knew that this transaction had read rows another transaction had since written, and was now writing rows that other transaction had read - and that pattern has no serial equivalent. So it cancelled this one.

The message is the one to learn by sight. It is not about a row being out of date, the way the repeatable read error was. It is about dependencies between transactions, which is a statement about the pair rather than about any row.

```console runnable
$ psql -tAc "select count(*) from ss_d where on_call"
1
```

One person on call. That is a state a serial order produces - the first transaction ran, the second did not. The rule held, and it held without a single line of application code mentioning it.

## The detail line and the code

The detail line in the previous output is worth having in a form you can match on. Set verbose output in the losing session and keep only the three lines the server attaches to the failure.

```console runnable
$ psql -q -c "update ss_d set on_call = true" && echo reset
reset
```

```console runnable
$ ((printf "BEGIN ISOLATION LEVEL SERIALIZABLE;\nselect count(*) from ss_d where on_call;\n"; sleep 4; printf "update ss_d set on_call = false where id = 1;\nCOMMIT;\n") | psql -q -tA > /dev/null 2>&1) &
$ ((printf "\\\\set VERBOSITY verbose\nBEGIN ISOLATION LEVEL SERIALIZABLE;\nselect count(*) from ss_d where on_call;\n"; sleep 8; printf "update ss_d set on_call = false where id = 2;\nCOMMIT;\n") | psql -tA 2>&1 | grep -E "^(ERROR|DETAIL|HINT)" > c1.log) &
$ until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 2; do sleep 0.1; done; echo "both have read"
both have read
```

```console runnable
$ wait; cat c1.log
ERROR:  40001: could not serialize access due to read/write dependencies among transactions
DETAIL:  Reason code: Canceled on identification as a pivot, during write.
HINT:  The transaction might succeed if retried.
```

The code is 40001, the same code the repeatable read conflict carried. That is deliberate and it is the single most useful fact in this lesson for anyone writing application code. A retry loop written for one of these levels works for the other, because the thing it keys on is the code, and the code says only this - the transaction failed for a concurrency reason and running it again may work. Whether the server reached that conclusion by comparing row versions or by analysing read and write dependencies is not something the application has to care about.

The detail line is the part that differs, and it is diagnostic rather than actionable. A pivot is a transaction sitting in the middle of a chain of dependencies, with one transaction it read behind and one transaction that read it ahead; cancelling the pivot is how the server breaks the chain. The words during write say when the server noticed. You will also see the same error with other reason codes, and none of them change what the application does about it.

The hint is unusually honest for an error hint. It says might. A retry of this transaction will re-read the count, find one person on call and decline to write, which is a successful transaction that did nothing - and that is the correct outcome, not a failure to retry properly.

## The same failure with inserts

Write skew does not need updates. Here is the same shape with nothing but inserts, which matters because an insert has no older version for anyone's snapshot to be out of date about - the mechanism from the previous lesson cannot possibly catch this.

A ledger with one row in it, and a rule that the total must not exceed some figure.

```console runnable
$ psql -q -c "create table ss_b (id int primary key, amount int)" -c "insert into ss_b values (1, 100)" && psql -tAc "select sum(amount) from ss_b"
100
```

Two transactions each read the total and each insert fifty.

```console runnable
$ ((printf "BEGIN ISOLATION LEVEL SERIALIZABLE;\nselect sum(amount) from ss_b;\n"; sleep 4; printf "insert into ss_b values (2, 50);\nCOMMIT;\n") | psql -tA > g1.log 2>&1) &
$ ((printf "BEGIN ISOLATION LEVEL SERIALIZABLE;\nselect sum(amount) from ss_b;\n"; sleep 8; printf "insert into ss_b values (3, 50);\nCOMMIT;\n") | psql -tA > g2.log 2>&1) &
$ until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 2; do sleep 0.1; done; echo "both have read"
both have read
```

```console runnable
$ wait; cat g1.log
BEGIN
100
INSERT 0 1
COMMIT
```

```console runnable
$ cat g2.log
BEGIN
100
ERROR:  could not serialize access due to read/write dependencies among transactions
DETAIL:  Reason code: Canceled on identification as a pivot, during write.
HINT:  The transaction might succeed if retried.
ROLLBACK
```

The same error, the same reason code, from a transaction whose only write was an insert of a row nobody else had ever seen. What the server tracked here was not a row but a predicate - the set of rows the aggregate read, which the other transaction's insert belongs to. That is why the mechanism is called predicate locking, and it is why this level can catch a phantom that no amount of row-version comparison would notice.

```console runnable
$ psql -tA -F '|' -c "select count(*) as rows, sum(amount) as total from ss_b"
2|150
```

Two rows and a hundred and fifty, which is what one of the two transactions running alone produces.

## What the server is holding while it watches

The tracking is not free and it is not hidden. While a serializable transaction is open, the locks view has rows in it that no other level produces.

```console runnable
$ psql -q -c "update ss_d set on_call = true" && echo reset
reset
```

Open one serializable transaction that reads the table and then sits there for six seconds, and look at what it is holding.

```console runnable
$ ((printf "BEGIN ISOLATION LEVEL SERIALIZABLE;\nselect count(*) from ss_d where on_call;\n"; sleep 6; printf "COMMIT;\n") | psql -q -tA > /dev/null 2>&1) &
$ until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done; psql -tA -F '|' -c "select locktype, mode, granted from pg_locks where mode = 'SIReadLock' order by locktype"
relation|SIReadLock|t
```

One row, and three things worth reading in it. The mode is SIReadLock, which stands for serializable isolation read lock and is the only mode in that view that comes from this mechanism. The locktype is relation, meaning the whole table - the transaction read the table with a sequential scan, so the server has no finer unit than the table to remember. And granted is true, which is the important one: this is not a lock anything can wait on. Nothing blocks on an SIReadLock. It is a note the server keeps so that a later writer can be told it created a dependency, and the lock vocabulary is only being reused as a convenient place to keep it.

When the transaction ends, the note goes away.

```console runnable
$ wait; psql -tAc "select count(*) from pg_locks where mode = 'SIReadLock'"
0
```

## The granularity follows the plan

A relation-level note is the coarsest possible, and it makes every write to that table a potential dependency. On a table large enough to have an index worth using, the server keeps something finer. Build one with five thousand rows and analyse it so the planner knows what it has.

```console runnable
$ psql -q -c "create table ss_r (id int primary key, v int)" -c "insert into ss_r select g, g from generate_series(1, 5000) g" -c "vacuum analyze ss_r" && psql -tAc "select count(*) from ss_r"
5000
```

Now read eleven rows out of the five thousand, by a range on the primary key, which the planner will satisfy with an index scan.

```console runnable
$ ((printf "BEGIN ISOLATION LEVEL SERIALIZABLE;\nselect count(*) from ss_r where id between 10 and 20;\n"; sleep 6; printf "COMMIT;\n") | psql -q -tA > /dev/null 2>&1) &
$ until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done; psql -tA -F '|' -c "select locktype, count(*) from pg_locks where mode = 'SIReadLock' group by locktype order by locktype"
page|2
```

```console runnable
$ wait; echo done
done
```

Two page-level notes instead of one relation-level note, and no relation row at all. The transaction read a narrow range through an index, so the server remembers the index page the range was found on and the heap page the rows live on. A write to any other page of that table creates no dependency with this transaction at all.

That is the practical shape of the advice people give about serializable and indexes. The same query on a table with no usable index reads with a sequential scan, which means a relation-level note, which means every concurrent write to the table is a potential dependency, which means serialization failures between transactions that never touched the same row. Adding the index does not just make the query faster, it narrows what the transaction is recorded as having read.

The notes are kept in shared memory, so they are finite, and three settings bound them.

```console runnable
$ psql -tA -F '|' -c "select name, setting, context from pg_settings where name like 'max_pred_locks%' order by name"
max_pred_locks_per_page|2|sighup
max_pred_locks_per_relation|-2|sighup
max_pred_locks_per_transaction|64|postmaster
```

The last one is the budget, sixty-four notes per serializable transaction, and its context is postmaster for the same reason the prepared transaction limit was in [[transactions]] - it sizes a shared memory area at startup. The other two control escalation. When a transaction accumulates more than max_pred_locks_per_page tuple-level notes on one page it throws them away and keeps one page-level note instead, and when it accumulates too many page-level notes on one relation it throws those away and keeps one relation-level note. The negative value means the limit is derived rather than absolute - minus two means one half of max_pred_locks_per_transaction.

Escalation is how the mechanism stays inside its budget, and it is also how a transaction that reads a lot ends up with a relation-level note despite using an index. That is not an error, and nothing in the log announces it. It shows up as serialization failures between transactions you would not expect to conflict, in a workload whose reads got bigger.

## The transaction that can never be cancelled

A serializable transaction that only reads can still be the one cancelled, because it can still be the pivot in a chain. For a long report that would be an expensive way to find out. There is a form that cannot be, and a setting that names it.

```console runnable
$ psql -tAc "show default_transaction_deferrable"
off
```

Off by default, and like the isolation setting it can be asked for on the transaction itself. Both words are needed - read only on its own does not do it.

```console runnable
$ psql -tA -c "BEGIN ISOLATION LEVEL SERIALIZABLE READ ONLY DEFERRABLE" -c "show transaction_deferrable" -c "select count(*) from ss_d where on_call" -c "COMMIT"
BEGIN
on
2
COMMIT
```

Instant, because nothing else was running. The deferrable part only shows itself under concurrency. Open a serializable writer, let it take its snapshot, and then start the deferrable reader while the writer still has six seconds to go.

```console runnable
$ psql -q -c "update ss_d set on_call = true" && echo reset
reset
```

```console runnable
$ ((printf "BEGIN ISOLATION LEVEL SERIALIZABLE;\nselect count(*) from ss_d where on_call;\n"; sleep 6; printf "update ss_d set on_call = false where id = 1;\nCOMMIT;\n") | psql -q -tA > /dev/null 2>&1) &
$ until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done; T0=$(date +%s); psql -tA -c "BEGIN ISOLATION LEVEL SERIALIZABLE READ ONLY DEFERRABLE" -c "select count(*) from ss_d where on_call" -c "COMMIT"; T1=$(date +%s); echo "it waited at least four seconds: $((T1 - T0 >= 4))"
BEGIN
2
COMMIT
it waited at least four seconds: 1
```

The arithmetic at the end is there because an elapsed time is not a reproducible number and a comparison is. The reader blocked for as long as the writer had left, and then returned.

What it waited for is a snapshot it can be certain of. A deferrable transaction takes a snapshot and then waits until no concurrent read-write serializable transaction could make that snapshot unsafe to use. Once the writer committed there was nothing left that could, so the wait ended and the transaction ran its query on the snapshot it had been holding all along - which is why the answer is two rather than one. It is reporting the state of the database at the moment it started waiting, and that state is guaranteed to be a consistent one.

```console runnable
$ wait; psql -tAc "select count(*) from ss_d where on_call"
1
```

The writer's work is there, after the reader's answer stopped including it. The trade is explicit: a deferrable read-only transaction may block at the start, and in exchange it will never be cancelled and will never cause anyone else to be cancelled. That is what you want for a nightly report, an export, or any long read whose failure after twenty minutes would be worse than a wait of a few seconds at the beginning. It is the same reasoning as the exported snapshot in [[backup-and-restore]], from the other direction.

## One transaction at a lower level defeats it

This is the most important limitation of the level and the easiest one to walk into. The guarantee is a property of a set of transactions, not of one transaction. A transaction at serializable is only protected from transactions that are also at serializable, because the tracking requires both sides to be participating.

Put everyone back on call, and run the original pair with the first transaction at serializable and the second at read committed.

```console runnable
$ psql -q -c "update ss_d set on_call = true" && echo reset
reset
```

```console runnable
$ ((printf "BEGIN ISOLATION LEVEL SERIALIZABLE;\nselect count(*) from ss_d where on_call;\n"; sleep 4; printf "update ss_d set on_call = false where id = 1;\nCOMMIT;\n") | psql -tA > h1.log 2>&1) &
$ ((printf "BEGIN ISOLATION LEVEL READ COMMITTED;\nselect count(*) from ss_d where on_call;\n"; sleep 8; printf "update ss_d set on_call = false where id = 2;\nCOMMIT;\n") | psql -tA > h2.log 2>&1) &
$ until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 2; do sleep 0.1; done; echo "both have read"
both have read
```

```console runnable
$ wait; cat h1.log
BEGIN
2
UPDATE 1
COMMIT
```

```console runnable
$ cat h2.log
BEGIN
2
UPDATE 1
COMMIT
```

```console runnable
$ psql -tAc "select count(*) from ss_d where on_call"
0
```

Nobody on call, exactly as at repeatable read. The serializable transaction kept its own notes faithfully and was cancelled by nobody, because the transaction it needed to be checked against was not keeping any.

The consequence for a real system is blunt. Serializable is not something you can switch on for the one piece of code you are worried about. If the invariant matters, every transaction that reads or writes the tables it spans has to be at serializable, which in practice means setting it as the default for the role or in the connection options and leaving it alone. A single background job, migration script, or admin session running at the default level is a hole in the guarantee, and nothing will tell you it is there.

## Retrying

Because a serializable transaction can be cancelled, code at this level needs a retry loop, and it is the same loop as the previous lesson's. The important property is that the retry re-runs the reads, so the second attempt sees what the winner did.

```console runnable
$ psql -q -c "update ss_d set on_call = true" && echo reset
reset
```

The loop below writes the rule into the statement itself, as a predicate on the count, so that an attempt which should not write does not write. Five attempts at most, so a genuine problem does not spin forever.

```console runnable
$ ((printf "BEGIN ISOLATION LEVEL SERIALIZABLE;\nselect count(*) from ss_d where on_call;\n"; sleep 4; printf "update ss_d set on_call = false where id = 1;\nCOMMIT;\n") | psql -q -tA > /dev/null 2>&1) &
$ n=0; while [ $n -lt 5 ]; do n=$((n + 1)); out=$( (printf "BEGIN ISOLATION LEVEL SERIALIZABLE;\nselect count(*) from ss_d where on_call;\n"; sleep 6; printf "update ss_d set on_call = false where id = 2 and (select count(*) from ss_d where on_call) > 1;\nCOMMIT;\n") | psql -q -tA 2>&1 ); if printf '%s' "$out" | grep -q "could not serialize"; then echo "attempt $n: conflict, retrying"; else echo "attempt $n: committed"; break; fi; done
attempt 1: conflict, retrying
attempt 2: committed
```

```console runnable
$ wait; psql -tA -F '|' -c "select id, on_call from ss_d order by id"
1|f
2|t
```

Attempt one read two, tried to write, and was cancelled as the pivot. Attempt two started fresh, read one, found its predicate false and wrote nothing, and committed. The loop reported it committed, which it did, and the rule is intact.

Read the last two lines again, because they are the point of the whole lesson. Bruno is still on call. No application code checked the rule - the only thing protecting it was a predicate in the statement and a server that refused the first attempt. A transaction that committed without writing is a success at this level, and a retry loop that treats it as one is correct.

Three properties make this loop safe, and they are worth stating because loops that lack them are common. It re-runs everything, reads included, rather than re-sending the statement that failed - the state the failure was about is the whole transaction's snapshot and read set, so there is nothing a partial retry could fix. It is bounded, so a conflict that keeps recurring surfaces as an error rather than an endless loop. And it runs on a connection that has been rolled back, which is free here because each attempt is a new psql session, and is the most common thing people get wrong when the loop runs inside one long-lived connection, as the driver examples in [[from-application-code]] show.

## MySQL gets there by waiting

MySQL has a SERIALIZABLE level and it reaches the same outcome by an entirely different route. Build the same two rows.

```console runnable
$ mysql learner -N -B -e "create table ss_m (id int primary key, on_call int) engine=innodb; insert into ss_m values (1, 1), (2, 1)" && echo created
created
```

Then run the same pair.

```console runnable
$ ((printf "set transaction_isolation = 'SERIALIZABLE';\nbegin;\nselect count(*) from ss_m where on_call = 1;\n"; sleep 4; printf "update ss_m set on_call = 0 where id = 1;\ncommit;\n") | mysql learner -N -B > i1.log 2>&1) &
$ ((printf "set transaction_isolation = 'SERIALIZABLE';\nbegin;\nselect count(*) from ss_m where on_call = 1;\n"; sleep 8; printf "update ss_m set on_call = 0 where id = 2;\ncommit;\n") | mysql learner -N -B > i2.log 2>&1) &
$ until mysql learner -N -B -e "select count(*) from information_schema.innodb_trx" | grep -qx 2; do sleep 0.1; done; echo "both have read"
both have read
```

The poll is the MySQL equivalent of the activity view poll - the InnoDB transactions table has a row per open transaction, so two rows means both have begun and read.

```console runnable
$ wait; cat i1.log
2
```

```console runnable
$ cat i2.log
2
ERROR 1213 (40001) at line 4: Deadlock found when trying to get lock; try restarting transaction
```

```console runnable
$ mysql learner -N -B -e "select count(*) from ss_m where on_call = 1"
1
```

The right answer, by the wrong-looking message. SERIALIZABLE in InnoDB works by turning every plain select into a locking read, so the two counts did not take snapshots, they took shared locks on the rows they read. When each transaction then tried to upgrade its lock on a row the other one was holding, the result was a cycle, and the server broke it the way it breaks any lock cycle - by picking a victim and rolling it back with error 1213.

Two details are worth carrying away. The SQLSTATE in parentheses is 40001, the same code PostgreSQL used, so a retry loop keyed on the SQLSTATE rather than on the message or the error number is portable between them. And the mechanism is pessimistic rather than optimistic, which changes the performance shape completely - reads block writers and writers block readers, concurrent throughput falls away, and the failure you see under load is a lock wait timeout at least as often as a deadlock. PostgreSQL buys its guarantee with bookkeeping and occasional cancellations; MySQL buys the same guarantee with lock contention.

## SQLite has only one writer

SQLite answers the question before it is asked. Build the same table, in write-ahead logging mode so that the reader does not block the writer.

```console runnable
$ sqlite3 ss.db "pragma journal_mode=wal; create table d (id int primary key, on_call int); insert into d values (1, 1), (2, 1);"
wal
```

The readiness sentinel here is a file each script touches from inside itself, which is a real signal about where the script has got to rather than a guess about how fast the machine is.

```console runnable
$ ((printf "begin;\nselect count(*) from d where on_call = 1;\n.system touch r1\n.system sleep 4\nupdate d set on_call = 0 where id = 1;\ncommit;\n") | sqlite3 ss.db > j1.log 2>&1) &
$ ((printf "begin;\nselect count(*) from d where on_call = 1;\n.system touch r2\n.system sleep 8\nupdate d set on_call = 0 where id = 2;\ncommit;\n") | sqlite3 ss.db > j2.log 2>&1) &
$ until [ -f r1 ] && [ -f r2 ]; do sleep 0.1; done; echo "both have read"
both have read
```

```console runnable
$ wait; cat j1.log
2
```

```console runnable
$ cat j2.log
2
Runtime error near line 5: database is locked (5)
```

```console runnable
$ sqlite3 ss.db "select count(*) from d where on_call = 1"
1
```

The same outcome again, and the plainest reason of the three. Both transactions read two. The first one became a writer and committed. The second one then tried to become a writer, and a transaction that has been reading since before another transaction's commit cannot be allowed to write - its view of the database is older than the current state, so SQLite refuses, with the message it uses for every kind of write refusal. No busy timeout helps, because waiting cannot make a snapshot current. The only way forward is to roll back and start the whole transaction again, which is the same retry loop PostgreSQL needs, under a less helpful name.

Three engines, three mechanisms, one answer. The level matters more than the implementation: at this level, a transaction that reads and then writes has to be prepared to be told to start over.

```quiz
id: sz-what-write-skew-is
question: "Two transactions at repeatable read each read the same two rows, each update a different one of those rows, and both commit. Why does neither of them get a serialization failure?"
options:
  - text: Neither transaction wrote a row that had changed since its snapshot was taken, which is the only thing repeatable read checks
    correct: true
  - text: The rows were different, so no lock was contended and the server had nothing to detect
    correct: false
  - text: Repeatable read checks at commit time, and both commits arrived after the other transaction had finished
    correct: false
  - text: The updates were applied in the order the transactions began, which is a valid serial order
    correct: false
explain: "Repeatable read compares the row a write lands on with the version the transaction's snapshot shows. Both writes landed on rows that had not changed, so both are correct by that rule. The damage is in the combination of the two reads and the two writes, which that rule does not look at."
```

```quiz
id: sz-where-the-error-lands
question: "In the serializable run, the losing transaction's output shows BEGIN, the count, and then the error with no UPDATE line. What does that tell you?"
options:
  - text: The update statement itself failed; the server did not wait until COMMIT to detect the conflict
    correct: true
  - text: The update succeeded but its command tag was suppressed because the transaction later rolled back
    correct: false
  - text: The error came from the COMMIT, and psql prints commit errors before the preceding statement's tag
    correct: false
  - text: The update was never sent, because psql stops sending statements once a transaction is marked as doomed
    correct: false
explain: "The server had already recorded what this transaction read, and recognised at the moment of the write that the read and write dependencies with the other transaction had no serial equivalent. Detection can happen at commit time too, but here it happened during the write, which is what the reason code says."
```

```quiz
id: sz-the-code
question: "A retry loop was written for repeatable read and keys on SQLSTATE 40001. What happens when the same code runs at serializable?"
options:
  - text: It works unchanged, because the serialization failure at serializable carries the same 40001 code
    correct: true
  - text: It stops retrying, because the read/write dependency error has its own distinct SQLSTATE
    correct: false
  - text: It retries forever, because a serializable conflict recurs on every attempt
    correct: false
  - text: It needs an extra branch, because the serializable error is a FATAL rather than an ERROR
    correct: false
explain: "Both levels report their concurrency failures as 40001. That is what makes a single retry loop enough for both, and it is why application code should key on the code rather than on the message text or the detail line."
```

```quiz
id: sz-sireadlock
question: "A serializable transaction is holding a row in pg_locks with mode SIReadLock and granted true. What can block on it?"
options:
  - text: Nothing - it is a record of what the transaction read, not a lock anything waits for
    correct: true
  - text: Any writer touching the same relation, until the serializable transaction commits
    correct: false
  - text: Another serializable transaction reading the same rows, but not a read committed one
    correct: false
  - text: A DDL statement on that relation, which needs an exclusive lock and so must wait
    correct: false
explain: "SIReadLocks are notes kept in the lock manager because that is a convenient place to keep them. They are always granted and never waited on. Their purpose is to let the server notice later that a write created a dependency with a transaction that had read those rows."
```

```quiz
id: sz-granularity
question: "The same query reads eleven rows, once through an index scan and once through a sequential scan after the index is dropped. How does the predicate lock differ?"
options:
  - text: The index scan takes page-level locks on the pages it touched; the sequential scan takes one relation-level lock covering every write to the table
    correct: true
  - text: Both take one relation-level lock, since the predicate is the same in both cases
    correct: false
  - text: The index scan takes tuple-level locks on exactly eleven rows; the sequential scan takes page-level locks
    correct: false
  - text: The sequential scan takes no predicate lock at all, because it cannot describe which rows it read
    correct: false
explain: "The granularity follows the plan. A relation-level note makes every concurrent write to the table a potential dependency, which is why serializable workloads see conflicts between transactions that never touched the same row when a query loses its index."
```

```quiz
id: sz-escalation
question: "A serializable transaction's reads grow until it has accumulated more tuple-level predicate locks on one page than max_pred_locks_per_page allows. What happens?"
options:
  - text: The tuple-level locks are replaced by one page-level lock, silently, which widens what the transaction counts as having read
    correct: true
  - text: The transaction is cancelled with a serialization failure naming the setting
    correct: false
  - text: The statement fails with an out of shared memory error and the transaction is aborted
    correct: false
  - text: The extra locks are kept but no longer checked, so conflicts on those rows go undetected
    correct: false
explain: "Escalation keeps the mechanism inside its shared memory budget by trading precision for space. Nothing announces it. The symptom is serialization failures appearing between transactions that look unrelated, in a workload whose reads got bigger."
```

```quiz
id: sz-deferrable
question: "What does a SERIALIZABLE READ ONLY DEFERRABLE transaction wait for before its first query returns?"
options:
  - text: Until its snapshot is certain to be safe, which means no concurrent read-write serializable transaction could make it inconsistent
    correct: true
  - text: Until every other transaction in the database has committed or rolled back
    correct: false
  - text: Until it can acquire a shared lock on every table its query names
    correct: false
  - text: Until the oldest open transaction is younger than its own start time
    correct: false
explain: "In exchange for that wait it can never be cancelled and can never cause another transaction to be cancelled. The answer it gives is the state of the database at the moment it started waiting, which is why a count taken this way can exclude a commit that happened during the wait."
```

```quiz
id: sz-mixed-levels
question: "One transaction runs at serializable and the other at read committed, and between them they break an invariant. Which one is cancelled?"
options:
  - text: Neither - the guarantee needs both sides to be tracking, so both commit and the invariant breaks
    correct: true
  - text: The read committed one, because the serializable transaction's predicate locks apply to it
    correct: false
  - text: The serializable one, because it is the only one that can report a serialization failure
    correct: false
  - text: Whichever commits second, since that is the one whose dependencies complete the cycle
    correct: false
explain: "Serializable is a property of a set of transactions, not of one. That is why it is set as a role or connection default for the whole application rather than switched on for the one transaction somebody was worried about - a single job at the default level is a hole in the guarantee, and nothing reports it."
```

```quiz
id: sz-mysql-and-sqlite
question: "The same two transactions at SERIALIZABLE in MySQL end with error 1213, a deadlock. What does that say about the mechanism?"
options:
  - text: InnoDB turns plain reads into locking reads at that level, so the pair ends in a lock cycle rather than a dependency analysis
    correct: true
  - text: MySQL detected the write skew and reports every serialization failure as a deadlock for historical reasons
    correct: false
  - text: The transactions were at REPEATABLE READ after all, since MySQL ignores the stronger setting
    correct: false
  - text: One of the two statements timed out waiting, and MySQL reports timeouts as deadlocks
    correct: false
explain: "It is pessimistic where PostgreSQL is optimistic - the guarantee is bought with lock contention rather than with bookkeeping and occasional cancellations. The outcome is the same and the SQLSTATE is the same 40001, but the performance shape and the second-most-likely failure, a lock wait timeout, are different."
```

```mistakes
- mistake: Setting serializable on the one transaction that enforces the invariant and leaving the rest of the application at the default.
  fix: The guarantee only holds between transactions that are both at serializable. Set it as the role or connection default so every session that touches those tables participates.
- mistake: Reading the error as a complaint about the statement and re-sending that statement.
  fix: It aborts the transaction, and the state it is about is the transaction's whole read set. The retry starts at BEGIN and re-runs the reads.
- mistake: Assuming the server detects the conflict at commit time, so a transaction that has written successfully is safe.
  fix: The reason code in this lesson says during write. The cancellation can arrive on any statement after the dependency exists, including the first write.
- mistake: Treating the read/write dependency error as a different kind of failure from the repeatable read conflict, and writing a second retry path for it.
  fix: Both are SQLSTATE 40001 and both mean the same thing to an application. One loop keyed on the code handles both levels.
- mistake: Expecting a retry that commits without writing anything to be a failed retry.
  fix: The second attempt re-reads, finds the invariant no longer allows the write, and correctly does nothing. A transaction that commits having written nothing is a success.
- mistake: Looking for the blocking session when a serializable workload slows down, because pg_locks is full of SIReadLock rows.
  fix: Those rows are always granted and nothing waits on them. They are read records, not contention.
- mistake: Running a long serializable report and being surprised when it is cancelled after twenty minutes.
  fix: A read-only transaction can be the pivot. Add READ ONLY DEFERRABLE so it waits for a safe snapshot at the start and can never be cancelled.
- mistake: Thinking READ ONLY alone gives the deferrable behaviour.
  fix: Both words are needed. Read only without deferrable starts immediately and is still cancellable.
- mistake: Dropping an index that a serializable query used, and treating the new serialization failures as a concurrency regression.
  fix: The predicate lock follows the plan. A sequential scan records a relation-level read, which makes every write to the table a potential dependency.
- mistake: Porting code that relies on the serialization failure to MySQL and keying the retry on the PostgreSQL message or on error 1213.
  fix: Key on SQLSTATE 40001, which both engines use. MySQL reaches the same outcome through a lock cycle, so the message and the error number differ.
```

## Practice

```task
id: xs-the-anomaly
title: The pair that breaks a rule, at two levels
goal: |
  Work in `/home/learner/lab/ss-lab/one`. The table `xs_d (id int primary key, on_call boolean)` holds
  two rows, both with the flag set.

  The rule is that at least one row must have the flag set. Run two transactions at repeatable read
  that each count the set rows, pause while the other one is also counting, and then clear the flag on
  a different row each - the first on id 1, the second on id 2. Let both finish and record what the
  count is afterwards.

  Set both flags again and run exactly the same pair at serializable, keeping the output of the second
  transaction. Record the line that starts with the word ERROR and the line that starts with the word
  DETAIL, and the count afterwards.

  Write four files:

  - `rr-final.txt`: one line, the count of set rows after the repeatable read pair.
  - `ss-error.txt`: one line, the ERROR line from the second serializable transaction.
  - `detail.txt`: one line, the DETAIL line from it.
  - `ss-final.txt`: one line, the count of set rows after the serializable pair.
folder: /home/learner/lab/ss-lab/one
setup: |
  mkdir -p /home/learner/lab/ss-lab/one
  rm -f /home/learner/lab/ss-lab/one/*.txt /home/learner/lab/ss-lab/one/*.log
  psql -q -c "DROP TABLE IF EXISTS xs_d" -c "create table xs_d (id int primary key, on_call boolean)" -c "insert into xs_d values (1, true), (2, true)" 2>/dev/null
hints:
  - 'Background both transactions and poll pg_stat_activity for two sessions in the idle in transaction state, so both have taken their snapshots and read before either writes.'
  - 'Give the two transactions different pauses, so the first one commits while the second is still waiting.'
  - 'The error and detail lines both start at the beginning of the line, so grep for patterns anchored with a caret.'
checks:
  - name: The repeatable read pair broke the rule
    run: cd /home/learner/lab/ss-lab/one && test -s rr-final.txt && cat rr-final.txt
    expect: |
      0
  - name: The serializable pair cancelled the second transaction
    run: cd /home/learner/lab/ss-lab/one && test -s ss-error.txt && cat ss-error.txt
    expect: |
      ERROR:  could not serialize access due to read/write dependencies among transactions
  - name: The reason code says it was cancelled as a pivot during a write
    run: cd /home/learner/lab/ss-lab/one && test -s detail.txt && cat detail.txt
    expect: |
      DETAIL:  Reason code: Canceled on identification as a pivot, during write.
  - name: The rule held at serializable
    run: cd /home/learner/lab/ss-lab/one && test -s ss-final.txt && cat ss-final.txt
    expect: |
      1
solution: |
  cd /home/learner/lab/ss-lab/one
  ((printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\nselect count(*) from xs_d where on_call;\n"; sleep 4; printf "update xs_d set on_call = false where id = 1;\nCOMMIT;\n") | psql -q -tA > /dev/null 2>&1) &
  ((printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\nselect count(*) from xs_d where on_call;\n"; sleep 8; printf "update xs_d set on_call = false where id = 2;\nCOMMIT;\n") | psql -q -tA > /dev/null 2>&1) &
  until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 2; do sleep 0.1; done
  wait
  psql -tAc "select count(*) from xs_d where on_call" > rr-final.txt
  psql -q -c "update xs_d set on_call = true"
  ((printf "BEGIN ISOLATION LEVEL SERIALIZABLE;\nselect count(*) from xs_d where on_call;\n"; sleep 4; printf "update xs_d set on_call = false where id = 1;\nCOMMIT;\n") | psql -q -tA > /dev/null 2>&1) &
  ((printf "BEGIN ISOLATION LEVEL SERIALIZABLE;\nselect count(*) from xs_d where on_call;\n"; sleep 8; printf "update xs_d set on_call = false where id = 2;\nCOMMIT;\n") | psql -tA > s2.log 2>&1) &
  until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 2; do sleep 0.1; done
  wait
  grep -E "^ERROR" s2.log > ss-error.txt
  grep -E "^DETAIL" s2.log > detail.txt
  psql -tAc "select count(*) from xs_d where on_call" > ss-final.txt
  cat rr-final.txt ss-error.txt detail.txt ss-final.txt
```

```task
id: xs-what-it-tracks
title: The notes the server keeps while it watches
goal: |
  Work in `/home/learner/lab/ss-lab/two`. The table `xs_r (id int primary key, v int)` holds five
  thousand rows, has a primary key index, and has been vacuumed and analysed.

  Open a serializable transaction that counts the rows matching a condition on the unindexed column
  `v`, which the planner will satisfy with a sequential scan, and while it is open record the locktype,
  mode and granted columns of every row in `pg_locks` whose mode is `SIReadLock`.

  Let it end and record how many such rows are left.

  Then open a serializable transaction that reads a narrow range on the primary key, which the planner
  will satisfy with an index scan, and record the distinct locktype of the `SIReadLock` rows while it
  is open.

  Finally, record the three settings whose names begin with `max_pred_locks`, as name and setting
  separated by a vertical bar.

  Write four files:

  - `whole.txt`: one line, the three columns for the sequential scan's note, separated by vertical bars.
  - `after.txt`: one line, the count of notes once that transaction ended.
  - `range.txt`: one line, the distinct locktype while the index scan's transaction was open.
  - `settings.txt`: three lines, the settings in name order.
folder: /home/learner/lab/ss-lab/two
setup: |
  mkdir -p /home/learner/lab/ss-lab/two
  rm -f /home/learner/lab/ss-lab/two/*.txt /home/learner/lab/ss-lab/two/*.log
  psql -q -c "DROP TABLE IF EXISTS xs_r" -c "create table xs_r (id int primary key, v int)" -c "insert into xs_r select g, g from generate_series(1, 5000) g" -c "vacuum analyze xs_r" 2>/dev/null
hints:
  - 'Background the transaction with a pause long enough to look at the locks view, and poll for one session in the idle in transaction state rather than sleeping.'
  - 'A condition on the unindexed column forces the sequential scan; a BETWEEN on the primary key gets the index scan.'
  - 'Use -F to set the field separator and -tA for unaligned output with no header.'
checks:
  - name: A sequential scan records one relation-level note
    run: cd /home/learner/lab/ss-lab/two && test -s whole.txt && cat whole.txt
    expect: |
      relation|SIReadLock|t
  - name: The notes are gone when the transaction ends
    run: cd /home/learner/lab/ss-lab/two && test -s after.txt && cat after.txt
    expect: |
      0
  - name: An index scan records page-level notes instead
    run: cd /home/learner/lab/ss-lab/two && test -s range.txt && cat range.txt
    expect: |
      page
  - name: The three settings were read
    run: cd /home/learner/lab/ss-lab/two && test -s settings.txt && cat settings.txt
    expect: |
      max_pred_locks_per_page|2
      max_pred_locks_per_relation|-2
      max_pred_locks_per_transaction|64
solution: |
  cd /home/learner/lab/ss-lab/two
  ((printf "BEGIN ISOLATION LEVEL SERIALIZABLE;\nselect count(*) from xs_r where v > 0;\n"; sleep 6; printf "COMMIT;\n") | psql -q -tA > /dev/null 2>&1) &
  until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done; psql -tA -F '|' -c "select locktype, mode, granted from pg_locks where mode = 'SIReadLock'" > whole.txt
  wait
  psql -tAc "select count(*) from pg_locks where mode = 'SIReadLock'" > after.txt
  ((printf "BEGIN ISOLATION LEVEL SERIALIZABLE;\nselect count(*) from xs_r where id between 10 and 20;\n"; sleep 6; printf "COMMIT;\n") | psql -q -tA > /dev/null 2>&1) &
  until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done; psql -tAc "select distinct locktype from pg_locks where mode = 'SIReadLock'" > range.txt
  wait
  psql -tA -F '|' -c "select name, setting from pg_settings where name like 'max_pred_locks%' order by name" > settings.txt
  cat whole.txt after.txt range.txt settings.txt
```

```task
id: xs-deferrable-and-retry
title: A read that cannot be cancelled, and a loop that retries
goal: |
  Work in `/home/learner/lab/ss-lab/three`. The table `xs_b (id int primary key, amount int)` holds one
  row with an amount of a hundred, and the rule is that the total must never exceed a hundred and fifty.

  Open a serializable read-only deferrable transaction with nothing else running and record what
  `transaction_deferrable` reports inside it.

  Then open a serializable transaction that reads the table and stays open for about six seconds before
  it writes and commits. While it is open, start a serializable read-only deferrable transaction that
  sums the amounts, and record whether it took at least four seconds to finish. Leave the table with
  only its original row afterwards.

  Finally, write a retry loop. Another serializable transaction reads the total and inserts fifty. Your
  loop runs a serializable transaction that reads the total and inserts fifty only if that would keep
  the total within the rule, retries on a serialization failure, and gives up after at most five
  attempts. Record one line per attempt saying whether it conflicted or committed.

  Write four files:

  - `def.txt`: one line, what `transaction_deferrable` reported.
  - `waited.txt`: one line, 1 if the deferrable transaction took at least four seconds and 0 if not.
  - `retry.txt`: the loop's lines, one per attempt.
  - `total.txt`: one line, the row count and the total separated by a vertical bar.
folder: /home/learner/lab/ss-lab/three
setup: |
  mkdir -p /home/learner/lab/ss-lab/three
  rm -f /home/learner/lab/ss-lab/three/*.txt /home/learner/lab/ss-lab/three/*.log
  psql -q -c "DROP TABLE IF EXISTS xs_b" -c "create table xs_b (id int primary key, amount int)" -c "insert into xs_b values (1, 100)" 2>/dev/null
hints:
  - 'Several -c arguments to one psql run in one session, so BEGIN, SHOW and COMMIT can be three of them.'
  - 'Measure the elapsed time with date +%s before and after, and let the shell compare the difference rather than printing it.'
  - 'Put the rule in the insert itself as a WHERE clause on a subquery, so the attempt that should not write does not write and still commits.'
checks:
  - name: Both words were needed and the transaction reports it is deferrable
    run: cd /home/learner/lab/ss-lab/three && test -s def.txt && cat def.txt
    expect: |
      on
  - name: The deferrable read waited for a safe snapshot
    run: cd /home/learner/lab/ss-lab/three && test -s waited.txt && cat waited.txt
    expect: |
      1
  - name: The first attempt conflicted and the second committed
    run: cd /home/learner/lab/ss-lab/three && test -s retry.txt && cat retry.txt
    expect: |
      attempt 1: conflict, retrying
      attempt 2: committed
  - name: The rule held
    run: cd /home/learner/lab/ss-lab/three && test -s total.txt && cat total.txt
    expect: |
      2|150
solution: |
  cd /home/learner/lab/ss-lab/three
  psql -tA -c "BEGIN ISOLATION LEVEL SERIALIZABLE READ ONLY DEFERRABLE" -c "show transaction_deferrable" -c "COMMIT" | sed -n 2p > def.txt
  ((printf "BEGIN ISOLATION LEVEL SERIALIZABLE;\nselect sum(amount) from xs_b;\n"; sleep 6; printf "insert into xs_b values (99, 0);\nCOMMIT;\n") | psql -q -tA > /dev/null 2>&1) &
  until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done; T0=$(date +%s); psql -q -tA -c "BEGIN ISOLATION LEVEL SERIALIZABLE READ ONLY DEFERRABLE" -c "select sum(amount) from xs_b" -c "COMMIT" > /dev/null; T1=$(date +%s); echo $((T1 - T0 >= 4)) > waited.txt
  wait
  psql -q -c "delete from xs_b where id = 99"
  ((printf "BEGIN ISOLATION LEVEL SERIALIZABLE;\nselect sum(amount) from xs_b;\n"; sleep 4; printf "insert into xs_b values (2, 50);\nCOMMIT;\n") | psql -q -tA > /dev/null 2>&1) &
  until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done
  n=0; while [ $n -lt 5 ]; do n=$((n + 1)); out=$( (printf "BEGIN ISOLATION LEVEL SERIALIZABLE;\nselect sum(amount) from xs_b;\n"; sleep 6; printf "insert into xs_b select 3, 50 where (select sum(amount) from xs_b) + 50 <= 150;\nCOMMIT;\n") | psql -q -tA 2>&1 ); if printf '%s' "$out" | grep -q "could not serialize"; then echo "attempt $n: conflict, retrying"; else echo "attempt $n: committed"; break; fi; done > retry.txt
  wait
  psql -tA -F '|' -c "select count(*), sum(amount) from xs_b" > total.txt
  cat def.txt waited.txt retry.txt total.txt
```
