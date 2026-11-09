---
id: dead-rows-and-bloat
title: "Dead rows and bloat"
summary: "Dead versions take space, and the word for that space is bloat. This lesson measures it exactly rather than guessing, with the extension that reads every page and counts, against the statistics view that keeps a running estimate. It shows what one full update costs, what vacuum gives back and to whom, which of the five size functions answers which question, and the one case where vacuum really does shorten the file. It then measures the index, which bloats too and which vacuum does not compact, demonstrates the single thing that stops all of it, and prices the setting that leaves room on every page on purpose. It ends on MySQL, where the file does not shrink either and the rebuild has a different name, and SQLite, which can be told to hand pages back as it goes."
minutes: 50
objectives:
  - Measure a table's live rows, dead rows and free space exactly, and read every column of the result
  - Tell the exact measurement from the running estimate, and know what each one costs to obtain
  - Choose between the five size functions and say what each one includes
  - Show the one case in which VACUUM shortens the file, and the case next to it in which it cannot
  - Measure index density and show that vacuum does not restore it
  - Prove that an open transaction stops vacuum reclaiming anything
  - Price the fillfactor setting in pages and in heap-only updates
  - Measure the same thing on the other two engines, and name the command each one uses to rebuild
sources:
  - title: "PostgreSQL pgstattuple"
    url: https://www.postgresql.org/docs/18/pgstattuple.html
  - title: "PostgreSQL database object size functions"
    url: https://www.postgresql.org/docs/18/functions-admin.html#FUNCTIONS-ADMIN-DBSIZE
resources:
  - kind: reference
    title: "PostgreSQL storage parameters"
    url: https://www.postgresql.org/docs/18/sql-createtable.html#SQL-CREATETABLE-STORAGE-PARAMETERS
  - kind: reference
    title: "MySQL OPTIMIZE TABLE"
    url: https://dev.mysql.com/doc/refman/8.4/en/optimize-table.html
  - kind: reference
    title: "SQLite auto_vacuum"
    url: https://www.sqlite.org/pragma.html#pragma_auto_vacuum
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

The first lesson of this module counted pages and dead versions. That was enough to see the shape of the problem and not enough to answer the question a real table raises, which is how much of this file is data and how much is nothing. There is an extension that answers it by reading every page and counting, and the numbers it gives are the subject of this lesson.

```console runnable
$ mkdir -p /home/learner/lab/db-lab && cd /home/learner/lab/db-lab && psql -q -tA -c "drop extension if exists pgstattuple cascade" -c "create extension pgstattuple" -c "select extname from pg_extension where extname = 'pgstattuple'" 2>/dev/null
pgstattuple
```

## Every column of the measurement

A thousand rows with a text column, so there is something to measure.

```console runnable
$ psql -q -tA -c "drop table if exists db_a" -c "create table db_a (id int primary key, s text) with (autovacuum_enabled = off)" -c "insert into db_a select g, 'row ' || g from generate_series(1, 1000) g" -c "select count(*) from db_a" 2>/dev/null
1000
```

```console runnable
$ psql -tA -F'|' -c "select table_len, tuple_count, tuple_len, dead_tuple_count, dead_tuple_len, free_space, free_percent from pgstattuple('db_a')"
49152|1000|35893|0|0|5008|10.19
```

Seven numbers, and each one is worth naming:

- `table_len` is the file in bytes. Forty-nine thousand and a bit, which is six pages.
- `tuple_count` and `tuple_len` are the live rows and the bytes they occupy. A thousand rows in about thirty-six kilobytes, so thirty-six bytes a row including the header.
- `dead_tuple_count` and `dead_tuple_len` are the same two numbers for versions nobody can see. Zero of each, because nothing has been updated or deleted yet.
- `free_space` and `free_percent` are what is left over. Ten per cent of a freshly loaded table is not waste - it is the ends of pages, where no row would fit.

That is the baseline. Now the thing this module is about.

```console runnable
$ psql -q -c "update db_a set s = s" && psql -tA -F'|' -c "select table_len, tuple_count, dead_tuple_count, dead_tuple_len, free_percent from pgstattuple('db_a')"
90112|1000|1000|35893|2.05
```

An update that changed nothing - it set the column to itself - and the file nearly doubled. A thousand live rows and a thousand dead ones, the dead ones occupying exactly as many bytes as the live ones, and free space down to two per cent because the new versions went into the space that used to be free.

## The estimate and the count

The statistics view has its own idea of the same two numbers, and it did not have to read the table to get it.

```console runnable
$ psql -tA -F'|' -c "select n_live_tup, n_dead_tup, last_vacuum is null as never_vacuumed from pg_stat_all_tables where relname = 'db_a'"
1000|1000|t
```

Same answer here, because the counters are maintained by the statements themselves and nothing has happened since to make them drift. They are an estimate: the server adds and subtracts as rows are inserted, updated and deleted, and the numbers are corrected when vacuum or analyze next visits the table. The extension is exact and costs a full read of the table, which on a large one is not something to run casually.

Now vacuum, and the number that surprises people.

```console runnable
$ psql -q -c "vacuum db_a" && psql -tA -F'|' -c "select table_len, tuple_count, dead_tuple_count, free_space, free_percent from pgstattuple('db_a')"
90112|1000|0|45528|50.52
```

No dead rows left and the file exactly the same size. Half of it is now free space, and that space is available for the next insert or update of this table, which is the point. Vacuum does not give space back to the operating system; it gives it back to the table. The statistics view agrees, and now records that the table has been vacuumed.

