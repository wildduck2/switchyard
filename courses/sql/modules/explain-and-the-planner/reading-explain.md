---
id: reading-explain
title: "Reading EXPLAIN"
summary: "EXPLAIN prints the plan the planner chose without running it. Every line is a node, every node carries a startup cost, a total cost, a row estimate and a row width, and the tree is read from the inside out. This lesson takes those numbers apart, shows where they come from, and establishes the reading order that the rest of the module depends on."
minutes: 50
objectives:
  - Read a plan tree and say which node produces the first row
  - Tell the startup cost from the total cost and say what each one promises
  - Derive the cost of a sequential scan from the catalog and the cost settings
  - Read the row estimate and the row width, and say which of them is a guess
  - Use the costs off, verbose, settings and format options
  - Compare what MySQL and SQLite print for the same query
sources:
  - title: "PostgreSQL EXPLAIN"
    url: https://www.postgresql.org/docs/18/sql-explain.html
  - title: "PostgreSQL using EXPLAIN"
    url: https://www.postgresql.org/docs/18/using-explain.html
resources:
  - kind: reference
    title: "MySQL EXPLAIN output format"
    url: https://dev.mysql.com/doc/refman/8.4/en/explain-output.html
  - kind: reference
    title: "SQLite EXPLAIN QUERY PLAN"
    url: https://www.sqlite.org/eqp.html
---

Everything in the [[indexes]] module was read off a plan, and the plans were kept deliberately short. This module takes them apart properly, and it starts with the one command the rest of it depends on.

`EXPLAIN` asks the planner for the plan it would use and prints it. It does not run the query. That is worth saying twice, because it is the reason you can safely explain a statement against production and the reason an explained plan can be wrong about how long the query will take: nothing has been measured. The next lesson adds the measuring.

A plan is a tree of nodes. Each line is a node. Each node consumes rows from the nodes indented under it and produces rows for the node above it, and the top line is the whole query. Four numbers come with each node, and they are the subject of this lesson.

One more thing about this lesson's table. Its statistics were collected with the sampling turned up so that `ANALYZE` read every row, which is why every estimate below is exact. On a real table the sample is thirty thousand rows and the estimates wobble by a per cent or two between runs. The module's lesson on statistics targets is where that setting belongs.

## The table

```console runnable
$ psql -q -c "set client_min_messages = warning" -c "drop table if exists rx_t" -c "drop table if exists rx_c" -c "create table rx_c (id int primary key, name text not null)" -c "insert into rx_c select g, 'customer-' || g from generate_series(1, 50) g" -c "create table rx_t (id bigint generated always as identity primary key, cust int not null, created timestamptz not null, amount numeric(10,2) not null, note text not null) with (parallel_workers = 0)" -c "insert into rx_t (cust, created, amount, note) select (g % 50) + 1, timestamptz '2026-01-01 00:00:00+00' + (g || ' minutes')::interval, ((g % 10000) / 100.0)::numeric(10,2), 'note for row ' || g from generate_series(1, 100000) g" -c "set default_statistics_target = 10000" -c "vacuum (analyze) rx_t, rx_c" && psql -tAq -c "select count(*) || ' rows in ' || pg_size_pretty(pg_table_size('rx_t')) from rx_t" -c "select count(*) || ' customers' from rx_c"
100000 rows in 8280 kB
50 customers
```

A hundred thousand rows spread over fifty customers, and a small table of customers to join to later.

## The simplest plan

```console runnable
$ psql -tAq -c "explain select * from rx_t"
Seq Scan on rx_t  (cost=0.00..2030.00 rows=100000 width=44)
```

One node, because one table is read from beginning to end and nothing else happens. The parts are the node type, then four numbers in brackets.

The node type is `Seq Scan` and the relation it reads is named after it. `cost=0.00..2030.00` is a pair, not a range of uncertainty. `rows=100000` is how many rows the planner expects this node to produce. `width=44` is the average number of bytes in one of those rows.

## Where the numbers come from

```console runnable
$ psql -tAq -c "select 'relpages ' || relpages || ', reltuples ' || reltuples::bigint from pg_class where relname = 'rx_t'" -c "select 'seq_page_cost ' || current_setting('seq_page_cost') || ', cpu_tuple_cost ' || current_setting('cpu_tuple_cost')" -c "select 'pages times one plus rows times a hundredth is ' || (relpages * current_setting('seq_page_cost')::numeric + reltuples::numeric * current_setting('cpu_tuple_cost')::numeric) from pg_class where relname = 'rx_t'"
relpages 1030, reltuples 100000
seq_page_cost 1, cpu_tuple_cost 0.01
pages times one plus rows times a hundredth is 2030.00
```

