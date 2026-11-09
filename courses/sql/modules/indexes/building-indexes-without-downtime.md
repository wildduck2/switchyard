---
id: building-indexes-without-downtime
title: "Building indexes without downtime"
summary: "The ordinary form of create index locks out every write to the table until it finishes. This lesson measures the lock, builds the same index without it, and recovers from the invalid index a failed concurrent build leaves behind."
minutes: 50
objectives:
  - Measure the lock an ordinary index build holds and what it blocks
  - Build and drop an index without blocking writes
  - Explain what the concurrent form costs and why it cannot run in a transaction
  - Recognise an invalid index and find every one in the database
  - Rebuild an index that is in use and clear the leftover an interrupted rebuild makes
  - Reach the same result in MySQL and SQLite
sources:
  - title: "PostgreSQL CREATE INDEX"
    url: https://www.postgresql.org/docs/18/sql-createindex.html
  - title: "PostgreSQL REINDEX"
    url: https://www.postgresql.org/docs/18/sql-reindex.html
resources:
  - kind: reference
    title: "PostgreSQL DROP INDEX"
    url: https://www.postgresql.org/docs/18/sql-dropindex.html
  - kind: reference
    title: "PostgreSQL CREATE INDEX progress reporting"
    url: https://www.postgresql.org/docs/18/progress-reporting.html#CREATE-INDEX-PROGRESS-REPORTING
  - kind: reference
    title: "MySQL online DDL operations"
    url: https://dev.mysql.com/doc/refman/8.4/en/innodb-online-ddl-operations.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

Every index in this module so far was built on a table nobody else was using. That is not how an index gets added to a system that is running.

The ordinary form of the statement takes a lock on the table for the whole of the build, and that lock blocks every write. On a table of a few thousand rows nobody notices. On a table of a few hundred million the build takes minutes and the application is down for all of them.

There is a form that does not take that lock. It costs more work, it takes longer, it cannot be wrapped in a transaction with anything else, and when it fails it leaves something behind. This lesson measures all four.

```console runnable
$ psql -tAq -c "drop table if exists bi_t" -c "create table bi_t (id int, cust int, amount numeric(10,2), note text)" -c "insert into bi_t select g, (g % 5000) + 1, ((g % 10000) / 100.0)::numeric(10,2), 'row ' || g from generate_series(1, 2000000) g" -c "analyze bi_t" -c "select count(*) || ' rows' from bi_t" -c "select pg_size_pretty(pg_relation_size('bi_t')) as table_size"
2000000 rows
115 MB
```

Two million rows and a hundred and fifteen megabytes, which is small enough to build an index over in a few seconds and large enough that the few seconds can be measured.

## The lock an ordinary build takes

The build runs in one session while a second session tries to insert a row. A third asks the server what locks are held on the table.

```console runnable
$ rm -f w.out; ( psql -q -c "create index bi_plain on bi_t (note)" > /dev/null 2>&1 ) & for i in $(seq 1 400); do [ "$(psql -tAc "select count(*) from pg_locks l join pg_stat_activity a using (pid) where l.relation = 'bi_t'::regclass and a.pid <> pg_backend_pid() and a.backend_type = 'client backend'")" = "1" ] && break; sleep 0.02; done; ( psql -q -tAc "insert into bi_t (id, cust, amount, note) values (0, 1, 0, 'written during the build') returning 'the insert went through'" > w.out 2>&1 ) & for i in $(seq 1 400); do [ "$(psql -tAc "select count(*) from pg_stat_activity where wait_event_type = 'Lock' and backend_type = 'client backend'")" = "1" ] && break; sleep 0.02; done; echo "-- while the build is running"; psql -tA -F'|' -c "select l.mode, l.granted from pg_locks l join pg_stat_activity a using (pid) where l.relation = 'bi_t'::regclass and a.pid <> pg_backend_pid() and a.backend_type = 'client backend' order by l.mode"; wait; echo "-- and once it has finished"; cat w.out; psql -tAq -c "delete from bi_t where note = 'written during the build'"
-- while the build is running
RowExclusiveLock|f
ShareLock|t
-- and once it has finished
the insert went through
```

Two rows, and the pair is the whole problem.

The building session holds a `ShareLock` on the table and it is granted. The inserting session wants a `RowExclusiveLock`, which is the lock any statement that writes rows takes, and the `f` says it has not got it. It sits there until the build finishes, which is why the insert prints its result only after the line saying the build is over.

`ShareLock` conflicts with `RowExclusiveLock`. It does not conflict with `AccessShareLock`, which is what a plain select takes, so reads carry on normally throughout. The mode table in [[locking]] is the full list, and the one line of it that matters here is that an ordinary index build stops writers and lets readers through.

That is the outage. For the duration of the build, every insert, update and delete against the table queues up behind it.

## The same build without the lock

One word changes the lock.

```console runnable
$ rm -f c.out; ( psql -q -c "create index concurrently bi_cic on bi_t (amount)" > /dev/null 2>&1 ) & for i in $(seq 1 400); do [ "$(psql -tAc "select count(*) from pg_locks l join pg_stat_activity a using (pid) where l.relation = 'bi_t'::regclass and a.pid <> pg_backend_pid() and a.backend_type = 'client backend'")" = "1" ] && break; sleep 0.02; done; psql -tA -F'|' -c "select l.mode, l.granted from pg_locks l join pg_stat_activity a using (pid) where l.relation = 'bi_t'::regclass and a.pid <> pg_backend_pid() and a.backend_type = 'client backend' order by l.mode"; psql -q -tAc "insert into bi_t (id, cust, amount, note) values (0, 1, 0, 'written during the build') returning 'the insert went through'" > c.out 2>&1; cat c.out; wait; echo "-- the build has finished"; psql -tAq -c "delete from bi_t where note = 'written during the build'"
ShareUpdateExclusiveLock|t
the insert went through
-- the build has finished
```

