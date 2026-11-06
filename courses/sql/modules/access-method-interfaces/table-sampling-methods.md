---
id: table-sampling-methods
title: "Table sampling methods"
objective: "Sample with `TABLESAMPLE` and the built-in methods, and say what a sampling method must provide."
objectives:
  - "Sample a table with SYSTEM and BERNOULLI and say which one your question needs."
  - "Read a Sample Scan plan and the method and seed it names."
  - "Register a sampling method of your own and say why that is one statement."
  - "Say what the other two engines offer in place of the clause."
---

A table access method hands rows up. A sampling method hands up some of them.

`TABLESAMPLE` is the SQL standard clause for that, and it has the smallest interface of anything in this module: a sampling method is one function that returns a handler, and the handler says how many pages or rows the scan should look at and which of them to keep. There is no catalogue of sampling methods at all, which is the difference from the last two lessons worth carrying through this one: a table access method and an index access method are catalogue rows with names and dependencies, while a sampling method is only a function with the right return type.

Two methods ship in the server and two more ship as extensions, and the four of them differ in what they sample over: pages, rows, a count, or a time budget. The lesson reads all four, and the last section is the surprise that a sample is not a feature of the other two engines at all.

## The lab

A cluster of its own, with one table of a hundred thousand rows.

```console runnable
$ cd /home/learner/lab && rm -rf tsm && mkdir -p tsm && cd tsm && initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1 && printf '%s\n' "port = 5614" "unix_socket_directories = '/home/learner/lab/tsm'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf && pg_ctl -D pgd -l lab.log start > /dev/null 2>&1 && for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h /home/learner/lab/tsm -p 5614 -q && break; sleep 1; done; psql -w -X -h /home/learner/lab/tsm -p 5614 -d postgres -tAc "select current_setting('port') as the_port, version() like 'PostgreSQL 18%' as eighteen"
5614|t
```

```console runnable
$ psql -w -X -h /home/learner/lab/tsm -p 5614 -d postgres -c "select p.proname, p.prosrc, l.lanname from pg_proc p join pg_language l on l.oid = p.prolang where p.prorettype = 'tsm_handler'::regtype order by p.proname"
    proname     |        prosrc         | lanname  
----------------+-----------------------+----------
 bernoulli      | tsm_bernoulli_handler | internal
 system         | tsm_system_handler    | internal
 tsm_handler_in | tsm_handler_in        | internal
(3 rows)
```

Three functions return the handler type and only two of them are methods. `tsm_handler_in` is the input function of the type itself, which exists because `tsm_handler` is a type like any other and every type needs one; it is not a sampling method and nothing will sample with it. The two that are, `system` and `bernoulli`, are the two the standard defines.

Both are internal functions, meaning compiled into the server with no library to load. Note what is not here: no catalogue table of methods, no handler column, no dependency from a statement to a method. A method is a function, and the next sections show exactly how far that goes.

```console runnable
$ psql -w -X -h /home/learner/lab/tsm -p 5614 -d postgres -q -c "create table t (id int primary key, v int, label text)" -c "insert into t select i, i % 100, 'row ' || i from generate_series(1, 100000) as i" -c "analyze t"
```

```console runnable
$ psql -w -X -h /home/learner/lab/tsm -p 5614 -d postgres -tAc "select count(*) as rows_in_t, pg_relation_size('t') / 8192 as heap_pages, (count(*) / (pg_relation_size('t') / 8192))::int as rows_per_page from t"
100000|636|157
```

A hundred thousand rows in 636 pages, so about 157 rows to a page. That number is what the two methods differ over.

## SYSTEM takes pages, BERNOULLI takes rows

```console runnable
$ psql -w -X -h /home/learner/lab/tsm -p 5614 -d postgres -c "select (select count(*) from t tablesample system (10) repeatable (1)) as seed_1, (select count(*) from t tablesample system (10) repeatable (2)) as seed_2, (select count(*) from t tablesample system (10) repeatable (3)) as seed_3"
 seed_1 | seed_2 | seed_3 
--------+--------+--------
  10547 |  11304 |   7721
(1 row)
```

```console runnable
$ psql -w -X -h /home/learner/lab/tsm -p 5614 -d postgres -c "select (select count(*) from t tablesample bernoulli (10) repeatable (1)) as seed_1, (select count(*) from t tablesample bernoulli (10) repeatable (2)) as seed_2, (select count(*) from t tablesample bernoulli (10) repeatable (3)) as seed_3"
 seed_1 | seed_2 | seed_3 
--------+--------+--------
  10048 |   9952 |  10094
(1 row)
```

Ten per cent of the table, asked for six times. The three `system` answers are 10547, 11304 and 7721; the three `bernoulli` answers are 10048, 9952 and 10094. Both are honest samples of about ten per cent, and one is four times noisier than the other.

The reason is in the names. `SYSTEM` decides per page: it rolls once for each of the 636 pages and takes every row on the pages it keeps. Ten per cent of 636 is about 64 pages, so the answer is a multiple of a page's worth of rows and the error is the error of 64 coin flips. `BERNOULLI` decides per row: a hundred thousand flips, so the error is tiny - but it has to visit every row to flip for it.

`REPEATABLE` is the seed. With it the same statement gives the same sample for as long as the table does not change, which is what makes every number in this lesson reproducible; without it the server picks a seed and the count differs each time.

```console runnable
$ psql -w -X -h /home/learner/lab/tsm -p 5614 -d postgres -c "select 'system' as method, count(*) as rows, count(distinct (ctid::text::point)[0]) as pages_touched from t tablesample system (1) repeatable (7) union all select 'bernoulli', count(*), count(distinct (ctid::text::point)[0]) from t tablesample bernoulli (1) repeatable (7)"
  method   | rows | pages_touched 
-----------+------+---------------
 system    |  813 |             5
 bernoulli | 1009 |           510
(2 rows)
```

That is the whole difference in one reading. At one per cent, `system` returned 813 rows from 5 pages and `bernoulli` returned 1009 rows from 510 pages. Same fraction of the table, same cost of a flip, wholly different access pattern: five page reads against five hundred.

```console runnable
$ psql -w -X -h /home/learner/lab/tsm -p 5614 -d postgres -c "select (ctid::text::point)[0]::int as page, count(*) as rows_taken from t tablesample system (0.5) repeatable (3) group by 1 order by 1 limit 4"
 page | rows_taken 
------+------------
   96 |        157
  329 |        157
(2 rows)
```

```console runnable
$ psql -w -X -h /home/learner/lab/tsm -p 5614 -d postgres -c "select (ctid::text::point)[0]::int as page, count(*) as rows_taken from t tablesample bernoulli (0.5) repeatable (3) group by 1 order by 1 limit 4"
 page | rows_taken 
------+------------
    0 |          1
    1 |          2
    2 |          1
    8 |          1
(4 rows)
```

And this is why a `system` sample is not a random sample of rows. At half a per cent it took two pages and every row on both of them. If rows that sit together are alike - a table loaded in date order, or clustered on a key, which is what [[physical-storage]] is about - a `system` sample inherits that. `bernoulli` takes one or two rows per page and skips most pages entirely, which is a random sample of rows and costs a full scan to get.

```console runnable
$ psql -w -X -h /home/learner/lab/tsm -p 5614 -d postgres -c "select count(*) as rows, min(id) as lowest_id, max(id) as highest_id, round(avg(v), 2) as average_v from t tablesample bernoulli (1) repeatable (5)"
 rows | lowest_id | highest_id | average_v 
------+-----------+------------+-----------
 1003 |        64 |      99956 |     49.22
(1 row)
```

```console runnable
$ psql -w -X -h /home/learner/lab/tsm -p 5614 -d postgres -tAc "select round(avg(v), 2) as average_v_over_every_row from t"
49.50
```

A one per cent `bernoulli` sample estimated the average of a column as 49.22 where the real answer over every row is 49.50, from a thousandth of the reads. That is what sampling is for.

## The plan node

