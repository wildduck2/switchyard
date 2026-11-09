---
id: skip-locked-and-nowait
title: "SKIP LOCKED and NOWAIT"
summary: "The previous lesson left a session waiting with no limit on how long. There are two other answers to a locked row, and they are opposites. SKIP LOCKED says pretend the rows I cannot have do not exist, which turns a select into take whatever is free and is the whole basis of a queue table. NOWAIT says fail immediately if anything is held, which is how you write a try-lock and which fails the entire statement and leaves an explicit transaction in the aborted state. This lesson runs both against real holders, shows that what is skipped is what conflicts rather than what is locked, builds the queue three different workers can drain without taking a job twice, and names the two shapes that return fewer rows than you asked for with no error anywhere."
minutes: 45
objectives:
  - Take only unheld rows with SKIP LOCKED
  - Fail immediately on a held row with NOWAIT and read its error
  - Show that NOWAIT aborts the whole transaction, not just the statement
  - Prove that what is skipped is what conflicts, not what is locked
  - Handle the case where every row is held and nothing comes back
  - Drain a queue table from several workers without taking a job twice
  - Name what the two clauses refuse, including each other
  - State what MySQL and SQLite offer in their place
sources:
  - title: "PostgreSQL SELECT locking clause"
    url: https://www.postgresql.org/docs/18/sql-select.html#SQL-FOR-UPDATE-SHARE
  - title: "PostgreSQL explicit locking"
    url: https://www.postgresql.org/docs/18/explicit-locking.html
resources:
  - kind: reference
    title: "MySQL locking reads with NOWAIT and SKIP LOCKED"
    url: https://dev.mysql.com/doc/refman/8.4/en/innodb-locking-reads.html
  - kind: reference
    title: "PostgreSQL error codes"
    url: https://www.postgresql.org/docs/18/errcodes-appendix.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

A locking select has three possible answers to a row somebody else is holding. The previous lesson used the default one, which is to wait, for ever if nothing stops it.

The other two are the subject here. `SKIP LOCKED` leaves the row out of the result as though it were not there. `NOWAIT` gives up on the spot with an error. They sound like two degrees of the same thing and they are not: one changes which rows you get and raises nothing, the other changes nothing about which rows you get and fails the statement.

```console runnable
$ mkdir -p /home/learner/lab/sn-lab && cd /home/learner/lab/sn-lab && pwd
/home/learner/lab/sn-lab
```

```console runnable
$ psql -q -c "drop table if exists sn_t" -c "create table sn_t (id int primary key, n int)" -c "insert into sn_t select g, g from generate_series(1, 6) g" -c "vacuum sn_t" 2>/dev/null && psql -tA -F'|' -c "select count(*) as rows, min(id) as first, max(id) as last from sn_t"
6|1|6
```

## Skipping what is held

A background session takes the first two rows and holds them for twenty-five seconds, and six questions are asked while it does.

```console runnable
$ ( psql -q -c "begin" -c "select id from sn_t where id <= 2 order by id for update" -c "select pg_sleep(25)" -c "commit" > /dev/null 2>&1 ) & for i in $(seq 1 200); do [ "$(psql -tAc "select count(*) from pg_locks l join pg_stat_activity a using (pid) where l.locktype = 'transactionid' and l.mode = 'ExclusiveLock' and a.pid <> pg_backend_pid() and a.backend_type = 'client backend'")" = "1" ] && break; sleep 0.1; done; echo "-- two rows are held; everything below ran while they were"; echo "-- all rows, skipping what is locked"; psql -tAc "select id from sn_t order by id for update skip locked"; echo "-- the first two it can have"; psql -tAc "select id from sn_t order by id limit 2 for update skip locked"; echo "-- a locked row asked for by name"; psql -tAc "select id from sn_t where id = 1 for update skip locked"; echo "-- the same row without the patience"; psql -tAc "select id from sn_t where id = 1 for update nowait" 2>&1 | head -1; echo "-- counted through a subquery"; psql -tAc "select count(*) from (select id from sn_t order by id for update skip locked) x"; echo "-- the weaker mode skips them too"; psql -tAc "select id from sn_t order by id for share skip locked"; wait
-- two rows are held; everything below ran while they were
-- all rows, skipping what is locked
3
4
5
6
-- the first two it can have
3
4
-- a locked row asked for by name
-- the same row without the patience
ERROR:  could not obtain lock on row in relation "sn_t"
-- counted through a subquery
4
-- the weaker mode skips them too
3
4
5
6
```

