---
id: subtransactions
title: "Subtransactions"
objective: "Follow a savepoint into a subtransaction id, and say what it costs in ids, locks and shared memory."
objectives:
  - "Say which statements get a subtransaction id and which do not."
  - "Read the parent of a subtransaction out of pg_subtrans by hand."
  - "Count the ids, locks and cache slots one transaction with savepoints uses."
  - "Explain why an exception handler in a loop consumes a transaction id per iteration."
---

A transaction in this server is not always one transaction. `SAVEPOINT` opens a nested one, and so does every `BEGIN ... EXCEPTION` block in a plpgsql function, and the server calls them subtransactions. The reason they exist is the behaviour you have already met from the other side: an error in this server aborts the whole transaction, so if you want to try something that might fail and carry on afterwards, somebody has to be able to abort a part of it. A subtransaction is that part.

What makes them worth a lesson of their own is that they are not free and the cost is not where you would look for it. A subtransaction that writes gets a transaction id of its own, out of the same counter the [[transactions]] module's commits come from. It takes a lock. It occupies a slot in a fixed size array in shared memory, and when that array overflows every other backend in the cluster pays for it. It needs a second on disk structure, beside the commit log, whose only job is to record who its parent was. And an exception handler inside a loop over a million rows means a million transaction ids, which is a wraparound problem rather than a style question.

Everything in this lesson is readable: the ids in the rows, the parent map on disk, the locks, the cache counter, and the records in the log. The lab is a cluster of our own with autovacuum off, because we want to read pages and a parent map that nothing else is rewriting.

```console runnable
$ cd /home/learner/lab && rm -rf sb && mkdir -p sb && cd /home/learner/lab/sb && W=/home/learner/lab/sb && initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1 && printf '%s\n' "port = 5511" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf && pg_ctl -D pgd -l lab.log start > /dev/null 2>&1 && for I in 1 2 3 4 5; do pg_isready -h $W -p 5511 -q && break; sleep 1; done; Q="psql -w -X -h $W -p 5511 -d postgres"; $Q -tAc "select current_setting('port') as the_port, version() ~ 'PostgreSQL 18' as it_is_eighteen"
5511|t
```

One table, no rows yet, and the counter standing at 755.

```console runnable
$ $Q -q -c "create extension pageinspect" -c "create extension pg_walinspect" -c "create table s (id int, note text) with (autovacuum_enabled = false, fillfactor = 100)" && $Q -tAc "select pg_snapshot_xmax(pg_current_snapshot()) as the_next_id, (select count(*) from s) as rows_now"
755|0
```

## A savepoint that writes nothing

Start with the cheapest case. A transaction takes an id, opens a savepoint, and asks what its id is.

```console runnable
$ $Q -tA -c "begin" -c "select pg_current_xact_id() as the_top_level_id" -c "savepoint a" -c "select pg_current_xact_id() as inside_savepoint_a" -c "select pg_current_xact_id_if_assigned() as and_the_assigned_one" -c "commit"
BEGIN
755
SAVEPOINT
755
755
COMMIT
```

Two things to take from that. The first is that `pg_current_xact_id()` inside the savepoint reports 755, which is the top level transaction's id rather than any new one. That function always reports the top level id, and there is no function anywhere in the server that will show you a subtransaction id directly. The second is that nothing new was assigned: the counter after the transaction has moved by exactly one.

```console runnable
$ $Q -tAc "select pg_snapshot_xmax(pg_current_snapshot()) as the_next_id_after_that"
756
```

So a savepoint by itself costs nothing in ids. What costs an id is writing, exactly as it is for a top level transaction: an id exists so that other transactions can decide whether to believe your writes, and a savepoint that wrote nothing has nothing for them to disbelieve.

## A savepoint that writes

Now the same shape with an insert in each savepoint.

```console runnable
$ $Q -tA -c "begin" -c "select pg_current_xact_id() as the_top_level_id" -c "savepoint a" -c "insert into s values (1, 'written in a')" -c "select pg_current_xact_id() as what_the_function_still_says" -c "savepoint b" -c "insert into s values (2, 'written in b')" -c "commit"
BEGIN
756
SAVEPOINT
INSERT 0 1
756
SAVEPOINT
INSERT 0 1
COMMIT
```

Still 756 from the function, in the middle of the transaction, after the first savepoint has already written a row. The ids the subtransactions got are not in that reading at all. They are in the rows.

```console runnable
$ $Q -tAc "select id, note, xmin::text::bigint as the_id_in_the_row, cmin, ctid from s order by id"
1|written in a|757|0|(0,1)
2|written in b|758|1|(0,2)
```

The row written inside savepoint `a` carries 757 and the row written inside savepoint `b` carries 758, while the transaction as a whole was 756. Three ids for one transaction, and the two that the function would not show you are the ones stamped on the data. The command ids are 0 and 1, counting the statements of the transaction as a whole rather than of the subtransaction, which is why the second row has command id 1 even though it is the first statement of savepoint `b`.

```console runnable
$ $Q -tAc "select pg_snapshot_xmax(pg_current_snapshot()) as the_next_id, (select min(xmin::text::bigint) from s) as the_first_subtransaction, (select max(xmin::text::bigint) from s) as the_second_one"
759|757|758
```

The commit log answers for both of them, and both rows carry the committed hint bit, because when the top level transaction committed the server marked every one of its subtransactions committed as well.

```console runnable
$ $Q -tAc "select lp, t_xmin, t_xmax, t_field3 as command_id, t_infomask & 256 as xmin_committed, pg_xact_status(t_xmin::text::xid8) as the_commit_log from heap_page_items(get_raw_page('s', 0)) order by lp"
1|757|0|0|256|committed
2|758|0|1|256|committed
```

That is the first half of the mechanism. A subtransaction that writes is a transaction in every way that matters to a reader: it has an id, its id is in the row, and the commit log has two bits about it.

## Rolling back to a savepoint

The point of a savepoint is to be able to abandon part of the work. Here the top level transaction writes a row of its own, a savepoint writes another, we roll back to the savepoint, and then we write one more.

```console runnable
$ $Q -tA -c "begin" -c "select pg_current_xact_id() as the_top_level_id" -c "insert into s values (3, 'written by the top')" -c "savepoint c" -c "insert into s values (4, 'written in c')" -c "rollback to savepoint c" -c "select pg_current_xact_id() as after_the_rollback" -c "insert into s values (5, 'written after the rollback')" -c "commit"
BEGIN
759
INSERT 0 1
SAVEPOINT
INSERT 0 1
ROLLBACK
759
INSERT 0 1
COMMIT
```

Four rows visible, five line pointers, which is the shape the [[mvcc-and-vacuum]] module would predict: the abandoned row is still on the page.

```console runnable
$ $Q -tAc "select count(*) as rows_i_can_see, (select count(*) from heap_page_items(get_raw_page('s', 0))) as line_pointers from s"
4|5
```

Five line pointers and five ids, and the whole of the lesson so far is in that reading. 757 and 758 were the two subtransactions of the first transaction. 759 is the top level transaction of the second one, which wrote a row itself. 760 is the savepoint we rolled back, and the commit log says aborted, and its row carries the invalid bit rather than the committed one, exactly as a rolled back transaction's row does. 761 is a subtransaction nobody asked for: rolling back to a savepoint does not close it, it re-establishes it, so the insert that came afterwards ran in a new subtransaction with a new id.

```console runnable
$ $Q -tAc "select lp, t_xmin, pg_xact_status(t_xmin::text::xid8) as the_commit_log, t_infomask & 256 as xmin_committed, t_infomask & 512 as xmin_invalid from heap_page_items(get_raw_page('s', 0)) order by lp"
1|757|committed|256|0
2|758|committed|256|0
3|759|committed|256|0
4|760|aborted|0|512
5|761|committed|256|0
```

That last point is worth keeping. A loop that writes a row, rolls back to a savepoint when it fails, and tries again, consumes one id per attempt and one more per retry, and the aborted ones leave their rows behind until a vacuum runs.

## The parent map

A reader that finds 760 in a row and asks the commit log gets aborted, which is all it needs. But some questions need more than that: when the server is deciding whether an id belongs to a transaction that is still running, it has to know whether 757 is its own transaction or a child of one, and the answer is not in the commit log. It is in a second directory of fixed size files called `pg_subtrans`, which stores one four byte parent id per transaction id and nothing else.

The arithmetic is the same shape as the commit log's, with four bytes a transaction rather than two bits.

```console runnable
$ $Q -tAc "select 8192 / 4 as entries_a_page, 32 as pages_a_segment, 32 * 8192 / 4 as entries_a_segment, pg_size_pretty((32 * 8192)::bigint) as a_full_segment"
2048|32|65536|256 kB
```