```console runnable
$ psql -w -X -h /home/learner/lab/tsm -p 5614 -d postgres -tc "explain (costs off) select count(*) from t tablesample system (10) repeatable (1)"
 Aggregate
   ->  Sample Scan on t
         Sampling: system ('10'::real) REPEATABLE ('1'::double precision)
```

```console runnable
$ psql -w -X -h /home/learner/lab/tsm -p 5614 -d postgres -tc "explain (costs off) select count(*) from t tablesample system (10)"
 Aggregate
   ->  Sample Scan on t
         Sampling: system ('10'::real)
```

One node, `Sample Scan`, with a `Sampling` line naming the method and the arguments it was given. Without `REPEATABLE` that line has no seed on it, which is the plan telling you the result is not reproducible.

```console runnable
$ psql -w -X -h /home/learner/lab/tsm -p 5614 -d postgres -tc "explain select count(*) from t tablesample system (10) repeatable (1)"
 Aggregate  (cost=381.00..381.01 rows=1 width=8)
   ->  Sample Scan on t  (cost=0.00..356.00 rows=10000 width=0)
         Sampling: system ('10'::real) REPEATABLE ('1'::double precision)
```

```console runnable
$ psql -w -X -h /home/learner/lab/tsm -p 5614 -d postgres -tc "explain select count(*) from t tablesample bernoulli (10) repeatable (1)"
 Aggregate  (cost=761.00..761.01 rows=1 width=8)
   ->  Sample Scan on t  (cost=0.00..736.00 rows=10000 width=0)
         Sampling: bernoulli ('10'::real) REPEATABLE ('1'::double precision)
```

The costs are the interesting pair. Both estimate 10000 rows, because the planner multiplies the table's row count by the percentage and does not care how the method works. The cost differs: 356 for `system` and 736 for `bernoulli`. `system` pays for a tenth of the pages, `bernoulli` pays for all of them plus a flip per row. The method told the planner that, through the callback that estimates a scan's size, which is where every number in [[explain-and-the-planner]] comes from.

```console runnable
$ psql -w -X -h /home/learner/lab/tsm -p 5614 -d postgres -tc "explain (analyze, timing off, costs off, buffers off, summary off) select count(*) from t tablesample system (1) repeatable (1)"
 Aggregate (actual rows=1.00 loops=1)
   ->  Sample Scan on t (actual rows=1099.00 loops=1)
         Sampling: system ('1'::real) REPEATABLE ('1'::double precision)
```

```console runnable
$ psql -w -X -h /home/learner/lab/tsm -p 5614 -d postgres -c "select (select count(*) from t tablesample system (0) repeatable (1)) as none_at_all, (select count(*) from t tablesample system (100) repeatable (1)) as all_of_it, (select count(*) from t tablesample bernoulli (100) repeatable (1)) as all_of_it_again"
 none_at_all | all_of_it | all_of_it_again 
-------------+-----------+-----------------
           0 |    100000 |          100000
(1 row)
```

Nought per cent is no rows and a hundred per cent is the whole table through both methods, which is the clause behaving as arithmetic rather than as a special case.

## What the clause refuses

```console runnable
$ psql -w -X -h /home/learner/lab/tsm -p 5614 -d postgres -c "select count(*) from t tablesample system (120) repeatable (1)" 2>&1 | head -1
ERROR:  sample percentage must be between 0 and 100
```

```console runnable
$ psql -w -X -h /home/learner/lab/tsm -p 5614 -d postgres -c "select count(*) from t tablesample nosuch (10)" 2>&1 | head -1
ERROR:  tablesample method nosuch does not exist
```

```console runnable
$ psql -w -X -h /home/learner/lab/tsm -p 5614 -d postgres -c "select count(*) from t tablesample system (10, 20) repeatable (1)" 2>&1 | head -1
ERROR:  tablesample method system requires 1 argument, not 2
```

```console runnable
$ psql -w -X -h /home/learner/lab/tsm -p 5614 -d postgres -q -c "create view tv as select * from t" && psql -w -X -h /home/learner/lab/tsm -p 5614 -d postgres -c "select count(*) from tv tablesample system (10) repeatable (1)" 2>&1 | head -1
ERROR:  TABLESAMPLE clause can only be applied to tables and materialized views
```

```console runnable
$ psql -w -X -h /home/learner/lab/tsm -p 5614 -d postgres -c "select count(*) from (select * from t) as s tablesample system (10)" 2>&1 | head -1
ERROR:  syntax error at or near "tablesample"
```

Five refusals, and each one says something about the design. A percentage outside the range is the method's own check. A method that does not exist is a function lookup that failed, which is the error you get for a name that is not a function returning `tsm_handler` - note that it is not "relation does not exist" or "access method does not exist", because there is no catalogue to miss from. The wrong number of arguments is checked against the function's signature. A view cannot be sampled, because sampling means reading pages and a view has none, while a materialized view can and does later in the lesson. And a subquery cannot be sampled at all: that is a parse error, because the clause belongs to a table reference in the grammar.

## Two more methods, from extensions

```console runnable
$ psql -w -X -h /home/learner/lab/tsm -p 5614 -d postgres -c "select name, default_version, installed_version from pg_available_extensions where name like 'tsm%' order by name"
      name       | default_version | installed_version 
-----------------+-----------------+-------------------
 tsm_system_rows | 1.0             | 
 tsm_system_time | 1.0             | 
(2 rows)
```

```console runnable
$ psql -w -X -h /home/learner/lab/tsm -p 5614 -d postgres -q -c "create extension tsm_system_rows" -c "create extension tsm_system_time" && psql -w -X -h /home/learner/lab/tsm -p 5614 -d postgres -c "select p.proname, p.prosrc, l.lanname, e.extname from pg_proc p join pg_language l on l.oid = p.prolang left join pg_depend d on d.objid = p.oid and d.deptype = 'e' left join pg_extension e on e.oid = d.refobjid where p.prorettype = 'tsm_handler'::regtype order by p.proname"
    proname     |         prosrc          | lanname  |     extname     
----------------+-------------------------+----------+-----------------
 bernoulli      | tsm_bernoulli_handler   | internal | 
 system         | tsm_system_handler      | internal | 
 system_rows    | tsm_system_rows_handler | c        | tsm_system_rows
 system_time    | tsm_system_time_handler | c        | tsm_system_time
 tsm_handler_in | tsm_handler_in          | internal | 
(5 rows)
```

Two extensions ship with the server and each adds one method. Now five functions return the handler type: the two internal ones, the type's input function, and two new ones in C, each with its extension named beside it. That is the only way a sampling method is ever recorded anywhere - as a function that happens to belong to an extension.

```console runnable
$ psql -w -X -h /home/learner/lab/tsm -p 5614 -d postgres -c "select (select count(*) from t tablesample system_rows (100)) as first_call, (select count(*) from t tablesample system_rows (100)) as second_call, (select count(*) from t tablesample system_rows (1000000)) as more_than_the_table"
 first_call | second_call | more_than_the_table 
------------+-------------+---------------------
        100 |         100 |              100000
(1 row)
```

`system_rows` samples a number of rows rather than a percentage, which is what you want when you need exactly a hundred rows for a test fixture and do not care what fraction of the table that is. Asked for a hundred it gives a hundred, twice; asked for a million from a table of a hundred thousand it gives the whole table, because it stops when the table runs out.

```console runnable
$ psql -w -X -h /home/learner/lab/tsm -p 5614 -d postgres -tc "explain (costs off) select count(*) from t tablesample system_rows (100)"
 Aggregate
   ->  Sample Scan on t
         Sampling: system_rows ('100'::bigint)
```

```console runnable
$ psql -w -X -h /home/learner/lab/tsm -p 5614 -d postgres -c "select count(*) from t tablesample system_rows (10) repeatable (1)" 2>&1 | head -1
ERROR:  tablesample method system_rows does not support REPEATABLE
```

The argument is a count rather than a percentage, and the method does not support `REPEATABLE` at all. It says so in those words, which is the method declaring a limit of its own: the handler has a place to say whether a seed is accepted, and this one says no.

