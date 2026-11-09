---
id: snapshots-inside
title: "Snapshots"
objective: "Read a snapshot with pg_current_snapshot, and say which transaction ids it treats as still running."
objectives:
  - "Read the three numbers of a snapshot, and say what each one claims."
  - "Decide a row's visibility by hand from a snapshot and the commit log."
  - "Say when each isolation level takes its snapshot, and prove it from two readings."
  - "Find the oldest snapshot in the cluster, and show what it stops a vacuum from doing."
---

The lesson before this one answered one question about a row: given the id in its header, did that transaction commit? The commit log answers it in two bits. But a committed transaction is not the same thing as a visible row, and the difference is the reason this server can run a report for ten minutes while a hundred sessions write underneath it without taking a single lock.

What makes that possible is a snapshot. A snapshot is three numbers, taken once and carried for the length of a statement or a transaction, that divide every transaction id in the cluster into three groups: finished before I looked, running while I looked, and not yet started when I looked. The commit log says what happened to a transaction. The snapshot says whether it had happened yet as far as this reader is concerned. Visibility is both answers together, and neither is enough on its own.

The reason to read a snapshot by hand rather than trust the word is that the three numbers explain things that are otherwise mysterious. A query that returns different counts twice in one transaction and a query that does not. A vacuum that reports dead rows it is not allowed to remove. A replica that complains about a query cancelling because of a conflict. A backup with several workers that all agree on one view of the database. Every one of those is a snapshot, and every one of them is readable.

The lab is a cluster of our own again, with autovacuum off, because most of this lesson is about what a vacuum may and may not do and we want to be the ones deciding when it runs.

```console runnable
$ cd /home/learner/lab && rm -rf /home/learner/lab/sn && mkdir -p /home/learner/lab/sn && cd /home/learner/lab/sn && initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1 && printf '%s\n' "port = 5506" "unix_socket_directories = '/home/learner/lab/sn'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf && pg_ctl -D pgd -l lab.log start > /dev/null 2>&1 && for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h /home/learner/lab/sn -p 5506 -q && break; sleep 1; done; pg_isready -h /home/learner/lab/sn -p 5506 && psql -w -X -h /home/learner/lab/sn -p 5506 -d postgres -tAc "select current_setting('port') as the_port, current_setting('default_transaction_isolation') as the_isolation_level"
/home/learner/lab/sn:5506 - accepting connections
5506|read committed
```

One table and two rows, each from a transaction of its own, so there is something for a snapshot to be about.

```console runnable
$ cd /home/learner/lab/sn && Q="psql -w -X -h /home/learner/lab/sn -p 5506 -d postgres" && $Q -q -c "create extension pageinspect" -c "create table s_t (id int, note text) with (autovacuum_enabled = false, fillfactor = 100)" -c "insert into s_t values (1, 'one')" -c "insert into s_t values (2, 'two')" && $Q -c "select id, note, xmin from s_t order by id"
 id | note | xmin 
----+------+------
  1 | one  |  754
  2 | two  |  755
(2 rows)
```

## Three numbers and nothing else

`pg_current_snapshot()` takes a snapshot and returns it as a value of type `pg_snapshot`. The text form is three fields separated by colons, and on a quiet cluster the third one is empty, so what you get looks like a pair.

```console runnable
$ cd /home/learner/lab/sn && Q="psql -w -X -h /home/learner/lab/sn -p 5506 -d postgres" && $Q -tAc "select pg_current_snapshot() as the_snapshot, pg_typeof(pg_current_snapshot()) as the_type, pg_column_size(pg_current_snapshot()) as the_bytes_it_takes, (select typlen from pg_type where typname = 'pg_snapshot') as the_type_length"
756:756:|pg_snapshot|24|-1
```

The three fields have names and the names are worth learning, because the whole rule is stated in them. The first is the snapshot's `xmin`: every transaction below this number had finished when the snapshot was taken, committed or aborted, and none of them needs to be looked up in a list. The second is `xmax`: nothing at this number or above it had finished. The third is the list, usually called `xip` for transactions in progress: the ids between the two that were still running.

```console runnable
$ cd /home/learner/lab/sn && Q="psql -w -X -h /home/learner/lab/sn -p 5506 -d postgres" && $Q -c "select pg_snapshot_xmin(pg_current_snapshot()) as everything_below_this_is_settled, pg_snapshot_xmax(pg_current_snapshot()) as nothing_at_this_or_above_exists_yet, (select count(*) from pg_snapshot_xip(pg_current_snapshot())) as the_ones_in_between_still_running"
 everything_below_this_is_settled | nothing_at_this_or_above_exists_yet | the_ones_in_between_still_running 
----------------------------------+-------------------------------------+-----------------------------------
                              756 |                                 756 |                                 0
(1 row)
```

The same three numbers as text, cut apart at the colons. The third field is empty here because nothing was running, and an empty list is the normal state of a cluster that is not doing anything.

```console runnable
$ cd /home/learner/lab/sn && Q="psql -w -X -h /home/learner/lab/sn -p 5506 -d postgres" && $Q -c "select split_part(pg_current_snapshot()::text, ':', 1) as the_first_part, split_part(pg_current_snapshot()::text, ':', 2) as the_second_part, split_part(pg_current_snapshot()::text, ':', 3) = '' as the_third_part_is_empty, pg_current_snapshot()::text as the_whole_thing"
 the_first_part | the_second_part | the_third_part_is_empty | the_whole_thing 
----------------+-----------------+-------------------------+-----------------
 756            | 756             | t                       | 756:756:
(1 row)
```

## The functions

Six functions make up the whole interface. One takes a snapshot, three take it apart, one asks a question about an id, and one hands a snapshot to another session.

```console runnable
$ cd /home/learner/lab/sn && Q="psql -w -X -h /home/learner/lab/sn -p 5506 -d postgres" && $Q -c "select proname, pg_get_function_arguments(oid) as arguments, pg_get_function_result(oid) as result from pg_proc where proname in ('pg_current_snapshot','pg_snapshot_xmin','pg_snapshot_xmax','pg_snapshot_xip','pg_visible_in_snapshot','pg_export_snapshot') order by proname"
        proname         |     arguments     |   result    
------------------------+-------------------+-------------
 pg_current_snapshot    |                   | pg_snapshot
 pg_export_snapshot     |                   | text
 pg_snapshot_xip        | pg_snapshot       | SETOF xid8
 pg_snapshot_xmax       | pg_snapshot       | xid8
 pg_snapshot_xmin       | pg_snapshot       | xid8
 pg_visible_in_snapshot | xid8, pg_snapshot | boolean
(6 rows)
```

There are more names than that in the catalogue, twenty four of them with the word snapshot, because the statistics machinery has snapshots of its own and a standby has a record it writes. The nine that start with `txid` are the older names for exactly these functions, kept so that queries written before version 13 still work, and the difference is the type: the older ones take a `bigint` and the newer ones take an `xid8`, which is the same eight bytes with a type of its own.

```console runnable
$ cd /home/learner/lab/sn && Q="psql -w -X -h /home/learner/lab/sn -p 5506 -d postgres" && $Q -tAc "select count(*) as functions_named_after_a_snapshot from pg_proc where proname like '%snapshot%' and pronamespace = 'pg_catalog'::regnamespace" -c "select string_agg(proname, ' ' order by proname) as the_older_names from pg_proc where proname like 'txid%snapshot%' and pronamespace = 'pg_catalog'::regnamespace" -c "select pg_get_function_arguments(oid) as what_the_older_one_takes from pg_proc where proname = 'txid_visible_in_snapshot'"
24
txid_current_snapshot txid_snapshot_in txid_snapshot_out txid_snapshot_recv txid_snapshot_send txid_snapshot_xip txid_snapshot_xmax txid_snapshot_xmin txid_visible_in_snapshot
bigint, txid_snapshot
```

## The question a snapshot answers

`pg_visible_in_snapshot` takes an id and a snapshot and returns a boolean. The bootstrap id and the frozen id are visible to every snapshot, as the lesson before this one would predict. The transaction that inserted our first row is visible. An id a thousand past the end is not, and notice that this is a plain false rather than an error: a snapshot has an opinion about every id, including ones that do not exist yet, and the opinion about those is that they had not happened.

```console runnable
$ cd /home/learner/lab/sn && Q="psql -w -X -h /home/learner/lab/sn -p 5506 -d postgres" && $Q -c "select pg_visible_in_snapshot('1'::xid8, pg_current_snapshot()) as the_bootstrap_id, pg_visible_in_snapshot('2'::xid8, pg_current_snapshot()) as the_frozen_id, pg_visible_in_snapshot((select xmin::text::xid8 from s_t where id = 1), pg_current_snapshot()) as the_one_that_inserted_row_one, pg_visible_in_snapshot((pg_snapshot_xmax(pg_current_snapshot())::text::bigint + 1000)::text::xid8, pg_current_snapshot()) as an_id_a_thousand_in_the_future"
 the_bootstrap_id | the_frozen_id | the_one_that_inserted_row_one | an_id_a_thousand_in_the_future 
------------------+---------------+-------------------------------+--------------------------------
 t                | t             | t                             | f
(1 row)
```

Our two rows against the snapshot, both ways. Both of their ids are below the snapshot's `xmin`, so both are settled, and the function agrees. That is the cheap case and it is the overwhelmingly common one: a table whose rows were written yesterday is read without consulting any list at all, because every id in it is below `xmin`.

```console runnable
$ cd /home/learner/lab/sn && Q="psql -w -X -h /home/learner/lab/sn -p 5506 -d postgres" && $Q -c "select id, xmin, xmin::text::bigint < pg_snapshot_xmin(pg_current_snapshot())::text::bigint as below_the_snapshot_xmin, pg_visible_in_snapshot(xmin::text::xid8, pg_current_snapshot()) as the_function_agrees from s_t order by id"
 id | xmin | below_the_snapshot_xmin | the_function_agrees 
----+------+-------------------------+---------------------
  1 |  754 | t                       | t
  2 |  755 | t                       | t
(2 rows)
```

## A quiet cluster

With nothing running, the two numbers are equal and the list is empty. An equal pair is the signature of an idle cluster: there is nothing between the two numbers for a list to hold.

```console runnable
$ cd /home/learner/lab/sn && Q="psql -w -X -h /home/learner/lab/sn -p 5506 -d postgres" && $Q -c "select pg_snapshot_xmin(pg_current_snapshot()) = pg_snapshot_xmax(pg_current_snapshot()) as nothing_is_running, (select count(*) from pg_snapshot_xip(pg_current_snapshot())) as the_running_list, (select count(*) from pg_stat_activity where backend_xid is not null and pid <> pg_backend_pid()) as other_sessions_with_an_id"
 nothing_is_running | the_running_list | other_sessions_with_an_id 
--------------------+------------------+---------------------------
 t                  |                0 |                         0
(1 row)
```

## The number that is not the counter

Now a second session opens a transaction, inserts a row, and sits there. The reading that follows is the one worth stopping at, because it does not say what you would guess.

The other session holds id 756. The snapshot says `756:756:` and reports nothing in the running list.