One page holds 2048 entries and a segment of 32 pages holds 65536, so a file is 256 kB when full. The directory has one file in it already.

```console runnable
$ ls -l pgd/pg_subtrans
total 8
-rw------- 1 learner learner 8192 Nov  2 16:10 0000
```

Reading it needs a checkpoint first, because this structure lives in a cache in shared memory exactly like the commit log and reaches the file when a checkpoint writes it out. Here are the eight entries from 754 onwards.

```console runnable
$ $Q -q -c "checkpoint" && od -An -tu4 -j 3016 -N 32 pgd/pg_subtrans/0000
          0          0          0        756
        757          0        759        759
```

The byte offset of an entry is its transaction id times four, so the eight words are the entries for 754 to 761.

```console runnable
$ $Q -tAc "select 754 * 4 as the_byte_of_754, 755 * 4 as the_byte_of_755, 756 * 4 as the_byte_of_756, 758 * 4 as the_byte_of_758"
3016|3020|3024|3032
```

Read them against the ids from the page and the structure appears. Entry 757 holds 756, which says that the subtransaction that wrote our first row was a child of 756. Entry 758 holds 757, not 756, which is the finding worth stopping at: the parent of the second savepoint is the first savepoint, not the top level transaction. Entry 759 is zero because 759 was a top level transaction and has no parent. Entries 760 and 761 both hold 759, because both of those subtransactions were children of that transaction directly.

So `pg_subtrans` is a chain rather than a flat map, and walking it from a subtransaction id gives you the nesting as it was, one level per read, ending at a zero.

## Nesting is a chain

Three savepoints opened inside one another make the chain long enough to see.

```console runnable
$ $Q -tA -c "begin" -c "select pg_current_xact_id() as the_top_level_id" -c "savepoint a" -c "insert into s values (6, 'level one')" -c "savepoint b" -c "insert into s values (7, 'level two')" -c "savepoint d" -c "insert into s values (8, 'level three')" -c "commit"
BEGIN
762
SAVEPOINT
INSERT 0 1
SAVEPOINT
INSERT 0 1
SAVEPOINT
INSERT 0 1
COMMIT
```

Three rows and three consecutive ids, with the top level transaction being 762.

```console runnable
$ $Q -q -c "checkpoint" && $Q -tAc "select lp, t_xmin from heap_page_items(get_raw_page('s', 0)) where lp > 5 order by lp"
6|763
7|764
8|765
```

Part of the page that nothing has reached yet is zeros, which is what an unassigned entry looks like.

```console runnable
$ od -An -tu4 -j 3240 -N 32 pgd/pg_subtrans/0000
          0          0          0          0
*
```

And the part that matters, the four entries from 762.

```console runnable
$ od -An -tu4 -j 3048 -N 32 pgd/pg_subtrans/0000
          0        762        763        764
          0          0          0          0
```

Entry 762 is zero because it is the top level one, 763 points at 762, 764 points at 763, and 765 points at 764. That is the chain: three levels of nesting as three links, which is how the server walks from a subtransaction up to the transaction it belongs to.

```console runnable
$ $Q -tAc "select 762 * 4 as the_byte_of_762, 763 * 4 as the_byte_of_763, 764 * 4 as the_byte_of_764, 765 * 4 as the_byte_of_765"
3048|3052|3056|3060
```

## Not crash safe

The commit log has to survive a crash, because the only record that a transaction committed is in it. This structure does not, and the server throws it away deliberately. Here are the same four entries with the server stopped cleanly, which writes the cache out on the way down.

```console runnable
$ pg_ctl -D pgd -m fast stop > /dev/null 2>&1 && od -An -tu4 -j 3048 -N 32 pgd/pg_subtrans/0000
          0        762        763        764
          0          0          0          0
```

Still there. Now start the server again and ask for a checkpoint, which writes out whatever the cache holds now.

```console runnable
$ pg_ctl -D pgd -l lab.log start > /dev/null 2>&1 && for I in 1 2 3 4 5; do pg_isready -h $W -p 5511 -q && break; sleep 1; done; $Q -q -c "checkpoint" && od -An -tu4 -j 3048 -N 32 pgd/pg_subtrans/0000
          0          0          0          0
*
```

Zeros. Nothing read the file and nothing deleted it: at startup the server zeroes the page the counter is currently on, because every transaction that was in flight before a restart has been aborted, as the [[durability-and-recovery]] module's recovery does, and nobody will ever need to know who the parent of one of their subtransactions was. The rows are all still there with their ids, and whether they are visible is decided by the commit log rather than by this file.

## From the outside, while it runs

A subtransaction that is still open shows up in three places from another session, and in one place it does not show up at all. Here is one held open: a transaction that opened a savepoint and inserted a row.

```console runnable
$ (psql -w -X -h $W -p 5511 -d postgres -c "begin" -c "savepoint a" -c "insert into s values (9, 'held open')" -c "select pg_sleep(60)" > /dev/null 2>&1 &) ; for I in 1 2 3 4 5 6 7 8 9 10; do [ "$($Q -tAc "select count(*) from pg_stat_activity where backend_xid is not null and pid <> pg_backend_pid()")" = "1" ] && break; sleep 1; done; $Q -tAc "select backend_xid as what_the_activity_view_reports, backend_xmin, state from pg_stat_activity where backend_xid is not null and pid <> pg_backend_pid()"
766|766|active
```

The activity view reports the top level id as `backend_xid`, and only that one. The snapshot machinery of the [[isolation-levels]] module is the same: a snapshot's running list holds top level ids, with subtransaction ids kept separately.

The row on the page carries the subtransaction's own id, and the commit log says in progress, which is the honest answer because the id has not been settled either way.

```console runnable
$ $Q -tAc "select lp, t_xmin as the_subtransaction_id, pg_xact_status(t_xmin::text::xid8) as the_commit_log from heap_page_items(get_raw_page('s', 0)) where lp > 8 order by lp"
9|767|in progress
```

The lock table is where both of them appear. Every transaction holds an exclusive lock on its own id so that anybody who needs to wait for it has something to wait on, and a subtransaction is a transaction in that respect too.

```console runnable
$ $Q -tAc "select locktype, transactionid, mode, granted from pg_locks where locktype = 'transactionid' order by transactionid::text::bigint"
transactionid|766|ExclusiveLock|t
transactionid|767|ExclusiveLock|t
```

And the count of them for one backend is readable with a function that exists for exactly this purpose, reporting how many subtransaction ids that backend is holding and whether it has more than it can keep.

```console runnable
$ $Q -tAc "select s.subxact_count, s.subxact_overflowed from pg_stat_get_backend_idset() as b, pg_stat_get_backend_subxact(b) as s where pg_stat_get_backend_pid(b) <> pg_backend_pid() and s.subxact_count > 0"
1|f
```

One, not overflowed. Terminating the session settles the question: the subtransaction never committed, so the commit log says aborted and the row is dead.

```console runnable
$ $Q -tAc "select count(pg_terminate_backend(pid)) as sessions_ended from pg_stat_activity where pid <> pg_backend_pid() and backend_xid is not null" && for I in 1 2 3 4 5 6 7 8 9 10; do [ "$($Q -tAc "select count(*) from pg_stat_activity where backend_xid is not null and pid <> pg_backend_pid()")" = "0" ] && break; sleep 1; done; $Q -tAc "select lp, t_xmin, pg_xact_status(t_xmin::text::xid8) as the_commit_log from heap_page_items(get_raw_page('s', 0)) where lp > 8 order by lp"
1
9|767|aborted
```

## The cache of 64

The second number in that cache reading is the one that matters. Every backend keeps its subtransaction ids in a fixed size array in shared memory so that other backends can check an id without reading anything from disk, and the array holds 64. Here is a transaction with seventy savepoints, each writing a row, built as a file of statements.

```console runnable
$ $Q -tAc "select string_agg('savepoint p' || i || '; insert into s values (100 + ' || i || ');', ' ') from generate_series(1, 70) as i" > many.sql && head -c 94 many.sql && echo ""
savepoint p1; insert into s values (100 + 1); savepoint p2; insert into s values (100 + 2); sa
```

Seventy savepoints, and the cache reports 64 and says it has overflowed.

