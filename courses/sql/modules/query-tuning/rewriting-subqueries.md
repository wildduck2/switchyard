---
id: rewriting-subqueries
title: "Rewriting subqueries"
summary: "A subquery is not slow because it is a subquery. The planner flattens most of them into joins and leaves two kinds alone, and those two are where the time goes. This is how to tell which kind you have from the plan, which rewrites are free, which rewrite is a window function, and the one place where NOT IN quietly returns the wrong answer."
minutes: 45
objectives:
  - Read a semi join and an anti join in a plan and name the subquery that produced it
  - Say why NOT IN over a nullable column returns no rows and what to write instead
  - Turn a scalar subquery in the select list into a join and know when that is worse
  - Replace a correlated aggregate with a window function and measure both
  - Use LATERAL for the per-group top N that neither a join nor a window gives you
  - Explain what MySQL and SQLite do with the same six shapes
---

A subquery is not slow because it is a subquery. Most of the ones you write are rewritten by the planner before it costs anything, into exactly the join you would have written by hand, and the plan proves it: you will see a join node where you wrote a subquery and no subquery node at all. Two kinds are not rewritten, and those two are where all the time goes.

The first kind is a scalar subquery in the select list. The second is a correlated subquery whose condition is an aggregate. Both of them run once per outer row, which the plan tells you by printing a loop count, and the rewrite for both is the subject of most of this lesson.

The subquery forms themselves are from [[subqueries-ctes-and-sets]], the join nodes they turn into are from [[joins]], the window functions that replace the expensive ones are from [[window-functions]], and every plan here is read with the tools from [[explain-and-the-planner]].

## The two tables

Five hundred customers and two hundred thousand orders, and only four hundred of the customers have an order, which is the fact every section in the first half depends on.

```console runnable
$ psql -q -c "set client_min_messages = warning" -c "create table rs_c (id int primary key, name text not null, region int not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into rs_c select g, 'Customer ' || g, (g % 5) + 1 from generate_series(1, 500) g" -c "create table rs_o (id bigint generated always as identity primary key, cust int not null references rs_c (id), amount numeric(10,2) not null, note int, created_at timestamptz not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into rs_o (cust, amount, note, created_at) select ((g * 7919) % 400) + 1, ((g % 10000) + 1)::numeric / 100, case when g % 1000 = 0 then null else g % 97 end, timestamptz '2024-01-01 00:00:00+00' + (g || ' minutes')::interval from generate_series(1, 200000) g" -c "create index rs_o_cust on rs_o (cust)" -c "create index rs_o_cust_created on rs_o (cust, created_at desc)" -c "set default_statistics_target = 10000" -c "vacuum (analyze) rs_c" -c "vacuum (analyze) rs_o" -c "select pg_prewarm('rs_c'), pg_prewarm('rs_o'), pg_prewarm('rs_o_cust'), pg_prewarm('rs_o_cust_created')" > /dev/null
```

```console runnable
$ psql -tAq -c "select 'customers ' || (select count(*) from rs_c) || ', orders ' || (select count(*) from rs_o) || ', customers with orders ' || (select count(distinct cust) from rs_o) || ', null notes ' || (select count(*) from rs_o where note is null)"
customers 500, orders 200000, customers with orders 400, null notes 200
```

Two hundred of the order notes are null, which matters in exactly one section and ruins the query there. Both tables are analyzed at a target of ten thousand and prewarmed, so every estimate in the lesson is exact and every buffer count is a hit.

## Does this customer have an order

The question is existence, not quantity, and EXISTS is the form that says so. Here it is measured.

```console runnable
$ psql -tAq -c "explain (analyze, buffers, timing off, summary off) select c.id from rs_c c where exists (select 1 from rs_o o where o.cust = c.id)" | sed '/^Planning/,$d'
Nested Loop Semi Join  (cost=0.29..182.79 rows=400 width=4) (actual rows=400.00 loops=1)
  Buffers: shared hit=1005
  ->  Seq Scan on rs_c c  (cost=0.00..9.00 rows=500 width=4) (actual rows=500.00 loops=1)
        Buffers: shared hit=4
  ->  Index Only Scan using rs_o_cust on rs_o o  (cost=0.29..10.48 rows=500 width=4) (actual rows=0.80 loops=500)
        Index Cond: (cust = c.id)
        Heap Fetches: 0
        Index Searches: 500
        Buffers: shared hit=1001
```

There is no subquery node in that plan. The planner flattened the EXISTS into a semi join, which is a join that stops at the first match on the inner side instead of producing one row per match. The outer side is scanned once, the inner side is an index-only scan with the loop count at five hundred, one per customer, and the row count on it is zero point eight, which is the average of one row for the four hundred customers that match and none for the hundred that do not.

A thousand and five buffers for the whole thing, four for the customer table and a thousand and one for five hundred descents into the order index. Nothing read the order table at all.

## The same question three ways

IN with a subquery is the same question, and gets the same plan.

```console runnable
$ psql -tAq -c "explain (costs off) select c.id from rs_c c where c.id in (select o.cust from rs_o o)"
Nested Loop Semi Join
  ->  Seq Scan on rs_c c
  ->  Index Only Scan using rs_o_cust on rs_o o
        Index Cond: (cust = c.id)
```

So does the explicit form of it, which is what IN is shorthand for.

```console runnable
$ psql -tAq -c "explain (costs off) select c.id from rs_c c where c.id = any (select o.cust from rs_o o)"
Nested Loop Semi Join
  ->  Seq Scan on rs_c c
  ->  Index Only Scan using rs_o_cust on rs_o o
        Index Cond: (cust = c.id)
```

Three ways of writing one question and one plan for all three. There is no performance argument between EXISTS and IN here, and anybody who tells you one is faster than the other is describing a database from fifteen years ago or a case where the subquery is uncorrelated and enormous.

The join is the fourth way and is the one that is different.

```console runnable
$ psql -tAq -c "explain (costs off) select distinct c.id from rs_c c join rs_o o on o.cust = c.id"
HashAggregate
  Group Key: c.id
  ->  Hash Join
        Hash Cond: (o.cust = c.id)
        ->  Seq Scan on rs_o o
        ->  Hash
              ->  Seq Scan on rs_c c
```

That is a hash join over the whole order table with a grouping on top to remove the duplicates, because a join produces one row per matching order and a customer with five hundred orders arrives five hundred times. The semi join did not have that problem because it stops at the first match, which is the whole reason the node type exists.

## The duplicate trap

It is worth seeing the duplicates rather than taking the paragraph above on trust.

```console runnable
$ psql -tAq -c "select 'join without distinct ' || count(*) from rs_c c join rs_o o on o.cust = c.id" -c "select 'exists ' || count(*) from rs_c c where exists (select 1 from rs_o o where o.cust = c.id)"
join without distinct 200000
exists 400
```

