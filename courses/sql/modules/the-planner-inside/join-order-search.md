---
id: join-order-search
title: "Join order search"
objective: "Say how the planner searches join orders, where the collapse limits cut it off, and what the genetic optimizer does instead."
objectives:
  - "Say how many join orders exist for a query and how the planner searches them."
  - "Use the two collapse limits to restrict the search, and say which one governs what."
  - "Recognise the joins the planner removes, rewrites or refuses to move."
  - "Say when the genetic optimizer takes over, and how the other two engines choose an order."
---

The previous lesson was about the numbers the planner uses. This one is about what it does with them, which for any query with more than one table is a search.

The order the tables are joined in is the single biggest decision the planner makes. Joining the small table to the medium one and then the result to the big one can be a thousand times cheaper than the same three tables in the other order, and nothing in the statement says which it should be, because a join is commutative and associative and the writer of the statement is not expected to care. So the planner has to try the orders and cost them, and the number of orders grows faster than anything else in planning.

That gives it three problems at once. It has to enumerate the orders without wasting time on ones that cannot be cheap. It has to stop enumerating when there are too many, which means a cutoff and a worse plan past it. And it has to know which reorderings are legal in the first place, because an outer join is not commutative and a lateral reference is not reorderable at all.

[[joins]] is where the join types themselves live, and [[explain-and-the-planner]] is where the plans are read from the outside. This lesson is the search behind them.

## The lab

A cluster of our own, autovacuum off, and three tables of deliberately different sizes so that the order matters.

```console runnable
$ cd /home/learner/lab && rm -rf jo && mkdir -p jo && cd /home/learner/lab/jo && W=/home/learner/lab/jo && initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1 && printf '%s\n' "port = 5579" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf && pg_ctl -D pgd -l lab.log start > /dev/null 2>&1 && for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5579 -q && break; sleep 1; done; Q="psql -w -X -h $W -p 5579 -d postgres"; $Q -tAc "select current_setting('port') as the_port, current_setting('server_version') as the_version"
5579|18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
```

```console runnable
$ $Q -q -c "create table big (id int primary key, mid_id int, v text) with (autovacuum_enabled = false, parallel_workers = 0)" -c "insert into big select i, (i % 1000) + 1, 'b' from generate_series(1, 10000) as i" -c "create table mid (id int primary key, small_id int, v text) with (autovacuum_enabled = false, parallel_workers = 0)" -c "insert into mid select i, (i % 10) + 1, 'm' from generate_series(1, 1000) as i" -c "create table small (id int primary key, v text) with (autovacuum_enabled = false, parallel_workers = 0)" -c "insert into small select i, 's' from generate_series(1, 10) as i" -c "analyze big" -c "analyze mid" -c "analyze small" && $Q -tAc "select (select count(*) from big) as rows_in_big, (select count(*) from mid) as rows_in_mid, (select count(*) from small) as rows_in_small"
10000|1000|10
```

Ten thousand rows, a thousand and ten. The columns chain: every row of the big table points at a row of the medium one, and every row of the medium one points at a row of the small one.

## How big the problem is

Before any plans, the arithmetic of the search space.

```console runnable
$ $Q -c "select i as tables, factorial(i) as left_deep_orders, factorial(2 * i - 2) / factorial(i - 1) as plans_of_every_shape from generate_series(2, 12) as i"
 tables | left_deep_orders | plans_of_every_shape  
--------+------------------+-----------------------
      2 |                2 |    2.0000000000000000
      3 |                6 |   12.0000000000000000
      4 |               24 |  120.0000000000000000
      5 |              120 | 1680.0000000000000000
      6 |              720 |    30240.000000000000
      7 |             5040 |   665280.000000000000
      8 |            40320 | 17297280.000000000000
      9 |           362880 |    518918400.00000000
     10 |          3628800 |  17643225600.00000000
     11 |         39916800 | 670442572800.00000000
     12 |        479001600 |   28158588057600.0000
(11 rows)
```

The left-deep count is the number of orders if every join takes a base table on its inner side, which is n factorial. The other column is every shape including the ones where two intermediate results are joined to each other, which is a product of Catalan numbers and grows much faster. Twelve tables have four hundred and seventy nine million left-deep orders and twenty eight trillion plans of every shape.

The planner does not enumerate either number. It searches bottom up with dynamic programming: the cheapest way to produce each single relation, then the cheapest for every pair, then every triple built from the pairs it already costed, up to the whole set. That reduces the work to something like two to the n rather than n factorial, because a sub-problem solved once is reused everywhere it appears, which is why eight tables plan instantly and the cutoff only matters past a dozen.

Two to the twelve is four thousand and change, which is nothing. Two to the thirty is a billion, which is not. So there is a cutoff, and there are settings around it.

```console runnable
$ $Q -tAc "select name, setting, context from pg_settings where name like 'geqo%' or name like '%collapse_limit' order by name"
from_collapse_limit|8|user
geqo|on|user
geqo_effort|5|user
geqo_generations|0|user
geqo_pool_size|0|user
geqo_seed|0|user
geqo_selection_bias|2|user
geqo_threshold|12|user
join_collapse_limit|8|user
```

Nine settings. Two of them are the collapse limits that decide how many relations end up in one search problem, and seven are the genetic optimizer that takes over when a problem is too big. Both halves are in this lesson.

## The order you wrote is not the order you get

The default behaviour is that the written order is ignored.

```console runnable
$ $Q -c "explain (costs off) select big.v, mid.v, small.v from big join mid on mid.id = big.mid_id join small on small.id = mid.small_id"
                QUERY PLAN                
------------------------------------------
 Hash Join
   Hash Cond: (mid.small_id = small.id)
   ->  Hash Join
         Hash Cond: (big.mid_id = mid.id)
         ->  Seq Scan on big
         ->  Hash
               ->  Seq Scan on mid
   ->  Hash
         ->  Seq Scan on small
(9 rows)
```

The plan reads bottom up: scan the big table, hash the medium one, join them, then hash the small one and join that. Now the same query with the tables written in the opposite order.

```console runnable
$ $Q -c "explain (costs off) select big.v, mid.v, small.v from big join mid on mid.id = big.mid_id join small on small.id = mid.small_id" > /var/tmp/jo-written-a.txt 2>&1; $Q -c "explain (costs off) select big.v, mid.v, small.v from small join mid on mid.small_id = small.id join big on big.mid_id = mid.id" > /var/tmp/jo-written-b.txt 2>&1; diff /var/tmp/jo-written-a.txt /var/tmp/jo-written-b.txt > /dev/null && echo "both ways of writing it got the same plan" || echo "the two ways of writing it got different plans"
both ways of writing it got the same plan
```

Identical. The planner flattened both statements into the same set of three relations and two join conditions, searched the orders, and arrived at the same cheapest one. Which is the contract: in this server the order of the tables in the FROM clause is not a hint and never has been.

One setting turns that off.

```console runnable
$ PGOPTIONS='-c join_collapse_limit=1' $Q -c "explain (costs off) select big.v, mid.v, small.v from big join mid on mid.id = big.mid_id join small on small.id = mid.small_id"
                QUERY PLAN                
------------------------------------------
 Hash Join
   Hash Cond: (mid.small_id = small.id)
   ->  Hash Join
         Hash Cond: (big.mid_id = mid.id)
         ->  Seq Scan on big
         ->  Hash
               ->  Seq Scan on mid
   ->  Hash
         ->  Seq Scan on small
(9 rows)
```

```console runnable
$ PGOPTIONS='-c join_collapse_limit=1' $Q -c "explain (costs off) select big.v, mid.v, small.v from small join mid on mid.small_id = small.id join big on big.mid_id = mid.id"
                     QUERY PLAN                     
----------------------------------------------------
 Hash Join
   Hash Cond: (big.mid_id = mid.id)
   ->  Seq Scan on big
   ->  Hash
         ->  Hash Join
               Hash Cond: (mid.small_id = small.id)
               ->  Seq Scan on mid
               ->  Hash
                     ->  Seq Scan on small
(9 rows)
```

With the limit at one, nothing is flattened, so the join tree the parser built is the join order, and the two statements get two different plans. The second one joins the medium and small tables first because that is what it says, and it is the worse plan for this data, which is the point: the limit is a way of taking the decision away from the planner, and taking a decision away from the planner means you have to be right.

The use for it is a query with thirty tables in it where planning is slower than execution, or a query where you know something the statistics cannot say. Both are real and both are rare. The default is eight because a search over eight relations is cheap and a query with more than eight joins written in a deliberate order is usually machine generated.

## Commas, joins and the two limits

A comma in the FROM clause and an explicit JOIN are the same thing to the planner, after flattening.

```console runnable
$ $Q -c "explain (costs off) select big.v, mid.v, small.v from big, mid, small where mid.id = big.mid_id and small.id = mid.small_id" > /var/tmp/jo-commas.txt 2>&1; $Q -c "explain (costs off) select big.v, mid.v, small.v from big join mid on mid.id = big.mid_id join small on small.id = mid.small_id" > /var/tmp/jo-joins.txt 2>&1; diff /var/tmp/jo-commas.txt /var/tmp/jo-joins.txt > /dev/null && echo "the two plans are identical" || echo "the two plans differ"
the two plans are identical
```

Identical plans, which is worth proving once because the syntax looks so different. The parser builds a different tree for the two, and the first thing the planner does is collapse both into a list of relations with a list of qualifications, after which nothing remembers how it was written.

The two limits govern two different collapses. One is for explicit JOIN syntax, and the other is for a subquery in the FROM clause.