```console runnable
$ (( echo "begin;"; cat many.sql; echo "select pg_sleep(60);" ) | psql -w -X -h $W -p 5511 -d postgres -tA > many.out 2>&1 &) ; for I in 1 2 3 4 5 6 7 8 9 10; do [ "$($Q -tAc "select count(*) from pg_stat_activity where backend_xid is not null and pid <> pg_backend_pid()")" = "1" ] && break; sleep 1; done; sleep 4; $Q -tAc "select s.subxact_count as the_cache_holds, s.subxact_overflowed as has_it_overflowed from pg_stat_get_backend_idset() as b, pg_stat_get_backend_subxact(b) as s where pg_stat_get_backend_pid(b) <> pg_backend_pid() and s.subxact_count > 0"
64|t
```

The locks tell the truth about how many there really are, at one for the top level transaction and seventy for the savepoints.

```console runnable
$ $Q -tAc "select count(*) as transactionid_locks, (select backend_xid from pg_stat_activity where backend_xid is not null and pid <> pg_backend_pid()) as the_top_level_id from pg_locks where locktype = 'transactionid'"
71|768
```

What the overflow costs is not this backend. It costs every other backend that has to decide whether some id belongs to this one: with the array complete, the check is a scan of shared memory, and once it has overflowed, the check has to read `pg_subtrans` to find the parent, which is a page read and a lock. That is why a long transaction with thousands of savepoints, or a plpgsql loop with an exception handler in it, shows up as time spent on a lightweight lock in sessions that have nothing to do with it.

Seventy savepoints and the transaction they belong to also cost seventy one ids, which is the other half of the price.

```console runnable
$ $Q -tAc "select count(pg_terminate_backend(pid)) as sessions_ended from pg_stat_activity where pid <> pg_backend_pid() and backend_xid is not null" && for I in 1 2 3 4 5 6 7 8 9 10; do [ "$($Q -tAc "select count(*) from pg_stat_activity where backend_xid is not null and pid <> pg_backend_pid()")" = "0" ] && break; sleep 1; done; $Q -tAc "select pg_snapshot_xmax(pg_current_snapshot()) as the_next_id, (select count(*) from s) as rows_now"
1
839|7
```

## The settings and the cache

There is one setting, sized in blocks like the commit log cache the previous lesson read, and the [[configuration]] module's rule about it applies here too: it is attached at startup, so changing it needs a restart.

```console runnable
$ $Q -tAc "select name, setting, unit from pg_settings where name like '%subtrans%'"
subtransaction_buffers|32|8kB
```

The statistics view has a row for it, with the pages it has zeroed and written and whether anything is reading it, beside the commit log's row for comparison.

```console runnable
$ $Q -q -c "checkpoint" && $Q -tAc "select name, blks_zeroed, blks_read, blks_written, blks_hit > 0 as the_cache_is_being_read from pg_stat_slru where name in ('subtransaction', 'transaction') order by name"
subtransaction|6|0|5|t
transaction|2|3|7|t
```

## What the log records

A savepoint writes nothing to the write ahead log. A subtransaction that commits writes nothing either, because its commit is not a fact anybody outside the transaction may act on. What happens instead is that the top level commit record names its children.

```console runnable
$ L=$($Q -tAc "select pg_current_wal_lsn()") && $Q -tA -c "begin" -c "savepoint a" -c "insert into s values (10, 'one record')" -c "savepoint b" -c "insert into s values (11, 'another')" -c "commit" -c "select resource_manager, record_type, record_length, regexp_replace(description, '[0-9]{4}-[0-9.: +-]+', 'TIME') as description from pg_get_wal_records_info('$L', pg_current_wal_lsn()) where resource_manager = 'Transaction'"
BEGIN
SAVEPOINT
INSERT 0 1
SAVEPOINT
INSERT 0 1
COMMIT
Transaction|COMMIT|50|TIME; subxacts: 840 841
```

Fifty bytes rather than thirty four, and the difference is the list of two subtransaction ids. That single record is what makes all three of them committed at once, which is why there is no state in between: either the top level transaction's commit record is in the log, in which case every subtransaction it names committed, or it is not, in which case none of them did.

A subtransaction that is abandoned is different, because that is a fact other transactions can act on straight away.

```console runnable
$ L=$($Q -tAc "select pg_current_wal_lsn()") && $Q -tA -c "begin" -c "savepoint a" -c "insert into s values (12, 'doomed')" -c "rollback to savepoint a" -c "commit" -c "select resource_manager, record_type, record_length, regexp_replace(description, '[0-9]{4}-[0-9.: +-]+', 'TIME') as description from pg_get_wal_records_info('$L', pg_current_wal_lsn()) where resource_manager = 'Transaction'"
BEGIN
SAVEPOINT
INSERT 0 1
ROLLBACK
COMMIT
Transaction|ABORT|34|TIME
Transaction|COMMIT|34|TIME
```

An abort record of thirty four bytes, written when we rolled back to the savepoint, and then the top level commit. A rollback to a savepoint is therefore a real abort of a real transaction, logged like any other, and the commit log gets the two bits that say so.

## Exception blocks are subtransactions

The feature that makes this lesson practical rather than internal is that every `BEGIN ... EXCEPTION ... END` block in plpgsql is a savepoint. Here is a function that tries four inserts into a table with a unique key, catching the ones that collide, with the counter read before it is called.

```console runnable
$ $Q -q -c "create table u (id int primary key)" -c "insert into u values (1), (2)" && $Q -q -c "create or replace function one_at_a_time() returns text language plpgsql as \$q\$ declare ok int := 0; bad int := 0; begin for i in 1..4 loop begin insert into u values (i); ok := ok + 1; exception when unique_violation then bad := bad + 1; end; end loop; return ok || ' inserted and ' || bad || ' caught'; end \$q\$" && $Q -tAc "select pg_snapshot_xmax(pg_current_snapshot()) as before_the_call"
847
```

Now the call.

```console runnable
$ $Q -tAc "select one_at_a_time() as what_it_did" && $Q -tAc "select pg_snapshot_xmax(pg_current_snapshot()) as after_the_call, (select count(*) from u) as rows_in_the_table"
2 inserted and 2 caught
852|4
```

Two inserted and two caught, and the counter moved by five for one function call: one for the statement's own transaction and one for each of the four iterations.

The page is where the cost shows. Each of the two inserts that violated the unique key still wrote its row before the error was raised, and each of those rows is on the page with an aborted id and the invalid bit set.

```console runnable
$ $Q -tAc "select lp, t_xmin, pg_xact_status(t_xmin::text::xid8) as the_commit_log, t_infomask & 512 as xmin_invalid from heap_page_items(get_raw_page('u', 0)) order by lp"
1|845|committed|0
2|845|committed|0
3|848|aborted|512
4|849|aborted|512
5|850|committed|0
6|851|committed|0
```

So a loop with an exception handler is a subtransaction per iteration, which means a transaction id per iteration, a dead row per failed attempt, and the same cache overflow the seventy savepoints caused if the loop is long enough. For a loop over a million rows that is a million ids out of the two billion the counter has before the [[mvcc-and-vacuum]] module's wraparound work becomes urgent, and it is the reason the advice about catching exceptions row by row in a big loop is to find a way not to.

## An error with and without a savepoint

The behaviour all of this exists to support is worth seeing plainly. Without a savepoint, one error ends the useful life of the transaction.

```console runnable
$ $Q -tA -c "begin" -c "select pg_current_xact_id() as the_top_level_id" -c "select 1 / 0" -c "select 'can I still read' as question" -c "commit"
BEGIN
852
ERROR:  division by zero
ERROR:  current transaction is aborted, commands ignored until end of transaction block
ROLLBACK
```

The second error is the server telling you that it will not run anything else until you end the transaction block. With a savepoint, the same error is recoverable.

```console runnable
$ $Q -tA -c "begin" -c "savepoint a" -c "select 1 / 0" -c "rollback to savepoint a" -c "select 'and now' as question" -c "commit"
BEGIN
SAVEPOINT
ERROR:  division by zero
ROLLBACK
and now
COMMIT
```

The savepoint was still intact after the error, rolling back to it put the transaction back into a working state, and the statement after it ran. That is the whole of what savepoints are for, and everything earlier in this lesson is what it costs.

There is also a client side version of it, which is worth knowing because it is doing this behind your back. With `ON_ERROR_ROLLBACK` on, psql issues a savepoint before every statement and rolls back to it if the statement fails.

```console runnable
$ $Q -tA -v ON_ERROR_ROLLBACK=on -c "begin" -c "select pg_current_xact_id() as the_top_level_id" -c "select 1 / 0" -c "insert into s values (13, 'after an error')" -c "commit" ; $Q -tAc "select count(*) as rows_now from s"
BEGIN
853
ERROR:  division by zero
INSERT 0 1
COMMIT
10
```

The insert after the error worked, and the transaction committed. The convenience is real and the price is one subtransaction per statement, which is fine for a session at a terminal and is not something to turn on in a program that runs long transactions.