Two hundred thousand rows from the join and four hundred from the EXISTS, answering what was meant to be the same question. The DISTINCT in the previous section is what makes the join correct, and it is also what makes it expensive: the join reads every order row and then throws away all but four hundred of them. When the question is existence, write existence.

## Does this customer have no orders

Negate the EXISTS and the semi join becomes an anti join, which is the node that emits an outer row only when the inner side produced nothing.

```console runnable
$ psql -tAq -c "explain (analyze, buffers, timing off, summary off) select c.id from rs_c c where not exists (select 1 from rs_o o where o.cust = c.id)" | sed '/^Planning/,$d'
Nested Loop Anti Join  (cost=0.29..182.79 rows=100 width=4) (actual rows=100.00 loops=1)
  Buffers: shared hit=1005
  ->  Seq Scan on rs_c c  (cost=0.00..9.00 rows=500 width=4) (actual rows=500.00 loops=1)
        Buffers: shared hit=4
  ->  Index Only Scan using rs_o_cust on rs_o o  (cost=0.29..10.48 rows=500 width=4) (actual rows=0.80 loops=500)
        Index Cond: (cust = c.id)
        Heap Fetches: 0
        Index Searches: 500
        Buffers: shared hit=1001
```

Same cost, same buffers, same loop count, a hundred rows instead of four hundred. This is the plan you want for the find-the-orphans question, and it is also the one you get from a left join with a null test on the inner key, which the planner recognises as the same thing.

## NOT IN and the null

Now the one that is not a performance problem but a wrong answer. The note column on the order table is nullable and two hundred of its values are null. Ask which customer ids never appear as a note.

```console runnable
$ psql -tAq -c "select 'not in over a nullable column ' || count(*) from rs_c c where c.id not in (select o.note from rs_o o)" -c "explain (costs off) select count(*) from rs_c c where c.id not in (select o.note from rs_o o)"
not in over a nullable column 0
Aggregate
  ->  Seq Scan on rs_c c
        Filter: (NOT (ANY (id = (hashed SubPlan 1).col1)))
        SubPlan 1
          ->  Seq Scan on rs_o o
```

Zero rows, and there is nothing wrong with the data. NOT IN is defined as a chain of inequalities joined by AND, and comparing anything to null gives null rather than false, so every row gets a null for the whole condition and no row passes. One null in the subquery result is enough to make NOT IN return nothing, for ever, silently.

The plan also shows why this one was not flattened. The condition is a negated ANY over a hashed subplan, not an anti join: the planner cannot turn NOT IN into an anti join precisely because the null semantics differ, so it builds the list and tests against it.

Two repairs, and they give the same answer.

```console runnable
$ psql -tAq -c "select 'not in, nulls excluded ' || count(*) from rs_c c where c.id not in (select o.note from rs_o o where o.note is not null)" -c "select 'not exists ' || count(*) from rs_c c where not exists (select 1 from rs_o o where o.note = c.id)"
not in, nulls excluded 404
not exists 404
```

Four hundred and four either way. Excluding the nulls inside the subquery makes NOT IN behave the way you expected, and NOT EXISTS has the right semantics already because it asks whether a matching row exists rather than comparing to a value. Prefer NOT EXISTS: it is correct whether or not the column is nullable, and it gets the anti join.

## A count per row

A scalar subquery in the select list is the first of the two shapes the planner does not flatten. It must return one row and one column, and it is evaluated for every row of the outer query.

```console runnable
$ psql -tAq -c "explain (analyze, buffers, timing off, summary off) select c.id, (select count(*) from rs_o o where o.cust = c.id) as orders from rs_c c" | sed '/^Planning/,$d'
Seq Scan on rs_c c  (cost=0.00..7161.50 rows=500 width=12) (actual rows=500.00 loops=1)
  Buffers: shared hit=1138
  SubPlan 1
    ->  Aggregate  (cost=14.29..14.30 rows=1 width=8) (actual rows=1.00 loops=500)
          Buffers: shared hit=1134
          ->  Index Only Scan using rs_o_cust on rs_o o  (cost=0.29..13.04 rows=500 width=0) (actual rows=400.00 loops=500)
                Index Cond: (cust = c.id)
                Heap Fetches: 0
                Index Searches: 500
                Buffers: shared hit=1134
```

There is the thing to look for: a SubPlan under the scan, with a loop count of five hundred on the aggregate inside it. Five hundred separate index descents and five hundred separate aggregations, a thousand one hundred and thirty-eight buffers in total.

The rewrite is a left join against a grouped subquery, with a coalesce to turn the missing customers into zero rather than null.

```console runnable
$ psql -tAq -c "explain (analyze, buffers, timing off, summary off) select c.id, coalesce(o.n, 0) as orders from rs_c c left join (select cust, count(*) as n from rs_o group by cust) o on o.cust = c.id" | sed '/^Planning/,$d'
Hash Left Join  (cost=4484.00..4494.32 rows=500 width=12) (actual rows=500.00 loops=1)
  Hash Cond: (c.id = o.cust)
  Buffers: shared hit=1475
  ->  Seq Scan on rs_c c  (cost=0.00..9.00 rows=500 width=4) (actual rows=500.00 loops=1)
        Buffers: shared hit=4
  ->  Hash  (cost=4479.00..4479.00 rows=400 width=12) (actual rows=400.00 loops=1)
        Buckets: 1024  Batches: 1  Memory Usage: 26kB
        Buffers: shared hit=1471
        ->  Subquery Scan on o  (cost=4471.00..4479.00 rows=400 width=12) (actual rows=400.00 loops=1)
              Buffers: shared hit=1471
              ->  HashAggregate  (cost=4471.00..4475.00 rows=400 width=12) (actual rows=400.00 loops=1)
                    Group Key: rs_o.cust
                    Batches: 1  Memory Usage: 56kB
                    Buffers: shared hit=1471
                    ->  Seq Scan on rs_o  (cost=0.00..3471.00 rows=200000 width=4) (actual rows=200000.00 loops=1)
                          Buffers: shared hit=1471
```

And the answers match.

```console runnable
$ psql -tAq -c "select 'subquery: ' || count(*) || ' rows, total ' || sum(orders) from (select c.id, (select count(*) from rs_o o where o.cust = c.id) as orders from rs_c c) s" -c "select 'join:     ' || count(*) || ' rows, total ' || sum(orders) from (select c.id, coalesce(o.n, 0) as orders from rs_c c left join (select cust, count(*) as n from rs_o group by cust) o on o.cust = c.id) s"
subquery: 500 rows, total 200000
join:     500 rows, total 200000
```

Read the two buffer counts before you conclude anything: one thousand one hundred and thirty-eight for the subquery and one thousand four hundred and seventy-five for the join. The rewrite is worse here. The grouped subquery reads the entire order table once, every page of it, while the scalar subquery did five hundred cheap index-only descents and never touched the table.