```console runnable
$ psql -tA -F'|' -c "select n_dead_tup, last_vacuum is not null as vacuumed_now from pg_stat_all_tables where relname = 'db_a'"
0|t
```

There is also a cheap approximation, which uses the free space map and the visibility map rather than reading every page.

```console runnable
$ psql -tA -F'|' -c "select table_len, approx_tuple_count, approx_free_percent::numeric(10,2) as approx_free_percent from pgstattuple_approx('db_a')"
90112|1000|50.32
```

Fifty point three two against fifty point five two. Close enough to tell a bloated table from a healthy one, which is the only decision the number is usually used for, and cheap enough to run across every table in a database.

## Five size functions

The file is not the whole story, because a table owns more than its main file. These are the five functions, all of them answering in bytes.

```console runnable
$ psql -tA -F'|' -c "select pg_relation_size('db_a') as main, pg_relation_size('db_a', 'fsm') as free_space_map, pg_relation_size('db_a', 'vm') as visibility_map, pg_table_size('db_a') as table_size, pg_indexes_size('db_a') as indexes, pg_total_relation_size('db_a') as total"
90112|24576|8192|131072|65536|196608
```

The first is the heap, and it is what the extension called `table_len`. The next two are the free space map and the visibility map from the previous lesson, which are separate files and which vacuum created. The fourth adds those two to the heap and adds one more thing, and the last two are the indexes and the sum of everything.

The one more thing is the out-of-line storage table, which exists because of the text column even though no value in it is long enough to be stored there.

```console runnable
$ psql -tA -F'|' -c "select pg_relation_size(c.reltoastrelid) as toast_itself, pg_total_relation_size(c.reltoastrelid) as toast_with_its_index from pg_class c where relname = 'db_a'"
0|8192
```

Empty, and its index costs one page. So the ninety thousand bytes of heap sit inside a hundred and ninety-six thousand bytes of total, and a monitoring query that reports one of those numbers as the size of the table is telling you something true and not the thing you wanted. The habit worth having: use the total for disk planning, use the heap when reasoning about bloat, and never mix them in one report.

## Vacuum can shorten a file, from the end only

The claim that vacuum never shortens the file is nearly true and has one exception, which is worth seeing because it explains why some tables recover on their own and others never do. Here is a table whose deleted rows are at the end.

```console runnable
$ psql -q -tA -c "drop table if exists db_t" -c "create table db_t (id int primary key, n int) with (autovacuum_enabled = off)" -c "insert into db_t select g, g from generate_series(1, 1000) g" -c "vacuum db_t" -c "select pg_relation_size('db_t') / 8192 as pages" 2>/dev/null
5
```

```console runnable
$ psql -q -c "delete from db_t where id > 500" && psql -q -c "vacuum db_t" && psql -tA -F'|' -c "select pg_relation_size('db_t') / 8192 as pages, (select count(*) from db_t) as rows_left"
3|500
```

Five pages down to three. The rows were inserted in id order, so deleting the top half emptied the last pages completely, and vacuum can hand back pages at the end of a file. Now the same table with the other half deleted.

```console runnable
$ psql -q -tA -c "drop table if exists db_u" -c "create table db_u (id int primary key, n int) with (autovacuum_enabled = off)" -c "insert into db_u select g, g from generate_series(1, 1000) g" -c "vacuum db_u" -c "select pg_relation_size('db_u') / 8192 as pages" 2>/dev/null
5
```

```console runnable
$ psql -q -c "delete from db_u where id <= 500" && psql -q -c "vacuum db_u" && psql -tA -F'|' -c "select pg_relation_size('db_u') / 8192 as pages, (select count(*) from db_u) as rows_left"
5|500
```

Same five hundred rows deleted, same vacuum, and the file is still five pages. The empty pages are at the start, and vacuum cannot move the surviving rows down to reach them - moving a row would change its position, and positions are what the indexes hold. So a table that deletes its oldest rows can shrink by itself, and a table that deletes rows from the middle cannot, which is why the first case so rarely needs attention and the second one eventually does. The clean answer for the second case is not to delete at all but to drop a partition, which [[large-tables]] is about.

## The index bloats too

Everything so far has been about the heap. An index holds entries, entries are removed by vacuum, and the space they occupied stays inside the index. There is a sister function for measuring that.

```console runnable
$ psql -q -tA -c "drop table if exists db_i" -c "create table db_i (id int primary key, n int) with (autovacuum_enabled = off)" -c "insert into db_i select g, g from generate_series(1, 1000) g" -c "select count(*) from db_i" 2>/dev/null
1000
```

```console runnable
$ psql -tA -F'|' -c "select leaf_pages, avg_leaf_density, leaf_fragmentation from pgstatindex('db_i_pkey')"
3|81.94|0
```

Three leaf pages at eighty-two per cent full, which is what a freshly built index on sequential values looks like. Now delete every second row and vacuum.

```console runnable
$ psql -q -c "delete from db_i where id % 2 = 0" && psql -q -c "vacuum db_i" && psql -tA -F'|' -c "select leaf_pages, avg_leaf_density, leaf_fragmentation from pgstatindex('db_i_pkey')"
3|41.05|0
```

Half the entries gone, the same three pages, and the density halved. Vacuum removed the entries and did not merge the pages, because merging pages in a tree other sessions are reading concurrently is a harder problem than it looks. The command that does compact an index rebuilds it.

