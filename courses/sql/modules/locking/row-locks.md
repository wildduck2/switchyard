---
id: row-locks
title: "Row locks"
summary: "Two sessions want the same row. One of them is going to wait, and this lesson is about saying which, deliberately, with a clause on a select rather than by accident. It starts by showing where a row lock is actually recorded, which is not the lock view everybody opens first - that view has no row in it for a locked row, because the lock is written into the row itself on the page. Then the four modes in order of strength, with each pair tried against a real second session so that who waits for whom is measured rather than read off a table, the two modes nobody ever types but every foreign key takes, the five shapes of query that refuse the clause outright, and the setting that turns an unbounded wait into an error you can catch."
minutes: 50
objectives:
  - Lock rows with FOR UPDATE and FOR SHARE inside a transaction
  - Find where a row lock is recorded, and why it is not in the lock view
  - Watch a second session wait, and name the event it is waiting on
  - Show that a plain reader is never blocked by any row lock
  - Measure which of the four modes conflict with each other
  - Name the two modes a foreign key takes on your behalf
  - Recognise the five queries the locking clause refuses
  - Bound a wait with a timeout instead of leaving it open-ended
  - State what MySQL and SQLite do in place of all this
sources:
  - title: "PostgreSQL explicit locking"
    url: https://www.postgresql.org/docs/18/explicit-locking.html
  - title: "PostgreSQL SELECT locking clause"
    url: https://www.postgresql.org/docs/18/sql-select.html#SQL-FOR-UPDATE-SHARE
resources:
  - kind: reference
    title: "PostgreSQL pg_locks"
    url: https://www.postgresql.org/docs/18/view-pg-locks.html
  - kind: reference
    title: "MySQL locking reads"
    url: https://dev.mysql.com/doc/refman/8.4/en/innodb-locking-reads.html
  - kind: reference
    title: "SQLite file locking and concurrency"
    url: https://www.sqlite.org/lockingv3.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

Two sessions want to change the same row. One of them has to go second, and the only question is whether you chose which, or whether the server chose for you somewhere in the middle of a statement you had not thought about.

A locking clause on a select is how you choose. It says, before any work is done, that this transaction intends to change these rows and nobody else may until it finishes. Everything else in this module - the queue that many workers drain, the counter that becomes a bottleneck, the deadlock report in the log - is built out of what this lesson sets up.

```console runnable
$ mkdir -p /home/learner/lab/rl-lab && cd /home/learner/lab/rl-lab && pwd
/home/learner/lab/rl-lab
```

The extension for reading raw pages is here again, because the most useful fact about a row lock is where it is written.

```console runnable
$ psql -q -c "drop extension if exists pageinspect cascade" -c "create extension pageinspect" 2>/dev/null; psql -tAc "select extname from pg_extension where extname = 'pageinspect'"
pageinspect
```

```console runnable
$ psql -q -c "drop table if exists rl_t" -c "create table rl_t (id int primary key, n int, s text)" -c "insert into rl_t select g, g, 'row ' || g from generate_series(1, 5) g" -c "vacuum rl_t" 2>/dev/null && psql -tA -F'|' -c "select count(*) as rows, sum(n) as total from rl_t"
5|15
```

```console runnable
$ psql -tAc "select count(*) as locks_from_other_sessions from pg_locks l join pg_stat_activity a using (pid) where a.pid <> pg_backend_pid() and a.backend_type = 'client backend'"
0
```

Nothing is locked and nobody else is connected, which is the baseline every query below is read against.

## What a row lock is written as

One session takes a lock and holds it for twenty seconds while four questions are asked of the server, and then a second session asks for the same row. The whole sequence is one command, because the background session has to still be there when the questions are asked, and the loop waits for it to have the row rather than guessing at how long connecting takes.

```console runnable
$ ( psql -q -c "begin" -c "select id, n from rl_t where id = 1 for update" -c "select pg_sleep(20)" -c "commit" > /dev/null 2>&1 ) & for i in $(seq 1 200); do [ "$(psql -tAc "select count(*) from pg_locks l join pg_stat_activity a using (pid) where l.locktype = 'transactionid' and l.mode = 'ExclusiveLock' and a.pid <> pg_backend_pid() and a.backend_type = 'client backend'")" = "1" ] && break; sleep 0.1; done; echo "the holder has the row"; psql -tA -F'|' -c "select l.locktype, l.mode, l.granted from pg_locks l join pg_stat_activity a using (pid) where a.pid <> pg_backend_pid() and a.backend_type = 'client backend' order by l.locktype, l.mode"; psql -tA -F'|' -c "select lp, t_xmax::text::bigint <> 0 as xmax_written, (heap_tuple_infomask_flags(t_infomask, t_infomask2)).raw_flags from heap_page_items(get_raw_page('rl_t', 0)) where lp = 1"; psql -tA -F'|' -c "select id, n from rl_t where id = 1"; psql -tA -F'|' -c "select id, n from rl_t where id = 2 for update"; rm -f c.out; ( psql -q -tA -F'|' -c "select id, n from rl_t where id = 1 for update" > c.out 2>&1 ) & for i in $(seq 1 200); do if [ -s c.out ]; then echo "the second session did not wait"; break; fi; if [ "$(psql -tAc "select count(*) from pg_stat_activity where wait_event_type = 'Lock' and backend_type = 'client backend'")" = "1" ]; then echo "the second session is waiting on a lock"; psql -tA -F'|' -c "select wait_event_type, wait_event, state, left(query, 40) as query from pg_stat_activity where wait_event_type = 'Lock' and backend_type = 'client backend'"; psql -tAc "select count(*) as waiters_with_a_blocker from pg_stat_activity a where cardinality(pg_blocking_pids(a.pid)) > 0"; psql -tA -F'|' -c "select locktype, mode, granted from pg_locks where locktype = 'tuple'"; break; fi; sleep 0.1; done; wait; echo "-- the holder has committed and the waiter has the row"; cat c.out
the holder has the row
relation|RowShareLock|t
relation|RowShareLock|t
transactionid|ExclusiveLock|t
virtualxid|ExclusiveLock|t
1|t|{HEAP_HASVARWIDTH,HEAP_XMAX_EXCL_LOCK,HEAP_XMAX_LOCK_ONLY,HEAP_XMIN_COMMITTED,HEAP_KEYS_UPDATED}
1|1
2|2
the second session is waiting on a lock
Lock|transactionid|active|select id, n from rl_t where id = 1 for
1
tuple|AccessExclusiveLock|t
-- the holder has committed and the waiter has the row
1|1
```