That is the real rule for this shape, and it is not the rule you will read on most blogs. A scalar subquery costs one execution per outer row, so it wins when the outer row count is small and the inner lookup is indexed, and loses when the outer row count is large. Five hundred customers is small. Five hundred thousand would not be, and the same two queries would swap places. The number to look at is the loop count, and the question to ask is whether you can afford it that many times.

## The latest row per customer

Here is the shape that is always worth rewriting. The question is the amount on each customer's most recent order, and the obvious form is a correlated aggregate in the WHERE clause.

```console runnable
$ psql -tAq -c "explain (analyze, buffers, timing off, summary off) select o.cust, o.amount from rs_o o where o.created_at = (select max(o2.created_at) from rs_o o2 where o2.cust = o.cust)" | sed '/^Planning/,$d'
Seq Scan on rs_o o  (cost=0.00..96671.00 rows=1000 width=10) (actual rows=400.00 loops=1)
  Filter: (created_at = (SubPlan 2))
  Rows Removed by Filter: 199600
  Buffers: shared hit=601472
  SubPlan 2
    ->  Result  (cost=0.45..0.46 rows=1 width=8) (actual rows=1.00 loops=200000)
          Buffers: shared hit=600001
          InitPlan 1
            ->  Limit  (cost=0.42..0.45 rows=1 width=8) (actual rows=1.00 loops=200000)
                  Buffers: shared hit=600001
                  ->  Index Only Scan using rs_o_cust_created on rs_o o2  (cost=0.42..17.17 rows=500 width=8) (actual rows=1.00 loops=200000)
                        Index Cond: (cust = o.cust)
                        Heap Fetches: 0
                        Index Searches: 200000
                        Buffers: shared hit=600001
```

Six hundred and one thousand four hundred and seventy-two buffers for four hundred rows. The subquery is a SubPlan again, this time with a loop count of two hundred thousand, because the condition is tested once per order rather than once per customer. The index descent inside it is cheap and two hundred thousand of them are not.

PostgreSQL has a form for exactly this question.

```console runnable
$ psql -tAq -c "explain (analyze, buffers, timing off, summary off) select distinct on (cust) cust, amount from rs_o order by cust, created_at desc" | sed '/^Planning/,$d'
Unique  (cost=0.42..12476.41 rows=400 width=18) (actual rows=400.00 loops=1)
  Buffers: shared hit=200769
  ->  Index Scan using rs_o_cust_created on rs_o  (cost=0.42..11976.41 rows=200000 width=18) (actual rows=200000.00 loops=1)
        Index Searches: 1
        Buffers: shared hit=200769
```

Two hundred thousand seven hundred and sixty-nine buffers, which is one walk of the composite index in the right order with a Unique node taking the first row of each customer. Three times less work and a much simpler plan.

The portable version of the same idea is a window function with a row number.

```console runnable
$ psql -tAq -c "explain (analyze, buffers, timing off, summary off) select cust, amount from (select cust, amount, row_number() over (partition by cust order by created_at desc) as rn from rs_o) s where rn = 1" | sed '/^Planning/,$d'
Subquery Scan on s  (cost=0.50..17976.41 rows=1000 width=10) (actual rows=400.00 loops=1)
  Filter: (s.rn = 1)
  Buffers: shared hit=200769
  ->  WindowAgg  (cost=0.50..15476.41 rows=200000 width=26) (actual rows=400.00 loops=1)
        Window: w1 AS (PARTITION BY rs_o.cust ORDER BY rs_o.created_at ROWS UNBOUNDED PRECEDING)
        Run Condition: (row_number() OVER w1 <= 1)
        Storage: Memory  Maximum Storage: 17kB
        Buffers: shared hit=200769
        ->  Index Scan using rs_o_cust_created on rs_o  (cost=0.42..11976.41 rows=200000 width=18) (actual rows=200000.00 loops=1)
              Index Searches: 1
              Buffers: shared hit=200769
```

The same buffer count, and one line in that plan deserves attention: the run condition. The planner pushed the row number test down into the window node, so the window stops emitting rows for a customer once the first one has been produced instead of numbering all two hundred thousand and filtering afterwards. The actual row count on the window node is four hundred, not two hundred thousand, which is that optimisation visible. It arrived in PostgreSQL 13 and it is the reason this rewrite is no longer a trade.

Both rewrites read the table in index order once. The correlated form reads it once and then descends the index two hundred thousand times.

## Above your own average

The worst version of this shape compares each row against an aggregate of its own group. Count the orders larger than the average for that customer.

```console runnable
$ psql -tAq -c "explain (analyze, buffers, timing off, summary off) select count(*) from rs_o o where o.amount > (select avg(o2.amount) from rs_o o2 where o2.cust = o.cust)" | sed '/^Planning/,$d'
Aggregate  (cost=207021248.57..207021248.58 rows=1 width=8) (actual rows=1.00 loops=1)
  Buffers: shared hit=100467971
  ->  Seq Scan on rs_o o  (cost=0.00..207021081.90 rows=66667 width=0) (actual rows=96000.00 loops=1)
        Filter: (amount > (SubPlan 1))
        Rows Removed by Filter: 104000
        Buffers: shared hit=100467971
        SubPlan 1
          ->  Aggregate  (cost=1035.08..1035.09 rows=1 width=32) (actual rows=1.00 loops=200000)
                Buffers: shared hit=100466500
                ->  Bitmap Heap Scan on rs_o o2  (cost=8.17..1033.82 rows=500 width=6) (actual rows=500.00 loops=200000)
                      Recheck Cond: (cust = o.cust)
                      Heap Blocks: exact=100000000
                      Buffers: shared hit=100466500
                      ->  Bitmap Index Scan on rs_o_cust  (cost=0.00..8.04 rows=500 width=0) (actual rows=500.00 loops=200000)
                            Index Cond: (cust = o.cust)
                            Index Searches: 200000
                            Buffers: shared hit=466500
```

A hundred million four hundred and sixty-seven thousand nine hundred and seventy-one buffers, and the query takes tens of seconds. The subquery needs the amount column, which the index on the customer does not cover, so every one of the two hundred thousand executions is a bitmap heap scan over five hundred rows: the heap block count says a hundred million blocks were visited. The planner's cost estimate is two hundred and seven million, so it is not being fooled; this is simply what the query asks for.

The window function asks for the same answer and reads the table once.