```console runnable
$ psql -q -c "reindex table db_i" && psql -tA -F'|' -c "select leaf_pages, avg_leaf_density, leaf_fragmentation from pgstatindex('db_i_pkey')"
2|61.46|0
```

Two pages instead of three. Not back to eighty-two per cent, because five hundred entries do not fill two pages any better than that, but a third of the index gone. The practical rule is that heap bloat is a vacuum problem and index bloat is a rebuild problem, and that a table whose rows are deleted or updated in a scattered pattern will have a worse index than heap. [[indexes]] has the concurrent form of the rebuild, which is the one to use on a table that is in service.

## The one thing that stops all of it

Everything above assumed vacuum could remove the dead versions. It can only remove a version no snapshot can still see, and the previous lesson's horizon is what decides that. One open transaction is enough.

```console runnable
$ psql -q -tA -c "drop table if exists db_h" -c "create table db_h (id int primary key, n int) with (autovacuum_enabled = off)" -c "insert into db_h select g, g from generate_series(1, 500) g" -c "vacuum db_h" -c "select count(*) from db_h" 2>/dev/null
500
```

Five hundred rows, vacuumed, with nothing dead on the pages. Now a reader opens a transaction at one of the levels of [[isolation-levels]] that holds a single snapshot for its whole length, and while it sits there every row is updated and the table is vacuumed.

```console runnable
$ cd /home/learner/lab/db-lab && ( printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\nselect count(*) from db_h;\nselect pg_sleep(8);\nCOMMIT;\n" | psql -q > /dev/null 2>&1 ) & until psql -tAc "select count(*) from pg_stat_activity where backend_xmin is not null and pid <> pg_backend_pid()" | grep -qx 1; do sleep 0.2; done; psql -q -c "update db_h set n = n + 1"; psql -q -c "vacuum db_h"; printf "dead rows vacuum could not remove: "; psql -tAc "select n_dead_tup from pg_stat_all_tables where relname = 'db_h'"; printf "and the exact count on the pages: "; psql -tAc "select dead_tuple_count from pgstattuple('db_h')"; wait; psql -q -c "vacuum db_h"; printf "once the reader had finished: "; psql -tAc "select n_dead_tup from pg_stat_all_tables where relname = 'db_h'"
dead rows vacuum could not remove: 500
and the exact count on the pages: 500
once the reader had finished: 0
```

A reader opened a repeatable read transaction and sat in it. Every row was then updated, which made five hundred dead versions, and vacuum removed none of them - the estimate and the exact count agree on that, which is worth noting because this is the situation in which they usually agree least. The moment the reader finished, the same vacuum command removed all five hundred.

That is the whole mechanism behind every story about a database that filled up because of one forgotten session, and it is why the last lesson of this module is about finding the holder. Nothing is wrong with the vacuum, the table or the settings in that situation. The vacuum ran, did its work, and had nothing it was allowed to touch.

## Leaving room on the page on purpose

There is a table setting that reserves a percentage of every page at load time, so later updates have somewhere to go on the same page. The previous lesson showed why that matters: an update that stays on its page can be heap-only and needs no index entry. Two identical tables, one packed full and one half empty.

```console runnable
$ psql -q -tA -c "drop table if exists db_f1" -c "create table db_f1 (id int primary key, n int) with (autovacuum_enabled = off, fillfactor = 100)" -c "insert into db_f1 select g, g from generate_series(1, 1000) g" -c "drop table if exists db_f2" -c "create table db_f2 (id int primary key, n int) with (autovacuum_enabled = off, fillfactor = 50)" -c "insert into db_f2 select g, g from generate_series(1, 1000) g" -c "select 'two tables, one with room left on every page'" 2>/dev/null
two tables, one with room left on every page
```

```console runnable
$ psql -q -c "update db_f1 set n = n + 1" -c "update db_f1 set n = n + 1" -c "update db_f1 set n = n + 1" -c "update db_f2 set n = n + 1" -c "update db_f2 set n = n + 1" -c "update db_f2 set n = n + 1" && psql -tA -F'|' -c "select relname, pg_relation_size(relid) / 8192 as pages, n_tup_upd, n_tup_hot_upd from pg_stat_all_tables where relname in ('db_f1', 'db_f2') order by relname"
db_f1|18|3000|99
db_f2|13|3000|2616
```

Three thousand updates each. The packed table managed ninety-nine heap-only updates out of three thousand and grew to eighteen pages; the one with half of every page reserved managed two thousand six hundred and sixteen and grew to thirteen. Five pages saved and an enormous difference in index churn, bought by starting out twice as large.

That trade is the whole of the setting. A table that is written once and read forever wants the default, because reserved space in such a table is waste that never gets used. A table whose rows are updated repeatedly wants some room, and the usual numbers people choose are between seventy and ninety rather than the fifty used here to make the effect obvious. The setting only applies to pages written after it is set, so changing it on an existing table does nothing until the table is rewritten.

## MySQL does not shrink the file either

InnoDB keeps its old versions in the undo log rather than in the table, as the first lesson of this module showed, so an update-heavy table does not double in the same way. Deletes are a different matter, and the file behaves exactly as PostgreSQL's does. Twenty thousand rows of two hundred bytes each.

```console runnable
$ mysql learner -N -B -e "drop table if exists db_n; create table db_n (id int primary key, s varchar(200)) engine=innodb; set cte_max_recursion_depth = 100000; insert into db_n with recursive s (n) as (select 1 union all select n + 1 from s where n < 20000) select n, repeat('x', 200) from s; select count(*) from db_n"
20000
```