Six answers, and each is a fact worth having.

The first is the whole clause in one line. A select over six rows returned four, locked them, and said nothing about the two it left out. There is no warning, no count of what was skipped, and nothing in the result to distinguish this from a table that only ever had four rows.

The second is the trap people fall into. A limit of two returned rows three and four, not rows one and two. The limit counts what survives the skipping, which is what you want for a queue and is a silent change of meaning for anything else: the same query a moment earlier would have returned rows one and two, and the application cannot tell which it got.

The third is the clause applied to a row asked for by name, and the answer is nothing at all. An empty result from a select by primary key normally means the row does not exist. Here it means somebody has it. Any code that treats no rows as not found will delete the wrong thing or report the wrong error, and this is the single commonest bug written with this clause.

The fourth is the other answer entirely. Asked without patience, the same row produced an error naming the table, and the error has its own code so a driver can match on it rather than on the text.

The fifth shows the clause composing with ordinary SQL. Wrapping the locking select in a subquery and counting it is allowed and gives four, which is how you find out how much work is available right now - and only right now, since the answer changes as other sessions start and finish.

The sixth is the one that explains what skipping actually means, and it has its own section.

## Skipped means in conflict, not locked

`FOR SHARE SKIP LOCKED` also left out the two rows, although a share lock and a share lock do not conflict - those two rows were held exclusively, which conflicts with everything. The test is not whether the row is locked, it is whether the lock you are asking for conflicts with one that is held.

```console runnable
$ ( psql -q -c "begin" -c "select id from sn_t where id = 1 for share" -c "select pg_sleep(12)" -c "commit" > /dev/null 2>&1 ) & for i in $(seq 1 200); do [ "$(psql -tAc "select count(*) from pg_locks l join pg_stat_activity a using (pid) where l.locktype = 'transactionid' and l.mode = 'ExclusiveLock' and a.pid <> pg_backend_pid() and a.backend_type = 'client backend'")" = "1" ] && break; sleep 0.1; done; echo "-- one row is held for sharing"; echo "-- asking to share it too"; psql -tAc "select id from sn_t where id = 1 for share skip locked"; echo "-- asking to own it"; psql -tAc "select id from sn_t where id = 1 for update skip locked"; echo "-- and without the patience"; psql -tAc "select id from sn_t where id = 1 for update nowait" 2>&1 | head -1
-- one row is held for sharing
-- asking to share it too
1
-- asking to own it
-- and without the patience
ERROR:  could not obtain lock on row in relation "sn_t"
```

The same row, the same instant, two different answers depending on what was asked for. Sharing a row that is already shared is granted and nothing is skipped. Asking to own it skips it. And the impatient form fails on it, for the same reason the skipping form left it out.

So a report that counts available work with `FOR SHARE SKIP LOCKED` counts rows that nobody is changing, while the same report with `FOR UPDATE SKIP LOCKED` counts rows nobody has looked at either. Which of those you want is a decision, and the clause makes it silently.

## The whole statement fails, and so does the transaction

```console runnable
$ ( psql -q -c "begin" -c "select id from sn_t where id <= 2 order by id for update" -c "select pg_sleep(12)" -c "commit" > /dev/null 2>&1 ) & for i in $(seq 1 200); do [ "$(psql -tAc "select count(*) from pg_locks l join pg_stat_activity a using (pid) where l.locktype = 'transactionid' and l.mode = 'ExclusiveLock' and a.pid <> pg_backend_pid() and a.backend_type = 'client backend'")" = "1" ] && break; sleep 0.1; done; psql -c "begin" -c "select id from sn_t where id = 1 for update nowait" -c "select 'did this run' as after_the_error" -c "commit" 2>&1 | grep -E "^(BEGIN|ERROR|ROLLBACK)"; wait
BEGIN
ERROR:  could not obtain lock on row in relation "sn_t"
ERROR:  current transaction is aborted, commands ignored until end of transaction block
ROLLBACK
```

This is the part that catches people. The impatient clause does not return fewer rows, it raises an error, and an error inside an explicit transaction puts that transaction in the state the transactions module covered: every later statement is refused and the commit reports a rollback instead.

Two consequences follow. A program using it has to roll back, or release a savepoint taken beforehand, before it can do anything else - retrying the statement in place does not work. And it is a poor fit for a loop over many rows, because the first held row destroys the work already done. The skipping clause is the one that composes with a loop; the impatient one is for a single row you either get or do not.

