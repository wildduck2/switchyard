---
id: wraparound-in-detail
title: "Wraparound in detail"
objective: "Read the two frozen horizons and the four settings that defend them, and find what is holding a horizon back."
objectives:
  - "Say what makes a transaction id look like the past and why the counter can run out."
  - "Read datfrozenxid, relfrozenxid and the control file's oldest xid, and turn one into a number of transactions left."
  - "Find the open transaction, the prepared transaction or the replication slot that is pinning a horizon."
  - "Say what the server does on its own when a cluster gets close, and what it prints when it will not do any more."
---

The counter that hands out transaction ids is 32 bits wide, so it has four billion values and no more. A row version carries two of those numbers in its header, as the [[physical-storage]] module read field by field, and the whole of visibility is a comparison between the numbers in the row and the numbers in a snapshot. A comparison between 32 bit counters that go round and round cannot be a plain less-than: the server treats an id as being in the past when the difference between it and the current counter is less than two billion and a bit, which means the usable distance is half the counter and every id older than that would start to look like the future.

That is the whole problem, and freezing is the whole answer. A vacuum that freezes a row stops the row from depending on its inserting transaction at all: it sets two bits in the header that say this row is visible to everybody, and from then on nobody has to ask the commit log about the id that is written there. The [[mvcc-and-vacuum]] module introduced this from the outside, as something autovacuum does; this lesson reads the numbers that drive it, the horizons that record how far the freezing has got, the four settings that escalate as the distance grows, and the three things in a real cluster that stop a horizon from moving.

The lab is a cluster of our own with autovacuum off, because most of this lesson is about what a vacuum may and may not do and we want to decide when one runs.

```console runnable
$ cd /home/learner/lab && rm -rf wa && mkdir -p wa && cd /home/learner/lab/wa && W=/home/learner/lab/wa && initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1 && printf '%s\n' "port = 5529" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" "wal_level = logical" "max_prepared_transactions = 10" >> pgd/postgresql.conf && pg_ctl -D pgd -l lab.log start > /dev/null 2>&1 && for I in 1 2 3 4 5; do pg_isready -h $W -p 5529 -q && break; sleep 1; done; Q="psql -w -X -h $W -p 5529 -d postgres"; $Q -tAc "select current_setting('port') as the_port, current_setting('autovacuum') as autovacuum"
5529|off
```

Two extensions so we can read pages and the visibility map, a table of three rows, and the numbers the format forces. The counter has 4294967296 values, half of them is 2147483648, and the most one id can be behind the counter and still be read as the past is 2147483647.

```console runnable
$ $Q -q -c "create extension pageinspect" -c "create extension pg_visibility" -c "create table t (id int primary key, note text) with (autovacuum_enabled = false, fillfactor = 100)" -c "insert into t values (1, 'one'), (2, 'two'), (3, 'three')" && $Q -tAc "select 4294967296 as ids_the_counter_has, 2147483648 as half_of_them, 2147483647 as the_most_you_can_be_behind, pg_snapshot_xmax(pg_current_snapshot())::text as the_counter_now"
4294967296|2147483648|2147483647|756
```

The `age()` function is that comparison, written out. An id four behind the counter is four old. An id two billion ahead of a counter standing at 756 comes back as a large negative number, which is the server saying that id is in the future rather than the past. The frozen id, which is 2, reports the maximum age there is, because it is defined to be older than everything.

```console runnable
$ $Q -tAc "select age('752'::xid) as an_id_just_behind_us, age('2000000000'::xid) as an_id_two_billion_away, age('2'::xid) as the_frozen_id"
4|-1999999244|2147483647
```

Three ids are reserved and the first one a transaction can get is 3. Ids 1 and 2 are the bootstrap id and the frozen id, and the commit log says committed for both of them forever, which is what makes a frozen row visible without a lookup.

```console runnable
$ $Q -tAc "select pg_xact_status('1'::xid8) as the_bootstrap_id, pg_xact_status('2'::xid8) as the_frozen_id, 3 as the_first_id_a_transaction_can_get"
committed|committed|3
```

## The two horizons

Every database records the id below which all of its rows are known frozen, in `datfrozenxid`, and the age of that number is the distance the wraparound machinery watches. A freshly created cluster reports the same number for all three databases, including `template0`, which nobody is allowed to connect to.

```console runnable
$ $Q -tAc "select datname, datfrozenxid, age(datfrozenxid) as its_age, datallowconn from pg_database order by datname"
postgres|744|12|t
template0|744|12|f
template1|744|12|t
```

Every table records its own version of the same thing in `relfrozenxid`, beside `relminmxid` which is the multixact equivalent the previous lesson of this module left behind.

```console runnable
$ $Q -tAc "select relname, relfrozenxid, age(relfrozenxid) as its_age, relminmxid from pg_class where oid = 't'::regclass"
t|754|2|1
```

The cluster as a whole keeps the oldest of them in the control file, with the database that owns it, so that a server which cannot read any catalogue yet still knows how close it is.

```console runnable
$ $Q -tAc "select oldest_xid, oldest_xid_dbid, oldest_active_xid, oldest_multi_xid from pg_control_checkpoint()"
744|1|0|1
```

## What freezing does to a row

Before anything is frozen, a row that has been read once carries the committed hint bit, which is 256, and nothing else. The three rows of our table are all like that.

```console runnable
$ $Q -tAc "select count(*) from t" > /dev/null && $Q -tAc "select lp, t_xmin, t_infomask & 256 as xmin_committed, t_infomask & 512 as xmin_invalid, t_infomask & 768 as frozen_bits from heap_page_items(get_raw_page('t', 0)) order by lp"
1|755|256|0|256
2|755|256|0|256
3|755|256|0|256
```

After a `VACUUM (FREEZE)` the same three rows carry 768, which is both xmin bits set at once, and that pair is what frozen means. Notice what did not change: `t_xmin` still holds 755. Freezing does not rewrite the id, it sets the bits that make the id irrelevant, which is why a frozen row still tells you which transaction inserted it.

```console runnable
$ $Q -q -c "vacuum (freeze) t" && $Q -tAc "select lp, t_xmin, t_infomask & 768 as frozen_bits from heap_page_items(get_raw_page('t', 0)) order by lp"
1|755|768
2|755|768
3|755|768
```

The table's horizon has moved up to the counter, so its age is 0 and the cluster is free to forget everything older.

```console runnable
$ $Q -tAc "select relfrozenxid as the_tables_horizon_now, age(relfrozenxid) as its_age, pg_snapshot_xmax(pg_current_snapshot())::text as the_counter_now from pg_class where oid = 't'::regclass"
756|0|756
```

The visibility map has both bits set for the one page, which is the other half of freezing: a later aggressive vacuum can skip this page entirely, and that is the only reason a freeze of a large cold table is cheap the second time.

```console runnable
$ $Q -tAc "select all_visible, all_frozen from pg_visibility_map_summary('t')"
1|1
```

## The four settings

Four settings turn the distance into behaviour, and they escalate. One says how old an id must be before a freeze may replace it, one says when a vacuum stops skipping pages and reads the whole table, one says when autovacuum must run whatever else it was doing, and one says when the vacuum drops its cost delay and its index work to catch up.