```console runnable
$ $Q -c "explain (costs off) select s.v from big, (select mid.v, mid.id from mid join small on small.id = mid.small_id) as s where s.id = big.mid_id and big.id = 3" 2>&1 | grep -vE "^$|^ *QUERY PLAN|^\(|^-"
 Nested Loop
   ->  Nested Loop
         ->  Index Scan using big_pkey on big
               Index Cond: (id = 3)
         ->  Index Scan using mid_pkey on mid
               Index Cond: (id = big.mid_id)
   ->  Index Only Scan using small_pkey on small
         Index Cond: (id = mid.small_id)
```

The subquery here contains a join of its own, and the planner pulled it up: the plan has no subquery in it, just three relations joined in the order the planner chose, with the outer table's primary key lookup driving a nested loop.

```console runnable
$ PGOPTIONS='-c from_collapse_limit=1' $Q -c "explain (costs off) select s.v from big, (select mid.v, mid.id from mid join small on small.id = mid.small_id) as s where s.id = big.mid_id and big.id = 3" 2>&1 | grep -vE "^$|^ *QUERY PLAN|^\(|^-"
 Hash Join
   Hash Cond: (mid.id = big.mid_id)
   ->  Hash Join
         Hash Cond: (mid.small_id = small.id)
         ->  Seq Scan on mid
         ->  Hash
               ->  Seq Scan on small
   ->  Hash
         ->  Index Scan using big_pkey on big
               Index Cond: (id = 3)
```

With the subquery limit at one, the pull-up does not happen, and the subquery is planned as a join problem of its own and then joined to the outer table. The plan still has no node saying subquery, because a node that only passes rows through is removed at the end of planning, but the shape is different and the order is forced: the two relations inside the subquery are joined to each other first, whatever the statistics say.

So the rule for both limits is the same. A limit of one means the structure you wrote is the structure that is planned. The default of eight means the planner merges everything it can until the merged problem would have more than eight relations in it. [[subqueries-ctes-and-sets]] is where the subquery forms themselves live.

## What the planner derives

The search is over relations and the qualifications between them, and the qualifications are not only the ones you wrote.

```console runnable
$ $Q -c "explain (costs off, verbose) select big.v from big join mid on mid.id = big.mid_id join small on small.id = mid.id where big.mid_id = 7" 2>&1 | grep -E "Filter|Cond|Scan"
         ->  Index Only Scan using mid_pkey on public.mid
               Index Cond: (mid.id = 7)
         ->  Seq Scan on public.small
               Filter: (small.id = 7)
   ->  Seq Scan on public.big
         Filter: (big.mid_id = 7)
```

```console runnable
$ $Q -tAc "select count(*) as rows_really from big join mid on mid.id = big.mid_id join small on small.id = mid.id where big.mid_id = 7"
10
```

One condition was written, on the big table. The plan has three, one on each relation, because the join conditions say the three columns are all equal to each other, and a constant equal to one of them is equal to all of them. The planner keeps sets of expressions it knows to be equal and distributes a constant to every member of the set.

That is what makes the search useful rather than mechanical. Without it the only way to use the condition would be to filter the big table and carry the surviving rows through two joins. With it, every relation can be cut down before anything is joined, and the order the joins happen in matters much less. It is also why a plan sometimes shows a join condition between two tables that your statement never mentioned together.

## Joins it removes

Some joins do not need to happen at all.

```console runnable
$ $Q -q -c "create table u (id int primary key, v text)" -c "insert into u select i, 'u' from generate_series(1, 100) as i" -c "create table d (id int, v text)" -c "insert into d select (i % 50) + 1, 'd' from generate_series(1, 100) as i" -c "analyze u" -c "analyze d" && $Q -tAc "select (select count(*) from u) as rows_in_u, (select count(*) from d) as rows_in_d"
100|100
```

```console runnable
$ $Q -c "explain (costs off) select mid.v from mid left join u on u.id = mid.id" 2>&1 | grep -vE "^$|^ *QUERY PLAN|^\(|^-"
 Seq Scan on mid
```

A left join, and the plan is one scan. The join was removed, because the join is to a unique key, nothing from that table is selected, and a left join to a unique key cannot change the number of rows or their contents. There is nothing for it to do, so it is not there.

```console runnable
$ $Q -c "explain (costs off) select mid.v from mid left join d on d.id = mid.id" 2>&1 | grep -vE "^$|^ *QUERY PLAN|^\(|^-"
 Hash Left Join
   Hash Cond: (mid.id = d.id)
   ->  Seq Scan on mid
   ->  Hash
         ->  Seq Scan on d
```

The same statement against a table whose key is not unique keeps the join, because a row of the left table can match several rows on the right and the row count would change.

```console runnable
$ $Q -tAc "select (select count(*) from mid left join u on u.id = mid.id) as rows_through_u, (select count(*) from mid left join d on d.id = mid.id) as rows_through_d"
1000|1050
```

A thousand rows through the unique one and a thousand and fifty through the other, which is the difference the planner reasoned about.

```console runnable
$ $Q -c "explain (costs off) select mid.v, u.v from mid left join u on u.id = mid.id" 2>&1 | grep -vE "^$|^ *QUERY PLAN|^\(|^-"
 Hash Left Join
   Hash Cond: (mid.id = u.id)
   ->  Seq Scan on mid
   ->  Hash
         ->  Seq Scan on u
```

And selecting a column from the unique table brings the join back, because now the join has something to produce.

Join removal matters more than it looks, because machine generated SQL is full of joins nobody reads. An ORM that joins every relation named in a model, or a view that joins a lookup table that this particular query does not select from, costs nothing at all as long as the key is unique. The same view without the unique constraint costs a join per query forever.

## Joins it rewrites

An outer join restricts the order, which makes it worth the planner's while to turn one into an inner join when it can.

```console runnable
$ $Q -c "explain (costs off) select small.v, mid.v from small left join mid on mid.small_id = small.id where mid.id > 500" 2>&1 | grep -vE "^$|^ *QUERY PLAN|^\(|^-"
 Hash Join
   Hash Cond: (mid.small_id = small.id)
   ->  Seq Scan on mid
         Filter: (id > 500)
   ->  Hash
         ->  Seq Scan on small
```

A left join written, and the plan says Hash Join rather than Hash Left Join. The reason is the condition on the nullable side: a row of the left table with no match is extended with nulls, and a null fails the condition, so no null-extended row can survive. A left join whose null-extended rows are all filtered out afterwards is an inner join, and an inner join can be reordered freely. This is the most common accidental outer join in real queries, and the planner quietly fixes it.

A subquery in an EXISTS clause is rewritten too.

```console runnable
$ $Q -c "explain (costs off) select mid.v from mid where exists (select 1 from big where big.mid_id = mid.id)" 2>&1 | grep -vE "^$|^ *QUERY PLAN|^\(|^-"
 Hash Join
   Hash Cond: (mid.id = big.mid_id)
   ->  Seq Scan on mid
   ->  Hash
         ->  HashAggregate
               Group Key: big.mid_id
               ->  Seq Scan on big
```

Not a subquery in the plan at all. The planner turned it into a join against the distinct values of the inner table, which is one of the two shapes it has for this: unique the inner side and then join it, or join and stop at the first match. Which one it picks is a cost decision like any other.

```console runnable
$ $Q -c "explain (costs off) select mid.v from mid where not exists (select 1 from big where big.mid_id = mid.id)" 2>&1 | grep -vE "^$|^ *QUERY PLAN|^\(|^-"
 Hash Anti Join
   Hash Cond: (mid.id = big.mid_id)
   ->  Seq Scan on mid
   ->  Hash
         ->  Seq Scan on big
```

The negation gets the shape with a name of its own. An anti join emits a row of the outer side exactly when the inner side has no match, which is what NOT EXISTS means, and it is a different node rather than a filter because the executor has to be able to stop looking as soon as it finds one match.

```console runnable
$ $Q -tAc "select (select count(*) from mid where exists (select 1 from big where big.mid_id = mid.id)) as rows_that_exist, (select count(*) from mid where not exists (select 1 from big where big.mid_id = mid.id)) as rows_that_do_not"
1000|0
```

Every row of the medium table has a match and none of them lack one, which is what the two counts say.

## Joins it cannot move

Two cases where the search has nothing to search.

```console runnable
$ $Q -c "explain (costs off) select mid.v, s.v from mid cross join lateral (select v from big where big.mid_id = mid.id limit 1) as s where mid.id < 5" 2>&1 | grep -vE "^$|^ *QUERY PLAN|^\(|^-"
 Nested Loop
   ->  Index Scan using mid_pkey on mid
         Index Cond: (id < 5)
   ->  Limit
         ->  Seq Scan on big
               Filter: (mid_id = mid.id)
```

A lateral subquery references the row of the table beside it, so it has to be evaluated once per row of that table, and the only legal plan is a nested loop with that table on the outside. The planner is not choosing an order here. It is being told one.

```console runnable
$ $Q -c "explain (costs off) select big.v from big, mid where big.mid_id = mid.id and 1 = 0" 2>&1 | grep -vE "^$|^ *QUERY PLAN|^\(|^-"
 Result
   One-Time Filter: false
```

And a qualification that is constant and false collapses the whole thing before any join is considered. The plan is a single node that produces no rows and reads no tables. This is the shape to recognise when a generated query with a parameter that turned out to be impossible returns instantly.

## Twelve tables

Now a problem big enough to reach the limits.

```console runnable
$ $Q -q -c "do \$q\$ begin for i in 1..12 loop execute format('create table j%s (id int primary key, nxt int, v text) with (autovacuum_enabled = false, parallel_workers = 0)', i); execute format('insert into j%s select g, g, %L from generate_series(1, 100) as g', i, 'v' || i); execute format('analyze j%s', i); end loop; end \$q\$" && $Q -tAc "select count(*) as tables_of_mine from pg_tables where schemaname = 'public' and tablename like 'j%'"
12
```