The error is worth matching on by code rather than by message, and the code is the one for a lock not being available, which a driver will expose as an exception class of its own.

## When everything is held

```console runnable
$ ( psql -q -c "begin" -c "select id from sn_t order by id for update" -c "select pg_sleep(10)" -c "commit" > /dev/null 2>&1 ) & for i in $(seq 1 200); do [ "$(psql -tAc "select count(*) from pg_locks l join pg_stat_activity a using (pid) where l.locktype = 'transactionid' and l.mode = 'ExclusiveLock' and a.pid <> pg_backend_pid() and a.backend_type = 'client backend'")" = "1" ] && break; sleep 0.1; done; echo "-- every row is held"; psql -tAc "select count(*) as rows_i_could_have from (select id from sn_t order by id for update skip locked) x"; psql -c "select id from sn_t order by id for update skip locked" 2>&1 | tail -2 | head -1; wait
-- every row is held
0
(0 rows)
```

Zero rows, no error, no warning. A table of six rows that all happen to be held reads exactly like an empty table, and a worker that treats an empty result as there is no work left will exit while six jobs sit there.

That is the shape of the only real complication in a queue built this way. The right response to nothing came back is to wait a moment and ask again, not to conclude anything about the state of the table.

## A queue three workers can drain

```console runnable
$ psql -q -c "drop table if exists sn_q" -c "create table sn_q (id int primary key, state text not null default 'ready', body text)" -c "insert into sn_q select g, 'ready', 'job ' || g from generate_series(1, 4) g" 2>/dev/null && psql -tA -F'|' -c "select state, count(*) from sn_q group by state"
ready|4
```

The pattern is one statement. Find the oldest ready job that nobody has, lock it, mark it taken, and return it, all inside one update so that no other session can see a gap between the lock and the mark.

```console runnable
$ ( psql -q -c "begin" -c "update sn_q set state = 'taken' where id = (select id from sn_q where state = 'ready' order by id limit 1 for update skip locked) returning id" -c "select pg_sleep(10)" -c "commit" > /dev/null 2>&1 ) & for i in $(seq 1 200); do [ "$(psql -tAc "select count(*) from pg_locks l join pg_stat_activity a using (pid) where l.locktype = 'transactionid' and l.mode = 'ExclusiveLock' and a.pid <> pg_backend_pid() and a.backend_type = 'client backend'")" = "1" ] && break; sleep 0.1; done; echo "-- one worker has taken a job and has not committed"; psql -tAc "update sn_q set state = 'taken' where id = (select id from sn_q where state = 'ready' order by id limit 1 for update skip locked) returning id"; psql -tAc "update sn_q set state = 'taken' where id = (select id from sn_q where state = 'ready' order by id limit 1 for update skip locked) returning id"; wait; echo "-- and afterwards"; psql -tA -F'|' -c "select state, count(*) from sn_q group by state order by state"
-- one worker has taken a job and has not committed
2
UPDATE 1
3
UPDATE 1
-- and afterwards
ready|1
taken|3
```

Three workers, three different jobs, no coordination of any kind.

The first worker is still sitting inside its transaction holding job one. The second ran the identical statement and got job two, because the locking subquery skipped the row the first one had rather than waiting behind it. The third got job three for the same reason. Each update reported one row changed, and at the end three jobs are taken and one is left.

What makes it correct is that the lock and the mark are in one statement. If the lock were taken in one statement and the mark written in another, two workers could both get past the lock in the gap between them - and the skipping clause would not help, because the row would be unlocked at the instant they both looked.

Three details are easy to get wrong. The ordering inside the subquery is what makes it a queue rather than a bag; without it the server returns whatever is convenient. The limit of one is what keeps a worker from taking a batch it cannot finish, and raising it is the main tuning knob here. And the state column is not what stops a double take - the lock is - but it is what stops the same job being handed out again after the worker commits.

## What the two clauses refuse

```console runnable
$ psql -c "select id from sn_t order by id for update skip locked nowait" 2>&1 | head -1
ERROR:  syntax error at or near "nowait"
```

They are alternatives, not options to combine, and the grammar says so rather than the planner. Pick the one that matches what you want to happen.

```console runnable
$ psql -c "select count(*) from sn_t for update skip locked" 2>&1 | head -1
ERROR:  FOR UPDATE is not allowed with aggregate functions
```

