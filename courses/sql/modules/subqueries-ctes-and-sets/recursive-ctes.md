---
id: recursive-ctes
title: "Recursive CTEs"
summary: "WITH RECURSIVE as an iteration over a working table: the anchor and the recursive term, a counter with no table at all, a tree walked downwards with a depth and a path, the ancestors of one row walked upwards, the Recursive Union and WorkTable Scan the plan shows, a graph whose cycle never ends and the four ways to stop it, SEARCH DEPTH FIRST and BREADTH FIRST with the ordering column each sets, the four things the recursive term may not contain, and MySQL's iteration limit against Postgres having none."
minutes: 30
objectives:
  - Write a recursive CTE with an anchor term and a recursive term
  - Walk a parent link downwards, carrying a depth and a path
  - Walk the same link upwards to collect ancestors
  - Read Recursive Union, WorkTable Scan and the iteration count in a plan
  - Stop a cycle with a depth guard, with UNION, with a path array and with the CYCLE clause
  - Order the result with SEARCH DEPTH FIRST or SEARCH BREADTH FIRST
  - Name four constructs the recursive term may not use
sources:
  - title: "PostgreSQL recursive queries"
    url: https://www.postgresql.org/docs/18/queries-with.html
  - title: "PostgreSQL SELECT"
    url: https://www.postgresql.org/docs/18/sql-select.html
resources:
  - title: "PostgreSQL using EXPLAIN"
    url: https://www.postgresql.org/docs/18/using-explain.html
    kind: guide
---

A plain CTE computes a result once. A recursive one computes a first result, feeds it back into
itself, and keeps going until a round produces nothing. It is the only loop in SQL, and it is what
makes a parent link, a graph, a bill of materials or a thread of replies answerable in one
statement.

The name is misleading: nothing recurses. The engine keeps a working table, evaluates the recursive
term against whatever that table holds, appends the output to the result, replaces the working table
with the new rows, and repeats. When a round produces no rows, it stops. Hold that model and
everything in this lesson follows from it, including why a graph with a cycle runs forever.

## A counter

The smallest possible example uses no tables at all:

```console runnable
$ psql -c "with recursive n(i) as (select 1 union all select i + 1 from n where i < 5) select * from n"
 i 
---
 1
 2
 3
 4
 5
(5 rows)
```

Three parts, and every recursive CTE has them. The `RECURSIVE` keyword, which is written once after
`WITH` no matter how many CTEs follow. The anchor term, `select 1`, which runs once and seeds the
working table. And the recursive term, `select i + 1 from n where i < 5`, which refers to `n` — the
CTE being defined — and runs once per round against the rows the last round produced.

The rounds here are: working table holds 1, the term produces 2; working table holds 2, the term
produces 3; and so on until the working table holds 5, where `i < 5` is false, nothing is produced,
and the loop ends. `UNION ALL` between the two terms appends; `UNION` would additionally discard
duplicates, which matters later.

## A tree

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS node CASCADE" \
  -c "CREATE TABLE node (id int PRIMARY KEY, parent_id int REFERENCES node(id), label text)" \
  -c "INSERT INTO node VALUES (1,NULL,'ana'),(2,1,'bo'),(3,1,'cy'),(4,2,'di'),(5,2,'ed'),(6,4,'fay'),(7,3,'gus')"
$ psql -q -c "ANALYZE node"
$ psql -c "select * from node order by id"
 id | parent_id | label 
----+-----------+-------
  1 |           | ana
  2 |         1 | bo
  3 |         1 | cy
  4 |         2 | di
  5 |         2 | ed
  6 |         4 | fay
  7 |         3 | gus
(7 rows)
```

`ana` is the root, with a null parent. The table references itself, which is what makes it a tree
rather than a list.

## Downwards, with a depth

The anchor selects the root; the recursive term joins the table to the rows found so far, matching
each child to its parent. A counter carried through the join gives every row its depth:

```console runnable
$ psql -c "with recursive tree as (select id, parent_id, label, 1 as depth from node where parent_id is null union all select c.id, c.parent_id, c.label, t.depth + 1 from node c join tree t on c.parent_id = t.id) select * from tree order by depth, id"
 id | parent_id | label | depth 
