---
id: snapshots-and-visibility
title: "Snapshots and visibility"
summary: "The previous lesson left a page with several versions of one row on it. This one is about how a reader decides which of them it is allowed to see. A snapshot turns out to be three small numbers, and visibility is three questions asked about a version against them. The lesson takes a snapshot apart, stores one in a table and asks it about a transaction that committed afterwards, shows that a transaction which only reads has no id at all, watches the first reader after a commit pay for the check and write the answer back into the page, and reads the map that lets whole pages be skipped and an index-only scan avoid the table. It ends on MySQL, where the read view can be taken at the begin if you ask for it, and SQLite, where a reader simply gets the file as it was."
minutes: 50
objectives:
  - Take a snapshot apart into its oldest running id, its cut-off and its in-progress list
  - Explain why a running transaction can be missing from the in-progress list
  - Ask whether a particular transaction is visible in a particular snapshot, and get an answer
  - Show that a transaction which only reads is assigned no id, and say what it holds instead
  - Tell the three answers the commit log gives about a transaction apart
  - Watch a snapshot be taken once per statement at one level and once per transaction at another
  - Explain hint bits and the visibility map, and what an index-only scan needs from them
  - Say how the other two engines decide the same question
sources:
  - title: "PostgreSQL transaction id functions"
    url: https://www.postgresql.org/docs/18/functions-info.html#FUNCTIONS-PG-SNAPSHOT
  - title: "PostgreSQL visibility map"
    url: https://www.postgresql.org/docs/18/storage-vm.html
resources:
  - kind: reference
    title: "PostgreSQL pg_visibility"
    url: https://www.postgresql.org/docs/18/pgvisibility.html
  - kind: reference
    title: "MySQL consistent reads"
    url: https://dev.mysql.com/doc/refman/8.4/en/innodb-consistent-read.html
  - kind: reference
    title: "SQLite write-ahead logging"
    url: https://www.sqlite.org/wal.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

The previous lesson left a page with three versions of one row on it, two of them dead. A query against that table returned one row. Nothing in the query said which version to use, and the table did not say either - both facts were on the page, and something in between decided.

That something is a snapshot. Every statement has one, it is taken at a particular instant, and it is small enough to print.

```console runnable
$ mkdir -p /home/learner/lab/sv-lab && cd /home/learner/lab/sv-lab && psql -q -tA -c "drop table if exists sv_a" -c "create table sv_a (id int primary key, s text) with (autovacuum_enabled = off)" -c "insert into sv_a values (1, 'a')" -c "select count(*) from sv_a" 2>/dev/null
1
```

## A snapshot is three numbers and a list

The function that returns the current one gives a value with three parts separated by colons. The parts are a transaction id, another transaction id, and a list which is usually empty, so the printed form often ends in a colon with nothing after it.

```console runnable
$ psql -tAc "select pg_current_snapshot()::text ~ '^[0-9]+:[0-9]+:' as three_parts_separated_by_colons"
t
```

The actual numbers are different on every server and every run, which is why the check above is a pattern rather than a value. There are three functions for taking the value apart: one for the first number, one for the second, and one that returns the list as rows.

```console runnable
$ psql -tA -F'|' -c "select pg_snapshot_xmin(pg_current_snapshot()) = pg_snapshot_xmax(pg_current_snapshot()) as nothing_running, (select count(*) from pg_snapshot_xip(pg_current_snapshot())) as listed"
t|0
```

On an idle server the first two are equal and the list is empty, which is the snapshot saying there is nothing in flight. The three parts mean:

- `xmin` is the oldest transaction still running. Anything older than this has finished one way or the other.
- `xmax` is the cut-off. Transactions with this id or higher had not finished when the snapshot was taken, so they are invisible, and nothing needs to be recorded about them individually.
- the in-progress list holds the transactions below the cut-off that were still running.

The third part catches people out, because a transaction can be running and not be in the list. If it is at or above the cut-off it is already invisible by being above the cut-off, so there is nothing to list.

```console runnable
$ cd /home/learner/lab/sv-lab && ( printf "BEGIN;\ninsert into sv_a values (50, 'long');\nselect pg_sleep(6);\nROLLBACK;\n" | psql -q > /dev/null 2>&1 ) & until psql -tAc "select count(*) from pg_stat_activity where backend_xid is not null" | grep -qx 1; do sleep 0.1; done; printf "one writer running, listed: "; psql -tAc "select count(*) from pg_snapshot_xip(pg_current_snapshot())"; psql -q -c "insert into sv_a values (60, 'quick')"; printf "and after a second one committed: "; psql -tAc "select count(*) from pg_snapshot_xip(pg_current_snapshot())"; wait
one writer running, listed: 0
and after a second one committed: 1
```

One long writer is started and waited for, and while it is sitting in its transaction the in-progress list is empty. Its id is the newest one issued, so it is at the cut-off rather than below it. Then a second transaction runs and commits, which moves the cut-off past both of them, and now the first one is below the cut-off and still running, so it has to be listed by name.

That is the whole purpose of the list. The cut-off handles everything issued after the snapshot in one stroke, and the list handles the holes - the transactions that were issued before the cut-off and had not finished.

The long writer rolled back, so the table is back to two rows, the one it started with and the one the quick transaction added.

```console runnable
$ psql -tAc "select count(*) from sv_a"
2
```

## A transaction that only reads has no id