Twelve tables of a hundred rows each, chained the same way.

```console runnable
$ J="select j1.v from j1 join j2 on j2.id = j1.nxt join j3 on j3.id = j2.nxt join j4 on j4.id = j3.nxt join j5 on j5.id = j4.nxt join j6 on j6.id = j5.nxt join j7 on j7.id = j6.nxt join j8 on j8.id = j7.nxt join j9 on j9.id = j8.nxt join j10 on j10.id = j9.nxt join j11 on j11.id = j10.nxt join j12 on j12.id = j11.nxt where j1.id = 3"; $Q -c "explain (costs off) $J" 2>&1 | grep -oE "Hash Join|Nested Loop|Merge Join|Seq Scan|Index Scan using [a-z0-9_]+|Index Only Scan using [a-z0-9_]+|Materialize" | sed -E "s/ using .*/ using an index/" | sort | uniq -c | sed -E "s/^ +//"
1 Hash Join
1 Index Only Scan using an index
9 Index Scan using an index
10 Nested Loop
2 Seq Scan
```

Eleven join nodes and the scans under them, which is the only possible node count for a twelve table join. The limits are at their defaults here, which means the planner did not search all twelve at once: with the limit at eight it merged eight of them into one problem and left the rest as a second problem joined to the first. The plan is still eleven joins. What differs is which orders were considered, and for a chain join like this one the answer barely matters, because the only sensible orders follow the chain.

```console runnable
$ $Q -tAc "select count(*) as rows_really from j1 join j2 on j2.id = j1.nxt join j3 on j3.id = j2.nxt join j4 on j4.id = j3.nxt join j5 on j5.id = j4.nxt join j6 on j6.id = j5.nxt join j7 on j7.id = j6.nxt join j8 on j8.id = j7.nxt join j9 on j9.id = j8.nxt join j10 on j10.id = j9.nxt join j11 on j11.id = j10.nxt join j12 on j12.id = j11.nxt where j1.id = 3"
1
```

## The genetic optimizer

Raise the limit so that all twelve relations are in one problem, and the other half of the settings comes into play.

```console runnable
$ J="select j1.v from j1 join j2 on j2.id = j1.nxt join j3 on j3.id = j2.nxt join j4 on j4.id = j3.nxt join j5 on j5.id = j4.nxt join j6 on j6.id = j5.nxt join j7 on j7.id = j6.nxt join j8 on j8.id = j7.nxt join j9 on j9.id = j8.nxt join j10 on j10.id = j9.nxt join j11 on j11.id = j10.nxt join j12 on j12.id = j11.nxt where j1.id = 3"; PGOPTIONS='-c join_collapse_limit=12 -c geqo=off' $Q -c "explain (costs off) $J" > /var/tmp/jo-exhaustive.txt 2>&1; PGOPTIONS='-c join_collapse_limit=12 -c geqo=on -c geqo_seed=0.5' $Q -c "explain (costs off) $J" > /var/tmp/jo-geqo.txt 2>&1; grep -c "Nested Loop\|Hash Join\|Merge Join" /var/tmp/jo-exhaustive.txt; grep -c "Nested Loop\|Hash Join\|Merge Join" /var/tmp/jo-geqo.txt; diff /var/tmp/jo-exhaustive.txt /var/tmp/jo-geqo.txt > /dev/null && echo "the genetic search found the same plan" || echo "the genetic search found a different plan"
11
11
the genetic search found a different plan
```

Two searches over the same twelve relations. One with the genetic optimizer off, which is the exhaustive dynamic programming search, and one with it on at a fixed seed. Both produced eleven join nodes and the plans are not the same.

That is the whole trade. Past the threshold, which is twelve relations by default, the planner stops searching exhaustively and runs a genetic algorithm instead: it generates a population of random join orders, costs them, breeds the cheap ones together, mutates, and repeats for a number of generations. It finds a good plan quickly and it does not find the best one, and it does not find the same one twice unless the seed is fixed.

```console runnable
$ PGOPTIONS='-c geqo_threshold=2 -c geqo_seed=0.5' $Q -c "explain (costs off) select big.v from big join mid on mid.id = big.mid_id join small on small.id = mid.small_id where big.id = 5" 2>&1 | grep -vE "^$|^ *QUERY PLAN|^\(|^-"
 Nested Loop
   ->  Nested Loop
         ->  Index Scan using big_pkey on big
               Index Cond: (id = 5)
         ->  Index Scan using mid_pkey on mid
               Index Cond: (id = big.mid_id)
   ->  Index Only Scan using small_pkey on small
         Index Cond: (id = mid.small_id)
```

Forcing the threshold down to two runs the genetic search on a three relation problem, which nobody would do in production and which shows the mechanism on something readable.

```console runnable
$ PGOPTIONS='-c geqo_threshold=2 -c geqo_seed=0.5 -c geqo_effort=1' $Q -tAc "select current_setting('geqo_effort') as the_effort, current_setting('geqo_pool_size') as the_pool_size, current_setting('geqo_generations') as the_generations, current_setting('geqo_selection_bias') as the_selection_bias"
1|0|0|2
```

The effort is a dial from one to ten, and the pool size and the generation count are derived from it when they are left at zero, which they are by default. The selection bias is how strongly the algorithm prefers the cheap members of the population when it breeds them.

```console runnable
$ $Q -tAc "select count(*) as settings_about_the_search from pg_settings where name like 'geqo%' or name like '%collapse%'"
9
```

The seed is the one to know about. It is zero by default, which means a new random seed per planning cycle, which means two EXPLAINs of the same thirteen table query can print different plans with no change to the data or the settings. If you have ever seen a plan change for no reason on a query with a dozen joins, that is where it comes from, and setting the seed to a fixed value is how you make it stop.

## MySQL

The engine on port 3306 searches too, and its search is greedy rather than exhaustive.

```console runnable
$ mysql learner -e "drop table if exists jt1" && mysql learner -e "drop table if exists jt2" && mysql learner -e "drop table if exists jt3" && mysql learner -e "create table jt1 (id int primary key, nxt int, key (nxt)) engine = innodb" && mysql learner -e "create table jt2 (id int primary key, nxt int, key (nxt)) engine = innodb" && mysql learner -e "create table jt3 (id int primary key, v char(1)) engine = innodb" && mysql learner -e "insert into jt1 select seq, (seq % 100) + 1 from (with recursive r (seq) as (select 1 union all select seq + 1 from r where seq < 1000) select seq from r) as g" && mysql learner -e "insert into jt2 select seq, (seq % 10) + 1 from (with recursive r (seq) as (select 1 union all select seq + 1 from r where seq < 100) select seq from r) as g" && mysql learner -e "insert into jt3 select seq, 'x' from (with recursive r (seq) as (select 1 union all select seq + 1 from r where seq < 10) select seq from r) as g" && mysql learner -e "analyze table jt1, jt2, jt3" | tail -3
learner.jt1	analyze	status	OK
learner.jt2	analyze	status	OK
learner.jt3	analyze	status	OK
```

```console runnable
$ mysql learner -N -e "select concat('rows ', (select count(*) from jt1), ' ', (select count(*) from jt2), ' ', (select count(*) from jt3))"
rows 1000 100 10
```

A thousand rows, a hundred and ten, chained the same way as ours.

```console runnable
$ mysql learner -N -e "select concat('search depth ', @@optimizer_search_depth, ' prune level ', @@optimizer_prune_level, ' flags in optimizer_switch ', length(@@optimizer_switch) - length(replace(@@optimizer_switch, ',', '')) + 1)"
search depth 62 prune level 1 flags in optimizer_switch 27
```

The search depth is how many relations it will consider extending a partial order by at each step, and sixty two means effectively no limit for any query a person writes. The prune level is a switch for the heuristic that abandons a partial order as soon as its cost exceeds the best complete plan found so far, which is on. The twenty seven flags are the optimizer switch, a single string of named behaviours that can each be turned on or off.

The order it chose is in the output of EXPLAIN, one row per relation in the order they are read.

```console runnable
$ mysql learner -e "explain select jt1.id from jt1 join jt2 on jt2.id = jt1.nxt join jt3 on jt3.id = jt2.nxt where jt3.v = 'x'" | awk 'NR > 1 {print "step " NR - 1 " reads " $3 " by " $5}'
step 1 reads jt3 by ALL
step 2 reads jt2 by ref
step 3 reads jt1 by ref
```

It reads the small table first with a full scan, then uses the index on the medium one, then the index on the big one, which is the sensible order for this data. Written the other way round:

```console runnable
$ mysql learner -e "explain select jt1.id from jt3 join jt2 on jt2.nxt = jt3.id join jt1 on jt1.nxt = jt2.id where jt3.v = 'x'" | awk 'NR > 1 {print "step " NR - 1 " reads " $3 " by " $5}'
step 1 reads jt3 by ALL
step 2 reads jt2 by ref
step 3 reads jt1 by ref
```

The same order. So that engine reorders too, and the written order is not a hint there either.

```console runnable
$ mysql learner -e "explain select straight_join jt1.id from jt1 join jt2 on jt2.id = jt1.nxt join jt3 on jt3.id = jt2.nxt where jt3.v = 'x'" | awk 'NR > 1 {print "step " NR - 1 " reads " $3 " by " $5}'
step 1 reads jt1 by index
step 2 reads jt2 by eq_ref
step 3 reads jt3 by ALL
```

Except that it has a keyword for exactly that. STRAIGHT_JOIN tells the optimizer to join the tables in the order written, and the forced order is visibly worse: it reads the big table through an index first, then one row of the medium table per row of the big one, then scans the small table once per surviving row. That keyword is the equivalent of our collapse limit of one, with the same warning attached.