`ShareUpdateExclusiveLock` is the weakest lock that still stops two of these running against the same table at once. It conflicts with itself, with `ShareLock` and with everything stronger, so a concurrent build cannot run beside a vacuum or an ordinary build. It does not conflict with `RowExclusiveLock`, and the insert that waited a moment ago went straight through.

This is the form to use on a table anything is writing to. The rest of the lesson is what it costs.

## What it costs and what it is doing

```console runnable
$ T0=$(date +%s%3N); psql -q -c "create index bi_tmp on bi_t (cust)" > /dev/null; T1=$(date +%s%3N); psql -q -c "drop index bi_tmp" > /dev/null; T2=$(date +%s%3N); psql -q -c "create index concurrently bi_tmp on bi_t (cust)" > /dev/null; T3=$(date +%s%3N); psql -q -c "drop index bi_tmp" > /dev/null; echo "the concurrent build of the same index took longer: $([ $((T3 - T2)) -gt $((T1 - T0)) ] && echo yes || echo no)"; ( psql -q -c "create index concurrently bi_prog on bi_t (cust)" > /dev/null 2>&1 ) & for i in $(seq 1 400); do [ "$(psql -tAc "select count(*) from pg_stat_progress_create_index")" = "1" ] && break; sleep 0.02; done; psql -tA -F'|' -c "select command, relid::regclass as on_table, index_relid::regclass as building from pg_stat_progress_create_index"; wait; echo "-- the build has finished"; psql -tAc "select count(*) as rows_in_the_progress_view from pg_stat_progress_create_index"
the concurrent build of the same index took longer: yes
CREATE INDEX CONCURRENTLY|bi_t|bi_prog
-- the build has finished
0
```

The first line is the same index built both ways and timed. The concurrent build took longer, and it always will.

An ordinary build takes its lock, scans the table once, sorts, writes the index and marks it valid. A concurrent build cannot do that, because rows are being written while it works, so it does the job in phases. It adds the index to the catalog as not ready and commits. It waits for every transaction that was already running to end, because those transactions cannot see the new index and must not write to it. It scans the table and builds the index. It waits again. It scans the table a second time to pick up everything written during the first scan. It waits a third time, and then marks the index valid.

So the table is read twice, there are three waits, and each wait is for transactions that are nothing to do with this table. A session that opened a transaction an hour ago and went to lunch will hold a concurrent build at a standstill, holding its own `ShareUpdateExclusiveLock` the whole time, which in turn blocks the autovacuum of that table. That is the most common reason a concurrent build appears to hang, and the fix is to find the old transaction, not to restart the build.

The progress view has one row per build in flight. `command` says which of the four forms is running, `relid` is the table and `index_relid` is the index being built, both printed as names by the cast. The view also carries a `phase` column naming the step from the list above, and `blocks_done` against `blocks_total` for the scanning phases, which is the only honest answer to how much longer this will take.

## Neither of them inside a transaction

```console runnable
$ psql -c "begin" -c "create index concurrently bi_x on bi_t (cust)" -c "commit" 2>&1 | grep -E "^(BEGIN|ERROR|COMMIT|ROLLBACK)"; psql -c "begin; create index bi_rb on bi_t (cust); rollback" 2>&1 | grep -E "^(BEGIN|CREATE|ROLLBACK)"; psql -tAc "select count(*) as indexes_named_bi_x_or_bi_rb from pg_class where relname in ('bi_x', 'bi_rb')"
BEGIN
ERROR:  CREATE INDEX CONCURRENTLY cannot run inside a transaction block
ROLLBACK
BEGIN
CREATE INDEX
ROLLBACK
0
```

The concurrent form commits several times, so it cannot be inside a transaction somebody else opened. The error arrives before anything happens, and the session is left in a failed transaction that rolls back.

The ordinary form has no such restriction, and the second statement shows what that buys. It ran inside a transaction, and the rollback took the index with it. Nothing is left of either attempt.

This is a real trade-off and not a detail. A migration that creates a table, backfills it and indexes it can be one transaction that either happens or does not, as long as the index build is the ordinary kind. The moment it becomes concurrent, it is a separate step that can fail on its own and leave the schema half changed, and the migration has to be written to cope with that. [[changing-a-live-schema]] is where the rest of that argument lives.

## The build that fails

A concurrent unique build is the one that fails most often, because it is usually run over a column somebody believes is already unique.

```console runnable
$ psql -tAq -c "insert into bi_t (id, cust, amount, note) values (1, 1, 1.00, 'duplicate')"; psql -c "create unique index concurrently bi_uq on bi_t (id)" 2>&1 | grep -E "^(ERROR|DETAIL)"; psql -tA -F'|' -c "select indexrelid::regclass as index, indisvalid as valid, indisready as ready, indislive as live from pg_index where indexrelid = 'bi_uq'::regclass"
ERROR:  could not create unique index "bi_uq"
DETAIL:  Key (id)=(1) is duplicated.
bi_uq|f|f|t
```

The build found a duplicate and stopped. Three catalog columns describe what is left.

`indislive` is true, so the index exists as an object and other statements have to take account of it. `indisready` is false, so writes to the table do not maintain it. `indisvalid` is false, so no query may use it. An index in that state does nothing at all except occupy a name.

Where the failure happens decides two of those three. This one failed during the build scan, before the index was ever marked ready. A failure in the later phases leaves `indisready` true, and that is the expensive case, because then every write to the table maintains an index that no query is allowed to use.

## What the invalid index costs you

```console runnable
$ psql -tAc "select pg_size_pretty(pg_relation_size('bi_uq')) as size_on_disk"; psql -tAq -c "explain (costs off) select count(note) from bi_t where id = 500000"; psql -tAq -c "delete from bi_t where note = 'duplicate'"; psql -c "create unique index concurrently bi_uq on bi_t (id)" 2>&1 | grep -E "^(ERROR|CREATE)"
0 bytes
Aggregate
  ->  Gather
        Workers Planned: 2
        ->  Parallel Seq Scan on bi_t
              Filter: (id = 500000)
ERROR:  relation "bi_uq" already exists
```