The cost is not a time. It is a number in arbitrary units, defined so that reading one page sequentially costs one. Reading a hundred thousand rows out of those pages costs a hundredth each, which is the second setting. One thousand and thirty pages plus one thousand for the rows is two thousand and thirty, which is the total cost in the plan above, exactly.

That is the whole cost model in miniature. Every number in every plan in this module is built from a handful of settings like these two, applied to the page and row counts the catalog holds. The lesson on cost constants comes back to them.

## The two costs

```console runnable
$ psql -tAq -c "explain select * from rx_t order by amount" -c "explain select * from rx_t where id = 5"
Sort  (cost=13411.32..13661.32 rows=100000 width=44)
  Sort Key: amount
  ->  Seq Scan on rx_t  (cost=0.00..2030.00 rows=100000 width=44)
Index Scan using rx_t_pkey on rx_t  (cost=0.29..8.31 rows=1 width=44)
  Index Cond: (id = 5)
```

The first number is the startup cost, which is what has to happen before this node can produce its first row. The second is the total cost, which is what it takes to produce all of them.

For a sequential scan the startup cost is zero, because the first row is available as soon as the first page is read. For a sort it is almost the whole cost, because a sort cannot produce its first row until it has seen its last input row. Thirteen thousand four hundred and eleven of the thirteen thousand six hundred and sixty-one is paid before anything comes out.

For the index scan the startup cost is 0.29, which is the descent of the tree, and the total is 8.31 for the one row.

The difference matters whenever something above the node will stop early. A limit over a sequential scan is cheap. A limit over a sort is not, and the last section of this lesson shows it in the numbers.

## Which node runs first

```console runnable
$ psql -tAq -c "explain select c.name, count(*) from rx_t t join rx_c c on c.id = t.cust group by c.name"
HashAggregate  (cost=2816.88..2817.38 rows=50 width=19)
  Group Key: c.name
  ->  Hash Join  (cost=2.12..2316.88 rows=100000 width=11)
        Hash Cond: (t.cust = c.id)
        ->  Seq Scan on rx_t t  (cost=0.00..2030.00 rows=100000 width=4)
        ->  Hash  (cost=1.50..1.50 rows=50 width=15)
              ->  Seq Scan on rx_c c  (cost=0.00..1.50 rows=50 width=15)
```

Three levels, and the reading order is not top to bottom.

The top line is the last thing to finish. Work your way in: the hash aggregate consumes the hash join, which consumes a sequential scan of the large table on one side and a hash on the other, and the hash consumes a sequential scan of the small one.

The first node to do any work is the deepest one that something above it needs first, and for a hash join that is the hash side, which is printed second. The small table is scanned and loaded into a hash table before a single row of the large table is read. Printed order is not execution order, and a hash join is the clearest case of the two disagreeing.

Every cost in a parent node includes the costs of its children. The hash join's total of 2316.88 contains the 2030.00 of the scan beneath it, so the join itself accounts for the difference.

## Rows and width

```console runnable
$ psql -tAq -c "explain select id from rx_t" -c "explain select * from rx_t" -c "explain (verbose, costs off) select id, note from rx_t limit 1"
Seq Scan on rx_t  (cost=0.00..2030.00 rows=100000 width=8)
Seq Scan on rx_t  (cost=0.00..2030.00 rows=100000 width=44)
Limit
  Output: id, note
  ->  Seq Scan on public.rx_t
        Output: id, note
```

The width is the average row size in bytes as the planner estimates it, and it changes with the columns you ask for. Eight bytes for the identity alone, forty-four for the whole row. It matters because it decides how much memory a sort or a hash will need, which is the subject of a later lesson.

The verbose option names the columns each node produces, which is how you tell two scans of the same table apart in a large plan.

## The estimate and the truth

```console runnable
$ psql -tAq -c "explain select * from rx_t where cust = 7" -c "explain select * from rx_t where cust = 7 and amount > 50" -c "select 'the table really holds ' || count(*) || ' rows for customer 7, of which ' || count(*) filter (where amount > 50) || ' are over fifty' from rx_t where cust = 7"
Seq Scan on rx_t  (cost=0.00..2280.00 rows=2000 width=44)
  Filter: (cust = 7)
Seq Scan on rx_t  (cost=0.00..2530.00 rows=1000 width=44)
  Filter: ((amount > '50'::numeric) AND (cust = 7))
the table really holds 2000 rows for customer 7, of which 1000 are over fifty
```

Two thousand rows estimated for one customer, and two thousand in the table. A hundred thousand rows over fifty customers makes two thousand each, and the statistics say so exactly because this table was analyzed in full.