```console runnable
$ psql -tAq -c "explain (analyze, buffers, timing off, summary off) select count(*) from (select amount, avg(amount) over (partition by cust) as a from rs_o) s where amount > a" | sed '/^Planning/,$d'
Aggregate  (cost=15270.94..15270.95 rows=1 width=8) (actual rows=1.00 loops=1)
  Buffers: shared hit=200179
  ->  Subquery Scan on s  (cost=31.74..15104.27 rows=66667 width=0) (actual rows=96000.00 loops=1)
        Filter: (s.amount > s.a)
        Rows Removed by Filter: 104000
        Buffers: shared hit=200179
        ->  WindowAgg  (cost=31.74..12604.27 rows=200000 width=42) (actual rows=200000.00 loops=1)
              Window: w1 AS (PARTITION BY rs_o.cust)
              Storage: Memory  Maximum Storage: 36kB
              Buffers: shared hit=200179
              ->  Index Scan using rs_o_cust on rs_o  (cost=0.29..9604.27 rows=200000 width=10) (actual rows=200000.00 loops=1)
                    Index Searches: 1
                    Buffers: shared hit=200179
```

Two hundred thousand one hundred and seventy-nine buffers, against a hundred million. Five hundred times less work for the same ninety-six thousand rows, and the proof that it is the same answer.

```console runnable
$ psql -tAq -c "select 'subquery ' || count(*) from rs_o o where o.amount > (select avg(o2.amount) from rs_o o2 where o2.cust = o.cust)" -c "select 'window   ' || count(*) from (select amount, avg(amount) over (partition by cust) as a from rs_o) s where amount > a"
subquery 96000
window   96000
```

This is the rewrite worth memorising, because the slow form is the one people write first. Any time a predicate compares a column to an aggregate over the rows that share a key with it, the aggregate belongs in a window with a partition by that key.

## Three per customer, which is a lateral

The per-group top one has three good answers. The per-group top three has one, and it is not a window function unless you are willing to number every row first.

```console runnable
$ psql -tAq -c "explain (analyze, buffers, timing off, summary off) select c.id, t.amount from rs_c c cross join lateral (select o.amount from rs_o o where o.cust = c.id order by o.created_at desc limit 3) t" | sed '/^Planning/,$d'
Nested Loop  (cost=0.42..5435.23 rows=1500 width=10) (actual rows=1200.00 loops=1)
  Buffers: shared hit=2707
  ->  Seq Scan on rs_c c  (cost=0.00..9.00 rows=500 width=4) (actual rows=500.00 loops=1)
        Buffers: shared hit=4
  ->  Limit  (cost=0.42..10.79 rows=3 width=14) (actual rows=2.40 loops=500)
        Buffers: shared hit=2703
        ->  Index Scan using rs_o_cust_created on rs_o o  (cost=0.42..1729.16 rows=500 width=14) (actual rows=2.40 loops=500)
              Index Cond: (cust = c.id)
              Index Searches: 500
              Buffers: shared hit=2703
```

LATERAL lets the subquery in the FROM clause see columns from the tables to its left, which is what makes the limit inside it a per-customer limit. The plan is a nested loop whose inner side is a Limit over the composite index, five hundred loops, two thousand seven hundred and seven buffers, and one thousand two hundred rows out because a hundred customers have no orders at all and contribute nothing.

CROSS JOIN LATERAL drops those hundred customers silently, which is what you want here. LEFT JOIN LATERAL with ON TRUE keeps them with nulls.

## The one that stays a subquery

Not everything flattens. ALL with a subquery is a quantified comparison the planner has no join form for.

```console runnable
$ psql -tAq -c "explain (costs off) select c.id from rs_c c where c.id > all (select o.note from rs_o o where o.note is not null)"
Seq Scan on rs_c c
  Filter: (ALL (id > (SubPlan 1).col1))
  SubPlan 1
    ->  Materialize
          ->  Seq Scan on rs_o o
                Filter: (note IS NOT NULL)
```

The subquery is materialised once and then the filter tests every outer row against the whole materialised list. That is better than re-running the subquery and still worse than a join, and the rewrite is to aggregate instead: greater than all the values means greater than the maximum of them, which is a scalar subquery with one row and no quantifier. The same trick turns a less than ANY into a comparison against the minimum.

## MySQL

MySQL 8 flattens the same shapes, and its tree format names the nodes almost the way PostgreSQL does. The same two tables, and the costs stripped from the output because they move with the index statistics.

```console runnable
$ mysql learner -N -B --raw -e "set session cte_max_recursion_depth = 200000; create table rs_mc (id int primary key, name varchar(40) not null) engine = innodb; insert into rs_mc with recursive s (n) as (select 1 union all select n + 1 from s where n < 500) select n, concat('Customer ', n) from s; create table rs_mo (id int primary key auto_increment, cust int not null, amount decimal(10,2) not null, note int, index rs_mo_c (cust)) engine = innodb; insert into rs_mo (cust, amount, note) with recursive s (n) as (select 1 union all select n + 1 from s where n < 200000) select ((n * 7919) % 400) + 1, ((n % 10000) + 1) / 100, case when n % 1000 = 0 then null else n % 97 end from s; analyze table rs_mc; analyze table rs_mo;" | tail -1
learner.rs_mo	analyze	status	OK
```

The tabular form answers the shape question fastest.

```console runnable
$ mysql learner -N -B --raw -e "explain select c.id from rs_mc c where exists (select 1 from rs_mo o where o.cust = c.id)" | awk -F'\t' '{print "table " $3 " | type " $5 " | key " $7 " | extra " $12}'
table c | type index | key PRIMARY | extra Using index
table o | type ref | key rs_mo_c | extra Using index; FirstMatch(c)
```

The customer table is read as a covering index scan and the order table by reference on its index, and the extra column says FirstMatch, which is MySQL's name for stopping at the first matching inner row. That is the semi join, under another name.

The tree format says it outright.

```console runnable
$ mysql learner -N -B --raw -e "explain format=tree select c.id from rs_mc c where exists (select 1 from rs_mo o where o.cust = c.id)" | sed -E 's/ *\(cost=[^)]*\)//; /^$/d'
-> Nested loop semijoin
    -> Covering index scan on c using PRIMARY
    -> Covering index lookup on o using rs_mo_c (cust=c.id)
```

And IN with a subquery produces the identical tree, exactly as in PostgreSQL.

```console runnable
$ mysql learner -N -B --raw -e "explain format=tree select c.id from rs_mc c where c.id in (select o.cust from rs_mo o)" | sed -E 's/ *\(cost=[^)]*\)//; /^$/d'
-> Nested loop semijoin
    -> Covering index scan on c using PRIMARY
    -> Covering index lookup on o using rs_mo_c (cust=c.id)
```

The scalar subquery in the select list is not flattened here either, and MySQL labels it in the clearest words any of the three engines use.

```console runnable
$ mysql learner -N -B --raw -e "explain format=tree select c.id, (select count(*) from rs_mo o where o.cust = c.id) as orders from rs_mc c" | sed -E 's/ *\(cost=[^)]*\)//; /^$/d'
-> Covering index scan on c using PRIMARY
-> Select #2 (subquery in projection; dependent)
    -> Aggregate: count(0)
        -> Covering index lookup on o using rs_mo_c (cust=c.id)
```