Nothing on disk, this time, because it never got any entries. The plan confirms the second half of it. There is no other index on the identifier, the column has a condition on it, and the server reads the whole table rather than touch the invalid one.

The third statement is the cost that always applies. The duplicate is gone and the data is fine, so the obvious move is to run the same command again, and it fails, because the name is taken by the corpse of the last attempt. Every retry of a failed concurrent build has to deal with the leftover first.

## Finding them and getting rid of them

```console runnable
$ psql -tA -F'|' -c "select indexrelid::regclass as invalid_index, indrelid::regclass as on_table from pg_index where not indisvalid order by 1"; psql -c "drop index concurrently bi_uq" 2>&1 | grep -E "^(ERROR|DROP)"; psql -tAc "select count(*) as invalid_indexes_left from pg_index where not indisvalid"; psql -q -c "create unique index concurrently bi_uq on bi_t (id)" > /dev/null; psql -tA -F'|' -c "select indexrelid::regclass as index, indisvalid as valid from pg_index where indexrelid = 'bi_uq'::regclass"
bi_uq|bi_t
DROP INDEX
0
bi_uq|t
```

One query over `pg_index` finds every invalid index in the database, and it is worth keeping. An invalid index is invisible in a listing of a table's indexes, it will not appear in any plan, and nothing will tell you it is there. Databases accumulate them, one per concurrent build anybody ever interrupted.

`drop index concurrently` takes the same weak lock the concurrent build takes, so the dead index can be removed while the table is in use. Afterwards the retry works, and the index is valid.

## What drop index concurrently will not do

```console runnable
$ psql -c "begin" -c "drop index concurrently bi_uq" -c "commit" 2>&1 | grep -E "^ERROR"; psql -c "drop index concurrently bi_uq, bi_cic" 2>&1 | grep -E "^ERROR"; psql -c "drop index concurrently bi_uq cascade" 2>&1 | grep -E "^ERROR"; psql -tAc "select count(*) as indexes_still_on_the_table from pg_index where indrelid = 'bi_t'::regclass"
ERROR:  DROP INDEX CONCURRENTLY cannot run inside a transaction block
ERROR:  DROP INDEX CONCURRENTLY does not support dropping multiple objects
ERROR:  DROP INDEX CONCURRENTLY does not support CASCADE
4
```

Three refusals, and they come from the same place the create restriction does. The concurrent drop commits more than once, so it cannot be inside a transaction block, it cannot be given several indexes to work through, and it cannot follow dependencies with a cascade.

None of this applies to the ordinary `drop index`, which takes an `AccessExclusiveLock` on the table for a moment and is usually fine, because dropping an index is fast. The concurrent form matters when the table is busy enough that a moment of an exclusive lock is a moment of errors.

## Rebuilding an index that is in use

An index that is already there and needs to be rebuilt has its own statement.

```console runnable
$ B=$(psql -tAc "select relfilenode from pg_class where relname = 'bi_plain'"); rm -f r.out; ( psql -q -c "reindex index concurrently bi_plain" > /dev/null 2>&1 ) & for i in $(seq 1 400); do [ "$(psql -tAc "select count(*) from pg_locks l join pg_stat_activity a using (pid) where l.relation = 'bi_t'::regclass and a.pid <> pg_backend_pid() and a.backend_type = 'client backend'")" = "1" ] && break; sleep 0.02; done; psql -tA -F'|' -c "select l.mode, l.granted from pg_locks l join pg_stat_activity a using (pid) where l.relation = 'bi_t'::regclass and a.pid <> pg_backend_pid() and a.backend_type = 'client backend' order by l.mode"; psql -q -tAc "insert into bi_t (id, cust, amount, note) values (0, 1, 0, 'written during the rebuild') returning 'the insert went through'" > r.out 2>&1; cat r.out; wait; A=$(psql -tAc "select relfilenode from pg_class where relname = 'bi_plain'"); echo "the index is a different file afterwards: $([ "$A" != "$B" ] && echo yes || echo no)"; psql -tAq -c "delete from bi_t where note = 'written during the rebuild'"
ShareUpdateExclusiveLock|t
the insert went through
the index is a different file afterwards: yes
```

The lock is the familiar weak one and the insert went through, so a rebuild is as safe to run on a live table as a concurrent build.

The last line is what the statement actually does. A concurrent reindex does not rewrite the index in place. It builds a second index beside the first, waits for the transactions that might still be using the old one, swaps the names and drops the old index. The result has the same name and the same definition and is a different file, which is why the comparison of `relfilenode` before and after says yes.

That is also why a concurrent reindex needs room for both copies at once. Rebuilding a sixty megabyte index needs sixty megabytes of free space while it runs, and the equivalent on a large table is the reason the disk is worth checking first.

## A rebuild that is interrupted

The build phase is the long one, so that is where an interruption lands.

```console runnable
$ psql -c "set statement_timeout = '300ms'" -c "reindex index concurrently bi_plain" 2>&1 | grep -E "^(SET|ERROR)"; psql -tA -F'|' -c "select indexrelid::regclass as leftover, indisvalid as valid, pg_size_pretty(pg_relation_size(indexrelid)) as size from pg_index where indrelid = 'bi_t'::regclass and not indisvalid order by 1"; psql -tA -F'|' -c "select indexrelid::regclass as original, indisvalid as valid from pg_index where indexrelid = 'bi_plain'::regclass"
SET
ERROR:  canceling statement due to statement timeout
bi_plain_ccnew|f|0 bytes
bi_plain|t
```

A statement timeout of three hundred milliseconds against a build that takes several seconds, and the result is the same class of leftover as a failed create.

The name is the tell. The second index a concurrent reindex builds is the original name with `_ccnew` on the end, and it is left behind invalid when the statement does not finish. The original is untouched and still valid, which is the one piece of good news. A rebuild that fails never damages the index it was rebuilding.

If several attempts have been interrupted, the leftovers are numbered, so `_ccnew1` and `_ccnew2` appear alongside. A `_ccold` is the other half of the same story, the original index renamed out of the way by a swap that then failed.

