---
id: row-versions
title: "Row versions"
summary: "An update does not change a row. It writes a second copy of it and leaves the first one on the page, and almost everything in this module follows from that one fact. This lesson reads the six columns every table has and never shows you, watches an update move a row to a new position on the page while the old position stays behind pointing forward at it, reads the page directly to see both copies at once, and separates the update that costs one new copy from the one that also costs a new index entry. It then measures what the copies cost in pages, and ends on MySQL, which keeps its old versions somewhere else entirely, and SQLite, which does not keep them at all."
minutes: 50
objectives:
  - Read the six system columns and say what each one holds
  - Show that the id in xmin is the transaction that wrote the version, by comparing it inside that transaction
  - Watch an update write a new version at a new position and leave the old one pointing forward
  - Read a page directly and see versions a SELECT cannot
  - Tell a heap-only update from one that also writes an index entry, from the flags and from the counters
  - Measure what dead versions cost in pages and what VACUUM does and does not give back
  - Say where the other two engines keep the old version, and what that costs instead
sources:
  - title: "PostgreSQL system columns"
    url: https://www.postgresql.org/docs/18/ddl-system-columns.html
  - title: "PostgreSQL heap-only tuples"
    url: https://www.postgresql.org/docs/18/storage-hot.html
resources:
  - kind: reference
    title: "PostgreSQL pageinspect"
    url: https://www.postgresql.org/docs/18/pageinspect.html
  - kind: reference
    title: "MySQL InnoDB multi-versioning"
    url: https://dev.mysql.com/doc/refman/8.4/en/innodb-multi-versioning.html
  - kind: reference
    title: "SQLite VACUUM"
    url: https://www.sqlite.org/lang_vacuum.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

The previous module, [[isolation-levels]], kept saying that a transaction sees a version of a row, that a write lands on a row whose version moved, that vacuum cannot remove a row some snapshot can still see. All of that assumed something never shown directly, which is that a row in PostgreSQL is not one thing in one place. It is a sequence of copies, each stamped with the transaction that wrote it and the transaction that superseded it, and a reader picks the copy it is allowed to see. Everything here happens inside the transactions of [[transactions]], and the columns below are the raw material those rules work on.

This lesson shows the copies. Everything in the rest of the module - bloat, vacuum, autovacuum, freezing, the horizon - is a consequence of them being there.

```console runnable
$ mkdir -p /home/learner/lab/rv-lab && cd /home/learner/lab/rv-lab && rm -f *.log *.db *.db-wal *.db-shm && psql -q -c "DROP TABLE IF EXISTS rv_t" -c "DROP TABLE IF EXISTS rv_k" -c "DROP TABLE IF EXISTS rv_p" -c "DROP TABLE IF EXISTS rv_q" -c "DROP TABLE IF EXISTS rv_b" -c "DROP TABLE IF EXISTS rv_r" -c "create extension if not exists pageinspect" 2>/dev/null; mysql learner -N -B -e "drop table if exists rv_m" 2>/dev/null; echo ready
ready
```

The extension in that line reads raw pages. It is part of the standard contrib set, it is superuser-only, and nothing in production should depend on it - but it is the only way to see what a SELECT is hiding, which is exactly what this lesson needs.

## Six columns you never asked for

Every table has six columns that no CREATE TABLE statement mentions. They are in the catalogue with negative attribute numbers, which is how the server keeps them out of the way of yours.

```console runnable
$ psql -tA -F '|' -c "select attname, attnum, format_type(atttypid, null) as type from pg_attribute where attrelid = 'pg_class'::regclass and attnum < 0 order by attnum desc"
ctid|-1|tid
xmin|-2|xid
cmin|-3|cid
xmax|-4|xid
cmax|-5|cid
tableoid|-6|oid
```

Six, in a fixed order, the same for every table in every database. Reading them in that order gives the whole model.

`ctid` is where this version of the row physically is - a page number and a position within that page. It is not an identifier, because it changes when the row is updated, which is the first thing this lesson demonstrates.

`xmin` is the id of the transaction that created this version. `xmax` is the id of the transaction that superseded it, or zero if nothing has. Between them they say for which range of transactions this version is the current one, and that is the whole of visibility.

`cmin` and `cmax` are command ids - which statement within the transaction did it. They matter when one transaction writes a row twice.

`tableoid` is which table the row came from, which is only interesting when a query reads several tables at once, as a query against a partitioned table does.

```console runnable
$ psql -q -c "create table rv_t (id int primary key, s text)" && echo created
created
```

## The id in xmin is a transaction you can name

The numbers in `xmin` are different on your machine from mine and different on every run, so printing one proves nothing. Comparing it does. Inside the transaction that writes the row, `xmin` is that transaction's own id.

```console runnable
$ psql -tA -F '|' -c "BEGIN" -c "insert into rv_t values (1, 'a')" -c "select ctid, xmin = pg_current_xact_id()::xid as written_by_me, xmax = '0'::xid as never_superseded, cmin, cmax from rv_t" -c "COMMIT"
BEGIN
INSERT 0 1
(0,1)|t|t|0|0
COMMIT
```

Four facts in one line. The version is at page zero, position one, which is where the first row in a new table goes. Its `xmin` is this transaction's id, so this transaction wrote it. Its `xmax` is zero, so nothing has superseded it. And both command ids are zero, because it was written by the first command of the transaction.

The cast in the middle is worth a note. The function returns the full 64 bit transaction id and `xmin` holds the 32 bit one, so the comparison needs the cast to line them up. The two ids are the same number for the first four billion transactions of a cluster's life, and the longer form is the one to use anywhere a transaction id is stored.

A second insert in the same transaction gets the same `xmin` and the next command id.