```console runnable
$ psql -w -X -h /home/learner/lab/tsm -p 5614 -d postgres -tc "explain (costs off) select count(*) from t tablesample system_time (5)"
 Aggregate
   ->  Sample Scan on t
         Sampling: system_time ('5'::double precision)
```

`system_time` is the fourth method and takes a number of milliseconds. It reads pages the way `system` does and stops when the budget is spent, so the number of rows depends on how fast the disk was that second. This lesson prints its plan and no count from it, for exactly that reason.

## A method is a function, and nothing else

```console runnable
$ psql -w -X -h /home/learner/lab/tsm -p 5614 -d postgres -c "create function mysample(internal) returns tsm_handler as 'tsm_system_handler' language internal"
CREATE FUNCTION
```

```console runnable
$ psql -w -X -h /home/learner/lab/tsm -p 5614 -d postgres -c "select (select count(*) from t tablesample mysample (10) repeatable (1)) as the_new_name, (select count(*) from t tablesample system (10) repeatable (1)) as the_built_in"
 the_new_name | the_built_in 
--------------+--------------
        10547 |        10547
(1 row)
```

That is the whole point of the lesson in two readings. A function taking `internal` and returning `tsm_handler`, whose body is the C symbol the built-in `system` method uses, is a new sampling method called `mysample` - and it gives the same 10547 rows for the same seed, because it is the same handler. No `create access method`, no catalogue row, no dependency: the parser resolves `TABLESAMPLE mysample (10)` by looking for a function of that name that returns `tsm_handler`.

```console runnable
$ psql -w -X -h /home/learner/lab/tsm -p 5614 -d postgres -c "select count(*) from t tablesample length (10)" 2>&1 | head -1
ERROR:  tablesample method length does not exist
```

```console runnable
$ psql -w -X -h /home/learner/lab/tsm -p 5614 -d postgres -c "select p.proname, pg_get_function_arguments(p.oid) as arguments, t.typname as returns from pg_proc p join pg_type t on t.oid = p.prorettype where p.proname = 'mysample'"
 proname  | arguments |   returns   
----------+-----------+-------------
 mysample | internal  | tsm_handler
(1 row)
```

`length` is a function that exists in every database and is not a sampling method, and the refusal is the same one a nonexistent name gets, because the lookup is by name and return type together. The catalogue holds `mysample` as what it is: one argument of type `internal`, returning `tsm_handler`.

```console runnable
$ psql -w -X -h /home/learner/lab/tsm -p 5614 -d postgres -q -c "drop function mysample(internal)" && psql -w -X -h /home/learner/lab/tsm -p 5614 -d postgres -c "select count(*) from t tablesample mysample (10) repeatable (1)" 2>&1 | head -1
ERROR:  tablesample method mysample does not exist
```

And dropping the function removes the method. There is nothing else to drop.

## What else can be sampled

```console runnable
$ psql -w -X -h /home/learner/lab/tsm -p 5614 -d postgres -tc "explain (costs off) select count(*) from t tablesample system (10) repeatable (1) where v = 5"
 Aggregate
   ->  Sample Scan on t
         Sampling: system ('10'::real) REPEATABLE ('1'::double precision)
         Filter: (v = 5)
```

```console runnable
$ psql -w -X -h /home/learner/lab/tsm -p 5614 -d postgres -c "select (select count(*) from t tablesample system (10) repeatable (1) where v = 5) as in_the_sample, (select count(*) from t where v = 5) as in_the_table"
 in_the_sample | in_the_table 
---------------+--------------
           101 |         1000
(1 row)
```

A condition on a sampled table is a filter above the sample, not a condition pushed into it. The sample is taken first and the condition is applied to what came back: 101 rows out of a ten per cent sample against 1000 in the whole table. There is no way to sample "ten per cent of the rows where v = 5" with this clause, because the method is given pages and rows, not a predicate.

```console runnable
$ psql -w -X -h /home/learner/lab/tsm -p 5614 -d postgres -q -c "create materialized view tm as select * from t where id <= 1000" && psql -w -X -h /home/learner/lab/tsm -p 5614 -d postgres -c "select (select count(*) from tm) as rows_in_the_view, (select count(*) from tm tablesample bernoulli (10) repeatable (1)) as sampled"
 rows_in_the_view | sampled 
------------------+---------
             1000 |     109
(1 row)
```

```console runnable
$ psql -w -X -h /home/learner/lab/tsm -p 5614 -d postgres -q -c "create table p (id int, v int) partition by range (id)" -c "create table p1 partition of p for values from (1) to (501)" -c "create table p2 partition of p for values from (501) to (1001)" -c "insert into p select i, i % 10 from generate_series(1, 1000) as i" -c "analyze p" && psql -w -X -h /home/learner/lab/tsm -p 5614 -d postgres -c "select (select count(*) from p tablesample bernoulli (10) repeatable (1)) as the_whole_hierarchy, (select count(*) from p1 tablesample bernoulli (10) repeatable (1)) as one_partition"
 the_whole_hierarchy | one_partition 
---------------------+---------------
                 104 |            52
(1 row)
```

A materialized view samples, because it has pages of its own. A partitioned table samples too, and the sample is taken from each partition in turn: 104 rows from the hierarchy and 52 from one of its two partitions.

```console runnable
$ psql -w -X -h /home/learner/lab/tsm -p 5614 -d postgres -tc "explain (costs off) select count(*) from t tablesample system (1) repeatable (1) join p1 on p1.id = t.id"
 Aggregate
   ->  Hash Join
         Hash Cond: (p1.id = t.id)
         ->  Seq Scan on p1
         ->  Hash
               ->  Sample Scan on t
                     Sampling: system ('1'::real) REPEATABLE ('1'::double precision)
```

A sampled table joins like any other relation. The `Sample Scan` is on the build side of a hash join here, and the rest of the plan is ordinary, which is the same separation as every other lesson in this module: the method decides which rows come out, the planner decides what to do with them.

## The table too small to sample by page

```console runnable
$ psql -w -X -h /home/learner/lab/tsm -p 5614 -d postgres -q -c "create table small (id int)" -c "insert into small select i from generate_series(1, 5) as i" && psql -w -X -h /home/learner/lab/tsm -p 5614 -d postgres -c "select (select count(*) from small tablesample system (50) repeatable (1)) as seed_1, (select count(*) from small tablesample system (50) repeatable (2)) as seed_2, (select count(*) from small tablesample system (50) repeatable (3)) as seed_3"
 seed_1 | seed_2 | seed_3 
--------+--------+--------
      5 |      0 |      5
(1 row)
```

```console runnable
$ psql -w -X -h /home/learner/lab/tsm -p 5614 -d postgres -c "select (select count(*) from small tablesample bernoulli (50) repeatable (1)) as seed_1, (select count(*) from small tablesample bernoulli (50) repeatable (2)) as seed_2, (select count(*) from small tablesample bernoulli (50) repeatable (3)) as seed_3"
 seed_1 | seed_2 | seed_3 
--------+--------+--------
      3 |      4 |      3
(1 row)
```

Fifty per cent of five rows. `bernoulli` gives three, four and three - about half, three times. `system` gives five, nought and five, because the five rows are on one page and half of one page is a coin flip: heads you get all five, tails you get none.

That is not a bug and it is the most useful thing to know about `SYSTEM`. The method's unit is the page, so on a table of a few pages it cannot approximate anything. Sample small tables with `BERNOULLI`, or do not sample them at all.

## The sample ANALYZE takes

```console runnable
$ psql -w -X -h /home/learner/lab/tsm -p 5614 -d postgres -c "show default_statistics_target"
 default_statistics_target 
---------------------------
 100
(1 row)
```

```console runnable
$ psql -w -X -h /home/learner/lab/tsm -p 5614 -d postgres -tAc "select 300 * current_setting('default_statistics_target')::int as rows_analyze_reads"
30000
```

`ANALYZE` samples too, and it does not use either of these methods. It has its own two-stage algorithm, and the size of the sample it takes is 300 times the statistics target: 30000 rows by default, whatever the size of the table. That is why statistics on a table of ten million rows cost the same to collect as statistics on a table of a hundred thousand.