There is a great deal in that, and it is worth taking a line at a time.

The four lock rows are what the holder is holding, and not one of them mentions a row. Two are the same weak table-level lock, one on the table and one on the primary key index it used to find the row, and that mode exists precisely to say somebody is locking rows in here, so that a statement wanting the whole table knows to wait. One is an exclusive lock on the holder's own transaction id, which every transaction that has written anything holds. One is on its virtual id, which every session has. The row itself has no row in this view.

The row lock is on the page. The line pointer holding the row now has a non-zero xmax, which is the same field an update or a delete writes, and two flag bits say what that means: this xmax is a lock and not a deletion, and the lock is the exclusive kind. That is the entire representation. It is why a lock view cannot list row locks - there could be millions of them, so they are stored where the rows are and cost nothing to hold.

The two selects in the middle are the two things a row lock does not stop. A plain read of the locked row returns at once with the value it had, because readers do not block and do not wait. And a lock on a different row of the same table is granted immediately, which is obvious when stated and worth proving, since it is the whole basis of a queue table.

Then the second session asks for the same row and waits. Its wait event type is a lock and the event names the thing it is actually queued behind, which is not the row but the holder's transaction id - a waiter sleeps until that transaction ends, whatever way it ends. The helper function finds one session with a blocker, which is the start of the lesson on finding a blocker. And now there is a row in the lock view for the row, of a kind called a tuple lock: a short-lived queue position that stops a crowd of waiters from all pouncing at once and only exists while somebody is actually waiting.

When the holder committed, the waiter was given the row and read the value it had after the hold, which is the ordinary end of this story and the one nobody notices.

## The lock record outlives the transaction

```console runnable
$ psql -tA -F'|' -c "select lp, t_xmax::text::bigint <> 0 as xmax_still_written, (heap_tuple_infomask_flags(t_infomask, t_infomask2)).raw_flags from heap_page_items(get_raw_page('rl_t', 0)) where lp = 1"
1|t|{HEAP_HASVARWIDTH,HEAP_XMAX_EXCL_LOCK,HEAP_XMAX_LOCK_ONLY,HEAP_XMIN_COMMITTED,HEAP_KEYS_UPDATED}
```

Both transactions are over and the row still carries an xmax and both lock flags. Nobody holds anything - the transaction those bits name has ended, and that is exactly how the server knows the lock is gone, since it checks what happened to that transaction rather than keeping a list. The bits are cleared eventually by a vacuum or by ordinary pruning, and until then they are a record of a lock that no longer exists.

```console runnable
$ psql -tAc "select count(*) as live_rows from rl_t"
5
```

Which matters because that xmax is in the same field a delete writes, and the row is plainly still there. A flag bit is the only difference between a locked row and a deleted one on disk.

## Four modes, and who waits for whom

There are four row lock modes. In increasing strength they are `FOR KEY SHARE`, `FOR SHARE`, `FOR NO KEY UPDATE` and `FOR UPDATE`, and the rule is simply that the stronger two conflict with more things. Rather than copy the conflict table out of the documentation, each pair below is tried against a real holder, with the contender started in the background and the loop deciding which of two things happened: it finished, or it ended up waiting.

Two share locks on the same row first.

```console runnable
$ ( psql -q -c "begin" -c "select id from rl_t where id = 3 for share" -c "select pg_sleep(12)" -c "commit" > /dev/null 2>&1 ) & for i in $(seq 1 200); do [ "$(psql -tAc "select count(*) from pg_locks l join pg_stat_activity a using (pid) where l.locktype = 'transactionid' and l.mode = 'ExclusiveLock' and a.pid <> pg_backend_pid() and a.backend_type = 'client backend'")" = "1" ] && break; sleep 0.1; done; rm -f s.out; ( psql -q -tAc "select id from rl_t where id = 3 for share" > s.out 2>&1 ) & for i in $(seq 1 200); do if [ -s s.out ]; then echo "a second share lock did not wait"; break; fi; if [ "$(psql -tAc "select count(*) from pg_stat_activity where wait_event_type = 'Lock' and backend_type = 'client backend'")" = "1" ]; then echo "a second share lock is waiting"; break; fi; sleep 0.1; done; psql -tA -F'|' -c "select lp, (t_infomask & 4096) <> 0 as is_a_set_of_transactions, (heap_tuple_infomask_flags(t_infomask, t_infomask2)).raw_flags from heap_page_items(get_raw_page('rl_t', 0)) where lp = 3"; rm -f u.out; ( psql -q -tAc "select id from rl_t where id = 3 for update" > u.out 2>&1 ) & for i in $(seq 1 200); do if [ -s u.out ]; then echo "for update did not wait"; break; fi; if [ "$(psql -tAc "select count(*) from pg_stat_activity where wait_event_type = 'Lock' and backend_type = 'client backend'")" = "1" ]; then echo "for update is waiting on the share lock"; break; fi; sleep 0.1; done; wait; echo "-- both are through"; cat s.out u.out
a second share lock did not wait
3|t|{HEAP_HASVARWIDTH,HEAP_XMAX_KEYSHR_LOCK,HEAP_XMAX_EXCL_LOCK,HEAP_XMAX_LOCK_ONLY,HEAP_XMIN_COMMITTED,HEAP_XMAX_IS_MULTI}
for update is waiting on the share lock
-- both are through
3
3
```