## MySQL

Savepoints there are standard SQL and behave the same way from the outside, and the mechanism underneath is the one the earlier modules found: old versions live in the undo log, so a savepoint is a position in that log rather than a nested transaction with an identity.

```console runnable
$ mysql learner -e "drop table if exists sb_m" > /dev/null 2>&1 ; mysql learner -e "create table sb_m (id int) engine = innodb" > /dev/null 2>&1 ; mysql learner -N -e "select concat('the engine is ', @@default_storage_engine, ' and the level is ', @@transaction_isolation)"
the engine is InnoDB and the level is REPEATABLE-READ
```

One, a savepoint, two, roll back to the savepoint, three, commit, and the table holds the first and the third.

```console runnable
$ mysql learner -N -e "start transaction; insert into sb_m values (1); savepoint a; insert into sb_m values (2); rollback to savepoint a; insert into sb_m values (3); commit; select concat('the table holds ', group_concat(id)) from sb_m"
the table holds 1,3
```

Releasing a savepoint there really removes it, and rolling back to a released savepoint is an error rather than a silent success.

```console runnable
$ mysql learner -N -e "start transaction; savepoint a; release savepoint a; rollback to savepoint a" 2>&1 | head -1
ERROR 1305 (42000) at line 1: SAVEPOINT a does not exist
```

The bigger difference is the one this lesson started from. An error in a statement does not abort the transaction there: the statement is rolled back on its own and the transaction carries on, which is the behaviour you would get here by wrapping every statement in a savepoint.

```console runnable
$ printf '%s\n' "start transaction;" "insert into sb_m values (4);" "insert into sb_m values (1/0);" "select 'the transaction is still open' as q;" "insert into sb_m values (5);" "commit;" "select concat('and it holds ', group_concat(id)) from sb_m;" > m.sql && mysql learner --force -N < m.sql 2>&1 | head -4
ERROR 1365 (22012) at line 3: Division by 0
the transaction is still open
and it holds 1,3,4,5
```

The transaction stayed open after the division by zero, the insert after it worked, and the commit kept everything except the failed statement. Nothing in the catalogue is named after a savepoint, there is no id to read and no parent map, because a savepoint there is a mark in a log of undo records rather than a transaction of its own.

```console runnable
$ mysql learner -N -e "select concat('tables named after a savepoint ', count(*)) from information_schema.tables where table_name like '%savepoint%'" ; mysql learner -N -e "select concat('rows left ', count(*)) from sb_m" ; mysql learner -e "drop table sb_m" ; mysql learner -N -e "select concat('tables of mine left ', count(*)) from information_schema.tables where table_schema = 'learner'"
tables named after a savepoint 0
rows left 4
tables of mine left 0
```

## SQLite

One file and one writer again, and savepoints that look like the standard ones with one extra property: a savepoint outside a transaction starts one.

```console runnable
$ rm -f sv.db && stdbuf -oL sqlite3 sv.db "create table r (id int)" "insert into r values (1)" "begin" "savepoint a" "insert into r values (2)" "rollback to a" "insert into r values (3)" "release a" "commit" "select 'the table holds ' || group_concat(id) from r"
the table holds 1,3
```

The same shape as the other two engines and the same result.

```console runnable
$ stdbuf -oL sqlite3 sv.db "savepoint outside" "insert into r values (4)" "select 'inside a bare savepoint' as where_am_i" "rollback to outside" "release outside" "select 'and it still holds ' || group_concat(id) from r"
inside a bare savepoint
and it still holds 1,3
```

That is the extra property. `savepoint outside` with no `begin` before it opened a transaction, the insert happened inside it, and rolling back to the savepoint undid it, which is how a library with no explicit transaction gets atomic work out of a sequence of statements.

```console runnable
$ stdbuf -oL sqlite3 sv.db "savepoint zz" "insert into r values (5)" "release zz" "select 'after the release it holds ' || group_concat(id) from r" "rollback to zz" 2>&1 | head -3
after the release it holds 1,3,5
Error: stepping, no such savepoint: zz
```

Releasing a savepoint commits the work it protected into the enclosing transaction, or to the file when there is no enclosing one, and then the name is gone, so rolling back to it is an error. There are no ids anywhere in any of this: with one writer there is nothing to tell apart.

```console runnable
$ stdbuf -oL sqlite3 sv.db "pragma integrity_check" "select count(*) as rows_at_the_end from r" && rm -f sv.db
ok
3
```

## The three engines

```console runnable
$ $Q -tAc "select e as engine, w as what_a_savepoint_is, i as does_it_get_an_id from (values ('postgres', 'a subtransaction with an id of its own', 'yes, one per savepoint that writes'), ('mysql', 'a position in the undo log', 'no, the row keeps the transaction id'), ('sqlite', 'a named point in the journal', 'no ids anywhere')) as t(e, w, i)"
postgres|a subtransaction with an id of its own|yes, one per savepoint that writes
mysql|a position in the undo log|no, the row keeps the transaction id
sqlite|a named point in the journal|no ids anywhere
```

## Clearing up

The cluster stops, the folder goes, the table in the other engine is already gone, and the nine processes of the course cluster are the only thing left running.

```console runnable
$ cd /home/learner/lab/sb && pg_ctl -D pgd -m fast stop > /dev/null 2>&1 ; cd /home/learner/lab && rm -rf sb && ls -1 /home/learner/lab | wc -l && pgrep -c postgres
1
9
[exit 0]
```

```quiz
id: q-sb-what-costs-an-id
question: "Which of these gets a transaction id of its own?"
options:
  - text: "A savepoint that writes a row"
    correct: true
    explain: "The savepoint itself costs nothing. The write is what assigns an id, exactly as it is for a top level transaction."
  - text: "Every savepoint, as soon as it is opened"
    why: "The counter moved by exactly one for a transaction that opened a savepoint and wrote nothing inside it."
  - text: "Only the top level transaction, with savepoints sharing its id"
    why: "The rows written inside two savepoints carried 757 and 758 while the transaction was 756."
  - text: "Nothing, because savepoints are a client side feature"
    why: "They are server side and visible in the ids, the locks and the parent map on disk."
```

```quiz
id: q-sb-function-reports
question: "What does pg_current_xact_id() return inside a savepoint?"
options:
  - text: "The top level transaction's id, always"
    correct: true
    explain: "It reported 756 after a savepoint had already written a row carrying 757. No function shows a subtransaction id directly."
  - text: "The subtransaction's id"
    why: "The reading shows otherwise, and the subtransaction ids only appeared in the rows."
  - text: "Null until the subtransaction writes"
    why: "That is what the if_assigned form does for a transaction with no id at all, and even then it returned the top level id here."
  - text: "The parent id from pg_subtrans"
    why: "Nothing in SQL reads pg_subtrans. The file had to be read with od."
```

```quiz
id: q-sb-rollback-to
question: "What happens to the savepoint when you roll back to it?"
options:
  - text: "It is re-established, so the next write runs in a new subtransaction with a new id"
    correct: true
    explain: "The row written after the rollback carried 761 while the abandoned one carried 760, both children of 759."
  - text: "It is removed, and the next write belongs to the top level transaction"
    why: "The page shows a fifth id that is neither the top level one nor the aborted one."
  - text: "Nothing is written at all, so no id is used"
    why: "The abandoned row is still on the page with an aborted id, and the log has an abort record for it."
  - text: "The whole transaction is aborted"
    why: "The transaction committed afterwards and four of its five rows are visible."
```

```quiz
id: q-sb-subtrans
question: "What does pg_subtrans store?"
options:
  - text: "Four bytes per transaction id holding the id of its parent, or zero for a top level transaction"
    correct: true
    explain: "The entries read 756 for 757, 757 for 758, zero for 759, and 759 for both of its children."
  - text: "Two bits per transaction saying whether it committed"
    why: "That is the commit log, which is a different directory with different arithmetic."
  - text: "The savepoint names, so that rollback to a name can find its target"
    why: "The names live in the backend's memory. The file holds nothing but parent ids."
  - text: "One entry per savepoint in the order they were opened"
    why: "It is indexed by transaction id, which is why an entry's byte offset is its id times four."
```

```quiz
id: q-sb-nesting
question: "A savepoint is opened inside another savepoint and both write. What does the inner one's pg_subtrans entry hold?"
options:
  - text: "The id of the outer savepoint, so the parents form a chain up to the top level transaction"
    correct: true
    explain: "Entry 765 held 764, 764 held 763, and 763 held 762, which was the top level transaction and held zero."
  - text: "The id of the top level transaction, because that is the only parent that matters"
    why: "The reading shows one link per level, not a flat map."
  - text: "Zero, because only top level transactions get entries"
    why: "Zero is what a top level transaction's own entry holds."
  - text: "The id of the savepoint that was rolled back most recently"
    why: "Nothing in this structure is about rollbacks. It records who opened whom."
```