Transaction ids are a finite resource and the counter behind them is the subject of a later lesson in this module. The server does not spend one unless it has to, and reading does not require one.

```console runnable
$ psql -tAc "select pg_current_xact_id_if_assigned() is null as no_id_yet"
t
```

The function with the longer name returns nothing when the current transaction has not been given an id. The one from the previous lesson, without the suffix, assigns an id if there is not one already, which is why using it to ask the question would always answer yes. Watch an id appear the moment the transaction writes something.

```console runnable
$ psql -q -tA -c "BEGIN" -c "select pg_current_xact_id_if_assigned() is null as before_the_write" -c "create temp table sv_t (n int)" -c "select pg_current_xact_id_if_assigned() is null as after_the_write" -c "COMMIT"
t
f
```

Before the write there is no id, and after it there is. A session in that first state is not invisible to the server, though. It still holds a snapshot, and the activity view reports both facts in separate columns.

```console runnable
$ psql -tA -F'|' -c "select backend_xid is null as holds_no_id, backend_xmin is not null as holds_a_horizon from pg_stat_activity where pid = pg_backend_pid()"
t|t
```

No id and a horizon. The second column is the oldest transaction this session's snapshot still needs to be able to see, and it is the single most useful column on that view for the questions in [[isolation-levels]] about what a long transaction costs. The last lesson of this module is about nothing else.

## The three answers about a transaction

A snapshot by itself cannot decide anything, because it only says which ids were running. Whether a version is visible also depends on whether the transaction that wrote it committed or aborted, and that is recorded in the commit log, which has a function of its own. Capture the id of a transaction that commits, and ask about it afterwards.

```console runnable
$ cd /home/learner/lab/sv-lab && psql -tAc "select pg_current_xact_id()" > done.txt && psql -tAc "select pg_xact_status('$(cat done.txt)'::xid8)"
committed
```

The id goes into a file because it cannot go into a table - a transaction that rolls back takes its own writes with it, and the next thing to ask about is exactly that case.

```console runnable
$ cd /home/learner/lab/sv-lab && psql -tAc "BEGIN; select pg_current_xact_id(); ROLLBACK;" | sed -n '2p' > rolled.txt && psql -tAc "select pg_xact_status('$(cat rolled.txt)'::xid8)"
aborted
```

And the third answer, asked about the transaction doing the asking.

```console runnable
$ psql -tAc "select pg_xact_status(pg_current_xact_id())"
in progress
```

Committed, aborted, in progress. Those three answers plus the snapshot are everything a reader needs: a version is visible if the transaction in its `xmin` committed and was not running when the snapshot was taken, and if whatever is in its `xmax` has not committed or is itself invisible. The previous lesson's flag bits are a cache of exactly these answers, which is the subject of a later section here.

## Asking the question directly

The rule does not have to be applied by hand. There is a function that takes a transaction id and a snapshot and answers the visibility question, and because a snapshot is a value with a type, one can be saved and used later. Save a snapshot, then run a transaction that commits after it.

```console runnable
$ cd /home/learner/lab/sv-lab && psql -tAc "select pg_current_snapshot()" > snap.txt && psql -tAc "select pg_current_xact_id()" > later.txt && echo saved
saved
```

```console runnable
$ cd /home/learner/lab/sv-lab && psql -tA -F'|' -c "select pg_visible_in_snapshot('$(cat later.txt)'::xid8, '$(cat snap.txt)'::pg_snapshot) as in_the_saved_one, pg_visible_in_snapshot('$(cat later.txt)'::xid8, pg_current_snapshot()) as in_a_fresh_one"
f|t
```

The same transaction, the same question, two different snapshots, two different answers. In the snapshot taken before it, it does not exist; in one taken now, it has committed and is visible. That is a repeatable read transaction and a read committed one, reduced to a single boolean each, and it is worth keeping in mind that nothing about the row is involved - the whole decision is about a transaction id and a snapshot.

One more case, which is the easiest to get wrong by reasoning about it.

```console runnable
$ psql -tAc "select pg_visible_in_snapshot(pg_current_xact_id(), pg_current_snapshot()) as can_i_see_myself"
f
```

A transaction is not visible in its own snapshot, because its id is at the cut-off. That is not a contradiction of the fact that a transaction can see its own uncommitted writes - that part is handled separately, by the command ids of the previous lesson, and not by the snapshot at all.

## One snapshot per statement, or one per transaction

The levels of [[isolation-levels]] are entirely a question of when the snapshot is taken. Now that a snapshot can be stored and compared, that can be shown directly rather than inferred from which rows came back. Here is a table to park one in.

```console runnable
$ psql -q -tA -c "drop table if exists sv_s" -c "create table sv_s (k text primary key, snap pg_snapshot)" -c "select count(*) from sv_s" 2>/dev/null
0
```

The transaction below stores its snapshot, waits four seconds while another session commits, and then compares the snapshot it has now against the one it stored.

```console runnable
$ ( sleep 2; psql -q -c "insert into sv_a values (2, 'b')" ) & psql -q -tA -c "BEGIN ISOLATION LEVEL READ COMMITTED" -c "insert into sv_s values ('one', pg_current_snapshot()) on conflict (k) do update set snap = excluded.snap" -c "select pg_sleep(4)" -c "select pg_current_snapshot()::text = (select snap::text from sv_s where k = 'one') as same_snapshot_as_before_the_wait" -c "COMMIT"; wait
f
```