```console runnable
$ psql -w -X -h /home/learner/lab/tsm -p 5614 -d postgres -c "select attname, n_distinct, array_length(most_common_vals, 1) as common_values, array_length(histogram_bounds, 1) as histogram_bounds from pg_stats where tablename = 't' order by attname"
 attname | n_distinct | common_values | histogram_bounds 
---------+------------+---------------+------------------
 id      |         -1 |               |              101
 label   |         -1 |               |              101
 v       |        100 |           100 |                 
(3 rows)
```

```console runnable
$ psql -w -X -h /home/learner/lab/tsm -p 5614 -d postgres -q -c "alter table t alter column v set statistics 10" -c "analyze t" && psql -w -X -h /home/learner/lab/tsm -p 5614 -d postgres -c "select attname, array_length(histogram_bounds, 1) as histogram_bounds from pg_stats where tablename = 't' and attname = 'v'"
 attname | histogram_bounds 
---------+------------------
 v       |               11
(1 row)
```

```console runnable
$ psql -w -X -h /home/learner/lab/tsm -p 5614 -d postgres -q -c "alter table t alter column v set statistics -1" -c "analyze t" && psql -w -X -h /home/learner/lab/tsm -p 5614 -d postgres -tAc "select attstattarget is null as back_to_the_default from pg_attribute where attrelid = 't'::regclass and attname = 'v'"
t
```

The target is what the sample buys. At the default, the key column gets a histogram of 101 boundaries and the hundred-value column gets all hundred of its values as common values and no histogram at all. Set the target to 10 for that column and the histogram comes back with 11 boundaries, because a target of N means N buckets. Set it to -1 and the column is back to following the default, which the catalogue records as a null.

## MySQL: the clause exists and the engine does not implement it

```console runnable
$ mysql learner -N -e "select version()"
8.4.11-0ubuntu0.26.04.1
```

```console runnable
$ mysql learner -N -e "set session cte_max_recursion_depth = 20000; create table s (id int primary key, v int); insert into s with recursive n as (select 1 as i union all select i + 1 from n where i < 10000) select i, i % 100 from n; analyze table s"
learner.s	analyze	status	OK
```

```console runnable
$ mysql learner -e "select count(*) from s tablesample system (10)" 2>&1 | head -1
ERROR 3889 (HY000) at line 1: Secondary engine operation failed. Reason: "No secondary engine defined for at least one of the query tables".
```

That is the most interesting refusal in the lesson. The parser accepted `TABLESAMPLE SYSTEM (10)` - it is not a syntax error - and the server then said there is no secondary engine for the table. `TABLESAMPLE` in that engine is a feature of its analytics engine, not of the storage engine an ordinary table uses, so on a normal InnoDB table the clause parses and cannot run.

```console runnable
$ mysql learner -e "select (select count(*) from (select id from s order by rand(42) limit 100) as a) as first_call, (select count(*) from (select id from s order by rand(42) limit 100) as b) as second_call, (select count(*) from s where rand(7) < 0.01) as a_seeded_coin"
first_call	second_call	a_seeded_coin
100	100	93
```

What people use instead is the random function with a seed. Ordering by `rand(42)` and taking a hundred rows gives the same hundred rows twice, and a seeded comparison against a constant is a coin flip per row, which is `BERNOULLI` written by hand: 93 rows out of ten thousand for a one per cent flip.

```console runnable
$ mysql learner -e "explain format=tree select id from s order by rand(42) limit 5" | sed -e 's/\\n/\n/g'
EXPLAIN
-> Limit: 5 row(s)
    -> Sort: rand(42), limit input to 5 row(s) per chunk
        -> Stream results  (cost=1005 rows=10000)
            -> Covering index scan on s using PRIMARY  (cost=1005 rows=10000)
```

The plan is the price. A sort over every row, with the limit pushed into the sort, over a full index scan: ten thousand rows read and ordered to return five. That is the cost `TABLESAMPLE` exists to avoid, and on a table of a hundred million rows it is the difference between a second and an hour.

```console runnable
$ mysql learner -N -e "drop table s; select count(*) as learner_tables_left from information_schema.tables where table_schema = 'learner'"
0
```

## SQLite: no clause, and a modulus instead

```console runnable
$ cd /home/learner/lab/tsm && rm -f tsm.db && sqlite3 tsm.db "create table s (id integer primary key, v int); insert into s select value, value % 100 from generate_series(1, 10000); analyze; select count(*) as rows_in_s from s"
10000
```

```console runnable
$ cd /home/learner/lab/tsm && sqlite3 tsm.db "select count(*) from s tablesample system (10)" 2>&1 | head -1
Error: in prepare, near "system": syntax error
```

One file and one writer, and no sampling clause at all: the word is a syntax error, because the grammar has no place for it.

```console runnable
$ cd /home/learner/lab/tsm && sqlite3 tsm.db "select count(*) as every_hundredth_row from s where id % 100 = 0"
100
```

```console runnable
$ cd /home/learner/lab/tsm && sqlite3 tsm.db "explain query plan select id from s order by random() limit 5"
QUERY PLAN
|--SCAN s
`--USE TEMP B-TREE FOR ORDER BY
```

What that engine has is `random()`, which is not seedable, so a sample taken with it cannot be reproduced. Ordering by it costs a scan and a temporary B-tree, the same full sort the other engine needs. The deterministic alternative is arithmetic on the key - every hundredth row - which is not a random sample but is reproducible, cheap, and usually what a test fixture actually needs.

```console runnable
$ cd /home/learner/lab/tsm && sqlite3 tsm.db "select name from pragma_function_list where name in ('random', 'randomblob') order by name"
random
randomblob
```

```console runnable
$ cd /home/learner/lab/tsm && sqlite3 tsm.db "select count(*) as sampling_virtual_tables from pragma_module_list where name like '%sample%'"
0
```

Two random functions and no sampling module. The virtual table interface could carry one, since a module is free to return whatever rows it likes, but nothing in this build does.

## The three engines side by side

This server has `TABLESAMPLE` with four methods: two in the server sampling by page and by row, and two from extensions sampling by count and by time budget. A method is one function returning a handler, with no catalogue row of its own, so registering a second name for a built-in handler is one `create function` and dropping that function removes the method. The plan shows a `Sample Scan` naming the method and its arguments, the seed is optional and its absence is visible in the plan, and the method tells the planner what its scan will cost.

MySQL has the clause in its grammar and no implementation for ordinary tables, so a sample there is a seeded random function plus a sort over the whole table.

SQLite has neither the clause nor a seedable random function, so a reproducible sample there is arithmetic on a key.

What is the same: in none of the three does the sampling decide anything above itself. A sample is rows coming out of a relation, and everything above the scan - filters, joins, grouping - happens afterwards, which is why the clause can be one function in one engine and absent in another without changing the shape of a plan.

## Clearing up

```console runnable
$ cd /home/learner/lab/tsm && rm -f tsm.db && pg_ctl -D pgd -m fast stop > /dev/null 2>&1; cd /home/learner/lab && rm -rf tsm && echo dropped && pgrep -c postgres
dropped
9
```

```quiz
id: q-tsm-what-a-method-is
question: What is a sampling method, in catalogue terms?
options:
  - text: One function that takes internal and returns tsm_handler, with no catalogue row of its own
    correct: true
    explain: That is why registering a second name for a built-in handler is one create function, and dropping the function removes the method.
  - text: A row in pg_am with a handler column, like an index method
    why: Table and index methods are pg_am rows; sampling methods are not in pg_am at all.
  - text: An extension that must be created before the clause works
    why: Two methods are compiled into the server and need no extension.
  - text: A keyword in the grammar, with a fixed set of alternatives
    why: The method name is resolved as a function, which is how a new name can be added at runtime.