## Clearing the leftover

```console runnable
$ psql -c "drop index concurrently bi_plain_ccnew" 2>&1 | grep -E "^(ERROR|DROP)"; psql -tAc "select count(*) as invalid_indexes_left from pg_index where indrelid = 'bi_t'::regclass and not indisvalid"; psql -q -c "reindex index concurrently bi_plain" > /dev/null; psql -tA -F'|' -c "select indexrelid::regclass as index, indisvalid as valid from pg_index where indexrelid = 'bi_plain'::regclass"
DROP INDEX
0
bi_plain|t
```

The leftover drops like any other index, with the concurrent form so the table stays writable, and the rebuild then runs to completion. Re-running the reindex without dropping it first also works, because the statement clears a leftover of its own before it starts, but doing it explicitly means the count can be checked.

## The index that has grown

The reason to rebuild an index is almost always the same one.

```console runnable
$ psql -tAq -c "delete from bi_t where id % 10 <> 0" -c "vacuum bi_t"; psql -tA -F'|' -c "select (select count(*) from bi_t) || ' rows left' as rows, pg_size_pretty(pg_relation_size('bi_t')) as table_size, pg_size_pretty(pg_relation_size('bi_plain')) as index_before"; psql -q -c "reindex index concurrently bi_plain" > /dev/null; psql -tA -F'|' -c "select pg_size_pretty(pg_relation_size('bi_plain')) as index_after, pg_size_pretty(pg_relation_size('bi_t')) as table_still"
200000 rows left|115 MB|60 MB
6184 kB|115 MB
```

Ninety per cent of the rows are gone and the table is still a hundred and fifteen megabytes, because a vacuum returns space to the table for reuse and does not return it to the file system. [[mvcc-and-vacuum]] is where that is argued out.

The index behaves the same way. The vacuum removed its entries, so it is holding two hundred thousand of them in sixty megabytes of pages, most of which are nearly empty. The rebuild writes those entries into a new file packed to the fill factor, and the result is six megabytes.

That ratio is what a bloated index looks like, and the reason this statement exists. A table that has had a large fraction of its rows deleted, or a column that has been updated over and over, leaves indexes that are far larger than the data they describe, and a concurrent rebuild is how they are brought back without taking the table offline.

## What is on the table now

```console runnable
$ psql -tA -F'|' -c "select indexrelid::regclass as index, indisvalid as valid, pg_size_pretty(pg_relation_size(indexrelid)) as size from pg_index where indrelid = 'bi_t'::regclass order by indexrelid::regclass::text"; psql -tAc "select pg_size_pretty(pg_indexes_size('bi_t')) as all_of_them"
bi_cic|t|43 MB
bi_plain|t|6184 kB
bi_prog|t|13 MB
bi_uq|t|43 MB
105 MB
```

Four indexes and a hundred and five megabytes, against a hundred and fifteen megabyte table holding two hundred thousand rows. Three of the four were built in this lesson to be measured rather than used, which is a fair picture of what a database looks like after a few years of nobody checking.

## MySQL

MySQL has no separate concurrent keyword. It has clauses on `alter table` that say how the change may be made, and the server refuses the statement if it cannot honour them.

```console runnable
$ mysql learner -N -B -e "drop table if exists bi_m; create table bi_m (id int, cust int, note varchar(40)); set session cte_max_recursion_depth = 200000; insert into bi_m with recursive s(n) as (select 1 union all select n + 1 from s where n < 200000) select n, (n % 500) + 1, concat('row ', n) from s; select count(*) from bi_m"; mysql learner -e "alter table bi_m add index bi_m_cust (cust), algorithm=inplace, lock=none" 2>&1 | head -2; mysql learner -N -B -e "select index_name, non_unique from information_schema.statistics where table_name = 'bi_m'"; mysql learner -e "alter table bi_m add index bi_m_note (note), algorithm=instant" 2>&1 | head -1; mysql learner -e "alter table bi_m modify cust bigint, algorithm=inplace, lock=none" 2>&1 | head -1
200000
bi_m_cust	1
ERROR 1845 (0A000) at line 1: ALGORITHM=INSTANT is not supported for this operation. Try ALGORITHM=COPY/INPLACE.
ERROR 1846 (0A000) at line 1: ALGORITHM=INPLACE is not supported. Reason: Cannot change column type INPLACE. Try ALGORITHM=COPY.
```

`algorithm=inplace` says to change the table without rebuilding it, and `lock=none` says that readers and writers must not be blocked. Adding a secondary index satisfies both, so the statement runs and the index appears.

The two refusals are the point of the clauses. `algorithm=instant` asks for a change that only touches metadata, which adding an index is not, and the error says which algorithms would work instead. Changing a column type cannot be done in place at all, and the error says so and names the algorithm that can, which is a full copy of the table.

That is how the clauses are meant to be used. Writing them out is not a request for better performance, it is an assertion about what the statement is allowed to do, and the server refusing it is better than discovering during a release that the change copied a two hundred gigabyte table.

```console runnable
$ mysql learner -N -B -e "insert into bi_m values (1, 1, 'duplicate')"; mysql learner -e "alter table bi_m add unique index bi_m_id (id), algorithm=inplace, lock=none" 2>&1 | head -1; mysql learner -N -B -e "select count(*) as index_rows_left from information_schema.statistics where table_name = 'bi_m' and index_name = 'bi_m_id'"; mysql learner -e "drop index bi_m_cust on bi_m algorithm=inplace lock=none" 2>&1 | head -1; mysql learner -N -B -e "select count(*) as indexes_left from information_schema.statistics where table_name = 'bi_m'"
ERROR 1062 (23000) at line 1: Duplicate entry '1' for key 'bi_m.bi_m_id'
0
0
```

A unique index over a column with a duplicate fails here as well, and the difference is what happens next. Nothing is left behind. The count of index rows in the catalog is zero, there is no invalid index to find, and the statement can simply be run again once the duplicate is dealt with.