```console runnable
$ psql -q -c "truncate rv_t" && psql -tA -F '|' -c "BEGIN" -c "insert into rv_t values (1, 'a')" -c "insert into rv_t values (2, 'b')" -c "select id, ctid, xmin = pg_current_xact_id()::xid as same_xmin, cmin from rv_t order by id" -c "COMMIT"
BEGIN
INSERT 0 1
INSERT 0 1
1|(0,1)|t|0
2|(0,2)|t|1
COMMIT
```

Same transaction, so the same `xmin` for both rows. Different commands, so command ids zero and one. Positions one and two on the same page, in the order they were written.

Written as two separate transactions, the two rows get two different ids. There is no need to print them to see that.

```console runnable
$ psql -q -c "truncate rv_t" -c "insert into rv_t values (1, 'a')" -c "insert into rv_t values (2, 'b')" && psql -tAc "select count(distinct xmin::text) from rv_t"
2
```

The cast to text is not decoration. Transaction ids are compared by age rather than by value, because the counter wraps around, so the type deliberately has no ordering operator and `distinct` has nothing to sort by. This is the first sight of wraparound, which gets a lesson of its own later in the module.

And `tableoid` answers the only question it can.

```console runnable
$ psql -tA -F '|' -c "select id, tableoid::regclass as came_from, ctid from rv_t order by id"
1|rv_t|(0,1)
2|rv_t|(0,2)
```

## An update writes a second copy

Now the fact the module rests on. Watch the `ctid` of a row before and after an update, from inside the updating transaction.

```console runnable
$ psql -tA -F '|' -c "select lp, lp_off, lp_len, lp_flags, t_ctid from heap_page_items(get_raw_page('rv_t', 0)) order by lp"
1|8160|30|1|(0,1)
2|8128|30|1|(0,2)
```

That is the page itself, before anything is updated. `lp` is the line pointer - the position a `ctid` names. `lp_off` is where in the eight kilobyte page the data actually sits, counting from the start, and the two rows are at the far end because a page fills from both ends, pointers from the front and data from the back. `lp_len` is thirty bytes each. `lp_flags` of one means the pointer is in use and points at a real version. And `t_ctid` is the interesting one - each version points at itself, which means it is the newest copy of its row.

```console runnable
$ psql -tA -F '|' -c "BEGIN" -c "update rv_t set s = 'z' where id = 1" -c "select id, ctid, xmin = pg_current_xact_id()::xid as mine from rv_t order by id" -c "select lp, lp_flags, t_ctid from heap_page_items(get_raw_page('rv_t', 0)) order by lp" -c "COMMIT"
BEGIN
UPDATE 1
1|(0,3)|t
2|(0,2)|f
1|1|(0,3)
2|1|(0,2)
3|1|(0,3)
COMMIT
```

Read the two halves against each other and the whole mechanism is there.

The SELECT says row 1 is now at position three and was written by this transaction, and that row 2 is still at position two and was not. Nothing moved row 2, and the update did not change row 1 either - it wrote a new copy of it at the next free position and left the old copy where it was.

The page confirms it from the other side. There are now three line pointers where there were two. Position one, the old copy of row 1, is still in use, but its `t_ctid` no longer points at itself - it points at position three. Position three is the new copy, and it points at itself. So the page holds a chain, and following it from any old version arrives at the current one.

After the commit, a SELECT and the page disagree about how many rows there are.

```console runnable
$ psql -tAc "select count(*) from rv_t"
2
```

```console runnable
$ psql -tAc "select count(*) from heap_page_items(get_raw_page('rv_t', 0))"
3
```

Two rows, three versions. The third is the superseded copy of row 1, which is still occupying space and will go on doing so until vacuum reaches it. That difference, between what a query counts and what the file holds, is bloat, and the whole of the next few lessons is about measuring it and keeping it small.

## The flags say which copy is which

The two numbers that decide visibility are not read directly by the server on every access. A set of flag bits caches what it has already worked out, and pageinspect can decode them.

```console runnable
$ psql -tA -F '|' -c "select lp, t_ctid, f.raw_flags from heap_page_items(get_raw_page('rv_t', 0)), heap_tuple_infomask_flags(t_infomask, t_infomask2) f order by lp"
1|(0,3)|{HEAP_HASVARWIDTH,HEAP_XMIN_COMMITTED,HEAP_XMAX_COMMITTED,HEAP_HOT_UPDATED}
2|(0,2)|{HEAP_HASVARWIDTH,HEAP_XMIN_COMMITTED,HEAP_XMAX_INVALID}
3|(0,3)|{HEAP_HASVARWIDTH,HEAP_XMIN_COMMITTED,HEAP_XMAX_INVALID,HEAP_UPDATED,HEAP_ONLY_TUPLE}
```

Three lines, and every flag on them earns its place.

`HEAP_HASVARWIDTH` just says the row has a variable length column in it, which the text column is. It says nothing about versions.

`HEAP_XMIN_COMMITTED` appears on all three and means the transaction in `xmin` has been checked and did commit. Without that bit the server would have to go and look the transaction up, which is why the first reader of a freshly written row does slightly more work than the second.

The flag that separates the dead from the living is the one about `xmax`. Position one has `HEAP_XMAX_COMMITTED`, meaning its `xmax` is a transaction that committed, so that version is definitively superseded - dead, waiting to be removed. Positions two and three have `HEAP_XMAX_INVALID` instead, which means there is nothing in `xmax` worth consulting, so both are current. One line says dead and two say live, which is the three-versions-two-rows arithmetic from the previous block, now with a reason attached.

The last three flags are about how the update was done. `HEAP_HOT_UPDATED` on position one says the version it points forward to can be reached by following the chain rather than through an index. `HEAP_UPDATED` on position three says that version supersedes an earlier one rather than being a fresh insert. And `HEAP_ONLY_TUPLE`, also on position three, says no index entry points at it directly - which is what makes the update cheap, and is the subject of the next section.

The statistics view counts the same event from the outside.