Adding a second condition halves it, and the real answer is also halved. That is the planner multiplying two selectivities together, which is correct here because the two columns are independent. When they are not, this multiplication is where bad estimates come from, and the lesson on extended statistics is about fixing it.

Note also that the cost of the scan went up while the number of rows went down. The filter is evaluated for every row of the table whether it matches or not, and each evaluation costs. Two conditions cost more than one.

## An index condition and a filter

```console runnable
$ psql -q -c "create index rx_t_cu on rx_t (cust)" && psql -tAq -c "explain select note from rx_t where cust = 7" -c "explain select note from rx_t where cust = 7 and note like '%99%'"
Bitmap Heap Scan on rx_t  (cost=23.79..1086.05 rows=2000 width=18)
  Recheck Cond: (cust = 7)
  ->  Bitmap Index Scan on rx_t_cu  (cost=0.00..23.29 rows=2000 width=0)
        Index Cond: (cust = 7)
Bitmap Heap Scan on rx_t  (cost=23.31..1090.56 rows=74 width=18)
  Recheck Cond: (cust = 7)
  Filter: (note ~~ '%99%'::text)
  ->  Bitmap Index Scan on rx_t_cu  (cost=0.00..23.29 rows=2000 width=0)
        Index Cond: (cust = 7)
```

With an index on the customer column the plan changes shape, and the second plan is the one to read closely.

The index condition sits under the bitmap index scan, and it is what the index was descended on. The filter sits on the bitmap heap scan, and it is applied to the rows the index returned. The estimate falls from two thousand to seventy-four because of it.

That seventy-four is the first number in this lesson that is a guess rather than a measurement. There is no statistic in the server about how many rows contain a given run of characters, so the planner applies a fixed assumption for a pattern. Whether the guess was any good is a question only the next lesson can answer.

## Costs off

```console runnable
$ psql -tAq -c "explain (costs off) select note from rx_t where cust = 7"
Bitmap Heap Scan on rx_t
  Recheck Cond: (cust = 7)
  ->  Bitmap Index Scan on rx_t_cu
        Index Cond: (cust = 7)
```

The option this course has been using. It removes the four numbers and leaves the shape of the plan, which is what you want when the shape is the point, when you are comparing two plans, or when you are writing something down that should not change the next time the table is analyzed.

## The other formats

```console runnable
$ psql -tAq -c "explain (format json, costs off) select count(*) from rx_t where cust = 7"
[
  {
    "Plan": {
      "Node Type": "Aggregate",
      "Strategy": "Plain",
      "Partial Mode": "Simple",
      "Parallel Aware": false,
      "Async Capable": false,
      "Disabled": false,
      "Plans": [
        {
          "Node Type": "Index Only Scan",
          "Parent Relationship": "Outer",
          "Parallel Aware": false,
          "Async Capable": false,
          "Scan Direction": "Forward",
          "Index Name": "rx_t_cu",
          "Relation Name": "rx_t",
          "Alias": "rx_t",
          "Disabled": false,
          "Index Cond": "(cust = 7)"
        }
      ]
    }
  }
]
```

The same plan as a machine-readable document. There are four formats in all, being text, JSON, XML and YAML, and the three structured ones carry every field the text format abbreviates, which is what a tool that renders plans in a browser reads.

The field named `Disabled` is worth noticing. It appears in every node of a structured plan and says whether that node was reached only because a planner switch was turned off, which is the subject of a later lesson in this module.

## What the planner was told

```console runnable
$ psql -tAq -c "set enable_indexscan = off" -c "set enable_bitmapscan = off" -c "explain (settings, costs off) select note from rx_t where cust = 7"
Seq Scan on rx_t
  Filter: (cust = 7)
Settings: enable_indexscan = 'off', enable_bitmapscan = 'off'
```

The settings option lists every planner setting that differs from its default in the session that produced the plan. On a plan you have been handed by somebody else it is the first thing to check, because a plan produced with half the planner switched off tells you nothing about what the server would do normally.

Here the two scan methods were turned off by hand, which is why a query with a perfectly good index on it is reading the whole table.

## A plan inside a plan

```console runnable
$ psql -tAq -c "explain select id from rx_t where amount > (select avg(amount) from rx_t)"
Seq Scan on rx_t  (cost=2280.01..4560.01 rows=33333 width=8)
  Filter: (amount > (InitPlan 1).col1)
  InitPlan 1
    ->  Aggregate  (cost=2280.00..2280.01 rows=1 width=32)
          ->  Seq Scan on rx_t rx_t_1  (cost=0.00..2030.00 rows=100000 width=6)
```

A scalar subquery that does not depend on the outer row is run once, before the outer scan starts, and the plan prints it as an `InitPlan` with its own tree indented under the node that uses it. The outer condition then refers to its result by name.