And everything the previous lesson said about the shapes a locking clause refuses still applies, because these two words only modify the locking clause. The counting form from earlier works by putting the aggregate outside a subquery that does the locking.

## MySQL has both, and has had since 8.0

```console runnable
$ mysql learner -N -B -e "drop table if exists sn_m" && mysql learner -N -B -e "create table sn_m (id int primary key, n int) engine = innodb" && mysql learner -N -B -e "insert into sn_m select 1, 1 union select 2, 2 union select 3, 3 union select 4, 4" && mysql learner -N -B -e "select count(*) from sn_m"
4
```

```console runnable
$ ( { printf "begin;\nselect n from sn_m where id <= 2 order by id for update;\n"; sleep 10; printf "commit;\n"; } | mysql learner -N -B > /dev/null 2>&1 ) & for i in $(seq 1 200); do [ "$(mysql learner -N -B -e "select count(*) from information_schema.innodb_trx")" = "1" ] && break; sleep 0.1; done; echo "-- two rows held in MySQL"; mysql learner -N -B -e "select id from sn_m order by id for update skip locked"; mysql learner -N -B -e "select id from sn_m where id = 1 for update nowait" 2>&1 | head -1; mysql learner -N -B -e "select version()"; wait; echo "-- the holder has committed"
-- two rows held in MySQL
3
4
ERROR 3572 (HY000) at line 1: Statement aborted because lock(s) could not be acquired immediately and NOWAIT is set.
8.4.11-0ubuntu0.26.04.1
-- the holder has committed
```

The same two words, the same two behaviours, and a numbered error whose text spells out what happened. The queue pattern above transfers to MySQL almost unchanged, which is unusual in this course and worth noting: the same single-statement lock-and-mark update works, and the reason it works is the same.

The one difference to keep in mind is the default for a plain locking read. Without either word, InnoDB waits fifty seconds and then fails, so a MySQL queue that forgets the skipping clause degrades into workers timing out rather than workers queueing for ever.

## SQLite has neither

```console runnable
$ rm -f sn.db && sqlite3 sn.db "create table t (id integer primary key, n int); insert into t values (1, 1), (2, 2); select count(*) from t;" && sqlite3 sn.db "select id from t for update skip locked" 2>&1 | head -1
2
Error: in prepare, near "update": syntax error
```

There are no row locks, so there is nothing to skip and nothing to fail fast on. A queue in SQLite is one writer at a time holding the whole file, which is fine for a single-process application and is not the pattern in this lesson at all. The nearest equivalent to failing fast is the retry period from the previous lesson left at zero.

## What to take from this

Three answers to a held row, and the clause is where you choose. Wait is the default and is right when the row is the one you need. Skip is right when any row will do, which is exactly the queue case. Fail fast is right when you want to find out whether you can have something without committing to waiting for it.

The two dangerous silences are both in the skipping form. An empty result does not mean the row is not there, and a limit counts rows after skipping rather than before. Both of them turn into correctness bugs in code that was written against an uncontended table and tested the same way.

The impatient form is louder but has its own trap: it fails the transaction, not just the statement, so it needs a rollback or a savepoint around it before anything else can run. Its error code is the thing to match on, and it is in the error code appendix beside the ones from [[transactions]].

And the queue is four lines because the server does the hard part. The lock and the mark go in one statement, the ordering goes in the subquery, and the number of workers is not the database's business - which is the whole point of the pattern and the subject of a later lesson in this module. The isolation level under which all of this runs matters too, and [[isolation-levels]] is where that was settled.

```quiz
id: sn-what-skip-returns
question: A table holds six rows, two of them locked by another session. What does a SELECT with FOR UPDATE SKIP LOCKED return?
options:
  - text: The four unheld rows, with nothing to indicate that anything was skipped
    correct: true
  - text: All six rows, with the locked two marked
  - text: The four unheld rows, plus a warning naming the skipped ones
  - text: An error, because two rows could not be locked
explain: There is no warning and no count. The result is indistinguishable from a table that only ever had four rows, which is what makes the clause both useful and easy to misuse.
```