```console runnable
$ psql -tA -F '|' -c "select n_tup_ins, n_tup_upd, n_tup_hot_upd, n_tup_newpage_upd from pg_stat_all_tables where relname = 'rv_t'"
5|1|1|0
```

Five inserted, because the table was truncated twice and the inserts before each truncate are still counted - the counter is of work done, not of rows present. One update, and that one update was a heap-only update. The last column counts updates that had to put the new version on a different page, which this one did not.

## Heap-only, or not

There are two kinds of update, and the difference is what it costs. The update above changed a text column that no index mentions, so the new version could go on the same page and no index had to learn anything. That is a heap-only update, and the index is why it works - the index entry still points at position one, position one points forward to position three, and a lookup that lands on the old pointer follows the chain.

```console runnable
$ psql -tA -F '|' -c "select itemoffset, ctid, dead from bt_page_items('rv_t_pkey', 1) order by itemoffset"
1|(0,1)|f
2|(0,2)|f
```

Two rows in the table and two entries in its primary key index, pointing at positions one and two. The update added nothing here, and the entry for row 1 still names the position of a version that is dead. Following the chain from there is what makes that correct.

Now the other kind. Updating a column the index is built on cannot work that way, because the index entry would be in the wrong place.

```console runnable
$ psql -q -c "create table rv_k (id int primary key, s text)" -c "insert into rv_k values (1, 'a')" && psql -q -c "update rv_k set id = 9 where id = 1" && psql -tA -F '|' -c "select lp, t_ctid, f.raw_flags from heap_page_items(get_raw_page('rv_k', 0)), heap_tuple_infomask_flags(t_infomask, t_infomask2) f order by lp"
1|(0,2)|{HEAP_HASVARWIDTH,HEAP_XMIN_COMMITTED,HEAP_KEYS_UPDATED}
2|(0,2)|{HEAP_HASVARWIDTH,HEAP_XMAX_INVALID,HEAP_UPDATED}
```

Same shape - two versions, the old one pointing forward at the new one - and two flags different. The old version has `HEAP_KEYS_UPDATED` rather than `HEAP_HOT_UPDATED`, which says the update changed a column some index cares about. The new version has `HEAP_UPDATED`, saying it supersedes something, but not `HEAP_ONLY_TUPLE`, which would have said no index points at it directly.

The counter agrees.

```console runnable
$ psql -tA -F '|' -c "select n_tup_upd, n_tup_hot_upd from pg_stat_all_tables where relname = 'rv_k'"
1|0
```

One update, none of them heap-only. And the cost shows up in the index, which now has two entries for a table with one row in it.

```console runnable
$ psql -tA -F '|' -c "select (select count(*) from rv_k) as live_rows, (select count(*) from bt_page_items('rv_k_pkey', 1)) as index_entries"
1|2
```

```console runnable
$ psql -tA -F '|' -c "select itemoffset, ctid, dead from bt_page_items('rv_k_pkey', 1) order by itemoffset"
1|(0,1)|f
2|(0,2)|f
```

One entry for the old key pointing at the dead version and one for the new key pointing at the live one. This is the practical difference between the two kinds of update, and the reason the ratio of the two counters is worth watching on a busy table, a point [[indexes]] returns to from the index side - a table whose updates are nearly all heap-only costs one new version each, and a table whose updates touch an indexed column costs a new version plus an entry in every index on that column.

Vacuum takes the stale entry away with the version it points at.

```console runnable
$ psql -q -c "vacuum rv_k" && psql -tA -F '|' -c "select itemoffset, ctid, dead from bt_page_items('rv_k_pkey', 1) order by itemoffset"
1|(0,2)|f
```

## A delete does not delete either

A delete writes nothing new. It sets `xmax` on the version that is there, and leaves it alone.

```console runnable
$ psql -q -c "create table rv_p (id int primary key, s text)" -c "insert into rv_p values (1, 'a'), (2, 'b'), (3, 'c')" && psql -tA -F '|' -c "select lp, lp_flags, t_ctid from heap_page_items(get_raw_page('rv_p', 0)) order by lp"
1|1|(0,1)
2|1|(0,2)
3|1|(0,3)
```

Three rows, three positions, each pointing at itself.

```console runnable
$ psql -q -c "delete from rv_p where id = 2" && psql -tAc "select count(*) from rv_p"
2
```

```console runnable
$ psql -tA -F '|' -c "select lp, lp_flags, t_ctid, f.raw_flags from heap_page_items(get_raw_page('rv_p', 0)), heap_tuple_infomask_flags(t_infomask, t_infomask2) f order by lp"
1|1|(0,1)|{HEAP_HASVARWIDTH,HEAP_XMIN_COMMITTED,HEAP_XMAX_INVALID}
2|1|(0,2)|{HEAP_HASVARWIDTH,HEAP_XMIN_COMMITTED,HEAP_XMAX_COMMITTED,HEAP_KEYS_UPDATED}
3|1|(0,3)|{HEAP_HASVARWIDTH,HEAP_XMIN_COMMITTED,HEAP_XMAX_INVALID}
```

The count says two and the page still says three. The deleted version is at position two, still in use as far as the line pointer is concerned, with `xmax` set to a committed transaction and no forward pointer because nothing superseded it - it was simply ended. That is what a dead row is, and it is why a table that is deleted from and never vacuumed does not get smaller.

Vacuum is what frees the position.

```console runnable
$ psql -q -c "vacuum rv_p" && psql -tA -F '|' -c "select lp, lp_flags, t_ctid from heap_page_items(get_raw_page('rv_p', 0)) order by lp"
1|1|(0,1)
2|0|
3|1|(0,3)
```

Position two now has a flag of zero, which means unused, and no `t_ctid` at all. The pointer is still in the array, because the positions of the rows after it must not shift, but it is available for the next row written to this page. The space inside the page came back; the page itself did not go anywhere.