The other kind is a `SubPlan`, which is a subquery that does depend on the outer row and is therefore run once per row. Telling the two apart in a plan is the difference between a subquery that costs one scan and one that costs a hundred thousand.

## EXPLAIN does not run the statement

```console runnable
$ psql -tAq -c "explain insert into rx_t (cust, created, amount, note) values (1, now(), 1.00, 'x')" -c "select 'the table still holds ' || count(*) || ' rows' from rx_t"
Insert on rx_t  (cost=0.00..0.01 rows=0 width=0)
  ->  Result  (cost=0.00..0.01 rows=1 width=68)
the table still holds 100000 rows
```

An insert gets a plan like anything else, and nothing is inserted. The same is true of an update and a delete.

This stops being true the moment you add `ANALYZE`, which runs the statement for real. Explaining a data-changing statement with `ANALYZE` outside a transaction you intend to roll back is one of the more memorable mistakes available in this part of the system.

## What a limit does to the costs

```console runnable
$ psql -tAq -c "explain select * from rx_t order by amount limit 10" -c "explain select * from rx_t order by cust limit 10"
Limit  (cost=4190.96..4190.99 rows=10 width=44)
  ->  Sort  (cost=4190.96..4440.96 rows=100000 width=44)
        Sort Key: amount
        ->  Seq Scan on rx_t  (cost=0.00..2030.00 rows=100000 width=44)
Limit  (cost=0.29..0.89 rows=10 width=44)
  ->  Index Scan using rx_t_cu on rx_t  (cost=0.29..5983.00 rows=100000 width=44)
```

Here is the startup cost earning its place.

The first plan has to sort a hundred thousand rows before it can hand over ten, so the limit's startup cost is the sort's startup cost and the whole table is sorted either way. The second plan walks an index that is already in the right order, so its startup cost is a tree descent and its total cost is a fraction of a scan.

Look at the index scan's own total cost of 5983.00 against the limit's 0.89. The child node is costed as if it ran to completion and the parent takes the fraction of it that it needs. That is why a node's total cost can be enormous in a plan that is in fact very cheap, and why the top line is the only total that describes the query.

## MySQL

```console runnable
$ mysql learner -N -B -e "set session cte_max_recursion_depth = 100000; drop table if exists rx_m; create table rx_m (id int primary key auto_increment, cust int not null, amount decimal(10,2) not null, note text not null, index rx_m_cu (cust)) engine = innodb; insert into rx_m (cust, amount, note) with recursive s (n) as (select 1 union all select n + 1 from s where n < 50000) select (n % 50) + 1, (n % 10000) / 100.0, concat('note for row ', n) from s; analyze table rx_m;" | tail -1; mysql learner -N -B -e "explain select note from rx_m where cust = 7;" | awk -F'\t' '{print "select type " $2 ", table " $3 ", type " $5 ", possible keys " $6 ", key " $7 ", extra " $12}'
learner.rx_m	analyze	status	OK
select type SIMPLE, table rx_m, type ref, possible keys rx_m_cu, key rx_m_cu, extra NULL
```

The traditional format is a table with one row per table accessed rather than a tree, and the two columns that carry most of the meaning are the access type and the key. This is the shape the indexes module was reading.

```console runnable
$ mysql learner -N -B --raw -e "explain format=tree select count(*) from rx_m where cust = 7;"
-> Aggregate: count(0)  (cost=200 rows=1)
    -> Covering index lookup on rx_m using rx_m_cu (cust=7)  (cost=100 rows=1000)
```

The tree format, added in 8.0, is much closer to what PostgreSQL prints. Each node has a cost and a row estimate, the indentation is the tree, and the costs are in a unit of their own that has no relation to PostgreSQL's.

There are two differences worth carrying. The traditional format has no costs at all, only an estimate of rows examined. And neither format has a startup cost, so the distinction this lesson spent a section on is not one the MySQL optimizer exposes.

## SQLite