Dropping an index takes the same clauses and is quick, and the table is left with none.

The trade-off against PostgreSQL is a real one. MySQL cleans up after itself, and in exchange a failed build has thrown away all the work it did. A PostgreSQL concurrent build that fails in a late phase has an index that is almost complete, and the leftover is the price of that.

## SQLite

```console runnable
$ rm -f bd.db; sqlite3 bd.db "create table t (id integer primary key, cust int, note text)"; sqlite3 bd.db "with recursive s(n) as (select 1 union all select n + 1 from s where n < 200000) insert into t select n, n % 500, 'row ' || n from s"; sqlite3 bd.db "select count(*) || ' rows' from t"; sqlite3 bd.db "create index concurrently i_cust on t (cust)" 2>&1 | head -1; sqlite3 bd.db "create index i_cust on t (cust)"; sqlite3 bd.db "select count(*) from sqlite_master where type = 'index' and name = 'i_cust'"
200000 rows
Error: in prepare, near "i_cust": syntax error
1
```

There is no concurrent build and no clause asking for one. The parser reads the word as the name of the index and then falls over on the name that follows it, which is the kind of error message that takes a minute to recognise.

SQLite does not need the feature in the way the other two do. One connection writes at a time, a build holds the write lock for its duration, and a database small enough to be a file on the same machine is usually small enough that the build is quick.

```console runnable
$ sqlite3 bd.db "begin; create index i_note on t (note); rollback;"; sqlite3 bd.db "select count(*) from sqlite_master where name = 'i_note'"; sqlite3 bd.db "create unique index i_u on t (cust)" 2>&1 | head -1; sqlite3 bd.db "select count(*) from sqlite_master where name = 'i_u'"; sqlite3 bd.db "reindex i_cust"; sqlite3 bd.db "pragma index_list(t)"
0
Error: stepping, UNIQUE constraint failed: t.cust (19)
0
0|i_cust|0|c|0
```

What it does have is the behaviour the other two give up something to get. The index build inside a transaction was rolled back and left nothing. The unique build over a column with duplicates failed and left nothing. `pragma index_list` shows one index on the table afterwards, the one that succeeded, with `c` in the origin column saying a create statement made it.

A schema change in SQLite is an ordinary transaction, so a failed index build is a failed transaction, so there is nothing to clean up. That is the cleanest of the three, and it is available because the database never has to stay open to other writers while it happens.

## What to take from this

- An ordinary `create index` holds a `ShareLock` on the table for the whole build, which blocks every write and lets reads through.
- `create index concurrently` holds a `ShareUpdateExclusiveLock` instead, so writes carry on, and it is the only form to use on a live table.
- It costs two scans of the table and three waits for unrelated transactions, so it takes longer, and an old open transaction anywhere in the database will stall it.
- Neither the concurrent create nor the concurrent drop can run inside a transaction block, so neither can be part of an all-or-nothing migration.
- A failed concurrent build leaves an invalid index behind that no query can use, that may still be maintained on every write, and whose name blocks the retry.
- One query over `pg_index` for `indisvalid` false finds every one of them, and `drop index concurrently` removes them without locking the table.
- `reindex index concurrently` builds a second copy, swaps it in and drops the old one, which is how a bloated index is rebuilt on a live table and why it needs room for both.
- An interrupted rebuild leaves an index named with a `_ccnew` suffix and never damages the original.
- MySQL expresses the same intent as `algorithm` and `lock` clauses that the server refuses when it cannot honour them, and leaves nothing behind when a build fails, while SQLite has no concurrent form at all and rolls a failed build back with the transaction.

```quiz
id: bd-plain-lock
question: An ordinary create index is running on a busy table. What happens to a select against that table?
options:
  - text: "It runs normally, because AccessShareLock does not conflict with the ShareLock the build holds"
    correct: true
    explain: "Readers are unaffected. Writers queue behind the build."
  - text: "It waits until the build finishes"
    explain: "That is what a writer does, not a reader."
  - text: "It fails with a lock error"
    explain: "Nothing cancels it; a conflicting lock would make it wait, not fail."
  - text: "It reads a snapshot taken before the build started"
    explain: "Every statement reads a snapshot, and the build does not change that."
```

```quiz
id: bd-cic-mode
question: Which lock does create index concurrently hold on the table?
options:
  - text: "ShareUpdateExclusiveLock"
    correct: true
    explain: "It conflicts with itself, with ShareLock and with stronger modes, but not with the RowExclusiveLock writers take."
  - text: "AccessShareLock"
    explain: "That is a reader's lock, and it would not stop a second build or a vacuum."
  - text: "ShareLock"
    explain: "That is the ordinary build's lock, and it is exactly what the concurrent form avoids."
  - text: "No lock at all"
    explain: "A build always registers a lock on the table; the question is which mode."
```

```quiz
id: bd-why-slower
question: Why does a concurrent build take longer than an ordinary one?
options:
  - text: "It scans the table twice and waits three times for transactions that started before each phase"
    correct: true
    explain: "The second scan catches rows written during the first, and the waits make the phases safe."
  - text: "It builds the index one row at a time instead of sorting"
    explain: "Both forms sort."
  - text: "It runs with fewer parallel workers by design"
    explain: "The difference is the extra scan and the waits, not the worker count."
  - text: "It writes the index to disk twice"
    explain: "One index is written; it is the table that is read twice."
```

```quiz
id: bd-transaction
question: Why can create index concurrently not run inside a transaction block?
options:
  - text: "It commits several times, once per phase, so it cannot be inside somebody else's transaction"
    correct: true
    explain: "The waits between phases are only meaningful if the earlier phases are committed and visible."
  - text: "It takes a lock that transactions are not allowed to take"
    explain: "The lock is weaker than the one the ordinary form takes, and that form works in a transaction."
  - text: "It would be too slow to hold a transaction open"
    explain: "Duration is not the restriction; the multiple commits are."
  - text: "It writes to the catalog, which is not transactional"
    explain: "Catalog changes are transactional. The multiple commits are the reason."
```