## A number in xmax does not mean deleted

One trap worth meeting on purpose. A delete that rolls back leaves its `xmax` behind.

```console runnable
$ psql -q -c "create table rv_r (id int primary key, s text)" -c "insert into rv_r values (1, 'a')" && psql -q -c "BEGIN; delete from rv_r where id = 1; ROLLBACK" && psql -tA -F '|' -c "select ctid, xmax = '0'::xid as xmax_unset, count(*) over () as visible from rv_r"
(0,1)|f|1
```

The row is visible and the count is one, and yet `xmax` is not zero. The number is the transaction that tried to delete it and then rolled back.

```console runnable
$ psql -tA -F '|' -c "select lp, f.raw_flags from heap_page_items(get_raw_page('rv_r', 0)), heap_tuple_infomask_flags(t_infomask, t_infomask2) f order by lp"
1|{HEAP_HASVARWIDTH,HEAP_XMIN_COMMITTED,HEAP_XMAX_INVALID,HEAP_KEYS_UPDATED}
```

`HEAP_XMAX_INVALID` is the answer. The first reader after the rollback looked the transaction up, found it had aborted, and set that bit so nobody has to look again. So the rule for reading these columns by hand is that a non-zero `xmax` means somebody tried, and only the flags say whether it counted. An application that selects `xmax` and treats non-zero as deleted is wrong, and will be wrong intermittently, which is worse.

The function for asking how old a version is, rather than which transaction wrote it, is the one that handles wraparound.

```console runnable
$ psql -tA -F '|' -c "BEGIN" -c "select age(xmin) >= 0 as a_number_of_transactions_ago, xmin <> '0'::xid as a_real_id from rv_r" -c "COMMIT"
BEGIN
t|t
COMMIT
```

It answers how many transactions ago, counting from the current one, which is a number that means the same thing whatever the counter has done since. Every piece of advice later in this module about how far behind something is, is measured with that function.

## What the copies cost

Five hundred rows, a page's worth of line pointers, and autovacuum turned off for this table so that nothing tidies up behind the demonstration.

```console runnable
$ psql -q -c "create table rv_q (id int primary key, n int) with (autovacuum_enabled = off)" -c "insert into rv_q select g, g from generate_series(1, 500) g" && psql -tA -F '|' -c "select pg_relation_size('rv_q') / 8192 as pages, (select count(*) from heap_page_items(get_raw_page('rv_q', 0))) as items_on_page_0"
3|226
```

Three pages, and two hundred and twenty-six rows fit on the first one. Now update the first hundred of them.

```console runnable
$ psql -q -c "update rv_q set n = n + 1 where id <= 100" && psql -tA -F '|' -c "select lp_flags, count(*) from heap_page_items(get_raw_page('rv_q', 0)) group by 1 order by 1"
1|226
```

Page zero still has two hundred and twenty-six pointers, all in use - the hundred new versions went into free space elsewhere and the hundred old ones are still here, counted as in use because a line pointer pointing at a dead version is still a line pointer.

```console runnable
$ psql -tA -F '|' -c "select pg_relation_size('rv_q') / 8192 as pages, n_dead_tup from pg_stat_all_tables where relname = 'rv_q'"
3|100
```

The file has not grown, because there was room in the three pages it already had, and the statistics view knows there are a hundred dead versions in it. That column is the one autovacuum watches, and the lesson on autovacuum is about the arithmetic it does with it.

```console runnable
$ psql -q -c "vacuum rv_q" && psql -tA -F '|' -c "select lp_flags, count(*) from heap_page_items(get_raw_page('rv_q', 0)) group by 1 order by 1"
0|100
1|126
```

Now the hundred are unused and the hundred and twenty-six survivors are still in use. The page has room again. Nothing was given back to the operating system, and nothing needed to be - the space was reclaimed where it will be used next.

When there is no room, the file grows, and that is permanent until something rewrites it.

```console runnable
$ psql -q -c "create table rv_b (id int primary key, n int) with (autovacuum_enabled = off)" -c "insert into rv_b select g, g from generate_series(1, 1000) g" -c "vacuum rv_b" && psql -tAc "select pg_relation_size('rv_b') / 8192"
5
```

```console runnable
$ psql -q -c "update rv_b set n = n + 1" && psql -tA -F '|' -c "select pg_relation_size('rv_b') / 8192 as pages, (select count(*) from rv_b) as rows, n_dead_tup from pg_stat_all_tables where relname = 'rv_b'"
9|1000|1000
```

One statement, and the table nearly doubled. A thousand rows, a thousand dead versions, five pages of data in nine pages of file. This is the single most important arithmetic in the module - an update of every row in a table costs the size of the table, every time, and the copies are not optional.

```console runnable
$ psql -q -c "vacuum rv_b" && psql -tA -F '|' -c "select pg_relation_size('rv_b') / 8192 as pages, n_dead_tup from pg_stat_all_tables where relname = 'rv_b'"
9|0
```

Vacuum removed every dead version and the file is still nine pages. That is the right behaviour and the most common surprise in this area - vacuum makes space available for reuse inside the file, and does not shorten the file. The command that does shorten it rewrites the whole table and takes a lock that blocks everything, of the kind [[locking]] is about, and it has its own section two lessons from here.

The reuse is real, though, which is the other half of the point.

```console runnable
$ psql -q -c "update rv_b set n = n + 1" && psql -tA -F '|' -c "select pg_relation_size('rv_b') / 8192 as pages, n_dead_tup from pg_stat_all_tables where relname = 'rv_b'"
9|1000
```

The same statement that doubled the table the first time cost nothing the second time. The thousand new versions went into the space the vacuum freed. A table that is updated steadily and vacuumed steadily settles at some size above its data and stays there, and that steady size is what the next lesson learns to measure.

## MySQL keeps the old version somewhere else