```console runnable
$ cd /home/learner/lab/rx-probe && rm -f rx.db && sqlite3 rx.db "create table rx_s (id integer primary key, cust integer, note text); insert into rx_s (cust, note) with recursive s (n) as (select 1 union all select n + 1 from s where n < 20000) select (n % 50) + 1, 'note for row ' || n from s; create index rx_s_cu on rx_s (cust); analyze;" && sqlite3 rx.db "explain query plan select note from rx_s where cust = 7"; sqlite3 rx.db "explain select note from rx_s where cust = 7" | wc -l | sed 's/^ *//; s/$/ bytecode instructions behind it/'
QUERY PLAN
`--SEARCH rx_s USING INDEX rx_s_cu (cust=?)
15 bytecode instructions behind it
```

Two commands, and only one of them is a plan in the sense this lesson means. `EXPLAIN QUERY PLAN` prints a short tree of how the tables are accessed, with no costs and no row estimates at all, which is the whole of what SQLite will tell you about its choices.

Plain `EXPLAIN` prints something else entirely, the bytecode program the statement compiles to, one instruction per line. It is a real answer to the question what will this statement do, at a level of detail no other engine in this course exposes, and it is not a query plan.

## What to take from this

`EXPLAIN` prints a plan and runs nothing. The tree is read from the inside out, and printed order is not execution order, most visibly for a hash join whose hash side is printed second and built first.

Each node carries a startup cost and a total cost. The startup cost is what must happen before the first row appears, and it is zero for a sequential scan and nearly everything for a sort. A parent's costs include its children's, and a child is costed as though it ran to completion even when a limit above it means it will not.

Cost is not time. It is a number in arbitrary units, with one sequential page read as the unit, and for a sequential scan it is the page count plus a hundredth of the row count, which you can check against the catalog yourself.

The row estimate is what the planner expects the node to produce, from statistics where it has them and from a fixed assumption where it does not, and a pattern is one of the places where it does not. The width is the estimated bytes per row, and it is what decides how much memory a sort will ask for.

The options are worth knowing. Costs off for a stable shape, verbose for the columns, settings for what was switched off before the plan was made, and the structured formats for anything that is going to be read by a program.

MySQL prints a table by default and a tree on request, with costs in its own units and no startup cost anywhere. SQLite prints a short access-path summary with no numbers at all, and its plain EXPLAIN is a bytecode listing rather than a plan.

```quiz
id: rx-q1
question: What does EXPLAIN without any options do?
options:
  - text: "Asks the planner for the plan it would use and prints it, running nothing"
    correct: true
    explain: "Which is why it is safe against production and why it can tell you nothing about how long the query takes."
  - text: "Runs the query and prints how it went"
    explain: "That is what the ANALYZE option adds."
  - text: "Runs the query with a one row limit"
    explain: "Nothing is executed at all."
  - text: "Collects statistics for the tables in the query"
    explain: "That is the ANALYZE statement, which is a different thing with the same word in it."
```

```quiz
id: rx-q2
question: A node reads `cost=13411.32..13661.32`. What is the first number?
options:
  - text: "The startup cost, what has to happen before this node can produce its first row"
    correct: true
    explain: "For a sort it is nearly the whole cost, because nothing comes out until the last input row has arrived."
  - text: "The best case and the second is the worst case"
    explain: "It is not a range of uncertainty. Both numbers are estimates of different things."
  - text: "The cost of this node alone, with the second including its children"
    explain: "Both numbers include the children."
  - text: "The cost in milliseconds"
    explain: "Cost is not a time. It is in arbitrary units with one sequential page read as the unit."
```

```quiz
id: rx-q3
question: How is the total cost of a sequential scan arrived at?
options:
  - text: "The page count times the sequential page cost, plus the row count times the cost per row"
    correct: true
    explain: "Both counts come from the catalog and both settings are visible, so the number can be checked by hand."
  - text: "The number of bytes in the table divided by the disk throughput"
    explain: "There is no throughput in the model. The unit is a page read."
  - text: "The row count times the width"
    explain: "The width affects memory for sorts and hashes, not the scan cost."
  - text: "A measurement from the last time the query ran"
    explain: "Nothing is measured. The planner has never run this query."
```

```quiz
id: rx-q4
question: In a hash join plan, which side is read first?
options:
  - text: "The one printed second, under the Hash node, because the hash table is built before anything probes it"
    correct: true
    explain: "Printed order is not execution order, and this is the clearest case of the two disagreeing."
  - text: "The one printed first, as in every plan"
    explain: "The outer side is printed first and probed second."
  - text: "Whichever is smaller"
    explain: "The smaller one usually is the hash side, but what decides the order is the node, not the size."
  - text: "They are read at the same time"
    explain: "The hash has to exist before the probe can start."
```

```quiz
id: rx-q5
question: What is the `width` in a plan node?
options:
  - text: "The estimated average size in bytes of one row this node produces"
    correct: true
    explain: "It changes with the columns selected, and it is what decides how much memory a sort will ask for."
  - text: "The number of columns"
    explain: "It is a byte count, not a column count."
  - text: "The width of the widest column"
    explain: "It is the whole row, averaged."
  - text: "The page size divided by the row count"
    explain: "No page arithmetic enters it."