```quiz
id: bd-invalid-flags
question: A failed concurrent build left an index with indisvalid false and indisready true. What is happening to it?
options:
  - text: "Every write to the table maintains it and no query may use it"
    correct: true
    explain: "It is the worst of both, which is why a leftover is worth finding rather than ignoring."
  - text: "Nothing at all until somebody revalidates it"
    explain: "indisready true means writers are maintaining it."
  - text: "Queries use it but writers skip it, so it goes stale"
    explain: "It is the other way round, and an index that queries used while writers skipped it would give wrong answers."
  - text: "It is dropped automatically at the next vacuum"
    explain: "Nothing removes it; it stays until somebody drops it."
```

```quiz
id: bd-find-invalid
question: How do you find every invalid index in a database?
options:
  - text: "Select from pg_index where indisvalid is false"
    correct: true
    explain: "Nothing else reports them. They do not appear in plans and are easy to miss in a table listing."
  - text: "Look for them in pg_stat_user_indexes, where their scan count is zero"
    explain: "A scan count of zero is also true of plenty of perfectly valid indexes."
  - text: "Run a reindex on the database and read the warnings"
    explain: "That rebuilds everything to answer a question one select answers."
  - text: "Check the size, since an invalid index is always zero bytes"
    explain: "Only if it failed before the build scan finished. A later failure leaves a full one."
```

```quiz
id: bd-reindex-file
question: What does reindex index concurrently do to the index it is rebuilding?
options:
  - text: "It builds a second index, swaps the names and drops the original, so the result is a different file"
    correct: true
    explain: "Which is why it needs room for both copies while it runs."
  - text: "It rewrites the existing file in place, page by page"
    explain: "That could not be done without blocking everything using the index."
  - text: "It marks the pages reusable and lets the next vacuum compact them"
    explain: "A vacuum never returns index pages to the file system."
  - text: "It drops the index and creates it again under the same name"
    explain: "That would leave a window with no index at all; the swap avoids it."
```

```quiz
id: bd-ccnew
question: A table has an index named orders_note_idx_ccnew with indisvalid false. What is it?
options:
  - text: "The second copy left behind by a concurrent reindex of orders_note_idx that did not finish"
    correct: true
    explain: "The original is untouched and still valid; the leftover can be dropped concurrently."
  - text: "A partial index somebody created with an unfortunate name"
    explain: "The suffix is generated by reindex, not chosen."
  - text: "The old copy of the index, kept for rollback"
    explain: "That one would be named with a ccold suffix."
  - text: "A temporary index the planner built for one query"
    explain: "The planner never creates indexes."
```

```quiz
id: bd-mysql-clauses
question: What does writing algorithm=inplace, lock=none on a MySQL alter table achieve?
options:
  - text: "The server refuses the statement rather than silently doing something more expensive"
    correct: true
    explain: "The clauses are an assertion about what the change is allowed to do."
  - text: "It makes the operation faster than it would otherwise be"
    explain: "It does not change how a supported operation is performed, only which ones are allowed."
  - text: "It builds the index in the background and returns immediately"
    explain: "The statement still runs to completion before it returns."
  - text: "It is required on every alter table in MySQL 8"
    explain: "Both clauses are optional and default to whatever the server can manage."
```

```mistakes
- mistake: "Adding an index to a live table with the ordinary statement"
  why: "It is the form every tutorial shows and it works perfectly on a test database."
  fix: "On anything with writers it blocks them all for the length of the build. Use the concurrent form."
- mistake: "Putting a concurrent build in a migration transaction"
  why: "Every other statement in the migration is in one."
  fix: "It is refused outright. The concurrent build has to be its own step, with its own failure handling."
- mistake: "Retrying a failed concurrent build without looking first"
  why: "The cause was a duplicate, the duplicate is gone, so the command should work."
  fix: "The failed attempt left an index with that name. Drop it concurrently, then retry."
- mistake: "Assuming a concurrent build that is taking hours is stuck on the table"
  why: "Nothing else is writing to it, so there is nothing else to blame."
  fix: "It waits for every transaction older than each phase, anywhere in the database. Look for an idle session in a transaction."
- mistake: "Never checking for invalid indexes"
  why: "They do not appear in plans and nothing warns about them."
  fix: "One select over pg_index finds them. They cost space and, in the worst case, write time."
- mistake: "Expecting a vacuum to shrink a bloated index"
  why: "Vacuum is the statement that cleans up after deletes."
  fix: "It frees pages for reuse inside the index and returns nothing to the file system. A rebuild is what shrinks it."
- mistake: "Running a concurrent reindex on a nearly full disk"
  why: "The index already exists, so the rebuild looks like it needs no space."
  fix: "It builds a second complete copy before dropping the first. Both exist at once."
- mistake: "Dropping an index on a busy table with the plain statement"
  why: "Dropping is fast, so the lock cannot matter."
  fix: "It takes an exclusive lock on the table, and on a busy table a moment of that is a burst of waiting statements."
- mistake: "Treating a MySQL alter table without algorithm and lock clauses as safe"
  why: "MySQL does most index changes online these days."
  fix: "Most, not all. Writing the clauses makes the server refuse the ones that are not, instead of copying the table."
- mistake: "Carrying the PostgreSQL leftover worry into the other two engines"
  why: "A failed build must leave something behind everywhere."
  fix: "MySQL rolls the index change back, and SQLite rolls it back with the transaction. Neither leaves an invalid index."
```

## Practice