----+-----------+-------+-------
  1 |           | ana   |     1
  2 |         1 | bo    |     2
  3 |         1 | cy    |     2
  4 |         2 | di    |     3
  5 |         2 | ed    |     3
  7 |         3 | gus   |     3
  6 |         4 | fay   |     4
(7 rows)
```

Note which side of the join is which: `node c` is the candidate child, `tree t` is the row already
found, and the condition reads child's parent equals found row's id. Reverse it and you walk the
other way.

The depth is just an expression, so it can be used for anything an expression can. Indenting by it
gives the listing people actually want to look at:

```console runnable
$ psql -tA -c "with recursive tree as (select id, label, 1 as depth from node where parent_id is null union all select c.id, c.label, t.depth + 1 from node c join tree t on c.parent_id = t.id) select repeat('  ', depth - 1) || label from tree order by depth, id"
ana
  bo
  cy
    di
    ed
    gus
      fay
```

Ordering by depth gives a level-by-level listing, which is not the same as the order you would draw
the tree in. For that, carry the path:

```console runnable
$ psql -c "with recursive tree as (select id, label, array[id] as path from node where parent_id is null union all select c.id, c.label, t.path || c.id from node c join tree t on c.parent_id = t.id) select id, label, path from tree order by path"
 id | label |   path    
----+-------+-----------
  1 | ana   | {1}
  2 | bo    | {1,2}
  4 | di    | {1,2,4}
  6 | fay   | {1,2,4,6}
  5 | ed    | {1,2,5}
  3 | cy    | {1,3}
  7 | gus   | {1,3,7}
(7 rows)
```

Sorting by an array sorts element by element, so ordering by the path is depth-first order: each
node is followed by its own descendants. The path is also the thing to test against when the data
might contain a cycle, which the second half of this lesson does.

## Upwards

Nothing says the anchor has to be the root. Start at a leaf and join the other way to collect
ancestors:

```console runnable
$ psql -c "with recursive up as (select id, parent_id, label from node where id = 6 union all select p.id, p.parent_id, p.label from node p join up u on p.id = u.parent_id) select * from up"
 id | parent_id | label 
----+-----------+-------
  6 |         4 | fay
  4 |         2 | di
  2 |         1 | bo
  1 |           | ana
(4 rows)
```

`p.id = u.parent_id` instead of `c.parent_id = t.id`, and the same table walks the other direction.
The loop ends at the root, because `ana` has a null parent and nothing joins to null.

A subtree is the downward walk with a different anchor:

```console runnable
$ psql -tA -F '|' -c "with recursive sub as (select id, label from node where id = 2 union all select c.id, c.label from node c join sub s on c.parent_id = s.id) select count(*), string_agg(label, ',' order by id) from sub"
4|bo,di,ed,fay
```

Four rows: `bo` and everything beneath it. The outer query is an ordinary aggregate over the CTE,
which is worth saying out loud — once the recursion is done, a recursive CTE is just a set of rows.

## What the plan says

```console runnable
$ psql -tAq -c "explain (costs off) with recursive tree as (select id, parent_id, label, 1 as depth from node where parent_id is null union all select c.id, c.parent_id, c.label, t.depth + 1 from node c join tree t on c.parent_id = t.id) select * from tree"
CTE Scan on tree
  CTE tree
    ->  Recursive Union
          ->  Seq Scan on node
                Filter: (parent_id IS NULL)
          ->  Hash Join
                Hash Cond: (c.parent_id = t.id)
                ->  Seq Scan on node c
                ->  Hash
                      ->  WorkTable Scan on tree t
```

Three node types to recognise. `Recursive Union` is the loop. Its first child is the anchor term,
run once. Its second child is the recursive term, run once per round. And `WorkTable Scan` is where
the recursive term reads the previous round's output — that node, and only that node, is the working
table. A recursive CTE is always materialized, so `CTE Scan` sits on top and no keyword changes it.

`ANALYZE` puts numbers on the rounds:

```console runnable
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) with recursive tree as (select id, parent_id, label, 1 as depth from node where parent_id is null union all select c.id, c.parent_id, c.label, t.depth + 1 from node c join tree t on c.parent_id = t.id) select * from tree"
CTE Scan on tree (actual rows=7.00 loops=1)
  Storage: Memory  Maximum Storage: 17kB
  CTE tree
    ->  Recursive Union (actual rows=7.00 loops=1)
          Storage: Memory  Maximum Storage: 33kB
          ->  Seq Scan on node (actual rows=1.00 loops=1)
                Filter: (parent_id IS NULL)
                Rows Removed by Filter: 6
          ->  Hash Join (actual rows=1.50 loops=4)
                Hash Cond: (c.parent_id = t.id)
                ->  Seq Scan on node c (actual rows=7.00 loops=4)
                ->  Hash (actual rows=1.75 loops=4)
                      Buckets: 1024  Batches: 1  Memory Usage: 9kB
                      ->  WorkTable Scan on tree t (actual rows=1.75 loops=4)