InnoDB has the same problem and solves it the other way round. The current version of a row lives in the table and the old versions live in a separate structure, so a reader that needs an older one is sent there to reconstruct it.

```console runnable
$ mysql learner -N -B -e "create table rv_m (id int primary key, s varchar(10)) engine=innodb; insert into rv_m values (1, 'a')" && echo created
created
```

The columns that make it work exist, and you cannot read them.

```console runnable
$ mysql learner -N -B -e "select DB_TRX_ID from rv_m" 2>&1 | head -1
ERROR 1054 (42S22) at line 1: Unknown column 'DB_TRX_ID' in 'field list'
```

Every InnoDB row carries a hidden transaction id and a pointer into the undo log, exactly analogous to `xmin` and the forward pointer, and neither is exposed to SQL. There is nothing like the first half of this lesson to be done on that engine, which is a real difference in how debuggable the two are.

What there is instead is a metric for how much history is being kept.

```console runnable
$ mysql learner -N -B -e "select name, comment from information_schema.innodb_metrics where name = 'trx_rseg_history_len'"
trx_rseg_history_len	Length of the TRX_RSEG_HISTORY list
```

That length is the engine's equivalent of a dead version count, and a long-running transaction makes it grow for the same reason a long-running transaction here holds the vacuum horizon - the old versions cannot be discarded while somebody might still need them. The symptom is different, because the growth is in the undo log rather than in the table, which means an update-heavy table does not double in size the way the one above did, and the cost moves to reading old rows and to a tablespace that has to be managed separately.

```console runnable
$ mysql learner -N -B -e "select @@innodb_undo_tablespaces as undo_tablespaces, @@innodb_undo_log_truncate as truncate_when_large"
2	1
```

Two tablespaces for the undo log, and a setting that lets the engine shrink them when they get large - which is the job vacuum does here, in a place the application never sees.

## SQLite keeps no old versions at all

The third engine does not have multiple versions of a row. There is one copy, and a writer changes it in place, with the previous content of the whole page kept in the write-ahead log only until it can be checkpointed away.

```console runnable
$ cd /home/learner/lab/rv-lab && sqlite3 rv.db "pragma journal_mode=wal; create table t (id integer primary key, n int); insert into t select value, value from generate_series(1, 1000);"
wal
```

```console runnable
$ cd /home/learner/lab/rv-lab && sqlite3 rv.db "pragma page_count"
5
```

```console runnable
$ cd /home/learner/lab/rv-lab && sqlite3 rv.db "update t set n = n + 1" && sqlite3 rv.db "pragma page_count"
5
```

A thousand rows updated and the file is the same size. There is no second copy to store, because there is at most one writer and a reader either sees the file as it was before that writer started or waits. That is the whole trade - the previous module's lessons on this engine were all about a reader that becomes a writer being refused, and this is what buys that restriction.

The nearest thing to a version is a counter for the file as a whole.

```console runnable
$ cd /home/learner/lab/rv-lab && sqlite3 rv.db "pragma data_version"
2
```

It changes when another connection has committed since this one last looked, which is enough for a cache to know its data is stale, and nothing like enough to reconstruct what the data used to be.

Deleting does leave space behind, and the shape of that is worth seeing because it is the same shape as vacuum here.

```console runnable
$ cd /home/learner/lab/rv-lab && sqlite3 rv.db "create table big (id integer primary key, s text); insert into big select value, hex(randomblob(200)) from generate_series(1, 2000);" && sqlite3 rv.db -cmd ".mode list" "select (select * from pragma_page_count()) || '|' || (select * from pragma_freelist_count())"
229|0
```

```console runnable
$ cd /home/learner/lab/rv-lab && sqlite3 rv.db "delete from big" && sqlite3 rv.db -cmd ".mode list" "select (select * from pragma_page_count()) || '|' || (select * from pragma_freelist_count())"
229|223
```

Two hundred and twenty-nine pages, of which two hundred and twenty-three are now free - held on a list for reuse, inside a file that has not shrunk. That is exactly the position the nine-page table was left in after its vacuum, reached without any versioning at all, which shows that the free-space-inside-the-file behaviour is about file formats rather than about MVCC.

```console runnable
$ cd /home/learner/lab/rv-lab && sqlite3 rv.db "vacuum" && sqlite3 rv.db -cmd ".mode list" "select (select * from pragma_page_count()) || '|' || (select * from pragma_freelist_count())"
6|0
```

And that command, which has the same name as the one in PostgreSQL, does what the other engine's full rewrite does rather than what its ordinary vacuum does. It rebuilds the file and gives the space back. Two engines, one word, two quite different operations - which is worth remembering before copying a maintenance script from one to the other.

```quiz
id: rv-what-an-update-does
question: "What does an UPDATE do to the row it updates?"
options:
  - text: It writes a new version of the row at a new position and leaves the old version on the page, pointing forward at the new one
    correct: true
  - text: It changes the row in place and writes the previous content to the write-ahead log
    correct: false
  - text: It deletes the old row and inserts a new one in a single statement, so the page ends up with one version
    correct: false
  - text: It changes the row in place and increments a version counter in the row header
    correct: false
explain: "Everything else in this module follows from this. A SELECT counts rows and the page holds versions, and the difference between those two numbers is bloat."
```

```quiz
id: rv-six-columns
question: "What do `xmin` and `xmax` hold?"
options:
  - text: The id of the transaction that created this version, and the id of the transaction that superseded it, or zero if nothing has
    correct: true
  - text: The lowest and highest transaction ids allowed to see the row
    correct: false
  - text: The times at which the row was created and last modified
    correct: false
  - text: The first and last transaction to have read the row
    correct: false
explain: "Between them they say for which range of transactions this version is the current one, which is the whole of visibility. The two command id columns say which statement within the transaction did it."
```