```console runnable
$ cd /home/learner/lab/sn && Q="psql -w -X -h /home/learner/lab/sn -p 5506 -d postgres" && (psql -w -X -h /home/learner/lab/sn -p 5506 -d postgres -c "begin" -c "insert into s_t values (3, 'three')" -c "select pg_sleep(90)" > /dev/null 2>&1 &) ; for I in 1 2 3 4 5 6 7 8 9 10; do [ "$($Q -tAc "select count(*) from pg_stat_activity where backend_xid is not null and pid <> pg_backend_pid()")" = "1" ] && break; sleep 1; done; $Q -c "select pg_current_snapshot() as the_snapshot_now, (select backend_xid from pg_stat_activity where backend_xid is not null and pid <> pg_backend_pid()) as the_id_the_other_session_holds, (select count(*) from pg_snapshot_xip(pg_current_snapshot())) as in_the_running_list"
 the_snapshot_now | the_id_the_other_session_holds | in_the_running_list 
------------------+--------------------------------+---------------------
 756:756:         |                            756 |                   0
(1 row)
```

That is not a bug and the list is not broken. The snapshot's `xmax` is not the next id the server would hand out. It is one past the newest transaction that has finished. Nothing newer than 755 has finished, so `xmax` is 756, and 756 is therefore at `xmax` rather than below it. The rule already covers it: an id at or above `xmax` is invisible, so there is no reason to name it in a list. The list exists only for ids that are below `xmax` and still running, and that situation cannot arise until something newer than them finishes.

So let something newer finish. One ordinary insert from our own session takes id 757, commits, and now the newest finished transaction is 757.

```console runnable
$ cd /home/learner/lab/sn && Q="psql -w -X -h /home/learner/lab/sn -p 5506 -d postgres" && $Q -q -c "insert into s_t values (4, 'four')" && $Q -c "select pg_current_snapshot() as the_snapshot_now, pg_snapshot_xmin(pg_current_snapshot()) as snapshot_xmin, pg_snapshot_xmax(pg_current_snapshot()) as snapshot_xmax, (select count(*) from pg_snapshot_xip(pg_current_snapshot())) as in_the_running_list"
 the_snapshot_now | snapshot_xmin | snapshot_xmax | in_the_running_list 
------------------+---------------+---------------+---------------------
 756:758:756      |           756 |           758 |                   1
(1 row)
```

`756:758:756`. The `xmax` moved to 758 because 757 finished, and 756 is now below `xmax` and still running, which is exactly the case the list is for, so it is named. The three numbers are a compact way of saying: everything under 756 is settled, 756 was running, 757 is settled, 758 and up had not happened.

The lesson before this one read `pg_snapshot_xmax(pg_current_snapshot())` and called it the next id the server would hand out. On a quiet cluster that is true, because every id that has been assigned has also finished. With one transaction open it is not true, and this reading is the proof. If you want the counter itself, assign one with `pg_current_xact_id()` or read another session's `backend_xid`.

The id in the list, asked about directly: not visible, and the commit log says in progress. Our session sees three rows out of four line pointers on the page, the fourth being the row the open transaction wrote.

```console runnable
$ cd /home/learner/lab/sn && Q="psql -w -X -h /home/learner/lab/sn -p 5506 -d postgres" && $Q -c "select x as the_id_in_the_running_list, pg_visible_in_snapshot(x, pg_current_snapshot()) as is_it_visible, pg_xact_status(x) as what_the_commit_log_says from pg_snapshot_xip(pg_current_snapshot()) as x" && $Q -tAc "select count(*) as rows_i_can_see from s_t" -c "select count(*) as line_pointers_on_the_page from heap_page_items(get_raw_page('s_t', 0))"
 the_id_in_the_running_list | is_it_visible | what_the_commit_log_says 
----------------------------+---------------+--------------------------
                        756 | f             | in progress
(1 row)

3
4
```

The other session from the outside, and the page from the inside. `pg_stat_activity` reports its `backend_xid`, which is the same 756, and its `backend_xmin`, which is the `xmin` of the snapshot it is holding. The page has four line pointers and the third of them carries an id the commit log calls in progress and no hint bit, because no reader has been able to settle it.

```console runnable
$ cd /home/learner/lab/sn && Q="psql -w -X -h /home/learner/lab/sn -p 5506 -d postgres" && $Q -c "select backend_xid as its_transaction_id, backend_xmin as the_oldest_it_can_see, state, wait_event_type from pg_stat_activity where backend_xid is not null and pid <> pg_backend_pid()" && $Q -c "select lp, t_xmin, pg_xact_status(t_xmin::text::xid8) as the_commit_log, t_infomask & 256 as xmin_committed from heap_page_items(get_raw_page('s_t', 0)) order by lp"
 its_transaction_id | the_oldest_it_can_see | state  | wait_event_type 
--------------------+-----------------------+--------+-----------------
                756 |                   756 | active | Timeout
(1 row)

 lp | t_xmin | the_commit_log | xmin_committed 
----+--------+----------------+----------------
  1 |    754 | committed      |            256
  2 |    755 | committed      |            256
  3 |    756 | in progress    |              0
  4 |    757 | committed      |            256
(4 rows)
```

## Three running at once

Two more sessions open transactions and take ids without writing anything, by calling the function that assigns one. Then our own session commits an insert, which moves `xmax` past all three of them.

```console runnable
$ cd /home/learner/lab/sn && Q="psql -w -X -h /home/learner/lab/sn -p 5506 -d postgres" && for M in 1 2; do (psql -w -X -h /home/learner/lab/sn -p 5506 -d postgres -c "begin" -c "select pg_current_xact_id()" -c "select pg_sleep(90)" > /dev/null 2>&1 &) ; done ; for I in 1 2 3 4 5 6 7 8 9 10; do [ "$($Q -tAc "select count(*) from pg_stat_activity where backend_xid is not null and pid <> pg_backend_pid()")" = "3" ] && break; sleep 1; done; $Q -q -c "insert into s_t values (5, 'five')" && $Q -c "select pg_current_snapshot() as three_running_one_committed, pg_snapshot_xmin(pg_current_snapshot()) as snapshot_xmin, pg_snapshot_xmax(pg_current_snapshot()) as snapshot_xmax, (select count(*) from pg_snapshot_xip(pg_current_snapshot())) as in_the_running_list"
 three_running_one_committed | snapshot_xmin | snapshot_xmax | in_the_running_list 
-----------------------------+---------------+---------------+---------------------
 756:761:756,758,759         |           756 |           761 |                   3
(1 row)
```

`756:761:756,758,759`. Three ids in the list, the two that are not in it being 757 and 760, the two that finished. The list is a sorted set of exactly the ids a reader has to check one at a time, and its length is what makes a snapshot expensive on a server with thousands of open transactions: the number is not the connection count but the count of transactions that have an id and have not finished.

The list as rows, every one of them invisible, and the oldest snapshot anybody in the cluster is holding.

```console runnable
$ cd /home/learner/lab/sn && Q="psql -w -X -h /home/learner/lab/sn -p 5506 -d postgres" && $Q -c "select x as running_id, pg_visible_in_snapshot(x, pg_current_snapshot()) as visible from pg_snapshot_xip(pg_current_snapshot()) as x order by x::text::bigint" && $Q -tAc "select count(*) as rows_i_can_see from s_t" -c "select min(backend_xmin::text::bigint) as the_oldest_snapshot_anybody_holds from pg_stat_activity where backend_xmin is not null"
 running_id | visible 
------------+---------
        756 | f
        758 | f
        759 | f
(3 rows)

4
756
```

All three terminated, and the snapshot collapses back to an equal pair. The page keeps five line pointers because three transactions wrote rows that will never be visible to anybody, and clearing those up is a vacuum's job rather than something a terminated session does on its way out.

```console runnable
$ cd /home/learner/lab/sn && Q="psql -w -X -h /home/learner/lab/sn -p 5506 -d postgres" && $Q -tAc "select count(pg_terminate_backend(pid)) as sessions_ended from pg_stat_activity where pid <> pg_backend_pid() and backend_xid is not null" && for I in 1 2 3 4 5 6 7 8 9 10; do [ "$($Q -tAc "select count(*) from pg_stat_activity where backend_xid is not null and pid <> pg_backend_pid()")" = "0" ] && break; sleep 1; done; $Q -c "select pg_current_snapshot() as the_snapshot_after_they_ended, (select count(*) from pg_snapshot_xip(pg_current_snapshot())) as still_running, (select count(*) from s_t) as rows_i_can_see, (select count(*) from heap_page_items(get_raw_page('s_t', 0))) as line_pointers"
3
 the_snapshot_after_they_ended | still_running | rows_i_can_see | line_pointers 
-------------------------------+---------------+----------------+---------------
 761:761:                      |             0 |              4 |             5
(1 row)
```

## Your own id

A transaction that has written has an id of its own, and it is worth asking what its own snapshot says about it. The answer is false, and the transaction can nevertheless see its own insert.

```console runnable
$ cd /home/learner/lab/sn && Q="psql -w -X -h /home/learner/lab/sn -p 5506 -d postgres" && $Q -tA -c "begin" -c "select pg_current_xact_id() as my_own_id" -c "select pg_current_snapshot() as the_snapshot_i_took" -c "insert into s_t values (4, 'four')" -c "select count(*) as rows_i_can_see_now from s_t" -c "select pg_visible_in_snapshot(pg_current_xact_id(), pg_current_snapshot()) as is_my_own_id_visible_in_my_own_snapshot" -c "rollback"
BEGIN
761
761:761:
INSERT 0 1
5
f
ROLLBACK
```

Both halves of that are right. The snapshot's `xmax` is 761 because nothing newer than 760 has finished, and this transaction's own id is 761, so by the snapshot rule its own writes had not happened. But the real visibility check does not start with the snapshot. It starts by asking whether the id in the row is the id of the transaction doing the reading, and if it is, the answer comes from the command id in the header rather than from any snapshot, which is how a statement sees the rows earlier statements of the same transaction wrote. `pg_visible_in_snapshot` answers the snapshot question and only that question, which makes it exactly the right tool for reading a snapshot and the wrong tool for predicting what a select will return.

## When the snapshot is taken

A snapshot is taken at a point in time, and which point depends on the isolation level. In read committed, the default, every statement takes a new one. Here is a transaction that reads twice with eight seconds in between, while our own session inserts a row during the gap.

```console runnable
$ cd /home/learner/lab/sn && Q="psql -w -X -h /home/learner/lab/sn -p 5506 -d postgres" && (psql -w -X -h /home/learner/lab/sn -p 5506 -d postgres -tA -c "begin isolation level read committed" -c "select current_setting('transaction_isolation') as the_level" -c "select pg_current_snapshot() as the_first_snapshot" -c "select count(*) as the_first_count from s_t" -c "select pg_sleep(8)" -c "select pg_current_snapshot() as the_second_snapshot" -c "select count(*) as the_second_count from s_t" -c "commit" > rc.out 2>&1 &) ; sleep 3; $Q -q -c "insert into s_t values (5, 'five')" && for I in 1 2 3 4 5 6 7 8 9 10 11 12; do grep -q COMMIT rc.out && break; sleep 1; done; grep -v "^$" rc.out
BEGIN
read committed
762:762:
4
763:763:
5
COMMIT
```

Two different snapshots and two different counts. That is read committed working as designed: each statement sees everything committed before it started, which is why a long transaction in this level can see a table change under it from statement to statement.

The same transaction in repeatable read.