```quiz
id: sn-limit-after-skip
question: Two rows are held. A query says ORDER BY id LIMIT 2 FOR UPDATE SKIP LOCKED. Which rows come back?
options:
  - text: The third and fourth, because the limit counts rows that survived the skipping
    correct: true
  - text: The first and second, because the limit is applied before the locking
  - text: Nothing, because the first two rows of the order are unavailable
  - text: The third only, because the limit includes the skipped rows
explain: That is what a queue wants and a silent change of meaning for anything else. The same query a moment earlier returns the first two rows, and the application cannot tell which answer it got.
```

```quiz
id: sn-empty-by-key
question: A select by primary key with FOR UPDATE SKIP LOCKED returns no rows. What does that mean?
options:
  - text: Either the row does not exist or somebody is holding it, and the result cannot tell you which
    correct: true
  - text: The row does not exist
  - text: The row exists and is locked
  - text: The row was deleted by an uncommitted transaction
explain: Code that treats no rows as not found will report the wrong error or delete the wrong thing. This is the commonest bug written with this clause.
```

```quiz
id: sn-what-is-skipped
question: One session holds a row FOR SHARE. Another runs FOR SHARE SKIP LOCKED over it. What happens?
options:
  - text: The row is returned and locked, because a share lock does not conflict with a share lock
    correct: true
  - text: The row is skipped, because it is locked
  - text: The query waits, because skipping only applies to exclusive locks
  - text: An error, because two sessions cannot hold the same row
explain: What is skipped is what conflicts, not what is locked. The same row asked for with FOR UPDATE SKIP LOCKED is skipped, which means the two clauses count quite different things when used in a report.
```

```quiz
id: sn-nowait-aborts
question: A statement with NOWAIT fails inside an explicit transaction. What is the state of the transaction?
options:
  - text: Aborted - every later statement is refused and the commit reports a rollback
    correct: true
  - text: Unaffected, because only the statement failed
  - text: Rolled back already, with a new transaction started
  - text: Waiting, until the lock becomes available
explain: It is an ordinary error and ordinary errors abort the transaction. A program has to roll back or release a savepoint taken beforehand, which is why this clause fits a single attempt rather than a loop.
```

```quiz
id: sn-everything-held
question: Every row in a queue table is held by other workers. What does FOR UPDATE SKIP LOCKED return?
options:
  - text: Nothing, with no error and no warning, exactly as an empty table would
    correct: true
  - text: An error saying no rows could be locked
  - text: The rows, unlocked
  - text: It waits until one becomes free
explain: A worker that treats an empty result as no work left will exit while the jobs sit there. The right response is to wait a moment and ask again.
```

```quiz
id: sn-queue-one-statement
question: Why must the lock and the state change be in one statement in a queue table?
options:
  - text: Otherwise two workers can both get past the lock in the gap between the two statements
    correct: true
  - text: Because SKIP LOCKED is only allowed in an update
  - text: To avoid a deadlock between the select and the update
  - text: Because the lock is released at the end of each statement
explain: The skipping clause does not help across statements, because the row is unlocked at the instant both workers look at it. The state column stops a job being handed out again after a commit; the lock is what stops the double take.
```

```quiz
id: sn-combining
question: What happens to a query that says FOR UPDATE SKIP LOCKED NOWAIT?
options:
  - text: A syntax error, because the two are alternatives rather than options to combine
    correct: true
  - text: It skips locked rows and fails on any it cannot skip
  - text: NOWAIT wins and the skipping is ignored
  - text: It is accepted and behaves as NOWAIT
explain: The grammar rejects it rather than the planner. Each of them is an answer to the same question, so having both would be contradictory.
```

```quiz
id: sn-elsewhere
question: Which engines support these two clauses?
options:
  - text: MySQL has both, and the queue pattern transfers nearly unchanged; SQLite has neither, because it has no row locks
    correct: true
  - text: Both MySQL and SQLite have both
  - text: MySQL has only NOWAIT and SQLite has only SKIP LOCKED
  - text: Neither engine has either
explain: MySQL's error for the impatient form is numbered and spells out what happened. Its default for a plain locking read is a fifty second wait, so a MySQL queue that omits the skipping clause degrades into workers timing out.
```