Different. At the default level each statement takes its own snapshot, so the second half of the transaction is reading the database at a later instant than the first half. Change one word.

```console runnable
$ ( sleep 2; psql -q -c "insert into sv_a values (3, 'c')" ) & psql -q -tA -c "BEGIN ISOLATION LEVEL REPEATABLE READ" -c "insert into sv_s values ('two', pg_current_snapshot()) on conflict (k) do update set snap = excluded.snap" -c "select pg_sleep(4)" -c "select pg_current_snapshot()::text = (select snap::text from sv_s where k = 'two') as same_snapshot_as_before_the_wait" -c "COMMIT"; wait
t
```

Identical, with another session having committed in the middle of it. Every lesson in the previous module about repeatable read rests on this one comparison, and this is the comparison rather than a consequence of it. The comparison is on the text because two snapshot values have no equality operator of their own, which is a gap in the type rather than a statement about snapshots.

## The first reader pays

Deciding visibility means looking a transaction id up in the commit log, which is a lookup outside the page. Doing it for every row of every scan would be expensive, so the answer is written back into the row header the first time it is worked out. Those cached answers are the flag bits of the previous lesson, and they are called hint bits. Install the page reader and make a row nobody has read yet.

```console runnable
$ psql -q -tA -c "drop extension if exists pageinspect cascade" -c "create extension pageinspect" -c "select extname from pg_extension where extname = 'pageinspect'" 2>/dev/null
pageinspect
```

```console runnable
$ psql -q -tA -c "drop table if exists sv_h" -c "create table sv_h (id int) with (autovacuum_enabled = off)" -c "insert into sv_h values (1)" -c "select 'inserted and not read yet'" 2>/dev/null
inserted and not read yet
```

The bit worth 256 in the flag word is the one that says the transaction in `xmin` is known to have committed. The insert has committed, so the fact is true, but nobody has looked it up and written it down.

```console runnable
$ psql -tAc "select (t_infomask & 256) <> 0 as xmin_known_committed from heap_page_items(get_raw_page('sv_h', 0))"
f
```

Reading the raw page does not count as reading the row, because it does not perform any visibility check - it hands over the bytes. Now read the row properly.

```console runnable
$ psql -tAc "select count(*) from sv_h"
1
```

```console runnable
$ psql -tAc "select (t_infomask & 256) <> 0 as xmin_known_committed from heap_page_items(get_raw_page('sv_h', 0))"
t
```

That select did the commit log lookup and wrote the answer into the page, which has two consequences worth knowing. The first is that the first query to touch freshly written data is slower than the ones after it, which makes a benchmark whose first run is the slow one perfectly normal. The second is that a plain SELECT can dirty pages and therefore cause writes, which surprises people who expect reads to be free, and is one of the reasons a read-only workload can still produce write traffic.

## The map that lets a page be skipped

Hint bits save a lookup per row. The next saving is per page: if every version on a page is visible to every possible snapshot, a vacuum can be told to skip the page entirely, and some scans can avoid visiting it at all. That is recorded in a separate small file called the visibility map, two bits per page, and there is an extension for reading it.

```console runnable
$ psql -q -tA -c "drop extension if exists pg_visibility cascade" -c "create extension pg_visibility" -c "select extname from pg_extension where extname = 'pg_visibility'" 2>/dev/null
pg_visibility
```

```console runnable
$ psql -q -tA -c "drop table if exists sv_v" -c "create table sv_v (id int primary key, n int) with (autovacuum_enabled = off)" -c "insert into sv_v select g, g from generate_series(1, 1000) g" -c "select count(*) from sv_v" 2>/dev/null
1000
```

```console runnable
$ psql -tA -F'|' -c "select count(*) as pages, count(*) filter (where all_visible) as all_visible, count(*) filter (where all_frozen) as all_frozen from pg_visibility_map('sv_v')"
5|0|0
```

Five pages and not one of them marked, although every row on them is visible to everybody. The marking is not done by the writer or the reader. It is done by vacuum.

```console runnable
$ psql -q -c "vacuum sv_v" && psql -tA -F'|' -c "select count(*) as pages, count(*) filter (where all_visible) as all_visible, count(*) filter (where all_frozen) as all_frozen from pg_visibility_map('sv_v')"
5|5|0
```

All five now marked as all-visible, and none as all-frozen, which is the second bit and a stronger claim - not merely visible to everyone now, but containing nothing that could ever need a commit log lookup again. That one is set by the form of vacuum that freezes, which is the subject of the wraparound lesson later in this module.

```console runnable
$ psql -q -c "vacuum freeze sv_v" && psql -tA -F'|' -c "select count(*) as pages, count(*) filter (where all_visible) as all_visible, count(*) filter (where all_frozen) as all_frozen from pg_visibility_map('sv_v')"
5|5|5
```

## What an index-only scan needs

An index holds the indexed columns and a position for each entry. If a query only asks for columns the index holds, the table never has to be read - except that the index entry says nothing about whether its row is visible to this snapshot, so normally the row has to be visited anyway to find out. The all-visible bit is what removes that need. With every page marked, a query over an indexed column can be answered from the index alone, which [[indexes]] takes up in detail.

```console runnable
$ psql -q -tAc "set enable_bitmapscan = off; set enable_seqscan = off; explain (analyze, costs off, timing off, summary off, buffers off) select count(id) from sv_v where id between 1 and 500"
Aggregate (actual rows=1.00 loops=1)
  ->  Index Only Scan using sv_v_pkey on sv_v (actual rows=500.00 loops=1)
        Index Cond: ((id >= 1) AND (id <= 500))
        Heap Fetches: 0
        Index Searches: 1
```