Two sessions hold the same row for sharing at the same time, which is what sharing means. But one field cannot hold two transaction ids, so the server writes an id that stands for a set of transactions instead, and the flags say so: the extra bit means this xmax is not a transaction id at all but a reference to a set. That is the multixact id the freezing lesson warned about, and this is where it comes from - nothing exotic, just two sessions holding one row at once.

Then a third session asks for the same row exclusively and waits, because the stronger mode conflicts with the weaker one. Both were through within a few seconds of the holder leaving.

Note the asymmetry worth remembering: a share lock is not a promise that nobody will change the row later, it is a promise that nobody can change it while you hold it. The moment you commit, the queue behind you moves.

## The two modes nobody types

`FOR KEY SHARE` and `FOR NO KEY UPDATE` look like curiosities until you notice who takes them. An ordinary update takes a no-key-update lock when it changes no part of any key, and the weaker key-share lock is what a foreign key check takes on the row it is pointing at. The pair exists so that the common case - a child row being inserted while the parent's description is edited - does not block.

```console runnable
$ ( psql -q -c "begin" -c "select id from rl_t where id = 4 for key share" -c "select pg_sleep(12)" -c "commit" > /dev/null 2>&1 ) & for i in $(seq 1 200); do [ "$(psql -tAc "select count(*) from pg_locks l join pg_stat_activity a using (pid) where l.locktype = 'transactionid' and l.mode = 'ExclusiveLock' and a.pid <> pg_backend_pid() and a.backend_type = 'client backend'")" = "1" ] && break; sleep 0.1; done; rm -f k.out; ( psql -q -tAc "update rl_t set n = n + 1 where id = 4 returning id" > k.out 2>&1 ) & for i in $(seq 1 200); do if [ -s k.out ]; then echo "the update of a non-key column did not wait"; cat k.out; break; fi; if [ "$(psql -tAc "select count(*) from pg_stat_activity where wait_event_type = 'Lock' and backend_type = 'client backend'")" = "1" ]; then echo "the update is waiting"; break; fi; sleep 0.1; done; rm -f j.out; ( psql -q -tAc "update rl_t set id = 40 where id = 4 returning id" > j.out 2>&1 ) & for i in $(seq 1 200); do if [ -s j.out ]; then echo "the update of the key did not wait"; break; fi; if [ "$(psql -tAc "select count(*) from pg_stat_activity where wait_event_type = 'Lock' and backend_type = 'client backend'")" = "1" ]; then echo "the update of the key is waiting on the key share lock"; break; fi; sleep 0.1; done; wait; echo "-- and afterwards"; cat j.out; psql -tA -F'|' -c "select id, n from rl_t where id in (4, 40)"
the update of a non-key column did not wait
4
the update of the key is waiting on the key share lock
-- and afterwards
40
40|5
```

One row, one holder, two updates, two different answers. Changing the counter went through while the key-share lock was held, because a key-share lock only protects the key. Changing the key itself waited, because that is precisely what a key-share lock is there to prevent - the row a foreign key points at must not have its key moved out from under the check.

Both eventually happened, which the last line shows: the row is now id forty with its counter one higher. A foreign key constraint would have taken that key-share lock without anybody writing a locking clause at all, which is why a table with many child tables can have update contention that no query in the application explains.

## What the clause refuses

The locking clause is not allowed on a query whose rows do not correspond to rows in a table, and the messages say which case you hit.

```console runnable
$ psql -c "select count(*) from rl_t for update" 2>&1 | head -2
ERROR:  FOR UPDATE is not allowed with aggregate functions
```

```console runnable
$ psql -c "select id from rl_t group by id for update" 2>&1 | head -2
ERROR:  FOR UPDATE is not allowed with GROUP BY clause
```

```console runnable
$ psql -c "select distinct id from rl_t for update" 2>&1 | head -2
ERROR:  FOR UPDATE is not allowed with DISTINCT clause
```

All three are the same objection. A count, a group and a distinct list produce rows that are summaries of several table rows or of none, and there is nothing to lock. The fix is always to lock in an inner query that selects real rows and to summarise outside it.

```console runnable
$ psql -c "select a.id from rl_t a left join rl_t b on b.id = a.id + 1 for update" 2>&1 | head -2
ERROR:  FOR UPDATE cannot be applied to the nullable side of an outer join
```

An outer join invents rows of nulls where the other side has no match, and a row of nulls cannot be locked. The clause takes a list of tables for this reason, and naming only the side that is always present is accepted.

```console runnable
$ psql -tA -F'|' -c "select a.id, b.id is null as no_match from rl_t a left join rl_t b on b.id = a.id + 1 order by a.id for update of a"
1|f
2|f
3|t
5|t
40|t
```

Five rows, three of them with no match on the other side, and the locking clause applied to the one table that has a real row for every output row. Note where the clause sits: after the ordering, at the very end of the statement, which is the one place the grammar allows it.

```console runnable
$ psql -c "select id from rl_t for update of missing_table" 2>&1 | head -2
ERROR:  relation "missing_table" in FOR UPDATE clause not found in FROM clause
LINE 1: select id from rl_t for update of missing_table
```