The honest measure of the file is in the tablespace view, which reports the size on disk rather than an estimate.

```console runnable
$ mysql learner -N -B -e "select file_size, allocated_size, round(file_size / 1024 / 1024) as megabytes from information_schema.innodb_tablespaces where name like '%db_n%'"
13631488	13635584	13
```

```console runnable
$ mysql learner -N -B -e "delete from db_n where id > 2000" && mysql learner -N -B -e "select file_size, round(file_size / 1024 / 1024) as megabytes from information_schema.innodb_tablespaces where name like '%db_n%'"
13631488	13
```

Ninety per cent of the rows deleted and the file is the same thirteen megabytes. The per-table estimate of how much of that is free lives in the general table view, with one trap in it.

```console runnable
$ mysql learner -N -B -e "set session information_schema_stats_expiry = 0; select data_length, data_free from information_schema.tables where table_name = 'db_n'"
16384	4194304
```

Those statistics are cached for a day by default, so a query without that session setting in front of it can report numbers from before the delete and look as though nothing happened. With the cache turned off they are current, and still only an estimate - four megabytes reported free out of thirteen on disk, and a clustered index size that is plainly a guess rather than a measurement.

The rebuild has a different name here and does the same job as the full rewrite form of the other engine's vacuum.

```console runnable
$ mysql learner -N -B -e "optimize table db_n" | head -2
learner.db_n	optimize	note	Table does not support optimize, doing recreate + analyze instead
learner.db_n	optimize	status	OK
```

The note is not an error and appears on every InnoDB table. It is saying that there is no in-place optimisation for this engine, so the command rebuilds the table and re-analyzes it, which is what was wanted anyway.

```console runnable
$ mysql learner -N -B -e "select file_size, round(file_size / 1024) as kilobytes from information_schema.innodb_tablespaces where name like '%db_n%'"
606208	592
```

Thirteen megabytes down to under six hundred kilobytes. Like the other engine's full rewrite, it needs room for a second copy while it runs and it locks the table against writes, so it is a maintenance window operation and not a cron job.

## SQLite can hand pages back as it goes

This engine has a third answer, which neither of the others offers: it can be told at creation time to return free pages to the operating system incrementally, on request, without a full rewrite. The setting has to be chosen for the database, not for a moment.

```console runnable
$ cd /home/learner/lab/db-lab && rm -f db.db db.db-wal db.db-shm && sqlite3 db.db "pragma auto_vacuum = incremental; pragma journal_mode = wal; create table t (id integer primary key, s text); insert into t select value, hex(randomblob(200)) from generate_series(1, 2000); select 'built';"
wal
built
```

```console runnable
$ cd /home/learner/lab/db-lab && sqlite3 db.db "pragma auto_vacuum"
2
```

Two means incremental, as against zero for none and one for full. Now delete ninety per cent of the rows and look at the file.

```console runnable
$ cd /home/learner/lab/db-lab && sqlite3 db.db -cmd ".mode list" "delete from t where id > 200; select (select * from pragma_page_count()) || '|' || (select * from pragma_freelist_count())"
226|200
```

Two hundred and twenty-six pages of which two hundred are free, which is the familiar position. The difference is what can be done about it without rewriting anything.

```console runnable
$ cd /home/learner/lab/db-lab && sqlite3 db.db -cmd ".mode list" "pragma incremental_vacuum; select (select * from pragma_page_count()) || '|' || (select * from pragma_freelist_count())"
26|0
```

Twenty-six pages and nothing free. The file really shrank, with no rebuild, no second copy and no exclusive lock held for the length of a rewrite - and it can be given a page count to stop after, so a large reclaim can be spread over many short calls. The catch is the setting at the start, which costs an extra page of pointers and a little work on every commit. Here is the same database without it.

```console runnable
$ cd /home/learner/lab/db-lab && rm -f db2.db db2.db-wal db2.db-shm && sqlite3 db2.db "pragma journal_mode = wal; create table t (id integer primary key, s text); insert into t select value, hex(randomblob(200)) from generate_series(1, 2000); select 'built';" && sqlite3 db2.db -cmd ".mode list" "delete from t where id > 200; select (select * from pragma_page_count()) || '|' || (select * from pragma_freelist_count())"
wal
built
225|200
```

```console runnable
$ cd /home/learner/lab/db-lab && sqlite3 db2.db -cmd ".mode list" "pragma incremental_vacuum; select (select * from pragma_page_count()) || '|' || (select * from pragma_freelist_count())"
225|200
```

Nothing at all, and no error either. The pragma is accepted and does nothing, because without the pointer map built from the beginning there is no way to know which page to move where. The only route back for that file is the full rewrite.

```console runnable
$ cd /home/learner/lab/db-lab && sqlite3 db2.db -cmd ".mode list" "vacuum; select (select * from pragma_page_count()) || '|' || (select * from pragma_freelist_count())"
25|0
```

Twenty-five pages, one fewer than the incremental database, which is the pointer map page it never needed. So the choice here is made once, at creation, between a file that can be trimmed cheaply at any time and a file that is marginally smaller and can only be trimmed by rewriting it - and a decision made by whoever created the database, which in practice means by a library's defaults.