Five hundred rows counted and the table not read once, which is what the last-but-one line reports. The two settings in front of the query are there to stop the planner choosing a different scan on a table this small; they are not part of the point. Now update a single row.

```console runnable
$ psql -q -c "update sv_v set n = n + 1 where id = 1" && psql -tA -F'|' -c "select count(*) as pages, count(*) filter (where all_visible) as all_visible from pg_visibility_map('sv_v')"
5|3
```

One row updated and two pages lost their bit - the page the old version is on, and the page the new version went to. And the same query now has to visit the table.

```console runnable
$ psql -q -tAc "set enable_bitmapscan = off; set enable_seqscan = off; explain (analyze, costs off, timing off, summary off, buffers off) select count(id) from sv_v where id between 1 and 500"
Aggregate (actual rows=1.00 loops=1)
  ->  Index Only Scan using sv_v_pkey on sv_v (actual rows=500.00 loops=1)
        Index Cond: ((id >= 1) AND (id <= 500))
        Heap Fetches: 227
        Index Searches: 1
```

Two hundred and twenty-seven heap fetches for one updated row. The scan is still called an index-only scan - the name describes what it tried to do - and every row it wanted that happens to live on one of the two unmarked pages had to be looked up in the table to check its visibility. That is why this number is the one to look at when an index-only scan is slower than expected, and why the fix is usually vacuum rather than anything to do with the query.

```console runnable
$ psql -q -c "vacuum sv_v" && psql -q -tAc "set enable_bitmapscan = off; set enable_seqscan = off; explain (analyze, costs off, timing off, summary off, buffers off) select count(id) from sv_v where id between 1 and 500" | grep -i "heap fetches"
        Heap Fetches: 0
```

## MySQL calls it a read view, and will take it early if asked

InnoDB does the same job with the same shape of answer - a list of transactions whose writes this reader must not see - and calls it a read view. It is not exposed as a value, so there is no equivalent of printing it, but when it is taken is both visible and adjustable, and that is the part that matters.

```console runnable
$ mysql learner -N -B -e "drop table if exists sv_m; create table sv_m (id int primary key) engine=innodb; insert into sv_m values (1); select count(*) from sv_m"
1
```

```console runnable
$ mysql learner -N -B -e "select @@transaction_isolation as level"
REPEATABLE-READ
```

The default level is the one that holds a single read view for the whole transaction, as the previous module's lesson on choosing a level set out. But the view is created by the first read, not by the begin, and a transaction that begins and then waits before reading sees whatever committed during the wait.

```console runnable
$ ( sleep 2; mysql learner -N -B -e "insert into sv_m values (2)" ) & mysql learner -N -B -e "START TRANSACTION; select sleep(4) as waited; select count(*) as rows_seen from sv_m; COMMIT"; wait
0
2
```

Two rows, from a transaction that began when there was one. The sleep returning zero is just that function reporting success. The row inserted two seconds in is visible because the read view was not created until the count ran, by which time the insert had committed. Now ask for the view to be taken at the begin instead.

```console runnable
$ mysql learner -N -B -e "delete from sv_m where id = 2; select count(*) from sv_m"
1
```

```console runnable
$ ( sleep 2; mysql learner -N -B -e "insert into sv_m values (2)" ) & mysql learner -N -B -e "START TRANSACTION WITH CONSISTENT SNAPSHOT; select sleep(4) as waited; select count(*) as rows_seen from sv_m; COMMIT"; wait
0
1
```

One row. Four extra words on the begin, and the transaction's view of the database is fixed at the instant it started rather than at its first read. PostgreSQL has no equivalent, because its snapshot is taken by the first query and there is no way to take it earlier; the practical consequence in both engines is the same, which is that a transaction opened early and read late is reading the database as of the read, and that is the version of the fact worth remembering.

The transaction list does show the level each transaction is running at, which is the one piece of this that can be inspected.

```console runnable
$ mysql learner -N -B -e "delete from sv_m where id = 2; START TRANSACTION; select count(*) as rows_now from sv_m; select concat(trx_state, ' at ', trx_isolation_level) from information_schema.innodb_trx; COMMIT"
1
RUNNING at REPEATABLE READ
```

## SQLite gives a reader the file as it was

There is no snapshot to print here and no transaction ids to compare, because there are no old versions to choose between. What there is instead is a reader that holds the file still. In write-ahead logging mode a writer can work while a reader is reading, and the reader goes on seeing the database as it was when it started.

```console runnable
$ cd /home/learner/lab/sv-lab && rm -f sv.db sv.db-wal sv.db-shm && sqlite3 sv.db "pragma journal_mode=wal; create table t (id integer primary key); insert into t select value from generate_series(1, 10); select count(*) from t;"
wal
10
```

The demonstration needs a second process to write while the first is inside its transaction, and the command line can run one for us with its shell meta-command. The script it runs is one line.

```console runnable
$ cd /home/learner/lab/sv-lab && printf 'sqlite3 sv.db "insert into t values (99)"\n' > ins.sh && sqlite3 sv.db -cmd "BEGIN" -cmd "select count(*) from t" -cmd ".shell sh ins.sh" "select count(*) from t"
10
10
```