Dependent is MySQL's word for correlated: the subquery depends on the outer row, so it cannot be run once. The grouped join rewrite looks like this instead.

```console runnable
$ mysql learner -N -B --raw -e "explain format=tree select c.id, coalesce(o.n, 0) from rs_mc c left join (select cust, count(*) as n from rs_mo group by cust) o on o.cust = c.id" | sed -E 's/ *\(cost=[^)]*\)//; /^$/d'
-> Nested loop left join
    -> Covering index scan on c using PRIMARY
    -> Index lookup on o using <auto_key0> (cust=c.id)
        -> Materialize
            -> Group aggregate: count(0)
                -> Covering index scan on rs_mo using rs_mo_c
```

The grouped subquery is materialised into a temporary table, and MySQL builds an index on it for the join, which is what the automatic key name means. That is the same trade as in PostgreSQL: one pass over the whole order table against one lookup per outer row.

The NOT IN null trap is the standard's, not PostgreSQL's, so MySQL has it too.

```console runnable
$ mysql learner -N -B --raw -e "select concat('not in over a nullable column ', count(*)) from rs_mc c where c.id not in (select o.note from rs_mo o); select concat('not in, nulls excluded ', count(*)) from rs_mc c where c.id not in (select o.note from rs_mo o where o.note is not null);"
not in over a nullable column 0
not in, nulls excluded 404
```

Zero and four hundred and four, the same two numbers from the same cause.

## SQLite

SQLite is the interesting one, because it flattens fewer of these and says so in plain words.

```console runnable
$ sqlite3 rs.db "create table rs_sc (id integer primary key, name text not null); insert into rs_sc (id, name) with recursive s (n) as (select 1 union all select n + 1 from s where n < 500) select n, 'Customer ' || n from s; create table rs_so (id integer primary key, cust integer not null, amount real not null, note integer); insert into rs_so (cust, amount, note) with recursive s (n) as (select 1 union all select n + 1 from s where n < 200000) select ((n * 7919) % 400) + 1, ((n % 10000) + 1) / 100.0, case when n % 1000 = 0 then null else n % 97 end from s; create index rs_so_c on rs_so (cust); analyze;" && sqlite3 rs.db "select 'customers ' || (select count(*) from rs_sc) || ', orders ' || (select count(*) from rs_so) || ', customers with orders ' || (select count(distinct cust) from rs_so)"
customers 500, orders 200000, customers with orders 400
```

EXISTS is not flattened at all.

```console runnable
$ sqlite3 rs.db "explain query plan select c.id from rs_sc c where exists (select 1 from rs_so o where o.cust = c.id)"
QUERY PLAN
|--SCAN c
`--CORRELATED SCALAR SUBQUERY 1
   `--SEARCH o USING COVERING INDEX rs_so_c (cust=?)
```

That is a scan of the customer table with a correlated scalar subquery evaluated per row, which is the literal reading of the SQL rather than a semi join. It is still cheap here, because the inner side is a covering index search, but there is no semi join node in SQLite to produce.

IN with a subquery goes the other way entirely.

```console runnable
$ sqlite3 rs.db "explain query plan select c.id from rs_sc c where c.id in (select o.cust from rs_so o)"
QUERY PLAN
|--SEARCH c USING INTEGER PRIMARY KEY (rowid=?)
`--LIST SUBQUERY 1
   `--SCAN o USING COVERING INDEX rs_so_c
```

The list subquery is evaluated once into a list and then the outer table is searched by rowid for each value in it, which inverts the loop: SQLite drives from the subquery and looks up the customers, rather than driving from the customers. For this data that is four hundred distinct lookups instead of five hundred subquery evaluations.

The join form is the one that looks like the plan you expect.

```console runnable
$ sqlite3 rs.db "explain query plan select distinct c.id from rs_sc c join rs_so o on o.cust = c.id"
QUERY PLAN
|--SCAN c
`--SEARCH o USING COVERING INDEX rs_so_c (cust=?)
```

And the NOT IN trap is here as well, because it is in the standard.

```console runnable
$ sqlite3 rs.db "select 'not in over a nullable column ' || count(*) from rs_sc c where c.id not in (select o.note from rs_so o)" "select 'not in, nulls excluded ' || count(*) from rs_sc c where c.id not in (select o.note from rs_so o where o.note is not null)"
not in over a nullable column 0
not in, nulls excluded 404
```

## What to remember

A subquery is not slow because it is a subquery. EXISTS, IN and the explicit ANY form all produce the same semi join in PostgreSQL, and the plan shows a join node and no subquery node when flattening happened.

A semi join stops at the first inner match, so it answers the existence question without duplicates. The join with DISTINCT answers it by producing two hundred thousand rows and throwing away all but four hundred.

NOT EXISTS gives an anti join. NOT IN over a nullable column returns no rows at all, because a comparison with null is null and NOT IN is a chain of them joined by AND, and the plan shows a negated ANY over a hashed subplan rather than an anti join. Either exclude the nulls in the subquery or write NOT EXISTS, and prefer NOT EXISTS.

The two shapes that are not flattened are a scalar subquery in the select list and a correlated aggregate in a predicate. Both print a SubPlan with a loop count, and that loop count is the number to judge them by.

A scalar subquery in the select list is not automatically worth rewriting. Here it cost a thousand one hundred and thirty-eight buffers against a thousand four hundred and seventy-five for the left join against a grouped subquery, because five hundred index-only descents are cheaper than one pass over the whole table. The join wins when the outer side is large.

A correlated aggregate in a predicate is always worth rewriting. The latest row per customer went from six hundred and one thousand buffers to two hundred thousand with either DISTINCT ON or a row number window, and the window plan carries a run condition that stops it after the first row of each partition. The comparison against a group average went from a hundred million buffers to two hundred thousand, a factor of five hundred, by moving the average into a window partitioned by the key.

The per-group top N is a LATERAL subquery with a LIMIT, and CROSS JOIN LATERAL drops outer rows with no matches while LEFT JOIN LATERAL with ON TRUE keeps them.

ALL with a subquery is not flattened into anything; rewrite it as a comparison against the maximum.

MySQL flattens the same shapes and calls the semi join FirstMatch in the tabular form and a nested loop semijoin in the tree form, labels an unflattened select-list subquery as dependent, materialises a grouped subquery with an automatic key, and has the NOT IN null trap. SQLite does not flatten EXISTS at all and runs it as a correlated scalar subquery, turns IN with a subquery into a list it evaluates once and then drives the outer table from, and has the NOT IN null trap too.

```quiz
id: rs-q1
question: A plan for a query written with EXISTS shows a Nested Loop Semi Join and no subquery node. What happened?
options:
  - text: The planner flattened the EXISTS into a join that stops at the first matching inner row
    correct: true
  - text: The subquery was run once and its result cached for every outer row
    why: That is what a hashed subplan does, and it prints as a SubPlan. A semi join is a join node with no subquery in it.
  - text: The semi join is the subquery node under another name
    why: It is a join node. The plan would print SubPlan if the subquery had survived planning.
  - text: EXISTS is always executed as a join because the standard requires it
    why: The standard says nothing about plans. IN and the explicit ANY form get the same plan here, and SQLite flattens none of them.