The name after `OF` is an alias from the query's own FROM clause, not a table name in the database. On a query that aliases its tables, the alias is what goes there, and this message is what you get for using the table's real name instead.

## Bounding the wait

```console runnable
$ psql -tA -F'|' -c "select name, setting, unit from pg_settings where name in ('deadlock_timeout', 'lock_timeout', 'log_lock_waits') order by name"
deadlock_timeout|1000|ms
lock_timeout|0|ms
log_lock_waits|off|
```

Three settings, and the defaults say a lot. A wait for a lock is unbounded, because the limit is zero. The deadlock check runs a second after a wait begins, which is the subject of its own lesson and is also the reason a lock wait of under a second costs nothing extra. And lock waits are not logged, although turning that on logs any wait longer than the deadlock check, which is the cheapest way to find out whether an application is quietly waiting on locks all day.

```console runnable
$ psql -q -c "set lock_timeout = '0'" > /dev/null; ( psql -q -c "begin" -c "select id from rl_t where id = 5 for update" -c "select pg_sleep(8)" -c "commit" > /dev/null 2>&1 ) & for i in $(seq 1 200); do [ "$(psql -tAc "select count(*) from pg_locks l join pg_stat_activity a using (pid) where l.locktype = 'transactionid' and l.mode = 'ExclusiveLock' and a.pid <> pg_backend_pid() and a.backend_type = 'client backend'")" = "1" ] && break; sleep 0.1; done; psql -c "set lock_timeout = '1s'" -c "select id from rl_t where id = 5 for update" 2>&1 | grep -E "^(ERROR|SET)"; wait; echo "-- the holder is gone"; psql -tAc "set lock_timeout = '1s'; select id from rl_t where id = 5 for update"
SET
ERROR:  canceling statement due to lock timeout
-- the holder is gone
SET
5
```

With a one second limit the contender gave up and said so, and the same statement against an unheld row succeeded immediately with the limit still in place. That is the difference between a setting that bounds a wait and one that refuses to wait at all, which is the next lesson.

Two things make this worth setting rather than leaving at zero. An application that waits for ever on a lock looks identical from outside to one that has hung, and a bounded wait turns that into an error with a name, which a retry can be built on. And the message is distinguishable from the statement timeout's, so the log says which kind of patience ran out.

## MySQL names them differently

```console runnable
$ mysql learner -N -B -e "drop table if exists rl_m" && mysql learner -N -B -e "create table rl_m (id int primary key, n int) engine = innodb" && mysql learner -N -B -e "insert into rl_m values (1, 1), (2, 2), (3, 3)" && mysql learner -N -B -e "select count(*), sum(n) from rl_m"
3	6
```

```console runnable
$ mysql learner -N -B -e "select @@innodb_lock_wait_timeout as wait_seconds, @@transaction_isolation as level"
50	REPEATABLE-READ
```

The first number is the difference that matters. Where PostgreSQL waits for ever by default, InnoDB waits fifty seconds and then fails the statement, which means a MySQL application has always had to handle a lock timeout and a PostgreSQL one often has not.

```console runnable
$ ( { printf "begin;\nselect n from rl_m where id = 1 for update;\n"; sleep 10; printf "commit;\n"; } | mysql learner -N -B > /dev/null 2>&1 ) & for i in $(seq 1 200); do [ "$(mysql learner -N -B -e "select count(*) from information_schema.innodb_trx")" = "1" ] && break; sleep 0.1; done; mysql learner -N -B -e "select @@performance_schema as lock_view_available"; mysql learner -N -B -e "select trx_state, trx_rows_locked, trx_tables_locked from information_schema.innodb_trx"; mysql learner -N -B -e "select n from rl_m where id = 1"; mysql learner -N -B -e "set innodb_lock_wait_timeout = 1; begin; select n from rl_m where id = 1 for update; commit;" 2>&1 | head -1; mysql learner -N -B -e "set innodb_lock_wait_timeout = 1; begin; select n from rl_m where id = 2 for update; commit;" 2>&1 | head -1; wait; echo "-- the holder has committed"
0
RUNNING	1	1
1
ERROR 1205 (HY000) at line 1: Lock wait timeout exceeded; try restarting transaction
2
-- the holder has committed
```

The same shape and three differences. The view that lists individual locks needs the performance schema, which is off on this server, so the transaction view's two counters are what is available here: one row locked, one table locked. On a server with it on there is one row per lock, naming the index and whether the lock covers the gap before the key as well as the key itself, which is a concept PostgreSQL has no equivalent of at this isolation level.

The contender for the held row failed with a numbered error rather than waiting, because the limit was lowered to one second first, and the contender for a different row succeeded at once. The clause spellings are the same two words for the strong mode, and the weak one is `FOR SHARE`, which replaced an older spelling that still appears in old code.

## SQLite has one lock

```console runnable
$ rm -f rl.db && sqlite3 rl.db "create table t (id integer primary key, n int); insert into t values (1, 1), (2, 2); select count(*) from t;"
2
```

```console runnable
$ ( { printf "begin immediate;\nupdate t set n = n + 1 where id = 1;\n.shell touch writer-ready\n"; sleep 6; printf "commit;\n"; } | sqlite3 rl.db > /dev/null 2>&1 ) & for i in $(seq 1 200); do [ -f writer-ready ] && break; sleep 0.1; done; sqlite3 rl.db "select n from t where id = 1"; sqlite3 rl.db "update t set n = n + 1 where id = 2" 2>&1 | head -1; sqlite3 -cmd ".timeout 8000" rl.db "update t set n = n + 1 where id = 2; select n from t where id = 2;"; wait; rm -f writer-ready; sqlite3 rl.db "select id, n from t order by id"
1
Error: stepping, database is locked (5)
3
1|2
2|3
```

