---
id: vacuum-and-analyze
title: "VACUUM and ANALYZE"
summary: "Two commands are usually typed together and do unrelated jobs. VACUUM makes the space dead versions hold reusable and reports in detail what it did; ANALYZE collects the per-column statistics the planner multiplies to guess row counts. This lesson reads one vacuum report line by line, watches a row estimate go from wrong to right after a single ANALYZE, opens the statistics view a column at a time, and shows how much of the table was actually sampled to fill it. Then the command with the similar name and nothing else in common - VACUUM FULL rewrites the table into a new file, takes a lock that stops every reader, and is the only form that gives space back to the operating system. It ends with the two switches worth knowing, the view for watching one that is taking too long, and the same two jobs on MySQL and SQLite, where one engine has no vacuum at all and the other has no statistics worth the name."
minutes: 50
objectives:
  - Read every line of a VACUUM VERBOSE report and say which numbers are stable and which are not
  - Explain what relpages and reltuples hold, and what the value minus one means
  - Show a row estimate before and after one ANALYZE, and name where the wrong one came from
  - Read a pg_stats row column by column, including the two arrays
  - Work out how many rows ANALYZE sampled, and change it for one column
  - State the three differences between VACUUM and VACUUM FULL
  - Prove which of the two waits for an open reader and which does not
  - Use the two VACUUM options worth knowing, and say what the next vacuum then has to do
  - Collect statistics on MySQL and SQLite, and name what each one stores
sources:
  - title: "PostgreSQL VACUUM"
    url: https://www.postgresql.org/docs/18/sql-vacuum.html
  - title: "PostgreSQL routine vacuuming"
    url: https://www.postgresql.org/docs/18/routine-vacuuming.html
resources:
  - kind: reference
    title: "PostgreSQL ANALYZE"
    url: https://www.postgresql.org/docs/18/sql-analyze.html
  - kind: reference
    title: "PostgreSQL planner statistics"
    url: https://www.postgresql.org/docs/18/planner-stats.html
  - kind: reference
    title: "MySQL ANALYZE TABLE"
    url: https://dev.mysql.com/doc/refman/8.4/en/analyze-table.html
  - kind: reference
    title: "SQLite ANALYZE"
    url: https://www.sqlite.org/lang_analyze.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

The last three lessons used the word vacuum about thirty times and never ran the command with any attention paid to it. It appeared as the thing that removes dead versions, and once as the thing that cannot remove them while somebody is holding a snapshot. The command typed next to it, `analyze`, has not appeared at all, although almost every piece of advice about Postgres maintenance mentions the two in the same breath as though they were two halves of one job.

They are not. One of them is about space and the other is about guesses. This lesson runs each of them with the reporting turned on and reads what comes back.

```console runnable
$ mkdir -p /home/learner/lab/va-lab && cd /home/learner/lab/va-lab && pwd
/home/learner/lab/va-lab
```

## What one vacuum reports

Five thousand rows with a text column, autovacuum turned off so that nothing happens except what is typed.

```console runnable
$ psql -q -c "create table va_a (id int primary key, s text) with (autovacuum_enabled = off)" -c "insert into va_a select g, repeat('x', 60) from generate_series(1, 5000) g"
$ psql -tA -F'|' -c "select pg_relation_size('va_a') / 8192 as pages, (select count(*) from va_a) as live"
62|5000
```

Sixty-two pages for five thousand rows. One update that changes nothing doubles it, which is the previous lesson's result and is reproduced here because the vacuum needs something to do.

```console runnable
$ psql -q -c "update va_a set s = s"
$ psql -tA -F'|' -c "select pg_relation_size('va_a') / 8192 as pages, n_live_tup, n_dead_tup from pg_stat_all_tables where relname = 'va_a'"
124|5000|5000
```

Now the vacuum, with its report captured to a file rather than read on the terminal. The reason for the file is that the report is long and parts of it change every time it runs, so it is worth looking at twice in two different ways.

```console runnable
$ psql -c "vacuum (verbose) va_a" > vac.txt 2>&1
$ grep -c "^INFO:" vac.txt
4
```

Four information lines for one table. Two of them are the opening and closing lines for `va_a` itself, and the other two are the opening and closing lines for its out-of-line storage table, which the previous lesson showed exists because of the text column. One `vacuum` on one table vacuums both, and the report says so twice without making much of it.

Every other line of the report is a labelled fact. Printing just the labels, and stopping at the point where the second table begins, gives the shape of the whole thing.

```console runnable
$ awk -F: '/pg_toast/ {exit} /^[a-z]/ {print $1}' vac.txt
pages
tuples
removable cutoff
new relfrozenxid
frozen
visibility map
index scan needed
index "va_a_pkey"
avg read rate
buffer usage
system usage
```

Eleven lines, of which the last three are timings and counters that differ on every run and on every machine, and are useful only in comparison with the same table yesterday. The five in the middle are the ones that answer what the vacuum did.

```console runnable
$ awk '/pg_toast/ {exit} /^pages:|^tuples:|^visibility map:|^index/' vac.txt
pages: 0 removed, 124 remain, 124 scanned (100.00% of total), 0 eagerly scanned
tuples: 5000 removed, 5000 remain, 0 are dead but not yet removable
visibility map: 124 pages set all-visible, 61 pages set all-frozen (0 were all-visible)
index scan needed: 62 pages from table (50.00% of total) had 5000 dead item identifiers removed
index "va_a_pkey": pages: 30 in total, 0 newly deleted, 0 currently deleted, 0 reusable
```

Read in order: no pages were removed from the end of the file and all hundred and twenty-four were scanned; five thousand dead versions were removed and five thousand live ones remain, with none that it was not allowed to touch; every page is now marked all-visible in the map from the previous lesson and about half are marked all-frozen as well; and the index had to be scanned, because five thousand dead line pointers in the first sixty-two pages were entries that index had to stop pointing at.

The phrase to notice is the last one. The index scan is the expensive half of a vacuum on a table with indexes, which is why the report singles out whether it was needed and how many pages it covered. The line after it, for the index itself, says what shape that index is in - thirty pages, none of them newly emptied and none reusable, which is the previous lesson's point about index pages surviving the removal of their entries, reported by the vacuum that removed them.

Three more lines carry transaction ids, which differ on every run. Replacing the first number in each with a letter shows what they are without pinning a value to them.