explain: Flattening is visible in the plan. A join node where you wrote a subquery means the rewrite happened before costing.
```
```quiz
id: rs-q2
question: Why does a semi join need no DISTINCT where the equivalent inner join does?
options:
  - text: It stops at the first matching inner row, so an outer row is emitted at most once
    correct: true
  - text: It deduplicates its output before returning it
    why: There is no deduplication step. It never produces the duplicates in the first place.
  - text: The planner adds a unique node above it automatically
    why: No node is added. The plan for the EXISTS form has a semi join and nothing else.
  - text: The inner side of a semi join is always unique
    why: The inner side here has five hundred rows per customer. Uniqueness of the input is not what makes the output unique.
explain: One match is all the question needs, so the node is allowed to stop looking. That is the whole difference from an inner join.
```
```quiz
id: rs-q3
question: NOT IN over a subquery whose result contains a null returns no rows at all. Why?
options:
  - text: NOT IN is a chain of inequalities joined by AND, and a comparison with null is null rather than false
    correct: true
  - text: The planner cannot build a hash table that contains a null
    why: It builds the hashed subplan perfectly well. The plan in the lesson shows it. The problem is the comparison semantics, not the data structure.
  - text: NOT IN silently adds an IS NOT NULL test to the outer column
    why: Nothing is added. If it were, the query would return rows.
  - text: The subquery returns an empty result once a null is present
    why: The subquery returns two hundred thousand values. The outer condition is what fails.
explain: Null means unknown, and NOT IN cannot prove a value is absent from a list that contains an unknown. One null poisons the whole condition.
```
```quiz
id: rs-q4
question: Which of these is the safe form of the question which customer ids never appear as a note?
options:
  - text: NOT EXISTS with the correlation on the note column
    correct: true
  - text: NOT IN over the note column
    why: That is the broken form. It returns nothing while any note is null.
  - text: A left join with a test that the note is not null
    why: That is backwards. The orphan test is a null on the joined side, and the condition as written keeps only the matches.
  - text: NOT IN with the subquery wrapped in a COALESCE to zero
    why: It would work by accident, and only while zero is not a real customer id. The semantics are still the ones that broke.
explain: NOT EXISTS asks whether a matching row exists rather than comparing to a value, so nulls cannot affect it, and it gets the anti join.
```
```quiz
id: rs-q5
question: A scalar subquery in the select list prints a SubPlan with loops=500. What does that number tell you?
options:
  - text: The subquery was executed once per outer row, so its cost is multiplied by five hundred
    correct: true
  - text: The subquery returned five hundred rows
    why: A scalar subquery returns one row per execution. The row count on it is one; the loop count is five hundred.
  - text: Five hundred rows were removed by a filter inside the subquery
    why: That would print as Rows Removed by Filter. Loops is the number of executions.
  - text: The planner estimated five hundred executions and the real number is elsewhere in the plan
    why: Loops is a measurement, not an estimate. It appears only under ANALYZE.
explain: Loops is the number of times the node ran. For an unflattened subquery it is the outer row count, and it is the number to judge the shape by.
```
```quiz
id: rs-q6
question: In the lesson the scalar subquery touched 1138 buffers and the left join against a grouped subquery touched 1475. What is the general rule?
options:
  - text: The subquery wins when the outer row count is small and the inner lookup is indexed, and loses when the outer side is large
    correct: true
  - text: A subquery in the select list is always slower than the join rewrite
    why: It was faster here, by a quarter. The rule depends on the loop count, not on the syntax.
  - text: The join rewrite is always slower because it groups the whole inner table
    why: Reading the inner table once is cheap when the outer side is large. At five hundred thousand outer rows the join wins easily.
  - text: The difference is noise and either form is equivalent
    why: A quarter of the buffers is not noise, and at a larger outer row count the gap goes the other way by a wide margin.
explain: One pass over the inner table against one indexed lookup per outer row. Which is cheaper is arithmetic on the outer row count.
```
```quiz
id: rs-q7
question: The latest-row-per-customer query with a correlated max in the WHERE clause read 601472 buffers. Why so many for four hundred rows?
options:
  - text: The condition is tested once per order, so the subquery ran two hundred thousand times
    correct: true
  - text: The composite index was missing, so each subquery execution scanned the table
    why: The index was there and was used. Each execution was cheap; there were two hundred thousand of them.
  - text: The planner estimated one thousand rows and under-allocated memory
    why: The estimate was wrong and cost nothing here. Nothing in the plan spilled.
  - text: The outer scan read the table four hundred times
    why: The outer Seq Scan has loops=1. The two hundred thousand loops are on the subquery.
explain: A correlated predicate is evaluated for every candidate row, not for every group. Two hundred thousand cheap index descents are expensive.
```
```quiz
id: rs-q8
question: The row-number window rewrite shows a Run Condition and an actual row count of four hundred on the window node. What did the planner do?
options:
  - text: It pushed the row number test into the window node, so the window stops emitting rows for a partition after the first
    correct: true
  - text: It filtered the window output and reported the count after the filter
    why: The filter is the node above, and it reports its own count. The window node itself produced only four hundred rows.
  - text: It computed the row numbers for all two hundred thousand rows and discarded them lazily
    why: Then the window node would report two hundred thousand actual rows. It reports four hundred.
  - text: It replaced the window with a DISTINCT ON internally
    why: The plan still has a WindowAgg. The two forms happen to cost the same here; neither becomes the other.
explain: The run condition is what makes the window rewrite competitive with DISTINCT ON instead of a trade. It arrived in PostgreSQL 13.
```
```quiz
id: rs-q9
question: You need the three most recent orders per customer. Which form gives it?
options:
  - text: CROSS JOIN LATERAL over a subquery with ORDER BY and LIMIT 3
    correct: true
  - text: A join with LIMIT 3 on the whole query
    why: That limits the result to three rows in total, not three per customer.
  - text: DISTINCT ON with three columns
    why: DISTINCT ON gives one row per group however many expressions it lists. It cannot give three.
  - text: A correlated subquery in the WHERE clause comparing to the third largest time
    why: It can be made to work and it is the shape the lesson spends its buffers on. LATERAL asks the question directly and reads the index once per customer.
explain: LATERAL lets the subquery see the outer row, which is what makes the limit inside it a per-customer limit. Use LEFT JOIN LATERAL with ON TRUE to keep customers with no orders.
```
```mistakes
- claim: A subquery is slower than the equivalent join.
  reality: Most subqueries become that join before costing starts. EXISTS, IN and the explicit ANY form all produced one semi join here.