```

`loops=4` on the recursive term is the number of rounds: three that produced rows — depths two,
three and four — and a fourth that produced nothing and ended the loop. The averages confirm it,
since these are per-loop figures: the join emitted 1.50 rows per round, which is the six
non-root rows over four rounds, and the working table held 1.75 rows per round, which is seven over
four. Note also the whole table being scanned on every round: a recursive walk over a large tree
wants an index on the parent column, or those rounds get expensive.

## A graph, and the cycle that never ends

A tree cannot loop. A graph can:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS edge CASCADE" \
  -c "CREATE TABLE edge (src text, dst text)" \
  -c "INSERT INTO edge VALUES ('a','b'),('b','c'),('c','a'),('b','d')"
$ psql -q -c "ANALYZE edge"
$ psql -c "select * from edge"
 src | dst 
-----+-----
 a   | b
 b   | c
 c   | a
 b   | d
(4 rows)
```

`a` to `b` to `c` to `a`. A walk from `a` with `UNION ALL` and no guard never produces an empty
round, so it never stops — Postgres has no iteration limit, and the query runs until the disk or
your patience fills up. Four ways to stop it, in increasing order of precision.

A depth guard, which is blunt but always available:

```console runnable
$ psql -c "with recursive walk as (select src, dst, 1 as depth from edge where src = 'a' union all select e.src, e.dst, w.depth + 1 from edge e join walk w on e.src = w.dst where w.depth < 4) select * from walk order by depth, src, dst"
 src | dst | depth 
-----+-----+-------
 a   | b   |     1
 b   | c   |     2
 b   | d   |     2
 c   | a   |     3
 a   | b   |     4
(5 rows)
```

It terminates, and it tells you nothing about whether four was enough. The `a|b` row appearing twice
is the cycle, caught mid-lap.

`UNION` instead of `UNION ALL`, which discards rows it has already produced. If what you want is
the set of reachable nodes rather than the paths to them, this is the whole answer:

```console runnable
$ psql -c "with recursive reach(n) as (select 'a'::text union select e.dst from edge e join reach r on e.src = r.n) select * from reach order by n"
 n 
---
 a
 b
 c
 d
(4 rows)
```

The loop ends because the round that would produce `a` again produces a duplicate, which is
dropped, leaving an empty round. This works only when the rows really do repeat — carry a depth or
a path in the same CTE and every row is distinct again, and the loop is back to being infinite.

A path array, which stops the walk from revisiting a node and keeps the paths:

```console runnable
$ psql -c "with recursive walk as (select src, dst, array[src, dst] as path from edge where src = 'a' union all select e.src, e.dst, w.path || e.dst from edge e join walk w on e.src = w.dst where not (e.dst = any(w.path))) select src, dst, path from walk order by path"
 src | dst |  path   
-----+-----+---------
 a   | b   | {a,b}
 b   | c   | {a,b,c}
 b   | d   | {a,b,d}
(3 rows)
```

Three edges, no repetition, and each row knows how it was reached. The condition reads as not
already visited, and it is the general solution — any graph, any shape.

And the `CYCLE` clause, which is the same idea written by the engine. It takes the column to watch,
a flag column to set, and a column to keep the path in:

```console runnable
$ psql -c "with recursive walk as (select src, dst from edge where src = 'a' union all select e.src, e.dst from edge e join walk w on e.src = w.dst) cycle dst set is_cycle using cpath select src, dst, is_cycle from walk order by src, dst"
 src | dst | is_cycle 
-----+-----+----------
 a   | b   | f
 a   | b   | t
 b   | c   | f
 b   | d   | f
 c   | a   | f
(5 rows)
```