```console runnable
$ awk '/pg_toast/ {exit} /^removable cutoff:|^new relfrozenxid:|^frozen:/' vac.txt | sed 's/[0-9][0-9]*/N/'
removable cutoff: N, which was 0 XIDs old when operation ended
new relfrozenxid: N, which is 2 XIDs ahead of previous value
frozen: N pages from table (0.00% of total) had 0 tuples frozen
```

The cutoff is the horizon from the previous lesson, stated as the id below which this vacuum was allowed to remove things, and the note after it says how far behind the present that cutoff had fallen by the time the vacuum ended - zero here, because nothing else was running. The other two belong to freezing, which is its own lesson later in this module.

And the state afterwards. The file is the same size and the dead rows are gone, which is the result the previous lesson arrived at the long way.

```console runnable
$ psql -tA -F'|' -c "select pg_relation_size('va_a') / 8192 as pages, n_live_tup, n_dead_tup, vacuum_count from pg_stat_all_tables where relname = 'va_a'"
124|5000|0|1
```

## The two numbers the planner starts from

`analyze` is a different job with a different audience. Nothing it does affects space, visibility or the horizon; it exists so that the planner can guess how many rows a query will touch. A fresh table has no guesses in it at all.

```console runnable
$ psql -q -c "create table va_e (id int primary key, n int) with (autovacuum_enabled = off)" -c "insert into va_e select g, g % 7 from generate_series(1, 5000) g"
$ psql -tA -F'|' -c "select relpages, reltuples from pg_class where relname = 'va_e'"
0|-1
```

Zero pages and minus one rows, for a table with five thousand rows in twenty-three pages. Neither number is a mistake. They are the stored estimates, written by vacuum and analyze and by nothing else, and minus one is the value that means nobody has ever looked. It is deliberately not zero, because zero is a legitimate answer for an empty table and the planner needs to tell an empty table from an unmeasured one.

With nothing to go on, the planner still produces a plan and a row estimate for it.

```console runnable
$ psql -tAc "explain select count(*) from va_e where n = 3" | sed -n '2p'
  ->  Seq Scan on va_e  (cost=0.00..87.98 rows=26 width=0)
```

Twenty-six rows. The real answer is nearer seven hundred. The twenty-six is not random: with no statistics for the column, an equality test on it is assumed to match a fixed small fraction of the table, and the table's row count is itself a guess worked out from the real size of the file on disk. So the shape of the plan came from one guess multiplied by another.

One `analyze` replaces both.

```console runnable
$ psql -q -c "analyze va_e"
$ psql -tA -F'|' -c "select relpages, reltuples from pg_class where relname = 'va_e'"
23|5000
```

```console runnable
$ psql -tAc "explain select count(*) from va_e where n = 3" | sed -n '2p'
  ->  Seq Scan on va_e  (cost=0.00..85.50 rows=714 width=0)
$ psql -tAc "select count(*) from va_e where n = 3"
714
```

Seven hundred and fourteen against seven hundred and fourteen. The plan did not change - there is no index to choose - but on a table with one it is exactly this number that decides between an index scan and a sequential one, which is the subject of [[explain-and-the-planner]], and a planner that thinks twenty-six rows match will reach for an index that is the wrong choice for seven hundred, or the other way about.

## What ANALYZE stored to get there

The per-column results live in a view with one row per column of per table. The first three columns are the cheap ones.

```console runnable
$ psql -tA -F'|' -c "select attname, null_frac, avg_width, n_distinct from pg_stats where tablename = 'va_e' order by attname"
id|0|4|-1
n|0|4|7
```

No nulls in either column, four bytes each, and then the one that needs reading carefully. For `n` it says seven distinct values, which is right. For `id` it says minus one, which is not a count at all: a negative number here is a ratio, and minus one means the number of distinct values is one per row - that is, unique, and the planner should assume it stays unique as the table grows. Storing it as a ratio is what makes the estimate still correct after the table doubles, which a stored count of five thousand would not be.

The next three columns are the expensive ones.

```console runnable
$ psql -tA -F'|' -c "select attname, array_length(most_common_vals, 1) as mcvs, array_length(histogram_bounds, 1) as bounds, correlation from pg_stats where tablename = 'va_e' order by attname"
id||101|1
n|7||0.14268555
```

Each column got one of the two arrays and not the other. `n` has seven distinct values, all of which fit in the list of most common values, so there is nothing left over to describe and no histogram. `id` has five thousand distinct values and no value more common than any other, so there is no list of common ones and the whole column is described by a histogram instead. A column in between - a few popular values and a long tail - gets both, and the planner uses the list for the popular ones and the histogram for the rest.

The last column is the correlation between the stored order of the column and its sort order, from minus one to one. `id` scores exactly one because the rows went in in id order. `n` scores about a seventh, because it cycles. That single number is what decides whether an index scan over a range is expected to read the table in long runs or jump about, and it is the reason an index on a column that correlates with insertion order behaves so differently from one that does not, which [[indexes]] returns to.

The list of common values, and the frequency recorded for the first of them.

```console runnable
$ psql -tAc "select most_common_vals from pg_stats where tablename = 'va_e' and attname = 'n'"
{1,2,0,3,4,5,6}
$ psql -tAc "select round(most_common_freqs[1]::numeric, 4) from pg_stats where tablename = 'va_e' and attname = 'n'"
0.1430
```

Fourteen and three tenths of a per cent of the rows, which is a seventh, which is where the seven hundred and fourteen in the plan came from - it is the estimated row count multiplied by this stored fraction and nothing more.

The histogram is a hundred and one boundaries, which is a hundred buckets each holding about a hundredth of the rows.

```console runnable
$ psql -tA -F'|' -c "select (histogram_bounds::text::int[])[1] as first, (histogram_bounds::text::int[])[51] as middle, (histogram_bounds::text::int[])[101] as last from pg_stats where tablename = 'va_e' and attname = 'id'"
1|2500|5000
```

First boundary one, middle boundary two and a half thousand, last boundary five thousand. A range query over this column is estimated by counting buckets, which is why a range covering half the buckets is estimated at half the table. The cast through text is needed because the two arrays are declared as a type with no fixed element type, which cannot be subscripted directly.

## How much of the table it actually read

The number of buckets is not an accident of the data. It comes from a setting.

```console runnable
$ psql -tAc "show default_statistics_target"
100
```