- claim: EXISTS is faster than IN, or the other way round.
  reality: They produce the identical plan in PostgreSQL. The choice is about readability and about what happens to nulls.
- claim: Replacing EXISTS with a join and a DISTINCT is a safe rewrite.
  reality: It reads every matching inner row and then throws the duplicates away. Two hundred thousand rows became four hundred.
- claim: NOT IN and NOT EXISTS mean the same thing.
  reality: They differ exactly when the subquery can produce a null, and then NOT IN returns no rows at all.
- claim: A plan with a SubPlan in it means the planner failed.
  reality: Two shapes are not flattenable at all. A SubPlan with a small loop count is a perfectly good plan.
- claim: Any scalar subquery in the select list should be rewritten as a join.
  reality: It was the cheaper of the two here. Judge it by the loop count against the cost of one pass over the inner table.
- claim: A correlated aggregate in a predicate is fine because the index makes each execution cheap.
  reality: Cheap times two hundred thousand is not cheap. That shape went from a hundred million buffers to two hundred thousand as a window function.
- claim: A window function is slower than a subquery because it has to sort.
  reality: It sorts nothing when an index already provides the order, and the run condition lets it stop early. Both rewrites in the lesson read the index once.
- claim: DISTINCT ON and a row number window are different tools for different jobs.
  reality: For the top one per group they are the same tool, with the same buffer count. DISTINCT ON is shorter and PostgreSQL only; the window is portable.
- claim: LATERAL is an exotic feature for generated SQL.
  reality: It is the only clean answer to the per-group top N, and the plan it produces is an ordinary nested loop over a limit.
```

## Practice

```task
id: rs-the-semi-join
title: "The semi join and the duplicate"
goal: |
  The tables are built. In this folder, write four files.

  1. `semi.txt` -- the first line of the plan for `select c.id from xr_a c where exists (select 1 from xr_b o where o.cust = c.id)`, with the leading spaces and the cost and row parentheses removed, so it is the node name alone.
  2. `anti.txt` -- the same for the plan of the same query with `not exists` instead of `exists`.
  3. `loops.txt` -- the loop count from the last `loops=` in the first of those two plans, the number alone.
  4. `counts.txt` -- two lines. First the row count of `select count(*) from xr_a c join xr_b o on o.cust = c.id`, then the row count of `select count(*) from xr_a c where exists (select 1 from xr_b o where o.cust = c.id)`.