```quiz
id: db-what-bloat-is
question: "What is bloat?"
options:
  - text: Space inside a table's file that holds no live row - dead versions and the gaps they leave behind
    correct: true
  - text: Rows that have been deleted but not yet committed
    correct: false
  - text: A table that has grown larger than its statistics say
    correct: false
  - text: Index entries pointing at rows that no longer exist
    correct: false
explain: "An exact measurement names it in two parts, the dead versions still on the pages and the free space left after they are removed. Both are inside the file, which is why neither shows up as a change in size."
```

```quiz
id: db-exact-or-estimate
question: "What is the difference between the dead row count in the statistics view and the one from the measuring extension?"
options:
  - text: The view keeps a running estimate maintained by the statements themselves; the extension reads every page and counts
    correct: true
  - text: The view counts only rows deleted since the last vacuum
    correct: false
  - text: The extension counts index entries as well
    correct: false
  - text: They are the same number from the same source
    correct: false
explain: "Which decides when to use each. The estimate is free and good enough to find the worst table in a database; the exact count costs a full read and is what you reach for once you have a suspect."
```

```quiz
id: db-vacuum-gives-back
question: "A table was ninety kilobytes with a thousand dead rows. After VACUUM it is ninety kilobytes with none. Where did the space go?"
options:
  - text: It is free space inside the same file, available for this table's next inserts and updates
    correct: true
  - text: It was returned to the operating system
    correct: false
  - text: It was moved into the free space map
    correct: false
  - text: It is still occupied by the dead rows, which are only marked
    correct: false
explain: "Vacuum gives space back to the table, not to the disk. A table settles at a size above its data and stays there, which is correct behaviour rather than a leak."
```

```quiz
id: db-which-size
question: "Which function answers how much disk a table and everything belonging to it occupies?"
options:
  - text: The total relation size, which adds the indexes and the out-of-line storage to the table size
    correct: true
  - text: The relation size, which reports the main file
    correct: false
  - text: The table size, which excludes the indexes
    correct: false
  - text: The indexes size, which is the largest of them
    correct: false
explain: "Use the total for disk planning and the main file when reasoning about bloat. A report that mixes them is telling you something true about the wrong thing."
```

```quiz
id: db-truncate-from-the-end
question: "Why can VACUUM shorten a table whose newest rows were deleted but not one whose oldest were?"
options:
  - text: It can release empty pages at the end of the file, and it cannot move surviving rows down because that would change their positions
    correct: true
  - text: It only releases pages that were written after the last vacuum
    correct: false
  - text: The oldest pages are frozen and cannot be touched
    correct: false
  - text: It releases pages in insertion order and stops at the first page in use
    correct: false
explain: "Positions are what the indexes hold, so moving a row is a rewrite, not a vacuum. It is also why dropping a partition is a better answer than deleting old rows."
```

```quiz
id: db-index-bloat
question: "An index is at forty-one per cent density after half its entries were deleted and the table vacuumed. What restores it?"
options:
  - text: Rebuilding the index, which is a different operation from vacuum
    correct: true
  - text: A second vacuum, which merges the pages
    correct: false
  - text: Running analyze to refresh the statistics
    correct: false
  - text: Nothing - an index cannot be compacted
    correct: false
explain: "Vacuum removes the entries and leaves the pages. Heap bloat is a vacuum problem and index bloat is a rebuild problem, and on a table in service the rebuild has a concurrent form."
```

```quiz
id: db-the-holder
question: "VACUUM runs, reports no error, and the dead row count does not move. What is the most likely reason?"
options:
  - text: A transaction is open whose snapshot might still need those versions, so vacuum is not allowed to remove them
    correct: true
  - text: The table has autovacuum disabled
    correct: false
  - text: The statistics are stale and the rows really were removed
    correct: false
  - text: The dead rows are in the index rather than the table
    correct: false
explain: "The vacuum ran and did its work; it had nothing it was permitted to touch. This is the mechanism behind every story about one forgotten session filling a disk."
```

```quiz
id: db-fillfactor
question: "What does lowering a table's fillfactor buy, and what does it cost?"
options:
  - text: It leaves room on each page so more updates can stay on their page and be heap-only; it costs a larger table from the start
    correct: true
  - text: It makes vacuum run more often, and costs more writes
    correct: false
  - text: It compresses the rows, and costs processor time
    correct: false
  - text: It reserves space in the index rather than the table, and costs lookup speed
    correct: false
explain: "Three thousand updates gave ninety-nine heap-only ones on a packed table against two thousand six hundred with half of every page reserved. The setting only applies to pages written after it is set."
```

```quiz
id: db-other-engines
question: "What do the other two engines offer for reclaiming space?"
options:
  - text: MySQL rebuilds the table under a command called optimize, and SQLite can return free pages incrementally if the database was created with that enabled
    correct: true
  - text: Both shrink the file automatically when rows are deleted
    correct: false
  - text: MySQL shrinks the file on delete, and SQLite needs a rebuild
    correct: false
  - text: Neither can return space without a dump and reload
    correct: false
explain: "InnoDB's file stays the same size after a mass delete, exactly as PostgreSQL's does, and the rebuild needs a maintenance window. SQLite's incremental option is the only one of the three that trims a file cheaply, and it has to be chosen when the database is created."
```