A hundred buckets, a hundred entries in the list of common values, and - this is the part that matters on a large table - three hundred times that many rows sampled. Thirty thousand rows, however many the table has. The verbose form of the command says what it read.

```console runnable
$ psql -c "analyze verbose va_e" 2>&1 | sed -n '1,3p'
INFO:  analyzing "public.va_e"
INFO:  "va_e": scanned 23 of 23 pages, containing 5000 live rows and 0 dead rows; 5000 rows in sample, 5000 estimated total rows
INFO:  finished analyzing table "learner.public.va_e"
```

Twenty-three of twenty-three pages, five thousand rows in the sample, five thousand estimated total. On this table the sample is the table, so the estimate is exact. On a table of fifty million rows the same command would read a few thousand pages chosen at random and the line would read thirty thousand rows in sample against an estimated total that is a projection. That is the right trade for a command meant to run often, and it is also why a very skewed column in a very large table can keep a bad estimate until the target is raised for it.

The target can be set per column, which is the usual response to one column estimating badly.

```console runnable
$ psql -q -c "alter table va_e alter column id set statistics 10"
$ psql -tA -F'|' -c "select attname, attstattarget from pg_attribute where attrelid = 'va_e'::regclass and attname = 'id'"
id|10
```

```console runnable
$ psql -q -c "analyze va_e"
$ psql -tA -F'|' -c "select attname, array_length(histogram_bounds, 1) as bounds from pg_stats where tablename = 'va_e' and attname = 'id'"
id|11
```

Eleven boundaries, so ten buckets, and a tenth of the sampling work. Lowering it is unusual; the reason to know the direction is that the same knob raised to a thousand is the fix for a column whose estimates are wrong because its distribution has a long tail, and it is a per-column cost rather than a server-wide one.

The command also takes a column list, which is worth knowing for a wide table where one column has changed character.

```console runnable
$ psql -q -c "analyze va_e (n)"
$ psql -tAc "select count(*) from pg_stats where tablename = 'va_e'"
2
```

Both columns still have statistics, because analyzing one column replaces that column's row and leaves the others alone.

There is a command-line wrapper too, which is what a cron job uses, and its echo option shows exactly what it sends.

```console runnable
$ vacuumdb --analyze-only --table va_e --echo learner 2>&1 | grep -i "^ANALYZE"
ANALYZE public.va_e;
```

## Both jobs in one command

Because the two commands are typed together so often, `vacuum` takes the other one as an option. A fresh table has had neither.

```console runnable
$ psql -q -c "create table va_g (id int primary key, n int) with (autovacuum_enabled = off)" -c "insert into va_g select g, g % 3 from generate_series(1, 1000) g"
$ psql -tA -F'|' -c "select c.relpages, c.reltuples, s.last_vacuum is null as never_vacuumed, s.last_analyze is null as never_analyzed, s.last_autovacuum is null as never_autovacuumed from pg_class c join pg_stat_all_tables s on s.relid = c.oid where c.relname = 'va_g'"
0|-1|t|t|t
```

```console runnable
$ psql -q -c "vacuum (analyze) va_g"
$ psql -tA -F'|' -c "select c.relpages, c.reltuples, s.vacuum_count, s.analyze_count from pg_class c join pg_stat_all_tables s on s.relid = c.oid where c.relname = 'va_g'"
5|1000|1|1
```

One command, two counters moved, and five separate timestamp columns on that view to tell manual runs from automatic ones. The three that are still null in the first result are the useful ones for a question this module keeps returning to: when did anything last clean this table, and was it a person or the daemon.

## The command with the similar name

`vacuum full` shares five letters with `vacuum` and almost nothing else. Start from a table that an ordinary vacuum has already done everything it can for.

```console runnable
$ psql -q -c "create table va_c (id int primary key, s text) with (autovacuum_enabled = off)" -c "insert into va_c select g, repeat('y', 60) from generate_series(1, 5000) g"
$ psql -q -c "delete from va_c where id % 2 = 0" -c "vacuum va_c"
$ psql -tA -F'|' -c "select pg_relation_size('va_c') / 8192 as heap_pages, pg_relation_size('va_c_pkey') / 8192 as index_pages"
62|16
```

Half the rows are gone and the file is still sixty-two pages, with the index still sixteen. The space is free for this table to reuse and is of no use to anything else. Recording which file the table currently lives in, before asking for the rewrite.

```console runnable
$ psql -tAc "select relfilenode from pg_class where relname = 'va_c'" > node.txt
$ psql -q -c "vacuum full va_c"
$ psql -tA -F'|' -c "select pg_relation_size('va_c') / 8192 as heap_pages, pg_relation_size('va_c_pkey') / 8192 as index_pages"
31|9
```

```console runnable
$ psql -tAc "select relfilenode <> $(cat node.txt) as file_replaced from pg_class where relname = 'va_c'"
t
```

Thirty-one pages and nine, and the table is in a different file from the one it was in a moment ago. That is what the command does: it reads every live row into a new file, builds new indexes over it, swaps the names and deletes the old file. The space goes back to the operating system because the old file is gone.

Three consequences follow from the mechanism, and all three are the reason this is not the default.

It needs room for a second copy. A ninety gigabyte table needs ninety gigabytes free to be rewritten, at the moment when somebody is probably running it because the disk is filling up.

It rebuilds the indexes, which is a benefit - the previous lesson showed that an ordinary vacuum cannot restore index density - and also a large part of the cost.

And it takes a lock that excludes everything, including readers. The next section measures that rather than asserting it.

## Which of them waits for a reader

Two sessions. One holds a snapshot and a read lock on the table for eight seconds; the other runs an ordinary vacuum and then a full one, timing each. The test prints whether each command had to wait, rather than how long it took, because the duration is a property of the machine and the waiting is a property of the command.

```console runnable
$ psql -q -c "create table va_l (id int primary key, n int) with (autovacuum_enabled = off)" -c "insert into va_l select g, g from generate_series(1, 2000) g" -c "update va_l set n = n + 1"
$ ( psql -q -c "begin isolation level repeatable read" -c "select count(*) from va_l" -c "select pg_sleep(8)" -c "commit" > /dev/null 2>&1 ) & until psql -tAc "select count(*) from pg_stat_activity where backend_xmin is not null and pid <> pg_backend_pid()" | grep -qx 1; do sleep 0.1; done; T1=$(date +%s); psql -q -c "vacuum va_l"; T2=$(date +%s); echo "ordinary vacuum waited for the reader: $(( T2 - T1 >= 2 ))"; T3=$(date +%s); psql -q -c "vacuum full va_l"; T4=$(date +%s); echo "full vacuum waited for the reader: $(( T4 - T3 >= 2 ))"; wait
ordinary vacuum waited for the reader: 0
full vacuum waited for the reader: 1
```

