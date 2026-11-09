---
id: the-lock-manager
title: "The lock manager"
objective: "Read pg_locks row by row, and say how fast path locking and the shared lock table interact."
objectives:
  - "Name the lock the server takes for a plain select, an insert and a transaction id."
  - "Read the fastpath column, and say when a lock is moved out of a backend into the shared table."
  - "Find which session blocks which with pg_blocking_pids and the log."
  - "Size the shared lock table from max_locks_per_transaction, and recognise the error when it runs out."
---

The [[locking]] module was about lock modes: which of them conflict, which statement takes which, and what to do when two sessions want the same row. This lesson is about the thing that holds them. Every lock in this server is an entry in a hash table in shared memory, and that table is sized once at startup out of three settings and never grows on demand the way a cache does. A lock is a tag of a few bytes saying what is locked, a mode, and a queue of waiters; granting one is a hash lookup and a couple of pointer writes, and that is why this server can hold hundreds of thousands of them without noticing.

Two things make reading it interesting. The first is that most locks never go into that table at all. A plain select takes the weakest relation lock there is, and if nothing strong is held on that relation the backend writes it into a small array of its own instead, with no shared memory touched and no lock on the lock table taken. That is the fast path, and `pg_locks` has a column that tells you which side of it a lock is on. The second is what happens when a strong locker arrives: every fast path lock on that relation has to be found and moved into the shared table before the strong lock can be considered, which is work the strong locker does on everybody else's behalf, and it is visible.

The lab is a cluster of our own, with the lock wait logging on and the deadlock timeout at one second so that a wait leaves a line in the log.

```console runnable
$ cd /home/learner/lab && rm -rf lk && mkdir -p lk && cd /home/learner/lab/lk && W=/home/learner/lab/lk && initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1 && printf '%s\n' "port = 5547" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" "log_lock_waits = on" "deadlock_timeout = 1s" >> pgd/postgresql.conf && pg_ctl -D pgd -l lab.log start > /dev/null 2>&1 && for I in 1 2 3 4 5; do pg_isready -h $W -p 5547 -q && break; sleep 1; done; Q="psql -w -X -h $W -p 5547 -d postgres"; $Q -tAc "select current_setting('port') as the_port, current_setting('max_locks_per_transaction') as max_locks_per_transaction, current_setting('max_connections') as max_connections, current_setting('max_prepared_transactions') as max_prepared_transactions"
5547|64|100|0
```

The shared lock table starts with room for a number the server works out from three settings. `max_locks_per_transaction` is 64 by default, and it is multiplied by the connections the cluster can have plus the prepared transactions it allows.

```console runnable
$ $Q -tAc "select current_setting('max_locks_per_transaction')::int * (current_setting('max_connections')::int + current_setting('max_prepared_transactions')::int) as entries_the_shared_table_starts_with"
6400
```

That number is the arithmetic the documentation gives, and the last section of this lesson is about what it means in practice, which is not a hard ceiling but is not a decoration either. One table of two rows to lock.

```console runnable
$ $Q -q -c "create table t (id int primary key, note text) with (autovacuum_enabled = false)" -c "insert into t values (1, 'one'), (2, 'two')" && $Q -tAc "select count(*) as the_rows from t"
2
```

## What one session holds

Start with a session that is doing nothing in particular. The query against `pg_locks` is itself a statement, so it locks what it reads.

```console runnable
$ $Q -tAc "select locktype, mode, granted, fastpath from pg_locks where pid = pg_backend_pid() order by locktype, mode"
relation|AccessShareLock|t|t
virtualxid|ExclusiveLock|t|t
```

Two rows, and both of them are worth naming. The `relation` row is the `AccessShareLock` this query holds on `pg_locks` itself, because reading a relation takes the weakest lock there is. The `virtualxid` row is the lock every backend holds on its own virtual transaction id, which exists so that somebody who needs to wait for this session has something to wait on: a read only transaction never gets a real transaction id, as the first lesson of this module showed, so the virtual id is the only name it has.

Now a transaction that reads a table.

```console runnable
$ $Q -tA -c "begin" -c "select count(*) from t" -c "select locktype, relation::regclass::text as what, mode, granted, fastpath from pg_locks where pid = pg_backend_pid() order by locktype, what" -c "commit"
BEGIN
2
relation|pg_locks|AccessShareLock|t|t
relation|t|AccessShareLock|t|t
relation|t_pkey|AccessShareLock|t|t
virtualxid||ExclusiveLock|t|t
COMMIT
```

Three relation locks for one count, and that is the right number. The table is locked, the index is locked because the planner considered it, and `pg_locks` is locked because the second statement reads it. All three are `AccessShareLock`, all three are granted, and all three have `fastpath` set to true, which is the subject of the next section but one.

A write is different.

```console runnable
$ $Q -tA -c "begin" -c "insert into t values (3, 'three')" -c "select locktype, mode, granted, fastpath from pg_locks where pid = pg_backend_pid() order by locktype, mode" -c "rollback"
BEGIN
INSERT 0 1
relation|AccessShareLock|t|t
relation|RowExclusiveLock|t|t
transactionid|ExclusiveLock|t|f
virtualxid|ExclusiveLock|t|t
ROLLBACK
```

The insert took `RowExclusiveLock` on the table, which is the mode every write takes and which conflicts only with the modes that rewrite or lock a whole table. The new row is the `transactionid` lock: a transaction that has written has a real transaction id, and it takes an exclusive lock on that id so that another session which has to wait for it can wait on that lock rather than polling. The important column is the last one. The transaction id lock is not on the fast path, and nothing but a relation lock ever is.

## The sixteen columns

`pg_locks` is a view over the whole lock manager, and it has sixteen columns because a lock tag can describe sixteen kinds of thing.

```console runnable
$ $Q -tAc "select count(*) as columns_in_pg_locks from information_schema.columns where table_name = 'pg_locks'"
16
```

```console runnable
$ $Q -tAc "select string_agg(column_name, ' ' order by ordinal_position) as the_columns from information_schema.columns where table_name = 'pg_locks'"
locktype database relation page tuple virtualxid transactionid classid objid objsubid virtualtransaction pid mode granted fastpath waitstart
```

The first ten are the tag: `locktype` says which shape it is, and then the columns that apply to that shape are filled in and the rest are null. A relation lock fills in `database` and `relation`. A page lock adds `page`, a tuple lock adds `tuple` on top of that, a `transactionid` lock fills in `transactionid` and nothing else, and an object lock uses `classid`, `objid` and `objsubid` to name a catalogue row. The last six are the state: who holds it, in what mode, whether it was granted, whether it is on the fast path, and since version 14, when the wait began.

## The fast path

The fast path exists because the overwhelming majority of locks in a busy cluster are weak relation locks taken by ordinary queries, and putting all of them in one shared hash table makes that table the hottest structure in the server. So a backend that wants `AccessShareLock`, `RowShareLock` or `RowExclusiveLock` on a relation that nobody holds a strong lock on writes the lock into an array in its own slot of shared memory, which no other backend reads in the normal case.