```console runnable
$ mysql learner --raw -e "explain format=tree select jt1.id from jt1 join jt2 on jt2.id = jt1.nxt join jt3 on jt3.id = jt2.nxt where jt3.v = 'x'" | sed -E "s/cost=[0-9.]+/cost=N/g; s/rows=[0-9.]+/rows=N/g" | grep -v "^$"
EXPLAIN
-> Nested loop inner join  (cost=N rows=N)
    -> Nested loop inner join  (cost=N rows=N)
        -> Filter: (jt3.v = 'x')  (cost=N rows=N)
            -> Table scan on jt3  (cost=N rows=N)
        -> Covering index lookup on jt2 using nxt (nxt=jt3.id)  (cost=N rows=N)
    -> Covering index lookup on jt1 using nxt (nxt=jt2.id)  (cost=N rows=N)
```

The tree form shows the shape rather than the order as a list, and reads the same way ours does, from the inside out.

```console runnable
$ mysql learner -e "set session optimizer_trace = 'enabled=on'; select jt1.id from jt1 join jt2 on jt2.id = jt1.nxt join jt3 on jt3.id = jt2.nxt where jt3.v = 'x'; select json_length(json_extract(trace, '\$.steps')) as steps, json_length(json_extract(trace, '\$.steps[1].join_optimization.steps')) as steps_in_join_optimization from information_schema.optimizer_trace" | tail -2
steps	steps_in_join_optimization
3	9
```

The trace from the previous module's lesson on the stages has a step named for join optimization, and that step has nine substeps of its own for this statement.

```console runnable
$ mysql learner -e "set session optimizer_trace = 'enabled=on'; select jt1.id from jt1 join jt2 on jt2.id = jt1.nxt join jt3 on jt3.id = jt2.nxt where jt3.v = 'x'; select trace like '%considered_execution_plans%' as it_records_the_plans_it_weighed, trace like '%best_access_path%' as it_records_the_access_paths, missing_bytes_beyond_max_mem_size as bytes_it_had_to_drop, insufficient_privileges from information_schema.optimizer_trace" | tail -2
it_records_the_plans_it_weighed	it_records_the_access_paths	bytes_it_had_to_drop	insufficient_privileges
1	1	0	0
```

Two of them are worth knowing by name. One records the access paths it considered for each relation, and the other records the plans it weighed while building the order, which is as close as that engine comes to printing its search. The trace has a memory limit and tells you when it had to drop bytes, and it refuses to show you a statement you would not be allowed to run.

```console runnable
$ mysql learner -e "drop table jt1, jt2, jt3" && mysql learner -N -e "select concat('tables of mine left ', count(*)) from information_schema.tables where table_schema = 'learner'"
tables of mine left 0
```

## SQLite

One file, one writer, and a planner that does not search at all in the sense this lesson has been using.

```console runnable
$ rm -f jo1.db && stdbuf -oL sqlite3 jo1.db "create table s1 (id integer primary key, nxt int)" "create table s2 (id integer primary key, nxt int)" "create table s3 (id integer primary key, v text)" "insert into s1 select value, (value % 100) + 1 from generate_series(1, 1000)" "insert into s2 select value, (value % 10) + 1 from generate_series(1, 100)" "insert into s3 select value, 'x' from generate_series(1, 10)" "create index s1_nxt on s1 (nxt)" "create index s2_nxt on s2 (nxt)" "analyze" "select count(*) as the_rows from s1"
1000
```

```console runnable
$ stdbuf -oL sqlite3 -table jo1.db "explain query plan select s1.id from s3 join s2 on s2.nxt = s3.id join s1 on s1.nxt = s2.id where s1.id = 7"
QUERY PLAN
|--SEARCH s1 USING INTEGER PRIMARY KEY (rowid=?)
|--SEARCH s2 USING INTEGER PRIMARY KEY (rowid=?)
`--SEARCH s3 USING INTEGER PRIMARY KEY (rowid=?)
```

The plan lists the relations in the order it decided, and that order is not the written one: the statement names the small table first, and the plan starts from the one with the constant on it. What that engine does is a nearest neighbour search. It picks the relation that looks cheapest to start from, then repeatedly adds the one that looks cheapest to join next, and it keeps a small number of alternative prefixes rather than one. It is linear in the number of tables rather than exponential, it never considers the shapes where two intermediate results are joined, and it is enough for the queries that engine is used for.

```console runnable
$ stdbuf -oL sqlite3 -table jo1.db "explain query plan select s1.id from s3 cross join s2 on s2.nxt = s3.id cross join s1 on s1.nxt = s2.id where s1.id = 7"
QUERY PLAN
|--SCAN s3
|--SEARCH s2 USING COVERING INDEX s2_nxt (nxt=?)
`--SEARCH s1 USING INTEGER PRIMARY KEY (rowid=?)
```

And it has the clearest way of the three to turn the search off. A CROSS JOIN in that engine is not a different join semantically, it is an instruction not to reorder across it, and the plan obeys: the small table is scanned first because that is what was written, and the two indexes are used as lookups from there.

```console runnable
$ stdbuf -oL sqlite3 jo1.db "select count(*) as pragmas_about_the_optimizer from pragma_pragma_list where name like '%optimiz%'" "select count(*) as rows_really from s3 join s2 on s2.nxt = s3.id join s1 on s1.nxt = s2.id where s1.id = 7"
1
1
```

One pragma has the optimizer in its name and it is not a setting, it is a command that runs ANALYZE where it thinks it would help. There is nothing to tune, which is a reasonable position for a planner with this little to decide.

## The three engines

All three reorder joins by default and all three ignore the order you wrote. This server searches exhaustively up to a limit and then switches to a genetic algorithm, and gives you two limits and a seed to control it. The engine on port 3306 searches greedily with pruning, and gives you a keyword that pins the written order. The file based engine adds one relation at a time by cheapest-looking, and treats one piece of join syntax as the instruction not to reorder.

What is the same is the failure mode. When a join order is wrong, the cause is upstream: the row estimate for a join was wrong, so the cost was wrong, so the order it chose was cheap for a table that does not exist. The search was working correctly on bad information, which is why the previous lesson came first.

## Clearing up

```console runnable
$ rm -f jo1.db && cd /home/learner/lab/jo && pg_ctl -D pgd -m fast stop > /dev/null 2>&1; cd /home/learner/lab && rm -rf jo && rm -f /var/tmp/jo-commas.txt /var/tmp/jo-joins.txt /var/tmp/jo-written-a.txt /var/tmp/jo-written-b.txt /var/tmp/jo-exhaustive.txt /var/tmp/jo-geqo.txt && mysql learner -N -e "select concat('tables of mine left ', count(*)) from information_schema.tables where table_schema = 'learner'" && pgrep -c postgres
tables of mine left 0
9
[exit 0]
```

The course cluster is the only thing still running.

```quiz
id: q-jo-search-space
question: "A query joins eight tables. How many join orders are there, and how many does the planner cost?"
options:
  - text: "Forty thousand left-deep orders and seventeen million of every shape, and the planner costs on the order of two to the eighth sub-problems"
    correct: true
    explain: "The order count is n factorial for left-deep and a much larger figure for every shape, but dynamic programming solves each subset once and reuses it, which is why the work is exponential in the number of relations rather than factorial."
  - text: "Eight, because the planner tries each table as the first one and keeps the chain from there"
    why: "That is roughly what the file-based engine does. This planner costs every subset of the relations."
  - text: "Forty thousand, and it costs all of them"
    why: "Costing every order would repeat the same sub-joins over and over. The whole point of the bottom-up search is that a sub-problem is solved once."
  - text: "One, because the order is the order written in the FROM clause"
    why: "The written order is discarded during flattening unless a collapse limit stops the flattening."
```

```quiz
id: q-jo-written-order
question: "The same three-table join written in two different orders produced identical plans. What does that prove?"
options:
  - text: "That the planner flattens the written join tree into a set of relations and conditions before it searches"
    correct: true
    explain: "Both statements collapse to the same three relations and the same two join conditions, so the search starts from the same place and ends at the same cheapest order."
  - text: "That the two statements are semantically different but happen to cost the same"
    why: "They are semantically identical, which is why reordering is legal for the planner in the first place."
  - text: "That the planner cached the plan from the first statement"
    why: "Two different statement texts are two different plans. Nothing was reused."
  - text: "That both orders were costed and tied"
    why: "There is one cheapest order here and both searches found it. A tie would be a coincidence, not a proof."
```

```quiz
id: q-jo-collapse-limit-1
question: "What does join_collapse_limit set to one do?"
options:
  - text: "It stops explicit JOIN syntax being flattened, so the join tree as written becomes the join order"
    correct: true
    explain: "With no flattening there is no set of relations to search over, so every JOIN is planned in the position it was written, which is how you take the decision away from the planner."
  - text: "It limits the planner to one join per query"
    why: "The limit counts relations merged into one search problem, not joins in the statement. A twelve table join still plans."
  - text: "It disables the genetic optimizer"
    why: "The genetic optimizer is governed by its own threshold. Setting the collapse limit to one happens to make the problems small, which means the threshold is never reached, but that is a side effect."
  - text: "It makes the planner consider only left-deep orders"
    why: "The restriction is to the written structure, which may be left-deep or not. The planner always considers other shapes when it is allowed to search."
```

```quiz
id: q-jo-from-collapse
question: "Which collapse does from_collapse_limit govern?"
options:
  - text: "Pulling a subquery in the FROM clause up into the parent query's list of relations"
    correct: true
    explain: "A subquery that is pulled up becomes part of the parent's search problem. The limit stops the pull-up when the merged problem would have more relations than it allows."
  - text: "Flattening explicit JOIN syntax into the FROM list"
    why: "That is the other limit. The two are separate settings because the two collapses are separate steps."
  - text: "How many relations may appear in a FROM clause at all"
    why: "There is no limit on that. Both settings are about merging planning problems, not about rejecting statements."
  - text: "Whether a common table expression is inlined"
    why: "Inlining a common table expression is governed by the MATERIALIZED keyword and whether it is referenced once, not by this setting."
```