```task
id: bd-the-two-locks
title: "The two locks"
goal: |
  Measure what each form of the build holds, and what that does to a session trying to write.

  Work in `/home/learner/lab/bd-lab/one`. Create a table `xb_a` with an `int` column `id`, an `int` column `cust` and a `text` column `note`, and fill it with 600,000 rows where the note is the word row and a space and the counter. Build the index on `note` both ways, one after the other, under the names `xb_a_p` and `xb_a_c`.

  While each build runs, read the granted lock on the table held by a session other than your own, from `pg_locks` joined to `pg_stat_activity`. Poll for the lock rather than sleeping a fixed time.

  Write these four files:

  - `plain.txt`, one line: the granted lock mode on the table during the ordinary build.
  - `waited.txt`, one line: the word `yes` if an insert issued during that build had to wait on a lock, and `no` if it did not.
  - `cic.txt`, one line: the granted lock mode on the table during the concurrent build.
  - `wrote.txt`, one line: what psql printed for an insert run during the concurrent build with a one second lock timeout.
folder: /home/learner/lab/bd-lab/one
setup: |
  mkdir -p /home/learner/lab/bd-lab/one
  rm -f /home/learner/lab/bd-lab/one/plain.txt /home/learner/lab/bd-lab/one/waited.txt /home/learner/lab/bd-lab/one/cic.txt /home/learner/lab/bd-lab/one/wrote.txt
  psql -q -c "drop table if exists xb_a" 2>/dev/null
  true
hints:
  - "A background build is `( psql -q -c ... > /dev/null 2>&1 ) &` followed by a poll loop and a `wait`."
  - "The granted row is the one with `l.granted` true and a pid other than `pg_backend_pid()`."
  - "`pg_stat_activity` has a `wait_event_type` of `Lock` for a session queued behind a lock."
checks:
  - name: "an ordinary build holds a share lock"
    run: cat /home/learner/lab/bd-lab/one/plain.txt
    expect: "ShareLock"
  - name: "a write issued during that build waits"
    run: cat /home/learner/lab/bd-lab/one/waited.txt
    expect: "yes"
  - name: "a concurrent build holds the weaker mode"
    run: cat /home/learner/lab/bd-lab/one/cic.txt
    expect: "ShareUpdateExclusiveLock"
  - name: "a write issued during the concurrent build goes through"
    run: cat /home/learner/lab/bd-lab/one/wrote.txt
    expect: "INSERT 0 1"
solution: |
  mkdir -p /home/learner/lab/bd-lab/one
  cd /home/learner/lab/bd-lab/one
  psql -q -c "create table xb_a (id int, cust int, note text)" -c "insert into xb_a select g, (g % 500) + 1, 'row ' || g from generate_series(1, 600000) g" -c "analyze xb_a"
  ( psql -q -c "create index xb_a_p on xb_a (note)" > /dev/null 2>&1 ) &
  for i in $(seq 1 400); do [ "$(psql -tAc "select count(*) from pg_locks l join pg_stat_activity a using (pid) where l.relation = 'xb_a'::regclass and a.pid <> pg_backend_pid() and a.backend_type = 'client backend'")" = "1" ] && break; sleep 0.02; done
  psql -tAc "select l.mode from pg_locks l join pg_stat_activity a using (pid) where l.relation = 'xb_a'::regclass and l.granted and a.pid <> pg_backend_pid() and a.backend_type = 'client backend'" > plain.txt
  ( psql -q -tAc "insert into xb_a values (0, 1, 'during')" > /dev/null 2>&1 ) &
  echo no > waited.txt
  for i in $(seq 1 400); do [ "$(psql -tAc "select count(*) from pg_stat_activity where wait_event_type = 'Lock' and backend_type = 'client backend'")" = "1" ] && echo yes > waited.txt && break; sleep 0.02; done
  wait
  ( psql -q -c "create index concurrently xb_a_c on xb_a (cust)" > /dev/null 2>&1 ) &
  for i in $(seq 1 400); do [ "$(psql -tAc "select count(*) from pg_locks l join pg_stat_activity a using (pid) where l.relation = 'xb_a'::regclass and a.pid <> pg_backend_pid() and a.backend_type = 'client backend'")" = "1" ] && break; sleep 0.02; done
  psql -tAc "select l.mode from pg_locks l join pg_stat_activity a using (pid) where l.relation = 'xb_a'::regclass and l.granted and a.pid <> pg_backend_pid() and a.backend_type = 'client backend'" > cic.txt
  psql -c "set lock_timeout = '1s'" -c "insert into xb_a values (0, 1, 'during')" 2>&1 | grep -E "^INSERT" > wrote.txt
  wait
```

```task
id: bd-the-leftover
title: "The leftover"
goal: |
  Make a concurrent build fail, read what it left, and clear it.

  Work in `/home/learner/lab/bd-lab/two`. Create a table `xb_b` with an `int` column `id` and a `text` column `note`, fill it with 2,000 rows numbered from one, and then insert one more row whose `id` is 1 so the column has a duplicate.

  Run `create unique index concurrently xb_b_u on xb_b (id)` and let it fail.

  Write these four files:

  - `flags.txt`, one line: the `indisvalid`, `indisready` and `indislive` columns of the leftover from `pg_index`, joined with a bar.
  - `found.txt`, one line: the name of the invalid index on `xb_b` and the name of its table, joined with a bar, from a query that looks for invalid indexes rather than naming this one.
  - `again.txt`, one line: the two words at the end of the error you get from running the create statement a second time, after deleting the duplicate row.
  - `gone.txt`, one line: the number of invalid indexes left on `xb_b` after you have dropped the leftover without locking the table.
folder: /home/learner/lab/bd-lab/two
setup: |
  mkdir -p /home/learner/lab/bd-lab/two
  rm -f /home/learner/lab/bd-lab/two/flags.txt /home/learner/lab/bd-lab/two/found.txt /home/learner/lab/bd-lab/two/again.txt /home/learner/lab/bd-lab/two/gone.txt
  psql -q -c "drop index if exists xb_b_u" 2>/dev/null
  psql -q -c "drop table if exists xb_b" 2>/dev/null
  true
hints:
  - "`indisvalid`, `indisready` and `indislive` are three columns of one `pg_index` row."
  - "The query is a select over `pg_index` with `not indisvalid` in it and no index name."
  - "`grep -o` with a fixed pattern pulls the two words out of the error line."
checks:
  - name: "the leftover is live but neither ready nor valid"
    run: cat /home/learner/lab/bd-lab/two/flags.txt
    expect: "f|f|t"
  - name: "a query for invalid indexes finds it"
    run: cat /home/learner/lab/bd-lab/two/found.txt
    expect: "xb_b_u|xb_b"
  - name: "the retry fails on the name"
    run: cat /home/learner/lab/bd-lab/two/again.txt
    expect: "already exists"
  - name: "the concurrent drop clears it"
    run: cat /home/learner/lab/bd-lab/two/gone.txt
    expect: "0"
solution: |
  mkdir -p /home/learner/lab/bd-lab/two
  cd /home/learner/lab/bd-lab/two
  psql -q -c "create table xb_b (id int, note text)" -c "insert into xb_b select g, 'row ' || g from generate_series(1, 2000) g" -c "insert into xb_b values (1, 'duplicate')"
  psql -q -c "create unique index concurrently xb_b_u on xb_b (id)" 2>/dev/null
  psql -tA -F'|' -c "select indisvalid, indisready, indislive from pg_index where indexrelid = 'xb_b_u'::regclass" > flags.txt
  psql -tA -F'|' -c "select indexrelid::regclass, indrelid::regclass from pg_index where not indisvalid and indrelid = 'xb_b'::regclass" > found.txt
  psql -q -c "delete from xb_b where note = 'duplicate'"
  psql -c "create unique index concurrently xb_b_u on xb_b (id)" 2>&1 | grep -o "already exists" > again.txt
  psql -q -c "drop index concurrently xb_b_u"
  psql -tAc "select count(*) from pg_index where not indisvalid and indrelid = 'xb_b'::regclass" > gone.txt
```