```quiz
id: rv-ctid-is-not-an-id
question: "Why is `ctid` unsuitable as a row identifier?"
options:
  - text: It is a physical position, so it changes whenever the row is updated or the table is rewritten
    correct: true
  - text: It is unique only within a page
    correct: false
  - text: It is not stable across sessions
    correct: false
  - text: It is only assigned once the row is vacuumed
    correct: false
explain: "It names a page and a position within it. Watching it change is the clearest proof that the row moved rather than being edited, and a value stored from it is stale as soon as anything updates that row."
```

```quiz
id: rv-distinct-xmin
question: "Why does `count(distinct xmin)` fail with an error about an ordering operator?"
options:
  - text: Transaction ids are compared by age rather than by value, because the counter wraps around, so the type has no ordering operator
    correct: true
  - text: System columns cannot be aggregated
    correct: false
  - text: The column is not stored, so it cannot be sorted
    correct: false
  - text: DISTINCT is not allowed on a column of a fixed-width type
    correct: false
explain: "Casting to text gives something sortable. The function that answers how many transactions ago a version was written is the one that handles wraparound, and every piece of advice about how far behind something is uses it."
```

```quiz
id: rv-xmax-non-zero
question: "A row is visible to every session and its `xmax` is not zero. What happened?"
options:
  - text: A transaction tried to delete or update it and did not commit, so the number is there and the flags say it does not count
    correct: true
  - text: The row is deleted and the session is seeing an old snapshot
    correct: false
  - text: The row has been locked by another session
    correct: false
  - text: The value is left over from a previous row that occupied that position
    correct: false
explain: "The first reader after the rollback looks the transaction up, finds it aborted, and sets the invalid flag so nobody has to look again. An application that treats a non-zero `xmax` as deleted is wrong intermittently, which is worse than being wrong always."
```

```quiz
id: rv-hot-update
question: "What makes an update heap-only, and what does that save?"
options:
  - text: It changed no column any index is built on, so the new version needs no index entry and a lookup reaches it by following the forward pointer
    correct: true
  - text: It fitted on the same page, so no new page had to be allocated
    correct: false
  - text: It updated fewer rows than the page can hold
    correct: false
  - text: It ran inside a transaction that only touched one table
    correct: false
explain: "The index entry still points at the old position and that position points forward. An update that touches an indexed column costs a new version plus an entry in every index on that column, which is why the ratio of the two counters is worth watching on a busy table."
```

```quiz
id: rv-index-entries
question: "A table holds one live row and its primary key index holds two entries. How?"
options:
  - text: An update changed the indexed column, so there is an entry for the old key pointing at the dead version and one for the new key pointing at the live one
    correct: true
  - text: The index is corrupt and needs rebuilding
    correct: false
  - text: The index counts the table's own entry as well as the row's
    correct: false
  - text: Two transactions inserted the same key and one has not been cleaned up
    correct: false
explain: "Vacuum takes the stale entry away along with the version it points at. Until then the index is larger than the table it describes, which is the cost of a non-heap-only update."
```

```quiz
id: rv-vacuum-and-size
question: "A thousand-row table doubles from five pages to nine when every row is updated. What does VACUUM do to it?"
options:
  - text: It removes the dead versions and leaves the file at nine pages, so the next full update costs nothing
    correct: true
  - text: It shrinks the file back to five pages
    correct: false
  - text: It leaves the dead versions but marks the pages reusable
    correct: false
  - text: It shrinks the file only if no transaction is open
    correct: false
explain: "Vacuum makes space available for reuse inside the file and does not shorten it. That is the right behaviour and the most common surprise here - the table settles at a size above its data and stays there."
```

```quiz
id: rv-other-engines
question: "Where do MySQL and SQLite keep the previous version of a row?"
options:
  - text: InnoDB keeps it in the undo log, reached by a hidden pointer in the row, and SQLite does not keep one at all
    correct: true
  - text: Both keep it in the table, as PostgreSQL does
    correct: false
  - text: InnoDB keeps it in the table and SQLite in its write-ahead log indefinitely
    correct: false
  - text: Both keep it in their write-ahead logs until a checkpoint
    correct: false
explain: "So an update-heavy table does not double in size on InnoDB - the cost moves to the undo log and to reading old rows. SQLite has one copy and at most one writer, which is what buys the restriction that a reader which becomes a writer can be refused."
```

```mistakes
- mistake: Treating an UPDATE as an edit of the existing row.
  fix: It writes a second copy and leaves the first. Every space and vacuum question in this module follows from that.
- mistake: Storing a `ctid` as a row identifier.
  fix: It is a physical position that changes on update and on any rewrite of the table. Use a key of your own.
- mistake: Reading `xmax` and treating any non-zero value as deleted.
  fix: A rolled back delete leaves its id behind. Only the flags say whether that id counts, which is why the row is still visible.
- mistake: Printing raw `xmin` values and expecting them to mean something across runs or machines.
  fix: They are different every time. Compare inside the transaction that wrote the row, or ask how many transactions ago with the age function.
- mistake: Expecting VACUUM to shrink the file.
  fix: It frees space for reuse inside the file. The command that returns space to the operating system rewrites the whole table and takes a blocking lock.
- mistake: Assuming a deleted row is gone from the page once the delete commits.
  fix: The version is still there with its `xmax` set, and the line pointer is still in use. Vacuum is what frees the position.
- mistake: Updating an indexed column out of habit when the value has not really changed.
  fix: That turns a heap-only update into one that writes an index entry in every index on the column. The two counters in the statistics view show the ratio.
- mistake: Reading the heap-only update counter as a measure of how many updates were cheap, without comparing it to the total.
  fix: The number on its own says nothing. The ratio between it and the total update count is the figure that matters.
- mistake: Copying a maintenance script between engines because both have a command called VACUUM.
  fix: SQLite's rebuilds the file and returns the space, which is what PostgreSQL's full form does, not its ordinary one.
- mistake: Assuming an update-heavy workload has the same storage shape on InnoDB.
  fix: The old versions go to the undo log, so the table does not double. The growth is somewhere else and so is the thing to monitor.
```