```mistakes
- mistake: Deciding a table is bloated from its size alone.
  fix: Size says nothing without the live and dead row counts. A large table full of live rows is not bloated, and a small one can be mostly holes.
- mistake: Running the exact measurement across every table on a production server.
  fix: It reads every page of every table. The approximate version uses the maps instead and is what belongs in a monitoring query.
- mistake: Expecting VACUUM to reduce the file size.
  fix: It frees space inside the file. Only the full rewrite form, or the case where the empty pages are at the end, changes the size.
- mistake: Reaching for the full rewrite because the ordinary vacuum did not shrink anything.
  fix: It needs room for a second copy and blocks everything that touches the table. If the space is going to be reused by this table anyway, there is nothing to fix.
- mistake: Treating a vacuum that removed nothing as a broken vacuum.
  fix: Look for the open transaction first. The horizon decides what vacuum is allowed to remove, and nothing about the vacuum itself will change that.
- mistake: Measuring the heap and ignoring the indexes.
  fix: A scattered delete or update pattern leaves the index in worse shape than the table, and vacuum does not compact it.
- mistake: Setting fillfactor on an existing table and expecting an immediate effect.
  fix: It applies to pages written after the change. The table has to be rewritten for it to mean anything.
- mistake: Using the same fillfactor everywhere.
  fix: Reserved space in a write-once table is waste that never gets used. The setting is for tables whose rows are updated repeatedly.
- mistake: Reading MySQL's free space figure without turning off the statistics cache.
  fix: Those numbers are cached for a day by default, so the figure can predate the delete you are investigating. Set the expiry to zero in the session first.
- mistake: Assuming SQLite's incremental reclaim can be turned on when it is needed.
  fix: It needs a pointer map built from the start. Turning the pragma on later is accepted, does nothing, and reports no error.
```

## Practice

```task
id: xb-measure-it
title: Measure one table through its life
goal: |
  Work in `/home/learner/lab/db-lab/one`. The measuring extension is installed and the table
  `db_x (id int primary key, s text)` holds a thousand rows whose text column is the word row followed
  by the id, with autovacuum turned off.

  Record the exact measurement of the table as it is, as its length in bytes, its live row count, its
  dead row count and its free percentage separated by pipes.

  Then update every row in a way that changes no value at all, and record the same four numbers.

  Then vacuum it and record them again.

  Finally record the five sizes of the vacuumed table - its main file, its free space map, its
  visibility map, its table size, its index size and its total - separated by pipes.

  Write four files:

  - `fresh.txt`: one line, the four numbers for the table as loaded.
  - `churned.txt`: one line, the four numbers after the update.
  - `vacuumed.txt`: one line, the four numbers after the vacuum.
  - `sizes.txt`: one line, the six sizes.
folder: /home/learner/lab/db-lab/one
setup: |
  mkdir -p /home/learner/lab/db-lab/one
  rm -f /home/learner/lab/db-lab/one/*.txt
  psql -q -c "drop extension if exists pgstattuple cascade" -c "create extension pgstattuple" 2>/dev/null
  psql -q -c "drop table if exists db_x" -c "create table db_x (id int primary key, s text) with (autovacuum_enabled = off)" -c "insert into db_x select g, 'row ' || g from generate_series(1, 1000) g"
hints:
  - 'An update that sets a column to itself still writes a new version of every row.'
  - 'The measuring function takes a table name and returns one row of columns to pick from.'
  - 'The size function for the main file takes a second argument naming one of the other forks, and the free space map and visibility map are two of them.'
checks:
  - name: The table as loaded, with ten per cent free at the ends of pages
    run: cd /home/learner/lab/db-lab/one && test -s fresh.txt && cat fresh.txt
    expect: |
      49152|1000|0|10.19
  - name: One update that changed nothing nearly doubled the file
    run: cd /home/learner/lab/db-lab/one && test -s churned.txt && cat churned.txt
    expect: |
      90112|1000|1000|2.05
  - name: Vacuum left the same file half empty
    run: cd /home/learner/lab/db-lab/one && test -s vacuumed.txt && cat vacuumed.txt
    expect: |
      90112|1000|0|50.52
  - name: The six sizes
    run: cd /home/learner/lab/db-lab/one && test -s sizes.txt && cat sizes.txt
    expect: |
      90112|24576|8192|131072|65536|196608
solution: |
  cd /home/learner/lab/db-lab/one
  psql -tA -F '|' -c "select table_len, tuple_count, dead_tuple_count, free_percent from pgstattuple('db_x')" > fresh.txt
  psql -q -c "update db_x set s = s"
  psql -tA -F '|' -c "select table_len, tuple_count, dead_tuple_count, free_percent from pgstattuple('db_x')" > churned.txt
  psql -q -c "vacuum db_x"
  psql -tA -F '|' -c "select table_len, tuple_count, dead_tuple_count, free_percent from pgstattuple('db_x')" > vacuumed.txt
  psql -tA -F '|' -c "select pg_relation_size('db_x'), pg_relation_size('db_x', 'fsm'), pg_relation_size('db_x', 'vm'), pg_table_size('db_x'), pg_indexes_size('db_x'), pg_total_relation_size('db_x')" > sizes.txt
  cat fresh.txt churned.txt vacuumed.txt sizes.txt
```