There is no row lock to take, so there is no locking clause either. One writer holds the whole database, a reader goes on reading the old content, and a second writer touching an entirely different row is refused with the error every SQLite application has to handle. The third attempt is the same statement with a retry period, which waited for the writer to finish and then succeeded.

```console runnable
$ sqlite3 rl.db "pragma busy_timeout"
0
```

That retry period is zero unless the application sets it, which is why the default behaviour of two writers is an immediate error. Setting it is the SQLite equivalent of everything in this lesson: there are no modes to choose between, only how long you are prepared to wait for the one lock there is.

## What to take from this

A locking clause is a statement of intent made before the work rather than discovered during it. `FOR UPDATE` when you are about to change the row, `FOR SHARE` when you need it to stay as it is while you check something, and the two weaker modes are mostly taken for you.

Where the lock lives explains most of the surprises. It is a field in the row on the page, so holding a million row locks costs nothing and the lock view has no row for any of them. What the view does show is the weak table-level lock that says somebody in here is locking rows, the holder's own transaction id, which is what a waiter actually sleeps on, and a brief queue position while somebody is waiting.

Readers never wait. That one fact is why this is safe to use on a live system, and it is the thing to say first to anybody who thinks a locking clause will slow down their reports.

And decide how long you will wait. The default is for ever, the next lesson is about not waiting at all, and the lesson after that is about what the server does when two sessions wait on each other. The views used here come back in [[monitoring]], the transaction boundaries that release every lock are in [[transactions]], and the flag bits in the row header are the ones from [[mvcc-and-vacuum]].

```quiz
id: rl-where-the-lock-is
question: A row is locked with FOR UPDATE. Where is that recorded?
options:
  - text: In the row itself on the page, as an xmax with flag bits saying it is a lock
    correct: true
  - text: In the lock view, as a row of type tuple
  - text: In a lock table in shared memory, one entry per locked row
  - text: In the write-ahead log only
explain: There could be millions of row locks, so they are stored where the rows are and cost nothing to hold. This is why the lock view has no row for a locked row, and why the only way to see one is to read the raw page.
```

```quiz
id: rl-what-a-waiter-waits-on
question: A second session is blocked on a locked row. What does its wait event name?
options:
  - text: The holder's transaction id, because a waiter sleeps until that transaction ends
    correct: true
  - text: The row's position on the page
  - text: The table
  - text: The index used to find the row
explain: Whatever way the holder ends, commit or rollback, the waiter is woken by it. That is also why a vacuum cannot be what frees the waiter, and why the blocking helper function answers in process ids.
```

```quiz
id: rl-readers
question: A plain SELECT reads a row that another session holds FOR UPDATE. What happens?
options:
  - text: It returns at once with the row as it was
    correct: true
  - text: It waits for the holder to commit
  - text: It returns the new value the holder is about to write
  - text: It fails with an error about a locked row
explain: Readers do not block and are not blocked. This is why a locking clause is safe on a live system and why it does not slow down reporting queries on the same tables.
```

```quiz
id: rl-two-share-locks
question: Two sessions hold FOR SHARE on the same row. What is in the row's xmax?
options:
  - text: An id that stands for a set of transactions, with a flag saying it is not a transaction id
    correct: true
  - text: The newer of the two transaction ids
  - text: Both ids, in two separate fields
  - text: Zero, because share locks are held outside the page
explain: One field cannot hold two ids, so a multixact id is written instead. This is where the counter the freezing lesson warns about comes from, and it needs nothing exotic to produce.
```

```quiz
id: rl-key-share
question: One session holds FOR KEY SHARE on a row. Which update waits?
options:
  - text: An update of the key; an update of any other column goes through
    correct: true
  - text: Both, because any update conflicts with any lock
  - text: Neither, because key share conflicts with nothing
  - text: An update of any column, but only if the table has a foreign key
explain: A key-share lock protects only the key, which is exactly what a foreign key check needs from the row it points at. The pair of weak modes exists so that editing a parent row does not block inserting a child.
```

```quiz
id: rl-refusals
question: Why is FOR UPDATE refused on a query with GROUP BY, DISTINCT or an aggregate?
options:
  - text: Those rows are summaries of several table rows or of none, so there is nothing to lock
    correct: true
  - text: Locking is only allowed on single-table queries
  - text: The planner cannot predict how many rows will be returned
  - text: It is allowed, but only with an explicit table list
explain: The fix always has the same shape, locking in an inner query that selects real rows and summarising outside it. An outer join is refused for the related reason that it invents rows of nulls.
```

```quiz
id: rl-lock-timeout
question: A statement is waiting for a row lock and the lock timeout is at its default. How long does it wait?
options:
  - text: For ever, because the default is zero, which means no limit
    correct: true
  - text: One second, the deadlock check interval
  - text: Thirty seconds
  - text: Until the end of the transaction, then it fails
explain: An application waiting for ever on a lock is indistinguishable from outside from one that has hung. A bounded wait turns that into an error with its own message, which a retry can be built on, and which is distinguishable from a statement timeout in the log.
```

```quiz
id: rl-mysql-default
question: What is the biggest practical difference between PostgreSQL and InnoDB row locking?
options:
  - text: InnoDB waits fifty seconds by default and then fails the statement, while PostgreSQL waits for ever
    correct: true
  - text: InnoDB has no shared row lock
  - text: InnoDB locks the whole table instead
  - text: PostgreSQL cannot lock rows inside a transaction
explain: It means a MySQL application has always had to handle a lock timeout and a PostgreSQL one often has not. The clause spellings are nearly the same, and the lock inspection view needs the performance schema, which is off on this server.
```