```console runnable
$ $Q -tAc "select name, setting, case when name like 'autovacuum%' then 'autovacuum must run by here whatever else it is doing' when name like '%failsafe%' then 'the vacuum drops its cost delay and its index work to catch up' when name like '%min_age%' then 'old enough for a vacuum to replace with the frozen id' else 'the vacuum stops skipping pages and scans the whole table' end as what_it_is_for from pg_settings where name in ('autovacuum_freeze_max_age', 'vacuum_failsafe_age', 'vacuum_freeze_min_age', 'vacuum_freeze_table_age') order by name"
autovacuum_freeze_max_age|200000000|autovacuum must run by here whatever else it is doing
vacuum_failsafe_age|1600000000|the vacuum drops its cost delay and its index work to catch up
vacuum_freeze_min_age|50000000|old enough for a vacuum to replace with the frozen id
vacuum_freeze_table_age|150000000|the vacuum stops skipping pages and scans the whole table
```

## The query to put on a dashboard

The number worth watching is the age of each database's horizon against the 2147483647 the comparison allows, which subtracts to the transactions that database has left. On this cluster the answer is the whole counter, give or take twelve.

```console runnable
$ $Q -tAc "select datname, age(datfrozenxid) as its_age, 2147483647 - age(datfrozenxid) as transactions_left from pg_database order by datname"
postgres|12|2147483635
template0|12|2147483635
template1|12|2147483635
```

The same reading per table finds the one holding the database back. Only the heap has a horizon here; an index does not carry one, which is why the index of our table is absent from the list.

```console runnable
$ $Q -tAc "select relname, age(relfrozenxid) as its_age from pg_class where relfrozenxid <> '0'::xid and relnamespace = 'public'::regnamespace order by relname"
t|0
```

## A transaction that is still open

A horizon can only move to where the oldest snapshot in the cluster allows, so the first thing that holds one back is an ordinary open transaction. A background session takes an id and sits there, and the activity view reports both its id and the snapshot it is holding, as the [[monitoring]] module's `backend_xmin` column.

```console runnable
$ (psql -w -X -h $W -p 5529 -d postgres -c "begin" -c "select pg_current_xact_id()" -c "select pg_sleep(60)" > /dev/null 2>&1 &) ; for I in 1 2 3 4 5 6 7 8; do [ "$($Q -tAc "select count(*) from pg_stat_activity where backend_xid is not null")" = "1" ] && break; sleep 1; done; $Q -tAc "select backend_xid as the_id_it_holds, backend_xmin as the_snapshot_it_holds, age(backend_xmin) as the_snapshot_age from pg_stat_activity where backend_xid is not null"
756|756|1
```

Now insert a row and delete another while that session sits there, and freeze the table. The vacuum is honest about what it could not do: one dead row is not yet removable, and the cutoff it was allowed to use is 756, which is that session's snapshot rather than the current counter.

```console runnable
$ $Q -q -c "insert into t values (4, 'four')" -c "delete from t where id = 1" && $Q -c "vacuum (verbose, freeze) t" 2>&1 | grep -E "removable cutoff|tuples:" | head -2
tuples: 0 removed, 4 remain, 1 are dead but not yet removable
removable cutoff: 756, which was 3 XIDs old when operation ended
```

The table's horizon stopped at exactly that number. A vacuum cannot freeze past the oldest snapshot anybody holds, because a reader holding that snapshot would still expect to find the rows the freeze would have overwritten.

```console runnable
$ $Q -tAc "select relfrozenxid as it_stopped_here, age(relfrozenxid) as its_age, (select min(backend_xmin::text::bigint) from pg_stat_activity where backend_xmin is not null) as the_oldest_snapshot_in_the_cluster from pg_class where oid = 't'::regclass"
756|3|756
```

End the holder and the same freeze moves the horizon straight to the counter. That pair of readings is the whole of the advice about long transactions: a session that holds a snapshot for an hour blocks no writer and takes no row lock, and it stops every vacuum in the cluster from freezing anything newer than its horizon.

```console runnable
$ $Q -tAc "select count(pg_terminate_backend(pid)) as the_holder_ended from pg_stat_activity where backend_xid is not null" ; for I in 1 2 3 4 5 6; do [ "$($Q -tAc "select count(*) from pg_stat_activity where backend_xid is not null")" = "0" ] && break; sleep 1; done; $Q -q -c "vacuum (freeze) t" && $Q -tAc "select relfrozenxid as it_moved_on, age(relfrozenxid) as its_age_now from pg_class where oid = 't'::regclass"
1
759|0
```

## A prepared transaction nobody finished

The second thing that pins a horizon is worse, because it survives the session that made it. A prepared transaction, from the two phase commit the next lesson of this module takes apart, holds its id in the cluster rather than in a backend.

```console runnable
$ $Q -tA -c "begin" -c "insert into t values (5, 'five')" -c "prepare transaction 'p1'" | head -3
BEGIN
INSERT 0 1
PREPARE TRANSACTION
```

It is in a catalogue view of its own, with the id it is holding and the age of that id, and it will stay there across a restart until somebody commits or rolls it back.

```console runnable
$ $Q -tAc "select gid, transaction as the_id_it_holds, age(transaction) as its_age, prepared is not null as it_has_a_timestamp from pg_prepared_xacts"
p1|759|1|t
```

A freeze while it is there stops at its id, exactly as the open transaction stopped a freeze a moment ago.

```console runnable
$ $Q -q -c "insert into t values (6, 'six')" -c "vacuum (freeze) t" && $Q -tAc "select relfrozenxid as pinned_by_the_prepared_transaction, age(relfrozenxid) as its_age, (select count(*) from pg_prepared_xacts) as prepared_transactions from pg_class where oid = 't'::regclass"
759|2|1
```

Committing it frees the horizon. A cluster whose oldest horizon is pinned by a prepared transaction from a crashed application server is the classic version of this: there is nothing running, nothing connected, and the horizon will not move.

```console runnable
$ $Q -q -c "commit prepared 'p1'" -c "vacuum (freeze) t" && $Q -tAc "select relfrozenxid as free_again, age(relfrozenxid) as its_age, (select count(*) from pg_prepared_xacts) as prepared_transactions, (select count(*) from t) as the_rows from pg_class where oid = 't'::regclass"
761|0|0|5
```

## A replication slot

The third is a replication slot, which exists so that a standby or a logical consumer can be behind and still catch up, as the [[replication]] and [[logical-decoding]] modules set up. The way it keeps its promise is by holding a horizon.

```console runnable
$ $Q -tAc "select slot_name is not null as the_slot_was_made from pg_create_logical_replication_slot('wa_slot', 'test_decoding')"
t
```

A logical slot pins the catalogue horizon rather than the data one, so `xmin` is null and `catalog_xmin` holds a number.

```console runnable
$ $Q -tAc "select slot_name, slot_type, xmin is null as no_data_horizon, catalog_xmin, age(catalog_xmin) as its_age from pg_replication_slots"
wa_slot|logical|t|761|0
```

A cluster wide freeze then stops at that number, one behind the counter.

```console runnable
$ $Q -q -c "insert into t values (7, 'seven')" -c "vacuum (freeze)" && $Q -tAc "select datfrozenxid as the_database_horizon, age(datfrozenxid) as its_age, (select catalog_xmin from pg_replication_slots where slot_name = 'wa_slot') as what_the_slot_holds from pg_database where datname = 'postgres'"
761|1|761
```

Dropping the slot frees it. The same thing happens with a physical slot and a standby that has been switched off, which is why a slot nobody is consuming is a disk space problem and a wraparound problem at once.

```console runnable
$ $Q -tAc "select count(pg_drop_replication_slot(slot_name)) as slots_dropped from pg_replication_slots" && $Q -q -c "vacuum (freeze)" && $Q -tAc "select datfrozenxid as the_database_horizon_now, age(datfrozenxid) as its_age, (select count(*) from pg_replication_slots) as slots_left from pg_database where datname = 'postgres'"
1
762|0|0
```