```console runnable
$ cd /home/learner/lab/sn && Q="psql -w -X -h /home/learner/lab/sn -p 5506 -d postgres" && (psql -w -X -h /home/learner/lab/sn -p 5506 -d postgres -tA -c "begin isolation level repeatable read" -c "select current_setting('transaction_isolation') as the_level" -c "select pg_current_snapshot() as the_first_snapshot" -c "select count(*) as the_first_count from s_t" -c "select pg_sleep(8)" -c "select pg_current_snapshot() as the_second_snapshot" -c "select count(*) as the_second_count from s_t" -c "commit" > rr.out 2>&1 &) ; sleep 3; $Q -q -c "insert into s_t values (6, 'six')" && for I in 1 2 3 4 5 6 7 8 9 10 11 12; do grep -q COMMIT rr.out && break; sleep 1; done; grep -v "^$" rr.out && $Q -tAc "select count(*) as what_a_fresh_session_sees from s_t"
BEGIN
repeatable read
763:763:
5
763:763:
5
COMMIT
6
```

One snapshot, read twice, and the same count twice, while a session that starts afterwards sees the new row. The snapshot was taken once and carried for the whole transaction, which is the entire difference between the two levels at this layer. Everything the [[isolation-levels]] module says about repeatable read follows from this one fact.

The two runs counted, as a pair of numbers: two snapshot readings each, two distinct values in the first and one in the second.

```console runnable
$ cd /home/learner/lab/sn && grep -cE "^[0-9]+:[0-9]+:" rc.out && grep -E "^[0-9]+:[0-9]+:" rc.out | sort -u | wc -l && grep -cE "^[0-9]+:[0-9]+:" rr.out && grep -E "^[0-9]+:[0-9]+:" rr.out | sort -u | wc -l
2
2
2
1
```

One more point about timing, because it catches people. The snapshot is taken by the first statement, not by `begin`. Here a transaction begins, waits five seconds, and only then reads, while our insert commits two seconds in. It counts the new row.

```console runnable
$ cd /home/learner/lab/sn && Q="psql -w -X -h /home/learner/lab/sn -p 5506 -d postgres" && ( { echo "begin isolation level repeatable read;"; sleep 5; echo "select count(*) as the_first_count from s_t;"; echo "commit;"; } | psql -w -X -h /home/learner/lab/sn -p 5506 -d postgres -tA > rb.out 2>&1 &) ; sleep 2; $Q -q -c "insert into s_t values (7, 'seven')" && for I in 1 2 3 4 5 6 7 8 9 10 11 12; do grep -q COMMIT rb.out && break; sleep 1; done; grep -v "^$" rb.out && $Q -tAc "select count(*) as what_a_fresh_session_sees from s_t"
BEGIN
7
COMMIT
7
```

So a session that opens a transaction and then thinks about it for a minute has not frozen anything. Holding the transaction open costs you a connection and a lock slot, but it does not pin a view of the database until the first statement that needs one.

## Visibility by hand

Now the rule in full, with a table built so that every case appears exactly once. One row from a committed transaction, one from a transaction that rolled back, one more from a committed transaction, and one from a transaction that is still running while we read.

```console runnable
$ cd /home/learner/lab/sn && Q="psql -w -X -h /home/learner/lab/sn -p 5506 -d postgres" && $Q -q -c "create table h_t (id int, note text) with (autovacuum_enabled = false)" -c "insert into h_t values (1, 'committed')" && $Q -tA -c "begin" -c "insert into h_t values (2, 'rolled back')" -c "rollback" > /dev/null && $Q -q -c "insert into h_t values (3, 'committed too')" && (psql -w -X -h /home/learner/lab/sn -p 5506 -d postgres -c "begin" -c "insert into h_t values (4, 'still running')" -c "select pg_sleep(60)" > /dev/null 2>&1 &) ; for I in 1 2 3 4 5 6 7 8 9 10; do [ "$($Q -tAc "select count(*) from pg_stat_activity where backend_xid is not null and pid <> pg_backend_pid()")" = "1" ] && break; sleep 1; done; $Q -c "select lp, t_xmin, pg_xact_status(t_xmin::text::xid8) as the_commit_log, pg_visible_in_snapshot(t_xmin::text::xid8, pg_current_snapshot()) as visible_in_my_snapshot from heap_page_items(get_raw_page('h_t', 0)) order by lp"
 lp | t_xmin | the_commit_log | visible_in_my_snapshot 
----+--------+----------------+------------------------
  1 |    766 | committed      | t
  2 |    767 | aborted        | t
  3 |    768 | committed      | t
  4 |    769 | in progress    | f
(4 rows)
```

Four line pointers, four different stories. The commit log answers for three of them and says in progress for the fourth. And the column beside it is the one to look at hard: `pg_visible_in_snapshot` says true for the aborted transaction. That is not wrong. The snapshot's job is to say whether a transaction had finished when we looked, and that one had. Whether it committed is the commit log's job, and the commit log says it did not.

So the full rule is two questions, in this order, and a row version is visible only if both answers allow it.

```console runnable
$ cd /home/learner/lab/sn && Q="psql -w -X -h /home/learner/lab/sn -p 5506 -d postgres" && $Q -c "select pg_current_snapshot() as my_snapshot, (select count(*) from h_t) as rows_the_select_returns, (select count(*) from heap_page_items(get_raw_page('h_t', 0))) as line_pointers_on_the_page" && $Q -c "select lp, t_xmin, case when t_xmin::text::bigint >= pg_snapshot_xmax(pg_current_snapshot())::text::bigint then 'not assigned when I took the snapshot' when t_xmin::text::xid8 in (select x from pg_snapshot_xip(pg_current_snapshot()) as x) then 'was running when I took the snapshot' when pg_xact_status(t_xmin::text::xid8) = 'committed' then 'settled and committed' else 'settled and not committed' end as what_the_rule_says from heap_page_items(get_raw_page('h_t', 0)) order by lp"
 my_snapshot | rows_the_select_returns | line_pointers_on_the_page 
-------------+-------------------------+---------------------------
 769:769:    |                       2 |                         4
(1 row)

 lp | t_xmin |          what_the_rule_says           
----+--------+---------------------------------------
  1 |    766 | settled and committed
  2 |    767 | settled and not committed
  3 |    768 | settled and committed
  4 |    769 | not assigned when I took the snapshot
(4 rows)
```

The select returns two rows out of four line pointers. The hand written rule agrees with it row by row: settled and committed twice, settled and not committed once, not assigned when I took the snapshot once. That `case` expression is the visibility check of this server written out in SQL, minus the parts about your own transaction and about `xmax`, and it is worth reading once because every plan in the server runs it on every row it touches.

The open transaction from the outside, then terminated, and the count after it ends. The row it inserted never becomes visible to anybody, because the transaction never committed.

```console runnable
$ cd /home/learner/lab/sn && Q="psql -w -X -h /home/learner/lab/sn -p 5506 -d postgres" && $Q -c "select backend_xid as its_id, backend_xmin as its_snapshot_xmin, state from pg_stat_activity where pid <> pg_backend_pid() and backend_xid is not null" && $Q -tAc "select count(pg_terminate_backend(pid)) from pg_stat_activity where pid <> pg_backend_pid() and backend_xid is not null" > /dev/null; for I in 1 2 3 4 5 6 7 8 9 10; do [ "$($Q -tAc "select count(*) from pg_stat_activity where backend_xid is not null and pid <> pg_backend_pid()")" = "0" ] && break; sleep 1; done; $Q -tAc "select count(*) as rows_after_it_ended from h_t"
 its_id | its_snapshot_xmin | state  
--------+-------------------+--------
    769 |               769 | active
(1 row)

2
```

## The horizon that holds back a vacuum

A snapshot is not only a reader's private business. Every snapshot anybody holds is a promise the server has to keep, and keeping it means not removing row versions that snapshot might still need. The number that records the promise is `backend_xmin` in `pg_stat_activity`, and the oldest one in the cluster is the line a vacuum may not cross.

Here is a repeatable read transaction that has read and is now sitting still. It has no transaction id of its own, because it has not written anything, and it is nevertheless holding a snapshot.

```console runnable
$ cd /home/learner/lab/sn && Q="psql -w -X -h /home/learner/lab/sn -p 5506 -d postgres" && (psql -w -X -h /home/learner/lab/sn -p 5506 -d postgres -c "begin isolation level repeatable read" -c "select count(*) from h_t" -c "select pg_sleep(60)" > /dev/null 2>&1 &) ; for I in 1 2 3 4 5 6 7 8 9 10; do [ "$($Q -tAc "select count(*) from pg_stat_activity where backend_xmin is not null and pid <> pg_backend_pid()")" = "1" ] && break; sleep 1; done; $Q -c "select backend_xid as it_has_no_id, backend_xmin as but_it_holds_a_snapshot, state from pg_stat_activity where backend_xmin is not null and pid <> pg_backend_pid()" && $Q -tAc "select min(backend_xmin::text::bigint) as the_oldest_snapshot_in_the_cluster from pg_stat_activity where backend_xmin is not null"
 it_has_no_id | but_it_holds_a_snapshot | state  
--------------+-------------------------+--------
              |                     770 | active
(1 row)

770
```

Now delete a row and vacuum the table while that transaction is still sitting there. The vacuum is honest about what it could not do.

```console runnable
$ cd /home/learner/lab/sn && Q="psql -w -X -h /home/learner/lab/sn -p 5506 -d postgres" && $Q -q -c "delete from h_t where id = 1" && $Q -c "vacuum (verbose) h_t" 2>&1 | grep -E "tuples: |removable cutoff" | head -2 | sed -E "s/^INFO:  //"
tuples: 2 removed, 2 remain, 1 are dead but not yet removable
removable cutoff: 770, which was 1 XIDs old when operation ended
```

One dead row that is not yet removable, and a removable cutoff of 770, which is the `backend_xmin` of the only snapshot in the cluster. The transaction that deleted the row got id 770 as well, so the deletion is not below the cutoff, and a reader holding that snapshot would still expect to find the row. The vacuum therefore leaves it, counts it, and says so.

The page after that vacuum shows the arrangement plainly: the deleted row still has a live line pointer with an `xmax` on it, and the slot of the rolled back insert, which nobody could ever need, is already empty.

```console runnable
$ cd /home/learner/lab/sn && Q="psql -w -X -h /home/learner/lab/sn -p 5506 -d postgres" && $Q -c "select lp, lp_flags, t_xmin, t_xmax from heap_page_items(get_raw_page('h_t', 0)) order by lp" && $Q -tAc "select count(pg_terminate_backend(pid)) from pg_stat_activity where pid <> pg_backend_pid() and backend_xmin is not null" > /dev/null; for I in 1 2 3 4 5 6 7 8 9 10; do [ "$($Q -tAc "select count(*) from pg_stat_activity where backend_xmin is not null and pid <> pg_backend_pid()")" = "0" ] && break; sleep 1; done; $Q -tAc "select count(*) as snapshots_held_by_other_sessions from pg_stat_activity where backend_xmin is not null and pid <> pg_backend_pid()"
 lp | lp_flags | t_xmin | t_xmax 
----+----------+--------+--------
  1 |        1 |    766 |    770
  2 |        0 |        |       
  3 |        1 |    768 |      0
(3 rows)

0
```

End the transaction and vacuum again. The cutoff moves to 771, the row goes, and the line pointer becomes an empty slot.