```quiz
id: rl-sqlite-busy
question: A SQLite writer holds the database and a second connection updates a completely different row. What happens?
options:
  - text: It is refused immediately with a database is locked error, unless a retry period has been set
    correct: true
  - text: It succeeds, because the rows are different
  - text: It waits until the first writer commits
  - text: It succeeds in write-ahead mode and fails otherwise
explain: There are no row locks to take, so there is nothing for the rows being different to buy. Setting the retry period is the only choice available, and it is zero unless the application sets it.
```

```mistakes
- claim: A locked row shows up in the lock view, so an empty lock view means nothing is locked.
  fix: Row locks live in the row on the page. The view shows the table-level lock, the holder's transaction id and a brief queue position, never the rows.
- claim: A row lock blocks readers of that row.
  fix: Readers never block and are never blocked. A plain select returns the row as it was while the lock is held.
- claim: FOR SHARE guarantees the row will not change.
  fix: It guarantees nothing can change it while you hold it. The queue behind you moves the moment you commit.
- claim: An xmax with lock bits on a row means the row is still locked.
  fix: It is a record of a lock. The server decides by looking at what happened to the transaction those bits name, and the bits are cleared later by a vacuum or by pruning.
- claim: Only an explicit locking clause takes row locks.
  fix: Every update takes one, and every foreign key check takes a key-share lock on the parent row. Contention with no locking clause anywhere in the application is usually one of those two.
- claim: FOR KEY SHARE and FOR NO KEY UPDATE are legacy modes not worth knowing.
  fix: They are what updates and foreign keys take on your behalf. Knowing them is how you explain why one update waited and another did not.
- claim: A locking clause can go anywhere a WHERE clause can.
  fix: It goes at the very end of the statement, after any ordering, and it is refused on aggregates, grouping, distinct and the nullable side of an outer join.
- claim: FOR UPDATE OF takes the table's real name.
  fix: It takes an alias from the query's own FROM clause. Using the real name on an aliased query gets the relation not found in FROM clause error.
- claim: A waiting statement will eventually give up on its own.
  fix: The lock timeout is zero by default, which means no limit. Nothing gives up until somebody cancels it or the holder ends.
- claim: Locks can be released early with an unlock statement.
  fix: There is none. Every row lock is held until the transaction ends, which is why the length of a transaction is the length of the contention it causes.
```

## Practice

Three tasks in `/home/learner/lab/rl-lab`, each with its own folder and its own table.

```task
id: xl-what-a-lock-writes
title: Find where the lock is written
goal: |
  Work in `/home/learner/lab/rl-lab/one`. The table `rl_a (id int primary key, n int)` holds three
  rows and the raw page extension is installed.

  Start a background session that opens a transaction, takes `FOR UPDATE` on the row with id one and
  waits several seconds before committing, and wait for it to hold the row rather than sleeping.

  While it holds, record three things. In `locks.txt`, the lock type, mode and granted flag of every
  lock held by any other client backend, one line each of three fields separated by pipes, ordered by
  type and then mode. In `page.txt`, one line of `xmax_written|raw_flags` for the first line pointer
  of page zero, where the first field says whether the xmax is non-zero. In `read.txt`, the row with
  id one as read by an ordinary select, as `id|n`.

  After the holder has finished, record in `after.txt` one line of `live_rows|xmax_still_written`,
  proving the row is still there and still carries the lock record.
folder: /home/learner/lab/rl-lab/one
setup: |
  mkdir -p /home/learner/lab/rl-lab/one
  rm -f /home/learner/lab/rl-lab/one/*.txt
  psql -q -c "drop extension if exists pageinspect cascade" -c "create extension pageinspect" > /dev/null 2>&1
  psql -q -c "drop table if exists rl_a" 2>/dev/null
  psql -q -c "create table rl_a (id int primary key, n int)" -c "insert into rl_a select g, g from generate_series(1, 3) g" -c "vacuum rl_a"
hints:
  - 'Poll pg_locks for an exclusive lock on a transaction id held by a client backend other than your own, rather than sleeping a fixed time.'
  - 'The flag names come from heap_tuple_infomask_flags, whose raw_flags field is the one to print, and t_xmax has to go through text before it can be compared with a number.'
  - 'The holder locks the table and the index it used, so the lock view has four rows for it.'
solution: |
  cd /home/learner/lab/rl-lab/one
  ( psql -q -c "begin" -c "select id, n from rl_a where id = 1 for update" -c "select pg_sleep(8)" -c "commit" > /dev/null 2>&1 ) & for i in $(seq 1 200); do [ "$(psql -tAc "select count(*) from pg_locks l join pg_stat_activity a using (pid) where l.locktype = 'transactionid' and l.mode = 'ExclusiveLock' and a.pid <> pg_backend_pid() and a.backend_type = 'client backend'")" = "1" ] && break; sleep 0.1; done; psql -tA -F'|' -c "select l.locktype, l.mode, l.granted from pg_locks l join pg_stat_activity a using (pid) where a.pid <> pg_backend_pid() and a.backend_type = 'client backend' order by l.locktype, l.mode" > locks.txt; psql -tA -F'|' -c "select t_xmax::text::bigint <> 0 as xmax_written, (heap_tuple_infomask_flags(t_infomask, t_infomask2)).raw_flags from heap_page_items(get_raw_page('rl_a', 0)) where lp = 1" > page.txt; psql -tA -F'|' -c "select id, n from rl_a where id = 1" > read.txt; wait
  psql -tA -F'|' -c "select (select count(*) from rl_a) as live_rows, (select t_xmax::text::bigint <> 0 from heap_page_items(get_raw_page('rl_a', 0)) where lp = 1) as xmax_still_written" > after.txt
checks:
  - name: Four locks, and not one of them is the row
    run: cd /home/learner/lab/rl-lab/one && test -s locks.txt && cat locks.txt
    expect: |
      relation|RowShareLock|t
      relation|RowShareLock|t
      transactionid|ExclusiveLock|t
      virtualxid|ExclusiveLock|t
  - name: The lock is an xmax and two flag bits
    run: cd /home/learner/lab/rl-lab/one && test -s page.txt && cat page.txt
    expect: |
      t|{HEAP_XMAX_EXCL_LOCK,HEAP_XMAX_LOCK_ONLY,HEAP_XMIN_COMMITTED,HEAP_KEYS_UPDATED}
  - name: The reader was not blocked
    run: cd /home/learner/lab/rl-lab/one && test -s read.txt && cat read.txt
    expect: |
      1|1
  - name: The row is still there and still carries the record
    run: cd /home/learner/lab/rl-lab/one && test -s after.txt && cat after.txt
    expect: |
      3|t
```