The ordinary vacuum returned at once. It takes a lock that readers and writers do not conflict with, which is the whole reason it can run on a live system, and the reader it ignored was not an obstacle to it - the previous lesson's result, that an open snapshot stops a vacuum reclaiming anything, is about what the vacuum is permitted to remove, not about whether it has to wait to start.

The full one waited for the reader to finish, because there is no version of a table rewrite that lets somebody read the old file halfway through. Scheduling follows from that one bit: the ordinary form belongs in the background at any hour, and the full form belongs in a maintenance window with the application stopped or pointed elsewhere.

## Two switches worth knowing

The first turns off the one part of an ordinary vacuum that takes a lock stronger than a reader can live with. Shortening the file means telling everybody that the pages at the end no longer exist, which needs a brief exclusive lock, and on a busy table that lock is sometimes the only part of a vacuum anybody notices.

```console runnable
$ psql -q -c "create table va_t (id int primary key, s text) with (autovacuum_enabled = off)" -c "insert into va_t select g, repeat('z', 100) from generate_series(1, 300) g"
$ psql -tAc "select pg_relation_size('va_t') / 8192"
6
```

```console runnable
$ psql -q -c "delete from va_t where id > 100"
$ psql -q -c "vacuum (truncate off) va_t"
$ psql -tAc "select pg_relation_size('va_t') / 8192"
6
```

```console runnable
$ psql -q -c "vacuum va_t"
$ psql -tAc "select pg_relation_size('va_t') / 8192"
2
```

Six pages with the newest two thirds deleted stayed at six, then dropped to two when the same command ran without the switch. Nothing was lost by turning it off; the file simply stayed long, with the end of it free for reuse. The setting also exists per table for the case where this is a permanent decision rather than one run.

The second switch skips the index scan, which the first section identified as the expensive half.

```console runnable
$ psql -q -c "create table va_f (id int primary key, n int) with (autovacuum_enabled = off)" -c "insert into va_f select g, g from generate_series(1, 2000) g" -c "vacuum va_f"
$ psql -q -c "delete from va_f where id % 2 = 0"
$ psql -c "vacuum (verbose, index_cleanup off) va_f" 2>&1 | grep -E "^tuples:|^index scan"
tuples: 1000 removed, 1000 remain, 0 are dead but not yet removable
index scan bypassed: 9 pages from table (100.00% of total) have 1000 dead item identifiers
```

A thousand dead versions removed from the pages and the report saying, in the present tense, that nine pages still have a thousand dead line pointers on them. The versions went; the positions could not be freed, because an index somewhere still points at them. The next ordinary vacuum has to deal with that.

```console runnable
$ psql -c "vacuum (verbose) va_f" 2>&1 | grep -E "^tuples:|^index scan"
tuples: 0 removed, 1000 remain, 0 are dead but not yet removable
index scan needed: 9 pages from table (100.00% of total) had 1000 dead item identifiers removed
```

No tuples removed this time, because the first run already removed them, and the full index scan happened anyway. So the switch does not save the work, it defers it, and the thing it buys is a vacuum that finishes quickly when the reason for running it is urgent and has nothing to do with indexes - which in practice means the freezing emergency that is two lessons away.

## Watching one that is taking too long

A vacuum on a large table can run for hours, and while it is running there is a view with one row per vacuum in progress - one of the progress views [[monitoring]] collects.

```console runnable
$ psql -tAc "select string_agg(column_name, ', ' order by ordinal_position) from information_schema.columns where table_name = 'pg_stat_progress_vacuum'"
pid, datid, datname, relid, phase, heap_blks_total, heap_blks_scanned, heap_blks_vacuumed, index_vacuum_count, max_dead_tuple_bytes, dead_tuple_bytes, num_dead_item_ids, indexes_total, indexes_processed, delay_time
```

```console runnable
$ psql -tAc "select count(*) from pg_stat_progress_vacuum"
0
```

Empty, because nothing is vacuuming. The three columns to look at when it is not empty are the phase, which says whether the time is going on the table or on the indexes; the pair of block counters, which give a percentage and therefore an estimate of when it will end; and the index vacuum count, which above one means the dead line pointers did not fit in memory and the indexes are being scanned more than once - the single most common reason a vacuum takes far longer than expected, and one that is fixed by giving the operation more memory rather than by anything about the table.

Analyze has its own progress view, which matters less because it is rarely the slow one.

```console runnable
$ psql -tAc "select string_agg(column_name, ', ' order by ordinal_position) from information_schema.columns where table_name = 'pg_stat_progress_analyze'"
pid, datid, datname, relid, phase, sample_blks_total, sample_blks_scanned, ext_stats_total, ext_stats_computed, child_tables_total, child_tables_done, current_child_table_relid, delay_time
```

## MySQL has no vacuum and a sampled ANALYZE

Half of this lesson does not apply to InnoDB. Old versions go to the undo log rather than staying on the page, so there is nothing for a vacuum to come along and remove, and the rebuild under its own name was the previous lesson's subject. What remains is the statistics half, which it does differently in one way worth knowing.

```console runnable
$ mysql learner -N -B -e "set cte_max_recursion_depth = 100000; create table va_m (id int primary key, n int, s char(200)); insert into va_m with recursive s as (select 1 as i union all select i + 1 from s where i < 5000) select i, i % 7, repeat('x', 200) from s"
$ mysql learner -N -B -e "select table_name, n_rows between 4000 and 6000 as near_5000, clustered_index_size from mysql.innodb_table_stats where table_name = 'va_m'"
va_m	0	1
```

A row of statistics exists already - the engine created it with the table - and it is nowhere near right, because it was written before the rows went in. The explicit command updates it.

```console runnable
$ mysql learner -N -B -e "analyze table va_m"
learner.va_m	analyze	status	OK
```

```console runnable
$ mysql learner -N -B -e "select table_name, n_rows = 5000 as exact, n_rows between 4000 and 6000 as near_5000, clustered_index_size from mysql.innodb_table_stats where table_name = 'va_m'"
va_m	0	1	97
```