Ten before the other process inserted and ten after, from inside one transaction that began with a read. That is the whole of this engine's visibility story: the reader's position in the file is fixed by its first read, the writer appends to the log, and the two do not interfere. The insert really did happen, as the next connection sees.

```console runnable
$ cd /home/learner/lab/sv-lab && sqlite3 sv.db "select count(*) from t"
11
```

The nearest thing to an inspectable snapshot is a counter which tells a connection that somebody else has committed since it last looked.

```console runnable
$ cd /home/learner/lab/sv-lab && sqlite3 sv.db "pragma data_version"
2
```

That is enough for a cache to know it must re-read, and nothing like enough to decide which of several versions of a row to use, because the question never arises. One copy, one writer, and a reader that is either looking at the file as it was or waiting - which is why the price this engine pays is the refusal described in [[transactions]], where a transaction that read first and tries to write later can simply be told no.

```quiz
id: sv-three-parts
question: "What are the three parts of a snapshot?"
options:
  - text: The oldest transaction still running, a cut-off above which everything is invisible, and the list of transactions below the cut-off that were still running
    correct: true
  - text: The first and last transaction ids the server has issued, and the list of ones that aborted
    correct: false
  - text: The time the snapshot was taken, the isolation level, and the list of tables it covers
    correct: false
  - text: The oldest and newest visible row versions, and the list of pages they are on
    correct: false
explain: "Which is why it prints as two numbers and an often-empty list. The cut-off disposes of everything issued after the snapshot in one stroke, and the list handles the holes below it."
```

```quiz
id: sv-missing-from-the-list
question: "A transaction is running and its id is not in another snapshot's in-progress list. How?"
options:
  - text: Its id is at or above the cut-off, so it is already invisible and does not need listing
    correct: true
  - text: The list only holds transactions that have written something
    correct: false
  - text: The list is capped in size and older entries are dropped
    correct: false
  - text: It has not been given an id yet
    correct: false
explain: "The list is for transactions below the cut-off, which are the ones the cut-off alone would wrongly treat as finished. Start a second transaction and commit it, and the cut-off moves past the first one, which then has to be named."
```

```quiz
id: sv-no-id
question: "A session has run only SELECTs. What does the activity view show for it?"
options:
  - text: No transaction id, but a horizon - the oldest transaction its snapshot still needs to see
    correct: true
  - text: Both a transaction id and a horizon
    correct: false
  - text: Neither, because a reader is invisible to the server
    correct: false
  - text: A transaction id but no horizon
    correct: false
explain: "Ids are spent only on transactions that write. The horizon is the column that matters for the cost of a long transaction, and it is set whether or not an id was ever assigned."
```

```quiz
id: sv-xact-status
question: "What are the three answers the commit log gives about a transaction id?"
options:
  - text: Committed, aborted, in progress
    correct: true
  - text: Visible, invisible, unknown
    correct: false
  - text: Running, waiting, finished
    correct: false
  - text: Committed, rolled back, frozen
    correct: false
explain: "The snapshot says which ids were running; the commit log says how the finished ones ended. Visibility needs both, and the row header caches the result so the lookup happens once."
```

```quiz
id: sv-own-snapshot
question: "Why is a transaction's own id not visible in its own snapshot?"
options:
  - text: Its id is at the cut-off, and its own uncommitted writes are made visible to it by a separate mechanism rather than by the snapshot
    correct: true
  - text: Because the snapshot was taken before the transaction began
    correct: false
  - text: Because it has not committed, so no rule can make it visible
    correct: false
  - text: Because the function ignores the current transaction by design
    correct: false
explain: "The command ids of the previous lesson do that job. Expecting the snapshot to answer the question leads to the conclusion that a transaction cannot read its own writes, which it plainly can."
```

```quiz
id: sv-when-taken
question: "What exactly differs between a read committed transaction and a repeatable read one?"
options:
  - text: A snapshot is taken for every statement at the first level and once for the transaction at the second
    correct: true
  - text: The second takes more locks
    correct: false
  - text: The second re-reads rows to check they have not changed
    correct: false
  - text: The second keeps a copy of every row it has read
    correct: false
explain: "Storing a snapshot in a table and comparing it after a wait shows it as one boolean. Everything the previous module said about repeatable read follows from that comparison."
```

```quiz
id: sv-hint-bits
question: "Why can a plain SELECT cause writes?"
options:
  - text: It works out whether each version's transaction committed and caches the answer in the row header, which dirties the page
    correct: true
  - text: It updates the statistics for the planner
    correct: false
  - text: It writes its snapshot to disk so other sessions can see it
    correct: false
  - text: It extends the write-ahead log with a record of the read
    correct: false
explain: "Which is also why the first query over freshly written data is slower than the ones after it. A read-only workload producing write traffic is normal, not a sign of something misconfigured."
```

```quiz
id: sv-index-only
question: "An index-only scan over five hundred rows reports two hundred and twenty-seven heap fetches after one row was updated. Why?"
options:
  - text: The update cleared the all-visible bit on the pages it touched, so every wanted row on those pages had to be visited to check its visibility
    correct: true
  - text: The index became stale and the planner fell back to reading the table
    correct: false
  - text: The scan had to read the table to get the column it was counting
    correct: false
  - text: The updated row's new version was on a page the index did not cover
    correct: false
explain: "The name describes the intent, not a guarantee. This is the number to look at when such a scan is slower than expected, and the fix is vacuum rather than anything about the query."
```