```task
id: xb-what-comes-back
title: What comes back, and what does not
goal: |
  Work in `/home/learner/lab/db-lab/two`. Four tables exist, all with autovacuum turned off. The tables
  `db_y` and `db_z` each hold a thousand rows of two integers and have been vacuumed; `db_w` holds the
  same thousand rows and has not; and `db_p1` and `db_p2` are the same again except that the second one
  reserves half of every page.

  Delete the top half of `db_y` by id, vacuum it, and record its page count and the rows left,
  separated by a pipe. Then delete the bottom half of `db_z`, vacuum it, and record the same pair.

  Then measure `db_w`'s primary key index three times - as built, after deleting every second row and
  vacuuming, and after rebuilding the index - as the leaf page count and the average leaf density
  separated by a pipe, one line per measurement.

  Finally update every row of both of the last two tables three times, and record for each the table
  name, its page count and its heap-only update count, separated by pipes, one line per table in name
  order.

  Write four files:

  - `tail.txt`: one line, the pair for the table whose newest rows went.
  - `head.txt`: one line, the pair for the table whose oldest rows went.
  - `index.txt`: three lines, the three index measurements.
  - `fill.txt`: two lines, the two tables after three updates each.
folder: /home/learner/lab/db-lab/two
setup: |
  mkdir -p /home/learner/lab/db-lab/two
  rm -f /home/learner/lab/db-lab/two/*.txt
  psql -q -c "drop extension if exists pgstattuple cascade" -c "create extension pgstattuple" 2>/dev/null
  psql -q -c "drop table if exists db_y" -c "create table db_y (id int primary key, n int) with (autovacuum_enabled = off)" -c "insert into db_y select g, g from generate_series(1, 1000) g" -c "vacuum db_y"
  psql -q -c "drop table if exists db_z" -c "create table db_z (id int primary key, n int) with (autovacuum_enabled = off)" -c "insert into db_z select g, g from generate_series(1, 1000) g" -c "vacuum db_z"
  psql -q -c "drop table if exists db_w" -c "create table db_w (id int primary key, n int) with (autovacuum_enabled = off)" -c "insert into db_w select g, g from generate_series(1, 1000) g"
  psql -q -c "drop table if exists db_p1" -c "create table db_p1 (id int primary key, n int) with (autovacuum_enabled = off, fillfactor = 100)" -c "insert into db_p1 select g, g from generate_series(1, 1000) g"
  psql -q -c "drop table if exists db_p2" -c "create table db_p2 (id int primary key, n int) with (autovacuum_enabled = off, fillfactor = 50)" -c "insert into db_p2 select g, g from generate_series(1, 1000) g"
hints:
  - 'A page is 8192 bytes, and the rows went in in id order, so the top half of the ids is the end of the file.'
  - 'The index measuring function takes the index name, which for a primary key is the table name followed by the usual suffix.'
  - 'The heap-only update counter sits beside the total update counter in the same statistics view, and the table can be found there by name.'
checks:
  - name: Deleting the end of the file gave pages back
    run: cd /home/learner/lab/db-lab/two && test -s tail.txt && cat tail.txt
    expect: |
      3|500
  - name: Deleting the start of it gave nothing back
    run: cd /home/learner/lab/db-lab/two && test -s head.txt && cat head.txt
    expect: |
      5|500
  - name: Vacuum emptied the index pages without merging them, and the rebuild did
    run: cd /home/learner/lab/db-lab/two && test -s index.txt && cat index.txt
    expect: |
      3|81.94
      3|41.05
      2|61.46
  - name: Room on the page bought two and a half thousand heap-only updates
    run: cd /home/learner/lab/db-lab/two && test -s fill.txt && cat fill.txt
    expect: |
      db_p1|18|99
      db_p2|13|2616
solution: |
  cd /home/learner/lab/db-lab/two
  psql -q -c "delete from db_y where id > 500" -c "vacuum db_y"
  psql -tA -F '|' -c "select pg_relation_size('db_y') / 8192, (select count(*) from db_y)" > tail.txt
  psql -q -c "delete from db_z where id <= 500" -c "vacuum db_z"
  psql -tA -F '|' -c "select pg_relation_size('db_z') / 8192, (select count(*) from db_z)" > head.txt
  psql -tA -F '|' -c "select leaf_pages, avg_leaf_density from pgstatindex('db_w_pkey')" > index.txt
  psql -q -c "delete from db_w where id % 2 = 0" -c "vacuum db_w"
  psql -tA -F '|' -c "select leaf_pages, avg_leaf_density from pgstatindex('db_w_pkey')" >> index.txt
  psql -q -c "reindex table db_w"
  psql -tA -F '|' -c "select leaf_pages, avg_leaf_density from pgstatindex('db_w_pkey')" >> index.txt
  psql -q -c "update db_p1 set n = n + 1" -c "update db_p1 set n = n + 1" -c "update db_p1 set n = n + 1"
  psql -q -c "update db_p2 set n = n + 1" -c "update db_p2 set n = n + 1" -c "update db_p2 set n = n + 1"
  psql -tA -F '|' -c "select relname, pg_relation_size(relid) / 8192, n_tup_hot_upd from pg_stat_all_tables where relname in ('db_p1', 'db_p2') order by relname" > fill.txt
  cat tail.txt head.txt index.txt fill.txt
```