Near five thousand and not five thousand. The stored row count is extrapolated from a sample of pages, and running the command again gives a different number - a few per cent either side, in a table where the exact answer is sitting in plain sight. This is the single most surprising thing about statistics on this engine for somebody arriving from the other one, where the analyze of a small table reads all of it and is exact. The practical consequence is that the row count in the information schema is an estimate on MySQL in a way it is not on Postgres, and reporting it as the number of rows in a table is wrong by a margin nobody can predict.

The per-index figures that go with it are page counts, and those are not sampled.

```console runnable
$ mysql learner -N -B -e "select index_name, stat_name, stat_value from mysql.innodb_index_stats where table_name = 'va_m' and stat_name in ('n_leaf_pages', 'size') order by stat_name"
PRIMARY	n_leaf_pages	77
PRIMARY	size	97
```

```console runnable
$ mysql learner -N -B -e "select @@innodb_stats_persistent, @@innodb_stats_auto_recalc, @@innodb_stats_persistent_sample_pages"
1	1	20
```

Persistent statistics are on, so what the command wrote survives a restart; automatic recalculation is on, so a table that changes by more than a tenth gets re-sampled without being asked; and the sample is twenty pages, which is the number to raise when a large table's estimates are poor. Twenty pages out of the seventy-seven leaf pages above is why the row count came out as close as it did, and on a table of a hundred thousand pages the same twenty is why it would not.

There is also a distribution histogram, which is the nearest thing to the list of common values from earlier, and which has to be asked for per column.

```console runnable
$ mysql learner -N -B -e "analyze table va_m update histogram on n with 7 buckets"
learner.va_m	histogram	status	Histogram statistics created for column 'n'.
```

```console runnable
$ mysql learner -N -B -e 'select column_name, json_length(json_extract(histogram, "$.buckets")) as buckets from information_schema.column_statistics where table_name = "va_m"'
n	7
```

```console runnable
$ mysql learner -N -B -e 'select json_keys(histogram) from information_schema.column_statistics where table_name = "va_m"'
["buckets", "data-type", "auto-update", "null-values", "collation-id", "last-updated", "sampling-rate", "histogram-type", "number-of-buckets-specified"]
```

The whole histogram is one JSON document per column, with the buckets in it and the sampling rate it was built at recorded alongside. The difference from Postgres is the opt-in: there, one `analyze` fills in every column's distribution, and here the row counts are automatic while the distributions exist only for the columns somebody named.

```console runnable
$ mysql learner -N -B -e "analyze table va_m drop histogram on n"
learner.va_m	histogram	status	Histogram statistics removed for column 'n'.
```

## SQLite stores one line per index and is done

The engine with no versioning has nothing for a vacuum to remove either, and its command of that name is the full rewrite, which the previous lesson used to shrink a file. Its statistics are a single table.

```console runnable
$ sqlite3 va.db "create table t (id integer primary key, n int, s text); insert into t select value, value % 7, 'x' from generate_series(1, 5000); select count(*) from t;"
5000
$ sqlite3 va.db "select name from sqlite_master where type = 'table'"
t
```

```console runnable
$ sqlite3 va.db "create index t_n on t (n); analyze; select name from sqlite_master where type = 'table' order by name;"
sqlite_stat1
t
```

The command created a table to put its results in, which is a fair summary of how much machinery there is here.

```console runnable
$ sqlite3 va.db "select tbl, idx, stat from sqlite_stat1 order by idx"
t|t_n|5000 715
```

One row for one index, and the whole of the statistics is two numbers in a string: five thousand rows in the table, and seven hundred and fifteen rows per distinct value of the indexed column. That is enough for the only decision this planner makes often, which is whether an index is selective enough to be worth using.

```console runnable
$ sqlite3 va.db "explain query plan select count(*) from t where n = 3"
QUERY PLAN
`--SEARCH t USING COVERING INDEX t_n (n=?)
```

There is no histogram, no list of common values, no correlation and no per-column target, and for the size of database this engine is usually asked to hold, the absence is not felt. The one setting it does have bounds how long the command may spend.

```console runnable
$ sqlite3 va.db "pragma analysis_limit"
0
```

```console runnable
$ sqlite3 va.db "pragma optimize"
$ sqlite3 va.db "pragma page_count; pragma freelist_count"
29
0
```

Zero means no limit, so `analyze` reads every index completely. Setting it to a few hundred makes the command read that many rows per index and stop, which is the recommended way to run it on a database that is open for business. The command on the line after it is the one an application is meant to call before closing a long-lived connection: it works out which tables have changed enough to be worth re-analyzing and analyzes only those, printing nothing when there is nothing to do, which is the case here.

## What to take from this

`vacuum` is about space and visibility. It does not need a window, it does not block readers, it does not shorten the file except from the end, and its expensive half is the index scan. `analyze` is about guesses. It reads a sample, writes one row per column, and its absence shows up as a plan that chose the wrong access method for a row count that was never measured.

They are typed together out of habit and because one command accepts the other as an option. The habit is a good one. The reason to know they are separate is that when something goes wrong, the symptom tells you which of the two was missing: a file that will not stop growing is a vacuum problem, and a query that suddenly picked a sequential scan over a perfectly good index is a statistics problem, and the fix for one does nothing at all for the other.

```quiz
id: va-reltuples-minus-one
question: "A table reports relpages 0 and reltuples -1. What does that mean?"
options:
  - text: Neither vacuum nor analyze has ever run on it, so there are no stored estimates
    correct: true
  - text: The table is empty
    correct: false
  - text: The statistics are stale and need refreshing
    correct: false
  - text: The table has been dropped but not yet removed from the catalog
    correct: false
explain: "Minus one is the value chosen to mean unmeasured, precisely so that it cannot be confused with zero, which is the honest answer for an empty table. The planner needs to tell those two cases apart."
```

```quiz
id: va-estimate-without-stats
question: "Without statistics, the planner estimated 26 rows for an equality test that really matches 714. Where did 26 come from?"
options:
  - text: A fixed default fraction of an estimated row count that was itself derived from the file size
    correct: true
  - text: A sample of the table taken during planning
    correct: false
  - text: The number of pages in the table
    correct: false
  - text: The most recent similar query's actual row count
    correct: false