```mistakes
- claim: SKIP LOCKED tells you how many rows it skipped.
  fix: It says nothing at all. If the count matters, take it separately with a counting query over a locking subquery, and remember that answer is only true for the instant it ran.
- claim: An empty result from a locking select by key means the row is gone.
  fix: With SKIP LOCKED it means the row is gone or somebody has it. Use the impatient form, or no modifier at all, when you need to tell those apart.
- claim: LIMIT with SKIP LOCKED gives you the first rows of the order.
  fix: It gives the first rows that survive the skipping. On an uncontended table those are the same rows, which is why this is usually discovered in production.
- claim: SKIP LOCKED skips any row that is locked.
  fix: It skips rows whose lock would conflict with the one being asked for. FOR SHARE SKIP LOCKED happily returns a row another session holds for sharing.
- claim: NOWAIT just returns fewer rows, like SKIP LOCKED with no patience.
  fix: It raises an error and aborts the transaction. Retrying the statement in place does not work until the transaction is rolled back or a savepoint is released.
- claim: A worker can treat no rows as the end of the queue.
  fix: Every row being held by other workers looks exactly like an empty table. Wait and ask again, and let something other than an empty result decide when to stop.
- claim: Locking in one statement and marking the job taken in the next is fine, because the lock is held until commit.
  fix: Two workers can both pass the lock in the gap. The lock and the mark belong in one statement, with the locking subquery inside the update.
- claim: The state column is what stops two workers taking the same job.
  fix: The lock does that. The state column stops a job being handed out again after the worker commits, which is a different job.
- claim: Leaving the ordering out of the subquery is harmless because any job will do.
  fix: Then it is a bag rather than a queue, and the oldest job can sit there for ever while newer ones are picked. The ordering is what makes the pattern fair.
- claim: These clauses are a PostgreSQL extension nobody else has.
  fix: MySQL has had both since 8.0 and the queue pattern transfers nearly unchanged. SQLite has neither, because there are no row locks to skip.
```

## Practice

Three tasks, each in its own folder with its own table.

```task
id: xs-skip-what-is-held
title: Take whatever is free
goal: |
  Work in `/home/learner/lab/sn-lab/one`. The table `sn_a (id int primary key, n int)` holds six rows
  with ids one to six.

  Start a background session that opens a transaction, takes `FOR UPDATE` on the rows with ids one
  and two in id order, and waits several seconds before committing. Wait for it to hold them rather
  than sleeping.

  While it holds, record four things, each from a select with the skipping clause. In `free.txt`, the
  ids of every row the clause will give you, in id order, one per line. In `two.txt`, the ids from the
  same query with a limit of two. In `named.txt`, the result of asking for the row with id one by
  name, which will be empty, so create the file and leave it so. In `count.txt`, the number of rows
  available, counted through a subquery.

  Afterwards, with nothing held, record in `after.txt` the number of rows the same counting query
  returns.
folder: /home/learner/lab/sn-lab/one
setup: |
  mkdir -p /home/learner/lab/sn-lab/one
  rm -f /home/learner/lab/sn-lab/one/*.txt
  psql -q -c "drop table if exists sn_a" 2>/dev/null
  psql -q -c "create table sn_a (id int primary key, n int)" -c "insert into sn_a select g, g from generate_series(1, 6) g" -c "vacuum sn_a"
hints:
  - 'Poll pg_locks for an exclusive lock on a transaction id held by another client backend, rather than sleeping a fixed time.'
  - 'The skipping clause goes at the very end of the statement, after any limit.'
  - 'An aggregate cannot be combined with a locking clause, so the count has to be taken outside a subquery that does the locking.'
solution: |
  cd /home/learner/lab/sn-lab/one
  ( psql -q -c "begin" -c "select id from sn_a where id <= 2 order by id for update" -c "select pg_sleep(10)" -c "commit" > /dev/null 2>&1 ) & for i in $(seq 1 200); do [ "$(psql -tAc "select count(*) from pg_locks l join pg_stat_activity a using (pid) where l.locktype = 'transactionid' and l.mode = 'ExclusiveLock' and a.pid <> pg_backend_pid() and a.backend_type = 'client backend'")" = "1" ] && break; sleep 0.1; done; psql -tAc "select id from sn_a order by id for update skip locked" > free.txt; psql -tAc "select id from sn_a order by id limit 2 for update skip locked" > two.txt; psql -tAc "select id from sn_a where id = 1 for update skip locked" > named.txt; psql -tAc "select count(*) from (select id from sn_a order by id for update skip locked) x" > count.txt; wait
  psql -tAc "select count(*) from (select id from sn_a order by id for update skip locked) x" > after.txt
checks:
  - name: Four rows were free and the clause said nothing about the other two
    run: cd /home/learner/lab/sn-lab/one && test -s free.txt && cat free.txt
    expect: |
      3
      4
      5
      6
  - name: The limit counted what survived the skipping
    run: cd /home/learner/lab/sn-lab/one && test -s two.txt && cat two.txt
    expect: |
      3
      4
  - name: A held row asked for by name comes back as nothing at all
    run: cd /home/learner/lab/sn-lab/one && test -f named.txt && wc -c < named.txt
    expect: |
      0
  - name: Four available while it was held, six once it had gone
    run: cd /home/learner/lab/sn-lab/one && test -s count.txt && test -s after.txt && cat count.txt after.txt
    expect: |
      4
      6
```