## The four things that pin a horizon

That is the complete list for an ordinary cluster, with the column to read for each one.

```console runnable
$ $Q -tAc "select e as what_pins_the_horizon, w as where_you_read_it from (values ('a transaction that is still open', 'backend_xmin in pg_stat_activity'), ('a prepared transaction nobody finished', 'transaction in pg_prepared_xacts'), ('a replication slot', 'xmin and catalog_xmin in pg_replication_slots'), ('a standby with feedback on', 'the backend_xmin of its walsender')) as s(e, w)"
a transaction that is still open|backend_xmin in pg_stat_activity
a prepared transaction nobody finished|transaction in pg_prepared_xacts
a replication slot|xmin and catalog_xmin in pg_replication_slots
a standby with feedback on|the backend_xmin of its walsender
```

## A cluster near the end of the counter

Everything so far is twelve transactions from a fresh initdb, which tells you nothing about how the server behaves when the distance is real. We cannot run four billion transactions, but we can move the counter, which is what `pg_resetwal` is for: it rewrites the control file of a stopped cluster. This is a repair tool and nothing else, and the only reason it is in this lesson is that it is the only way to see the behaviour at the far end of the counter.

A second cluster of its own for that, with the autovacuum logging turned on so we can see what it does.

```console runnable
$ cd /home/learner/lab/wa && pg_ctl -D pgd -m fast stop > /dev/null 2>&1 ; rm -rf pgd lab.log initdb.log ; cd /home/learner/lab/wa && W=/home/learner/lab/wa && initdb -D pgd2 -U learner --auth=trust -E UTF8 > initdb.log 2>&1 && printf '%s\n' "port = 5530" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" "log_autovacuum_min_duration = 0" >> pgd2/postgresql.conf && pg_ctl -D pgd2 -l lab.log start > /dev/null 2>&1 && for I in 1 2 3 4 5; do pg_isready -h $W -p 5530 -q && break; sleep 1; done; R="psql -w -X -h $W -p 5530 -d postgres"; $R -q -c "create table t (id int primary key, note text)" -c "insert into t values (1, 'one'), (2, 'two')" && $R -tAc "select current_setting('port') as the_port, (select count(*) from t) as the_rows, (select datfrozenxid from pg_database where datname = 'postgres') as the_frozen_horizon, pg_snapshot_xmax(pg_current_snapshot())::text as the_counter"
5530|2|744|754
```

Two numbers before we jump. The commit log packs four transactions into a byte and 8192 bytes into a page, so a page covers 32768 transactions, and the counter should land on one of those boundaries so that the server has a page to extend from. The value we are going to set is 2134016000, which is 32768 times 65125, and the wrap limit will be the current oldest id plus 2147483647.

```console runnable
$ $R -tAc "select 8192 * 4 as transactions_a_commit_log_page, 32768::bigint * 65125 as the_counter_we_are_going_to_set, 744::bigint + 2147483647 as where_the_wrap_limit_will_be"
32768|2134016000|2147484391
```

Now stop the cluster and jump. The `-x` option sets the counter and `-u` sets the oldest id, and setting the second is the point: without it `pg_resetwal` also drags the oldest id forward and the cluster thinks it is young again. Keeping it at 744 leaves the control file saying the counter is 2134016000 and the oldest id anybody has frozen to is 744, which is a cluster 2.1 billion transactions behind. Notice the third line: the database that owns the oldest id is now 0, which is not a real database, so the messages that follow will name an OID instead of a name.

```console runnable
$ pg_ctl -D pgd2 -m fast stop > /dev/null 2>&1 ; pg_resetwal -x 2134016000 -u 744 -D pgd2 2>&1 | head -1 ; pg_controldata -D pgd2 | grep -E "NextXID|oldestXID" | head -3
Write-ahead log reset
Latest checkpoint's NextXID:          0:2134016000
Latest checkpoint's oldestXID:        744
Latest checkpoint's oldestXID's DB:   0
```

## The warning, in single-user mode

A single backend with no postmaster around it is how this cluster is meant to be repaired, and it is also the only place where the warning is visible for as long as you like, because nothing else is running to fix it. Every statement in that session is preceded by the warning and its hint.

```console runnable
$ echo "select count(*) from t;" | postgres --single -D pgd2 postgres 2>&1 | head -2
WARNING:  database with OID 0 must be vacuumed within 13468391 transactions
HINT:  To avoid XID assignment failures, execute a database-wide VACUUM in that database.
```

The statement still runs, and the two rows are still there.

```console runnable
$ echo "select count(*) from t;" | postgres --single -D pgd2 postgres 2>&1 | grep -o 'count = "[0-9]*"' | head -1
count = "2"
```

So does an insert, and the warning comes twice for one statement because the id is assigned and then the counter is checked again.

```console runnable
$ echo "insert into t values (3, 'three');" | postgres --single -D pgd2 postgres 2>&1 | grep -c "must be vacuumed within 13468391 transactions"
2
```

The number in the warning is a countdown. The counter is at 2134016000 and the warning says 13468391, and those add up to exactly the oldest id plus 2147483647, which is the point where ids would start to be read as the future. The countdown is to the wrap limit and not to anything softer.

```console runnable
$ echo "the countdown lands on $((2134016000 + 13468391)) and the wrap limit is $((744 + 2147483647))"
the countdown lands on 2147484391 and the wrap limit is 2147484391
```

## The refusal, read out of the binary

Past a point three million transactions short of that limit the server stops assigning ids to ordinary backends, and that is the message everybody has seen in a postmortem. We cannot produce it on this lab cluster, for a reason the next section makes obvious, but the text is in the binary and worth reading: there are two of it, one for a database it can name and one for an OID when it cannot, and there is a matching pair for multixacts.

```console runnable
$ strings /usr/lib/postgresql/18/bin/postgres | grep "not accepting commands that assign new transaction"
database is not accepting commands that assign new transaction IDs to avoid wraparound data loss in database "%s"
database is not accepting commands that assign new transaction IDs to avoid wraparound data loss in database with OID %u
```

The hint that goes with it names the three things this lesson has already demonstrated, in the order they bite.

```console runnable
$ strings /usr/lib/postgresql/18/bin/postgres | grep -m 1 "or drop stale replication slots"
You might also need to commit or roll back old prepared transactions, or drop stale replication slots.
```

## The server rescues itself

Start the jumped cluster normally and the startup message is the same warning, in the log this time.

```console runnable
$ rm -f lab.log ; pg_ctl -D pgd2 -l lab.log start > /dev/null 2>&1 ; for I in 1 2 3 4 5 6 7 8; do pg_isready -h $W -p 5530 -q && break; sleep 1; done; grep -E "must be vacuumed within|To avoid XID" lab.log | head -2
WARNING:  database with OID 0 must be vacuumed within 13468390 transactions
HINT:  To avoid XID assignment failures, execute a database-wide VACUUM in that database.
```

Then wait a moment and read the horizons again. Every database is at age 0.

```console runnable
$ for I in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do [ "$($R -tAc "select max(age(datfrozenxid)) < 1000 from pg_database" 2>/dev/null)" = "t" ] && break; sleep 1; done; $R -tAc "select datname, age(datfrozenxid) as its_age_now, 2147483647 - age(datfrozenxid) as transactions_left from pg_database order by datname"
postgres|0|2147483647
template0|0|2147483647
template1|0|2147483647
```