The array is not infinite. Make 250 tables to lock.

```console runnable
$ $Q -q -c "do \$q\$ begin for i in 1..250 loop execute format('create table lk_%s (id int)', i); end loop; end \$q\$" && $Q -tAc "select count(*) as tables_in_the_schema from pg_class where relkind = 'r' and relnamespace = 'public'::regnamespace"
251
```

Then one transaction that touches eighty of them.

```console runnable
$ $Q -tA -c "begin" -c "do \$q\$ begin for i in 1..80 loop execute format('select count(*) from lk_%s', i); end loop; end \$q\$" -c "select count(*) filter (where fastpath) as on_the_fast_path, count(*) filter (where not fastpath) as in_the_shared_table from pg_locks where locktype = 'relation' and pid = pg_backend_pid()" -c "commit" | sed -n '3p'
64|17
```

Sixty four locks went on the fast path and the rest went into the shared table. The sixty four is not a coincidence: in this version the number of fast path slots a backend gets is derived from `max_locks_per_transaction`, which is 64 here, and the seventeen in the shared table are the eighty tables minus the sixty four that fitted plus the lock on `pg_locks` for the query that read it. A transaction that touches more relations than its fast path can hold does not fail and does not slow down visibly; it just starts using the shared table, which is what the fast path was avoiding.

## When a strong lock arrives

Here is the part worth seeing. A session in the background opens a transaction, reads the table, and sits there.

```console runnable
$ (psql -w -X -h $W -p 5547 -d postgres -c "begin" -c "select count(*) from t" -c "select pg_sleep(40)" > /dev/null 2>&1 &) ; for I in 1 2 3 4 5 6 7 8; do [ "$($Q -tAc "select count(*) from pg_locks where relation = 't'::regclass and mode = 'AccessShareLock'")" = "1" ] && break; sleep 1; done; $Q -tAc "select mode, granted, fastpath from pg_locks where relation = 't'::regclass order by mode"
AccessShareLock|t|t
```

One `AccessShareLock`, granted, on the fast path. Now a second session asks for `AccessExclusiveLock` on the same table, which conflicts with everything, and sits waiting for it.

```console runnable
$ (psql -w -X -h $W -p 5547 -d postgres -c "begin" -c "lock table t in access exclusive mode" -c "select pg_sleep(40)" > /dev/null 2>&1 &) ; for I in 1 2 3 4 5 6 7 8; do [ "$($Q -tAc "select count(*) from pg_locks where relation = 't'::regclass and not granted")" = "1" ] && break; sleep 1; done; $Q -tAc "select mode, granted, fastpath from pg_locks where relation = 't'::regclass order by granted desc, mode"
AccessShareLock|t|f
AccessExclusiveLock|f|f
```

The reader's lock is still granted and still `AccessShareLock`, but `fastpath` is now false. Nobody touched the reader. What happened is that the strong locker, before it could even find out whether its request conflicts, had to go through every backend's fast path array looking for locks on this relation and move the ones it found into the shared table, because the shared table is the only place a conflict can be seen. That transfer is the cost of a strong lock on a busy table, and it is why one `ALTER TABLE` on a relation that two hundred sessions are reading is more expensive than the same statement on a quiet one.

The waiter is in the activity view as a lock wait.

```console runnable
$ $Q -tAc "select wait_event_type, wait_event, state from pg_stat_activity where wait_event_type = 'Lock'"
Lock|relation|active
```

`wait_event_type` of `Lock` means a heavyweight lock in this manager, and `wait_event` of `relation` is the locktype it is waiting for. The function that answers the question an operator actually has is `pg_blocking_pids`.

```console runnable
$ $Q -tAc "select array_length(pg_blocking_pids(pid), 1) as how_many_block_it, pg_blocking_pids(pid) = array(select p.pid from pg_stat_activity p where p.wait_event_type is distinct from 'Lock' and p.backend_type = 'client backend' and p.pid <> pg_backend_pid()) as and_it_is_the_reader from pg_stat_activity where wait_event_type = 'Lock'"
1|t
```

One process blocks it, and that process is the reader. The function walks the lock's queue and reports the pids it would have to wait for, which is more useful than it sounds: in a chain of three waiters it reports only the ones actually in the way.

The ungranted lock is in `pg_locks` too, with the column that says when the wait started.

```console runnable
$ $Q -tAc "select locktype, mode, granted, waitstart is not null as it_records_when_the_wait_began from pg_locks where not granted"
relation|AccessExclusiveLock|f|t
```

## The log line

With `log_lock_waits` on, a wait that lasts longer than `deadlock_timeout` leaves a line in the log. That is the same timer the deadlock detector uses, which is deliberate: the server has to wake up a waiter after that long anyway to look for a cycle, so reporting the wait is free.

```console runnable
$ sleep 2 ; grep -c "still waiting" lab.log ; grep -m 1 -o "process [0-9]* still waiting for [A-Za-z]* on relation [0-9]* of database [0-9]* after [0-9.]* ms" lab.log | sed -E "s/[0-9]+(\.[0-9]+)?/N/g"
1
process N still waiting for AccessExclusiveLock on relation N of database N after N ms
```

The pids, the relation oid and the duration are masked here because they move, but the shape is the thing to recognise. The server names the mode it is waiting for and the relation by oid, so turning that into a table name means a query against `pg_class` after the fact, and the duration is at least `deadlock_timeout` by construction.

## Giving up instead of waiting

A waiter does not have to wait forever. `lock_timeout` is a per session setting, and a statement that cannot get its lock in that long is cancelled.

```console runnable
$ $Q -tA -c "begin" -c "set lock_timeout = '200ms'" -c "select count(*) from t" -c "rollback" 2>&1 | head -4
BEGIN
SET
ERROR:  canceling statement due to lock timeout
LINE 1: select count(*) from t
```

The strong locker from the previous section is still waiting on our reader, and our plain select queued behind it rather than joining the reader, because a request that conflicts with a queued request waits too. Two hundred milliseconds later the server cancelled it. That is the setting to use in a migration script: it turns an unbounded wait into a failure you can retry, which is almost always the behaviour you want from automation.

End the two sessions and the locks go with them.

```console runnable
$ $Q -tAc "select count(pg_terminate_backend(pid)) as sessions_ended from pg_stat_activity where pid <> pg_backend_pid() and backend_type = 'client backend'" ; for I in 1 2 3 4 5 6; do [ "$($Q -tAc "select count(*) from pg_locks where relation = 't'::regclass")" = "0" ] && break; sleep 1; done; $Q -tAc "select count(*) as locks_left_on_the_table from pg_locks where relation = 't'::regclass"
2
0
```

## The deadlock detector