```quiz
id: sv-other-engines
question: "How do the other two engines decide what a reader sees?"
options:
  - text: InnoDB builds a read view, created by the first read unless the begin asks for it immediately, and SQLite fixes a reader at its first read because there is only one copy
    correct: true
  - text: Both expose a snapshot value that can be stored and compared
    correct: false
  - text: InnoDB takes its read view at the begin, and SQLite takes one per statement
    correct: false
  - text: Both decide per statement and neither can be changed
    correct: false
explain: "The portable lesson is that a transaction opened early and read late reads the database as of the read. The four extra words on a MySQL begin are the only way any of the three engines takes its view earlier."
```

```mistakes
- mistake: Reading a printed snapshot and expecting the numbers to mean something elsewhere.
  fix: They are ids from this server's counter. Compare them, ask a function about them, or print a pattern - never a value.
- mistake: Treating an empty in-progress list as proof that nothing else is running.
  fix: A transaction at or above the cut-off is invisible without being listed. The list only holds the ones below it.
- mistake: Using the function that assigns an id to ask whether an id has been assigned.
  fix: It assigns one, so the answer is always yes. The longer name is the one that answers without changing anything.
- mistake: Assuming a session with no transaction id costs nothing.
  fix: It still holds a horizon, and that is what stops vacuum. The id and the horizon are different columns for a reason.
- mistake: Expecting a transaction to find itself visible in its own snapshot.
  fix: Its id is at the cut-off. Its own writes are visible to it through the command ids, not through the snapshot.
- mistake: Explaining the isolation levels as different locking.
  fix: At these two levels it is purely when the snapshot is taken. Store one and compare it after a wait and the whole difference is one boolean.
- mistake: Believing reads never write.
  fix: The first reader of newly written rows caches the commit decision in the page. A read-only workload can produce write traffic for that reason alone.
- mistake: Reading a raw page and concluding the row has not been read yet because no bit is set.
  fix: That is the right conclusion here, but only because reading the raw page performs no visibility check itself. Any ordinary query over the table would have set the bit.
- mistake: Trusting the name of an index-only scan.
  fix: It visits the table for any row on a page that is not marked all-visible. The heap fetch count is the only thing that says whether it really avoided the table.
- mistake: Opening a MySQL transaction early and assuming its view of the data is fixed from that moment.
  fix: The read view is created by the first read. Four extra words on the begin make it immediate; without them a long gap before the first read is a gap in which other sessions commit.
```

## Practice

```task
id: xs-take-a-snapshot-apart
title: Take a snapshot apart and ask it a question
goal: |
  Work in `/home/learner/lab/sv-lab/one`. The table `sv_x (id int primary key, s text)` exists with one
  row in it, and nothing else is running on the server.

  Record whether the snapshot's oldest-running id equals its cut-off and how many ids its in-progress
  list holds, as the two values separated by a pipe.

  Then save a snapshot to a file, run a transaction that commits afterwards and save its id, and record
  whether that id is visible in the saved snapshot and whether it is visible in a snapshot taken now,
  again as two values separated by a pipe.

  Then record what the commit log says about that committed transaction and about one that rolls back,
  one answer per line in that order.

  Finally record whether this session holds a transaction id and whether it holds a horizon, as two
  values separated by a pipe.

  Write four files:

  - `parts.txt`: one line, the two values from taking the snapshot apart.
  - `both.txt`: one line, the two visibility answers.
  - `status.txt`: two lines, the committed answer then the aborted one.
  - `session.txt`: one line, whether an id is held and whether a horizon is held.
folder: /home/learner/lab/sv-lab/one
setup: |
  mkdir -p /home/learner/lab/sv-lab/one
  rm -f /home/learner/lab/sv-lab/one/*.txt
  psql -q -c "drop table if exists sv_x" -c "create table sv_x (id int primary key, s text)" -c "insert into sv_x values (1, 'a')"
hints:
  - 'There are three functions for taking a snapshot apart, two returning an id and one returning the list as rows.'
  - 'An id that must survive a rollback cannot be stored in a table, and a file can be read back into a query by the shell.'
  - 'The column for the id and the column for the horizon are two different columns on the activity view, and the session can find its own row by its backend pid.'
checks:
  - name: Nothing running and nothing listed
    run: cd /home/learner/lab/sv-lab/one && test -s parts.txt && cat parts.txt
    expect: |
      t|0
  - name: Invisible in the saved snapshot and visible in a fresh one
    run: cd /home/learner/lab/sv-lab/one && test -s both.txt && cat both.txt
    expect: |
      f|t
  - name: The commit log gives both answers
    run: cd /home/learner/lab/sv-lab/one && test -s status.txt && cat status.txt
    expect: |
      committed
      aborted
  - name: No id, but a horizon
    run: cd /home/learner/lab/sv-lab/one && test -s session.txt && cat session.txt
    expect: |
      t|t
solution: |
  cd /home/learner/lab/sv-lab/one
  psql -tA -F '|' -c "select pg_snapshot_xmin(pg_current_snapshot()) = pg_snapshot_xmax(pg_current_snapshot()), (select count(*) from pg_snapshot_xip(pg_current_snapshot()))" > parts.txt
  psql -tAc "select pg_current_snapshot()" > snap.txt
  psql -tAc "select pg_current_xact_id()" > later.txt
  psql -tA -F '|' -c "select pg_visible_in_snapshot('$(cat later.txt)'::xid8, '$(cat snap.txt)'::pg_snapshot), pg_visible_in_snapshot('$(cat later.txt)'::xid8, pg_current_snapshot())" > both.txt
  psql -tAc "select pg_xact_status('$(cat later.txt)'::xid8)" > status.txt
  psql -tAc "BEGIN; select pg_current_xact_id(); ROLLBACK;" | sed -n '2p' > rolled.txt
  psql -tAc "select pg_xact_status('$(cat rolled.txt)'::xid8)" >> status.txt
  psql -tA -F '|' -c "select backend_xid is null, backend_xmin is not null from pg_stat_activity where pid = pg_backend_pid()" > session.txt
  cat parts.txt both.txt status.txt session.txt
```