```console runnable
$ cd /home/learner/lab/sn && Q="psql -w -X -h /home/learner/lab/sn -p 5506 -d postgres" && $Q -c "vacuum (verbose) h_t" 2>&1 | grep -E "tuples: |removable cutoff" | head -2 | sed -E "s/^INFO:  //" ; $Q -c "select lp, lp_flags, t_xmin from heap_page_items(get_raw_page('h_t', 0)) order by lp"
tuples: 1 removed, 1 remain, 0 are dead but not yet removable
removable cutoff: 771, which was 0 XIDs old when operation ended
 lp | lp_flags | t_xmin 
----+----------+--------
  1 |        0 |       
  2 |        0 |       
  3 |        1 |    768
(3 rows)
```

That pair of readings is the whole of the advice about long transactions. A session that holds a snapshot for an hour does not block any writer and does not hold any row lock, and it still stops every vacuum in the cluster from removing anything newer than its horizon, which on a busy table is how you get a table that keeps growing while the row count stays flat. The [[mvcc-and-vacuum]] module measures the damage; this is the mechanism, and the [[monitoring]] module's queries against `pg_stat_activity` are usually looking for exactly this.

## Handing a snapshot to another session

A snapshot can be given away. `pg_export_snapshot()`, called inside a transaction, writes the snapshot into a file in `pg_snapshots` and returns the file's name, and any other session in the same cluster can adopt it with `set transaction snapshot`. The directory is empty until somebody exports one.

```console runnable
$ cd /home/learner/lab/sn && Q="psql -w -X -h /home/learner/lab/sn -p 5506 -d postgres" && ls -1 pgd/pg_snapshots | wc -l && (psql -w -X -h /home/learner/lab/sn -p 5506 -d postgres -tA -c "begin isolation level repeatable read" -c "select pg_export_snapshot() as the_name" -c "select pg_sleep(60)" > ex.out 2>&1 &) ; for I in 1 2 3 4 5 6 7 8 9 10; do [ -s ex.out ] && grep -q "-" ex.out && break; sleep 1; done; grep -- "-" ex.out | sed -E "s/[0-9A-F]+-[0-9A-F]+-[0-9]+/<the exported name>/" && ls -1 pgd/pg_snapshots | sed -E "s/[0-9A-F]+-[0-9A-F]+-[0-9]+/<the exported name>/" && ls -1 pgd/pg_snapshots | wc -l
0
<the exported name>
<the exported name>
1
```

Now the other side. Our session inserts a row, then starts a repeatable read transaction, adopts the exported snapshot, and counts. It sees what the exporter sees rather than what is there, and the snapshot it reports is the exporter's snapshot rather than a fresh one.

```console runnable
$ cd /home/learner/lab/sn && Q="psql -w -X -h /home/learner/lab/sn -p 5506 -d postgres" && S=$(grep -- "-" ex.out | head -1) && $Q -q -c "insert into h_t values (9, 'written after the export')" && $Q -tA -c "begin isolation level repeatable read" -c "set transaction snapshot '$S'" -c "select count(*) as what_the_imported_snapshot_sees from h_t" -c "select pg_current_snapshot() as the_snapshot_it_adopted" -c "commit" && $Q -tAc "select count(*) as what_a_fresh_session_sees from h_t" -c "select pg_current_snapshot() as the_snapshot_a_fresh_session_takes"
BEGIN
SET
1
771:771:
COMMIT
2
772:772:
```

That is how a backup with several workers gets a consistent dump: the first worker exports its snapshot and every other worker adopts it, so all of them read the database as of one instant without any of them taking a lock. The [[backup-and-restore]] module's parallel dumps are this mechanism, and the restriction that comes with it, that the exporting transaction must still be open, is why a parallel dump holds one long transaction for its whole run.

When the exporting transaction ends, the file goes with it, and two settings are worth knowing beside it. `default_transaction_isolation` decides which level a transaction gets when it does not say, and `idle_in_transaction_session_timeout` is the usual defence against a forgotten transaction holding a horizon forever, at zero here meaning no limit. A third setting that used to exist, `old_snapshot_threshold`, is gone in this version: it let the server throw away row versions an old snapshot still needed and then fail that snapshot's queries with a snapshot too old error, and it was removed because it was never made reliable.

```console runnable
$ cd /home/learner/lab/sn && Q="psql -w -X -h /home/learner/lab/sn -p 5506 -d postgres" && $Q -tAc "select count(pg_terminate_backend(pid)) from pg_stat_activity where pid <> pg_backend_pid() and backend_xmin is not null" > /dev/null; for I in 1 2 3 4 5 6 7 8 9 10; do [ "$(ls -1 pgd/pg_snapshots | wc -l)" = "0" ] && break; sleep 1; done; ls -1 pgd/pg_snapshots | wc -l && $Q -c "show default_transaction_isolation" -c "show idle_in_transaction_session_timeout" && $Q -c "show old_snapshot_threshold" 2>&1 | head -1
0
 default_transaction_isolation 
-------------------------------
 read committed
(1 row)

 idle_in_transaction_session_timeout 
-------------------------------------
 0
(1 row)

ERROR:  unrecognized configuration parameter "old_snapshot_threshold"
```

## MySQL

That engine calls the same thing a read view, and the mechanism underneath it is different in the way the earlier modules have led you to expect: old versions do not live in the table, they live in the undo log, and a read view is a set of transaction ids whose changes a reader must undo its way past rather than a set of ids whose rows it must skip.

The default isolation level is repeatable read rather than read committed, which is the first thing to know when moving between the two servers.

```console runnable
$ cd /home/learner/lab/sn && mysql learner -e "drop table if exists s_m" > /dev/null 2>&1; mysql learner -e "create table s_m (id int) engine = innodb" && mysql learner -e "insert into s_m values (1), (2)" && mysql learner -e "select @@transaction_isolation as the_level, @@autocommit as autocommit, (select count(*) from s_m) as rows_now"
the_level	autocommit	rows_now
REPEATABLE-READ	1	2
```

A transaction that reads twice in repeatable read, with an insert from another session in between. Two reads, one count, and a fresh session sees the new row. The read view was taken at the first read and kept.

```console runnable
$ cd /home/learner/lab/sn && (mysql learner -N -e "start transaction; select concat('the first count is ', count(*)) from s_m; select sleep(8); select concat('the second count is ', count(*)) from s_m; commit" > mr.out 2>&1 &) ; sleep 3; mysql learner -e "insert into s_m values (3)" && for I in 1 2 3 4 5 6 7 8 9 10 11 12; do grep -q "second count" mr.out && break; sleep 1; done; grep count mr.out && mysql learner -N -e "select concat('a fresh session sees ', count(*)) from s_m"
the first count is 2
the second count is 2
a fresh session sees 3
```

The same shape in read committed. Two reads, two counts. The read view is taken per statement, exactly as our read committed takes a snapshot per statement.

```console runnable
$ cd /home/learner/lab/sn && mysql learner -e "delete from s_m where id = 3" && (mysql learner -N -e "set session transaction isolation level read committed; select @@transaction_isolation; start transaction; select concat('the first count is ', count(*)) from s_m; select sleep(8); select concat('the second count is ', count(*)) from s_m; commit" > mc.out 2>&1 &) ; sleep 3; mysql learner -e "insert into s_m values (4)" && for I in 1 2 3 4 5 6 7 8 9 10 11 12; do grep -q "second count" mc.out && break; sleep 1; done; cat mc.out
READ-COMMITTED
the first count is 2
0
the second count is 3
```

What you cannot do there is read the read view. `information_schema.innodb_trx` reports a transaction's state and isolation level and how many rows it has modified, but nothing about what it can see. The nearest thing is the transactions section of the engine status, which gives the id counter, the point purge has reached, and the length of the history list, and every number in it moves on every run, so the reading below has its digits replaced.

```console runnable
$ cd /home/learner/lab/sn && (mysql learner -N -e "start transaction; insert into s_m values (99); select count(*) from s_m; select sleep(10); rollback" > /dev/null 2>&1 &) ; for I in 1 2 3 4 5 6 7 8 9 10; do [ "$(mysql learner -N -e "select count(*) from information_schema.innodb_trx")" = "1" ] && break; sleep 1; done; mysql learner -e "select trx_state, trx_isolation_level, trx_rows_modified, trx_is_read_only from information_schema.innodb_trx" && mysql learner -e "show engine innodb status\G" | grep -A 4 "^TRANSACTIONS$" | sed -E "s/[0-9]+/N/g"
trx_state	trx_isolation_level	trx_rows_modified	trx_is_read_only
RUNNING	REPEATABLE READ	1	0
TRANSACTIONS
------------
Trx id counter N
Purge done for trx's n:o < N undo n:o < N state: running but idle
History list length N
```

Nothing in the catalogue is named after either idea, and the counter that corresponds to our removable cutoff is the history list length: undo records that cannot be purged yet because some read view might still need them. The metrics table has a row for it and one for the active transaction count, which is disabled by default.

```console runnable
$ cd /home/learner/lab/sn && mysql learner -N -e "select count(*) as tables_named_after_a_snapshot_or_a_read_view from information_schema.tables where table_name like '%snapshot%' or table_name like '%read_view%'" && mysql learner -N -e "select count(*) as routines_that_could_show_one from information_schema.routines where routine_name like '%snapshot%'" && mysql learner -e "select name, subsystem, status from information_schema.innodb_metrics where name in ('trx_rseg_history_len', 'trx_active_transactions') order by name"
0
0
name	subsystem	status
trx_active_transactions	transaction	disabled
trx_rseg_history_len	transaction	enabled
```

So the same guarantee exists, the same long transaction causes the same problem, and the diagnosis is a number in a status report rather than a column you can join against.

## SQLite

One file and one writer makes the question different again, and the answer depends on which journal mode the file is in.

In write ahead log mode there are two copies of a changed page, the old one in the file and the new one in the log, so a reader can be given the old one. Here a reader opens a transaction, counts, another connection inserts and commits, and the reader counts again inside the same transaction.

```console runnable
$ cd /home/learner/lab/sn && rm -f s.db s.db-wal s.db-shm s.db-journal && stdbuf -oL sqlite3 s.db "pragma journal_mode = wal" "create table r (id int)" "insert into r values (1), (2)" "begin" "select 'the reader sees ' || count(*) from r" ".shell sqlite3 /home/learner/lab/sn/s.db \"insert into r values (3)\" && echo the other connection committed" "select 'the reader still sees ' || count(*) from r" "commit" "select 'after its own commit it sees ' || count(*) from r"
wal
the reader sees 2
the other connection committed
the reader still sees 2
after its own commit it sees 3
```

Two, two, then three after its own commit. That is snapshot isolation with no transaction ids anywhere: the reader recorded where the log ended when it started and reads no further, so frames written after that point are invisible to it.

The same experiment in the default rollback journal mode, where the old page contents go into a side file and the page itself is overwritten. There is no second version for a reader to be given, so the reader's lock is the only thing that can protect it, and the writer is refused.

```console runnable
$ cd /home/learner/lab/sn && rm -f j.db j.db-journal && stdbuf -oL sqlite3 j.db "create table r (id int)" "insert into r values (1), (2)" "select 'the journal mode is ' || (select * from pragma_journal_mode)" "begin" "select 'the reader sees ' || count(*) from r" ".shell sqlite3 /home/learner/lab/sn/j.db \"insert into r values (3)\" ; echo the writer exited with \$?" "select 'the reader still sees ' || count(*) from r" "commit" "select 'after its commit it sees ' || count(*) from r"
the journal mode is delete
the reader sees 2
Error: stepping, database is locked (5)
the writer exited with 5
the reader still sees 2
after its commit it sees 2
```