```
```quiz
id: q-tsm-system-vs-bernoulli
question: Why were the three SYSTEM samples 10547, 11304 and 7721 while the three BERNOULLI samples were all within one per cent of ten thousand?
options:
  - text: SYSTEM flips a coin per page and takes every row on the pages it keeps, so the error is the error of a few hundred flips
    correct: true
    explain: BERNOULLI flips per row, so a hundred thousand flips average out - at the price of visiting every row.
  - text: SYSTEM ignores the percentage and samples a fixed number of pages
    why: It uses the percentage; it applies it to pages rather than rows.
  - text: BERNOULLI reads the statistics first and corrects its count
    why: Neither method reads statistics; the difference is the unit each flips for.
  - text: The seeds were not applied to the SYSTEM samples
    why: All six were seeded, and each seed reproduces its own count exactly.
```
```quiz
id: q-tsm-pages-touched
question: At one per cent, SYSTEM returned 813 rows from 5 pages and BERNOULLI 1009 rows from 510. What does that tell you about the two?
options:
  - text: SYSTEM reads only the pages it keeps, while BERNOULLI must read the whole table to flip for every row
    correct: true
    explain: It is also why the plan costs 356 for one and 736 for the other.
  - text: BERNOULLI returned more rows because it sampled a larger fraction
    why: Both asked for one per cent; the row counts differ by noise, not by fraction.
  - text: SYSTEM compresses the pages it reads
    why: No page is compressed; SYSTEM simply visits fewer of them.
  - text: BERNOULLI read 510 pages because the table has 510 pages
    why: The table has 636 pages, and BERNOULLI returned at least one row from 510 of them.
```
```quiz
id: q-tsm-repeatable
question: What does REPEATABLE do, and how does a plan show its absence?
options:
  - text: It fixes the seed, so the same statement gives the same sample; without it the Sampling line has no seed on it
    correct: true
    explain: A plan that prints only the percentage is the server saying the result will differ next time.
  - text: It makes the sample a stable snapshot that survives updates to the table
    why: A changed table changes the sample even with the same seed.
  - text: It makes the server cache the sampled rows for later statements
    why: Nothing is cached; the seed only determines which rows are chosen.
  - text: It is required, and the clause fails without it
    why: It is optional, and three of the lesson's plans omit it.
```
```quiz
id: q-tsm-small-table
question: Fifty per cent of a five-row table gave 5, 0 and 5 rows under SYSTEM. Why?
options:
  - text: The five rows are on one page, and SYSTEM's unit is the page, so it is one coin flip for all of them
    correct: true
    explain: BERNOULLI on the same table gave three, four and three, which is why small tables are sampled with BERNOULLI or not at all.
  - text: The seeds happened to be unlucky and a fourth would have given two or three
    why: No seed can split one page, since SYSTEM takes all of its rows or none.
  - text: SYSTEM needs statistics and the table had not been analyzed
    why: Neither method consults statistics.
  - text: Fifty per cent is rounded up to a hundred and down to nought at random
    why: The percentage is applied to pages, and there is only one page to apply it to.
```
```quiz
id: q-tsm-filter
question: A ten per cent sample with a condition on it returned 101 rows where the table holds 1000 matching rows. What happened?
options:
  - text: The sample was taken first and the condition was applied to what came back, as a filter above the Sample Scan
    correct: true
    explain: There is no way to sample ten per cent of the matching rows with this clause, because the method is given pages and rows, not a predicate.
  - text: The condition was pushed into the sampling method, which skipped non-matching pages
    why: The plan shows the condition as a Filter above the node, not inside it.
  - text: The sample was taken from an index on that column
    why: A Sample Scan reads the table's pages; no index is involved.
  - text: The method sampled ten per cent of the matching rows and the count is a coincidence
    why: 101 is ten per cent of 1000 because ten per cent of the table was sampled first.
```
```quiz
id: q-tsm-system-rows
question: What are the two things tsm_system_rows does differently from the built-in system method?
options:
  - text: Its argument is a row count rather than a percentage, and it refuses REPEATABLE
    correct: true
    explain: Asked for a hundred rows it gives a hundred; asked for more rows than the table has it gives the whole table.
  - text: It samples rows individually, like bernoulli, and accepts a seed
    why: It reads pages the way system does, and it has no seed at all.
  - text: It is a catalogue row rather than a function
    why: It is a function in C that belongs to an extension, like every other method.
  - text: It takes a time budget and stops when the budget is spent
    why: That is tsm_system_time, the other extension.
```
```quiz
id: q-tsm-analyze-sample
question: How large a sample does ANALYZE take, and with which method?
options:
  - text: 300 times the statistics target - 30000 rows by default - with its own algorithm, not with system or bernoulli
    correct: true
    explain: The sample size does not grow with the table, which is why statistics cost the same to collect on ten million rows as on a hundred thousand.
  - text: Ten per cent of the table through system
    why: ANALYZE does not use the TABLESAMPLE methods, and its sample is a fixed number of rows.
  - text: Every row, which is why it needs a full scan
    why: It reads a sample of pages and rows, not the whole table.
  - text: As many rows as the histogram needs, which is 101
    why: 101 is the number of histogram boundaries at the default target, not the sample size.
```
```quiz
id: q-tsm-mysql-clause
question: In MySQL, TABLESAMPLE SYSTEM (10) on an InnoDB table was not a syntax error but still failed. Why?
options:
  - text: The clause is in the grammar but implemented only by that server's analytics engine, so an ordinary table has no engine to run it
    correct: true
    explain: The error named the missing secondary engine, which is the honest version of a parsed clause with nothing behind it.
  - text: The table had not been analyzed, so the percentage could not be applied
    why: The table was analyzed in the same statement batch; the refusal is about the engine.
  - text: SYSTEM is spelled differently in that engine
    why: The parser accepted the method name; it was execution that refused.
  - text: TABLESAMPLE there requires a REPEATABLE clause
    why: No seed would have helped, since the storage engine does not implement sampling at all.
```

## What to remember

- `TABLESAMPLE <method> (<arg>)` goes on a table reference, with an optional `REPEATABLE (<seed>)`. The plan node is `Sample Scan`, with a `Sampling:` line naming the method and its arguments.
- A sampling method is one function taking `internal` and returning `tsm_handler`. There is no catalogue of methods: no `pg_am` row, no handler column, no dependency. `create function mysample(internal) returns tsm_handler as 'tsm_system_handler' language internal` is a new method, and dropping the function removes it.
- `SYSTEM` decides per page and takes every row on the pages it keeps. `BERNOULLI` decides per row. Ten per cent of the same table gave 10547, 11304 and 7721 under one and 10048, 9952 and 10094 under the other.
- The cost of that difference is reads. At one per cent, `system` touched 5 pages and `bernoulli` touched 510 of 636. The planner prices the first at 356 and the second at 736, and both estimate the same 10000 rows.
- A `system` sample is not a random sample of rows. It is a random sample of pages, so rows that sit together are taken or skipped together. On a table of one page - five rows here - fifty per cent is one coin flip: five rows or none.
- `REPEATABLE` fixes the seed, and the same seed gives the same sample as long as the table does not change. Without it the `Sampling:` line has no seed on it, which is the plan saying the next run will differ.
- The percentage is arithmetic, not a special case: 0 gives no rows and 100 gives the whole table through both methods. Outside 0 to 100 the method itself raises `sample percentage must be between 0 and 100`.
- A method name that is not a function returning `tsm_handler` gets `tablesample method nosuch does not exist` - including `length`, which exists as a function. There is no "access method does not exist" error, because there is no catalogue to miss from.
- The clause applies to tables and materialized views only. A view gets `TABLESAMPLE clause can only be applied to tables and materialized views`; a subquery gets a syntax error, because the grammar has no place for it there.
- `tsm_system_rows` and `tsm_system_time` ship as extensions and add one method each. After creating both, five functions return `tsm_handler`: the two internal ones, the type's own input function `tsm_handler_in`, and the two new C ones with their extensions beside them.
- `system_rows` takes a row count rather than a percentage: a hundred asked for is a hundred returned, and a million from a table of a hundred thousand returns the whole table. It refuses a seed in those words - `does not support REPEATABLE` - which is a limit the handler declares.
- `system_time` takes milliseconds and stops when the budget is spent, so its row count depends on how fast the disk was. Read its plan, not its count.
- A condition on a sampled table is a `Filter:` above the `Sample Scan`: the sample is taken first and filtered after. A ten per cent sample held 101 of the table's 1000 matching rows. There is no way to sample a fraction of the matching rows with this clause.
- Materialized views sample because they have pages. A partitioned table samples per partition: 104 rows from the hierarchy, 52 from one of its two partitions. A `Sample Scan` joins like any other scan node.
- `ANALYZE` samples too, with its own algorithm rather than either of these methods, and its sample is 300 times the statistics target - 30000 rows by default, whatever the size of the table. A per-column target of N gives N histogram buckets; `set statistics -1` puts the column back on the default, which `pg_attribute` records as a null.
- MySQL parses `TABLESAMPLE SYSTEM (10)` and cannot run it on an InnoDB table: the feature belongs to its analytics engine, so the error names the missing secondary engine. What people write instead is `order by rand(42) limit N`, which is a sort over every row, or `where rand(7) < 0.01`, which is `BERNOULLI` by hand.
- SQLite has no sampling clause at all - the word is a syntax error - and its `random()` takes no seed, so a reproducible sample there is arithmetic on a key such as `id % 100 = 0`.

## Practical tasks

```task
id: p-tsm-the-two-methods-the-server-ships
title: "The two methods the server ships"
folder: /home/learner/lab/tsm-t1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/tsm-t1
  cd /home/learner/lab/tsm-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f methods.txt counts.txt pages.txt plans.txt initdb.log lab.log tsm3.db