```quiz
id: q-jo-equivalence
question: "One condition was written on one table, and the verbose plan shows a filter on all three. Why?"
options:
  - text: "The join conditions make the three columns members of one set of equal expressions, so a constant equal to one is equal to all of them"
    correct: true
    explain: "The planner tracks sets of expressions it knows to be equal, and distributes a constant qualification to every member, which lets every relation be cut down before anything is joined."
  - text: "The planner copied the condition to every relation in case one of the joins is removed"
    why: "The distribution is a consequence of equality, not a contingency. It happens whether or not any join could be removed."
  - text: "EXPLAIN with verbose prints the same condition once per relation for readability"
    why: "Each line is a real filter evaluated by that scan node, which is why the row counts under them are smaller."
  - text: "The condition was written three times by the rewriter expanding a view"
    why: "There is no view in this statement. The three filters come from one written condition and two join conditions."
```

```quiz
id: q-jo-join-removal
question: "A LEFT JOIN to a table with a unique key disappeared from the plan entirely. What made that legal?"
options:
  - text: "Nothing was selected from that table and the join is to a unique key, so the join can neither change the row count nor contribute a column"
    correct: true
    explain: "A left join keeps every row of the left side, and a unique key means at most one match, so the row count is unchanged. With no column selected there is nothing left for the join to produce."
  - text: "The table was empty, so the planner skipped it"
    why: "The table has a hundred rows. Emptiness is not something the planner knows at plan time anyway."
  - text: "The planner rewrote it as an inner join and then removed it as redundant"
    why: "An inner join to that table could not be removed, because it would filter rows that have no match. The removal depends on the join being outer."
  - text: "A unique index makes any join to that table free"
    why: "Selecting a column from it brings the join back, which the lesson shows. Uniqueness is one of the two conditions, not the whole of it."
```

```quiz
id: q-jo-where-on-nullable
question: "A LEFT JOIN with a WHERE condition on the right-hand table planned as a plain Hash Join. Why?"
options:
  - text: "A null-extended row cannot satisfy a condition on the nullable side, so no such row survives, which makes the join an inner join"
    correct: true
    explain: "The outer join exists to keep rows with no match, extended with nulls. If every such row is then filtered out, the outer join has no effect and the planner replaces it with an inner join, which it is allowed to reorder freely."
  - text: "The planner ignores the LEFT keyword when the condition is in the WHERE clause rather than the ON clause"
    why: "It is not ignoring anything. The same condition in the ON clause keeps the outer join, because it is applied before the null extension rather than after."
  - text: "Hash Join and Hash Left Join are the same node with different labels"
    why: "They are different nodes with different behaviour. The left variant emits a null-extended row when the hash side has no match."
  - text: "The right-hand table has no nulls in it, so the outer join is unnecessary"
    why: "The nulls an outer join produces are invented by the join for unmatched rows. Whether the table contains nulls is a different question."
```

```quiz
id: q-jo-geqo-threshold
question: "When does the genetic optimizer take over, and what changes when it does?"
options:
  - text: "When one planning problem has at least geqo_threshold relations, which is twelve by default, and from then on the search is a random population bred over generations rather than exhaustive"
    correct: true
    explain: "Past the threshold the exhaustive search would cost more than the query. The genetic algorithm finds a good order quickly, does not guarantee the best, and with the default seed of zero does not give the same answer twice."
  - text: "When the statement has more than eight joins, because that is the collapse limit"
    why: "The collapse limit decides how big a problem gets built. The threshold decides which search runs on a problem of that size."
  - text: "When planning has already taken longer than a time limit"
    why: "There is no time limit in planning. The decision is made from the relation count before the search starts."
  - text: "Only when it is turned on, because it is off by default"
    why: "It is on by default. What is off by default is a fixed seed, which is why its plans can vary."
```

```quiz
id: q-jo-forcing-an-order
question: "How does each engine let you pin the join order you wrote?"
options:
  - text: "This server with a collapse limit of one, the other server engine with STRAIGHT_JOIN, and the file-based engine with CROSS JOIN"
    correct: true
    explain: "All three have one mechanism each, and all three carry the same warning: pinning the order means the plan can no longer improve when the data changes."
  - text: "All three with a hint in a comment before the statement"
    why: "This server has no hint syntax at all. Comment hints are a different engine's feature set."
  - text: "This server with CROSS JOIN, since the keyword exists in it too"
    why: "CROSS JOIN here is an inner join with no condition, and the planner reorders across it freely. Only in the file-based engine does it restrict the order."
  - text: "None of them; the order is always chosen by the optimizer"
    why: "All three reorder by default, and all three provide a way to stop it."
```

## What to remember

The join order is the biggest decision the planner makes, and the statement does not say what it should be.

The planner flattens the written join tree into a set of relations and conditions, so the order in the FROM clause is not a hint.

The search is bottom up with sub-problems reused, which makes it exponential in the number of relations rather than factorial.

join_collapse_limit governs flattening explicit JOIN syntax, from_collapse_limit governs pulling up a subquery, and either one at one means the structure you wrote is the structure that gets planned.

A comma and an explicit JOIN produce the same plan, because both are collapsed before the search starts.

The planner distributes a constant to every column it knows to be equal to it, so one written condition can become a filter on every relation.

A left join to a unique key with nothing selected from it is removed from the plan entirely.

A condition on the nullable side of an outer join turns that join into an inner join, because no null-extended row could survive it.

EXISTS becomes a join against distinct values or a semi join, and NOT EXISTS becomes an anti join node.

A lateral reference forces a nested loop with the referenced relation on the outside, and a constant false qualification collapses the whole plan to one node.

Past geqo_threshold relations in one problem the search becomes a genetic algorithm, which finds a good order rather than the best one.

geqo_seed is zero by default, which means the plan for a query with a dozen joins can change between two identical EXPLAINs.

The other server engine searches greedily with a search depth and a pruning level, and STRAIGHT_JOIN pins the written order.

The file-based engine adds one relation at a time by cheapest-looking, and CROSS JOIN is its instruction not to reorder.