The writer exits with 5, which is the busy code, and the reader keeps counting two. The guarantee is identical and the price is different: one engine pays with space and a vacuum, the other pays by making the writer wait. Which of those two you prefer is most of the argument about database engines.

One more reading for completeness. `data_version` is a counter a connection can read to find out whether anybody else has written since it last looked, which is how a long lived reader learns its cache is stale, and the log and the shared memory file exist beside the database while a connection is open.

```console runnable
$ cd /home/learner/lab/sn && stdbuf -oL sqlite3 s.db "select 'the data version is ' || (select * from pragma_data_version)" ".shell sqlite3 /home/learner/lab/sn/s.db \"insert into r values (4)\"" "select 'and now it is ' || (select * from pragma_data_version)" "select 'the rows are ' || count(*) from r" ".shell ls -1 s.db s.db-wal s.db-shm" "pragma wal_checkpoint(truncate)" "pragma integrity_check"
the data version is 2
and now it is 3
the rows are 4
s.db
s.db-shm
s.db-wal
0|0|0
ok
```

## The three engines

```console runnable
$ cd /home/learner/lab/sn && Q="psql -w -X -h /home/learner/lab/sn -p 5506 -d postgres" && $Q -c "select e as engine, w as what_a_reader_sees, h as how_it_is_held from (values ('postgres', 'a snapshot of three numbers', 'old row versions in the heap'), ('mysql', 'a read view', 'old versions in the undo log'), ('sqlite', 'the file as of its first read', 'the journal or the log and one writer')) as t(e, w, h)"
  engine  |      what_a_reader_sees       |            how_it_is_held             
----------+-------------------------------+---------------------------------------
 postgres | a snapshot of three numbers   | old row versions in the heap
 mysql    | a read view                   | old versions in the undo log
 sqlite   | the file as of its first read | the journal or the log and one writer
(3 rows)
```

## Clearing up

The cluster stops, the folder goes, the table in the other engine goes, and the nine processes of the course cluster are the only thing left running.

```console runnable
$ cd /home/learner/lab/sn && Q="psql -w -X -h /home/learner/lab/sn -p 5506 -d postgres" && $Q -tAc "select count(*) as sessions_still_holding_a_snapshot from pg_stat_activity where backend_xmin is not null and pid <> pg_backend_pid()" && pg_ctl -D pgd -m fast stop > /dev/null 2>&1; mysql learner -e "drop table if exists s_m" && mysql learner -N -e "select count(*) as tables_of_mine_left from information_schema.tables where table_schema = 'learner'" && cd /home/learner/lab && rm -rf /home/learner/lab/sn && echo "the folder is gone" && pgrep -c -x postgres
0
0
the folder is gone
9
[exit 0]
```

```quiz
id: q-sn-three-numbers
question: "What are the three parts of a snapshot?"
options:
  - text: "The oldest id that was still running, one past the newest id that had finished, and the list of running ids between them"
    correct: true
    explain: "Everything below the first number is settled, everything at or above the second had not finished, and the list names the ones in between that were still running."
  - text: "The oldest id in the cluster, the newest id in the cluster, and the ids that aborted"
    why: "A snapshot says nothing about which transactions aborted. That is the commit log's job, and the lesson read an aborted id that the snapshot called visible."
  - text: "The transaction id, the command id, and the isolation level"
    why: "Those are properties of the reading transaction. A snapshot is about other transactions."
  - text: "The first and last ids of the commit log file, and the ids with hint bits set"
    why: "A snapshot is built in memory from the running transactions. It never reads the commit log or a page."
```

```quiz
id: q-sn-xmax
question: "A session holds an open transaction with id 756 and the snapshot you take reads 756:756: with an empty running list. Why is 756 not in the list?"
options:
  - text: "Because xmax is one past the newest transaction that has finished, so 756 is at xmax and the rule covers it already"
    correct: true
    explain: "An id at or above xmax is invisible without being named. The list is only for ids below xmax that are still running, which needs something newer to have finished first."
  - text: "Because the list only holds transactions that have written something"
    why: "The lesson put two transactions in the list that had only called the function that assigns an id."
  - text: "Because the session had not committed, and the list holds committed ids"
    why: "The list is called xip for transactions in progress. A committed id is never in it."
  - text: "Because a snapshot taken by another session cannot see transactions it does not own"
    why: "The reading reported the other session's id from pg_stat_activity in the same statement. The snapshot knew about it and placed it at xmax."
```

```quiz
id: q-sn-visible-aborted
question: "pg_visible_in_snapshot returns true for a transaction that rolled back. Is that a bug?"
options:
  - text: "No, because the function answers only the snapshot question, which is whether the transaction had finished when the snapshot was taken"
    correct: true
    explain: "A rollback is a finish. Whether it committed is the commit log's question, and visibility needs both answers."
  - text: "Yes, an aborted transaction is never visible to anybody"
    why: "Its rows are never visible, but the function is not reporting on rows. It is reporting where the id sits relative to the three numbers."
  - text: "No, because the rollback had not been written to the commit log yet"
    why: "The reading beside it showed the commit log already saying aborted for that id."
  - text: "Yes, the function is only defined for committed ids"
    why: "It answers for every id, including ones a thousand past the end of the counter, where it returns false."
```

```quiz
id: q-sn-own-id
question: "A transaction inserts a row, and pg_visible_in_snapshot says its own id is not visible in its own snapshot. Why does the transaction still see its own row?"
options:
  - text: "Because the visibility check asks whether the row was written by the reading transaction first, and only reaches the snapshot if it was not"
    correct: true
    explain: "For your own writes the answer comes from the command id in the header, which is how later statements of one transaction see what earlier ones wrote."
  - text: "Because an insert refreshes the snapshot"
    why: "The snapshot read after the insert had the same three numbers. Nothing refreshed it."
  - text: "Because a transaction's own id is added to its own running list"
    why: "The list held nothing, and if the id were in the list the snapshot rule would still call it invisible."
  - text: "Because the row has no xmin until the transaction commits"
    why: "The row carries the id from the moment it is written. The page readings in this module show it on an uncommitted row."
```

```quiz
id: q-sn-levels
question: "How many snapshots does one transaction take in each of the two levels this lesson compared?"
options:
  - text: "One per statement in read committed, and one for the whole transaction in repeatable read"
    correct: true
    explain: "The two readings proved it: two different snapshots and two counts in the first, one snapshot and one count twice in the second."
  - text: "One per statement in both, with repeatable read adding a lock"
    why: "Repeatable read reported the same three numbers twice. Neither level takes any lock for reading."
  - text: "One per transaction in both, with read committed refreshing it on commit"
    why: "The read committed transaction saw a row that was inserted after it began, which a per transaction snapshot could not."
  - text: "One per connection, kept until the connection closes"
    why: "A new statement in read committed had a new snapshot on the same connection."
```

```quiz
id: q-sn-when-taken
question: "When does a repeatable read transaction take its snapshot?"
options:
  - text: "At its first statement, not at begin"
    correct: true
    explain: "A transaction that began, waited five seconds while a row was inserted, and then read, counted the new row."
  - text: "At begin, which is why the level is called repeatable read"
    why: "The reading disproves it: the row committed after begin and was visible to the first statement."
  - text: "At its first write, so a read only transaction has no snapshot"
    why: "The transaction in the horizon reading never wrote and had a backend_xmin, which is the xmin of the snapshot it was holding."
  - text: "At commit, when the server checks whether anything conflicted"
    why: "That is closer to how serializable checks conflicts, and even there the snapshot is taken at the start."
```

```quiz
id: q-sn-horizon
question: "What does backend_xmin in pg_stat_activity hold back?"
options:
  - text: "A vacuum, which may not remove row versions that are newer than the oldest snapshot anybody holds"
    correct: true
    explain: "The vacuum reported one dead row that was not yet removable and a removable cutoff equal to that number, and removed it as soon as the session holding the snapshot ended."
  - text: "Other sessions' writes, which wait until the snapshot is released"
    why: "A snapshot takes no lock. The delete in the reading succeeded immediately while the snapshot was held."
  - text: "The commit log, whose pages cannot be written until every snapshot is gone"
    why: "The commit log is written at commit time and flushed at a checkpoint, with no reference to snapshots."
  - text: "The transaction id counter, which stops advancing"
    why: "The counter advanced past it throughout the reading. What is held back is the removal of old versions, not the assignment of new ids."
```

```quiz
id: q-sn-export
question: "What is pg_export_snapshot for?"
options:
  - text: "Letting another session read the database as of the same instant, by adopting the snapshot with set transaction snapshot"
    correct: true
    explain: "The importing session counted one row where a fresh session counted two, and reported the exporter's three numbers rather than its own."
  - text: "Writing a snapshot to disk so it survives a restart"
    why: "The file lives in pg_snapshots only while the exporting transaction is open, and the lesson watched it disappear when that transaction ended."
  - text: "Making a snapshot last longer than the transaction that took it"
    why: "The opposite: the exported snapshot cannot be adopted after the exporting transaction finishes."
  - text: "Copying a snapshot to a standby so a replica can read consistently"
    why: "It works between sessions of one cluster. A standby gets its own snapshots from the records it replays."
```

```quiz
id: q-sn-engines
question: "Where do the other two engines keep the same thing?"
options:
  - text: "MySQL builds a read view over the undo log, and SQLite gives a reader the old pages from the log or refuses the writer"
    correct: true
    explain: "The read view is not readable as rows and its counterpart to the removable cutoff is the history list length, while SQLite needed no ids at all in write ahead log mode and fell back to locking the writer out in journal mode."
  - text: "Both keep a snapshot of three numbers that SQL can read"
    why: "Neither has anything of the kind. The lesson found no table or routine in that engine named after either idea."
  - text: "MySQL keeps old versions in the table like this server, and SQLite keeps none"
    why: "That engine overwrites the row in place and puts the old version in the undo log, which is why its long transactions grow the history list rather than the table."
  - text: "Both take a new snapshot per statement in every isolation level"
    why: "That engine defaults to repeatable read, where the reading proved the read view is taken once and kept."
```

## What to remember

A snapshot is three numbers: everything below the first had finished, everything at or above the second had not, and the list in between names the ids that were still running.

The second number is one past the newest transaction that has finished, not the next id the counter will hand out. The two are the same only on a cluster where nothing is open.

An open transaction whose id is the newest in the cluster does not appear in the running list, because the rule about ids at or above the second number already makes it invisible.

Visibility is two questions in order: was this transaction finished when I looked, and did it commit. The snapshot answers the first, the commit log answers the second, and `pg_visible_in_snapshot` answers only the first.

Your own writes are not decided by the snapshot at all. The check asks whether the row was written by the reading transaction before it looks at anything else.

Read committed takes a snapshot per statement. Repeatable read takes one at its first statement and carries it to the end of the transaction.

The snapshot is taken by the first statement rather than by `begin`, so a transaction that is open but has done nothing is holding no view of the database.

`backend_xmin` is the horizon of the oldest snapshot a session holds, and the smallest one in the cluster is the line a vacuum will not cross, which is why one long reader can make a table grow forever.

An exported snapshot lets several sessions read one instant, lives as a file in `pg_snapshots` while the exporting transaction is open, and is how a parallel dump stays consistent.