goal: |
  1. Build a cluster of your own in `pgd` on port 5615 with its socket in this folder, no log line prefix and autovacuum off, start it, make `t (id int primary key, v int, label text)` of a hundred thousand rows where `v` is the key modulo a hundred and `label` is the word row and the key, analyze it, and stop the cluster and remove the directory at the end.
  2. Record in `methods.txt` the port and the rows and the heap pages, then the rows a page holds, then every function in the cluster that returns the sampling handler type with its source and its language.
  3. Record in `counts.txt` the rows a ten per cent `system` sample returns at seeds 1, 2 and 3, then the rows a ten per cent `bernoulli` sample returns at the same three seeds.
  4. Record in `pages.txt` the rows and the distinct pages each of the two methods touches at one per cent with seed 7, then the pages a half per cent `system` sample took with the rows it took from each, then the rows nought and a hundred per cent return. Record in `plans.txt` the plan a seeded `system` sample gets and the plan the same statement gets without a seed, both with costs off, then the plans a seeded `system` and a seeded `bernoulli` sample get with costs on.
hints:
  - 'The handler type is a type like any other, so one of the three functions that return it is not a sampling method at all'
  - 'A page number is the first half of a row address, and a ctid casts to a point'
  - 'Keep every sample seeded with REPEATABLE or no two runs of this will agree'
  - 'The row estimates are the same for both methods and the costs are not, which is the pair worth reading'
solution: |
  cd /home/learner/lab/tsm-t1
  W=/home/learner/lab/tsm-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5615" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5615 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5615 -d postgres"
  $Q -q -c "create table t (id int primary key, v int, label text)"
  $Q -q -c "insert into t select i, i % 100, 'row ' || i from generate_series(1, 100000) as i"
  $Q -q -c "analyze t"
  $Q -tAc "select current_setting('port') as the_port, (select count(*) from t) as rows_in_t, pg_relation_size('t') / 8192 as heap_pages" >> methods.txt
  $Q -tAc "select (count(*) / (pg_relation_size('t') / 8192))::int as rows_per_page from t" >> methods.txt
  $Q -tAc "select p.proname, p.prosrc, l.lanname from pg_proc p join pg_language l on l.oid = p.prolang where p.prorettype = 'tsm_handler'::regtype order by p.proname" >> methods.txt
  $Q -tAc "select (select count(*) from t tablesample system (10) repeatable (1)) as seed_1, (select count(*) from t tablesample system (10) repeatable (2)) as seed_2, (select count(*) from t tablesample system (10) repeatable (3)) as seed_3" >> counts.txt
  $Q -tAc "select (select count(*) from t tablesample bernoulli (10) repeatable (1)) as seed_1, (select count(*) from t tablesample bernoulli (10) repeatable (2)) as seed_2, (select count(*) from t tablesample bernoulli (10) repeatable (3)) as seed_3" >> counts.txt
  $Q -tAc "select 'system' as method, count(*) as rows, count(distinct (ctid::text::point)[0]) as pages_touched from t tablesample system (1) repeatable (7) union all select 'bernoulli', count(*), count(distinct (ctid::text::point)[0]) from t tablesample bernoulli (1) repeatable (7)" >> pages.txt
  $Q -tAc "select (ctid::text::point)[0]::int as page, count(*) as rows_taken from t tablesample system (0.5) repeatable (3) group by 1 order by 1" >> pages.txt
  $Q -tAc "select (select count(*) from t tablesample system (0) repeatable (1)) as none_at_all, (select count(*) from t tablesample system (100) repeatable (1)) as all_of_it, (select count(*) from t tablesample bernoulli (100) repeatable (1)) as all_of_it_again" >> pages.txt
  $Q -tc "explain (costs off) select count(*) from t tablesample system (10) repeatable (1)" | grep -vE "^$" | sed -E "s/^ //" >> plans.txt
  $Q -tc "explain (costs off) select count(*) from t tablesample system (10)" | grep -vE "^$" | sed -E "s/^ //" >> plans.txt
  $Q -tc "explain select count(*) from t tablesample system (10) repeatable (1)" | grep -vE "^$" | sed -E "s/^ //" >> plans.txt
  $Q -tc "explain select count(*) from t tablesample bernoulli (10) repeatable (1)" | grep -vE "^$" | sed -E "s/^ //" >> plans.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "The port, the rows, the pages and the three handlers"
    run: cd /home/learner/lab/tsm-t1 && test -s methods.txt && cat methods.txt
    expect: |
      5615|100000|636
      157
      bernoulli|tsm_bernoulli_handler|internal
      system|tsm_system_handler|internal
      tsm_handler_in|tsm_handler_in|internal
  - name: "Ten per cent of the table through both methods at three seeds"
    run: cd /home/learner/lab/tsm-t1 && test -s counts.txt && cat counts.txt
    expect: |
      10547|11304|7721
      10048|9952|10094
  - name: "The pages each method touched and the ends of the range"
    run: cd /home/learner/lab/tsm-t1 && test -s pages.txt && cat pages.txt
    expect: |
      system|813|5
      bernoulli|1009|510
      96|157
      329|157
      0|100000|100000
  - name: "The plan node, the seed, and what each method costs"
    run: cd /home/learner/lab/tsm-t1 && test -s plans.txt && cat plans.txt
    expect: |
      Aggregate
        ->  Sample Scan on t
              Sampling: system ('10'::real) REPEATABLE ('1'::double precision)
      Aggregate
        ->  Sample Scan on t
              Sampling: system ('10'::real)
      Aggregate  (cost=381.00..381.01 rows=1 width=8)
        ->  Sample Scan on t  (cost=0.00..356.00 rows=10000 width=0)
              Sampling: system ('10'::real) REPEATABLE ('1'::double precision)
      Aggregate  (cost=761.00..761.01 rows=1 width=8)
        ->  Sample Scan on t  (cost=0.00..736.00 rows=10000 width=0)
              Sampling: bernoulli ('10'::real) REPEATABLE ('1'::double precision)
```

```task
id: p-tsm-what-the-clause-refuses
title: "What the clause refuses, and two methods from an extension"
folder: /home/learner/lab/tsm-t2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/tsm-t2
  cd /home/learner/lab/tsm-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f refusals.txt extensions.txt ownname.txt small.txt initdb.log lab.log tsm3.db