A deadlock is two transactions each waiting for a lock the other holds, and nothing in the lock manager prevents it. What the server does instead is wait: a backend that has been blocked for `deadlock_timeout` wakes up and walks the wait graph looking for a cycle through itself, and if it finds one it aborts its own transaction.

Two sessions update the same two rows in opposite order.

```console runnable
$ (psql -w -X -h $W -p 5547 -d postgres -c "begin" -c "update t set note = 'a' where id = 1" -c "select pg_sleep(3)" -c "update t set note = 'a' where id = 2" -c "commit" > /dev/null 2>&1 &) ; sleep 1 ; psql -w -X -h $W -p 5547 -d postgres -tA -c "begin" -c "update t set note = 'b' where id = 2" -c "select pg_sleep(6)" -c "update t set note = 'b' where id = 1" -c "commit" 2>&1 | grep -E "ERROR|DETAIL|HINT" | sed -E "s/[0-9]+/N/g" | head -3
ERROR:  deadlock detected
DETAIL:  Process N waits for ShareLock on transaction N; blocked by process N.
HINT:  See server log for query details.
```

The session that closed the cycle is the one that was aborted, and it is the one that found it, because the detector runs in the waiting backend. The `DETAIL` names the processes and the transaction ids involved, which is masked here because they move, and the `HINT` points at the log, where the server writes the queries each process was running.

```console runnable
$ sleep 3 ; grep -c "deadlock detected" lab.log ; $Q -tAc "select id, note from t order by id" ; $Q -tAc "select count(*) as sessions_left from pg_stat_activity where backend_type = 'client backend' and pid <> pg_backend_pid()"
1
1|a
2|a
0
```

The other transaction was never touched and committed normally, which is why both rows say `a`. That is the whole contract of the detector: a deadlock costs one transaction, after a delay of about `deadlock_timeout`, and the only tuning knob is that delay. Raising it makes a real deadlock take longer to resolve; lowering it makes every ordinary lock wait pay for a graph walk.

## Predicate locks

The [[isolation-levels]] module's serializable level needs to know which rows a transaction read, not just which ones it wrote, and it records that in a second lock manager of its own. The locks it takes are called SIRead locks and they appear in the same view.

```console runnable
$ $Q -tA -c "begin isolation level serializable" -c "select count(*) from t where id = 1" -c "select locktype, mode, granted from pg_locks where mode = 'SIReadLock' order by locktype" -c "commit" | sed -n '3,4p'
page|SIReadLock|t
tuple|SIReadLock|t
```

One `select` of one row by primary key took two of them: one on the tuple it read and one on the page, because the predicate lock manager promotes a set of tuple locks to a page lock and a set of page locks to a relation lock as a transaction reads more, to keep its own table from filling up. An SIRead lock conflicts with nothing and blocks nobody. It exists only so that a later writer can discover that somebody read what it is about to change, which is how a serialization failure is raised.

It has settings of its own, with the same shape as the heavyweight ones.

```console runnable
$ $Q -tAc "select name, setting from pg_settings where name in ('max_pred_locks_per_transaction', 'max_pred_locks_per_relation', 'max_pred_locks_per_page') order by name"
max_pred_locks_per_page|2
max_pred_locks_per_relation|-2
max_pred_locks_per_transaction|64
```

`max_pred_locks_per_transaction` sizes that table the way `max_locks_per_transaction` sizes the main one. The other two are the promotion thresholds, and the negative value is a divisor rather than a count: minus two means promote when a transaction holds locks on more than half the pages of a relation.

## Object locks and advisory locks

Not everything lockable is a relation. Changing a catalogue row that has no table of its own takes an object lock, which names the catalogue and the row by oid.

```console runnable
$ $Q -tA -c "begin" -c "comment on schema public is 'lab'" -c "select locktype, classid::regclass::text as the_catalogue, objid, mode from pg_locks where locktype = 'object' and pid = pg_backend_pid()" -c "rollback" | sed -n '3p'
object|pg_namespace|2200|ShareUpdateExclusiveLock
```

The catalogue is `pg_namespace` and the oid is 2200, which is the `public` schema. The mode is `ShareUpdateExclusiveLock`, which is the mode this server uses for changes that must not run twice at once but need not block readers.

Advisory locks are the other end of the spectrum: locks with no meaning to the server at all, which exist so that an application can use this lock manager for its own purposes.

```console runnable
$ $Q -tA -c "select pg_advisory_lock(42)" -c "select locktype, classid, objid, objsubid, mode, granted, fastpath from pg_locks where locktype = 'advisory'" -c "select pg_advisory_unlock_all()" | sed -n '2p'
advisory|0|42|1|ExclusiveLock|t|f
```

The tag is two 32 bit halves of the number we passed, or the whole 64 bit number split across `classid` and `objid`, and `objsubid` of 1 says it was the single argument form. An advisory lock is never on the fast path, which matters: a job queue that takes one per worker is using the shared lock table, and ten thousand of them are ten thousand entries in it.

```console runnable
$ $Q -tAc "select count(*) as advisory_functions from pg_proc where proname like 'pg_%advisory%' and pronamespace = 'pg_catalog'::regnamespace"
21
```

Twenty one functions cover the combinations: shared or exclusive, session lifetime or transaction lifetime, waiting or returning false immediately, one argument or two, and the unlock functions beside them.

## The settings

Four settings matter here, and two of them have appeared already.

```console runnable
$ $Q -tAc "select name, setting, unit from pg_settings where name in ('max_locks_per_transaction', 'deadlock_timeout', 'log_lock_waits', 'lock_timeout') order by name"
deadlock_timeout|1000|ms
lock_timeout|0|ms
log_lock_waits|on|
max_locks_per_transaction|64|
```

`max_locks_per_transaction` needs a restart, because the table it sizes is allocated at startup. `deadlock_timeout` and `log_lock_waits` can be changed in a session or reloaded. `lock_timeout` at zero means no limit, which is the default and is what you override in a script.

## Running out of room

Now the part the arithmetic at the top was for. Restart the cluster with a small limit and a small connection count, so that the shared lock table starts with room for two hundred entries rather than six thousand four hundred.

```console runnable
$ pg_ctl -D pgd -m fast stop > /dev/null 2>&1 && printf '%s\n' "max_locks_per_transaction = 10" "max_connections = 20" >> pgd/postgresql.conf && pg_ctl -D pgd -l lab.log start > /dev/null 2>&1 && for I in 1 2 3 4 5 6 7 8; do pg_isready -h $W -p 5547 -q && break; sleep 1; done; $Q -tAc "select current_setting('max_locks_per_transaction') as max_locks_per_transaction, current_setting('max_connections') as max_connections, current_setting('max_locks_per_transaction')::int * current_setting('max_connections')::int as entries_the_shared_table_starts_with"
10|20|200
```

The fast path shrank with it, because the slots come out of the same setting.