The walk stops itself, and the row where the loop closed is marked `t`. One row more than the path
array gave, because `CYCLE` reports the repeat rather than suppressing it — which is often what you
want, since a cycle in data that should be a tree is a bug you would like to see. `USING cpath` is
not optional, and that column is in the CTE's output whether or not you select it.

## Ordering the walk

Two clauses give the result a column to order by. Depth first:

```console runnable
$ psql -c "with recursive tree as (select id, label from node where parent_id is null union all select c.id, c.label from node c join tree t on c.parent_id = t.id) search depth first by id set ord select id, label from tree order by ord"
 id | label 
----+-------
  1 | ana
  2 | bo
  4 | di
  6 | fay
  5 | ed
  3 | cy
  7 | gus
(7 rows)
```

Breadth first:

```console runnable
$ psql -c "with recursive tree as (select id, label from node where parent_id is null union all select c.id, c.label from node c join tree t on c.parent_id = t.id) search breadth first by id set ord select id, label from tree order by ord"
 id | label 
----+-------
  1 | ana
  2 | bo
  3 | cy
  4 | di
  5 | ed
  7 | gus
  6 | fay
(7 rows)
```

The column they set is not an integer, and looking at it explains why each one sorts the way it
does. Breadth first sets a row of two values, the depth and the key:

```console runnable
$ psql -c "with recursive tree as (select id, label from node where parent_id is null union all select c.id, c.label from node c join tree t on c.parent_id = t.id) search breadth first by id set ord select id, label, ord from tree order by ord"
 id | label |  ord  
----+-------+-------
  1 | ana   | (0,1)
  2 | bo    | (1,2)
  3 | cy    | (1,3)
  4 | di    | (2,4)
  5 | ed    | (2,5)
  7 | gus   | (2,7)
  6 | fay   | (3,6)
(7 rows)
```

Depth first sets an array of rows — the keys of every ancestor, then its own:

```console runnable
$ psql -c "with recursive tree as (select id, label from node where parent_id is null union all select c.id, c.label from node c join tree t on c.parent_id = t.id) search depth first by id set ord select id, label, ord from tree order by ord"
 id | label |        ord        
----+-------+-------------------
  1 | ana   | {(1)}
  2 | bo    | {(1),(2)}
  4 | di    | {(1),(2),(4)}
  6 | fay   | {(1),(2),(4),(6)}
  5 | ed    | {(1),(2),(5)}
  3 | cy    | {(1),(3)}
  7 | gus   | {(1),(3),(7)}
(7 rows)
```

Which is the path array from earlier, built for you. The clauses are convenience, not capability:
anything they do can be done by carrying a column by hand, and they are worth using because the
hand-written version is where the off-by-one lives. Both are Postgres 14 and later.

## Four things the recursive term may not do

Forget `RECURSIVE` and the CTE is an ordinary one that mentions a name it cannot see — the same
error a forward reference gives, with a hint that names the fix:

```console runnable
$ psql -c "with n(i) as (select 1 union all select i + 1 from n where i < 3) select * from n"
ERROR:  relation "n" does not exist
LINE 1: ...ith n(i) as (select 1 union all select i + 1 from n where i ...
                                                             ^
DETAIL:  There is a WITH item named "n", but it cannot be referenced from this part of the query.
HINT:  Use WITH RECURSIVE, or re-order the WITH items to remove forward references.
```

The recursive term may mention the CTE once, and only once:

```console runnable
$ psql -c "with recursive n(i) as (select 1 union all select a.i + 1 from n a, n b where a.i < 3) select * from n"
ERROR:  recursive reference to query "n" must not appear more than once
LINE 1: ...) as (select 1 union all select a.i + 1 from n a, n b where ...
                                                             ^
```

It may not aggregate over it, because an aggregate would need the whole result and only the last
round is available:

```console runnable
$ psql -c "with recursive n(i) as (select 1 union all select max(i) + 1 from n where i < 3) select * from n"
ERROR:  aggregate functions are not allowed in a recursive query's recursive term
LINE 1: with recursive n(i) as (select 1 union all select max(i) + 1...
                                                          ^
```

And it may not reach the CTE through an outer join, which could invent rows the loop would then
follow:

```console runnable
$ psql -c "with recursive n(i) as (select 1 union all select i + 1 from node left join n on true where i < 3) select * from n"
ERROR:  recursive reference to query "n" must not appear within an outer join
LINE 1: ...lect 1 union all select i + 1 from node left join n on true ...
                                                             ^
```