Autovacuum is still off in the configuration, and all three databases were rescued anyway. The wraparound defence is not part of autovacuum as a feature you can turn off: the launcher starts a round at startup whatever the setting says, and a table past `autovacuum_freeze_max_age` gets an aggressive vacuum.

```console runnable
$ $R -tAc "select current_setting('autovacuum') as autovacuum_is_still, (select count(*) from pg_database where age(datfrozenxid) < 1000) as databases_rescued_anyway"
off|3
```

The log says how it went. The distance was past `vacuum_failsafe_age`, so the vacuum dropped its index work and its cost delay, which is the failsafe doing exactly what the setting promised.

```console runnable
$ grep -E "failsafe|too far in the past" lab.log | head -2
WARNING:  bypassing nonessential maintenance of table "postgres.public.t" as a failsafe after 0 index scans
DETAIL:  The table's relfrozenxid or relminmxid is too far in the past.
```

More than a hundred tables were frozen in a cluster where nobody asked for a vacuum, our own table among them and every catalogue table too.

```console runnable
$ test $(grep -c "automatic aggressive vacuum to prevent wraparound of table" lab.log) -gt 100 && echo "a vacuum nobody asked for froze more than a hundred tables" ; grep -o "automatic aggressive vacuum to prevent wraparound of table .postgres.public.t." lab.log | head -1 ; grep -o "automatic aggressive vacuum to prevent wraparound of table .postgres.pg_catalog.pg_class." lab.log | head -1
a vacuum nobody asked for froze more than a hundred tables
automatic aggressive vacuum to prevent wraparound of table "postgres.public.t"
automatic aggressive vacuum to prevent wraparound of table "postgres.pg_catalog.pg_class"
```

The commit log directory has one file again, named for the segment the counter is in now rather than the one it started in, because the aggressive vacuums moved the horizon and the server truncated everything older.

```console runnable
$ $R -tAc "select count(*) as files_in_pg_xact from pg_ls_dir('pg_xact')" && ls -1 pgd2/pg_xact
1
07F3
```

Writes work, and the row count is what it should be.

```console runnable
$ $R -tAc "insert into t values (4, 'four')" && $R -tAc "select count(*) as rows_at_the_end from t"
INSERT 0 1
4
```

## The database nobody can connect to

There is one trap in doing this by hand. The usual instruction is to vacuum every database, and the tool for that skips one of them.

```console runnable
$ vacuumdb --freeze --all -h $W -p 5530 2>&1 | tail -2 ; $R -tAc "select datname, age(datfrozenxid) as its_age, datallowconn from pg_database order by datname"
vacuumdb: vacuuming database "postgres"
vacuumdb: vacuuming database "template1"
postgres|0|t
template0|1|f
template1|0|t
```

`vacuumdb --freeze --all` vacuumed `postgres` and `template1` and not `template0`, because `datallowconn` is false for it, and a database that is never vacuumed is a horizon that never moves. Allowing connections for a moment, freezing it and putting the flag back is the fix, and after it `template0` is the most recently frozen database rather than the one holding the cluster back.

```console runnable
$ $R -q -c "alter database template0 allow_connections true" && psql -w -X -h $W -p 5530 -d template0 -q -c "vacuum (freeze)" && $R -q -c "alter database template0 allow_connections false" && $R -tAc "select datname, age(datfrozenxid) as its_age from pg_database order by datname"
postgres|2
template0|1
template1|2
```

## MySQL

There is nothing of this lesson in the other server, and the catalogue says so plainly: no setting and no table anywhere is named after a freeze or a wraparound.

```console runnable
$ mysql learner -N -e "select concat('server settings mentioning a freeze or a wraparound ', count(*)) from performance_schema.global_variables where variable_name like '%freeze%' or variable_name like '%wrap%'" ; mysql learner -N -e "select concat('and tables anywhere named after one ', count(*)) from information_schema.tables where table_name like '%freeze%' or table_name like '%wrap%'"
server settings mentioning a freeze or a wraparound 0
and tables anywhere named after one 0
```

The reason is that the transaction id in an InnoDB row is six bytes rather than four, and the counter behind it is wider still, so running out of ids is not a thing that happens to a running system. What that engine has instead is purge, the job that removes undo records nobody can see any more, and its settings are about lag rather than about age.

```console runnable
$ mysql learner -N -e "select concat('what it has instead is ', count(*), ' purge settings: ', group_concat(variable_name order by variable_name separator ' and ')) from performance_schema.global_variables where variable_name like 'innodb%purge%'"
what it has instead is 5 purge settings: innodb_max_purge_lag and innodb_max_purge_lag_delay and innodb_purge_batch_size and innodb_purge_rseg_truncate_frequency and innodb_purge_threads
```

The number to watch is the history list length in the engine status, which is the count of undo records purge has not got to yet. It moves on every run, so the digits are masked here. A long transaction there holds the history list up in exactly the way a long transaction here holds a horizon up, and the symptom is the same: the files grow while the row count does not.

```console runnable
$ mysql learner -e "show engine innodb status\G" | grep -E "History list length" | sed -E "s/[0-9]+/N/g"
History list length N
```

## SQLite

One file and one writer mean there are no transaction ids in a row at all, so there is nothing to wrap. The pragma list has nothing about freezing, and the two vacuum pragmas it does have are about space rather than about ids.

```console runnable
$ stdbuf -oL sqlite3 wa.db "create table r (id int)" "insert into r values (1)" "select 'pragmas about a freeze ' || count(*) from pragma_pragma_list where name like '%freeze%'" "select 'and the vacuum pragmas it does have are ' || group_concat(name, ' and ') from pragma_pragma_list where name like '%vacuum%'" "select 'rows ' || count(*) from r" && rm -f wa.db
pragmas about a freeze 0
and the vacuum pragmas it does have are auto_vacuum and incremental_vacuum
rows 1
```

## The three engines

```console runnable
$ $R -tAc "select e as engine, c as what_can_wrap_around, w as what_stops_it from (values ('postgres', 'the 32 bit transaction id counter, four billion values', 'a vacuum that freezes rows and moves two horizons'), ('mysql', 'nothing in practice, the counter is 64 bits wide', 'purge, which has settings about lag rather than about age'), ('sqlite', 'nothing, because a row carries no transaction id at all', 'there is nothing to stop')) as t(e, c, w)"
postgres|the 32 bit transaction id counter, four billion values|a vacuum that freezes rows and moves two horizons
mysql|nothing in practice, the counter is 64 bits wide|purge, which has settings about lag rather than about age
sqlite|nothing, because a row carries no transaction id at all|there is nothing to stop
```

## One more jump, and clearing up

One last reading before the cluster goes. Jump the counter further in, to 2146008576, and the countdown in single-user mode is 1475815 rather than 13468391. That is the number an operator watches shrink while a vacuum runs, and the only thing that makes it go back up is a horizon that moves.

```console runnable
$ pg_ctl -D pgd2 -m fast stop > /dev/null 2>&1 ; pg_resetwal -x 2146008576 -u 744 -D pgd2 > /dev/null 2>&1 ; pg_controldata -D pgd2 | grep -E "NextXID" | head -1 ; echo "select 1;" | postgres --single -D pgd2 postgres 2>&1 | grep -o "must be vacuumed within [0-9]* transactions" | head -1
Latest checkpoint's NextXID:          0:2146008576
must be vacuumed within 1475815 transactions
```