```console runnable
$ $Q -tA -c "begin" -c "do \$q\$ begin for i in 1..80 loop execute format('select count(*) from lk_%s', i); end loop; end \$q\$" -c "select count(*) filter (where fastpath) as on_the_fast_path, count(*) filter (where not fastpath) as in_the_shared_table from pg_locks where locktype = 'relation' and pid = pg_backend_pid()" -c "commit" | sed -n '3p'
16|65
```

Sixteen on the fast path now rather than sixty four, and the other sixty five in the shared table. Then lock all 250 tables in one transaction, which is 250 entries against a table sized for 200.

```console runnable
$ $Q -tA -c "begin" -c "do \$q\$ begin for i in 1..250 loop execute format('lock table lk_%s in access exclusive mode', i); end loop; end \$q\$" -c "select count(*) as relation_locks_i_hold from pg_locks where locktype = 'relation' and pid = pg_backend_pid()" -c "commit" | sed -n '3p'
251
```

It worked. The setting sizes the table's initial allocation, and the hash table can grow into whatever shared memory is left over after everything else was allocated, so the arithmetic is a floor and not a ceiling. What it is not is unlimited.

```console runnable
$ $Q -tA -c "begin" -c "do \$q\$ begin for i in 1..5000 loop perform pg_advisory_xact_lock(i); end loop; end \$q\$" -c "rollback" 2>&1 | head -4
BEGIN
ERROR:  out of shared memory
HINT:  You might need to increase "max_locks_per_transaction".
CONTEXT:  SQL statement "SELECT pg_advisory_xact_lock(i)"
```

Five thousand advisory locks in one transaction exhausted the spare shared memory, and the error is the one everybody meets eventually: `out of shared memory`, with a hint naming the setting to raise. The thing worth knowing is which workloads get there. A transaction that touches a partitioned table with a thousand partitions takes a lock per partition. A migration that locks every table in a schema takes one each. A job queue built on advisory locks takes one per job. None of those is unusual, and all of them scale with something the application controls, which is why this error arrives in production rather than in testing.

The failed transaction's locks go when it rolls back, as every lock does.

```console runnable
$ $Q -tAc "select count(*) as locks_left from pg_locks where pid = pg_backend_pid() and locktype = 'advisory'"
0
```

## MySQL

Row locks in that engine are not in the row and not in a general purpose lock manager either: they are in the engine, in memory, and the only way to see them is the performance schema, which is off on this server.

```console runnable
$ mysql learner -N -e "select concat('rows in data_locks ', count(*)) from performance_schema.data_locks" ; mysql learner -N -e "select concat('and in metadata_locks ', count(*)) from performance_schema.metadata_locks"
rows in data_locks 0
and in metadata_locks 0
```

Both tables exist and both are empty, which is the practical shape of it. With the performance schema off, the lockers of a row are not observable at all; you can see that a transaction is waiting from the transaction list, and that is all.

```console runnable
$ mysql learner -N -e "select concat('lock wait timeout ', @@innodb_lock_wait_timeout, ' seconds and deadlock detection ', @@innodb_deadlock_detect)"
lock wait timeout 50 seconds and deadlock detection 1
```

The two settings are the difference in philosophy. That engine has a lock wait timeout of fifty seconds applied to every row lock wait, so a wait ends by itself rather than needing a `lock_timeout` set by the client, and it has a deadlock detector that is on by default and can be turned off, in which case the timeout is what breaks the cycle.

```console runnable
$ mysql learner -N -e "select concat('tables anywhere named after a lock ', count(*), ' and all of them are in ', group_concat(distinct table_schema)) from information_schema.tables where table_name like '%lock%'"
tables anywhere named after a lock 9 and all of them are in performance_schema,sys
```

Nine tables anywhere in the server have a name mentioning a lock, and all of them are in the performance schema or the `sys` views built on it, which is the same answer as the previous lessons: the information exists as instrumentation rather than as a catalogue you can join against.

## SQLite

One file and one writer means there is no lock manager to read.

```console runnable
$ stdbuf -oL sqlite3 lk.db "create table r (id int)" "insert into r values (1)" "select 'locking mode ' || (select * from pragma_locking_mode())" "select 'busy timeout ' || (select * from pragma_busy_timeout())" "select 'rows ' || count(*) from r" && rm -f lk.db
locking mode normal
busy timeout 0
rows 1
```

The locking mode is the file level one, and the whole scheme is five states a connection moves through: unlocked, shared while reading, reserved once it intends to write, pending while it waits for readers to finish, and exclusive while it writes. There are no rows in it and no modes beyond that, so there is nothing to query. The one setting that matters is `busy_timeout`, which is zero here: a connection that cannot get the lock it needs fails immediately rather than waiting, and setting a timeout is how a library makes it wait instead.

## The three engines

```console runnable
$ $Q -tAc "select e as engine, w as where_the_locks_live, h as how_many from (values ('postgres', 'one hash table in shared memory, plus a fast path array per backend', 'sized by max_locks_per_transaction times the connections'), ('mysql', 'in the engine, with a separate metadata lock manager above it', 'reported only when the performance schema is on'), ('sqlite', 'in the file itself, as five states one connection at a time', 'one writer, so there is nothing to count')) as s(e, w, h)"
postgres|one hash table in shared memory, plus a fast path array per backend|sized by max_locks_per_transaction times the connections
mysql|in the engine, with a separate metadata lock manager above it|reported only when the performance schema is on
sqlite|in the file itself, as five states one connection at a time|one writer, so there is nothing to count
```

## Clearing up

The cluster stops, the folder goes, and the nine processes of the course cluster are the only thing left running.

```console runnable
$ cd /home/learner/lab/lk && pg_ctl -D pgd -m fast stop > /dev/null 2>&1 ; cd /home/learner/lab && rm -rf lk && ls -1 /home/learner/lab | wc -l && pgrep -c postgres
1
9
[exit 0]
```

```quiz
id: q-lk-virtualxid
question: "A session that has only read holds one lock besides the relation locks of its query. Which?"
options:
  - text: "An exclusive lock on its own virtual transaction id"
    correct: true
    explain: "A read only transaction gets no real transaction id, so the virtual id is the only name another session can wait on."
  - text: "An exclusive lock on its real transaction id"
    why: "It has no real transaction id until it writes something, which is why the virtual one exists."
  - text: "A share lock on the database"
    why: "There is no such lock in this manager, and nothing locks a database for an ordinary query."
  - text: "Nothing at all, because reads take no locks"
    why: "Reads take AccessShareLock on every relation they touch, and this one lock besides."
```

```quiz
id: q-lk-fastpath
question: "What goes on the fast path?"
options:
  - text: "A weak relation lock, when nothing strong is held on that relation and the backend has a slot free"
    correct: true
    explain: "The three weak relation modes qualify. The lock is written into an array in the backend's own slot, with no shared memory touched."
  - text: "Every lock a backend takes"
    why: "The transaction id lock in this lesson had fastpath false, and nothing but a relation lock is ever on it."
  - text: "Any lock taken by a read only transaction"
    why: "The mode and the relation decide it, not whether the transaction has written."
  - text: "The first lock of each transaction"
    why: "Eighty relation locks in one transaction put sixty four on the fast path, not one."
```