```task
id: xl-who-waits-for-whom
title: Measure which modes conflict
goal: |
  Work in `/home/learner/lab/rl-lab/two`. The table `rl_b (id int primary key, n int)` holds three
  rows and the raw page extension is installed.

  For each of three pairs, start a background holder on the row with id one, wait for it to hold,
  then start a contender in the background and decide which of two things happened by polling - the
  contender finished, or it ended up waiting on a lock. Write `f` if it did not wait and `t` if it
  did, one line per pair in `waits.txt`, in this order: a share lock against a held share lock, an
  exclusive lock against a held share lock, and an update of the non-key column against a held key
  share lock.

  While two sessions hold the row for sharing, record in `multi.txt` whether the row's xmax is a
  reference to a set of transactions rather than a single one, read from the raw page.

  While the exclusive contender is waiting, record in `waiting.txt` one line of
  `wait_event|waiters_with_a_blocker|tuple_lock_mode`.

  Finally record in `done.txt` the row as it stands once every session has finished, as `id|n`.
folder: /home/learner/lab/rl-lab/two
setup: |
  mkdir -p /home/learner/lab/rl-lab/two
  rm -f /home/learner/lab/rl-lab/two/*.txt
  psql -q -c "drop extension if exists pageinspect cascade" -c "create extension pageinspect" > /dev/null 2>&1
  psql -q -c "drop table if exists rl_b" 2>/dev/null
  psql -q -c "create table rl_b (id int primary key, n int)" -c "insert into rl_b select g, g from generate_series(1, 3) g" -c "vacuum rl_b"
hints:
  - 'A contender that writes nothing cannot be detected as finished, so give the update a RETURNING clause and read each contender into its own file.'
  - 'The bit worth 4096 in t_infomask says the xmax is a reference to a set of transactions.'
  - 'The waiting session is the one whose wait_event_type is Lock, and the queue position is the lock of type tuple.'
solution: |
  cd /home/learner/lab/rl-lab/two
  ( psql -q -c "begin" -c "select id from rl_b where id = 1 for share" -c "select pg_sleep(10)" -c "commit" > /dev/null 2>&1 ) & for i in $(seq 1 200); do [ "$(psql -tAc "select count(*) from pg_locks l join pg_stat_activity a using (pid) where l.locktype = 'transactionid' and l.mode = 'ExclusiveLock' and a.pid <> pg_backend_pid() and a.backend_type = 'client backend'")" = "1" ] && break; sleep 0.1; done; rm -f s.out; ( psql -q -tAc "select id from rl_b where id = 1 for share" > s.out 2>&1 ) & for i in $(seq 1 200); do if [ -s s.out ]; then echo f > waits.txt; break; fi; if [ "$(psql -tAc "select count(*) from pg_stat_activity where wait_event_type = 'Lock' and backend_type = 'client backend'")" = "1" ]; then echo t > waits.txt; break; fi; sleep 0.1; done; psql -tAc "select (t_infomask & 4096) <> 0 from heap_page_items(get_raw_page('rl_b', 0)) where lp = 1" > multi.txt; rm -f u.out; ( psql -q -tAc "select id from rl_b where id = 1 for update" > u.out 2>&1 ) & for i in $(seq 1 200); do if [ -s u.out ]; then echo f >> waits.txt; break; fi; if [ "$(psql -tAc "select count(*) from pg_stat_activity where wait_event_type = 'Lock' and backend_type = 'client backend'")" = "1" ]; then echo t >> waits.txt; psql -tA -F'|' -c "select (select wait_event from pg_stat_activity where wait_event_type = 'Lock' and backend_type = 'client backend') as wait_event, (select count(*) from pg_stat_activity a where cardinality(pg_blocking_pids(a.pid)) > 0) as waiters_with_a_blocker, (select mode from pg_locks where locktype = 'tuple') as tuple_lock_mode" > waiting.txt; break; fi; sleep 0.1; done; wait
  ( psql -q -c "begin" -c "select id from rl_b where id = 1 for key share" -c "select pg_sleep(8)" -c "commit" > /dev/null 2>&1 ) & for i in $(seq 1 200); do [ "$(psql -tAc "select count(*) from pg_locks l join pg_stat_activity a using (pid) where l.locktype = 'transactionid' and l.mode = 'ExclusiveLock' and a.pid <> pg_backend_pid() and a.backend_type = 'client backend'")" = "1" ] && break; sleep 0.1; done; rm -f k.out; ( psql -q -tAc "update rl_b set n = n + 1 where id = 1 returning id" > k.out 2>&1 ) & for i in $(seq 1 200); do if [ -s k.out ]; then echo f >> waits.txt; break; fi; if [ "$(psql -tAc "select count(*) from pg_stat_activity where wait_event_type = 'Lock' and backend_type = 'client backend'")" = "1" ]; then echo t >> waits.txt; break; fi; sleep 0.1; done; wait
  psql -tA -F'|' -c "select id, n from rl_b where id = 1" > done.txt
checks:
  - name: Share and share agree, the stronger mode waits, and the key share lets a counter through
    run: cd /home/learner/lab/rl-lab/two && test -s waits.txt && cat waits.txt
    expect: |
      f
      t
      f
  - name: Two holders means a set rather than a transaction
    run: cd /home/learner/lab/rl-lab/two && test -s multi.txt && cat multi.txt
    expect: |
      t
  - name: What the waiter is queued behind
    run: cd /home/learner/lab/rl-lab/two && test -s waiting.txt && cat waiting.txt
    expect: |
      transactionid|1|AccessExclusiveLock
  - name: And the update happened in the end
    run: cd /home/learner/lab/rl-lab/two && test -s done.txt && cat done.txt
    expect: |
      1|2
```