explain: "Two guesses multiplied. The planner assumes an equality test on a column with no statistics matches a small fixed fraction, and it works the table's row count out from the real size of the file on disk rather than from the catalog, which says -1."
```

```quiz
id: va-n-distinct-negative
question: "pg_stats reports n_distinct as -1 for a column. What is being said?"
options:
  - text: There is one distinct value per row, stored as a ratio so it stays correct as the table grows
    correct: true
  - text: The column was not analyzed
    correct: false
  - text: Every value in the column is null
    correct: false
  - text: The count of distinct values could not be estimated
    correct: false
explain: "A negative value in that column is a ratio rather than a count. Minus one means unique. Storing the ratio is what keeps the estimate right after the table doubles, which a stored count would not do."
```

```quiz
id: va-sample-size
question: "With default_statistics_target at 100, how much of a fifty-million-row table does ANALYZE read?"
options:
  - text: About thirty thousand rows, from pages chosen at random
    correct: true
  - text: All of it, because exact statistics are the point
    correct: false
  - text: One hundred rows per column
    correct: false
  - text: A fixed one per cent of the table
    correct: false
explain: "The sample is three hundred times the target, so a hundred gives thirty thousand rows regardless of table size. That keeps the command cheap enough to run often, and is why a very large, very skewed column sometimes needs the target raised for it."
```

```quiz
id: va-mcv-or-histogram
question: "A column has seven distinct values. Its pg_stats row has a most_common_vals array and a null histogram_bounds. Why?"
options:
  - text: All seven values fit in the list of common values, so there is no remainder for a histogram to describe
    correct: true
  - text: Histograms are only built for text columns
    correct: false
  - text: The histogram was not built because the column has no index
    correct: false
  - text: The column target is too low for a histogram
    correct: false
explain: "The two arrays divide the work. Values popular enough to be listed individually go in the first; whatever is left over is described by the second. With seven values and a hundred slots there is nothing left over."
```

```quiz
id: va-full-differences
question: "What does VACUUM FULL do that an ordinary VACUUM does not?"
options:
  - text: Rewrites the table into a new file, so the space returns to the operating system and the indexes are rebuilt
    correct: true
  - text: Removes dead versions that an ordinary vacuum is not allowed to touch
    correct: false
  - text: Updates the statistics as well
    correct: false
  - text: Runs the index scan that the ordinary form skips
    correct: false
explain: "It is a rewrite, not a thorough vacuum. It obeys exactly the same horizon as the ordinary form about which versions are dead. What it buys is a smaller file and fresh indexes, at the price of a second copy on disk and a lock that excludes readers."
```

```quiz
id: va-which-waits
question: "A session is sitting in a transaction that has read the table. An ordinary VACUUM and a VACUUM FULL are issued. Which has to wait?"
options:
  - text: Only the full one, because its lock conflicts with the reader's
    correct: true
  - text: Both, because any vacuum needs exclusive access
    correct: false
  - text: Neither, because a reader never blocks maintenance
    correct: false
  - text: Only the ordinary one, because it has to wait for the snapshot to close
    correct: false
explain: "The ordinary form takes a lock readers do not conflict with and starts at once - the open snapshot limits what it may remove, which is a different thing from making it wait. The full form needs to exclude everybody, so it queues behind the reader."
```

```quiz
id: va-index-cleanup-off
question: "After VACUUM with index_cleanup off, the report says nine pages still have a thousand dead item identifiers. What does the next ordinary vacuum have to do?"
options:
  - text: The full index scan that was skipped, even though there are no dead versions left to remove
    correct: true
  - text: Nothing, because the dead versions were already removed
    correct: false
  - text: Remove the thousand dead versions it skipped
    correct: false
  - text: Rebuild the index from scratch
    correct: false
explain: "The versions went but their line pointers could not be freed while an index still pointed at them. The work is deferred rather than saved. The switch exists to make an urgent vacuum finish quickly, not to make vacuuming cheaper overall."
```

```quiz
id: va-mysql-n-rows
question: "On InnoDB, ANALYZE TABLE on a five-thousand-row table stores n_rows as 5005, and a second run stores a different number. Why?"
options:
  - text: The row count is extrapolated from a sample of twenty pages, so it is an estimate every time
    correct: true
  - text: Rows were inserted between the two runs
    correct: false
  - text: The count includes undo log entries for old versions
    correct: false
  - text: The statistics are cached and the second run read a stale value
    correct: false
explain: "The sample size is a setting, twenty pages by default, and the count is projected from it. This is the sharp difference from Postgres, where analyzing a small table reads all of it. Reporting the information schema's row count as the number of rows in a MySQL table is wrong by an unpredictable margin."
```

```mistakes
- mistake: Treating VACUUM and ANALYZE as two halves of one job.
  fix: One is about space and visibility, the other about planner guesses. A growing file is a vacuum problem and a plan that ignored an index is a statistics problem, and neither fix helps the other.
- mistake: Running VACUUM FULL because the ordinary vacuum did not shrink the file.
  fix: Not shrinking is the ordinary form working correctly. The full form needs room for a second copy and excludes readers for the whole rewrite, so it belongs in a maintenance window and only when the space is genuinely needed back.
- mistake: Reading relpages or reltuples as the current size of a table.
  fix: They are estimates written by the last vacuum or analyze, and -1 means never measured. For a current answer use the size functions, or count the rows.
- mistake: Assuming ANALYZE read the whole table.
  fix: It reads three hundred rows per unit of the statistics target, about thirty thousand by default, however large the table. On a small table that is everything; on a large one it is a sample, which is why one skewed column sometimes needs its own target raised.
- mistake: Raising default_statistics_target server-wide to fix one column's estimates.
  fix: The target is settable per column. Raising it everywhere multiplies the sampling work and the planning time for every table on the server to fix one of them.
- mistake: Expecting VACUUM to wait until no transactions are open.
  fix: It starts immediately; its lock does not conflict with readers or writers. What an open snapshot changes is which dead versions it is allowed to remove, which is why a vacuum can run, report success and reclaim nothing.
- mistake: Using index_cleanup off as a way to make routine vacuuming cheaper.
  fix: It defers the index scan rather than avoiding it, and leaves dead line pointers that the next vacuum must still clear. It is an emergency switch for getting one urgent vacuum finished.
- mistake: Diagnosing a slow vacuum without looking at the progress view.
  fix: An index vacuum count above one means the dead line pointers did not fit in memory and every index is being scanned more than once. That is a memory setting, not anything about the table.