## Practice

```task
id: xv-two-copies
title: Two copies of one row
goal: |
  Work in `/home/learner/lab/rv-lab/one`. The table `xv_a (id int primary key, s text)` exists and is
  empty, and the extension that reads raw pages is installed.

  Insert one row inside a transaction and, in that same transaction, record whether the version's
  `xmin` is that transaction's own id and whether its `xmax` is still unset, as two letters separated
  by a pipe.

  Then record where the row is, update its text column, and record where it is afterwards.

  Then show the difference between what a query counts and what the page holds, as the table's row
  count and the number of items on page zero separated by a pipe.

  Finally record what the old version's forward pointer now holds.

  Write four files:

  - `own.txt`: one line, the two letters.
  - `moved.txt`: two lines, the position before the update and after it.
  - `counts.txt`: one line, the row count and the item count.
  - `forward.txt`: one line, the forward pointer of the first line pointer on the page.
folder: /home/learner/lab/rv-lab/one
setup: |
  mkdir -p /home/learner/lab/rv-lab/one
  rm -f /home/learner/lab/rv-lab/one/*.txt
  psql -q -c "create extension if not exists pageinspect" 2>/dev/null
  psql -q -c "drop table if exists xv_a" -c "create table xv_a (id int primary key, s text)"
hints:
  - 'The function that returns the current transaction id gives the wide form, so a cast lines it up with the narrower column.'
  - 'The empty value for a transaction id is zero, which has to be cast to the right type before it can be compared.'
  - 'The page reading function takes a table name and a page number, and the column holding the forward pointer is the one named after ctid.'
checks:
  - name: The version was written by that transaction and nothing has superseded it
    run: cd /home/learner/lab/rv-lab/one && test -s own.txt && cat own.txt
    expect: |
      t|t
  - name: The update moved the row to a new position
    run: cd /home/learner/lab/rv-lab/one && test -s moved.txt && cat moved.txt
    expect: |
      (0,1)
      (0,2)
  - name: One row, two versions
    run: cd /home/learner/lab/rv-lab/one && test -s counts.txt && cat counts.txt
    expect: |
      1|2
  - name: The old version points at the new one
    run: cd /home/learner/lab/rv-lab/one && test -s forward.txt && cat forward.txt
    expect: |
      (0,2)
solution: |
  cd /home/learner/lab/rv-lab/one
  psql -q -tA -F '|' -c "BEGIN" -c "insert into xv_a values (1, 'a')" -c "select xmin = pg_current_xact_id()::xid, xmax = '0'::xid from xv_a" -c "COMMIT" > own.txt
  psql -tAc "select ctid from xv_a" > moved.txt
  psql -q -c "update xv_a set s = 'z' where id = 1"
  psql -tAc "select ctid from xv_a" >> moved.txt
  psql -tA -F '|' -c "select (select count(*) from xv_a) as rows, (select count(*) from heap_page_items(get_raw_page('xv_a', 0))) as items" > counts.txt
  psql -tAc "select t_ctid from heap_page_items(get_raw_page('xv_a', 0)) where lp = 1" > forward.txt
  cat own.txt moved.txt counts.txt forward.txt
```

```task
id: xv-what-the-update-costs
title: The update that costs more
goal: |
  Work in `/home/learner/lab/rv-lab/two`. Two tables exist, `xv_b (id int primary key, s text)` and
  `xv_c (id int primary key, s text)`, each holding the single row `(1, 'a')`.

  Update the text column of `xv_b`, which no index mentions, and record its update count and its
  heap-only update count from the statistics view, separated by a pipe.

  Update the key column of `xv_c` to 9, which its primary key index does mention, and record the same
  pair for that table.

  Then record how many live rows `xv_c` has and how many entries its primary key index holds, separated
  by a pipe.

  Finally vacuum that table and record what the one remaining index entry points at.

  Write four files:

  - `hot.txt`: one line, the pair for the table whose update was heap-only.
  - `cold.txt`: one line, the pair for the table whose update was not.
  - `entries.txt`: one line, the live row count and the index entry count.
  - `after.txt`: one line, the position the surviving index entry names.
folder: /home/learner/lab/rv-lab/two
setup: |
  mkdir -p /home/learner/lab/rv-lab/two
  rm -f /home/learner/lab/rv-lab/two/*.txt
  psql -q -c "create extension if not exists pageinspect" 2>/dev/null
  psql -q -c "drop table if exists xv_b" -c "drop table if exists xv_c"
  psql -q -c "create table xv_b (id int primary key, s text)" -c "insert into xv_b values (1, 'a')"
  psql -q -c "create table xv_c (id int primary key, s text)" -c "insert into xv_c values (1, 'a')"
hints:
  - 'The two counters are in pg_stat_all_tables, and their names both begin with the same four letters.'
  - 'The index reading function takes an index name and a page number, and a small index has its entries on page one.'
  - 'The column naming the heap position in an index entry has the same name as the system column that names a position.'
checks:
  - name: The update that touched no indexed column was heap-only
    run: cd /home/learner/lab/rv-lab/two && test -s hot.txt && cat hot.txt
    expect: |
      1|1
  - name: The update that touched the key was not
    run: cd /home/learner/lab/rv-lab/two && test -s cold.txt && cat cold.txt
    expect: |
      1|0
  - name: One row and two index entries
    run: cd /home/learner/lab/rv-lab/two && test -s entries.txt && cat entries.txt
    expect: |
      1|2
  - name: Vacuum left the entry that points at the live version
    run: cd /home/learner/lab/rv-lab/two && test -s after.txt && cat after.txt
    expect: |
      (0,2)
solution: |
  cd /home/learner/lab/rv-lab/two
  psql -q -c "update xv_b set s = 'z' where id = 1"
  psql -tA -F '|' -c "select n_tup_upd, n_tup_hot_upd from pg_stat_all_tables where relname = 'xv_b'" > hot.txt
  psql -q -c "update xv_c set id = 9 where id = 1"
  psql -tA -F '|' -c "select n_tup_upd, n_tup_hot_upd from pg_stat_all_tables where relname = 'xv_c'" > cold.txt
  psql -tA -F '|' -c "select (select count(*) from xv_c) as live_rows, (select count(*) from bt_page_items('xv_c_pkey', 1)) as index_entries" > entries.txt
  psql -q -c "vacuum xv_c"
  psql -tAc "select ctid from bt_page_items('xv_c_pkey', 1)" > after.txt
  cat hot.txt cold.txt entries.txt after.txt
```