```task
id: xl-bounded-and-refused
title: Bound the wait, and read the refusals
goal: |
  Work in `/home/learner/lab/rl-lab/three`. The table `rl_c (id int primary key, n int)` holds three
  rows.

  First record in `settings.txt` the deadlock check interval, the lock wait limit and whether lock
  waits are logged, as three lines of `name|setting` ordered by name.

  Then start a background holder on the row with id one and, while it holds, run the same locking
  select with a one second wait limit and record the error it ends with in `timeout.txt`, keeping only
  the line that starts with the word ERROR. Once the holder has gone, run it again with the same
  limit still set and record the id it returns in `through.txt`.

  Then record in `refused.txt` the first line of the error for each of four queries that the locking
  clause will not accept, in this order: one with an aggregate, one with GROUP BY, one with DISTINCT,
  and one applying the clause to the nullable side of an outer join.

  Finally record in `of.txt` the result of locking only the non-nullable side of that same outer join,
  as lines of `id|no_match` ordered by id.
folder: /home/learner/lab/rl-lab/three
setup: |
  mkdir -p /home/learner/lab/rl-lab/three
  rm -f /home/learner/lab/rl-lab/three/*.txt
  psql -q -c "drop table if exists rl_c" 2>/dev/null
  psql -q -c "create table rl_c (id int primary key, n int)" -c "insert into rl_c select g, g from generate_series(1, 3) g" -c "vacuum rl_c"
hints:
  - 'The three settings are in pg_settings under names containing deadlock, lock_timeout and lock_waits.'
  - 'Set the wait limit with its own -c option before the one holding the select, and filter the combined output for the line beginning with ERROR.'
  - 'The locking clause goes at the very end of the statement, after any ordering, and the one that is accepted names the table that has a real row for every output row.'
solution: |
  cd /home/learner/lab/rl-lab/three
  psql -tA -F'|' -c "select name, setting from pg_settings where name in ('deadlock_timeout', 'lock_timeout', 'log_lock_waits') order by name" > settings.txt
  ( psql -q -c "begin" -c "select id from rl_c where id = 1 for update" -c "select pg_sleep(8)" -c "commit" > /dev/null 2>&1 ) & for i in $(seq 1 200); do [ "$(psql -tAc "select count(*) from pg_locks l join pg_stat_activity a using (pid) where l.locktype = 'transactionid' and l.mode = 'ExclusiveLock' and a.pid <> pg_backend_pid() and a.backend_type = 'client backend'")" = "1" ] && break; sleep 0.1; done; psql -c "set lock_timeout = '1s'" -c "select id from rl_c where id = 1 for update" 2>&1 | grep -E "^ERROR" > timeout.txt; wait
  psql -q -tAc "set lock_timeout = '1s'; select id from rl_c where id = 1 for update" > through.txt
  psql -c "select count(*) from rl_c for update" 2>&1 | head -1 > refused.txt
  psql -c "select id from rl_c group by id for update" 2>&1 | head -1 >> refused.txt
  psql -c "select distinct id from rl_c for update" 2>&1 | head -1 >> refused.txt
  psql -c "select a.id from rl_c a left join rl_c b on b.id = a.id + 1 for update" 2>&1 | head -1 >> refused.txt
  psql -tA -F'|' -c "select a.id, b.id is null as no_match from rl_c a left join rl_c b on b.id = a.id + 1 order by a.id for update of a" > of.txt
checks:
  - name: A second to notice a deadlock, no limit on waiting, and nothing logged
    run: cd /home/learner/lab/rl-lab/three && test -s settings.txt && cat settings.txt
    expect: |
      deadlock_timeout|1000
      lock_timeout|0
      log_lock_waits|off
  - name: The bounded wait ended in an error of its own
    run: cd /home/learner/lab/rl-lab/three && test -s timeout.txt && cat timeout.txt
    expect: |
      ERROR:  canceling statement due to lock timeout
  - name: The statement went through once the row was free, and the clause named the right side
    run: cd /home/learner/lab/rl-lab/three && test -s through.txt && test -s of.txt && cat through.txt of.txt
    expect: |
      1
      1|f
      2|f
      3|t
  - name: The four shapes the clause refuses
    run: cd /home/learner/lab/rl-lab/three && test -s refused.txt && cat refused.txt
    expect: |
      ERROR:  FOR UPDATE is not allowed with aggregate functions
      ERROR:  FOR UPDATE is not allowed with GROUP BY clause
      ERROR:  FOR UPDATE is not allowed with DISTINCT clause
      ERROR:  FOR UPDATE cannot be applied to the nullable side of an outer join
```