```task
id: xs-fail-fast
title: Fail fast, and pay for it
goal: |
  Work in `/home/learner/lab/sn-lab/two`. The table `sn_b (id int primary key, n int)` holds three
  rows.

  Start a background session that holds the row with id one with `FOR UPDATE` and waits several
  seconds. While it holds, do three things.

  Record in `error.txt` the first line of what the impatient form of the same locking select produces,
  for the row with id one.

  Then run four statements in one psql invocation as four separate options - a BEGIN, the same
  impatient locking select, a select of the literal string `after the error`, and a COMMIT - and
  record in `aborted.txt` every line of the combined output that begins with BEGIN, ERROR or
  ROLLBACK.

  Then record in `free.txt` the id the impatient form returns for the row with id three, which nobody
  is holding.

  Afterwards, record in `share.txt` two lines proving what skipping really tests: with a background
  session holding the row with id two for sharing, the id returned by a select of that row with
  `FOR SHARE SKIP LOCKED`, and then the number of rows returned by the same select with
  `FOR UPDATE SKIP LOCKED`.
folder: /home/learner/lab/sn-lab/two
setup: |
  mkdir -p /home/learner/lab/sn-lab/two
  rm -f /home/learner/lab/sn-lab/two/*.txt
  psql -q -c "drop table if exists sn_b" 2>/dev/null
  psql -q -c "create table sn_b (id int primary key, n int)" -c "insert into sn_b select g, g from generate_series(1, 3) g" -c "vacuum sn_b"
hints:
  - 'The impatient clause writes its error to standard error, so redirect it before filtering.'
  - 'Four separate -c options are four messages in one session, and the one after the error is the one that proves the state.'
  - 'For the last file, count the rows of the exclusive form through a subquery rather than looking at an empty file.'
solution: |
  cd /home/learner/lab/sn-lab/two
  ( psql -q -c "begin" -c "select id from sn_b where id = 1 for update" -c "select pg_sleep(12)" -c "commit" > /dev/null 2>&1 ) & for i in $(seq 1 200); do [ "$(psql -tAc "select count(*) from pg_locks l join pg_stat_activity a using (pid) where l.locktype = 'transactionid' and l.mode = 'ExclusiveLock' and a.pid <> pg_backend_pid() and a.backend_type = 'client backend'")" = "1" ] && break; sleep 0.1; done; psql -tAc "select id from sn_b where id = 1 for update nowait" 2>&1 | head -1 > error.txt; psql -c "begin" -c "select id from sn_b where id = 1 for update nowait" -c "select 'after the error'" -c "commit" 2>&1 | grep -E "^(BEGIN|ERROR|ROLLBACK)" > aborted.txt; psql -tAc "select id from sn_b where id = 3 for update nowait" > free.txt; wait
  ( psql -q -c "begin" -c "select id from sn_b where id = 2 for share" -c "select pg_sleep(10)" -c "commit" > /dev/null 2>&1 ) & for i in $(seq 1 200); do [ "$(psql -tAc "select count(*) from pg_locks l join pg_stat_activity a using (pid) where l.locktype = 'transactionid' and l.mode = 'ExclusiveLock' and a.pid <> pg_backend_pid() and a.backend_type = 'client backend'")" = "1" ] && break; sleep 0.1; done; psql -tAc "select id from sn_b where id = 2 for share skip locked" > share.txt; psql -tAc "select count(*) from (select id from sn_b where id = 2 for update skip locked) x" >> share.txt; wait
checks:
  - name: The error names the table it could not lock
    run: cd /home/learner/lab/sn-lab/two && test -s error.txt && cat error.txt
    expect: |
      ERROR:  could not obtain lock on row in relation "sn_b"
  - name: The error took the transaction with it
    run: cd /home/learner/lab/sn-lab/two && test -s aborted.txt && cat aborted.txt
    expect: |
      BEGIN
      ERROR:  could not obtain lock on row in relation "sn_b"
      ERROR:  current transaction is aborted, commands ignored until end of transaction block
      ROLLBACK
  - name: An unheld row is granted at once
    run: cd /home/learner/lab/sn-lab/two && test -s free.txt && cat free.txt
    expect: |
      3
  - name: Sharing a shared row is granted, owning it is skipped
    run: cd /home/learner/lab/sn-lab/two && test -s share.txt && cat share.txt
    expect: |
      2
      0
```