goal: |
  1. Build a cluster of your own in `pgd` on port 5616 with its socket in this folder, no log line prefix and autovacuum off, start it, make `t (id int primary key, v int, label text)` of fifty thousand rows where `v` is the key modulo a hundred, analyze it, make a view over it, and stop the cluster and remove the directory at the end.
  2. Record in `refusals.txt` the port and the rows and the heap pages, then the first line of five refusals: a percentage of 120, a method called `nosuch`, `system` given two arguments, the view, and a subquery.
  3. Record in `extensions.txt` the two sampling extensions the build ships with their default version and whether each is not installed yet, then, once both are created, every function returning the handler type with its source and its language and where it came from, then the rows `system_rows` returns for a hundred twice and for a million, then the plan a `system_rows` sample gets, the refusal a seed gets from it, and the plan a `system_time` sample gets.
  4. Record in `ownname.txt` what registering a method called `mysample` over the built-in `system` handler prints, then the rows that name and the built-in method return for the same seed, then the refusal `length` gets, then the catalogue row for `mysample` with its arguments and its return type, then the refusal the name gets once the function is dropped. Record in `small.txt` the pages a five row table has, then the rows `system` and `bernoulli` return from it at fifty per cent with seeds 1, 2 and 3.
hints:
  - 'A refusal is one line here, and the rest of what the server prints is the statement and a caret'
  - 'The extension a function came from is a left join away, since three of the five belong to no extension'
  - 'A sampling method is a function returning tsm_handler, so registering one is create function and nothing else'
  - 'Fifty per cent of a one page table is one coin flip, so two of the three system answers will not be two or three'
solution: |
  cd /home/learner/lab/tsm-t2
  W=/home/learner/lab/tsm-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5616" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5616 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5616 -d postgres"
  $Q -q -c "create table t (id int primary key, v int, label text)"
  $Q -q -c "insert into t select i, i % 100, 'row ' || i from generate_series(1, 50000) as i"
  $Q -q -c "analyze t"
  $Q -q -c "create view tv as select * from t"
  $Q -tAc "select current_setting('port') as the_port, (select count(*) from t) as rows_in_t, pg_relation_size('t') / 8192 as heap_pages" >> refusals.txt
  $Q -c "select count(*) from t tablesample system (120) repeatable (1)" 2>&1 | head -1 >> refusals.txt
  $Q -c "select count(*) from t tablesample nosuch (10)" 2>&1 | head -1 >> refusals.txt
  $Q -c "select count(*) from t tablesample system (10, 20) repeatable (1)" 2>&1 | head -1 >> refusals.txt
  $Q -c "select count(*) from tv tablesample system (10) repeatable (1)" 2>&1 | head -1 >> refusals.txt
  $Q -c "select count(*) from (select * from t) as s tablesample system (10)" 2>&1 | head -1 >> refusals.txt
  $Q -tAc "select name, default_version, installed_version is null as not_installed_yet from pg_available_extensions where name like 'tsm%' order by name" >> extensions.txt
  $Q -q -c "create extension tsm_system_rows" -c "create extension tsm_system_time"
  $Q -tAc "select p.proname, p.prosrc, l.lanname, coalesce(e.extname, 'in the server') as comes_from from pg_proc p join pg_language l on l.oid = p.prolang left join pg_depend d on d.objid = p.oid and d.deptype = 'e' left join pg_extension e on e.oid = d.refobjid where p.prorettype = 'tsm_handler'::regtype order by p.proname" >> extensions.txt
  $Q -tAc "select (select count(*) from t tablesample system_rows (100)) as first_call, (select count(*) from t tablesample system_rows (100)) as second_call, (select count(*) from t tablesample system_rows (1000000)) as more_than_the_table" >> extensions.txt
  $Q -tc "explain (costs off) select count(*) from t tablesample system_rows (100)" | grep -vE "^$" | sed -E "s/^ //" >> extensions.txt
  $Q -c "select count(*) from t tablesample system_rows (10) repeatable (1)" 2>&1 | head -1 >> extensions.txt
  $Q -tc "explain (costs off) select count(*) from t tablesample system_time (5)" | grep -vE "^$" | sed -E "s/^ //" >> extensions.txt
  $Q -c "create function mysample(internal) returns tsm_handler as 'tsm_system_handler' language internal" >> ownname.txt
  $Q -tAc "select (select count(*) from t tablesample mysample (10) repeatable (1)) as the_new_name, (select count(*) from t tablesample system (10) repeatable (1)) as the_built_in" >> ownname.txt
  $Q -c "select count(*) from t tablesample length (10)" 2>&1 | head -1 >> ownname.txt
  $Q -tAc "select p.proname, pg_get_function_arguments(p.oid) as arguments, t.typname as returns from pg_proc p join pg_type t on t.oid = p.prorettype where p.proname = 'mysample'" >> ownname.txt
  $Q -q -c "drop function mysample(internal)"
  $Q -c "select count(*) from t tablesample mysample (10) repeatable (1)" 2>&1 | head -1 >> ownname.txt
  $Q -q -c "create table small (id int)" -c "insert into small select i from generate_series(1, 5) as i"
  $Q -tAc "select pg_relation_size('small') / 8192 as pages_in_small" >> small.txt
  $Q -tAc "select (select count(*) from small tablesample system (50) repeatable (1)) as seed_1, (select count(*) from small tablesample system (50) repeatable (2)) as seed_2, (select count(*) from small tablesample system (50) repeatable (3)) as seed_3" >> small.txt
  $Q -tAc "select (select count(*) from small tablesample bernoulli (50) repeatable (1)) as seed_1, (select count(*) from small tablesample bernoulli (50) repeatable (2)) as seed_2, (select count(*) from small tablesample bernoulli (50) repeatable (3)) as seed_3" >> small.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "The five refusals"
    run: cd /home/learner/lab/tsm-t2 && test -s refusals.txt && cat refusals.txt
    expect: |
      5616|50000|318
      ERROR:  sample percentage must be between 0 and 100
      ERROR:  tablesample method nosuch does not exist
      ERROR:  tablesample method system requires 1 argument, not 2
      ERROR:  TABLESAMPLE clause can only be applied to tables and materialized views
      ERROR:  syntax error at or near "tablesample"
  - name: "The two extensions and the methods they add"
    run: cd /home/learner/lab/tsm-t2 && test -s extensions.txt && cat extensions.txt
    expect: |
      tsm_system_rows|1.0|t
      tsm_system_time|1.0|t
      bernoulli|tsm_bernoulli_handler|internal|in the server
      system|tsm_system_handler|internal|in the server
      system_rows|tsm_system_rows_handler|c|tsm_system_rows
      system_time|tsm_system_time_handler|c|tsm_system_time
      tsm_handler_in|tsm_handler_in|internal|in the server
      100|100|50000
      Aggregate
        ->  Sample Scan on t
              Sampling: system_rows ('100'::bigint)
      ERROR:  tablesample method system_rows does not support REPEATABLE
      Aggregate
        ->  Sample Scan on t
              Sampling: system_time ('5'::double precision)
  - name: "A method of your own, and what is left once it is dropped"
    run: cd /home/learner/lab/tsm-t2 && test -s ownname.txt && cat ownname.txt
    expect: |
      CREATE FUNCTION
      5052|5052
      ERROR:  tablesample method length does not exist
      mysample|internal|tsm_handler
      ERROR:  tablesample method mysample does not exist
  - name: "A table too small to sample by page"
    run: cd /home/learner/lab/tsm-t2 && test -s small.txt && cat small.txt
    expect: |
      1
      5|0|5
      3|4|3
```

```task
id: p-tsm-what-else-samples-and-the-other-engines
title: "What else samples, what ANALYZE samples, and the other engines"
folder: /home/learner/lab/tsm-t3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/tsm-t3
  cd /home/learner/lab/tsm-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f elsewhere.txt analyze.txt mysql.txt sqlite.txt initdb.log lab.log tsm3.db