The same list forbids `ORDER BY`, `LIMIT` and `OFFSET` on the recursive term, and window functions
over the recursive reference. Everything in the list has the same cause: the term sees one round,
not the whole result. Aggregate and sort outside the CTE, where the rows are all present.

## The other two engines

Both have `WITH RECURSIVE`, with the same anchor-and-term shape:

```console runnable
$ sqlite3 ":memory:" "with recursive n(i) as (select 1 union all select i + 1 from n where i < 5) select group_concat(i) from n;"
1,2,3,4,5
```

```console runnable
$ mysql learner -N -B -e "with recursive n(i) as (select 1 union all select i + 1 from n where i < 5) select group_concat(i) from n;"
1,2,3,4,5
```

MySQL also has something Postgres does not — a limit on the number of rounds, which turns a missing
guard into an error rather than a runaway:

```console runnable
$ mysql learner -N -B -e "with recursive n(i) as (select 1 union all select i + 1 from n) select max(i) from n;"
ERROR 3636 (HY000) at line 1: Recursive query aborted after 1001 iterations. Try increasing @@cte_max_recursion_depth to a larger value.
```

In Postgres the same query runs until something else stops it, so the guard is your responsibility.
A `LIMIT` on the outer query is not a guard either in general — it stops the loop only when the
plan can stream rows out of it. Write the depth condition, or the path test, and mean it.
[[other-engines]] has the rest of the comparison, and neither engine has the `CYCLE` or `SEARCH`
clauses.

```quiz
id: rec-three-parts
question: "What are the two halves of a recursive CTE, either side of UNION ALL?"
options:
  - text: "An anchor term that runs once to seed the working table, and a recursive term that runs once per round against the previous round's rows"
    correct: true
  - text: "A base case and an inductive case, both evaluated once"
  - text: "A query and its inverse, which must return the same columns"
  - text: "A select and an update, applied alternately"
explain: "The engine keeps a working table. It appends the recursive term's output to the result, replaces the working table with that output, and repeats until a round produces nothing."
```

```quiz
id: rec-worktable-scan
question: "In a plan, what does `WorkTable Scan on tree t` read?"
options:
  - text: "The rows the previous round produced, and nothing else"
    correct: true
  - text: "Every row the CTE has produced so far"
  - text: "The table the CTE selects from"
  - text: "A temporary table created for the statement"
explain: "That one node is the working table. It is why the recursive term cannot aggregate over the CTE — only the last round is visible to it."
```

```quiz
id: rec-loops-are-rounds
question: "A recursive term's node reports `loops=4` while the CTE returns seven rows. What is 4?"
options:
  - text: "The number of rounds, including the final one that produced nothing and ended the loop"
    correct: true
  - text: "The number of rows the anchor term produced"
  - text: "The depth of the deepest row minus one"
  - text: "The number of times the whole statement was executed"
explain: "Rows and row counts beside such a node are per-round averages. Multiply to get the real work, which is also how you notice that every round rescans the table."
```

```quiz
id: rec-union-stops-cycle
question: "A walk over a graph with a cycle terminates when written with UNION, and runs forever with UNION ALL. Why?"
options:
  - text: "UNION discards rows already produced, so the lap that repeats produces an empty round"
    correct: true
  - text: "UNION adds an implicit depth limit"
  - text: "UNION sorts the rows, which detects the repeat"
  - text: "UNION ALL is not allowed to reference the CTE twice"
explain: "It only works while the rows really do repeat. Carry a depth or a path in the same CTE and every row becomes distinct, so the duplicate check never fires and the loop is infinite again."
```

```quiz
id: rec-path-guard
question: "What does `where not (e.dst = any(w.path))` do in a recursive term that carries a path array?"
options:
  - text: "Refuses to extend a path to a node that path has already visited, which stops a cycle in any graph"
    correct: true
  - text: "Removes duplicate rows from the final result"
  - text: "Limits the walk to paths of at most one element"
  - text: "Checks that the destination exists in the table"
explain: "It is the general cure, and the CYCLE clause is the same idea written by the engine. CYCLE marks the closing row rather than suppressing it, so it returns one row more."
```