```task
id: xv-the-space
title: What the dead versions cost, and what comes back
goal: |
  Work in `/home/learner/lab/rv-lab/three`. The table `xv_d (id int primary key, n int)` holds five
  hundred rows and `xv_e (id int primary key, n int)` holds a thousand, both with autovacuum turned off
  and both freshly vacuumed.

  Update the first hundred rows of `xv_d` and record how many eight kilobyte pages the table occupies
  and how many dead versions the statistics view reports, separated by a pipe. Then vacuum it and
  record how its page zero line pointers are distributed, as one line per flag value with the flag and
  the count separated by a pipe.

  Then update every row of `xv_e` and record its page count and dead version count the same way, then
  vacuum it and record the same pair again.

  Finally do the same thing where there is no versioning at all. In a SQLite database in write-ahead
  logging mode, create a table of two thousand rows each holding a two hundred byte value, delete every
  row, and record the file's page count and free page count separated by a pipe. Then vacuum that
  database and record the pair again.

  Write four files:

  - `dead.txt`: one line, the page count and dead version count of the first table after its update.
  - `reuse.txt`: two lines, the line pointer distribution of its page zero after the vacuum.
  - `grew.txt`: two lines, the pair for the second table after its update and after its vacuum.
  - `sqlite.txt`: two lines, the pair for the SQLite file after the delete and after its vacuum.
folder: /home/learner/lab/rv-lab/three
setup: |
  mkdir -p /home/learner/lab/rv-lab/three
  rm -f /home/learner/lab/rv-lab/three/*.txt /home/learner/lab/rv-lab/three/*.db /home/learner/lab/rv-lab/three/*.db-wal /home/learner/lab/rv-lab/three/*.db-shm
  psql -q -c "create extension if not exists pageinspect" 2>/dev/null
  psql -q -c "drop table if exists xv_d" -c "drop table if exists xv_e"
  psql -q -c "create table xv_d (id int primary key, n int) with (autovacuum_enabled = off)" -c "insert into xv_d select g, g from generate_series(1, 500) g" -c "vacuum xv_d"
  psql -q -c "create table xv_e (id int primary key, n int) with (autovacuum_enabled = off)" -c "insert into xv_e select g, g from generate_series(1, 1000) g" -c "vacuum xv_e"
hints:
  - 'A page is 8192 bytes, and the function that answers a table size in bytes is the one for a single relation.'
  - 'Group the page items by their flag column and count them, ordering by the flag so the two lines come out in a fixed order.'
  - 'SQLite answers both numbers through pragmas, which can be read as functions inside a select so the two can be joined with a pipe.'
checks:
  - name: A hundred dead versions and no growth
    run: cd /home/learner/lab/rv-lab/three && test -s dead.txt && cat dead.txt
    expect: |
      3|100
  - name: Vacuum freed a hundred line pointers for reuse
    run: cd /home/learner/lab/rv-lab/three && test -s reuse.txt && cat reuse.txt
    expect: |
      0|100
      1|126
  - name: A full update doubles the file and vacuum does not shrink it
    run: cd /home/learner/lab/rv-lab/three && test -s grew.txt && cat grew.txt
    expect: |
      9|1000
      9|0
  - name: The same shape without any versioning
    run: cd /home/learner/lab/rv-lab/three && test -s sqlite.txt && cat sqlite.txt
    expect: |
      225|223
      2|0
solution: |
  cd /home/learner/lab/rv-lab/three
  psql -q -c "update xv_d set n = n + 1 where id <= 100"
  psql -tA -F '|' -c "select pg_relation_size('xv_d') / 8192 as pages, n_dead_tup from pg_stat_all_tables where relname = 'xv_d'" > dead.txt
  psql -q -c "vacuum xv_d"
  psql -tA -F '|' -c "select lp_flags, count(*) from heap_page_items(get_raw_page('xv_d', 0)) group by 1 order by 1" > reuse.txt
  psql -q -c "update xv_e set n = n + 1"
  psql -tA -F '|' -c "select pg_relation_size('xv_e') / 8192 as pages, n_dead_tup from pg_stat_all_tables where relname = 'xv_e'" > grew.txt
  psql -q -c "vacuum xv_e"
  psql -tA -F '|' -c "select pg_relation_size('xv_e') / 8192 as pages, n_dead_tup from pg_stat_all_tables where relname = 'xv_e'" >> grew.txt
  sqlite3 s.db "pragma journal_mode=wal; create table big (id integer primary key, s text); insert into big select value, hex(randomblob(200)) from generate_series(1, 2000);" > /dev/null
  sqlite3 s.db "delete from big"
  sqlite3 s.db -cmd ".mode list" "select (select * from pragma_page_count()) || '|' || (select * from pragma_freelist_count())" > sqlite.txt
  sqlite3 s.db "vacuum"
  sqlite3 s.db -cmd ".mode list" "select (select * from pragma_page_count()) || '|' || (select * from pragma_freelist_count())" >> sqlite.txt
  cat dead.txt reuse.txt grew.txt sqlite.txt
```