goal: |
  1. Build a cluster of your own in `pgd` on port 5617 with its socket in this folder, no log line prefix and autovacuum off, start it, make `t (id int primary key, v int, label text)` of twenty thousand rows where `v` is the key modulo a hundred, analyze it, make a materialized view of the first thousand rows and a range partitioned table of a thousand rows in two partitions, and stop the cluster and remove the directory at the end.
  2. Record in `elsewhere.txt` the port and the rows and the heap pages, then the plan a seeded ten per cent sample with a condition on `v` gets, then the rows that condition matches in the sample and in the whole table, then the rows the materialized view holds beside the rows a ten per cent sample of it returns, then the rows a ten per cent sample of the partitioned table and of one partition return, then the plan a sample joined to that partition gets.
  3. Record in `analyze.txt` the default statistics target and the rows `ANALYZE` reads at it, then every column of `t` with its distinct count and how many common values and histogram boundaries it has, then the histogram boundaries `v` has once its own target is 10, then whether its target is back to the default once it is set to -1.
  4. Record in `mysql.txt` what analyzing a table of ten thousand rows in the other server prints, then the first line a `TABLESAMPLE` statement gets on it, then the rows a seeded ordering returns twice beside the rows a seeded coin flip returns, then the plan tree of that ordering, then the tables left once it is dropped. Record in `sqlite.txt` the rows a table of ten thousand rows holds in the file based engine, then the first line a `TABLESAMPLE` statement gets, then every hundredth row counted, then the plan an ordering by the random function gets, then the two random functions the build has and how many of its modules are for sampling.
hints:
  - 'A condition on a sampled table is a filter above the sample, and the two counts should show which came first'
  - 'A per column statistics target of N means N histogram buckets, and -1 is recorded as a null rather than as -1'
  - 'The other server parses the clause and refuses to run it, and the reason it gives is the whole point'
  - 'The file based engine has no clause at all, so a reproducible sample there is arithmetic on the key'
solution: |
  cd /home/learner/lab/tsm-t3
  W=/home/learner/lab/tsm-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5617" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5617 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5617 -d postgres"
  $Q -q -c "create table t (id int primary key, v int, label text)"
  $Q -q -c "insert into t select i, i % 100, 'row ' || i from generate_series(1, 20000) as i"
  $Q -q -c "analyze t"
  $Q -tAc "select current_setting('port') as the_port, (select count(*) from t) as rows_in_t, pg_relation_size('t') / 8192 as heap_pages" >> elsewhere.txt
  $Q -tc "explain (costs off) select count(*) from t tablesample system (10) repeatable (1) where v = 5" | grep -vE "^$" | sed -E "s/^ //" >> elsewhere.txt
  $Q -tAc "select (select count(*) from t tablesample system (10) repeatable (1) where v = 5) as in_the_sample, (select count(*) from t where v = 5) as in_the_table" >> elsewhere.txt
  $Q -q -c "create materialized view tm as select * from t where id <= 1000"
  $Q -tAc "select (select count(*) from tm) as rows_in_the_view, (select count(*) from tm tablesample bernoulli (10) repeatable (1)) as sampled" >> elsewhere.txt
  $Q -q -c "create table p (id int, v int) partition by range (id)" -c "create table p1 partition of p for values from (1) to (501)" -c "create table p2 partition of p for values from (501) to (1001)" -c "insert into p select i, i % 10 from generate_series(1, 1000) as i" -c "analyze p"
  $Q -tAc "select (select count(*) from p tablesample bernoulli (10) repeatable (1)) as the_whole_hierarchy, (select count(*) from p1 tablesample bernoulli (10) repeatable (1)) as one_partition" >> elsewhere.txt
  $Q -tc "explain (costs off) select count(*) from t tablesample system (1) repeatable (1) join p1 on p1.id = t.id" | grep -vE "^$" | sed -E "s/^ //" >> elsewhere.txt
  $Q -tAc "select current_setting('default_statistics_target') as the_target, 300 * current_setting('default_statistics_target')::int as rows_analyze_reads" >> analyze.txt
  $Q -tAc "select attname, n_distinct, array_length(most_common_vals, 1) as common_values, array_length(histogram_bounds, 1) as histogram_bounds from pg_stats where tablename = 't' order by attname" >> analyze.txt
  $Q -q -c "alter table t alter column v set statistics 10" -c "analyze t"
  $Q -tAc "select attname, array_length(histogram_bounds, 1) as histogram_bounds from pg_stats where tablename = 't' and attname = 'v'" >> analyze.txt
  $Q -q -c "alter table t alter column v set statistics -1" -c "analyze t"
  $Q -tAc "select attstattarget is null as back_to_the_default from pg_attribute where attrelid = 't'::regclass and attname = 'v'" >> analyze.txt
  mysql learner -N -e "drop table if exists tsm3" > /dev/null 2>&1
  mysql learner -N -e "set session cte_max_recursion_depth = 20000; create table tsm3 (id int primary key, v int); insert into tsm3 with recursive n as (select 1 as i union all select i + 1 from n where i < 10000) select i, i % 100 from n; analyze table tsm3" >> mysql.txt
  mysql learner -e "select count(*) from tsm3 tablesample system (10)" 2>&1 | head -1 >> mysql.txt
  mysql learner -N -e "select (select count(*) from (select id from tsm3 order by rand(42) limit 100) as a) as first_call, (select count(*) from (select id from tsm3 order by rand(42) limit 100) as b) as second_call, (select count(*) from tsm3 where rand(7) < 0.01) as a_seeded_coin" >> mysql.txt
  mysql learner -N -e "explain format=tree select id from tsm3 order by rand(42) limit 5" | sed -e 's/\\n/\n/g' | grep -vE "^$" >> mysql.txt
  mysql learner -N -e "drop table tsm3; select count(*) as learner_tables_left from information_schema.tables where table_schema = 'learner'" >> mysql.txt
  rm -f tsm3.db
  sqlite3 tsm3.db "create table s (id integer primary key, v int); insert into s select value, value % 100 from generate_series(1, 10000); analyze; select count(*) as rows_in_s from s" >> sqlite.txt
  sqlite3 tsm3.db "select count(*) from s tablesample system (10)" 2>&1 | head -1 >> sqlite.txt
  sqlite3 tsm3.db "select count(*) as every_hundredth_row from s where id % 100 = 0" >> sqlite.txt
  sqlite3 tsm3.db "explain query plan select id from s order by random() limit 5" >> sqlite.txt
  sqlite3 tsm3.db "select name from pragma_function_list where name in ('random', 'randomblob') order by name" >> sqlite.txt
  sqlite3 tsm3.db "select count(*) as sampling_virtual_tables from pragma_module_list where name like '%sample%'" >> sqlite.txt
  rm -f tsm3.db
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "Filters, materialized views, partitions and a join"
    run: cd /home/learner/lab/tsm-t3 && test -s elsewhere.txt && cat elsewhere.txt
    expect: |
      5617|20000|127
      Aggregate
        ->  Sample Scan on t
              Sampling: system ('10'::real) REPEATABLE ('1'::double precision)
              Filter: (v = 5)
      16|200
      1000|109
      104|52
      Aggregate
        ->  Hash Join
              Hash Cond: (p1.id = t.id)
              ->  Seq Scan on p1
              ->  Hash
                    ->  Sample Scan on t
                          Sampling: system ('1'::real) REPEATABLE ('1'::double precision)
  - name: "The sample ANALYZE takes"
    run: cd /home/learner/lab/tsm-t3 && test -s analyze.txt && cat analyze.txt
    expect: |
      100|30000
      id|-1||101
      label|-1||101
      v|100|100|
      v|11
      t
  - name: "The other server engine"
    run: cd /home/learner/lab/tsm-t3 && test -s mysql.txt && cat mysql.txt
    expect: |
      learner.tsm3	analyze	status	OK
      ERROR 3889 (HY000) at line 1: Secondary engine operation failed. Reason: "No secondary engine defined for at least one of the query tables".
      100	100	93
      -> Limit: 5 row(s)
          -> Sort: rand(42), limit input to 5 row(s) per chunk
              -> Stream results  (cost=1005 rows=10000)
                  -> Covering index scan on tsm3 using PRIMARY  (cost=1005 rows=10000)
      0
  - name: "The file based engine"
    run: cd /home/learner/lab/tsm-t3 && test -s sqlite.txt && cat sqlite.txt
    expect: |
      10000
      Error: in prepare, near "system": syntax error
      100
      QUERY PLAN
      |--SCAN s
      `--USE TEMP B-TREE FOR ORDER BY
      random
      randomblob
      0
```