```console runnable
$ cd /home/learner/lab/wa && pg_ctl -D pgd2 -m fast stop > /dev/null 2>&1 ; cd /home/learner/lab && rm -rf wa && ls -1 /home/learner/lab | wc -l && pgrep -c postgres
1
9
[exit 0]
```

```quiz
id: q-wa-why
question: "Why can a 32 bit transaction counter run out when it has four billion values?"
options:
  - text: "Because an id only reads as the past while it is within 2147483647 of the counter, so half the counter is unusable"
    correct: true
    explain: "The comparison is modular, so an id further back than that would start to read as the future. That is why age() of an id two billion ahead came back negative."
  - text: "Because ids are never reused, so the four billionth transaction is the last one the cluster can run"
    why: "Ids are reused. Freezing is what makes the old ones reusable, which is the whole of this lesson."
  - text: "Because each row needs two ids, so a cluster really has two billion"
    why: "A row carries two ids but they come out of the same counter and the limit is about distance, not about how many a row holds."
  - text: "Because the commit log can only hold two billion entries"
    why: "The commit log is truncated as the horizon moves. Its size is a consequence of the horizon, not the limit."
```

```quiz
id: q-wa-freeze
question: "What does a freeze change in a row version?"
options:
  - text: "It sets both xmin bits, which together mean frozen, and leaves the id in t_xmin alone"
    correct: true
    explain: "The three rows kept t_xmin 755 and went from 256 to 768. Freezing makes the id irrelevant rather than removing it."
  - text: "It writes the frozen id, 2, into t_xmin"
    why: "Old versions did exactly that. This server sets the bits instead, which is why a frozen row still shows you its inserting transaction."
  - text: "It removes the row and writes a fresh copy with no ids"
    why: "Nothing is rewritten. The vacuum sets bits in the header of the version that is already there."
  - text: "It sets the all frozen bit in the visibility map and nothing in the row"
    why: "Both happen, and the map bit is only legal because the rows on the page carry the bits."
```

```quiz
id: q-wa-horizon
question: "What does a table's relfrozenxid record?"
options:
  - text: "The id below which every row in that table is known frozen, so nothing older has to be looked up"
    correct: true
    explain: "Its age is the distance the wraparound machinery watches, and a vacuum that freezes is what moves it."
  - text: "The id of the last transaction that wrote to the table"
    why: "That is not recorded anywhere. The horizon is about what has been frozen, not about what has been written."
  - text: "The oldest transaction currently running against the table"
    why: "That is a snapshot horizon, which lives in pg_stat_activity and is what stops relfrozenxid from moving."
  - text: "The id the next vacuum will freeze to"
    why: "The cutoff a vacuum may use is computed when it runs, from the settings and the oldest snapshot."
```

```quiz
id: q-wa-settings
question: "Which of the four settings makes autovacuum run whatever else it was doing?"
options:
  - text: "autovacuum_freeze_max_age, at 200000000"
    correct: true
    explain: "A table past that age gets an aggressive vacuum even when autovacuum is off in the configuration, which is what the jumped cluster demonstrated."
  - text: "vacuum_freeze_min_age, at 50000000"
    why: "That one only says how old an id must be before a freeze may replace it. It starts no vacuum."
  - text: "vacuum_freeze_table_age, at 150000000"
    why: "That one makes a vacuum that is already running stop skipping pages. It starts no vacuum either."
  - text: "vacuum_failsafe_age, at 1600000000"
    why: "That is the last resort, where a running vacuum drops its index work and its cost delay."
```

```quiz
id: q-wa-open
question: "A vacuum reports a removable cutoff three ids behind the counter. What is going on?"
options:
  - text: "Another session is holding a snapshot, and the vacuum may not freeze or remove anything newer than it"
    correct: true
    explain: "The cutoff was 756, which was the open session's backend_xmin, and relfrozenxid stopped at exactly that number."
  - text: "The vacuum has not finished and the cutoff will move when it does"
    why: "The cutoff is decided before the scan and reported at the end. It does not move during the run."
  - text: "The table is too small for the vacuum to bother freezing"
    why: "Size does not enter into it. The cutoff is about what readers may still need."
  - text: "The three ids are the vacuum's own transaction and its two workers"
    why: "A vacuum of one small table assigns one id at most, and the cutoff came from another session's snapshot."
```

```quiz
id: q-wa-prepared
question: "Why is a prepared transaction a worse wraparound risk than a long running one?"
options:
  - text: "It holds its id in the cluster rather than in a session, so it survives a restart and there is nothing to terminate"
    correct: true
    explain: "It sits in pg_prepared_xacts with the id it holds until somebody commits or rolls it back, and until then no freeze can pass it."
  - text: "It holds an exclusive lock on every table it touched"
    why: "It does hold its locks, but locks are not what stops a freeze. The id it keeps is."
  - text: "It consumes an id per statement rather than one per transaction"
    why: "It is one transaction with one id. Subtransactions are the ones that consume several."
  - text: "It cannot be read from SQL, so you have no way to find it"
    why: "It is in a catalogue view with its name, its id and the age of that id."
```

```quiz
id: q-wa-slot
question: "What does a logical replication slot's catalog_xmin pin?"
options:
  - text: "The catalogue horizon, so a cluster wide freeze stops at that id until the slot is consumed or dropped"
    correct: true
    explain: "The slot reported a null xmin and a catalog_xmin of 761, and the freeze afterwards left the database horizon at 761."
  - text: "Nothing, because a slot only holds write ahead log segments"
    why: "It holds segments as well, which is the disk space half of the problem. The horizon is the other half."
  - text: "The horizon of the table being decoded only"
    why: "It is a cluster wide catalogue horizon, which is why it showed up in datfrozenxid rather than in one relfrozenxid."
  - text: "The oldest snapshot of the consuming session"
    why: "A slot's whole point is to hold a position with no session connected at all."
```

```quiz
id: q-wa-rescue
question: "A cluster is started with its counter 2.1 billion ids past its oldest frozen id and autovacuum off. What happens?"
options:
  - text: "The launcher runs a round at startup anyway and aggressive vacuums bring every database back to age 0"
    correct: true
    explain: "Every database read age 0 within seconds, more than a hundred tables were frozen, and the setting still said off."
  - text: "Nothing, because autovacuum is off and nothing else freezes"
    why: "The wraparound defence is not optional. The setting only governs the ordinary size and age driven vacuums."
  - text: "The server refuses to start until a vacuum is run in single-user mode"
    why: "It starts, warns in the log, and fixes itself. Single-user mode is for the case where it cannot."
  - text: "Reads work and writes are refused until an operator intervenes"
    why: "Writes worked. The refusal needs the counter three million from the wrap limit and a defence that has failed."
```

```quiz
id: q-wa-engines
question: "Where do the other two engines stand on wraparound?"
options:
  - text: "Neither has it, because one has a wider id and purge instead of freezing and the other has no id in a row at all"
    correct: true
    explain: "No setting and no table in the other server is named after a freeze or a wraparound, and SQLite has no pragma for one either."
  - text: "Both have it, under different names"
    why: "The catalogue of each was asked, and neither has anything of the kind."
  - text: "The other server has it and SQLite does not"
    why: "The other server's row id is six bytes and its counter wider, so it does not run out on a running system."
  - text: "SQLite has it, because its rowid counter is 64 bits"
    why: "The rowid is not a transaction id, and with one writer there is nothing to tell transactions apart with."
```

## What to remember

An id reads as the past only while it is within 2147483647 of the counter, so half the counter is unusable and freezing is what makes the rest reusable.

A freeze sets both xmin bits, which together mean frozen, and leaves the inserting id in the header untouched.