```

```quiz
id: rx-q6
question: A plan estimates seventy-four rows for a condition with a pattern in it. Where did that number come from?
options:
  - text: "A fixed assumption, because the server keeps no statistic about how many rows contain a given run of characters"
    correct: true
    explain: "Most estimates come from statistics. This one is a guess, and only a measured run will say whether it was any good."
  - text: "The most common values list for the column"
    explain: "That list holds whole values, which a pattern does not ask about."
  - text: "The histogram for the column"
    explain: "A histogram answers ranges, not substrings."
  - text: "A sample of the table taken while planning"
    explain: "Nothing is sampled at planning time."
```

```quiz
id: rx-q7
question: Why can a child node's total cost be far larger than its parent's?
options:
  - text: "A child is costed as though it ran to completion, and a limit above it takes only the fraction it needs"
    correct: true
    explain: "Which is why only the top line's total describes the query."
  - text: "The child's cost is in different units"
    explain: "Every cost in a plan is in the same units."
  - text: "The plan is wrong and should be re-planned"
    explain: "It is the normal shape of a plan under a limit."
  - text: "The parent reuses cached rows from the child"
    explain: "There is no such caching between nodes."
```

```quiz
id: rx-q8
question: Which option tells you that the plan you are looking at was made with planner switches turned off?
options:
  - text: "SETTINGS, which lists every planner setting that differs from its default"
    correct: true
    explain: "On a plan handed to you by someone else it is the first thing to check."
  - text: "VERBOSE"
    explain: "That names the columns each node produces."
  - text: "BUFFERS"
    explain: "That reports pages read and hit, and needs ANALYZE."
  - text: "COSTS OFF"
    explain: "That removes the numbers."
```

```quiz
id: rx-q9
question: What does plain `EXPLAIN` print in SQLite?
options:
  - text: "The bytecode program the statement compiles to, one instruction per line, which is not a query plan"
    correct: true
    explain: "The plan, such as it is, comes from EXPLAIN QUERY PLAN and carries no costs or row estimates at all."
  - text: "A tree of nodes with costs"
    explain: "SQLite publishes no costs anywhere."
  - text: "A table with one row per table accessed"
    explain: "That is MySQL's traditional format."
  - text: "The same thing as EXPLAIN QUERY PLAN"
    explain: "They are two different commands with two very different outputs."
```

```mistakes
- mistake: "Reading the two cost numbers as a range of uncertainty"
  fix: "They are the startup cost and the total cost, two estimates of different things. The gap between them is how much work happens before the first row."
- mistake: "Treating cost as milliseconds"
  fix: "It is in arbitrary units with one sequential page read as the unit. Two plans can be compared by cost; a cost cannot be turned into a time."
- mistake: "Reading a plan from the top down as the order of execution"
  fix: "Work from the inside out. The top line is the last thing to finish, and for a hash join the side printed second is built first."
- mistake: "Taking a child node's large total cost as the cost of the query"
  fix: "Only the top line's total describes the query. A child is costed as though it ran to completion even when a limit above it means it will not."
- mistake: "Believing every row estimate is backed by a statistic"
  fix: "A pattern, a function of a column and several other shapes get a fixed assumption instead. Measure before you trust one."
- mistake: "Explaining a data-changing statement with ANALYZE outside a transaction"
  fix: "ANALYZE runs the statement for real. Wrap it in a transaction you intend to roll back, or explain it without ANALYZE."
- mistake: "Comparing a plan from a session with planner switches turned off against a normal one"
  fix: "Add the SETTINGS option. It lists every planner setting that differs from its default, and a plan made with half the planner off says nothing about what the server would normally do."
- mistake: "Writing a plan with costs into a document or a test"
  fix: "The numbers change with the next analyze. Use the costs off option when the shape is the point."
- mistake: "Mistaking an InitPlan for a SubPlan"
  fix: "An InitPlan runs once before the outer scan. A SubPlan depends on the outer row and runs once per row. The difference is one scan against a hundred thousand."
- mistake: "Expecting MySQL or SQLite to publish the same numbers"
  fix: "MySQL has costs in its own units in the tree format and none at all in the traditional one, and neither has a startup cost. SQLite publishes no numbers at all."
```

## Practice

```task
id: rx-where-the-numbers-come-from
title: "Where the numbers come from"
goal: |
  A plan's cost is arithmetic over the catalog, and you can do it yourself.

  Work in `/home/learner/lab/rx-lab/one`. Compute the total cost of a sequential scan of `xr_a` from the catalog and the cost settings, and write it to `arith.txt`. Write the whole first line of the plan for a query selecting every column of the table to `node.txt`, with nothing stripped from it. Write the row width from the plan for a query selecting only the identity, and then the width from the plan for a query selecting every column, to `widths.txt`. Write the row estimate from the plan for a query selecting every column where the customer is 7 to `rows.txt`.