```task
id: xb-the-holder-and-the-rebuilds
title: The holder, and what each engine can give back
goal: |
  Work in `/home/learner/lab/db-lab/three`. The table `db_q (id int primary key, n int)` holds five
  hundred rows, has autovacuum turned off and has been vacuumed. The MySQL table `db_r` holds twenty
  thousand rows of two hundred bytes. Nothing has been created on the SQLite side.

  First show the horizon stopping vacuum. Start a transaction in the background at a level that holds
  one snapshot for its whole length and have it read the table and then wait; while it is sitting there,
  update every row and vacuum, and record the dead row count the statistics view reports. Then let the
  reader finish, vacuum again, and record the count once more. One number per line.

  Then delete all but the first two thousand rows of the MySQL table and record its file size on disk,
  which the delete will not have changed; then rebuild the table with the command that engine uses and
  record the file size again. One number per line.

  Then build a SQLite database with incremental reclaim enabled, holding two thousand rows of a two
  hundred byte value; delete all but the first two hundred and record the page count and free page
  count separated by a pipe; then ask for the reclaim and record the pair again.

  Finally build the same database without that setting, delete the same rows, ask for the same reclaim
  and record the pair, then run the full rewrite and record it again.

  Write four files:

  - `horizon.txt`: two lines, the dead row count with the reader open and after it finished.
  - `innodb.txt`: two lines, the MySQL file size after the delete and after the rebuild.
  - `incremental.txt`: two lines, the SQLite pair after the delete and after the reclaim.
  - `plain.txt`: two lines, the pair after the ignored reclaim and after the full rewrite.
folder: /home/learner/lab/db-lab/three
setup: |
  mkdir -p /home/learner/lab/db-lab/three
  rm -f /home/learner/lab/db-lab/three/*.txt /home/learner/lab/db-lab/three/*.db /home/learner/lab/db-lab/three/*.db-wal /home/learner/lab/db-lab/three/*.db-shm
  psql -q -c "drop extension if exists pgstattuple cascade" -c "create extension pgstattuple" 2>/dev/null
  psql -q -c "drop table if exists db_q" -c "create table db_q (id int primary key, n int) with (autovacuum_enabled = off)" -c "insert into db_q select g, g from generate_series(1, 500) g" -c "vacuum db_q"
  mysql learner -N -B -e "drop table if exists db_r; create table db_r (id int primary key, s varchar(200)) engine=innodb; set cte_max_recursion_depth = 100000; insert into db_r with recursive s (n) as (select 1 union all select n + 1 from s where n < 20000) select n, repeat('x', 200) from s"
hints:
  - 'A background reader can be fed from a printf, and the shell can wait for its snapshot to exist by polling the activity view for a horizon that is not this session.'
  - 'The file size on disk is in the tablespace view rather than the table view, and it can be matched by a name pattern.'
  - 'The SQLite setting has to be chosen before the data is written, and the pragma that reclaims pages is accepted without it and does nothing.'
checks:
  - name: Vacuum removed nothing while the reader held its snapshot
    run: cd /home/learner/lab/db-lab/three && test -s horizon.txt && cat horizon.txt
    expect: |
      500
      0
  - name: Thirteen megabytes down to under six hundred kilobytes
    run: cd /home/learner/lab/db-lab/three && test -s innodb.txt && cat innodb.txt
    expect: |
      13631488
      606208
  - name: The incremental file really shrank
    run: cd /home/learner/lab/db-lab/three && test -s incremental.txt && cat incremental.txt
    expect: |
      226|200
      26|0
  - name: Without the setting the pragma does nothing and only the rewrite works
    run: cd /home/learner/lab/db-lab/three && test -s plain.txt && cat plain.txt
    expect: |
      225|200
      25|0
solution: |
  cd /home/learner/lab/db-lab/three
  ( printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\nselect count(*) from db_q;\nselect pg_sleep(8);\nCOMMIT;\n" | psql -q > /dev/null 2>&1 ) &
  until psql -tAc "select count(*) from pg_stat_activity where backend_xmin is not null and pid <> pg_backend_pid()" | grep -qx 1; do sleep 0.2; done
  psql -q -c "update db_q set n = n + 1"
  psql -q -c "vacuum db_q"
  psql -tAc "select n_dead_tup from pg_stat_all_tables where relname = 'db_q'" > horizon.txt
  wait
  psql -q -c "vacuum db_q"
  psql -tAc "select n_dead_tup from pg_stat_all_tables where relname = 'db_q'" >> horizon.txt
  mysql learner -N -B -e "delete from db_r where id > 2000"
  mysql learner -N -B -e "select file_size from information_schema.innodb_tablespaces where name like '%db_r%'" > innodb.txt
  mysql learner -N -B -e "optimize table db_r" > /dev/null 2>&1
  mysql learner -N -B -e "select file_size from information_schema.innodb_tablespaces where name like '%db_r%'" >> innodb.txt
  sqlite3 inc.db "pragma auto_vacuum = incremental; pragma journal_mode = wal; create table t (id integer primary key, s text); insert into t select value, hex(randomblob(200)) from generate_series(1, 2000);" > /dev/null
  sqlite3 inc.db -cmd ".mode list" "delete from t where id > 200; select (select * from pragma_page_count()) || '|' || (select * from pragma_freelist_count())" > incremental.txt
  sqlite3 inc.db -cmd ".mode list" "pragma incremental_vacuum; select (select * from pragma_page_count()) || '|' || (select * from pragma_freelist_count())" >> incremental.txt
  sqlite3 plain.db "pragma journal_mode = wal; create table t (id integer primary key, s text); insert into t select value, hex(randomblob(200)) from generate_series(1, 2000);" > /dev/null
  sqlite3 plain.db "delete from t where id > 200"
  sqlite3 plain.db -cmd ".mode list" "pragma incremental_vacuum; select (select * from pragma_page_count()) || '|' || (select * from pragma_freelist_count())" > plain.txt
  sqlite3 plain.db -cmd ".mode list" "vacuum; select (select * from pragma_page_count()) || '|' || (select * from pragma_freelist_count())" >> plain.txt
  cat horizon.txt innodb.txt incremental.txt plain.txt
```