`relfrozenxid` per table and `datfrozenxid` per database are the horizons, the control file holds the oldest of them, and `age()` turns any of them into a distance.

The four settings escalate: a minimum age to freeze at, a table age that stops a vacuum skipping pages, an age that makes autovacuum run whatever else it was doing, and a failsafe age that drops the cost delay and the index work.

Subtract the age from 2147483647 and you have the transactions a database has left, which is the one number worth putting on a dashboard.

A horizon only moves as far as the oldest snapshot allows, so an open transaction holds it back and so does a prepared transaction and so does a replication slot.

The server's own hint names those three in the order they bite, and the view to read for each is `pg_stat_activity`, `pg_prepared_xacts` and `pg_replication_slots`.

An anti-wraparound vacuum runs even with autovacuum off, at startup and whenever a table is past `autovacuum_freeze_max_age`, so reaching the refusal means the defence itself was blocked.

`vacuumdb --freeze --all` skips `template0` because connections to it are not allowed, and a database that is never vacuumed is a horizon that never moves.

MySQL has no wraparound because its row ids are wider, and what it watches instead is the history list of undo records purge has not reached; SQLite has no transaction id in a row at all.

## Practical tasks

```task
id: p-wa-horizons
title: "The two horizons, and a freeze of your own"
folder: /home/learner/lab/wa-t1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/wa-t1
  cd /home/learner/lab/wa-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f facts.txt horizons.txt freeze.txt settings.txt initdb.log lab.log
goal: |
  1. Make a cluster of your own on port 5540 with autovacuum off and pageinspect and pg_visibility and a table of three rows, then write facts.txt with the port and the rows and the counter, the ids the counter has and the most one id can be behind it, the age of an id four behind and of an id two billion ahead and of the frozen id, and what the commit log says about the bootstrap and frozen ids beside the first id a transaction can get.
  2. Write horizons.txt with every database and its frozen horizon and the age of it and whether connections are allowed, your table with its horizon and age and its multixact horizon, the oldest id in the control file with the database that owns it and the oldest active id, and the transactions each database has left.
  3. Write freeze.txt with every line pointer and the inserting id and the committed hint bit and the frozen bits before a freeze, the same pointers after a freezing vacuum, the table horizon and its age against the counter, and both bits of the visibility map.
  4. Write settings.txt with the four settings that turn the distance into behaviour and their values, every relation in your schema that carries a horizon with its age, and the rows at the end.
hints:
  - 'initdb -D pgd -U learner --auth=trust -E UTF8 and then append the port and the socket directory and autovacuum off to pgd/postgresql.conf'
  - 'age of a transaction id is the distance back to the counter, so an id ahead of the counter comes back negative'
  - 'heap_page_items does not set hint bits, so run an ordinary select over the table before reading the masks'
  - 'the frozen bits are both xmin bits at once, which is 768 out of t_infomask'
solution: |
  cd /home/learner/lab/wa-t1
  W=/home/learner/lab/wa-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5540" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5540 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5540 -d postgres"
  $Q -q -c "create extension pageinspect" -c "create extension pg_visibility" -c "create table t (id int primary key, note text) with (autovacuum_enabled = false, fillfactor = 100)" -c "insert into t values (1, 'one'), (2, 'two'), (3, 'three')"
  $Q -tAc "select current_setting('port') as the_port, (select count(*) from t) as the_rows, pg_snapshot_xmax(pg_current_snapshot())::text as the_counter" > facts.txt
  $Q -tAc "select 4294967296 as ids_the_counter_has, 2147483647 as the_most_you_can_be_behind" >> facts.txt
  $Q -tAc "select age('752'::xid) as an_id_just_behind_us, age('2000000000'::xid) as an_id_two_billion_away, age('2'::xid) as the_frozen_id" >> facts.txt
  $Q -tAc "select pg_xact_status('1'::xid8) as the_bootstrap_id, pg_xact_status('2'::xid8) as the_frozen_id, 3 as the_first_id_a_transaction_can_get" >> facts.txt
  $Q -tAc "select datname, datfrozenxid, age(datfrozenxid) as its_age, datallowconn from pg_database order by datname" > horizons.txt
  $Q -tAc "select relname, relfrozenxid, age(relfrozenxid) as its_age, relminmxid from pg_class where oid = 't'::regclass" >> horizons.txt
  $Q -tAc "select oldest_xid, oldest_xid_dbid, oldest_active_xid from pg_control_checkpoint()" >> horizons.txt
  $Q -tAc "select datname, 2147483647 - age(datfrozenxid) as transactions_left from pg_database order by datname" >> horizons.txt
  $Q -tAc "select count(*) from t" > /dev/null
  $Q -tAc "select lp, t_xmin, t_infomask & 256 as xmin_committed, t_infomask & 768 as frozen_bits from heap_page_items(get_raw_page('t', 0)) order by lp" > freeze.txt
  $Q -q -c "vacuum (freeze) t"
  $Q -tAc "select lp, t_xmin, t_infomask & 768 as frozen_bits from heap_page_items(get_raw_page('t', 0)) order by lp" >> freeze.txt
  $Q -tAc "select relfrozenxid as the_tables_horizon_now, age(relfrozenxid) as its_age, pg_snapshot_xmax(pg_current_snapshot())::text as the_counter from pg_class where oid = 't'::regclass" >> freeze.txt
  $Q -tAc "select all_visible, all_frozen from pg_visibility_map_summary('t')" >> freeze.txt
  $Q -tAc "select name, setting from pg_settings where name in ('autovacuum_freeze_max_age', 'vacuum_failsafe_age', 'vacuum_freeze_min_age', 'vacuum_freeze_table_age') order by name" > settings.txt
  $Q -tAc "select relname, age(relfrozenxid) as its_age from pg_class where relfrozenxid <> '0'::xid and relnamespace = 'public'::regnamespace order by relname" >> settings.txt
  $Q -tAc "select count(*) as rows_at_the_end from t" >> settings.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "facts.txt has the arithmetic of the counter"
    run: cd /home/learner/lab/wa-t1 && test -s facts.txt && cat facts.txt
    expect: |
      5540|3|756
      4294967296|2147483647
      4|-1999999244|2147483647
      committed|committed|3
  - name: "horizons.txt has both horizons and the control file"
    run: cd /home/learner/lab/wa-t1 && test -s horizons.txt && cat horizons.txt
    expect: |
      postgres|744|12|t
      template0|744|12|f
      template1|744|12|t
      t|754|2|1
      744|1|0
      postgres|2147483635
      template0|2147483635
      template1|2147483635
  - name: "freeze.txt has the bits a freeze sets"
    run: cd /home/learner/lab/wa-t1 && test -s freeze.txt && cat freeze.txt
    expect: |
      1|755|256|256
      2|755|256|256
      3|755|256|256
      1|755|768
      2|755|768
      3|755|768
      756|0|756
      1|1
  - name: "settings.txt has the four settings"
    run: cd /home/learner/lab/wa-t1 && test -s settings.txt && cat settings.txt
    expect: |
      autovacuum_freeze_max_age|200000000
      vacuum_failsafe_age|1600000000
      vacuum_freeze_min_age|50000000
      vacuum_freeze_table_age|150000000
      t|0
      3
```
```task
id: p-wa-pinned
title: "What stops a horizon from moving"
folder: /home/learner/lab/wa-t2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/wa-t2
  cd /home/learner/lab/wa-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f facts.txt open.txt prepared.txt slot.txt initdb.log lab.log
goal: |
  1. Make a cluster of your own on port 5541 with autovacuum off and logical write ahead logging and prepared transactions allowed and a frozen table of two rows, then write facts.txt with the port and the rows and the table horizon with its age.
  2. Write open.txt with a background transaction that takes an id and holds it, the id and the snapshot it holds and the age of that snapshot, then an insert and a delete and a verbose freezing vacuum with the tuples line and the removable cutoff it was allowed to use, the table horizon it stopped at with the oldest snapshot in the cluster, the holder ended, and the horizon after the same vacuum runs again.
  3. Write prepared.txt with a transaction that inserts a row and prepares instead of committing, the prepared transaction with the id it holds and the age of that id and whether it has a timestamp, another insert and a freeze with the horizon it is pinned to and how many prepared transactions there are, then the prepared transaction committed and the horizon free again.
  4. Write slot.txt with a logical replication slot of your own, the slot with its type and whether it holds a data horizon and the catalogue one it does hold with its age, an insert and a cluster wide freeze with the database horizon and what the slot is holding, then the slot dropped and the database horizon afterwards with the slots left and the rows.
hints:
  - 'hold a transaction open in a background psql with pg_sleep and poll pg_stat_activity until its backend_xid is there'
  - 'the cutoff a vacuum reports is the oldest snapshot in the cluster, not the counter'
  - 'prepare transaction needs max_prepared_transactions above zero, which is a restart on a running cluster and a line in the file on a new one'
  - 'a logical slot needs wal_level set to logical, and test_decoding is the output plugin that ships with the server'
solution: |
  cd /home/learner/lab/wa-t2
  W=/home/learner/lab/wa-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5541" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" "wal_level = logical" "max_prepared_transactions = 10" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5541 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5541 -d postgres"
  $Q -q -c "create table t (id int primary key, note text) with (autovacuum_enabled = false, fillfactor = 100)" -c "insert into t values (1, 'one'), (2, 'two')" -c "vacuum (freeze) t"
  $Q -tAc "select current_setting('port') as the_port, (select count(*) from t) as the_rows, relfrozenxid as the_tables_horizon, age(relfrozenxid) as its_age from pg_class where oid = 't'::regclass" > facts.txt
  (psql -w -X -h $W -p 5541 -d postgres -c "begin" -c "select pg_current_xact_id()" -c "select pg_sleep(60)" > /dev/null 2>&1 &)
  for I in 1 2 3 4 5 6 7 8 9 10; do [ "$($Q -tAc "select count(*) from pg_stat_activity where backend_xid is not null")" = "1" ] && break; sleep 1; done
  $Q -tAc "select backend_xid as the_id_it_holds, backend_xmin as the_snapshot_it_holds, age(backend_xmin) as the_snapshot_age from pg_stat_activity where backend_xid is not null" > open.txt
  $Q -q -c "insert into t values (3, 'three')" -c "delete from t where id = 1"
  $Q -c "vacuum (verbose, freeze) t" 2>&1 | grep -E "removable cutoff|tuples:" | head -2 >> open.txt
  $Q -tAc "select relfrozenxid as it_stopped_here, age(relfrozenxid) as its_age, (select min(backend_xmin::text::bigint) from pg_stat_activity where backend_xmin is not null) as the_oldest_snapshot from pg_class where oid = 't'::regclass" >> open.txt
  $Q -tAc "select count(pg_terminate_backend(pid)) as the_holder_ended from pg_stat_activity where backend_xid is not null" >> open.txt
  for I in 1 2 3 4 5 6 7 8; do [ "$($Q -tAc "select count(*) from pg_stat_activity where backend_xid is not null")" = "0" ] && break; sleep 1; done
  $Q -q -c "vacuum (freeze) t"
  $Q -tAc "select relfrozenxid as it_moved_on, age(relfrozenxid) as its_age_now from pg_class where oid = 't'::regclass" >> open.txt
  $Q -tA -c "begin" -c "insert into t values (4, 'four')" -c "prepare transaction 'p1'" > prepared.txt
  $Q -tAc "select gid, transaction as the_id_it_holds, age(transaction) as its_age, prepared is not null as it_has_a_timestamp from pg_prepared_xacts" >> prepared.txt
  $Q -q -c "insert into t values (5, 'five')" -c "vacuum (freeze) t"
  $Q -tAc "select relfrozenxid as pinned_by_the_prepared_transaction, age(relfrozenxid) as its_age, (select count(*) from pg_prepared_xacts) as prepared_transactions from pg_class where oid = 't'::regclass" >> prepared.txt
  $Q -q -c "commit prepared 'p1'" -c "vacuum (freeze) t"
  $Q -tAc "select relfrozenxid as free_again, age(relfrozenxid) as its_age, (select count(*) from pg_prepared_xacts) as prepared_transactions from pg_class where oid = 't'::regclass" >> prepared.txt
  $Q -tAc "select slot_name is not null as the_slot_was_made from pg_create_logical_replication_slot('wa_slot', 'test_decoding')" > slot.txt
  $Q -tAc "select slot_name, slot_type, xmin is null as no_data_horizon, catalog_xmin, age(catalog_xmin) as its_age from pg_replication_slots" >> slot.txt
  $Q -q -c "insert into t values (6, 'six')" -c "vacuum (freeze)"
  $Q -tAc "select datfrozenxid as the_database_horizon, age(datfrozenxid) as its_age, (select catalog_xmin from pg_replication_slots where slot_name = 'wa_slot') as what_the_slot_holds from pg_database where datname = 'postgres'" >> slot.txt
  $Q -tAc "select count(pg_drop_replication_slot(slot_name)) as slots_dropped from pg_replication_slots" >> slot.txt
  $Q -q -c "vacuum (freeze)"
  $Q -tAc "select datfrozenxid as the_database_horizon_now, age(datfrozenxid) as its_age, (select count(*) from pg_replication_slots) as slots_left, (select count(*) from t) as the_rows from pg_database where datname = 'postgres'" >> slot.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "facts.txt has the table horizon"
    run: cd /home/learner/lab/wa-t2 && test -s facts.txt && cat facts.txt
    expect: |
      5541|2|754|0
  - name: "open.txt has the cutoff an open transaction forces"
    run: cd /home/learner/lab/wa-t2 && test -s open.txt && cat open.txt
    expect: |
      754|754|1
      tuples: 0 removed, 3 remain, 1 are dead but not yet removable
      removable cutoff: 754, which was 3 XIDs old when operation ended
      754|3|754
      1
      757|0
  - name: "prepared.txt has the horizon a prepared transaction pins"
    run: cd /home/learner/lab/wa-t2 && test -s prepared.txt && cat prepared.txt
    expect: |
      BEGIN
      INSERT 0 1
      PREPARE TRANSACTION
      p1|757|1|t
      757|2|1
      759|0|0
  - name: "slot.txt has the catalogue horizon a slot holds"
    run: cd /home/learner/lab/wa-t2 && test -s slot.txt && cat slot.txt
    expect: |
      t
      wa_slot|logical|t|759|0
      759|1|759
      1
      760|0|0|5
```
```task
id: p-wa-near-the-end
title: "A cluster near the end of the counter"
folder: /home/learner/lab/wa-t3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/wa-t3
  cd /home/learner/lab/wa-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f facts.txt jump.txt rescue.txt engines.txt initdb.log lab.log wa.db
goal: |
  1. Make a cluster of your own on port 5542 with autovacuum off and the autovacuum logging turned on and a table of two rows, then write facts.txt with the port and the rows and the frozen horizon, the transactions one commit log page covers and the counter you are about to set and the wrap limit it implies, and how many settings have freeze in the name.
  2. Stop the cluster and move its counter to 2134016000 while keeping the oldest id, then write jump.txt with what the reset printed and the three control file lines, the warning and the hint a single backend prints for a plain select, the count that select returned, and the countdown added to the counter beside the wrap limit.
  3. Start the cluster normally and write rescue.txt with the warning and the hint from the log, every database and the age of its horizon once the server has caught up, the autovacuum setting beside how many databases were rescued anyway, the two failsafe lines from the log, a line saying more than a hundred tables were frozen, an insert and a checkpoint with the files in the commit log directory, and the rows at the end.
  4. Write engines.txt with a freezing vacuum of every database and the databases it reported, every database with its age and whether connections are allowed, the other server engine with how many settings it has about a freeze or a wraparound and how many about purge, SQLite with how many pragmas it has about a freeze and the vacuum pragmas it does have, and a three row table naming what stops a wraparound in each engine.
hints:
  - 'pg_resetwal -x sets the counter and -u sets the oldest id, and without the second one the cluster thinks it is young again'
  - 'pick a counter that is a multiple of 32768 so it lands on a commit log page boundary'
  - 'postgres --single -D pgd postgres reads statements on standard input and prints the warning before each one'
  - 'poll until the oldest age in pg_database is small rather than sleeping, because the vacuums run on their own schedule'
solution: |
  cd /home/learner/lab/wa-t3
  W=/home/learner/lab/wa-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5542" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" "log_autovacuum_min_duration = 0" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5542 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5542 -d postgres"
  $Q -q -c "create table t (id int primary key, note text)" -c "insert into t values (1, 'one'), (2, 'two')"
  $Q -tAc "select current_setting('port') as the_port, (select count(*) from t) as the_rows, (select datfrozenxid from pg_database where datname = 'postgres') as the_frozen_horizon" > facts.txt
  $Q -tAc "select 8192 * 4 as transactions_a_commit_log_page, 32768::bigint * 65125 as the_counter_we_will_set, 744::bigint + 2147483647 as the_wrap_limit" >> facts.txt
  $Q -tAc "select count(*) as settings_with_freeze_in_the_name from pg_settings where name like '%freeze%'" >> facts.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  pg_resetwal -x 2134016000 -u 744 -D pgd 2>&1 | head -1 > jump.txt
  pg_controldata -D pgd | grep -E "NextXID|oldestXID" | head -3 >> jump.txt
  echo "select count(*) from t;" | postgres --single -D pgd postgres 2>&1 | head -2 >> jump.txt
  echo "select count(*) from t;" | postgres --single -D pgd postgres 2>&1 | grep -o 'count = "[0-9]*"' | head -1 >> jump.txt
  echo "the countdown lands on $((2134016000 + 13468391)) and the wrap limit is $((744 + 2147483647))" >> jump.txt
  rm -f lab.log
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5542 -q && break; sleep 1; done
  grep -E "must be vacuumed within|To avoid XID" lab.log | head -2 > rescue.txt
  for I in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do [ "$($Q -tAc "select max(age(datfrozenxid)) < 1000 from pg_database" 2>/dev/null)" = "t" ] && break; sleep 1; done
  $Q -tAc "select datname, age(datfrozenxid) as its_age_now from pg_database order by datname" >> rescue.txt
  $Q -tAc "select current_setting('autovacuum') as autovacuum_is_still, (select count(*) from pg_database where age(datfrozenxid) < 1000) as databases_rescued_anyway" >> rescue.txt
  grep -E "failsafe|too far in the past" lab.log | head -2 >> rescue.txt
  test $(grep -c "automatic aggressive vacuum to prevent wraparound of table" lab.log) -gt 100 && echo "more than a hundred tables were frozen by a vacuum nobody asked for" >> rescue.txt
  $Q -tAc "insert into t values (3, 'three')" >> rescue.txt
  $Q -q -c "checkpoint"
  $Q -tAc "select count(*) as files_in_pg_xact from pg_ls_dir('pg_xact')" >> rescue.txt
  $Q -tAc "select count(*) as rows_at_the_end from t" >> rescue.txt
  vacuumdb --freeze --all -h $W -p 5542 2>&1 | tail -2 > engines.txt
  $Q -tAc "select datname, age(datfrozenxid) as its_age, datallowconn from pg_database order by datname" >> engines.txt
  mysql learner -N -e "select concat('server settings mentioning a freeze or a wraparound ', count(*)) from performance_schema.global_variables where variable_name like '%freeze%' or variable_name like '%wrap%'" >> engines.txt
  mysql learner -N -e "select concat('and purge settings ', count(*)) from performance_schema.global_variables where variable_name like 'innodb%purge%'" >> engines.txt
  stdbuf -oL sqlite3 wa.db "create table r (id int)" "insert into r values (1)" "select 'pragmas about a freeze ' || count(*) from pragma_pragma_list where name like '%freeze%'" "select 'and the vacuum pragmas it has are ' || group_concat(name, ' and ') from pragma_pragma_list where name like '%vacuum%'" >> engines.txt
  rm -f wa.db
  $Q -tAc "select e as engine, w as what_stops_a_wraparound from (values ('postgres', 'a vacuum that freezes rows and moves two horizons'), ('mysql', 'purge, with settings about lag rather than about age'), ('sqlite', 'there is nothing to stop')) as t(e, w)" >> engines.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "facts.txt has the counter you are about to set"
    run: cd /home/learner/lab/wa-t3 && test -s facts.txt && cat facts.txt
    expect: |
      5542|2|744
      32768|2134016000|2147484391
      7
  - name: "jump.txt has the warning from a single backend"
    run: cd /home/learner/lab/wa-t3 && test -s jump.txt && cat jump.txt
    expect: |
      Write-ahead log reset
      Latest checkpoint's NextXID:          0:2134016000
      Latest checkpoint's oldestXID:        744
      Latest checkpoint's oldestXID's DB:   0
      WARNING:  database with OID 0 must be vacuumed within 13468391 transactions
      HINT:  To avoid XID assignment failures, execute a database-wide VACUUM in that database.
      count = "2"
      the countdown lands on 2147484391 and the wrap limit is 2147484391
  - name: "rescue.txt has the vacuum nobody asked for"
    run: cd /home/learner/lab/wa-t3 && test -s rescue.txt && cat rescue.txt
    expect: |
      WARNING:  database with OID 0 must be vacuumed within 13468391 transactions
      HINT:  To avoid XID assignment failures, execute a database-wide VACUUM in that database.
      postgres|0
      template0|0
      template1|0
      off|3
      WARNING:  bypassing nonessential maintenance of table "postgres.public.t" as a failsafe after 0 index scans
      DETAIL:  The table's relfrozenxid or relminmxid is too far in the past.
      more than a hundred tables were frozen by a vacuum nobody asked for
      INSERT 0 1
      1
      3
  - name: "engines.txt has the database that is skipped"
    run: cd /home/learner/lab/wa-t3 && test -s engines.txt && cat engines.txt
    expect: |
      vacuumdb: vacuuming database "postgres"
      vacuumdb: vacuuming database "template1"
      postgres|0|t
      template0|1|f
      template1|0|t
      server settings mentioning a freeze or a wraparound 0
      and purge settings 5
      pragmas about a freeze 0
      and the vacuum pragmas it has are auto_vacuum and incremental_vacuum
      postgres|a vacuum that freezes rows and moves two horizons
      mysql|purge, with settings about lag rather than about age
      sqlite|there is nothing to stop
```