```quiz
id: q-sb-not-crash-safe
question: "Why are the entries gone after a restart?"
options:
  - text: "The server zeroes the active page at startup, because every transaction in flight before a restart is aborted and nobody needs their parents"
    correct: true
    explain: "The entries were still in the file after a clean stop and were zeros after the next checkpoint following the restart."
  - text: "The file is deleted at startup and recreated empty"
    why: "The file was there with the same size throughout. What changed was the contents of the page the counter is on."
  - text: "A checkpoint truncated it because the transactions had committed"
    why: "A checkpoint writes the cache out. The zeros came from startup putting zeros in the cache."
  - text: "The rows lost their ids, so the parents were no longer needed"
    why: "The rows kept their ids and stayed visible, decided by the commit log."
```

```quiz
id: q-sb-cache
question: "A transaction opens seventy savepoints that each write. What does the backend's subtransaction cache report?"
options:
  - text: "64 and overflowed, while the lock table shows all seventy one ids"
    correct: true
    explain: "The array in shared memory holds 64, and once it overflows other backends have to read pg_subtrans to resolve an id."
  - text: "70 and not overflowed, because the array grows as needed"
    why: "It is a fixed size array in shared memory, which is why there is an overflowed flag at all."
  - text: "1 and overflowed, because only the current savepoint is cached"
    why: "A transaction with one open savepoint reported exactly 1 and not overflowed."
  - text: "0, because the cache only holds ids of transactions that have committed"
    why: "It holds the ids a backend is currently running, which is what other backends need to check."
```

```quiz
id: q-sb-wal
question: "What does the log record for a transaction with two subtransactions that commits?"
options:
  - text: "One commit record naming both subtransaction ids"
    correct: true
    explain: "Fifty bytes rather than thirty four, with the two ids in the description, which is what makes all three committed at once."
  - text: "Three commit records, one per transaction"
    why: "A subtransaction's commit is not a fact anybody outside the transaction may act on, so it is not logged."
  - text: "One record per savepoint statement, then one commit"
    why: "A savepoint writes nothing to the log at all."
  - text: "Nothing, because subtransactions are recorded only in pg_subtrans"
    why: "The commit record is the durable fact. pg_subtrans is not even crash safe."
```

```quiz
id: q-sb-exception
question: "A plpgsql loop over a million rows has an exception handler inside it. What does that cost?"
options:
  - text: "A transaction id per iteration, and a dead row for every attempt that failed"
    correct: true
    explain: "The four iteration function moved the counter by five and left two dead rows from the two inserts that raised a unique violation."
  - text: "Nothing, because the handler only runs when there is an error"
    why: "The block is a savepoint whether or not it catches anything, and the counter moved for every iteration."
  - text: "One id for the whole loop, because it is one statement"
    why: "The statement is one transaction and every iteration is a subtransaction of it."
  - text: "One id per failed iteration only"
    why: "All four iterations consumed an id. Two of them committed and two aborted."
```

## What to remember

A savepoint opens a subtransaction, and so does every `BEGIN ... EXCEPTION` block in plpgsql.

A subtransaction costs an id only when it writes, and the id it gets is the one stamped on the rows it wrote.

`pg_current_xact_id()` always reports the top level id, and no function in the server will show you a subtransaction id directly. The rows, the lock table and the log records are where they appear.

Rolling back to a savepoint aborts that subtransaction, leaves its rows on the page for a vacuum, and re-establishes the savepoint so the next write gets another new id.

`pg_subtrans` holds four bytes per transaction id, being the id of its parent or zero for a top level one, and the entry for an id sits at its id times four. Nesting is a chain of those links.

That file is not crash safe and the server zeroes the active page at startup, because every transaction in flight before a restart is aborted anyway.

A backend caches 64 subtransaction ids in shared memory, and past that it sets an overflowed flag and every other backend has to read `pg_subtrans` to resolve an id.

One commit record names every subtransaction of the transaction that wrote it, which is why they all become committed at the same instant. A rollback to a savepoint writes a real abort record.

An error without a savepoint ends the transaction's useful life, which is the whole reason savepoints exist, and in MySQL every statement gets that protection by default.