- mistake: Reporting the information schema's row count as the number of rows in a MySQL table.
  fix: It is projected from a twenty-page sample and changes between runs. Only a count query gives the real number there.
- mistake: Expecting SQLite's ANALYZE to produce anything like pg_stats.
  fix: It writes one row per index holding a row count and an average rows-per-value. There is no histogram, no list of common values and no correlation, and pragma optimize is the call an application should make instead of running ANALYZE itself.
```

## Practice

Three tasks. The first reads a vacuum report, the second takes a row estimate from wrong to right, and the third uses the rewrite and the two switches.

```task
id: xv-read-the-report
title: Read one vacuum report
goal: |
  Work in `/home/learner/lab/va-lab/one`. The table `va_p (id int primary key, s text)` holds five
  thousand rows whose text column is sixty copies of the letter x, with autovacuum turned off.

  Update every row in a way that changes no value, then record the table's page count and its dead row
  count from the statistics view, separated by a pipe.

  Then vacuum it with the reporting turned on, capturing the whole report to a file, and from that file
  write out the four lines that describe what happened - the ones labelled pages, tuples, visibility map
  and the index - for the table itself and not for its out-of-line storage table, in the order the
  report gives them.

  Then record how many information lines the whole report contained.

  Finally record the page count, live rows, dead rows and vacuum count after the vacuum, separated by
  pipes.

  Write four files:

  - `churn.txt`: one line, the pages and dead rows after the update.
  - `report.txt`: four lines, taken from the report.
  - `infos.txt`: one line, the number of information lines in the report.
  - `after.txt`: one line, the four numbers after the vacuum.