```quiz
id: rec-search-columns
question: "`search breadth first by id set ord` adds an `ord` column. What is in it?"
options:
  - text: "A row of two values, the depth and the key, which sorts level by level"
    correct: true
  - text: "An integer counting from one"
  - text: "An array of the keys of every ancestor"
  - text: "The key of the parent row"
explain: "Depth first sets the array of ancestor keys instead, which is exactly the path array you would otherwise build by hand. Both clauses arrived in Postgres 14."
```

```quiz
id: rec-recursive-term-limits
question: "Which of these is allowed in a recursive term?"
options:
  - text: "An inner join to the recursive CTE, mentioned exactly once"
    correct: true
  - text: "An aggregate over the recursive CTE"
  - text: "A LEFT JOIN whose nullable side is the recursive CTE"
  - text: "Two references to the recursive CTE with different aliases"
explain: "Each of the other three raises its own error, and all three have the same cause — the term sees one round, not the whole result. Aggregate and sort outside the CTE."
```

```mistakes
- mistake: "Forgetting the RECURSIVE keyword"
  fix: "The error is relation does not exist, with a DETAIL saying there is a WITH item of that name that cannot be referenced from there, and a HINT naming WITH RECURSIVE. One keyword after WITH covers every CTE in the statement."
- mistake: "Walking a graph with UNION ALL and no guard"
  fix: "Postgres has no iteration limit, so the query runs until it exhausts disk or is cancelled. Add a depth condition, a path test, or the CYCLE clause before running it on real data."
- mistake: "Relying on UNION to stop a cycle while carrying a depth or a path"
  fix: "Those columns make every row distinct, so nothing is ever a duplicate and the loop never ends. UNION only terminates a walk whose rows genuinely repeat."
- mistake: "Aggregating inside the recursive term"
  fix: "Only the previous round is visible there, so max, count and sum are rejected outright. Put the aggregate in the outer query, where the whole result exists."
- mistake: "Expecting the rows in tree order without asking for one"
  fix: "Order by the depth for a level-by-level listing, by a path array or SEARCH DEPTH FIRST for the shape you would draw. Without an ORDER BY the order is whatever the rounds happened to produce."
- mistake: "Walking a large tree with no index on the parent column"
  fix: "Every round joins the whole table against the working table, as the plan's repeated Seq Scan shows. An index on the parent column turns each round into a lookup."
- mistake: "Using LIMIT as the guard"
  fix: "It bounds the output, not the loop, and only helps when the plan can stream rows out of the recursion. Bound the recursion itself."
```

## Practice

```task
id: rec-walk-a-tree
title: "Down, up and across a parts list"
goal: |
  In `/home/learner/lab/subqueries/rec`, the setup has created `part (id, parent_id, name)` with
  seven rows — a bike, its wheel and frame, their parts, and one part four levels down.

  1. Write `depth.txt`: `name|depth` for every part, root at depth 1, ordered by depth then id.
  2. Write `tree.txt`: one line per part, indented by two spaces per level below the root, in the
     order you would draw the tree. Carry an array of ids and order by it.
  3. Write `up.txt`: `name|steps` for the part called nipple and each of its ancestors, with steps
     counting 0 for nipple itself, ordered by steps.
  4. Write `count.txt`: one line, the number of parts in the wheel's subtree, counting the wheel.
folder: /home/learner/lab/subqueries/rec
setup: |
  mkdir -p /home/learner/lab/subqueries/rec
  rm -f /home/learner/lab/subqueries/rec/*.txt
  psql -q -c "DROP TABLE IF EXISTS part CASCADE" \
    -c "CREATE TABLE part (id int PRIMARY KEY, parent_id int REFERENCES part(id), name text)" \
    -c "INSERT INTO part VALUES (1,NULL,'bike'),(2,1,'wheel'),(3,1,'frame'),(4,2,'rim'),(5,2,'spoke'),(6,4,'nipple'),(7,3,'fork')"
  psql -q -c "ANALYZE part"
hints:
  - "The anchor term selects the row to start from; the recursive term joins the table to the CTE."
  - "repeat('  ', depth - 1) || name gives the indentation, and an array of ids sorts depth first."
  - "To walk upwards, join on the parent of the row already found rather than on its children."
checks:
  - name: "Every part with its depth"
    run: cat /home/learner/lab/subqueries/rec/depth.txt
    expect: |
      bike|1
      wheel|2
      frame|2
      rim|3
      spoke|3
      fork|3
      nipple|4
  - name: "The tree as you would draw it"
    run: cat /home/learner/lab/subqueries/rec/tree.txt
    expect: |
      bike
        wheel
          rim
            nipple
          spoke
        frame
          fork
  - name: "The ancestors of the nipple"
    run: cat /home/learner/lab/subqueries/rec/up.txt
    expect: |
      nipple|0
      rim|1
      wheel|2
      bike|3
  - name: "The size of the wheel subtree"
    run: cat /home/learner/lab/subqueries/rec/count.txt
    expect: "4"
solution: |
  cd /home/learner/lab/subqueries/rec
  psql -tA -F '|' -c "with recursive t as (select id, name, 1 as depth from part where parent_id is null union all select c.id, c.name, t.depth + 1 from part c join t on c.parent_id = t.id) select name, depth from t order by depth, id" > depth.txt
  psql -tA -c "with recursive t as (select id, name, 1 as depth, array[id] as path from part where parent_id is null union all select c.id, c.name, t.depth + 1, t.path || c.id from part c join t on c.parent_id = t.id) select repeat('  ', depth - 1) || name from t order by path" > tree.txt
  psql -tA -F '|' -c "with recursive u as (select id, parent_id, name, 0 as steps from part where name = 'nipple' union all select p.id, p.parent_id, p.name, u.steps + 1 from part p join u on p.id = u.parent_id) select name, steps from u order by steps" > up.txt
  psql -tAc "with recursive s as (select id from part where name = 'wheel' union all select c.id from part c join s on c.parent_id = s.id) select count(*) from s" > count.txt
  cat depth.txt tree.txt up.txt count.txt
```