```task
id: bd-rebuilding
title: "Rebuilding"
goal: |
  Rebuild an index that is in use, interrupt one, and see what the other two engines do with a build that fails.

  Work in `/home/learner/lab/bd-lab/three`. Create a table `xb_c` with an `int` column `id` and a `text` column `note`, fill it with 1,000,000 rows where the note is the word row and a space and the counter, and build an index `xb_c_n` on `note`.

  Write these four files:

  - `newfile.txt`, one line: the word `yes` if the `relfilenode` of `xb_c_n` in `pg_class` is different after a concurrent rebuild than it was before, and `no` if it is the same.
  - `leftover.txt`, one line: the name of the index left behind by a concurrent rebuild interrupted with a two hundred millisecond statement timeout, and its `indisvalid` column, joined with a bar.
  - `refused.txt`, one line: the first two fields of the MySQL error from asking for `algorithm=instant` when adding an index, up to but not including the bracket. Create the MySQL table as `xb_m` with an `int` column `id` and a `varchar(40)` column `note`, with one row in it.
  - `rolled.txt`, one line: the number of indexes left in a SQLite database called `xb.db` after creating one inside a transaction and rolling the transaction back. The table in it is `t` with an `integer primary key` column `id` and a `text` column `note`, with one row.
folder: /home/learner/lab/bd-lab/three
setup: |
  mkdir -p /home/learner/lab/bd-lab/three
  rm -f /home/learner/lab/bd-lab/three/newfile.txt /home/learner/lab/bd-lab/three/leftover.txt /home/learner/lab/bd-lab/three/refused.txt /home/learner/lab/bd-lab/three/rolled.txt /home/learner/lab/bd-lab/three/xb.db
  psql -q -c "drop table if exists xb_c" 2>/dev/null
  mysql learner -N -B -e "drop table if exists xb_m" 2>/dev/null
  true
hints:
  - "Capture the `relfilenode` into a shell variable before the rebuild and compare it with the one after."
  - "`set statement_timeout` and the reindex can be two `-c` options of one psql, because they share a session."
  - "`cut -d'(' -f1` trims the error line, and the result needs no trailing space."
checks:
  - name: "a concurrent rebuild writes a new file"
    run: cat /home/learner/lab/bd-lab/three/newfile.txt
    expect: "yes"
  - name: "an interrupted rebuild leaves an invalid copy"
    run: cat /home/learner/lab/bd-lab/three/leftover.txt
    expect: "xb_c_n_ccnew|f"
  - name: "MySQL refuses the algorithm it cannot use"
    run: cat /home/learner/lab/bd-lab/three/refused.txt
    expect: "ERROR 1845"
  - name: "SQLite leaves nothing behind"
    run: cat /home/learner/lab/bd-lab/three/rolled.txt
    expect: "0"
solution: |
  mkdir -p /home/learner/lab/bd-lab/three
  cd /home/learner/lab/bd-lab/three
  psql -q -c "create table xb_c (id int, note text)" -c "insert into xb_c select g, 'row ' || g from generate_series(1, 1000000) g" -c "create index xb_c_n on xb_c (note)" -c "analyze xb_c"
  B=$(psql -tAc "select relfilenode from pg_class where relname = 'xb_c_n'")
  psql -q -c "reindex index concurrently xb_c_n"
  A=$(psql -tAc "select relfilenode from pg_class where relname = 'xb_c_n'")
  if [ "$A" != "$B" ]; then echo yes > newfile.txt; else echo no > newfile.txt; fi
  psql -q -c "set statement_timeout = '200ms'" -c "reindex index concurrently xb_c_n" 2>/dev/null
  psql -tA -F'|' -c "select indexrelid::regclass, indisvalid from pg_index where indrelid = 'xb_c'::regclass and not indisvalid" > leftover.txt
  mysql learner -N -B -e "create table xb_m (id int, note varchar(40)); insert into xb_m values (1, 'row 1')"
  mysql learner -e "alter table xb_m add index xb_m_n (note), algorithm=instant" 2>&1 | head -1 | cut -d'(' -f1 | sed 's/ *$//' > refused.txt
  sqlite3 xb.db "create table t (id integer primary key, note text); insert into t values (1, 'row 1')"
  sqlite3 xb.db "begin; create index t_n on t (note); rollback;"
  sqlite3 xb.db "select count(*) from sqlite_master where type = 'index'" > rolled.txt
  psql -q -c "drop index concurrently xb_c_n_ccnew"
```