```task
id: xs-when-the-snapshot-is-taken
title: When the snapshot is taken
goal: |
  Work in `/home/learner/lab/sv-lab/two`. The table `sv_z (id int primary key)` holds one row, the table
  `sv_y (k text primary key, snap pg_snapshot)` is empty and is there to park a snapshot in, and the
  MySQL table `sv_n (id int primary key)` holds one row.

  Run a transaction at read committed which stores its snapshot, waits four seconds while another
  session commits an insert, and then records whether the snapshot it has at that point is the one it
  stored. Then run the same transaction at repeatable read and record the same thing.

  Then show the in-progress list filling. Start a writing transaction that stays open, record how many
  ids the list holds while it is the newest transaction, commit a second transaction, and record how
  many the list holds then, one number per line.

  Finally do the MySQL half. Record how many rows a transaction sees when it begins, waits four seconds
  while another session inserts, and then counts; then record the same for a transaction that asks for
  its view to be taken at the begin. One number per line, the plain begin first.

  Write four files:

  - `rc.txt`: one line, the comparison at read committed.
  - `rr.txt`: one line, the comparison at repeatable read.
  - `listed.txt`: two lines, the list size before and after a second transaction committed.
  - `mysql.txt`: two lines, the row counts from the two kinds of MySQL begin.
folder: /home/learner/lab/sv-lab/two
setup: |
  mkdir -p /home/learner/lab/sv-lab/two
  rm -f /home/learner/lab/sv-lab/two/*.txt
  psql -q -c "drop table if exists sv_z" -c "create table sv_z (id int primary key)" -c "insert into sv_z values (1)"
  psql -q -c "drop table if exists sv_y" -c "create table sv_y (k text primary key, snap pg_snapshot)"
  mysql learner -N -B -e "drop table if exists sv_n; create table sv_n (id int primary key) engine=innodb; insert into sv_n values (1)"
hints:
  - 'Two snapshot values cannot be compared directly, but their text forms can.'
  - 'A transaction is the newest one until something else commits, and a transaction at or above the cut-off is not listed.'
  - 'MySQL takes its read view at the first read unless the begin asks for it immediately, and the sleep function prints a line of its own that the answer can be separated from.'
checks:
  - name: A new snapshot for every statement at the default level
    run: cd /home/learner/lab/sv-lab/two && test -s rc.txt && cat rc.txt
    expect: |
      f
  - name: One snapshot for the whole transaction one level up
    run: cd /home/learner/lab/sv-lab/two && test -s rr.txt && cat rr.txt
    expect: |
      t
  - name: The running transaction is listed once the cut-off moves past it
    run: cd /home/learner/lab/sv-lab/two && test -s listed.txt && cat listed.txt
    expect: |
      0
      1
  - name: MySQL takes its view at the first read, or at the begin if asked
    run: cd /home/learner/lab/sv-lab/two && test -s mysql.txt && cat mysql.txt
    expect: |
      2
      1
solution: |
  cd /home/learner/lab/sv-lab/two
  ( sleep 2; psql -q -c "insert into sv_z values (2)" ) & psql -q -tA -c "BEGIN ISOLATION LEVEL READ COMMITTED" -c "insert into sv_y values ('one', pg_current_snapshot()) on conflict (k) do update set snap = excluded.snap" -c "select pg_sleep(4)" -c "select pg_current_snapshot()::text = (select snap::text from sv_y where k = 'one')" -c "COMMIT" | grep -v '^$' > rc.txt
  wait
  ( sleep 2; psql -q -c "insert into sv_z values (3)" ) & psql -q -tA -c "BEGIN ISOLATION LEVEL REPEATABLE READ" -c "insert into sv_y values ('two', pg_current_snapshot()) on conflict (k) do update set snap = excluded.snap" -c "select pg_sleep(4)" -c "select pg_current_snapshot()::text = (select snap::text from sv_y where k = 'two')" -c "COMMIT" | grep -v '^$' > rr.txt
  wait
  ( printf "BEGIN;\ninsert into sv_z values (50);\nselect pg_sleep(6);\nROLLBACK;\n" | psql -q > /dev/null 2>&1 ) &
  until psql -tAc "select count(*) from pg_stat_activity where backend_xid is not null" | grep -qx 1; do sleep 0.1; done
  psql -tAc "select count(*) from pg_snapshot_xip(pg_current_snapshot())" > listed.txt
  psql -q -c "insert into sv_z values (60)"
  psql -tAc "select count(*) from pg_snapshot_xip(pg_current_snapshot())" >> listed.txt
  wait
  ( sleep 2; mysql learner -N -B -e "insert into sv_n values (2)" ) & mysql learner -N -B -e "START TRANSACTION; select sleep(4); select count(*) from sv_n; COMMIT" | tail -1 > mysql.txt
  wait
  mysql learner -N -B -e "delete from sv_n where id = 2"
  ( sleep 2; mysql learner -N -B -e "insert into sv_n values (2)" ) & mysql learner -N -B -e "START TRANSACTION WITH CONSISTENT SNAPSHOT; select sleep(4); select count(*) from sv_n; COMMIT" | tail -1 >> mysql.txt
  wait
  cat rc.txt rr.txt listed.txt mysql.txt
```