```task
id: rec-stop-a-cycle
title: "Four ways to stop a walk that would never end"
goal: |
  In `/home/learner/lab/subqueries/reccycle`, the setup has created `link (src, dst)` with five
  rows — a to b, b to c, c back to a, b to d and d to e. Every query below starts at a.

  1. Write `reach.txt`: one node per line, the nodes reachable from a including a itself, in
     alphabetical order, using UNION to end the loop.
  2. Write `paths.txt`: `src|dst|path` for every edge of every path out of a that never revisits a
     node, ordered by path, using an array and a not-visited test.
  3. Write `cycles.txt`: one line, the number of rows the CYCLE clause marks as closing a cycle,
     for the unguarded walk from a.
  4. Write `depth.txt`: one line, the number of rows a walk from a returns when the only guard
     is a depth below 3. Count them rather than listing them.
folder: /home/learner/lab/subqueries/reccycle
setup: |
  mkdir -p /home/learner/lab/subqueries/reccycle
  rm -f /home/learner/lab/subqueries/reccycle/*.txt
  psql -q -c "DROP TABLE IF EXISTS link CASCADE" \
    -c "CREATE TABLE link (src text, dst text)" \
    -c "INSERT INTO link VALUES ('a','b'),('b','c'),('c','a'),('b','d'),('d','e')"
  psql -q -c "ANALYZE link"
hints:
  - "UNION ends a walk whose rows repeat; it cannot help once a depth or a path makes every row distinct."
  - "The not-visited test is `where not (e.dst = any(w.path))`."
  - "The clause is written after the closing parenthesis of the CTE: cycle dst set is_cycle using cpath."
checks:
  - name: "Everything reachable from a"
    run: cat /home/learner/lab/subqueries/reccycle/reach.txt
    expect: |
      a
      b
      c
      d
      e
  - name: "The paths that never revisit a node"
    run: cat /home/learner/lab/subqueries/reccycle/paths.txt
    expect: |
      a|b|{a,b}
      b|c|{a,b,c}
      b|d|{a,b,d}
      d|e|{a,b,d,e}
  - name: "The row where the loop closed"
    run: cat /home/learner/lab/subqueries/reccycle/cycles.txt
    expect: "1"
  - name: "A blunt guard, and what it returns"
    run: cat /home/learner/lab/subqueries/reccycle/depth.txt
    expect: "5"
solution: |
  cd /home/learner/lab/subqueries/reccycle
  psql -tAc "with recursive r(n) as (select 'a'::text union select l.dst from link l join r on l.src = r.n) select n from r order by n" > reach.txt
  psql -tA -F '|' -c "with recursive w as (select src, dst, array[src, dst] as path from link where src = 'a' union all select l.src, l.dst, w.path || l.dst from link l join w on l.src = w.dst where not (l.dst = any(w.path))) select src, dst, path from w order by path" > paths.txt
  psql -tAc "with recursive w as (select src, dst from link where src = 'a' union all select l.src, l.dst from link l join w on l.src = w.dst) cycle dst set is_cycle using cpath select count(*) from w where is_cycle" > cycles.txt
  psql -tAc "with recursive w as (select src, dst, 1 as depth from link where src = 'a' union all select l.src, l.dst, w.depth + 1 from link l join w on l.src = w.dst where w.depth < 3) select count(*) from w" > depth.txt
  cat reach.txt paths.txt cycles.txt depth.txt
```