folder: /home/learner/lab/va-lab/one
setup: |
  mkdir -p /home/learner/lab/va-lab/one
  rm -f /home/learner/lab/va-lab/one/*.txt
  psql -q -c "drop table if exists va_p" 2>/dev/null
  psql -q -c "create table va_p (id int primary key, s text) with (autovacuum_enabled = off)" -c "insert into va_p select g, repeat('x', 60) from generate_series(1, 5000) g"
hints:
  - 'An update that sets a column to itself still writes a new version of every row.'
  - 'The report arrives on standard error, so redirecting it to a file needs both streams.'
  - 'The out-of-line storage table appears in the report under a name containing pg_toast, which is a place to stop reading.'
checks:
  - name: The update doubled the file and left five thousand dead rows
    run: cd /home/learner/lab/va-lab/one && test -s churn.txt && cat churn.txt
    expect: |
      124|5000
  - name: The four lines of the report, in order
    run: cd /home/learner/lab/va-lab/one && test -s report.txt && cat report.txt
    expect: |
      pages: 0 removed, 124 remain, 124 scanned (100.00% of total), 0 eagerly scanned
      tuples: 5000 removed, 5000 remain, 0 are dead but not yet removable
      visibility map: 124 pages set all-visible, 61 pages set all-frozen (0 were all-visible)
      index scan needed: 62 pages from table (50.00% of total) had 5000 dead item identifiers removed
  - name: One vacuum on one table reported on two relations
    run: cd /home/learner/lab/va-lab/one && test -s infos.txt && cat infos.txt
    expect: |
      4
  - name: Dead rows gone, file the same size
    run: cd /home/learner/lab/va-lab/one && test -s after.txt && cat after.txt
    expect: |
      124|5000|0|1
solution: |
  cd /home/learner/lab/va-lab/one
  psql -q -c "update va_p set s = s"
  psql -tA -F '|' -c "select pg_relation_size('va_p') / 8192, n_dead_tup from pg_stat_all_tables where relname = 'va_p'" > churn.txt
  psql -c "vacuum (verbose) va_p" > vac.txt 2>&1
  awk '/pg_toast/ {exit} /^pages:|^tuples:|^visibility map:|^index scan/' vac.txt > report.txt
  grep -c "^INFO:" vac.txt > infos.txt
  psql -tA -F '|' -c "select pg_relation_size('va_p') / 8192, n_live_tup, n_dead_tup, vacuum_count from pg_stat_all_tables where relname = 'va_p'" > after.txt
  cat churn.txt report.txt infos.txt after.txt
```

```task
id: xv-from-wrong-to-right
title: Take a row estimate from wrong to right
goal: |
  Work in `/home/learner/lab/va-lab/two`. The table `va_q (id int primary key, n int)` holds five
  thousand rows where the second column is the id modulo seven, with autovacuum turned off, and nothing
  has analyzed it.

  Record the two stored estimates for the table as it is, separated by a pipe.

  Then record the planner's row estimate for a count of the rows where the second column equals three -
  the number from the plan, not the plan - then analyze the table and record the same estimate again,
  both on one line separated by a pipe.

  Then record the two stored estimates after the analyze together with the true number of matching
  rows, separated by pipes.

  Finally record how many histogram boundaries the id column has at the default setting, then set that
  column's statistics target to ten, analyze again, and record the number of boundaries once more, one
  per line.

  Write four files:

  - `before.txt`: one line, the stored estimates for the unanalyzed table.
  - `estimate.txt`: one line, the planner's guess before and after the analyze.
  - `after.txt`: one line, the stored estimates and the true count.
  - `bounds.txt`: two lines, the boundary counts at the two targets.
folder: /home/learner/lab/va-lab/two
setup: |
  mkdir -p /home/learner/lab/va-lab/two
  rm -f /home/learner/lab/va-lab/two/*.txt
  psql -q -c "drop table if exists va_q" 2>/dev/null
  psql -q -c "create table va_q (id int primary key, n int) with (autovacuum_enabled = off)" -c "insert into va_q select g, g % 7 from generate_series(1, 5000) g"
hints:
  - 'The two stored estimates are columns of the catalog table that has one row per relation.'
  - 'The estimate is in the plan line for the scan rather than the line above it, in a field named rows, which can be cut out of the text.'
  - 'The number of boundaries is the length of the histogram array in the statistics view.'
checks:
  - name: Nothing has measured the table yet
    run: cd /home/learner/lab/va-lab/two && test -s before.txt && cat before.txt
    expect: |
      0|-1
  - name: The guess before and after one analyze
    run: cd /home/learner/lab/va-lab/two && test -s estimate.txt && cat estimate.txt
    expect: |
      26|714
  - name: The stored estimates, and the number that was being guessed at
    run: cd /home/learner/lab/va-lab/two && test -s after.txt && cat after.txt
    expect: |
      23|5000|714
  - name: A hundred buckets, then ten
    run: cd /home/learner/lab/va-lab/two && test -s bounds.txt && cat bounds.txt
    expect: |
      101
      11
solution: |
  cd /home/learner/lab/va-lab/two
  psql -tA -F '|' -c "select relpages, reltuples from pg_class where relname = 'va_q'" > before.txt
  G=$(psql -tAc "explain select count(*) from va_q where n = 3" | sed -n '2p' | grep -o 'rows=[0-9]*' | cut -d= -f2)
  psql -q -c "analyze va_q"
  A=$(psql -tAc "explain select count(*) from va_q where n = 3" | sed -n '2p' | grep -o 'rows=[0-9]*' | cut -d= -f2)
  echo "$G|$A" > estimate.txt
  psql -tA -F '|' -c "select relpages, reltuples, (select count(*) from va_q where n = 3) from pg_class where relname = 'va_q'" > after.txt
  psql -tAc "select array_length(histogram_bounds, 1) from pg_stats where tablename = 'va_q' and attname = 'id'" > bounds.txt
  psql -q -c "alter table va_q alter column id set statistics 10" -c "analyze va_q"
  psql -tAc "select array_length(histogram_bounds, 1) from pg_stats where tablename = 'va_q' and attname = 'id'" >> bounds.txt
  cat before.txt estimate.txt after.txt bounds.txt
```

```task
id: xv-the-rewrite-and-the-switches
title: The rewrite and the two switches
goal: |
  Work in `/home/learner/lab/va-lab/three`. Three tables exist, all with autovacuum turned off:
  `va_r (id int primary key, s text)` with five thousand rows of sixty copies of the letter y,
  `va_s (id int primary key, s text)` with three hundred rows of a hundred copies of the letter z, and
  `va_u (id int primary key, n int)` with two thousand rows, already vacuumed.

  Delete every row of the first table whose id is even, vacuum it, and record the page count of the
  table and of its primary key index, separated by a pipe. Then rewrite the table with the full form and
  record the same pair again, followed by whether the table is now in a different file than it was
  before the rewrite.

  For the second table, record its page count as loaded, then delete every row whose id is above a
  hundred, vacuum it with truncation turned off and record the page count, then vacuum it again without
  that option and record it once more - three numbers on one line separated by pipes.

  For the third table, delete every row whose id is even, vacuum it with the reporting turned on and
  index cleanup turned off, and keep the line about the index scan. Then vacuum it again with the
  reporting on and no other options, and keep that line too.

  Write four files:

  - `before.txt`: one line, the two page counts after the ordinary vacuum.
  - `after.txt`: one line, the two page counts after the rewrite and whether the file changed.
  - `trunc.txt`: one line, the three page counts of the second table.
  - `index.txt`: two lines, the index scan line from each of the two reports.
folder: /home/learner/lab/va-lab/three
setup: |
  mkdir -p /home/learner/lab/va-lab/three
  rm -f /home/learner/lab/va-lab/three/*.txt
  psql -q -c "drop table if exists va_r" -c "drop table if exists va_s" -c "drop table if exists va_u" 2>/dev/null
  psql -q -c "create table va_r (id int primary key, s text) with (autovacuum_enabled = off)" -c "insert into va_r select g, repeat('y', 60) from generate_series(1, 5000) g"
  psql -q -c "create table va_s (id int primary key, s text) with (autovacuum_enabled = off)" -c "insert into va_s select g, repeat('z', 100) from generate_series(1, 300) g"
  psql -q -c "create table va_u (id int primary key, n int) with (autovacuum_enabled = off)" -c "insert into va_u select g, g from generate_series(1, 2000) g" -c "vacuum va_u"
hints:
  - 'Which file a table lives in is a column of the catalog table with one row per relation, and it has to be recorded before the rewrite to be compared after it.'
  - 'Both switches are written inside the parentheses that VERBOSE also goes in, with a value of off.'
  - 'The line to keep from each report begins with the words index scan, and the two reports do not word it the same way.'
checks:
  - name: Half the rows gone and the file the same size
    run: cd /home/learner/lab/va-lab/three && test -s before.txt && cat before.txt
    expect: |
      62|16
  - name: The rewrite halved both and moved the table to a new file
    run: cd /home/learner/lab/va-lab/three && test -s after.txt && cat after.txt
    expect: |
      31|9|t
  - name: Truncation off kept the file long until the next vacuum
    run: cd /home/learner/lab/va-lab/three && test -s trunc.txt && cat trunc.txt
    expect: |
      6|6|2
  - name: The skipped index scan, and the next vacuum doing it
    run: cd /home/learner/lab/va-lab/three && test -s index.txt && cat index.txt
    expect: |
      index scan bypassed: 9 pages from table (100.00% of total) have 1000 dead item identifiers
      index scan needed: 9 pages from table (100.00% of total) had 1000 dead item identifiers removed
solution: |
  cd /home/learner/lab/va-lab/three
  psql -q -c "delete from va_r where id % 2 = 0" -c "vacuum va_r"
  psql -tA -F '|' -c "select pg_relation_size('va_r') / 8192, pg_relation_size('va_r_pkey') / 8192" > before.txt
  N=$(psql -tAc "select relfilenode from pg_class where relname = 'va_r'")
  psql -q -c "vacuum full va_r"
  psql -tA -F '|' -c "select pg_relation_size('va_r') / 8192, pg_relation_size('va_r_pkey') / 8192, relfilenode <> $N from pg_class where relname = 'va_r'" > after.txt
  P1=$(psql -tAc "select pg_relation_size('va_s') / 8192")
  psql -q -c "delete from va_s where id > 100" -c "vacuum (truncate off) va_s"
  P2=$(psql -tAc "select pg_relation_size('va_s') / 8192")
  psql -q -c "vacuum va_s"
  P3=$(psql -tAc "select pg_relation_size('va_s') / 8192")
  echo "$P1|$P2|$P3" > trunc.txt
  psql -q -c "delete from va_u where id % 2 = 0"
  psql -c "vacuum (verbose, index_cleanup off) va_u" 2>&1 | grep "^index scan" > index.txt
  psql -c "vacuum (verbose) va_u" 2>&1 | grep "^index scan" >> index.txt
  cat before.txt after.txt trunc.txt index.txt
```