folder: /home/learner/lab/rx-lab/one
setup: |
  mkdir -p /home/learner/lab/rx-lab/one
  cd /home/learner/lab/rx-lab/one
  rm -f arith.txt node.txt widths.txt rows.txt
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xr_a" -c "create table xr_a (id bigint generated always as identity primary key, cust int not null, amount numeric(10,2) not null, note text not null) with (parallel_workers = 0)" -c "insert into xr_a (cust, amount, note) select (g % 25) + 1, ((g % 5000) / 100.0)::numeric(10,2), 'note for row ' || g from generate_series(1, 50000) g" -c "set default_statistics_target = 10000" -c "vacuum (analyze) xr_a"
hints:
  - "The page count and the row count are `relpages` and `reltuples` in `pg_class`, and the two settings are read with `current_setting`."
  - "The arithmetic is the page count times the sequential page cost plus the row count times the cost per row, and the result should be cast to text so it prints with its two decimal places."
  - "The first line of a plan is the first line of the output, so a sed address of 1 picks it out. Do not strip anything from it."
  - "A sed substitution that captures the digits following the word width leaves the width on its own."
checks:
  - name: "The arithmetic"
    run: cd /home/learner/lab/rx-lab/one && test -s arith.txt && cat arith.txt
    expect: |
      917.00
  - name: "And the same number in the plan"
    run: cd /home/learner/lab/rx-lab/one && test -s node.txt && cat node.txt
    expect: |
      Seq Scan on xr_a  (cost=0.00..917.00 rows=50000 width=36)
  - name: "The width follows the columns"
    run: cd /home/learner/lab/rx-lab/one && test -s widths.txt && cat widths.txt
    expect: |
      8
      36
  - name: "Two thousand rows for one customer"
    run: cd /home/learner/lab/rx-lab/one && test -s rows.txt && cat rows.txt
    expect: |
      2000
solution: |
  cd /home/learner/lab/rx-lab/one
  psql -tAq -c "select (relpages * current_setting('seq_page_cost')::numeric + reltuples::numeric * current_setting('cpu_tuple_cost')::numeric)::text from pg_class where relname = 'xr_a'" > arith.txt
  psql -tAq -c "explain select * from xr_a" | sed -n '1p' > node.txt
  : > widths.txt
  psql -tAq -c "explain select id from xr_a" | sed -n '1p' | sed -E 's/.*width=([0-9]+).*/\1/' >> widths.txt
  psql -tAq -c "explain select * from xr_a" | sed -n '1p' | sed -E 's/.*width=([0-9]+).*/\1/' >> widths.txt
  psql -tAq -c "explain select * from xr_a where cust = 7" | sed -n '1p' | sed -E 's/.*rows=([0-9]+).*/\1/' > rows.txt
```

```task
id: rx-the-startup-cost-and-the-limit
title: "The startup cost, and what a limit does with it"
goal: |
  Ten rows in order, twice, and the difference is entirely in the first of the two cost numbers.

  Work in `/home/learner/lab/rx-lab/two`. Write the first two lines of the plan for the ten rows with the smallest amount, taken with costs off, to `sort.txt`. Write the first two lines of the plan for the ten rows with the smallest key, taken with costs off, to `index.txt`. Write the startup cost of the sort node from the first plan and then the startup cost of the index scan node from the second to `startups.txt`. Write the row estimate of the limit node in the second plan to `limitrows.txt`.

  Strip leading spaces and any arrow prefix from the plan lines you keep.
folder: /home/learner/lab/rx-lab/two
setup: |
  mkdir -p /home/learner/lab/rx-lab/two
  cd /home/learner/lab/rx-lab/two
  rm -f sort.txt index.txt startups.txt limitrows.txt
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xr_b" -c "create table xr_b (id bigint generated always as identity primary key, k int not null, amount numeric(10,2) not null, note text not null) with (parallel_workers = 0)" -c "insert into xr_b (k, amount, note) select g % 997, ((g % 5000) / 100.0)::numeric(10,2), 'note for row ' || g from generate_series(1, 50000) g" -c "create index xr_b_k on xr_b (k)" -c "set default_statistics_target = 10000" -c "vacuum (analyze) xr_b"
hints:
  - "Both queries select every column and take the first ten rows, one ordered by the amount and one by the key."
  - "The costs off option gives the two lines you want without any numbers in them."
  - "The startup cost is the number after the equals sign and before the two dots, which a sed substitution can capture."
  - "Take the startup costs from plans with the costs left on, grepping for the line that names the node."