```task
id: xs-what-the-map-buys
title: The bit that lets the table be skipped
goal: |
  Work in `/home/learner/lab/sv-lab/three`. Both page-reading extensions are installed. The table
  `sv_p (id int)` holds one row that nothing has read yet, and `sv_q (id int primary key, n int)` holds a
  thousand rows, has autovacuum turned off and has never been vacuumed.

  Record whether the bit worth 256 in the first table's row header is set before any query reads that
  table and after one does, one answer per line.

  Then record the second table's visibility map three times - as it is, after an ordinary vacuum, and
  after a vacuum that freezes - as the page count, the number of all-visible pages and the number of
  all-frozen pages separated by pipes, one line per reading.

  Then run an index-only scan over the first five hundred ids and record how many heap fetches it
  reports; update a single row and run it again, recording the number the same way. One number per line.

  Finally record the page count and the number of all-visible pages after that update, separated by a
  pipe.

  Write four files:

  - `hint.txt`: two lines, the bit before a read and after one.
  - `map.txt`: three lines, the three readings of the map.
  - `fetches.txt`: two lines, the heap fetch counts before and after the update.
  - `after.txt`: one line, the page count and all-visible count after the update.
folder: /home/learner/lab/sv-lab/three
setup: |
  mkdir -p /home/learner/lab/sv-lab/three
  rm -f /home/learner/lab/sv-lab/three/*.txt
  psql -q -c "drop extension if exists pageinspect cascade" -c "create extension pageinspect" 2>/dev/null
  psql -q -c "drop extension if exists pg_visibility cascade" -c "create extension pg_visibility" 2>/dev/null
  psql -q -c "drop table if exists sv_p" -c "create table sv_p (id int) with (autovacuum_enabled = off)" -c "insert into sv_p values (1)"
  psql -q -c "drop table if exists sv_q" -c "create table sv_q (id int primary key, n int) with (autovacuum_enabled = off)" -c "insert into sv_q select g, g from generate_series(1, 1000) g"
hints:
  - 'Reading a raw page performs no visibility check, so it does not set the bit, and an ordinary query over the table does.'
  - 'The map function returns one row per page with a boolean column for each of the two bits, which can be counted with a filter.'
  - 'Two planner settings stop the planner choosing another scan on a table this small, and the plan line with the number in it can be picked out by its first words.'
checks:
  - name: The first reader of the row sets the bit
    run: cd /home/learner/lab/sv-lab/three && test -s hint.txt && cat hint.txt
    expect: |
      f
      t
  - name: Vacuum marks the pages, and only the freezing form sets the second bit
    run: cd /home/learner/lab/sv-lab/three && test -s map.txt && cat map.txt
    expect: |
      5|0|0
      5|5|0
      5|5|5
  - name: One updated row costs the scan two hundred and twenty-seven table visits
    run: cd /home/learner/lab/sv-lab/three && test -s fetches.txt && cat fetches.txt
    expect: |
      0
      227
  - name: Two pages lost the bit
    run: cd /home/learner/lab/sv-lab/three && test -s after.txt && cat after.txt
    expect: |
      5|3
solution: |
  cd /home/learner/lab/sv-lab/three
  psql -tAc "select (t_infomask & 256) <> 0 from heap_page_items(get_raw_page('sv_p', 0))" > hint.txt
  psql -tAc "select count(*) from sv_p" > /dev/null
  psql -tAc "select (t_infomask & 256) <> 0 from heap_page_items(get_raw_page('sv_p', 0))" >> hint.txt
  psql -tA -F '|' -c "select count(*), count(*) filter (where all_visible), count(*) filter (where all_frozen) from pg_visibility_map('sv_q')" > map.txt
  psql -q -c "vacuum sv_q"
  psql -tA -F '|' -c "select count(*), count(*) filter (where all_visible), count(*) filter (where all_frozen) from pg_visibility_map('sv_q')" >> map.txt
  psql -q -c "vacuum freeze sv_q"
  psql -tA -F '|' -c "select count(*), count(*) filter (where all_visible), count(*) filter (where all_frozen) from pg_visibility_map('sv_q')" >> map.txt
  psql -q -tAc "set enable_bitmapscan = off; set enable_seqscan = off; explain (analyze, costs off, timing off, summary off, buffers off) select count(id) from sv_q where id between 1 and 500" | awk '/Heap Fetches/ {print $3}' > fetches.txt
  psql -q -c "update sv_q set n = n + 1 where id = 1"
  psql -q -tAc "set enable_bitmapscan = off; set enable_seqscan = off; explain (analyze, costs off, timing off, summary off, buffers off) select count(id) from sv_q where id between 1 and 500" | awk '/Heap Fetches/ {print $3}' >> fetches.txt
  psql -tA -F '|' -c "select count(*), count(*) filter (where all_visible) from pg_visibility_map('sv_q')" > after.txt
  cat hint.txt map.txt fetches.txt after.txt
```