folder: /home/learner/lab/rs-lab/one
setup: |
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xr_b" -c "drop table if exists xr_a" -c "create table xr_a (id int primary key, name text not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into xr_a select g, 'Customer ' || g from generate_series(1, 500) g" -c "create table xr_b (id bigint generated always as identity primary key, cust int not null references xr_a (id), amount numeric(10,2) not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into xr_b (cust, amount) select ((g * 7919) % 400) + 1, ((g % 10000) + 1)::numeric / 100 from generate_series(1, 200000) g" -c "create index xr_b_cust on xr_b (cust)" -c "set default_statistics_target = 10000" -c "vacuum (analyze) xr_a" -c "vacuum (analyze) xr_b" -c "select pg_prewarm('xr_a'), pg_prewarm('xr_b'), pg_prewarm('xr_b_cust')" > /dev/null
hints:
  - 'Send the plan to a file first, then take the pieces out of it, with psql -tAq -c and the whole explain line in double quotes, redirected to p1.txt.'
  - "The node name alone is `sed -n 1p p1.txt | sed 's/^ *//; s/  (.*//'`."
  - "`grep -o 'loops=[0-9]*' p1.txt | tail -1 | sed 's/loops=//'` gives the last loop count."
checks:
  - name: the exists plan is a semi join
    run: cd /home/learner/lab/rs-lab/one && test -s semi.txt && cat semi.txt
    expect: |
      Nested Loop Semi Join
  - name: and the negated form is an anti join
    run: cd /home/learner/lab/rs-lab/one && test -s anti.txt && cat anti.txt
    expect: |
      Nested Loop Anti Join
  - name: the inner side ran once per customer
    run: cd /home/learner/lab/rs-lab/one && test -s loops.txt && cat loops.txt
    expect: |
      500
  - name: the join produced duplicates and the exists did not
    run: cd /home/learner/lab/rs-lab/one && test -s counts.txt && cat counts.txt
    expect: |
      200000
      400
solution: |
  cd /home/learner/lab/rs-lab/one
  rm -f semi.txt anti.txt loops.txt counts.txt p1.txt p2.txt
  psql -tAq -c "explain (analyze, buffers, timing off, summary off) select c.id from xr_a c where exists (select 1 from xr_b o where o.cust = c.id)" > p1.txt
  psql -tAq -c "explain (analyze, buffers, timing off, summary off) select c.id from xr_a c where not exists (select 1 from xr_b o where o.cust = c.id)" > p2.txt
  sed -n 1p p1.txt | sed 's/^ *//; s/  (.*//' > semi.txt
  sed -n 1p p2.txt | sed 's/^ *//; s/  (.*//' > anti.txt
  grep -o 'loops=[0-9]*' p1.txt | tail -1 | sed 's/loops=//' > loops.txt
  psql -tAq -c "select count(*) from xr_a c join xr_b o on o.cust = c.id" > counts.txt
  psql -tAq -c "select count(*) from xr_a c where exists (select 1 from xr_b o where o.cust = c.id)" >> counts.txt
```

```task
id: rs-a-count-per-row
title: "A count per row"
goal: |
  The tables are built. The two queries are the scalar subquery and its join rewrite.

  - Query A is `select c.id, (select count(*) from xr_d o where o.cust = c.id) as orders from xr_c c`.
  - Query B is `select c.id, coalesce(o.n, 0) as orders from xr_c c left join (select cust, count(*) as n from xr_d group by cust) o on o.cust = c.id`.

  Write four files.

  1. `sub.txt` -- two lines from the plan of query A, both with their leading spaces and cost parentheses removed: the first line of the plan, then the line that names the subplan.
  2. `loops.txt` -- the loop count on the aggregate inside that subplan, the number alone.
  3. `join.txt` -- the first line of the plan of query B, node name alone.
  4. `same.txt` -- the single word `yes` if the two queries return the same number of rows and the same total of the orders column, and `no` otherwise.
folder: /home/learner/lab/rs-lab/two
setup: |
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xr_d" -c "drop table if exists xr_c" -c "create table xr_c (id int primary key, name text not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into xr_c select g, 'Customer ' || g from generate_series(1, 500) g" -c "create table xr_d (id bigint generated always as identity primary key, cust int not null references xr_c (id), amount numeric(10,2) not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into xr_d (cust, amount) select ((g * 7919) % 400) + 1, ((g % 10000) + 1)::numeric / 100 from generate_series(1, 200000) g" -c "create index xr_d_cust on xr_d (cust)" -c "set default_statistics_target = 10000" -c "vacuum (analyze) xr_c" -c "vacuum (analyze) xr_d" -c "select pg_prewarm('xr_c'), pg_prewarm('xr_d'), pg_prewarm('xr_d_cust')" > /dev/null
hints:
  - "The subplan line is the one containing the word SubPlan; `grep SubPlan` finds it and the same two sed expressions clean it."
  - "The aggregate is the line under the subplan; its loop count is the first `loops=` after it."
  - "For the last file, wrap each query in `select count(*), sum(orders) from ( ... ) s` and compare the two outputs with a shell test."
checks:
  - name: the subquery was not flattened
    run: cd /home/learner/lab/rs-lab/two && test -s sub.txt && cat sub.txt
    expect: |
      Seq Scan on xr_c c
      SubPlan 1
  - name: and it ran once per customer
    run: cd /home/learner/lab/rs-lab/two && test -s loops.txt && cat loops.txt
    expect: |
      500
  - name: the rewrite is a hash left join
    run: cd /home/learner/lab/rs-lab/two && test -s join.txt && cat join.txt
    expect: |
      Hash Left Join
  - name: both forms give the same answer
    run: cd /home/learner/lab/rs-lab/two && test -s same.txt && cat same.txt
    expect: |
      yes
solution: |
  cd /home/learner/lab/rs-lab/two
  rm -f sub.txt loops.txt join.txt same.txt a.txt b.txt
  psql -tAq -c "explain (analyze, buffers, timing off, summary off) select c.id, (select count(*) from xr_d o where o.cust = c.id) as orders from xr_c c" > a.txt
  psql -tAq -c "explain (analyze, buffers, timing off, summary off) select c.id, coalesce(o.n, 0) as orders from xr_c c left join (select cust, count(*) as n from xr_d group by cust) o on o.cust = c.id" > b.txt
  sed -n 1p a.txt | sed 's/^ *//; s/  (.*//' > sub.txt
  grep SubPlan a.txt | sed 's/^ *//; s/  (.*//' >> sub.txt
  grep -A1 SubPlan a.txt | grep -o 'loops=[0-9]*' | head -1 | sed 's/loops=//' > loops.txt
  sed -n 1p b.txt | sed 's/^ *//; s/  (.*//' > join.txt
  A=$(psql -tAq -c "select count(*) || ' ' || sum(orders) from (select c.id, (select count(*) from xr_d o where o.cust = c.id) as orders from xr_c c) s")
  B=$(psql -tAq -c "select count(*) || ' ' || sum(orders) from (select c.id, coalesce(o.n, 0) as orders from xr_c c left join (select cust, count(*) as n from xr_d group by cust) o on o.cust = c.id) s")
  if [ "$A" = "$B" ]; then echo yes > same.txt; else echo no > same.txt; fi
```

```task
id: rs-the-window-rewrite
title: "The window rewrite"
goal: |
  The table is built, with an index on the customer and a composite index on the customer and the creation time descending. The two queries both answer the amount on each customer's most recent order.

  - Query A is `select o.cust, o.amount from xr_f o where o.created_at = (select max(o2.created_at) from xr_f o2 where o2.cust = o.cust)`.
  - Query B is `select cust, amount from (select cust, amount, row_number() over (partition by cust order by created_at desc) as rn from xr_f) s where rn = 1`.

  Write four files.

  1. `corr.txt` -- the buffers line of the plan of query A, leading spaces removed.
  2. `win.txt` -- the buffers line of the plan of query B, leading spaces removed.
  3. `cond.txt` -- the line of query B's plan that names the condition the planner pushed into the window node, leading spaces removed.
  4. `rows.txt` -- two lines, the actual row count of the top node of each plan, query A first, the numbers alone with no decimal part.
folder: /home/learner/lab/rs-lab/three
setup: |
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xr_f" -c "create table xr_f (id bigint generated always as identity primary key, cust int not null, amount numeric(10,2) not null, created_at timestamptz not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into xr_f (cust, amount, created_at) select ((g * 7919) % 400) + 1, ((g % 10000) + 1)::numeric / 100, timestamptz '2024-01-01 00:00:00+00' + (g || ' minutes')::interval from generate_series(1, 200000) g" -c "create index xr_f_cust on xr_f (cust)" -c "create index xr_f_cust_created on xr_f (cust, created_at desc)" -c "set default_statistics_target = 10000" -c "vacuum (analyze) xr_f" -c "select pg_prewarm('xr_f'), pg_prewarm('xr_f_cust'), pg_prewarm('xr_f_cust_created')" > /dev/null
hints:
  - "The buffers line of the whole plan is the first line containing the word Buffers; `grep -m1 Buffers`."
  - "The pushed-down condition is the line containing the words Run Condition."
  - "The actual row count of the top node is the first `actual rows=` in the plan; `sed -E 's/.*actual rows=([0-9]+).*/\\1/'` takes the integer part."
checks:
  - name: the correlated form read six hundred thousand buffers
    run: cd /home/learner/lab/rs-lab/three && test -s corr.txt && cat corr.txt
    expect: |
      Buffers: shared hit=601472
  - name: the window form read two hundred thousand
    run: cd /home/learner/lab/rs-lab/three && test -s win.txt && cat win.txt
    expect: |
      Buffers: shared hit=200769
  - name: the row number test was pushed into the window
    run: cd /home/learner/lab/rs-lab/three && test -s cond.txt && cat cond.txt
    expect: |
      Run Condition: (row_number() OVER w1 <= 1)
  - name: both plans returned four hundred rows
    run: cd /home/learner/lab/rs-lab/three && test -s rows.txt && cat rows.txt
    expect: |
      400
      400
solution: |
  cd /home/learner/lab/rs-lab/three
  rm -f corr.txt win.txt cond.txt rows.txt a.txt b.txt
  psql -tAq -c "explain (analyze, buffers, timing off, summary off) select o.cust, o.amount from xr_f o where o.created_at = (select max(o2.created_at) from xr_f o2 where o2.cust = o.cust)" | sed '/^Planning/,$d' > a.txt
  psql -tAq -c "explain (analyze, buffers, timing off, summary off) select cust, amount from (select cust, amount, row_number() over (partition by cust order by created_at desc) as rn from xr_f) s where rn = 1" | sed '/^Planning/,$d' > b.txt
  grep -m1 Buffers a.txt | sed 's/^ *//' > corr.txt
  grep -m1 Buffers b.txt | sed 's/^ *//' > win.txt
  grep 'Run Condition' b.txt | sed 's/^ *//' > cond.txt
  grep -m1 -o 'actual rows=[0-9]*' a.txt | sed 's/actual rows=//' > rows.txt
  grep -m1 -o 'actual rows=[0-9]*' b.txt | sed 's/actual rows=//' >> rows.txt
```