checks:
  - name: "The limit sits over a sort"
    run: cd /home/learner/lab/rx-lab/two && test -s sort.txt && cat sort.txt
    expect: |
      Limit
      Sort
  - name: "And over an index scan"
    run: cd /home/learner/lab/rx-lab/two && test -s index.txt && cat index.txt
    expect: |
      Limit
      Index Scan using xr_b_k on xr_b
  - name: "One pays for everything before it starts"
    run: cd /home/learner/lab/rx-lab/two && test -s startups.txt && cat startups.txt
    expect: |
      1997.48
      0.29
  - name: "Ten rows either way"
    run: cd /home/learner/lab/rx-lab/two && test -s limitrows.txt && cat limitrows.txt
    expect: |
      10
solution: |
  cd /home/learner/lab/rx-lab/two
  psql -tAq -c "explain (costs off) select * from xr_b order by amount limit 10" | head -2 | sed 's/^ *//; s/^-> *//' > sort.txt
  psql -tAq -c "explain (costs off) select * from xr_b order by k limit 10" | head -2 | sed 's/^ *//; s/^-> *//' > index.txt
  : > startups.txt
  psql -tAq -c "explain select * from xr_b order by amount limit 10" | grep 'Sort  (cost' | sed -E 's/.*cost=([0-9.]+)\.\..*/\1/' >> startups.txt
  psql -tAq -c "explain select * from xr_b order by k limit 10" | grep 'Index Scan' | sed -E 's/.*cost=([0-9.]+)\.\..*/\1/' >> startups.txt
  psql -tAq -c "explain select * from xr_b order by k limit 10" | sed -n '1p' | sed -E 's/.*rows=([0-9]+).*/\1/' > limitrows.txt
```

```task
id: rx-the-options
title: "The options"
goal: |
  Four of them, one file each.

  Work in `/home/learner/lab/rx-lab/three`. Write the whole plan for a query selecting the note where the customer is 7, taken with costs off, to `shape.txt`. Write the first output line from the same query taken with the verbose option and costs off, selecting the identity and the note, to `output.txt`. Turn the bitmap scan off and then the index scan off in one session, take the same plan with the settings option and costs off, and write the settings line to `settings.txt`. Write the node type of the outermost node of the plan for a query counting those rows, read out of the plan in its JSON form, to `nodetype.txt`.

  Strip leading spaces from the lines you keep.
folder: /home/learner/lab/rx-lab/three
setup: |
  mkdir -p /home/learner/lab/rx-lab/three
  cd /home/learner/lab/rx-lab/three
  rm -f shape.txt output.txt settings.txt nodetype.txt
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xr_c" -c "create table xr_c (id bigint generated always as identity primary key, cust int not null, note text not null) with (parallel_workers = 0)" -c "insert into xr_c (cust, note) select (g % 25) + 1, 'note for row ' || g from generate_series(1, 20000) g" -c "create index xr_c_cu on xr_c (cust)" -c "set default_statistics_target = 10000" -c "vacuum (analyze) xr_c"
hints:
  - "The options go in brackets after the word explain, separated by commas."
  - "Several settings and the explain can be given as several options of one psql invocation, which share a session."
  - "The verbose option adds a line beginning with the word Output under each node."
  - "In the JSON form the node type appears as a field whose name is two words, and the outermost node is the first one of them in the output."
checks:
  - name: "The shape with no numbers"
    run: cd /home/learner/lab/rx-lab/three && test -s shape.txt && cat shape.txt
    expect: |
      Bitmap Heap Scan on xr_c
      Recheck Cond: (cust = 7)
      ->  Bitmap Index Scan on xr_c_cu
      Index Cond: (cust = 7)
  - name: "The columns the node produces"
    run: cd /home/learner/lab/rx-lab/three && test -s output.txt && cat output.txt
    expect: |
      Output: id, note
  - name: "What was switched off"
    run: cd /home/learner/lab/rx-lab/three && test -s settings.txt && cat settings.txt
    expect: |
      Settings: enable_bitmapscan = 'off', enable_indexscan = 'off'
  - name: "And the outermost node in the JSON form"
    run: cd /home/learner/lab/rx-lab/three && test -s nodetype.txt && cat nodetype.txt
    expect: |
      Aggregate
solution: |
  cd /home/learner/lab/rx-lab/three
  psql -tAq -c "explain (costs off) select note from xr_c where cust = 7" | sed 's/^ *//' > shape.txt
  psql -tAq -c "explain (verbose, costs off) select id, note from xr_c where cust = 7" | grep Output | head -1 | sed 's/^ *//' > output.txt
  psql -tAq -c "set enable_bitmapscan = off" -c "set enable_indexscan = off" -c "explain (settings, costs off) select note from xr_c where cust = 7" | grep Settings > settings.txt
  psql -tAq -c "explain (format json, costs off) select count(*) from xr_c where cust = 7" | grep '"Node Type"' | head -1 | sed 's/.*: "//; s/",*$//' > nodetype.txt
```