```quiz
id: q-lk-transfer
question: "A reader's fast path lock shows fastpath false a moment later and nobody touched the reader. What happened?"
options:
  - text: "Somebody asked for a strong lock on that relation, and the request moved every fast path lock on it into the shared table"
    correct: true
    explain: "A conflict can only be seen in the shared table, so the strong locker transfers everybody else's locks before its request can be judged."
  - text: "The reader's transaction ended and started again"
    why: "The lock was still granted to the same session in the same transaction throughout."
  - text: "The fast path array filled up"
    why: "That would put the next lock in the shared table, not move one that is already granted."
  - text: "A checkpoint flushed the lock manager"
    why: "Locks live in shared memory and are never written to disk, so a checkpoint has nothing to do with them."
```

```quiz
id: q-lk-columns
question: "A row of pg_locks has locktype of tuple. Which columns of the tag are filled in?"
options:
  - text: "database, relation, page and tuple"
    correct: true
    explain: "A tuple lock names a row, so it needs the relation, the page inside it and the line pointer, with the database above all three."
  - text: "Only tuple"
    why: "A line pointer number means nothing without the page and relation it sits in."
  - text: "classid, objid and objsubid"
    why: "Those three are the object locktype, which names a catalogue row rather than a heap row."
  - text: "All sixteen"
    why: "Every locktype fills in the columns of its own tag and leaves the rest null."
```

```quiz
id: q-lk-blocking
question: "Which answers the question of who is blocking a waiting session?"
options:
  - text: "pg_blocking_pids on the waiter's pid"
    correct: true
    explain: "It walks the lock's queue and reports only the pids actually in the way, which a join against pg_locks will not do for you."
  - text: "The granted column of pg_locks on its own"
    why: "That tells you the session is waiting and on what, but not which of the holders is in the way."
  - text: "The wait_event column of the activity view"
    why: "That names the locktype being waited for, which is a kind rather than a session."
  - text: "The deadlock detector, once it runs"
    why: "That only reports when it finds a cycle, and most waits are not cycles."
```

```quiz
id: q-lk-timeout
question: "What does lock_timeout do?"
options:
  - text: "Cancels a statement that has waited that long for a lock"
    correct: true
    explain: "Our select was cancelled after two hundred milliseconds with an error naming the lock timeout, which turns an unbounded wait into a failure a script can retry."
  - text: "Cancels any statement that runs that long"
    why: "That is statement_timeout. This one counts only time spent waiting for a lock."
  - text: "Sets how long the deadlock detector waits before looking for a cycle"
    why: "That is deadlock_timeout, which is a different setting with a different job."
  - text: "Releases a lock the session already holds after that long"
    why: "A granted lock is held until the transaction ends. Nothing takes one away."
```

```quiz
id: q-lk-deadlock
question: "Two transactions deadlock. Which one is aborted?"
options:
  - text: "The one whose wait completed the cycle, because the detector runs in the waiting backend that finds it"
    correct: true
    explain: "The other transaction never noticed and committed normally, which is why both rows ended up with its value."
  - text: "The older of the two"
    why: "Age does not come into it. The backend that detects the cycle is the one that aborts itself."
  - text: "Both of them"
    why: "Breaking the cycle needs one victim, and the survivor carries on untouched."
  - text: "Whichever one holds fewer locks"
    why: "There is no such comparison in the detector."
```

```quiz
id: q-lk-sireadlock
question: "What is an SIRead lock for?"
options:
  - text: "Recording that a serializable transaction read something, so that a later writer can discover the conflict"
    correct: true
    explain: "It conflicts with nothing and blocks nobody. It is evidence for the serialization check rather than a lock in the ordinary sense."
  - text: "Blocking writers out of rows a serializable transaction has read"
    why: "Then serializable would behave like repeatable read with share locks, which is exactly what this server avoids."
  - text: "Holding a snapshot open"
    why: "A snapshot is held by the transaction itself, as the second lesson of this module showed."
  - text: "Protecting an index page during a scan"
    why: "That is a lightweight lock inside the access method, which never appears in pg_locks."
```

```quiz
id: q-lk-out-of-memory
question: "A transaction fails with out of shared memory and a hint about max_locks_per_transaction. What is the shape of the problem?"
options:
  - text: "It needed more lock entries than the table was sized for plus whatever shared memory was spare"
    correct: true
    explain: "250 relation locks fitted a table sized for 200 because the hash table grows into the spare memory, and 5000 advisory locks did not."
  - text: "It took more than max_locks_per_transaction locks, which is a hard per transaction limit"
    why: "The setting is a sizing hint. Our transaction held 250 locks against a setting of 10 without an error."
  - text: "It ran out of memory in the backend"
    why: "The error names shared memory, which is allocated once at startup for the whole cluster."
  - text: "Too many sessions were connected"
    why: "Connections size the table, but one transaction taking thousands of locks is what exhausts it."
```

## What to remember

Every heavyweight lock is an entry in one hash table in shared memory, sized at startup from `max_locks_per_transaction` times the connections plus the prepared transactions, which is 6400 entries by default.

A weak relation lock goes into an array in the backend's own slot instead, which is the fast path; the number of slots comes from the same setting, and nothing but a relation lock is ever on it.

A strong lock request moves every fast path lock on that relation into the shared table before it can be judged, because a conflict can only be seen there.

A session that has only read holds an exclusive lock on its virtual transaction id; a session that has written holds one on its real transaction id too, and that is what a waiter waits on.

`pg_locks` has sixteen columns: ten that make up the tag, and six that say who holds it, in what mode, whether it was granted, whether it is on the fast path, and when the wait began.

`pg_blocking_pids` answers who is in the way, and with `log_lock_waits` on a wait longer than `deadlock_timeout` leaves a line in the log naming the mode and the relation oid.

`lock_timeout` cancels a statement that has waited too long for a lock, which is the setting a migration script sets; `statement_timeout` is a different thing.

The deadlock detector runs in a backend that has waited for `deadlock_timeout`, walks the wait graph, and aborts its own transaction if it finds a cycle through itself.

Serializable transactions take SIRead locks in a second lock table, promoted from tuple to page to relation as they read more, and those locks block nobody.

A transaction that needs more lock entries than the table was sized for plus the spare shared memory fails with `out of shared memory`, which is what a thousand partitions or a job queue built on advisory locks eventually does.

## Practical tasks