## Practical tasks
```task
id: p-sb-ids-and-parents
title: "The ids a savepoint uses and the parent map on disk"
folder: /home/learner/lab/sb-t1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/sb-t1
  cd /home/learner/lab/sb-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f ids.txt page.txt parent.txt restart.txt initdb.log lab.log
goal: |
  1. Make a cluster of your own on port 5512 with autovacuum off and pageinspect and a table, then write ids.txt with the port and the next id and the rows so far, a transaction that takes an id and opens a savepoint that writes nothing with the id it reports inside the savepoint and the id it says is assigned, how many ids that transaction used, then a transaction with two savepoints that each insert a row with the id it reports in the middle, every row with the id in it and its command id and its tuple id, the next id with how many distinct ids two rows carry and the gap between them, and every line pointer with what the commit log says and its committed hint bit.
  2. Write page.txt with one transaction that writes a row itself, opens a savepoint, writes another, rolls back to the savepoint and writes a third before committing, then the rows you can see with the line pointers on the page, every line pointer with its id and the commit log answer and both hint bits, and the counts of line pointers from ids that committed and from the one that was rolled back beside what a select returns.
  3. Write parent.txt with the arithmetic of the parent map as entries a page and pages a segment and entries a segment and the size of a full segment, the file in pg_subtrans with its size, then a checkpoint and the eight entries around the first id in your rows read with od, the first and last id in your rows with the byte each entry sits at, then three savepoints opened inside one another that each write a row, the line pointers they left with their ids, the four entries from the top level id read with od, and the four ids of that transaction named level by level.
  4. Write restart.txt with the rows and the line pointers, the four entries after a clean stop, the same four entries after a restart and a checkpoint, the rows that are still there with the line pointers, and every line pointer with its id and what the commit log says.
hints:
  - 'initdb -D pgd -U learner --auth=trust -E UTF8 and then append the port and the socket directory and autovacuum off to pgd/postgresql.conf'
  - 'the entry for a transaction id sits at four times that id, so read it with od -An -tu4 -j <offset> -N 32 on pgd/pg_subtrans/0000'
  - 'the parent map lives in a cache in shared memory, so run a checkpoint before expecting the file to hold anything'
  - 'pg_current_xact_id always reports the top level id, so look for the subtransaction ids in the xmin of the rows'
solution: |
  cd /home/learner/lab/sb-t1
  W=/home/learner/lab/sb-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5512" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5512 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5512 -d postgres"
  $Q -q -c "create extension pageinspect" -c "create table s (id int, note text) with (autovacuum_enabled = false, fillfactor = 100)"
  $Q -tAc "select current_setting('port') as the_port, pg_snapshot_xmax(pg_current_snapshot()) as the_next_id, (select count(*) from s) as rows_so_far" > ids.txt
  X=$($Q -tAc "select pg_snapshot_xmax(pg_current_snapshot())::text::bigint")
  $Q -tA -c "begin" -c "select pg_current_xact_id() as the_top_level_id" -c "savepoint a" -c "select pg_current_xact_id() as inside_the_savepoint" -c "select pg_current_xact_id_if_assigned() as what_is_assigned" -c "commit" >> ids.txt
  $Q -tAc "select pg_snapshot_xmax(pg_current_snapshot())::text::bigint - $X as ids_a_savepoint_that_wrote_nothing_used" >> ids.txt
  $Q -tA -c "begin" -c "select pg_current_xact_id() as the_top_level_id" -c "savepoint a" -c "insert into s values (1, 'written in a')" -c "select pg_current_xact_id() as still_the_top_level_id" -c "savepoint b" -c "insert into s values (2, 'written in b')" -c "commit" >> ids.txt
  $Q -tAc "select id, note, xmin::text::bigint as the_id_in_the_row, cmin, ctid from s order by id" >> ids.txt
  $Q -tAc "select pg_snapshot_xmax(pg_current_snapshot()) as the_next_id, (select count(distinct xmin::text) from s) as distinct_ids_in_two_rows, (select max(xmin::text::bigint) - min(xmin::text::bigint) from s) as the_gap_between_them" >> ids.txt
  $Q -tAc "select lp, t_xmin, pg_xact_status(t_xmin::text::xid8) as the_commit_log, t_infomask & 256 as xmin_committed from heap_page_items(get_raw_page('s', 0)) order by lp" >> ids.txt
  $Q -tA -c "begin" -c "select pg_current_xact_id() as the_top_level_id" -c "insert into s values (3, 'the transaction itself')" -c "savepoint c" -c "insert into s values (4, 'doomed')" -c "rollback to savepoint c" -c "insert into s values (5, 'after the rollback')" -c "commit" > page.txt
  $Q -tAc "select count(*) as rows_i_can_see, (select count(*) from heap_page_items(get_raw_page('s', 0))) as line_pointers from s" >> page.txt
  $Q -tAc "select lp, t_xmin, pg_xact_status(t_xmin::text::xid8) as the_commit_log, t_infomask & 256 as xmin_committed, t_infomask & 512 as xmin_invalid from heap_page_items(get_raw_page('s', 0)) order by lp" >> page.txt
  $Q -tAc "select count(*) filter (where pg_xact_status(t_xmin::text::xid8) = 'committed') as from_ids_that_committed, count(*) filter (where pg_xact_status(t_xmin::text::xid8) = 'aborted') as from_the_one_rolled_back, (select count(*) from s) as what_a_select_returns from heap_page_items(get_raw_page('s', 0))" >> page.txt
  $Q -tAc "select 8192 / 4 as entries_a_page, 32 as pages_a_segment, 8192 / 4 * 32 as entries_a_segment, pg_size_pretty((8192 * 32)::bigint) as a_full_segment" > parent.txt
  stat -c '%n is %s bytes' pgd/pg_subtrans/0000 >> parent.txt
  $Q -q -c "checkpoint"
  J=$($Q -tAc "select (min(xmin::text::bigint) - 3) * 4 from s")
  od -An -tu4 -j $J -N 32 pgd/pg_subtrans/0000 >> parent.txt
  $Q -tAc "select min(xmin::text::bigint) as the_first_id_in_a_row, min(xmin::text::bigint) * 4 as the_byte_its_entry_is_at, max(xmin::text::bigint) as the_last_id_in_a_row, max(xmin::text::bigint) * 4 as the_byte_that_one_is_at from s" >> parent.txt
  $Q -tA -c "begin" -c "select pg_current_xact_id() as the_top_level_id" -c "savepoint one" -c "insert into s values (6, 'level one')" -c "savepoint two" -c "insert into s values (7, 'level two')" -c "savepoint three" -c "insert into s values (8, 'level three')" -c "commit" >> parent.txt
  $Q -q -c "checkpoint"
  $Q -tAc "select lp, t_xmin from heap_page_items(get_raw_page('s', 0)) where lp > 5 order by lp" >> parent.txt
  K=$($Q -tAc "select (max(xmin::text::bigint) - 3) * 4 from s")
  od -An -tu4 -j $K -N 16 pgd/pg_subtrans/0000 >> parent.txt
  $Q -tAc "select max(xmin::text::bigint) - 3 as the_top_level_id, max(xmin::text::bigint) - 2 as level_one, max(xmin::text::bigint) - 1 as level_two, max(xmin::text::bigint) as level_three from s" >> parent.txt
  $Q -tAc "select count(*) as rows_i_can_see, (select count(*) from heap_page_items(get_raw_page('s', 0))) as line_pointers from s" > restart.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  od -An -tu4 -j $K -N 16 pgd/pg_subtrans/0000 >> restart.txt
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5512 -q && break; sleep 1; done
  $Q -q -c "checkpoint"
  od -An -tu4 -j $K -N 16 pgd/pg_subtrans/0000 >> restart.txt
  $Q -tAc "select count(*) as the_rows_are_still_here, (select count(*) from heap_page_items(get_raw_page('s', 0))) as line_pointers from s" >> restart.txt
  $Q -tAc "select lp, t_xmin, pg_xact_status(t_xmin::text::xid8) as the_commit_log from heap_page_items(get_raw_page('s', 0)) order by lp" >> restart.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "ids.txt has the ids a savepoint uses"
    run: cd /home/learner/lab/sb-t1 && test -s ids.txt && cat ids.txt
    expect: |
      5512|754|0
      BEGIN
      754
      SAVEPOINT
      754
      754
      COMMIT
      1
      BEGIN
      755
      SAVEPOINT
      INSERT 0 1
      755
      SAVEPOINT
      INSERT 0 1
      COMMIT
      1|written in a|756|0|(0,1)
      2|written in b|757|1|(0,2)
      758|2|1
      1|756|committed|256
      2|757|committed|256
  - name: "page.txt has the row the rollback abandoned"
    run: cd /home/learner/lab/sb-t1 && test -s page.txt && cat page.txt
    expect: |
      BEGIN
      758
      INSERT 0 1
      SAVEPOINT
      INSERT 0 1
      ROLLBACK
      INSERT 0 1
      COMMIT
      4|5
      1|756|committed|256|0
      2|757|committed|256|0
      3|758|committed|256|0
      4|759|aborted|0|512
      5|760|committed|256|0
      4|1|4
  - name: "parent.txt has the chain of parents read by hand"
    run: cd /home/learner/lab/sb-t1 && test -s parent.txt && cat parent.txt
    expect: |
      2048|32|65536|256 kB
      pgd/pg_subtrans/0000 is 8192 bytes
                0          0          0        755
              756          0        758        758
      756|3024|760|3040
      BEGIN
      761
      SAVEPOINT
      INSERT 0 1
      SAVEPOINT
      INSERT 0 1
      SAVEPOINT
      INSERT 0 1
      COMMIT
      6|762
      7|763
      8|764
                0        761        762        763
      761|762|763|764
  - name: "restart.txt has the entries gone after a restart"
    run: cd /home/learner/lab/sb-t1 && test -s restart.txt && cat restart.txt
    expect: |
      7|8
                0        761        762        763
                0          0          0          0
      7|8
      1|756|committed
      2|757|committed
      3|758|committed
      4|759|aborted
      5|760|committed
      6|762|committed
      7|763|committed
      8|764|committed
```
```task
id: p-sb-from-outside
title: "A subtransaction from another session, and what it costs"
folder: /home/learner/lab/sb-t2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/sb-t2
  cd /home/learner/lab/sb-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f outside.txt overflow.txt wal.txt slru.txt many.sql many.out initdb.log lab.log
goal: |
  1. Make a cluster of your own on port 5513 with pageinspect and pg_walinspect and a table of one row, then write outside.txt with the port and the rows and the next id, then a background transaction that opens a savepoint and inserts a row and holds it open, with the top level id the activity view reports and its state, every line pointer with the id in it and what the commit log says and its committed hint bit, every transaction id lock with its mode and whether it is granted, the subxact count and the overflowed flag of that backend, the sessions you ended, and every line pointer again with the commit log answer and the invalid hint bit beside what a select returns.
  2. Write overflow.txt with the savepoints you are about to open and what the cache holds, the first ninety four characters of the file of statements you generated, then that transaction held open with the subxact count and the overflowed flag, the number of transaction id locks with the top level id, the sessions you ended, and how many ids that transaction used with the rows you can see and the line pointers on the page.
  3. Write wal.txt with how many functions the log reading extension gave you, then a checkpoint and one transaction with two savepoints that each insert a row, with every record of the transaction resource manager in that range as its type and length and its description with the timestamp masked, then another checkpoint and a transaction that writes in a savepoint and rolls back to it and writes again, with the same reading for that range.
  4. Write slru.txt with the setting that sizes the parent map cache, then a checkpoint and the statistics row for the parent map and for the commit log as booleans saying whether each zeroed and wrote and read any pages, the file in pg_subtrans with its size, and how many files that directory holds.
hints:
  - 'hold a transaction open in a background psql with pg_sleep, and poll pg_stat_activity until backend_xid is not null before reading anything'
  - 'generate the seventy savepoints with string_agg into a file and feed it to psql on stdin between a begin and a pg_sleep'
  - 'pg_stat_get_backend_subxact takes a backend id from pg_stat_get_backend_idset, which you match to a pid with pg_stat_get_backend_pid'
  - 'the write position lags the insert position after a mass abort, so run a checkpoint before reading pg_current_wal_lsn for a range'
solution: |
  cd /home/learner/lab/sb-t2
  W=/home/learner/lab/sb-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5513" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" "wal_level = replica" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5513 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5513 -d postgres"
  $Q -q -c "create extension pageinspect" -c "create extension pg_walinspect" -c "create table s (id int, note text) with (autovacuum_enabled = false, fillfactor = 100)" -c "insert into s values (1, 'one')"
  $Q -tAc "select current_setting('port') as the_port, (select count(*) from s) as rows_so_far, pg_snapshot_xmax(pg_current_snapshot()) as the_next_id" > outside.txt
  (psql -w -X -h $W -p 5513 -d postgres -c "begin" -c "savepoint a" -c "insert into s values (2, 'held open')" -c "select pg_sleep(90)" > /dev/null 2>&1 &)
  for I in 1 2 3 4 5 6 7 8 9 10; do [ "$($Q -tAc "select count(*) from pg_stat_activity where backend_xid is not null and pid <> pg_backend_pid()")" = "1" ] && break; sleep 1; done
  $Q -tAc "select backend_xid as the_top_level_id_it_holds, state from pg_stat_activity where backend_xid is not null and pid <> pg_backend_pid()" >> outside.txt
  $Q -tAc "select lp, t_xmin as the_subtransaction_id, pg_xact_status(t_xmin::text::xid8) as the_commit_log, t_infomask & 256 as xmin_committed from heap_page_items(get_raw_page('s', 0)) order by lp" >> outside.txt
  $Q -tAc "select locktype, transactionid, mode, granted from pg_locks where locktype = 'transactionid' order by transactionid::text::bigint" >> outside.txt
  $Q -tAc "select c.subxact_count, c.subxact_overflowed from pg_stat_get_backend_idset() as b, pg_stat_get_backend_subxact(b) as c where pg_stat_get_backend_pid(b) = (select pid from pg_stat_activity where backend_xid is not null and pid <> pg_backend_pid())" >> outside.txt
  $Q -tAc "select count(pg_terminate_backend(pid)) as sessions_ended from pg_stat_activity where pid <> pg_backend_pid() and backend_xid is not null" >> outside.txt
  for I in 1 2 3 4 5 6 7 8 9 10; do [ "$($Q -tAc "select count(*) from pg_stat_activity where backend_xid is not null and pid <> pg_backend_pid()")" = "0" ] && break; sleep 1; done
  $Q -q -c "select count(*) from s" > /dev/null
  $Q -tAc "select lp, t_xmin, pg_xact_status(t_xmin::text::xid8) as the_commit_log, t_infomask & 512 as xmin_invalid, (select count(*) from s) as what_a_select_returns from heap_page_items(get_raw_page('s', 0)) order by lp" >> outside.txt
  $Q -tAc "select count(*) as savepoints_i_am_about_to_open, 64 as what_the_cache_holds from generate_series(1, 70)" > overflow.txt
  X=$($Q -tAc "select pg_snapshot_xmax(pg_current_snapshot())::text::bigint")
  $Q -tAc "select string_agg('savepoint p' || i || '; insert into s values (100 + ' || i || ');', ' ') from generate_series(1, 70) as i" > many.sql
  head -c 94 many.sql >> overflow.txt
  echo "" >> overflow.txt
  (( echo "begin;"; cat many.sql; echo "select pg_sleep(90);" ) | psql -w -X -h $W -p 5513 -d postgres -tA > many.out 2>&1 &)
  for I in 1 2 3 4 5 6 7 8 9 10; do [ "$($Q -tAc "select count(*) from pg_stat_activity where backend_xid is not null and pid <> pg_backend_pid()")" = "1" ] && break; sleep 1; done
  $Q -tAc "select c.subxact_count, c.subxact_overflowed from pg_stat_get_backend_idset() as b, pg_stat_get_backend_subxact(b) as c where pg_stat_get_backend_pid(b) = (select pid from pg_stat_activity where backend_xid is not null and pid <> pg_backend_pid())" >> overflow.txt
  $Q -tAc "select count(*) as transactionid_locks, (select backend_xid from pg_stat_activity where backend_xid is not null and pid <> pg_backend_pid()) as the_top_level_id from pg_locks where locktype = 'transactionid'" >> overflow.txt
  $Q -tAc "select count(pg_terminate_backend(pid)) as sessions_ended from pg_stat_activity where pid <> pg_backend_pid() and backend_xid is not null" >> overflow.txt
  for I in 1 2 3 4 5 6 7 8 9 10; do [ "$($Q -tAc "select count(*) from pg_stat_activity where backend_xid is not null and pid <> pg_backend_pid()")" = "0" ] && break; sleep 1; done
  $Q -tAc "select pg_snapshot_xmax(pg_current_snapshot())::text::bigint - $X as ids_that_transaction_used, (select count(*) from s) as rows_i_can_see, (select count(*) from heap_page_items(get_raw_page('s', 0))) as line_pointers" >> overflow.txt
  $Q -tAc "select count(*) as walinspect_functions from pg_proc where proname like 'pg_get_wal%' and pronamespace = 'public'::regnamespace" > wal.txt
  $Q -q -c "checkpoint"
  L=$($Q -tAc "select pg_current_wal_lsn()")
  $Q -q -c "begin" -c "savepoint a" -c "insert into s values (3, 'one record')" -c "savepoint b" -c "insert into s values (4, 'another')" -c "commit"
  $Q -tAc "select resource_manager, record_type, record_length, regexp_replace(description, '[0-9]{4}-[0-9.: +-]+', 'TIME') as the_description from pg_get_wal_records_info('$L', pg_current_wal_lsn()) where resource_manager = 'Transaction'" >> wal.txt
  $Q -q -c "checkpoint"
  L=$($Q -tAc "select pg_current_wal_lsn()")
  $Q -q -c "begin" -c "savepoint a" -c "insert into s values (5, 'doomed')" -c "rollback to savepoint a" -c "insert into s values (6, 'after the rollback')" -c "commit"
  $Q -tAc "select resource_manager, record_type, record_length, regexp_replace(description, '[0-9]{4}-[0-9.: +-]+', 'TIME') as the_description from pg_get_wal_records_info('$L', pg_current_wal_lsn()) where resource_manager = 'Transaction'" >> wal.txt
  $Q -tAc "select name, setting, unit from pg_settings where name like '%subtrans%'" > slru.txt
  $Q -q -c "checkpoint"
  $Q -tAc "select name, blks_zeroed > 0 as pages_it_zeroed, blks_written > 0 as pages_it_wrote, blks_hit > 0 as something_read_it from pg_stat_slru where name in ('subtransaction', 'transaction') order by name" >> slru.txt
  stat -c '%n is %s bytes' pgd/pg_subtrans/0000 >> slru.txt
  $Q -tAc "select count(*) as files_in_pg_subtrans from pg_ls_dir('pg_subtrans')" >> slru.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "outside.txt has the subtransaction from another session"
    run: cd /home/learner/lab/sb-t2 && test -s outside.txt && cat outside.txt
    expect: |
      5513|1|756
      756|active
      1|755|committed|256
      2|757|in progress|0
      transactionid|756|ExclusiveLock|t
      transactionid|757|ExclusiveLock|t
      1|f
      1
      1|755|committed|0|1
      2|757|aborted|512|1
  - name: "overflow.txt has the cache of sixty four overflowing"
    run: cd /home/learner/lab/sb-t2 && test -s overflow.txt && cat overflow.txt
    expect: |
      70|64
      savepoint p1; insert into s values (100 + 1); savepoint p2; insert into s values (100 + 2); sa
      64|t
      71|758
      1
      71|1|72
  - name: "wal.txt has the commit record naming its children"
    run: cd /home/learner/lab/sb-t2 && test -s wal.txt && cat wal.txt
    expect: |
      4
      Transaction|COMMIT|50|TIME; subxacts: 830 831
      Transaction|ABORT|34|TIME
      Transaction|COMMIT|46|TIME; subxacts: 834
  - name: "slru.txt has the setting and the cache statistics"
    run: cd /home/learner/lab/sb-t2 && test -s slru.txt && cat slru.txt
    expect: |
      subtransaction_buffers|32|8kB
      subtransaction|t|t|t
      transaction|t|t|t
      pgd/pg_subtrans/0000 is 8192 bytes
      1
```
```task
id: p-sb-exception-blocks
title: "Exception blocks, errors and the other two engines"
folder: /home/learner/lab/sb-t3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/sb-t3
  cd /home/learner/lab/sb-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f caught.txt errors.txt other.txt compare.txt m.sql sv.db initdb.log lab.log
  mysql learner -e "drop table if exists sb_m" > /dev/null 2>&1
goal: |
  1. Make a cluster of your own on port 5514 with pageinspect and a table with a primary key holding two rows, and a plpgsql function that tries four inserts in a loop with an exception handler that catches a unique violation, then write caught.txt with the port and the rows before the call and the next id, what the function returned, how many ids one call used with the rows in the table and the line pointers, every line pointer with the commit log answer and both hint bits, and the counts of dead rows the handler left and rows that stayed.
  2. Write errors.txt with a transaction that takes an id and divides by zero and then tries to read, a transaction that opens a savepoint and divides by zero and rolls back to the savepoint and then reads, a transaction with the client side rollback option on that divides by zero and then inserts a row, and the rows afterwards with a count of the one that went in after the error.
  3. Write other.txt with the default engine and isolation level of the other server, a transaction there with a savepoint and a rollback to it and the rows it kept, the error a rollback to a released savepoint gets, then a file of statements run with the force option where one statement divides by zero, with the error and the two lines after it, how many tables anywhere are named after a savepoint, and a count proving your table there is gone.
  4. Write compare.txt with a SQLite transaction holding a savepoint with a rollback to it and a release and the rows it kept, a bare savepoint outside a transaction with a rollback to it and the rows afterwards, a released savepoint with the rows and the error a rollback to it gets, an integrity check with the rows at the end, and a three row table naming each engine with what a savepoint is there and whether it gets an id of its own.
hints:
  - 'write the function body between dollar q dollar markers and escape each dollar so the shell leaves them alone'
  - 'psql sends an error to the standard error stream, so redirect both streams into the file to keep the order'
  - 'the other server needs an explicit database, and a run that should survive a statement error needs the force option and statements on stdin'
  - 'every sqlite3 call that mixes SQL with a shell dot command should run under stdbuf -oL so the order matches a terminal'
solution: |
  cd /home/learner/lab/sb-t3
  W=/home/learner/lab/sb-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5514" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5514 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5514 -d postgres"
  $Q -q -c "create extension pageinspect" -c "create table u (id int primary key) with (autovacuum_enabled = false, fillfactor = 100)" -c "insert into u values (1), (2)"
  $Q -q -c "create or replace function one_at_a_time() returns text language plpgsql as \$q\$ declare ok int := 0; bad int := 0; begin for i in 1..4 loop begin insert into u values (i); ok := ok + 1; exception when unique_violation then bad := bad + 1; end; end loop; return ok || ' inserted and ' || bad || ' caught'; end \$q\$"
  $Q -tAc "select current_setting('port') as the_port, (select count(*) from u) as rows_before_the_call, pg_snapshot_xmax(pg_current_snapshot()) as the_next_id" > caught.txt
  B=$($Q -tAc "select pg_snapshot_xmax(pg_current_snapshot())::text::bigint")
  $Q -tAc "select one_at_a_time() as what_it_did" >> caught.txt
  $Q -tAc "select pg_snapshot_xmax(pg_current_snapshot())::text::bigint - $B as ids_one_call_used, (select count(*) from u) as rows_in_the_table, (select count(*) from heap_page_items(get_raw_page('u', 0))) as line_pointers" >> caught.txt
  $Q -tAc "select lp, t_xmin, pg_xact_status(t_xmin::text::xid8) as the_commit_log, t_infomask & 256 as xmin_committed, t_infomask & 512 as xmin_invalid from heap_page_items(get_raw_page('u', 0)) order by lp" >> caught.txt
  $Q -tAc "select count(*) filter (where pg_xact_status(t_xmin::text::xid8) = 'aborted') as dead_rows_the_handler_left, count(*) filter (where pg_xact_status(t_xmin::text::xid8) = 'committed') as rows_that_stayed from heap_page_items(get_raw_page('u', 0))" >> caught.txt
  $Q -tA -c "begin" -c "select pg_current_xact_id() as the_top_level_id" -c "select 1 / 0" -c "select 'can I still read' as question" -c "commit" > errors.txt 2>&1
  $Q -tA -c "begin" -c "savepoint a" -c "select 1 / 0" -c "rollback to savepoint a" -c "select 'and now' as question" -c "commit" >> errors.txt 2>&1
  $Q -tA -v ON_ERROR_ROLLBACK=on -c "begin" -c "select pg_current_xact_id() as the_top_level_id" -c "select 1 / 0" -c "insert into u values (99)" -c "commit" >> errors.txt 2>&1
  $Q -tAc "select count(*) as rows_after_the_rescued_insert, (select count(*) from u where id = 99) as the_one_after_the_error from u" >> errors.txt
  mysql learner -e "drop table if exists sb_m" > /dev/null 2>&1
  mysql learner -e "create table sb_m (id int) engine = innodb" > /dev/null 2>&1
  mysql learner -N -e "select concat('the engine is ', @@default_storage_engine, ' and the level is ', @@transaction_isolation)" > other.txt
  mysql learner -N -e "start transaction; insert into sb_m values (1); savepoint a; insert into sb_m values (2); rollback to savepoint a; insert into sb_m values (3); commit; select concat('the table holds ', group_concat(id)) from sb_m" >> other.txt
  mysql learner -N -e "start transaction; savepoint a; release savepoint a; rollback to savepoint a" 2>&1 | head -1 >> other.txt
  printf '%s\n' "start transaction;" "insert into sb_m values (4);" "insert into sb_m values (1/0);" "select 'the transaction is still open' as q;" "insert into sb_m values (5);" "commit;" "select concat('and it holds ', group_concat(id)) from sb_m;" > m.sql
  mysql learner --force -N < m.sql 2>&1 | head -4 >> other.txt
  mysql learner -N -e "select concat('tables named after a savepoint ', count(*)) from information_schema.tables where table_name like '%savepoint%'" >> other.txt
  mysql learner -e "drop table sb_m"
  mysql learner -N -e "select concat('tables of mine left ', count(*)) from information_schema.tables where table_schema = 'learner'" >> other.txt
  rm -f sv.db
  stdbuf -oL sqlite3 sv.db "create table r (id int)" "insert into r values (1)" "begin" "savepoint a" "insert into r values (2)" "rollback to a" "insert into r values (3)" "release a" "commit" "select 'the table holds ' || group_concat(id) from r" > compare.txt
  stdbuf -oL sqlite3 sv.db "savepoint outside" "insert into r values (4)" "select 'inside a bare savepoint' as where_am_i" "rollback to outside" "release outside" "select 'and it still holds ' || group_concat(id) from r" >> compare.txt
  stdbuf -oL sqlite3 sv.db "savepoint zz" "insert into r values (5)" "release zz" "select 'after the release it holds ' || group_concat(id) from r" "rollback to zz" 2>&1 | head -3 >> compare.txt
  stdbuf -oL sqlite3 sv.db "pragma integrity_check" "select count(*) as rows_at_the_end from r" >> compare.txt
  rm -f sv.db
  $Q -tAc "select e as engine, w as what_a_savepoint_is, i as does_it_get_an_id from (values ('postgres', 'a subtransaction with an id of its own', 'yes, one per savepoint that writes'), ('mysql', 'a position in the undo log', 'no, the row keeps the transaction id'), ('sqlite', 'a named point in the journal', 'no ids anywhere')) as t(e, w, i)" >> compare.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "caught.txt has an id per iteration and the dead rows"
    run: cd /home/learner/lab/sb-t3 && test -s caught.txt && cat caught.txt
    expect: |
      5514|2|756
      2 inserted and 2 caught
      5|4|6
      1|754|committed|256|0
      2|754|committed|256|0
      3|757|aborted|0|512
      4|758|aborted|0|512
      5|759|committed|256|0
      6|760|committed|256|0
      2|4
  - name: "errors.txt has an error with and without a savepoint"
    run: cd /home/learner/lab/sb-t3 && test -s errors.txt && cat errors.txt
    expect: |
      BEGIN
      761
      ERROR:  division by zero
      ERROR:  current transaction is aborted, commands ignored until end of transaction block
      ROLLBACK
      BEGIN
      SAVEPOINT
      ERROR:  division by zero
      ROLLBACK
      and now
      COMMIT
      BEGIN
      762
      ERROR:  division by zero
      INSERT 0 1
      COMMIT
      5|1
  - name: "other.txt has the other engine surviving a statement error"
    run: cd /home/learner/lab/sb-t3 && test -s other.txt && cat other.txt
    expect: |
      the engine is InnoDB and the level is REPEATABLE-READ
      the table holds 1,3
      ERROR 1305 (42000) at line 1: SAVEPOINT a does not exist
      ERROR 1365 (22012) at line 3: Division by 0
      the transaction is still open
      and it holds 1,3,4,5
      tables named after a savepoint 0
      tables of mine left 0
  - name: "compare.txt has the SQLite savepoints and the three engines"
    run: cd /home/learner/lab/sb-t3 && test -s compare.txt && cat compare.txt
    expect: |
      the table holds 1,3
      inside a bare savepoint
      and it still holds 1,3
      after the release it holds 1,3,5
      Error: stepping, no such savepoint: zz
      ok
      3
      postgres|a subtransaction with an id of its own|yes, one per savepoint that writes
      mysql|a position in the undo log|no, the row keeps the transaction id
      sqlite|a named point in the journal|no ids anywhere
```