```task
id: rec-rounds-and-refusals
title: "Count the rounds, and read the four refusals"
goal: |
  In `/home/learner/lab/subqueries/recplan`, the setup has created the same `part` table. Three of
  the answers are counts of lines in an error message, so send stderr through the pipe.

  1. Write `rounds.txt`: the `loops=` figure reported on the WorkTable Scan line of the downward
     walk's plan, in the `loops=4` form the plan prints, measured with
     `explain (analyze, timing off, summary off, costs off, buffers off)`.
  2. Write `norec.txt`: the number of lines mentioning `WITH RECURSIVE` in the error from the
     counter `with n(i) as (select 1 union all select i + 1 from n where i < 3) select * from n`,
     written without the keyword.
  3. Write `twice.txt`: the number of lines mentioning `more than once` in the error from a
     recursive term that references the CTE under two aliases.
  4. Write `agg.txt`: the number of lines mentioning `not allowed in a recursive` in the error from
     a recursive term that uses max over the CTE.
folder: /home/learner/lab/subqueries/recplan
setup: |
  mkdir -p /home/learner/lab/subqueries/recplan
  rm -f /home/learner/lab/subqueries/recplan/*.txt
  psql -q -c "DROP TABLE IF EXISTS part CASCADE" \
    -c "CREATE TABLE part (id int PRIMARY KEY, parent_id int REFERENCES part(id), name text)" \
    -c "INSERT INTO part VALUES (1,NULL,'bike'),(2,1,'wheel'),(3,1,'frame'),(4,2,'rim'),(5,2,'spoke'),(6,4,'nipple'),(7,3,'fork')"
  psql -q -c "ANALYZE part"
hints:
  - "The rounds include the last one, which produces nothing and ends the loop."
  - "grep -o prints only the matching part of a line, which is how to pull loops= out of a node."
  - "psql writes errors to stderr, so a count needs 2>&1 before the pipe."
checks:
  - name: "The number of rounds the loop took"
    run: cat /home/learner/lab/subqueries/recplan/rounds.txt
    expect: "loops=4"
  - name: "The hint names the missing keyword"
    run: cat /home/learner/lab/subqueries/recplan/norec.txt
    expect: "1"
  - name: "One reference only"
    run: cat /home/learner/lab/subqueries/recplan/twice.txt
    expect: "1"
  - name: "No aggregate in the recursive term"
    run: cat /home/learner/lab/subqueries/recplan/agg.txt
    expect: "1"
solution: |
  cd /home/learner/lab/subqueries/recplan
  psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) with recursive t as (select id, parent_id, name, 1 as depth from part where parent_id is null union all select c.id, c.parent_id, c.name, t.depth + 1 from part c join t on c.parent_id = t.id) select * from t" | grep 'WorkTable Scan' | grep -o 'loops=[0-9]*' > rounds.txt
  psql -c "with n(i) as (select 1 union all select i + 1 from n where i < 3) select * from n" 2>&1 | grep -c 'WITH RECURSIVE' > norec.txt
  psql -c "with recursive n(i) as (select 1 union all select a.i + 1 from n a, n b where a.i < 3) select * from n" 2>&1 | grep -c 'more than once' > twice.txt
  psql -c "with recursive n(i) as (select 1 union all select max(i) + 1 from n where i < 3) select * from n" 2>&1 | grep -c 'not allowed in a recursive' > agg.txt
  cat rounds.txt norec.txt twice.txt agg.txt
```