```task
id: p-lk-what-a-session-holds
title: "What a session holds, and the fast path"
folder: /home/learner/lab/lk-t1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/lk-t1
  cd /home/learner/lab/lk-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f facts.txt holds.txt fastpath.txt extras.txt initdb.log lab.log
goal: |
  1. Make a cluster of your own on port 5548 with autovacuum off and a table of two rows, then write facts.txt with the port and the rows, the three settings that size the shared lock table and the entries they give it, and how many columns pg_locks has beside the list of them.
  2. Write holds.txt with the locks your own session holds when it asks, then a transaction that counts the rows with every lock it holds and what each one is on, then a transaction that inserts a row with every lock it holds and whether each is on the fast path.
  3. Write fastpath.txt with eighty tables made and the tables in your schema, one transaction that reads all eighty with how many of its relation locks went on the fast path and how many into the shared table, and the relation locks left once it has committed.
  4. Write extras.txt with the four settings around the lock manager and their values, the object lock a comment on the schema takes with the catalogue and the row it names, the advisory lock row with its tag and whether it is on the fast path, how many advisory functions there are, and the rows at the end.
hints:
  - 'initdb -D pgd -U learner --auth=trust -E UTF8 and then append the port and the socket directory and autovacuum off to pgd/postgresql.conf'
  - 'pg_locks has a fastpath column, and the query that reads it holds a lock of its own on pg_locks'
  - 'count(*) filter (where fastpath) splits the rows without needing a second query'
  - 'a comment on the schema takes an object lock on pg_namespace, which exists only inside the transaction that takes it'
solution: |
  cd /home/learner/lab/lk-t1
  W=/home/learner/lab/lk-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5548" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5548 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5548 -d postgres"
  $Q -q -c "create table t (id int primary key, note text) with (autovacuum_enabled = false)" -c "insert into t values (1, 'one'), (2, 'two')"
  $Q -tAc "select current_setting('port') as the_port, (select count(*) from t) as the_rows" > facts.txt
  $Q -tAc "select current_setting('max_locks_per_transaction') as max_locks_per_transaction, current_setting('max_connections') as max_connections, current_setting('max_prepared_transactions') as max_prepared_transactions" >> facts.txt
  $Q -tAc "select current_setting('max_locks_per_transaction')::int * (current_setting('max_connections')::int + current_setting('max_prepared_transactions')::int) as entries_the_shared_table_starts_with" >> facts.txt
  $Q -tAc "select count(*) as columns_in_pg_locks from information_schema.columns where table_name = 'pg_locks'" >> facts.txt
  $Q -tAc "select string_agg(column_name, ' ' order by ordinal_position) as the_columns from information_schema.columns where table_name = 'pg_locks'" >> facts.txt
  $Q -tAc "select locktype, mode, granted, fastpath from pg_locks where pid = pg_backend_pid() order by locktype, mode" > holds.txt
  $Q -tA -c "begin" -c "select count(*) from t" -c "select locktype, relation::regclass::text as what, mode, granted, fastpath from pg_locks where pid = pg_backend_pid() order by locktype, what" -c "commit" >> holds.txt
  $Q -tA -c "begin" -c "insert into t values (3, 'three')" -c "select locktype, mode, granted, fastpath from pg_locks where pid = pg_backend_pid() order by locktype, mode" -c "rollback" >> holds.txt
  $Q -q -c "do \$q\$ begin for i in 1..80 loop execute format('create table lk_%s (id int)', i); end loop; end \$q\$"
  $Q -tAc "select count(*) as tables_in_the_schema from pg_class where relkind = 'r' and relnamespace = 'public'::regnamespace" > fastpath.txt
  $Q -tA -c "begin" -c "do \$q\$ begin for i in 1..80 loop execute format('select count(*) from lk_%s', i); end loop; end \$q\$" -c "select count(*) filter (where fastpath) as on_the_fast_path, count(*) filter (where not fastpath) as in_the_shared_table from pg_locks where locktype = 'relation' and pid = pg_backend_pid()" -c "commit" | sed -n '3p' >> fastpath.txt
  $Q -tAc "select count(*) as relation_locks_left_after_the_commit from pg_locks where locktype = 'relation' and pid = pg_backend_pid()" >> fastpath.txt
  $Q -tAc "select name, setting, unit from pg_settings where name in ('max_locks_per_transaction', 'deadlock_timeout', 'log_lock_waits', 'lock_timeout') order by name" > extras.txt
  $Q -tA -c "begin" -c "comment on schema public is 'lab'" -c "select locktype, classid::regclass::text as the_catalogue, objid, mode from pg_locks where locktype = 'object' and pid = pg_backend_pid()" -c "rollback" | sed -n '3p' >> extras.txt
  $Q -tA -c "select pg_advisory_lock(42)" -c "select locktype, classid, objid, objsubid, mode, granted, fastpath from pg_locks where locktype = 'advisory'" -c "select pg_advisory_unlock_all()" | sed -n '2p' >> extras.txt
  $Q -tAc "select count(*) as advisory_functions from pg_proc where proname like 'pg_%advisory%' and pronamespace = 'pg_catalog'::regnamespace" >> extras.txt
  $Q -tAc "select count(*) as the_rows from t" >> extras.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "facts.txt has the arithmetic of the shared lock table"
    run: cd /home/learner/lab/lk-t1 && test -s facts.txt && cat facts.txt
    expect: |
      5548|2
      64|100|0
      6400
      16
      locktype database relation page tuple virtualxid transactionid classid objid objsubid virtualtransaction pid mode granted fastpath waitstart
  - name: "holds.txt has the locks of a read and of a write"
    run: cd /home/learner/lab/lk-t1 && test -s holds.txt && cat holds.txt
    expect: |
      relation|AccessShareLock|t|t
      virtualxid|ExclusiveLock|t|t
      BEGIN
      2
      relation|pg_locks|AccessShareLock|t|t
      relation|t|AccessShareLock|t|t
      relation|t_pkey|AccessShareLock|t|t
      virtualxid||ExclusiveLock|t|t
      COMMIT
      BEGIN
      INSERT 0 1
      relation|AccessShareLock|t|t
      relation|RowExclusiveLock|t|t
      transactionid|ExclusiveLock|t|f
      virtualxid|ExclusiveLock|t|t
      ROLLBACK
  - name: "fastpath.txt has the fast path split"
    run: cd /home/learner/lab/lk-t1 && test -s fastpath.txt && cat fastpath.txt
    expect: |
      81
      64|17
      1
  - name: "extras.txt has the object and advisory locks"
    run: cd /home/learner/lab/lk-t1 && test -s extras.txt && cat extras.txt
    expect: |
      deadlock_timeout|1000|ms
      lock_timeout|0|ms
      log_lock_waits|off|
      max_locks_per_transaction|64|
      object|pg_namespace|2200|ShareUpdateExclusiveLock
      advisory|0|42|1|ExclusiveLock|t|f
      21
      2
```
```task
id: p-lk-who-blocks-whom
title: "Who blocks whom, and what the log says"
folder: /home/learner/lab/lk-t2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/lk-t2
  cd /home/learner/lab/lk-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f facts.txt block.txt timeout.txt deadlock.txt initdb.log lab.log
goal: |
  1. Make a cluster of your own on port 5549 with autovacuum off and the lock wait logging on and the deadlock timeout at one second and a table of two rows, then write facts.txt with the port and the rows and both of those settings, and a background transaction that reads the table with the lock it holds and which side of the fast path it is on.
  2. Write block.txt with a second session asking for an access exclusive lock on the same table, both locks with their modes and whether each was granted and which side of the fast path it is on, the wait event and the state of the waiting session, how many processes block it, and the ungranted lock with whether it records when the wait began.
  3. Write timeout.txt with how many lock waits the log reports and the line it wrote with its numbers masked, a transaction of your own with a lock timeout of two hundred milliseconds and the error it gets, the sessions ended, and the locks left on the table.
  4. Write deadlock.txt with two transactions that update the same two rows in opposite order and the three lines of the error one of them gets with its numbers masked, how many deadlocks the log reports, the rows afterwards, and the sessions left.
hints:
  - 'hold a transaction open in a background psql with pg_sleep and poll pg_locks until its lock is there'
  - 'lock table needs a transaction block, so send begin in a -c of its own before it'
  - 'sed -E over the digits is enough to mask the pids and the durations in a log line'
  - 'the session that closes the cycle is the one the detector aborts, so run that one in the foreground'
solution: |
  cd /home/learner/lab/lk-t2
  W=/home/learner/lab/lk-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5549" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" "log_lock_waits = on" "deadlock_timeout = 1s" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5549 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5549 -d postgres"
  $Q -q -c "create table t (id int primary key, note text) with (autovacuum_enabled = false)" -c "insert into t values (1, 'one'), (2, 'two')"
  $Q -tAc "select current_setting('port') as the_port, (select count(*) from t) as the_rows, current_setting('log_lock_waits') as log_lock_waits, current_setting('deadlock_timeout') as deadlock_timeout" > facts.txt
  (psql -w -X -h $W -p 5549 -d postgres -c "begin" -c "select count(*) from t" -c "select pg_sleep(40)" > /dev/null 2>&1 &)
  for I in 1 2 3 4 5 6 7 8; do [ "$($Q -tAc "select count(*) from pg_locks where relation = 't'::regclass and mode = 'AccessShareLock'")" = "1" ] && break; sleep 1; done
  $Q -tAc "select mode, granted, fastpath from pg_locks where relation = 't'::regclass order by mode" >> facts.txt
  (psql -w -X -h $W -p 5549 -d postgres -c "begin" -c "lock table t in access exclusive mode" -c "select pg_sleep(40)" > /dev/null 2>&1 &)
  for I in 1 2 3 4 5 6 7 8; do [ "$($Q -tAc "select count(*) from pg_locks where relation = 't'::regclass and not granted")" = "1" ] && break; sleep 1; done
  $Q -tAc "select mode, granted, fastpath from pg_locks where relation = 't'::regclass order by granted desc, mode" > block.txt
  $Q -tAc "select wait_event_type, wait_event, state from pg_stat_activity where wait_event_type = 'Lock'" >> block.txt
  $Q -tAc "select array_length(pg_blocking_pids(pid), 1) as how_many_block_it from pg_stat_activity where wait_event_type = 'Lock'" >> block.txt
  $Q -tAc "select locktype, mode, granted, waitstart is not null as it_records_when_the_wait_began from pg_locks where not granted" >> block.txt
  sleep 2
  grep -c "still waiting" lab.log > timeout.txt
  grep -m 1 -o "process [0-9]* still waiting for [A-Za-z]* on relation [0-9]* of database [0-9]* after [0-9.]* ms" lab.log | sed -E "s/[0-9]+(\.[0-9]+)?/N/g" >> timeout.txt
  $Q -tA -c "begin" -c "set lock_timeout = '200ms'" -c "select count(*) from t" -c "rollback" 2>&1 | head -4 >> timeout.txt
  $Q -tAc "select count(pg_terminate_backend(pid)) as sessions_ended from pg_stat_activity where pid <> pg_backend_pid() and backend_type = 'client backend'" >> timeout.txt
  for I in 1 2 3 4 5 6; do [ "$($Q -tAc "select count(*) from pg_locks where relation = 't'::regclass")" = "0" ] && break; sleep 1; done
  $Q -tAc "select count(*) as locks_left_on_the_table from pg_locks where relation = 't'::regclass" >> timeout.txt
  (psql -w -X -h $W -p 5549 -d postgres -c "begin" -c "update t set note = 'a' where id = 1" -c "select pg_sleep(3)" -c "update t set note = 'a' where id = 2" -c "commit" > /dev/null 2>&1 &)
  sleep 1
  psql -w -X -h $W -p 5549 -d postgres -tA -c "begin" -c "update t set note = 'b' where id = 2" -c "select pg_sleep(6)" -c "update t set note = 'b' where id = 1" -c "commit" 2>&1 | grep -E "ERROR|DETAIL|HINT" | sed -E "s/[0-9]+/N/g" | head -3 > deadlock.txt
  sleep 3
  grep -c "deadlock detected" lab.log >> deadlock.txt
  $Q -tAc "select id, note from t order by id" >> deadlock.txt
  $Q -tAc "select count(*) as sessions_left from pg_stat_activity where backend_type = 'client backend' and pid <> pg_backend_pid()" >> deadlock.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "facts.txt has the reader on the fast path"
    run: cd /home/learner/lab/lk-t2 && test -s facts.txt && cat facts.txt
    expect: |
      5549|2|on|1s
      AccessShareLock|t|t
  - name: "block.txt has the lock moved off the fast path"
    run: cd /home/learner/lab/lk-t2 && test -s block.txt && cat block.txt
    expect: |
      AccessShareLock|t|f
      AccessExclusiveLock|f|f
      Lock|relation|active
      1
      relation|AccessExclusiveLock|f|t
  - name: "timeout.txt has the log line and the lock timeout"
    run: cd /home/learner/lab/lk-t2 && test -s timeout.txt && cat timeout.txt
    expect: |
      1
      process N still waiting for AccessExclusiveLock on relation N of database N after N ms
      BEGIN
      SET
      ERROR:  canceling statement due to lock timeout
      LINE 1: select count(*) from t
      2
      0
  - name: "deadlock.txt has the deadlock the detector found"
    run: cd /home/learner/lab/lk-t2 && test -s deadlock.txt && cat deadlock.txt
    expect: |
      ERROR:  deadlock detected
      DETAIL:  Process N waits for ShareLock on transaction N; blocked by process N.
      HINT:  See server log for query details.
      1
      1|a
      2|a
      0
```
```task
id: p-lk-running-out-of-room
title: "Running out of room in the lock table"
folder: /home/learner/lab/lk-t3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/lk-t3
  cd /home/learner/lab/lk-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f facts.txt small.txt room.txt engines.txt initdb.log lab.log lk.db
goal: |
  1. Make a cluster of your own on port 5550 with autovacuum off and a table of two rows and 250 tables to lock, then write facts.txt with the port and the rows and the tables in your schema, the predicate locks one serializable select takes with their types, and the three settings that size and promote them.
  2. Restart the cluster with room for ten locks a transaction and twenty connections, then write small.txt with the two settings and the entries they give the shared table, how many of eighty relation locks went on the fast path and how many into the shared table, and the relation locks one transaction holds after locking all 250 tables.
  3. Write room.txt with a transaction that takes five thousand advisory locks and the four lines it ends with, the advisory locks left afterwards, and the rows in your table.
  4. Write engines.txt with the other server engine and the rows its two lock tables report and its lock wait timeout and whether it detects deadlocks and how many tables anywhere are named after a lock and where they live, SQLite with its locking mode and its busy timeout and the rows in a table of its own, and a three row table naming where the locks live in each engine.
hints:
  - 'a serializable transaction has to read something before it holds a predicate lock, and the lock goes when it commits'
  - 'max_locks_per_transaction and max_connections both need a restart, so append them and start the server again'
  - 'pg_advisory_xact_lock takes a lock that lasts to the end of the transaction, which is what fills the table'
  - 'the performance schema is off on this server, so both of its lock tables are there and both are empty'
solution: |
  cd /home/learner/lab/lk-t3
  W=/home/learner/lab/lk-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5550" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5550 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5550 -d postgres"
  $Q -q -c "create table t (id int primary key, note text) with (autovacuum_enabled = false)" -c "insert into t values (1, 'one'), (2, 'two')"
  $Q -q -c "do \$q\$ begin for i in 1..250 loop execute format('create table lk_%s (id int)', i); end loop; end \$q\$"
  $Q -tAc "select current_setting('port') as the_port, (select count(*) from t) as the_rows, (select count(*) from pg_class where relkind = 'r' and relnamespace = 'public'::regnamespace) as tables_in_the_schema" > facts.txt
  $Q -tA -c "begin isolation level serializable" -c "select count(*) from t where id = 1" -c "select locktype, mode, granted from pg_locks where mode = 'SIReadLock' order by locktype" -c "commit" | sed -n '3,4p' >> facts.txt
  $Q -tAc "select name, setting from pg_settings where name in ('max_pred_locks_per_transaction', 'max_pred_locks_per_relation', 'max_pred_locks_per_page') order by name" >> facts.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  printf '%s\n' "max_locks_per_transaction = 10" "max_connections = 20" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5550 -q && break; sleep 1; done
  $Q -tAc "select current_setting('max_locks_per_transaction') as max_locks_per_transaction, current_setting('max_connections') as max_connections, current_setting('max_locks_per_transaction')::int * current_setting('max_connections')::int as entries_the_shared_table_starts_with" > small.txt
  $Q -tA -c "begin" -c "do \$q\$ begin for i in 1..80 loop execute format('select count(*) from lk_%s', i); end loop; end \$q\$" -c "select count(*) filter (where fastpath) as on_the_fast_path, count(*) filter (where not fastpath) as in_the_shared_table from pg_locks where locktype = 'relation' and pid = pg_backend_pid()" -c "commit" | sed -n '3p' >> small.txt
  $Q -tA -c "begin" -c "do \$q\$ begin for i in 1..250 loop execute format('lock table lk_%s in access exclusive mode', i); end loop; end \$q\$" -c "select count(*) as relation_locks_i_hold from pg_locks where locktype = 'relation' and pid = pg_backend_pid()" -c "commit" | sed -n '3p' >> small.txt
  $Q -tA -c "begin" -c "do \$q\$ begin for i in 1..5000 loop perform pg_advisory_xact_lock(i); end loop; end \$q\$" -c "rollback" 2>&1 | head -4 > room.txt
  $Q -tAc "select count(*) as advisory_locks_left from pg_locks where locktype = 'advisory'" >> room.txt
  $Q -tAc "select count(*) as the_rows from t" >> room.txt
  mysql learner -N -e "select concat('rows in data_locks ', count(*)) from performance_schema.data_locks" > engines.txt
  mysql learner -N -e "select concat('and in metadata_locks ', count(*)) from performance_schema.metadata_locks" >> engines.txt
  mysql learner -N -e "select concat('lock wait timeout ', @@innodb_lock_wait_timeout, ' seconds and deadlock detection ', @@innodb_deadlock_detect)" >> engines.txt
  mysql learner -N -e "select concat('tables anywhere named after a lock ', count(*), ' and all of them are in ', group_concat(distinct table_schema)) from information_schema.tables where table_name like '%lock%'" >> engines.txt
  stdbuf -oL sqlite3 lk.db "create table r (id int)" "insert into r values (1)" "select 'locking mode ' || (select * from pragma_locking_mode())" "select 'busy timeout ' || (select * from pragma_busy_timeout())" "select 'rows ' || count(*) from r" >> engines.txt
  rm -f lk.db
  $Q -tAc "select e as engine, w as where_the_locks_live from (values ('postgres', 'one hash table in shared memory, plus a fast path array per backend'), ('mysql', 'in the engine, reported only when the performance schema is on'), ('sqlite', 'in the file itself, as five states one connection at a time')) as s(e, w)" >> engines.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "facts.txt has the predicate locks"
    run: cd /home/learner/lab/lk-t3 && test -s facts.txt && cat facts.txt
    expect: |
      5550|2|251
      page|SIReadLock|t
      tuple|SIReadLock|t
      max_pred_locks_per_page|2
      max_pred_locks_per_relation|-2
      max_pred_locks_per_transaction|64
  - name: "small.txt has the smaller fast path"
    run: cd /home/learner/lab/lk-t3 && test -s small.txt && cat small.txt
    expect: |
      10|20|200
      16|65
      251
  - name: "room.txt has the out of shared memory error"
    run: cd /home/learner/lab/lk-t3 && test -s room.txt && cat room.txt
    expect: |
      BEGIN
      ERROR:  out of shared memory
      HINT:  You might need to increase "max_locks_per_transaction".
      CONTEXT:  SQL statement "SELECT pg_advisory_xact_lock(i)"
      0
      2
  - name: "engines.txt has the other two engines"
    run: cd /home/learner/lab/lk-t3 && test -s engines.txt && cat engines.txt
    expect: |
      rows in data_locks 0
      and in metadata_locks 0
      lock wait timeout 50 seconds and deadlock detection 1
      tables anywhere named after a lock 9 and all of them are in performance_schema,sys
      locking mode normal
      busy timeout 0
      rows 1
      postgres|one hash table in shared memory, plus a fast path array per backend
      mysql|in the engine, reported only when the performance schema is on
      sqlite|in the file itself, as five states one connection at a time
```