## Practical tasks
```task
id: p-jo-the-written-order-and-the-limits
title: "The written order, and the limits"
folder: /home/learner/lab/jo-t1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/jo-t1
  cd /home/learner/lab/jo-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f facts.txt order.txt commas.txt derived.txt initdb.log lab.log plan-a.txt plan-b.txt
goal: |
  1. Make a cluster of your own on port 5580 with autovacuum off and three tables of ten thousand and a thousand and ten rows chained by their keys, analyze all three, then write facts.txt with the port and the rows of each, the nine settings about the join search with their values, and the left deep orders and the plans of every shape for three tables and eight and twelve.
  2. Write order.txt with the plan a three table join gets, whether the same join written in the opposite order gets the same plan, then the plans both ways of writing it get with the join collapse limit at one.
  3. Write commas.txt with whether the comma form and the explicit join form get the same plan, then the plan a subquery containing a join of its own gets, and the plan the same statement gets with the subquery collapse limit at one.
  4. Write derived.txt with the scans and conditions of a plan where one condition was written on one table, the rows it really returns, and the plan a qualification that is constant and false gets.
hints:
  - 'initdb -D pgd -U learner --auth=trust -E UTF8 and then append the port and the socket directory and autovacuum off to pgd/postgresql.conf'
  - 'PGOPTIONS with join_collapse_limit=1 sets the limit for one psql invocation without touching the configuration file'
  - 'writing both plans to files and comparing them with diff is how you answer whether two statements got the same plan'
  - 'explain with verbose on names the relation in every condition, and grep for Filter and Cond and Scan keeps the lines that matter'
solution: |
  cd /home/learner/lab/jo-t1
  W=/home/learner/lab/jo-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5580" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5580 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5580 -d postgres"
  $Q -q -c "create table big (id int primary key, mid_id int, v text) with (autovacuum_enabled = false, parallel_workers = 0)" -c "insert into big select i, (i % 1000) + 1, 'b' from generate_series(1, 10000) as i" -c "create table mid (id int primary key, small_id int, v text) with (autovacuum_enabled = false, parallel_workers = 0)" -c "insert into mid select i, (i % 10) + 1, 'm' from generate_series(1, 1000) as i" -c "create table small (id int primary key, v text) with (autovacuum_enabled = false, parallel_workers = 0)" -c "insert into small select i, 's' from generate_series(1, 10) as i" -c "analyze big" -c "analyze mid" -c "analyze small"
  $Q -tAc "select current_setting('port') as the_port, (select count(*) from big) as rows_in_big, (select count(*) from mid) as rows_in_mid, (select count(*) from small) as rows_in_small" > facts.txt
  $Q -tAc "select name, setting from pg_settings where name like 'geqo%' or name like '%collapse_limit' order by name" >> facts.txt
  $Q -tAc "select i as tables, factorial(i)::bigint as left_deep_orders, (factorial(2 * i - 2) / factorial(i - 1))::bigint as plans_of_every_shape from generate_series(2, 12) as i where i in (3, 8, 12)" >> facts.txt
  $Q -c "explain (costs off) select big.v, mid.v, small.v from big join mid on mid.id = big.mid_id join small on small.id = mid.small_id" 2>&1 | grep -vE "^$|^ *QUERY PLAN|^\(|^-" | sed -E "s/^ //" > order.txt
  $Q -c "explain (costs off) select big.v, mid.v, small.v from big join mid on mid.id = big.mid_id join small on small.id = mid.small_id" > plan-a.txt 2>&1
  $Q -c "explain (costs off) select big.v, mid.v, small.v from small join mid on mid.small_id = small.id join big on big.mid_id = mid.id" > plan-b.txt 2>&1
  if diff plan-a.txt plan-b.txt > /dev/null; then echo "both ways of writing it got the same plan" >> order.txt; else echo "the two ways of writing it got different plans" >> order.txt; fi
  PGOPTIONS='-c join_collapse_limit=1' $Q -c "explain (costs off) select big.v, mid.v, small.v from big join mid on mid.id = big.mid_id join small on small.id = mid.small_id" 2>&1 | grep -vE "^$|^ *QUERY PLAN|^\(|^-" | sed -E "s/^ //" >> order.txt
  PGOPTIONS='-c join_collapse_limit=1' $Q -c "explain (costs off) select big.v, mid.v, small.v from small join mid on mid.small_id = small.id join big on big.mid_id = mid.id" 2>&1 | grep -vE "^$|^ *QUERY PLAN|^\(|^-" | sed -E "s/^ //" >> order.txt
  $Q -c "explain (costs off) select big.v, mid.v, small.v from big, mid, small where mid.id = big.mid_id and small.id = mid.small_id" > plan-b.txt 2>&1
  if diff plan-a.txt plan-b.txt > /dev/null; then echo "the comma form and the join form got the same plan" > commas.txt; else echo "the comma form and the join form got different plans" > commas.txt; fi
  $Q -c "explain (costs off) select s.v from big, (select mid.v, mid.id from mid join small on small.id = mid.small_id) as s where s.id = big.mid_id and big.id = 3" 2>&1 | grep -vE "^$|^ *QUERY PLAN|^\(|^-" | sed -E "s/^ //" >> commas.txt
  PGOPTIONS='-c from_collapse_limit=1' $Q -c "explain (costs off) select s.v from big, (select mid.v, mid.id from mid join small on small.id = mid.small_id) as s where s.id = big.mid_id and big.id = 3" 2>&1 | grep -vE "^$|^ *QUERY PLAN|^\(|^-" | sed -E "s/^ //" >> commas.txt
  $Q -c "explain (costs off, verbose) select big.v from big join mid on mid.id = big.mid_id join small on small.id = mid.id where big.mid_id = 7" 2>&1 | grep -E "Filter|Cond|Scan" | sed -E "s/^ +//" > derived.txt
  $Q -tAc "select count(*) as rows_really from big join mid on mid.id = big.mid_id join small on small.id = mid.id where big.mid_id = 7" >> derived.txt
  $Q -c "explain (costs off) select big.v from big, mid where big.mid_id = mid.id and 1 = 0" 2>&1 | grep -vE "^$|^ *QUERY PLAN|^\(|^-" | sed -E "s/^ //" >> derived.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "facts.txt has the settings and the arithmetic"
    run: cd /home/learner/lab/jo-t1 && test -s facts.txt && cat facts.txt
    expect: |
      5580|10000|1000|10
      from_collapse_limit|8
      geqo|on
      geqo_effort|5
      geqo_generations|0
      geqo_pool_size|0
      geqo_seed|0
      geqo_selection_bias|2
      geqo_threshold|12
      join_collapse_limit|8
      3|6|12
      8|40320|17297280
      12|479001600|28158588057600
  - name: "order.txt has both ways of writing it"
    run: cd /home/learner/lab/jo-t1 && test -s order.txt && cat order.txt
    expect: |
      Hash Join
        Hash Cond: (mid.small_id = small.id)
        ->  Hash Join
              Hash Cond: (big.mid_id = mid.id)
              ->  Seq Scan on big
              ->  Hash
                    ->  Seq Scan on mid
        ->  Hash
              ->  Seq Scan on small
      both ways of writing it got the same plan
      Hash Join
        Hash Cond: (mid.small_id = small.id)
        ->  Hash Join
              Hash Cond: (big.mid_id = mid.id)
              ->  Seq Scan on big
              ->  Hash
                    ->  Seq Scan on mid
        ->  Hash
              ->  Seq Scan on small
      Hash Join
        Hash Cond: (big.mid_id = mid.id)
        ->  Seq Scan on big
        ->  Hash
              ->  Hash Join
                    Hash Cond: (mid.small_id = small.id)
                    ->  Seq Scan on mid
                    ->  Hash
                          ->  Seq Scan on small
  - name: "commas.txt has the subquery pulled up and not"
    run: cd /home/learner/lab/jo-t1 && test -s commas.txt && cat commas.txt
    expect: |
      the comma form and the join form got the same plan
      Nested Loop
        ->  Nested Loop
              ->  Index Scan using big_pkey on big
                    Index Cond: (id = 3)
              ->  Index Scan using mid_pkey on mid
                    Index Cond: (id = big.mid_id)
        ->  Index Only Scan using small_pkey on small
              Index Cond: (id = mid.small_id)
      Hash Join
        Hash Cond: (mid.id = big.mid_id)
        ->  Hash Join
              Hash Cond: (mid.small_id = small.id)
              ->  Seq Scan on mid
              ->  Hash
                    ->  Seq Scan on small
        ->  Hash
              ->  Index Scan using big_pkey on big
                    Index Cond: (id = 3)
  - name: "derived.txt has the condition on every relation"
    run: cd /home/learner/lab/jo-t1 && test -s derived.txt && cat derived.txt
    expect: |
      ->  Index Only Scan using mid_pkey on public.mid
      Index Cond: (mid.id = 7)
      ->  Seq Scan on public.small
      Filter: (small.id = 7)
      ->  Seq Scan on public.big
      Filter: (big.mid_id = 7)
      10
      Result
        One-Time Filter: false
```
```task
id: p-jo-joins-it-removes-and-rewrites
title: "Joins it removes, rewrites and cannot move"
folder: /home/learner/lab/jo-t2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/jo-t2
  cd /home/learner/lab/jo-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f facts.txt removal.txt semi.txt lateral.txt initdb.log lab.log
goal: |
  1. Make a cluster of your own on port 5581 with autovacuum off and five tables, three chained by their keys and one with a unique key and one with duplicates, analyze them all, then write facts.txt with the port and the rows of the last two and their unique indexes and their indexes, the plan a left join to the unique one gets, the plan a left join to the one with duplicates gets, and the rows each returns.
  2. Write removal.txt with the plan the same left join gets once a column of the unique table is selected, the plan a left join from the small table to the medium one gets, the plan the same statement gets with a condition on the nullable side, and the rows each returns.
  3. Write semi.txt with the plan an exists subquery gets, the plan the same subquery negated gets, and the rows each returns.
  4. Write lateral.txt with the plan a lateral subquery gets and the rows it returns, then the plan a join with a constant false qualification gets and the rows that returns.
hints:
  - 'a left join to a unique key with nothing selected from that table has nothing to do, which is visible in the plan rather than in a setting'
  - 'the same condition in the where clause and in the on clause are two different statements, because one is applied after the null extension and the other before'
  - 'exists and not exists get different nodes, and the name of the second one is in the plan'
  - 'a lateral subquery references the row beside it, so only one join order is legal and the plan says which'
solution: |
  cd /home/learner/lab/jo-t2
  W=/home/learner/lab/jo-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5581" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5581 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5581 -d postgres"
  $Q -q -c "create table big (id int primary key, mid_id int, v text) with (autovacuum_enabled = false, parallel_workers = 0)" -c "insert into big select i, (i % 1000) + 1, 'b' from generate_series(1, 10000) as i" -c "create table mid (id int primary key, small_id int, v text) with (autovacuum_enabled = false, parallel_workers = 0)" -c "insert into mid select i, (i % 10) + 1, 'm' from generate_series(1, 1000) as i" -c "create table small (id int primary key, v text) with (autovacuum_enabled = false, parallel_workers = 0)" -c "insert into small select i, 's' from generate_series(1, 10) as i" -c "create table u (id int primary key, v text) with (autovacuum_enabled = false, parallel_workers = 0)" -c "insert into u select i, 'u' from generate_series(1, 100) as i" -c "create table d (id int, v text) with (autovacuum_enabled = false, parallel_workers = 0)" -c "insert into d select (i % 50) + 1, 'd' from generate_series(1, 100) as i" -c "analyze big" -c "analyze mid" -c "analyze small" -c "analyze u" -c "analyze d"
  $Q -tAc "select current_setting('port') as the_port, (select count(*) from u) as rows_in_u, (select count(*) from d) as rows_in_d, (select count(*) from pg_index where indrelid = 'u'::regclass and indisunique) as unique_indexes_on_u, (select count(*) from pg_index where indrelid = 'd'::regclass) as indexes_on_d" > facts.txt
  $Q -c "explain (costs off) select mid.v from mid left join u on u.id = mid.id" 2>&1 | grep -vE "^$|^ *QUERY PLAN|^\(|^-" | sed -E "s/^ //" >> facts.txt
  $Q -c "explain (costs off) select mid.v from mid left join d on d.id = mid.id" 2>&1 | grep -vE "^$|^ *QUERY PLAN|^\(|^-" | sed -E "s/^ //" >> facts.txt
  $Q -tAc "select (select count(*) from mid left join u on u.id = mid.id) as rows_through_u, (select count(*) from mid left join d on d.id = mid.id) as rows_through_d" >> facts.txt
  $Q -c "explain (costs off) select mid.v, u.v from mid left join u on u.id = mid.id" 2>&1 | grep -vE "^$|^ *QUERY PLAN|^\(|^-" | sed -E "s/^ //" > removal.txt
  $Q -c "explain (costs off) select small.v, mid.v from small left join mid on mid.small_id = small.id" 2>&1 | grep -vE "^$|^ *QUERY PLAN|^\(|^-" | sed -E "s/^ //" >> removal.txt
  $Q -c "explain (costs off) select small.v, mid.v from small left join mid on mid.small_id = small.id where mid.id > 500" 2>&1 | grep -vE "^$|^ *QUERY PLAN|^\(|^-" | sed -E "s/^ //" >> removal.txt
  $Q -tAc "select (select count(*) from small left join mid on mid.small_id = small.id) as rows_without_the_where, (select count(*) from small left join mid on mid.small_id = small.id where mid.id > 500) as rows_with_it" >> removal.txt
  $Q -c "explain (costs off) select mid.v from mid where exists (select 1 from big where big.mid_id = mid.id)" 2>&1 | grep -vE "^$|^ *QUERY PLAN|^\(|^-" | sed -E "s/^ //" > semi.txt
  $Q -c "explain (costs off) select mid.v from mid where not exists (select 1 from big where big.mid_id = mid.id)" 2>&1 | grep -vE "^$|^ *QUERY PLAN|^\(|^-" | sed -E "s/^ //" >> semi.txt
  $Q -tAc "select (select count(*) from mid where exists (select 1 from big where big.mid_id = mid.id)) as rows_that_exist, (select count(*) from mid where not exists (select 1 from big where big.mid_id = mid.id)) as rows_that_do_not" >> semi.txt
  $Q -c "explain (costs off) select mid.v, s.v from mid cross join lateral (select v from big where big.mid_id = mid.id limit 1) as s where mid.id < 5" 2>&1 | grep -vE "^$|^ *QUERY PLAN|^\(|^-" | sed -E "s/^ //" > lateral.txt
  $Q -tAc "select count(*) as rows_really from mid cross join lateral (select v from big where big.mid_id = mid.id limit 1) as s where mid.id < 5" >> lateral.txt
  $Q -c "explain (costs off) select big.v from big, mid where big.mid_id = mid.id and 1 = 0" 2>&1 | grep -vE "^$|^ *QUERY PLAN|^\(|^-" | sed -E "s/^ //" >> lateral.txt
  $Q -tAc "select count(*) as rows_really from big, mid where big.mid_id = mid.id and 1 = 0" >> lateral.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "facts.txt has the join that was removed"
    run: cd /home/learner/lab/jo-t2 && test -s facts.txt && cat facts.txt
    expect: |
      5581|100|100|1|0
      Seq Scan on mid
      Hash Left Join
        Hash Cond: (mid.id = d.id)
        ->  Seq Scan on mid
        ->  Hash
              ->  Seq Scan on d
      1000|1050
  - name: "removal.txt has the outer join turned inner"
    run: cd /home/learner/lab/jo-t2 && test -s removal.txt && cat removal.txt
    expect: |
      Hash Left Join
        Hash Cond: (mid.id = u.id)
        ->  Seq Scan on mid
        ->  Hash
              ->  Seq Scan on u
      Hash Right Join
        Hash Cond: (mid.small_id = small.id)
        ->  Seq Scan on mid
        ->  Hash
              ->  Seq Scan on small
      Hash Join
        Hash Cond: (mid.small_id = small.id)
        ->  Seq Scan on mid
              Filter: (id > 500)
        ->  Hash
              ->  Seq Scan on small
      1000|500
  - name: "semi.txt has the anti join"
    run: cd /home/learner/lab/jo-t2 && test -s semi.txt && cat semi.txt
    expect: |
      Hash Join
        Hash Cond: (mid.id = big.mid_id)
        ->  Seq Scan on mid
        ->  Hash
              ->  HashAggregate
                    Group Key: big.mid_id
                    ->  Seq Scan on big
      Hash Anti Join
        Hash Cond: (mid.id = big.mid_id)
        ->  Seq Scan on mid
        ->  Hash
              ->  Seq Scan on big
      1000|0
  - name: "lateral.txt has the one order that is legal"
    run: cd /home/learner/lab/jo-t2 && test -s lateral.txt && cat lateral.txt
    expect: |
      Nested Loop
        ->  Index Scan using mid_pkey on mid
              Index Cond: (id < 5)
        ->  Limit
              ->  Seq Scan on big
                    Filter: (mid_id = mid.id)
      4
      Result
        One-Time Filter: false
      0
```
```task
id: p-jo-twelve-tables-and-the-others
title: "Twelve tables, and the other two engines"
folder: /home/learner/lab/jo-t3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/jo-t3
  cd /home/learner/lab/jo-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f facts.txt geqo.txt mysql.txt sqlite.txt initdb.log lab.log jo1.db exhaustive.txt genetic.txt
  mysql learner -e "drop table if exists jt1"
  mysql learner -e "drop table if exists jt2"
  mysql learner -e "drop table if exists jt3"
goal: |
  1. Make a cluster of your own on port 5582 with autovacuum off and twelve tables of a hundred rows chained by their keys, analyze them all, then write facts.txt with the port and the tables of yours and the rows in each, the join collapse limit and the genetic threshold and whether the genetic optimizer is on, a census of the node types in the plan a twelve table join gets, and the rows it really returns.
  2. Write geqo.txt with how many join nodes the plan has when the twelve relations are searched exhaustively and how many when the genetic search is used at a fixed seed, whether the two plans are the same, then the plan a three table join gets with the threshold forced down to two, the four settings that shape the genetic search, and how many settings there are about the search in all.
  3. Write mysql.txt with three tables of your own in the other server engine of a thousand and a hundred and ten rows, what analyze reports for them, the rows, the search depth and the prune level and how many flags the optimizer switch has, the order the plan reads the tables in for two ways of writing the same join, the order it reads them in when the written order is forced, the plan in tree form with the costs and the row counts masked, how many steps the trace has and how many the join optimization step has and whether it records the plans it weighed, the rows it really returns, and the tables of yours left.
  4. Write sqlite.txt with a SQLite database of three tables of a thousand and a hundred and ten rows with two indexes analyzed, the plan a three table join gets, the plan the same join gets written so that the order cannot be changed, how many pragmas are about the optimizer, the rows it really returns, and a three row table naming how each engine searches and what cuts the search off.
hints:
  - 'a plpgsql do block with format and execute is the shortest way to make twelve tables that differ only in their number'
  - 'grep -oE over the node names then sort and uniq -c is a census, and sed can replace the index name with a phrase so the census does not depend on it'
  - 'the third and fifth fields of a line of that engine explain output are the table and the access type, which awk prints in order'
  - 'cross join in the file based engine is the instruction not to reorder, and straight_join is the keyword in the other one'
solution: |
  cd /home/learner/lab/jo-t3
  W=/home/learner/lab/jo-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5582" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5582 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5582 -d postgres"
  $Q -q -c "do \$q\$ begin for i in 1..12 loop execute format('create table j%s (id int primary key, nxt int, v text) with (autovacuum_enabled = false, parallel_workers = 0)', i); execute format('insert into j%s select g, g, %L from generate_series(1, 100) as g', i, 'v' || i); execute format('analyze j%s', i); end loop; end \$q\$"
  J="select j1.v from j1 join j2 on j2.id = j1.nxt join j3 on j3.id = j2.nxt join j4 on j4.id = j3.nxt join j5 on j5.id = j4.nxt join j6 on j6.id = j5.nxt join j7 on j7.id = j6.nxt join j8 on j8.id = j7.nxt join j9 on j9.id = j8.nxt join j10 on j10.id = j9.nxt join j11 on j11.id = j10.nxt join j12 on j12.id = j11.nxt where j1.id = 3"
  $Q -tAc "select current_setting('port') as the_port, (select count(*) from pg_tables where schemaname = 'public' and tablename like 'j%') as tables_of_mine, (select count(*) from j1) as rows_in_each" > facts.txt
  $Q -tAc "select current_setting('join_collapse_limit') as join_collapse_limit, current_setting('geqo_threshold') as geqo_threshold, current_setting('geqo') as geqo" >> facts.txt
  $Q -c "explain (costs off) $J" 2>&1 | grep -oE "Hash Join|Nested Loop|Merge Join|Seq Scan|Index Scan using [a-z0-9_]+|Index Only Scan using [a-z0-9_]+|Materialize" | sed -E "s/ using .*/ using an index/" | sort | uniq -c | sed -E "s/^ +//" >> facts.txt
  $Q -tAc "select count(*) as rows_really from j1 join j2 on j2.id = j1.nxt join j3 on j3.id = j2.nxt join j4 on j4.id = j3.nxt join j5 on j5.id = j4.nxt join j6 on j6.id = j5.nxt join j7 on j7.id = j6.nxt join j8 on j8.id = j7.nxt join j9 on j9.id = j8.nxt join j10 on j10.id = j9.nxt join j11 on j11.id = j10.nxt join j12 on j12.id = j11.nxt where j1.id = 3" >> facts.txt
  PGOPTIONS='-c join_collapse_limit=12 -c geqo=off' $Q -c "explain (costs off) $J" > exhaustive.txt 2>&1
  PGOPTIONS='-c join_collapse_limit=12 -c geqo=on -c geqo_seed=0.5' $Q -c "explain (costs off) $J" > genetic.txt 2>&1
  echo "join nodes with the exhaustive search $(grep -c 'Nested Loop\|Hash Join\|Merge Join' exhaustive.txt)" > geqo.txt
  echo "join nodes with the genetic search $(grep -c 'Nested Loop\|Hash Join\|Merge Join' genetic.txt)" >> geqo.txt
  if diff exhaustive.txt genetic.txt > /dev/null; then echo "the genetic search found the same plan" >> geqo.txt; else echo "the genetic search found a different plan" >> geqo.txt; fi
  PGOPTIONS='-c geqo_threshold=2 -c geqo_seed=0.5' $Q -c "explain (costs off) select j1.v from j1 join j2 on j2.id = j1.nxt join j3 on j3.id = j2.nxt where j1.id = 3" 2>&1 | grep -vE "^$|^ *QUERY PLAN|^\(|^-" | sed -E "s/^ //" >> geqo.txt
  $Q -tAc "select current_setting('geqo_effort') as the_effort, current_setting('geqo_pool_size') as the_pool_size, current_setting('geqo_generations') as the_generations, current_setting('geqo_selection_bias') as the_selection_bias" >> geqo.txt
  $Q -tAc "select count(*) as settings_about_the_search from pg_settings where name like 'geqo%' or name like '%collapse%'" >> geqo.txt
  mysql learner -e "create table jt1 (id int primary key, nxt int, key (nxt)) engine = innodb"
  mysql learner -e "create table jt2 (id int primary key, nxt int, key (nxt)) engine = innodb"
  mysql learner -e "create table jt3 (id int primary key, v char(1)) engine = innodb"
  mysql learner -e "insert into jt1 select seq, (seq % 100) + 1 from (with recursive r (seq) as (select 1 union all select seq + 1 from r where seq < 1000) select seq from r) as g"
  mysql learner -e "insert into jt2 select seq, (seq % 10) + 1 from (with recursive r (seq) as (select 1 union all select seq + 1 from r where seq < 100) select seq from r) as g"
  mysql learner -e "insert into jt3 select seq, 'x' from (with recursive r (seq) as (select 1 union all select seq + 1 from r where seq < 10) select seq from r) as g"
  mysql learner -e "analyze table jt1, jt2, jt3" | tail -3 > mysql.txt
  mysql learner -N -e "select concat('rows ', (select count(*) from jt1), ' ', (select count(*) from jt2), ' ', (select count(*) from jt3))" >> mysql.txt
  mysql learner -N -e "select concat('search depth ', @@optimizer_search_depth, ' prune level ', @@optimizer_prune_level, ' flags in optimizer_switch ', length(@@optimizer_switch) - length(replace(@@optimizer_switch, ',', '')) + 1)" >> mysql.txt
  mysql learner -e "explain select jt1.id from jt1 join jt2 on jt2.id = jt1.nxt join jt3 on jt3.id = jt2.nxt where jt3.v = 'x'" | awk 'NR > 1 {print "step " NR - 1 " reads " $3 " by " $5}' >> mysql.txt
  mysql learner -e "explain select jt1.id from jt3 join jt2 on jt2.nxt = jt3.id join jt1 on jt1.nxt = jt2.id where jt3.v = 'x'" | awk 'NR > 1 {print "step " NR - 1 " reads " $3 " by " $5}' >> mysql.txt
  mysql learner -e "explain select straight_join jt1.id from jt1 join jt2 on jt2.id = jt1.nxt join jt3 on jt3.id = jt2.nxt where jt3.v = 'x'" | awk 'NR > 1 {print "step " NR - 1 " reads " $3 " by " $5}' >> mysql.txt
  mysql learner --raw -e "explain format=tree select jt1.id from jt1 join jt2 on jt2.id = jt1.nxt join jt3 on jt3.id = jt2.nxt where jt3.v = 'x'" | sed -E "s/cost=[0-9.]+/cost=N/g; s/rows=[0-9.]+/rows=N/g" | grep -v "^$" >> mysql.txt
  mysql learner -e "set session optimizer_trace = 'enabled=on'; select jt1.id from jt1 join jt2 on jt2.id = jt1.nxt join jt3 on jt3.id = jt2.nxt where jt3.v = 'x'; select json_length(json_extract(trace, '\$.steps')) as steps, json_length(json_extract(trace, '\$.steps[1].join_optimization.steps')) as steps_in_join_optimization, trace like '%considered_execution_plans%' as it_records_the_plans_it_weighed from information_schema.optimizer_trace" | tail -2 >> mysql.txt
  mysql learner -N -e "select concat('rows really ', count(*)) from jt1 join jt2 on jt2.id = jt1.nxt join jt3 on jt3.id = jt2.nxt where jt3.v = 'x'" >> mysql.txt
  mysql learner -e "drop table jt1, jt2, jt3"
  mysql learner -N -e "select concat('tables of mine left ', count(*)) from information_schema.tables where table_schema = 'learner'" >> mysql.txt
  rm -f jo1.db
  stdbuf -oL sqlite3 jo1.db "create table s1 (id integer primary key, nxt int)" "create table s2 (id integer primary key, nxt int)" "create table s3 (id integer primary key, v text)" "insert into s1 select value, (value % 100) + 1 from generate_series(1, 1000)" "insert into s2 select value, (value % 10) + 1 from generate_series(1, 100)" "insert into s3 select value, 'x' from generate_series(1, 10)" "create index s1_nxt on s1 (nxt)" "create index s2_nxt on s2 (nxt)" "analyze" "select count(*) as the_rows from s1" > sqlite.txt
  stdbuf -oL sqlite3 -table jo1.db "explain query plan select s1.id from s3 join s2 on s2.nxt = s3.id join s1 on s1.nxt = s2.id where s1.id = 7" >> sqlite.txt
  stdbuf -oL sqlite3 -table jo1.db "explain query plan select s1.id from s3 cross join s2 on s2.nxt = s3.id cross join s1 on s1.nxt = s2.id where s1.id = 7" >> sqlite.txt
  stdbuf -oL sqlite3 jo1.db "select count(*) as pragmas_about_the_optimizer from pragma_pragma_list where name like '%optimiz%'" "select count(*) as rows_really from s3 join s2 on s2.nxt = s3.id join s1 on s1.nxt = s2.id where s1.id = 7" >> sqlite.txt
  stdbuf -oL sqlite3 -table jo1.db "select 'postgres' as the_engine, 'exhaustive, then genetic past a threshold' as how_it_searches, 'join_collapse_limit and geqo_threshold' as what_cuts_it_off union all select 'mysql', 'greedy with a search depth and pruning', 'optimizer_search_depth and straight_join' union all select 'sqlite', 'nearest neighbour, one order at a time', 'cross join keeps the written order'" >> sqlite.txt
  rm -f jo1.db
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "facts.txt has the twelve table census"
    run: cd /home/learner/lab/jo-t3 && test -s facts.txt && cat facts.txt
    expect: |
      5582|12|100
      8|12|on
      1 Hash Join
      1 Index Only Scan using an index
      9 Index Scan using an index
      10 Nested Loop
      2 Seq Scan
      1
  - name: "geqo.txt has both searches"
    run: cd /home/learner/lab/jo-t3 && test -s geqo.txt && cat geqo.txt
    expect: |
      join nodes with the exhaustive search 11
      join nodes with the genetic search 11
      the genetic search found a different plan
      Nested Loop
        ->  Hash Join
              Hash Cond: (j2.id = j1.nxt)
              ->  Seq Scan on j2
              ->  Hash
                    ->  Seq Scan on j1
                          Filter: (id = 3)
        ->  Index Only Scan using j3_pkey on j3
              Index Cond: (id = j2.nxt)
      5|0|0|2
      9
  - name: "mysql.txt has the order it chose and the order forced"
    run: cd /home/learner/lab/jo-t3 && test -s mysql.txt && cat mysql.txt
    expect: |
      learner.jt1	analyze	status	OK
      learner.jt2	analyze	status	OK
      learner.jt3	analyze	status	OK
      rows 1000 100 10
      search depth 62 prune level 1 flags in optimizer_switch 27
      step 1 reads jt3 by ALL
      step 2 reads jt2 by ref
      step 3 reads jt1 by ref
      step 1 reads jt3 by ALL
      step 2 reads jt2 by ref
      step 3 reads jt1 by ref
      step 1 reads jt1 by index
      step 2 reads jt2 by eq_ref
      step 3 reads jt3 by ALL
      EXPLAIN
      -> Nested loop inner join  (cost=N rows=N)
          -> Nested loop inner join  (cost=N rows=N)
              -> Filter: (jt3.v = 'x')  (cost=N rows=N)
                  -> Table scan on jt3  (cost=N rows=N)
              -> Covering index lookup on jt2 using nxt (nxt=jt3.id)  (cost=N rows=N)
          -> Covering index lookup on jt1 using nxt (nxt=jt2.id)  (cost=N rows=N)
      steps	steps_in_join_optimization	it_records_the_plans_it_weighed
      3	9	1
      rows really 1000
      tables of mine left 0
  - name: "sqlite.txt has the plan that cannot be reordered"
    run: cd /home/learner/lab/jo-t3 && test -s sqlite.txt && cat sqlite.txt
    expect: |
      1000
      QUERY PLAN
      |--SEARCH s1 USING INTEGER PRIMARY KEY (rowid=?)
      |--SEARCH s2 USING INTEGER PRIMARY KEY (rowid=?)
      `--SEARCH s3 USING INTEGER PRIMARY KEY (rowid=?)
      QUERY PLAN
      |--SCAN s3
      |--SEARCH s2 USING COVERING INDEX s2_nxt (nxt=?)
      `--SEARCH s1 USING INTEGER PRIMARY KEY (rowid=?)
      1
      1
      +------------+-------------------------------------------+------------------------------------------+
      | the_engine |              how_it_searches              |             what_cuts_it_off             |
      +------------+-------------------------------------------+------------------------------------------+
      | postgres   | exhaustive, then genetic past a threshold | join_collapse_limit and geqo_threshold   |
      | mysql      | greedy with a search depth and pruning    | optimizer_search_depth and straight_join |
      | sqlite     | nearest neighbour, one order at a time    | cross join keeps the written order       |
      +------------+-------------------------------------------+------------------------------------------+
```