## Practical tasks
```task
id: p-sn-three-numbers
title: "The three numbers of a snapshot of your own"
folder: /home/learner/lab/sn-t1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/sn-t1
  cd /home/learner/lab/sn-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f numbers.txt running.txt more.txt own.txt initdb.log lab.log
goal: |
  1. Make a cluster of your own on port 5507 with autovacuum off and pageinspect, create a table and insert two rows in two transactions, then write numbers.txt with the port and the snapshot and its type, the bytes it takes with the length the catalogue reports, the three numbers with a count of the running list, the text form cut at the colons with a boolean about the third part, a boolean that nothing is running, the six functions of the interface, how many functions the catalogue names after a snapshot and how many of those are the older txid names, what the snapshot says about the bootstrap id and the frozen id and an id a thousand past the end, and both of your rows with a boolean placing each below the snapshot xmin beside what the function says.
  2. Write running.txt with the rows and the line pointers, then a background transaction that inserts a row and holds it open, with the snapshot while it runs and the id that session holds and the count of the running list, then one commit of your own with the snapshot again and its two numbers and the list count, the id in the list with its visibility and what the commit log says, the rows you can see with the line pointers on the page, the other session read from the activity view as its transaction id and the oldest id it can see and its state and wait event, and every line pointer with its id and the commit log answer and the committed hint bit.
  3. Write more.txt with three transactions running and one of yours committed, as a snapshot with its two numbers and the list count, every id in the list with its visibility, the rows you can see beside the oldest snapshot anybody in the cluster holds, the sessions you ended, and the snapshot after they ended with the running count and the rows and the line pointers.
  4. Write own.txt with one transaction that takes an id and reads its own snapshot and inserts a row and counts and asks whether its own id is visible in its own snapshot before rolling back, then the rows and line pointers afterwards, every line pointer with what the full rule says about it, and the counts of rows from transactions that committed and did not beside what a select returns.
hints:
  - 'initdb -D pgd -U learner --auth=trust -E UTF8 and then append the port and the socket directory and autovacuum off to pgd/postgresql.conf'
  - 'hold a transaction open in a background psql with pg_sleep and read its id from the backend_xid column of pg_stat_activity'
  - 'the snapshot xmax is one past the newest transaction that has finished, so commit something of your own before expecting the running list to fill up'
  - 'pg_visible_in_snapshot takes an xid8, so a row id needs xmin::text::xid8 to get there'
solution: |
  cd /home/learner/lab/sn-t1
  W=/home/learner/lab/sn-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5507" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5507 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5507 -d postgres"
  $Q -q -c "create extension pageinspect" -c "create table t1_t (id int, note text) with (autovacuum_enabled = false, fillfactor = 100)" -c "insert into t1_t values (1, 'one')" -c "insert into t1_t values (2, 'two')"
  $Q -tAc "select current_setting('port') as the_port, pg_current_snapshot() as the_snapshot, pg_typeof(pg_current_snapshot()) as the_type" > numbers.txt
  $Q -tAc "select pg_column_size(pg_current_snapshot()) as the_bytes_it_takes, (select typlen from pg_type where typname = 'pg_snapshot') as the_type_length" >> numbers.txt
  $Q -tAc "select pg_snapshot_xmin(pg_current_snapshot()) as snapshot_xmin, pg_snapshot_xmax(pg_current_snapshot()) as snapshot_xmax, (select count(*) from pg_snapshot_xip(pg_current_snapshot())) as in_the_running_list" >> numbers.txt
  $Q -tAc "select split_part(pg_current_snapshot()::text, ':', 1) as the_first_part, split_part(pg_current_snapshot()::text, ':', 2) as the_second_part, split_part(pg_current_snapshot()::text, ':', 3) = '' as the_third_part_is_empty" >> numbers.txt
  $Q -tAc "select pg_snapshot_xmin(pg_current_snapshot()) = pg_snapshot_xmax(pg_current_snapshot()) as nothing_is_running" >> numbers.txt
  $Q -tAc "select string_agg(proname, ' ' order by proname) as the_six_functions from pg_proc where proname in ('pg_current_snapshot', 'pg_export_snapshot', 'pg_snapshot_xip', 'pg_snapshot_xmax', 'pg_snapshot_xmin', 'pg_visible_in_snapshot')" >> numbers.txt
  $Q -tAc "select count(*) as functions_named_after_a_snapshot from pg_proc where proname like '%snapshot%' and pronamespace = 'pg_catalog'::regnamespace" >> numbers.txt
  $Q -tAc "select count(*) as the_older_txid_names from pg_proc where proname like 'txid%snapshot%' and pronamespace = 'pg_catalog'::regnamespace" >> numbers.txt
  $Q -tAc "select pg_visible_in_snapshot('1'::xid8, pg_current_snapshot()) as the_bootstrap_id, pg_visible_in_snapshot('2'::xid8, pg_current_snapshot()) as the_frozen_id, pg_visible_in_snapshot((pg_snapshot_xmax(pg_current_snapshot())::text::bigint + 1000)::text::xid8, pg_current_snapshot()) as an_id_in_the_future" >> numbers.txt
  $Q -tAc "select id, xmin, xmin::text::bigint < pg_snapshot_xmin(pg_current_snapshot())::text::bigint as below_the_snapshot_xmin, pg_visible_in_snapshot(xmin::text::xid8, pg_current_snapshot()) as the_function_agrees from t1_t order by id" >> numbers.txt
  $Q -tAc "select count(*) as rows_now, (select count(*) from heap_page_items(get_raw_page('t1_t', 0))) as line_pointers from t1_t" > running.txt
  (psql -w -X -h $W -p 5507 -d postgres -c "begin" -c "insert into t1_t values (3, 'three')" -c "select pg_sleep(90)" > /dev/null 2>&1 &)
  for I in 1 2 3 4 5 6 7 8 9 10; do [ "$($Q -tAc "select count(*) from pg_stat_activity where backend_xid is not null and pid <> pg_backend_pid()")" = "1" ] && break; sleep 1; done
  $Q -tAc "select pg_current_snapshot() as the_snapshot_while_it_runs, (select backend_xid from pg_stat_activity where backend_xid is not null and pid <> pg_backend_pid()) as the_id_the_other_session_holds, (select count(*) from pg_snapshot_xip(pg_current_snapshot())) as in_the_running_list" >> running.txt
  $Q -q -c "insert into t1_t values (4, 'four')"
  $Q -tAc "select pg_current_snapshot() as the_snapshot_after_my_commit, pg_snapshot_xmin(pg_current_snapshot()) as snapshot_xmin, pg_snapshot_xmax(pg_current_snapshot()) as snapshot_xmax, (select count(*) from pg_snapshot_xip(pg_current_snapshot())) as in_the_running_list" >> running.txt
  $Q -tAc "select x as the_id_in_the_list, pg_visible_in_snapshot(x, pg_current_snapshot()) as is_it_visible, pg_xact_status(x) as what_the_commit_log_says from pg_snapshot_xip(pg_current_snapshot()) as x" >> running.txt
  $Q -tAc "select count(*) as rows_i_can_see, (select count(*) from heap_page_items(get_raw_page('t1_t', 0))) as line_pointers_on_the_page from t1_t" >> running.txt
  $Q -tAc "select backend_xid as its_transaction_id, backend_xmin as the_oldest_it_can_see, state, wait_event_type from pg_stat_activity where backend_xid is not null and pid <> pg_backend_pid()" >> running.txt
  $Q -tAc "select lp, t_xmin, pg_xact_status(t_xmin::text::xid8) as the_commit_log, t_infomask & 256 as xmin_committed from heap_page_items(get_raw_page('t1_t', 0)) order by lp" >> running.txt
  for M in 1 2; do (psql -w -X -h $W -p 5507 -d postgres -c "begin" -c "select pg_current_xact_id()" -c "select pg_sleep(90)" > /dev/null 2>&1 &) ; done
  for I in 1 2 3 4 5 6 7 8 9 10; do [ "$($Q -tAc "select count(*) from pg_stat_activity where backend_xid is not null and pid <> pg_backend_pid()")" = "3" ] && break; sleep 1; done
  $Q -q -c "insert into t1_t values (5, 'five')"
  $Q -tAc "select pg_current_snapshot() as three_running_one_committed, pg_snapshot_xmin(pg_current_snapshot()) as snapshot_xmin, pg_snapshot_xmax(pg_current_snapshot()) as snapshot_xmax, (select count(*) from pg_snapshot_xip(pg_current_snapshot())) as in_the_running_list" > more.txt
  $Q -tAc "select x as running_id, pg_visible_in_snapshot(x, pg_current_snapshot()) as visible from pg_snapshot_xip(pg_current_snapshot()) as x order by x::text::bigint" >> more.txt
  $Q -tAc "select count(*) as rows_i_can_see, (select min(backend_xmin::text::bigint) from pg_stat_activity where backend_xmin is not null) as the_oldest_snapshot_anybody_holds from t1_t" >> more.txt
  $Q -tAc "select count(pg_terminate_backend(pid)) as sessions_ended from pg_stat_activity where pid <> pg_backend_pid() and backend_xid is not null" >> more.txt
  for I in 1 2 3 4 5 6 7 8 9 10; do [ "$($Q -tAc "select count(*) from pg_stat_activity where backend_xid is not null and pid <> pg_backend_pid()")" = "0" ] && break; sleep 1; done
  $Q -tAc "select pg_current_snapshot() as the_snapshot_after_they_ended, (select count(*) from pg_snapshot_xip(pg_current_snapshot())) as still_running, (select count(*) from t1_t) as rows_i_can_see, (select count(*) from heap_page_items(get_raw_page('t1_t', 0))) as line_pointers" >> more.txt
  $Q -tA -c "begin" -c "select pg_current_xact_id() as my_own_id" -c "select pg_current_snapshot() as the_snapshot_i_took" -c "insert into t1_t values (6, 'six')" -c "select count(*) as rows_i_can_see_now from t1_t" -c "select pg_visible_in_snapshot(pg_current_xact_id(), pg_current_snapshot()) as is_my_own_id_visible_in_my_own_snapshot" -c "rollback" > own.txt
  $Q -tAc "select count(*) as rows_after_that_rollback, (select count(*) from heap_page_items(get_raw_page('t1_t', 0))) as line_pointers from t1_t" >> own.txt
  $Q -tAc "select lp, t_xmin, case when t_xmin::text::bigint >= pg_snapshot_xmax(pg_current_snapshot())::text::bigint then 'not assigned when I took the snapshot' when t_xmin::text::xid8 in (select x from pg_snapshot_xip(pg_current_snapshot()) as x) then 'was running when I took the snapshot' when pg_xact_status(t_xmin::text::xid8) = 'committed' then 'settled and committed' else 'settled and not committed' end as what_the_rule_says from heap_page_items(get_raw_page('t1_t', 0)) order by lp" >> own.txt
  $Q -tAc "select count(*) filter (where pg_xact_status(t_xmin::text::xid8) = 'committed') as from_transactions_that_committed, count(*) filter (where pg_xact_status(t_xmin::text::xid8) = 'aborted') as from_transactions_that_did_not, (select count(*) from t1_t) as what_the_select_returns from heap_page_items(get_raw_page('t1_t', 0))" >> own.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "numbers.txt has the three numbers and the six functions"
    run: cd /home/learner/lab/sn-t1 && test -s numbers.txt && cat numbers.txt
    expect: |
      5507|756:756:|pg_snapshot
      24|-1
      756|756|0
      756|756|t
      t
      pg_current_snapshot pg_export_snapshot pg_snapshot_xip pg_snapshot_xmax pg_snapshot_xmin pg_visible_in_snapshot
      24
      9
      t|t|f
      1|754|t|t
      2|755|t|t
  - name: "running.txt has the id at xmax and then in the list"
    run: cd /home/learner/lab/sn-t1 && test -s running.txt && cat running.txt
    expect: |
      2|2
      756:756:|756|0
      756:758:756|756|758|1
      756|f|in progress
      3|4
      756|756|active|Timeout
      1|754|committed|256
      2|755|committed|256
      3|756|in progress|0
      4|757|committed|256
  - name: "more.txt has three transactions running at once"
    run: cd /home/learner/lab/sn-t1 && test -s more.txt && cat more.txt
    expect: |
      756:761:756,758,759|756|761|3
      756|f
      758|f
      759|f
      4|756
      3
      761:761:|0|4|5
  - name: "own.txt has your own id and the rule by hand"
    run: cd /home/learner/lab/sn-t1 && test -s own.txt && cat own.txt
    expect: |
      BEGIN
      761
      761:761:
      INSERT 0 1
      5
      f
      ROLLBACK
      4|6
      1|754|settled and committed
      2|755|settled and committed
      3|756|settled and not committed
      4|757|settled and committed
      5|760|settled and committed
      6|761|settled and not committed
      4|2|4
```
```task
id: p-sn-isolation
title: "When each level takes its snapshot"
folder: /home/learner/lab/sn-t2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/sn-t2
  cd /home/learner/lab/sn-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f committed.txt repeatable.txt first.txt levels.txt rc.out rr.out rb.out mr.out mc.out initdb.log lab.log
  mysql learner -e "drop table if exists s2_m" > /dev/null 2>&1
goal: |
  1. Make a cluster of your own on port 5508 with a table of two rows, and write committed.txt with the port and the default isolation level and the rows, then a background read committed transaction that reads its level and its snapshot and a count, waits while you insert a row, and reads the snapshot and the count again, then one line counting the snapshot readings and the distinct values among them, and the count a fresh session sees.
  2. Write repeatable.txt with the same transaction in repeatable read while you insert another row, then the same count of readings and distinct values, and the count a fresh session sees.
  3. Write first.txt with the rows before an insert, then a repeatable read transaction whose first statement comes five seconds after its begin while you insert a row two seconds in, one line saying what its first statement counted, and the count a fresh session sees.
  4. Write levels.txt with the default level and the idle in transaction timeout, the error a setting that no longer exists gives, the level the other engine defaults to, a transaction there reading twice while you insert a row with the count a fresh session sees, the same shape again in read committed, and a count proving your table there is gone.
hints:
  - 'run the reader in a background subshell with a psql -c list and poll its output file for COMMIT before reading it'
  - 'a begin in one -c keeps the transaction open for the rest of the list, so the whole reading is one session'
  - 'to delay the first statement feed the statements in on stdin with a sleep between them, and terminate each one with a semicolon'
  - 'the other engine needs an explicit database, so write mysql learner -N -e and keep every statement of one transaction in a single call'
solution: |
  cd /home/learner/lab/sn-t2
  W=/home/learner/lab/sn-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5508" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5508 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5508 -d postgres"
  $Q -q -c "create table t2_t (id int, note text) with (autovacuum_enabled = false)" -c "insert into t2_t values (1, 'one')" -c "insert into t2_t values (2, 'two')"
  $Q -tAc "select current_setting('port') as the_port, current_setting('default_transaction_isolation') as the_default_level, (select count(*) from t2_t) as rows_now" > committed.txt
  (psql -w -X -h $W -p 5508 -d postgres -tA -c "begin isolation level read committed" -c "select current_setting('transaction_isolation') as the_level" -c "select pg_current_snapshot() as the_first_snapshot" -c "select count(*) as the_first_count from t2_t" -c "select pg_sleep(8)" -c "select pg_current_snapshot() as the_second_snapshot" -c "select count(*) as the_second_count from t2_t" -c "commit" > rc.out 2>&1 &)
  sleep 3
  $Q -q -c "insert into t2_t values (3, 'three')"
  for I in 1 2 3 4 5 6 7 8 9 10 11 12; do grep -q COMMIT rc.out && break; sleep 1; done
  grep -v "^$" rc.out >> committed.txt
  echo "snapshot readings $(grep -cE '^[0-9]+:[0-9]+:' rc.out) and distinct values among them $(grep -E '^[0-9]+:[0-9]+:' rc.out | sort -u | wc -l)" >> committed.txt
  $Q -tAc "select count(*) as what_a_fresh_session_sees from t2_t" >> committed.txt
  (psql -w -X -h $W -p 5508 -d postgres -tA -c "begin isolation level repeatable read" -c "select current_setting('transaction_isolation') as the_level" -c "select pg_current_snapshot() as the_first_snapshot" -c "select count(*) as the_first_count from t2_t" -c "select pg_sleep(8)" -c "select pg_current_snapshot() as the_second_snapshot" -c "select count(*) as the_second_count from t2_t" -c "commit" > rr.out 2>&1 &)
  sleep 3
  $Q -q -c "insert into t2_t values (4, 'four')"
  for I in 1 2 3 4 5 6 7 8 9 10 11 12; do grep -q COMMIT rr.out && break; sleep 1; done
  grep -v "^$" rr.out > repeatable.txt
  echo "snapshot readings $(grep -cE '^[0-9]+:[0-9]+:' rr.out) and distinct values among them $(grep -E '^[0-9]+:[0-9]+:' rr.out | sort -u | wc -l)" >> repeatable.txt
  $Q -tAc "select count(*) as what_a_fresh_session_sees from t2_t" >> repeatable.txt
  $Q -tAc "select count(*) as rows_before_the_insert from t2_t" > first.txt
  ( { echo "begin isolation level repeatable read;"; sleep 5; echo "select count(*) as the_first_count from t2_t;"; echo "commit;"; } | psql -w -X -h $W -p 5508 -d postgres -tA > rb.out 2>&1 &)
  sleep 2
  $Q -q -c "insert into t2_t values (5, 'five')"
  for I in 1 2 3 4 5 6 7 8 9 10 11 12; do grep -q COMMIT rb.out && break; sleep 1; done
  grep -v "^$" rb.out >> first.txt
  echo "it began before that insert and its first statement counted $(grep -E '^[0-9]+$' rb.out | head -1) rows" >> first.txt
  $Q -tAc "select count(*) as what_a_fresh_session_sees from t2_t" >> first.txt
  $Q -tAc "select current_setting('default_transaction_isolation') as the_default_level, current_setting('idle_in_transaction_session_timeout') as the_idle_timeout" > levels.txt
  $Q -c "show old_snapshot_threshold" 2>&1 | head -1 >> levels.txt
  mysql learner -e "create table s2_m (id int) engine = innodb" > /dev/null 2>&1
  mysql learner -e "insert into s2_m values (1), (2)" > /dev/null 2>&1
  mysql learner -N -e "select concat('the other engine defaults to ', @@transaction_isolation) as the_level" >> levels.txt
  (mysql learner -N -e "start transaction; select concat('the first count is ', count(*)) from s2_m; select sleep(8); select concat('the second count is ', count(*)) from s2_m; commit" > mr.out 2>&1 &)
  sleep 3
  mysql learner -e "insert into s2_m values (3)" > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10 11 12; do grep -q "second count" mr.out && break; sleep 1; done
  grep count mr.out >> levels.txt
  mysql learner -N -e "select concat('a fresh session sees ', count(*)) from s2_m" >> levels.txt
  mysql learner -e "delete from s2_m where id = 3" > /dev/null 2>&1
  (mysql learner -N -e "set session transaction isolation level read committed; select concat('this one is ', @@transaction_isolation); start transaction; select concat('the first count is ', count(*)) from s2_m; select sleep(8); select concat('the second count is ', count(*)) from s2_m; commit" > mc.out 2>&1 &)
  sleep 3
  mysql learner -e "insert into s2_m values (4)" > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10 11 12; do grep -q "second count" mc.out && break; sleep 1; done
  grep -E "this one|count is" mc.out >> levels.txt
  mysql learner -e "drop table s2_m"
  mysql learner -N -e "select concat('tables of mine left ', count(*)) from information_schema.tables where table_schema = 'learner'" >> levels.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "committed.txt has two snapshots and two counts"
    run: cd /home/learner/lab/sn-t2 && test -s committed.txt && cat committed.txt
    expect: |
      5508|read committed|2
      BEGIN
      read committed
      755:755:
      2
      756:756:
      3
      COMMIT
      snapshot readings 2 and distinct values among them 2
      3
  - name: "repeatable.txt has one snapshot read twice"
    run: cd /home/learner/lab/sn-t2 && test -s repeatable.txt && cat repeatable.txt
    expect: |
      BEGIN
      repeatable read
      756:756:
      3
      756:756:
      3
      COMMIT
      snapshot readings 2 and distinct values among them 1
      4
  - name: "first.txt has the snapshot taken at the first statement"
    run: cd /home/learner/lab/sn-t2 && test -s first.txt && cat first.txt
    expect: |
      4
      BEGIN
      5
      COMMIT
      it began before that insert and its first statement counted 5 rows
      5
  - name: "levels.txt has the settings and the other engine"
    run: cd /home/learner/lab/sn-t2 && test -s levels.txt && cat levels.txt
    expect: |
      read committed|0
      ERROR:  unrecognized configuration parameter "old_snapshot_threshold"
      the other engine defaults to REPEATABLE-READ
      the first count is 2
      the second count is 2
      a fresh session sees 3
      this one is READ-COMMITTED
      the first count is 2
      the second count is 3
      tables of mine left 0
```
```task
id: p-sn-horizon
title: "The horizon, an exported snapshot, and the other two engines"
folder: /home/learner/lab/sn-t3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/sn-t3
  cd /home/learner/lab/sn-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f horizon.txt vacuum.txt export.txt engines.txt ex.out s.db s.db-wal s.db-shm j.db j.db-journal initdb.log lab.log
  mysql learner -e "drop table if exists s3_m" > /dev/null 2>&1
goal: |
  1. Make a cluster of your own on port 5509 with pageinspect, a table of two rows and one rolled back insert, then write horizon.txt with the port and the rows and the line pointers, a repeatable read transaction holding a snapshot with a boolean that it has no id of its own and the snapshot it holds and its state, the oldest snapshot in the cluster with how many sessions hold one, the rows you can see after deleting one with the line pointers, and every line pointer with its two ids and what the commit log says.
  2. Write vacuum.txt with the tuple line and the removable cutoff of a verbose vacuum run while that snapshot is held, every line pointer with its flags and both ids, the sessions you ended, the same two vacuum lines afterwards, the line pointers again, and the rows left.
  3. Write export.txt with how many files the snapshot directory holds, then an exported snapshot with its name masked and the file it wrote masked, then an insert of your own and another session adopting that snapshot with the rows it sees and the snapshot it adopted, the rows and the snapshot a fresh session gets, the exporter ended, and the files the directory holds afterwards.
  4. Write engines.txt with the undo tablespaces and the isolation level of the other engine, an open transaction from the one view that reports them, the transactions section of the engine status with every number masked, how many tables are named after a snapshot or a read view, the two metrics rows for transactions, a count proving your table there is gone, then a SQLite reader in write ahead log mode counting while another connection commits and counting again after its own commit, the same in the default journal mode where the writer is refused with its exit status, the data version before and after a write with the three files and a truncating checkpoint and an integrity check, and a three row table naming each engine with what a reader sees and how it is held.
hints:
  - 'a repeatable read transaction that only reads has a null backend_xid and a backend_xmin, which is the horizon a vacuum will not cross'
  - 'the count of rows that are dead but not yet removable and the removable cutoff are both in the output of vacuum with the verbose option'
  - 'pg_export_snapshot writes a file whose name moves on every run, so replace it with sed before the name reaches your file'
  - 'every sqlite3 call that mixes SQL with a shell dot command should run under stdbuf -oL so the order matches a terminal'
solution: |
  cd /home/learner/lab/sn-t3
  W=/home/learner/lab/sn-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5509" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5509 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5509 -d postgres"
  $Q -q -c "create extension pageinspect" -c "create table t3_t (id int, note text) with (autovacuum_enabled = false)" -c "insert into t3_t values (1, 'one')" -c "insert into t3_t values (2, 'two')"
  $Q -tA -c "begin" -c "insert into t3_t values (3, 'rolled back')" -c "rollback" > /dev/null
  $Q -tAc "select current_setting('port') as the_port, (select count(*) from t3_t) as rows_now, (select count(*) from heap_page_items(get_raw_page('t3_t', 0))) as line_pointers" > horizon.txt
  (psql -w -X -h $W -p 5509 -d postgres -c "begin isolation level repeatable read" -c "select count(*) from t3_t" -c "select pg_sleep(90)" > /dev/null 2>&1 &)
  for I in 1 2 3 4 5 6 7 8 9 10; do [ "$($Q -tAc "select count(*) from pg_stat_activity where backend_xmin is not null and pid <> pg_backend_pid()")" = "1" ] && break; sleep 1; done
  $Q -tAc "select backend_xid is null as it_has_no_id_of_its_own, backend_xmin as the_snapshot_it_holds, state from pg_stat_activity where backend_xmin is not null and pid <> pg_backend_pid()" >> horizon.txt
  $Q -tAc "select min(backend_xmin::text::bigint) as the_oldest_snapshot_in_the_cluster, count(*) as sessions_holding_one from pg_stat_activity where backend_xmin is not null" >> horizon.txt
  $Q -q -c "delete from t3_t where id = 1"
  $Q -tAc "select count(*) as rows_i_can_see_now, (select count(*) from heap_page_items(get_raw_page('t3_t', 0))) as line_pointers from t3_t" >> horizon.txt
  $Q -tAc "select lp, t_xmin, t_xmax, pg_xact_status(t_xmin::text::xid8) as the_commit_log from heap_page_items(get_raw_page('t3_t', 0)) order by lp" >> horizon.txt
  $Q -c "vacuum (verbose) t3_t" 2>&1 | grep -E "tuples: |removable cutoff" | head -2 | sed -E "s/^INFO:  //" > vacuum.txt
  $Q -tAc "select lp, lp_flags, t_xmin, t_xmax from heap_page_items(get_raw_page('t3_t', 0)) order by lp" >> vacuum.txt
  $Q -tAc "select count(pg_terminate_backend(pid)) as sessions_ended from pg_stat_activity where pid <> pg_backend_pid() and backend_xmin is not null" >> vacuum.txt
  for I in 1 2 3 4 5 6 7 8 9 10; do [ "$($Q -tAc "select count(*) from pg_stat_activity where backend_xmin is not null and pid <> pg_backend_pid()")" = "0" ] && break; sleep 1; done
  $Q -c "vacuum (verbose) t3_t" 2>&1 | grep -E "tuples: |removable cutoff" | head -2 | sed -E "s/^INFO:  //" >> vacuum.txt
  $Q -tAc "select lp, lp_flags, t_xmin from heap_page_items(get_raw_page('t3_t', 0)) order by lp" >> vacuum.txt
  $Q -tAc "select count(*) as rows_left from t3_t" >> vacuum.txt
  echo "the snapshot directory holds $(ls -1 pgd/pg_snapshots | wc -l) files" > export.txt
  (psql -w -X -h $W -p 5509 -d postgres -tA -c "begin isolation level repeatable read" -c "select pg_export_snapshot() as the_name" -c "select pg_sleep(90)" > ex.out 2>&1 &)
  for I in 1 2 3 4 5 6 7 8 9 10; do [ -s ex.out ] && grep -q -- "-" ex.out && break; sleep 1; done
  grep -- "-" ex.out | sed -E "s/[0-9A-F]+-[0-9A-F]+-[0-9]+/<the exported name>/" >> export.txt
  ls -1 pgd/pg_snapshots | sed -E "s/[0-9A-F]+-[0-9A-F]+-[0-9]+/<the same name as a file>/" >> export.txt
  S=$(grep -- "-" ex.out | head -1)
  $Q -q -c "insert into t3_t values (9, 'written after the export')"
  $Q -tA -c "begin isolation level repeatable read" -c "set transaction snapshot '$S'" -c "select count(*) as what_the_imported_snapshot_sees from t3_t" -c "select pg_current_snapshot() as the_snapshot_it_adopted" -c "commit" >> export.txt
  $Q -tAc "select count(*) as what_a_fresh_session_sees, (select pg_current_snapshot()) as the_snapshot_a_fresh_session_takes from t3_t" >> export.txt
  $Q -tAc "select count(pg_terminate_backend(pid)) as the_exporter_ended from pg_stat_activity where pid <> pg_backend_pid() and backend_xmin is not null" >> export.txt
  for I in 1 2 3 4 5 6 7 8 9 10; do [ "$(ls -1 pgd/pg_snapshots | wc -l)" = "0" ] && break; sleep 1; done
  echo "and now the directory holds $(ls -1 pgd/pg_snapshots | wc -l) files" >> export.txt
  mysql learner -e "create table s3_m (id int) engine = innodb" > /dev/null 2>&1
  mysql learner -e "insert into s3_m values (1), (2)" > /dev/null 2>&1
  mysql learner -N -e "select concat('the undo tablespaces are ', @@innodb_undo_tablespaces, ' and the level is ', @@transaction_isolation)" > engines.txt
  (mysql learner -N -e "start transaction; insert into s3_m values (99); select count(*) from s3_m; select sleep(10); rollback" > /dev/null 2>&1 &)
  for I in 1 2 3 4 5 6 7 8 9 10; do [ "$(mysql learner -N -e "select count(*) from information_schema.innodb_trx")" = "1" ] && break; sleep 1; done
  mysql learner -N -e "select concat(trx_state, ' ', trx_isolation_level, ' ', trx_rows_modified, ' ', trx_is_read_only) from information_schema.innodb_trx" >> engines.txt
  mysql learner -e "show engine innodb status\G" | grep -A 4 "^TRANSACTIONS$" | sed -E "s/[0-9]+/N/g" >> engines.txt
  mysql learner -N -e "select concat('tables named after a snapshot or a read view ', count(*)) from information_schema.tables where table_name like '%snapshot%' or table_name like '%read_view%'" >> engines.txt
  mysql learner -N -e "select concat(name, ' ', subsystem, ' ', status) from information_schema.innodb_metrics where name in ('trx_rseg_history_len', 'trx_active_transactions') order by name" >> engines.txt
  mysql learner -e "drop table s3_m"
  mysql learner -N -e "select concat('tables of mine left ', count(*)) from information_schema.tables where table_schema = 'learner'" >> engines.txt
  stdbuf -oL sqlite3 s.db "pragma journal_mode = wal" "create table r (id int)" "insert into r values (1), (2)" "begin" "select 'the reader sees ' || count(*) from r" ".shell sqlite3 /home/learner/lab/sn-t3/s.db \"insert into r values (3)\" && echo the other connection committed" "select 'the reader still sees ' || count(*) from r" "commit" "select 'after its own commit it sees ' || count(*) from r" >> engines.txt
  stdbuf -oL sqlite3 j.db "create table r (id int)" "insert into r values (1), (2)" "select 'the journal mode is ' || (select * from pragma_journal_mode)" "begin" "select 'the reader sees ' || count(*) from r" ".shell sqlite3 /home/learner/lab/sn-t3/j.db \"insert into r values (3)\" ; echo the writer exited with \$?" "select 'the reader still sees ' || count(*) from r" "commit" >> engines.txt 2>&1
  stdbuf -oL sqlite3 s.db "select 'the data version is ' || (select * from pragma_data_version)" ".shell sqlite3 /home/learner/lab/sn-t3/s.db \"insert into r values (4)\"" "select 'and now it is ' || (select * from pragma_data_version)" ".shell ls -1 s.db s.db-wal s.db-shm" "pragma wal_checkpoint(truncate)" "pragma integrity_check" >> engines.txt
  rm -f s.db s.db-wal s.db-shm j.db j.db-journal
  $Q -tAc "select e as engine, w as what_a_reader_sees, h as how_it_is_held from (values ('postgres', 'a snapshot of three numbers', 'old row versions in the heap'), ('mysql', 'a read view', 'old versions in the undo log'), ('sqlite', 'the file as of its first read', 'the log and one writer')) as t(e, w, h)" >> engines.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "horizon.txt has a snapshot held with no id of its own"
    run: cd /home/learner/lab/sn-t3 && test -s horizon.txt && cat horizon.txt
    expect: |
      5509|2|3
      t|757|active
      757|2
      1|3
      1|754|757|committed
      2|755|0|committed
      3|756|0|aborted
  - name: "vacuum.txt has the cutoff and the dead row it left"
    run: cd /home/learner/lab/sn-t3 && test -s vacuum.txt && cat vacuum.txt
    expect: |
      tuples: 1 removed, 2 remain, 1 are dead but not yet removable
      removable cutoff: 757, which was 1 XIDs old when operation ended
      1|1|754|757
      2|1|755|0
      1
      tuples: 1 removed, 1 remain, 0 are dead but not yet removable
      removable cutoff: 758, which was 0 XIDs old when operation ended
      1|0|
      2|1|755
      1
  - name: "export.txt has the exported snapshot adopted"
    run: cd /home/learner/lab/sn-t3 && test -s export.txt && cat export.txt
    expect: |
      the snapshot directory holds 0 files
      <the exported name>
      <the same name as a file>
      BEGIN
      SET
      1
      758:758:
      COMMIT
      2|759:759:
      1
      and now the directory holds 0 files
  - name: "engines.txt has the read view and the two SQLite modes"
    run: cd /home/learner/lab/sn-t3 && test -s engines.txt && cat engines.txt
    expect: |
      the undo tablespaces are 2 and the level is REPEATABLE-READ
      RUNNING REPEATABLE READ 1 0
      TRANSACTIONS
      ------------
      Trx id counter N
      Purge done for trx's n:o < N undo n:o < N state: running but idle
      History list length N
      tables named after a snapshot or a read view 0
      trx_active_transactions transaction disabled
      trx_rseg_history_len transaction enabled
      tables of mine left 0
      wal
      the reader sees 2
      the other connection committed
      the reader still sees 2
      after its own commit it sees 3
      the journal mode is delete
      the reader sees 2
      Error: stepping, database is locked (5)
      the writer exited with 5
      the reader still sees 2
      the data version is 2
      and now it is 3
      s.db
      s.db-shm
      s.db-wal
      0|0|0
      ok
      postgres|a snapshot of three numbers|old row versions in the heap
      mysql|a read view|old versions in the undo log
      sqlite|the file as of its first read|the log and one writer
```