```task
id: xs-a-queue-without-doubles
title: Three workers, three different jobs
goal: |
  Work in `/home/learner/lab/sn-lab/three`. The table
  `sn_c (id int primary key, state text not null default 'ready', body text)` holds four ready jobs
  with ids one to four.

  Record in `start.txt` one line of `state|count` for the table as it stands.

  Then start a background worker that opens a transaction, takes the oldest ready job in one update
  that locks it with the skipping clause in a subquery and sets its state to `taken` and returns its
  id, and then waits several seconds before committing. Wait for it to be holding its job.

  While it holds, run the identical statement twice more and record the two ids returned, one per
  line, in `taken.txt`.

  Once every worker has finished, record in `end.txt` the lines of `state|count` ordered by state.

  Finally, with all four jobs taken, record in `empty.txt` the number of ready jobs the locking
  subquery can find.
folder: /home/learner/lab/sn-lab/three
setup: |
  mkdir -p /home/learner/lab/sn-lab/three
  rm -f /home/learner/lab/sn-lab/three/*.txt
  psql -q -c "drop table if exists sn_c" 2>/dev/null
  psql -q -c "create table sn_c (id int primary key, state text not null default 'ready', body text)" -c "insert into sn_c select g, 'ready', 'job ' || g from generate_series(1, 4) g"
hints:
  - 'The whole pattern is one update whose where clause compares the id against a locking subquery with an order, a limit of one and the skipping clause.'
  - 'Use -q with the two foreground statements so that only the returned id lands in the file and not the command tag.'
  - 'For the last file, take the fourth job as well, then count what a locking subquery over the ready rows can still find.'
solution: |
  cd /home/learner/lab/sn-lab/three
  psql -tA -F'|' -c "select state, count(*) from sn_c group by state" > start.txt
  ( psql -q -c "begin" -c "update sn_c set state = 'taken' where id = (select id from sn_c where state = 'ready' order by id limit 1 for update skip locked) returning id" -c "select pg_sleep(10)" -c "commit" > /dev/null 2>&1 ) & for i in $(seq 1 200); do [ "$(psql -tAc "select count(*) from pg_locks l join pg_stat_activity a using (pid) where l.locktype = 'transactionid' and l.mode = 'ExclusiveLock' and a.pid <> pg_backend_pid() and a.backend_type = 'client backend'")" = "1" ] && break; sleep 0.1; done; psql -q -tAc "update sn_c set state = 'taken' where id = (select id from sn_c where state = 'ready' order by id limit 1 for update skip locked) returning id" > taken.txt; psql -q -tAc "update sn_c set state = 'taken' where id = (select id from sn_c where state = 'ready' order by id limit 1 for update skip locked) returning id" >> taken.txt; wait
  psql -tA -F'|' -c "select state, count(*) from sn_c group by state order by state" > end.txt
  psql -q -tAc "update sn_c set state = 'taken' where id = (select id from sn_c where state = 'ready' order by id limit 1 for update skip locked) returning id" > /dev/null
  psql -tAc "select count(*) from (select id from sn_c where state = 'ready' order by id for update skip locked) x" > empty.txt
checks:
  - name: Four jobs, all ready
    run: cd /home/learner/lab/sn-lab/three && test -s start.txt && cat start.txt
    expect: |
      ready|4
  - name: The two other workers took the next two jobs, not the held one
    run: cd /home/learner/lab/sn-lab/three && test -s taken.txt && cat taken.txt
    expect: |
      2
      3
  - name: Three taken and one left
    run: cd /home/learner/lab/sn-lab/three && test -s end.txt && cat end.txt
    expect: |
      ready|1
      taken|3
  - name: An empty queue and an entirely held one look the same
    run: cd /home/learner/lab/sn-lab/three && test -s empty.txt && cat empty.txt
    expect: |
      0
```
