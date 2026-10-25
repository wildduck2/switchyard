---
id: having
title: "HAVING"
summary: "The clause that filters groups rather than rows: why an aggregate is legal there and not in WHERE, why an output alias is not, what happens when there is no GROUP BY at all, and the case for putting a non-aggregate predicate in WHERE even though PostgreSQL will move it for you. Includes the one shape where moving it changes the answer, the plans that show where the filter ended up, and the duplicate-hunting query that is the clause's best-known use."
minutes: 18
objectives:
  - Filter groups with HAVING on an aggregate
  - Explain why an aggregate is legal in HAVING and not in WHERE
  - Say which predicates belong in WHERE and why
  - Read the plan to see which node the filter landed on
  - Find a shape where HAVING and WHERE give different answers
  - Use HAVING with no GROUP BY, and predict the row count
sources:
  - title: "PostgreSQL GROUP BY and HAVING"
    url: https://www.postgresql.org/docs/18/queries-table-expressions.html#QUERIES-GROUP
  - title: "PostgreSQL SELECT"
    url: https://www.postgresql.org/docs/18/sql-select.html
resources:
  - title: "PostgreSQL GROUPING SETS, CUBE and ROLLUP"
    url: https://www.postgresql.org/docs/18/queries-table-expressions.html#QUERIES-GROUPING-SETS
    kind: reference
    note: "The shape in which a HAVING on a grouping column stops being equivalent to the same predicate in WHERE."
  - title: "PostgreSQL EXPLAIN"
    url: https://www.postgresql.org/docs/18/sql-explain.html
    kind: reference
    note: "For reading which node a Filter line belongs to, which is how you see where a predicate ended up."
---

`WHERE` filters rows. `HAVING` filters groups. Everything else in this lesson follows from that one sentence.

Eight sales across four regions:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS sale CASCADE" \
  -c "CREATE TABLE sale (id int PRIMARY KEY, region text, rep text, amount numeric(8,2), qty int)" \
  -c "INSERT INTO sale VALUES (1,'north','ana',100.00,2),(2,'north','bo',250.00,5),(3,'south','cy',80.00,1),(4,'south','ana',400.00,8),(5,'north','ana',120.00,3),(6,'west','di',60.00,1),(7,'south',NULL,90.00,2),(8,'east','ed',500.00,10)"
$ psql -q -c "ANALYZE sale"
$ psql -c "select * from sale order by id"
 id | region | rep | amount | qty
----+--------+-----+--------+-----
  1 | north  | ana | 100.00 |   2
  2 | north  | bo  | 250.00 |   5
  3 | south  | cy  |  80.00 |   1
  4 | south  | ana | 400.00 |   8
  5 | north  | ana | 120.00 |   3
  6 | west   | di  |  60.00 |   1
  7 | south  |     |  90.00 |   2
  8 | east   | ed  | 500.00 |  10
(8 rows)
```

Four groups:

```console runnable
$ psql -c "select region, count(*), sum(amount) from sale group by region order by region"
 region | count |  sum
--------+-------+--------
 east   |     1 | 500.00
 north  |     3 | 470.00
 south  |     3 | 570.00
 west   |     1 |  60.00
(4 rows)
```

## Filtering on an aggregate

```console runnable
$ psql -c "select region, count(*), sum(amount) from sale group by region having count(*) > 1 order by region"
 region | count |  sum
--------+-------+--------
 north  |     3 | 470.00
 south  |     3 | 570.00
(2 rows)
```

The two one-sale regions are gone. This is the thing `HAVING` exists for and the thing `WHERE` cannot do: `count(*)` has no value until the groups are built, and `WHERE` runs before they are. The previous lessons showed what happens if you try:

```
ERROR:  aggregate functions are not allowed in WHERE
```

Any aggregate works, and it need not be one you selected:

```console runnable
$ psql -c "select region, count(*), sum(amount) from sale group by region having sum(amount) > 300 order by region"
 region | count |  sum
--------+-------+--------
 east   |     1 | 500.00
 north  |     3 | 470.00
 south  |     3 | 570.00
(3 rows)
```

```console runnable
$ psql -c "select region from sale group by region having sum(amount) > 400 order by region"
 region
--------
 east
 north
 south
(3 rows)
```

That second query filters on a total it never shows, which is perfectly legal and occasionally exactly what a report wants.

Conditions combine with `AND` and `OR` like any other predicate:

```console runnable
$ psql -c "select region, count(*), sum(amount) from sale group by region having count(*) > 1 and sum(amount) > 500 order by region"
 region | count |  sum
--------+-------+--------
 south  |     3 | 570.00
(1 row)
```

## The alias does not work here

`GROUP BY` accepts an output name as a PostgreSQL extension. `HAVING` does not:

```console runnable
$ psql -c "select region, count(*) as n from sale group by region having n > 1"
ERROR:  column "n" does not exist
LINE 1: ...region, count(*) as n from sale group by region having n > 1
                                                                  ^
```

Repeat the aggregate. It is evaluated once either way — the planner does not compute `count(*)` twice because you wrote it twice — so the repetition costs nothing but typing. If the expression is long enough to be worth naming, wrap the whole query in a subquery or a CTE and filter outside, which [[subqueries-ctes-and-sets]] covers.

## A bare column still has to be grouped

`HAVING` is subject to the same rule as the select list:

```console runnable
$ psql -c "select region, count(*) from sale group by region having amount > 100"
ERROR:  column "sale.amount" must appear in the GROUP BY clause or be used in an aggregate function
LINE 1: ...region, count(*) from sale group by region having amount > 1...
                                                             ^
```

The group holds several amounts, so `amount > 100` has no single answer for it. Aggregate it and the question becomes askable:

```console runnable
$ psql -c "select region, count(*) from sale group by region having max(amount) > 300 order by region"
 region | count
--------+-------
 east   |     1
 south  |     3
(2 rows)
```

"Regions where some sale was over 300", which is a different question from "regions whose total was over 300", and the two give different answers over this data.

## The predicate that could go either way

A predicate on the *grouping column* is legal in `HAVING`, because the column has one value per group:

```console runnable
$ psql -c "select region, count(*) from sale group by region having region <> 'west' order by region"
 region | count
--------+-------
 east   |     1
 north  |     3
 south  |     3
(3 rows)
```

```console runnable
$ psql -c "select region, count(*) from sale where region <> 'west' group by region order by region"
 region | count
--------+-------
 east   |     1
 north  |     3
 south  |     3
(3 rows)
```

Same answer. And in PostgreSQL, the same plan too:

```console runnable
$ psql -tA -c "explain select region, count(*) from sale group by region having region <> 'west'"
HashAggregate  (cost=1.14..1.18 rows=4 width=13)
  Group Key: region
  ->  Seq Scan on sale  (cost=0.00..1.10 rows=7 width=5)
        Filter: (region <> 'west'::text)
```

The `Filter` is on the **scan**, not on the aggregate — the planner recognised that a predicate on the grouping key can be applied before grouping and moved it there. So the usual claim that `HAVING` is slower for this is false here. The reasons to write `WHERE` anyway are better ones:

- It says what you mean. "Ignore the west rows" is a statement about rows.
- Not every engine does the rewrite, and the one that does may stop doing it when the predicate gets complicated.
- It keeps `HAVING` meaning "a condition on the group", so a reader scanning the query knows which clause to look at.

Compare where the filter lands when the predicate really is about a group:

```console runnable
$ psql -tA -c "explain select region, count(*) from sale group by region having count(*) > 1"
HashAggregate  (cost=1.12..1.17 rows=1 width=13)
  Group Key: region
  Filter: (count(*) > 1)
  ->  Seq Scan on sale  (cost=0.00..1.08 rows=8 width=5)
```

Now the `Filter` line sits under `HashAggregate`, at the same indentation as `Group Key`, because it cannot be evaluated any earlier. **Reading which node a `Filter` belongs to is how you tell whether the server managed to move your predicate.**

## Where moving it changes the answer

The rewrite holds because the grouping column has one value per group. Subtotals break that assumption. `ROLLUP` adds a grand-total row in which the grouping column is null:

```console runnable
$ psql -c "select coalesce(region,'(total)'), count(*), sum(amount) from sale group by rollup (region) order by 1"
 coalesce | count |   sum
----------+-------+---------
 (total)  |     8 | 1600.00
 east     |     1 |  500.00
 north    |     3 |  470.00
 south    |     3 |  570.00
 west     |     1 |   60.00
(5 rows)
```

Now put `region <> 'west'` in each clause:

```console runnable
$ psql -c "select coalesce(region,'(total)'), count(*) from sale group by rollup (region) having region <> 'west' order by 1"
 coalesce | count
----------+-------
 east     |     1
 north    |     3
 south    |     3
(3 rows)
```

```console runnable
$ psql -c "select coalesce(region,'(total)'), count(*) from sale where region <> 'west' group by rollup (region) order by 1"
 coalesce | count
----------+-------
 (total)  |     7
 east     |     1
 north    |     3
 south    |     3
(4 rows)
```

The `HAVING` version lost the total row, because its region is null and `null <> 'west'` is unknown. The `WHERE` version kept it, now totalling the seven rows that survived the filter. **Three different results from three placements of the same predicate**, and only the `WHERE` one is what anybody asking this question wanted.

The plans show the difference directly:

```console runnable
$ psql -tA -c "explain select region, count(*) from sale group by rollup (region) having region <> 'west'"
MixedAggregate  (cost=0.00..1.20 rows=5 width=13)
  Hash Key: region
  Group Key: ()
  Filter: (region <> 'west'::text)
  ->  Seq Scan on sale  (cost=0.00..1.08 rows=8 width=5)
```

```console runnable
$ psql -tA -c "explain select region, count(*) from sale where region <> 'west' group by rollup (region)"
MixedAggregate  (cost=0.00..1.20 rows=5 width=13)
  Hash Key: region
  Group Key: ()
  ->  Seq Scan on sale  (cost=0.00..1.10 rows=7 width=5)
        Filter: (region <> 'west'::text)
```

The filter stayed on the aggregate in the first, because moving it would have changed the result and the planner knows it. `GROUPING SETS`, `ROLLUP` and `CUBE` are the last lesson of this module.

## HAVING with no GROUP BY

There is still a group — the single implicit one — so the clause is legal and acts as a gate on the whole result:

```console runnable
$ psql -c "select count(*), sum(amount) from sale having count(*) > 5"
 count |   sum
-------+---------
     8 | 1600.00
(1 row)
```

```console runnable
$ psql -c "select count(*), sum(amount) from sale having count(*) > 500"
 count | sum
-------+-----
(0 rows)
```

**One row or none, never more.** This is a genuinely useful shape: "give me the totals, but only if there is enough data to be worth reporting". It is also a trap in a program that assumes an aggregate query always returns a row, since that assumption holds everywhere except here.

## HAVING is not an anti join

A tempting use is finding the groups with nothing in them:

```console runnable
$ psql -c "select p.path, count(v.id) from page p left join visit v on v.page_id = p.id group by p.path having count(v.id) = 0 order by p.path"
   path   | count
----------+-------
 /pricing |     0
(1 row)
```

```console runnable
$ psql -c "select p.path from page p left join visit v on v.page_id = p.id where v.id is null order by p.path"
   path
----------
 /pricing
(1 row)
```

Both work. The `HAVING` form groups the whole join and then throws away all but one group; the `WHERE` form never builds the groups at all, and `NOT EXISTS` — the form [[joins]] recommends — does not even build the join. Prefer the anti join when the answer is "which parents have no children", and keep `HAVING count(…) = 0` for when you want the count alongside it.

## What it is really for

Hunting duplicates. This is the query most people meet `HAVING` through:

```console runnable
$ psql -c "select rep, count(*) from sale group by rep having count(*) > 1 order by rep"
 rep | count
-----+-------
 ana |     3
(1 row)
```

```console runnable
$ psql -c "select region, rep, count(*) from sale group by region, rep having count(*) > 1 order by region, rep"
 region | rep | count
--------+-----+-------
 north  | ana |     2
(1 row)
```

One rep appears three times overall, and exactly one region-and-rep pair appears more than once. Run this against the columns you are about to declare unique and you find out, before the constraint does, whether the data will let you — [[constraints]] is where that declaration goes.

And groups with more than one of something:

```console runnable
$ psql -c "select region, count(distinct rep) from sale group by region having count(distinct rep) > 1 order by region"
 region | count
--------+-------
 north  |     2
 south  |     2
(2 rows)
```

South has three sales by `cy`, `ana` and nobody recorded, so two distinct reps — the null not being counted, exactly as the counting lesson of this module described.

```quiz
id: hv-what-it-filters
question: "What does HAVING filter?"
options:
  - text: "Groups, after the aggregates have been computed"
    correct: true
  - text: "Rows, after WHERE has run"
  - text: "Rows, before they are assigned to groups"
  - text: "The output columns, after ORDER BY"
explain: "That is the whole definition, and everything else follows: an aggregate is available because the groups exist, and a bare ungrouped column is not, because the group holds several values of it."
```

```quiz
id: hv-no-alias
question: "`SELECT region, count(*) AS n FROM sale GROUP BY region HAVING n > 1` fails. What should it say instead?"
options:
  - text: "HAVING count(*) > 1, repeating the aggregate, which is evaluated once regardless"
    correct: true
  - text: "The same thing with the alias wrapped in double quotes, which makes it a visible column name"
  - text: "WHERE n > 1, since the alias is available there"
  - text: "GROUP BY region, n"
explain: "GROUP BY accepting an output name is a PostgreSQL extension that HAVING does not share. Repeating the aggregate costs nothing; if the expression is long, filter outside a subquery or CTE."
```

```quiz
id: hv-bare-column
question: "Why is `HAVING amount > 100` rejected when grouping by region?"
options:
  - text: "A group holds several amounts, so the predicate has no single answer for it"
    correct: true
  - text: "HAVING may only contain aggregates, never comparisons"
  - text: "amount is not in the select list"
  - text: "The comparison would be ambiguous because amount may be null"
explain: "It is the same rule as the select list. `HAVING max(amount) > 100` asks whether any sale in the group was over 100, which is a different question from whether the total was."
```

```quiz
id: hv-plan-filter
question: "In the plan, a Filter line appears indented under HashAggregate rather than under the Seq Scan. What does that tell you?"
options:
  - text: "The predicate could not be applied before grouping, so it is being evaluated on the groups"
    correct: true
  - text: "The query has no WHERE clause"
  - text: "The planner failed to optimise the query"
  - text: "The filter is applied twice, once per node"
explain: "A predicate on the grouping key normally gets pushed down to the scan, and the Filter appears there instead. Which node owns the Filter is how you see where your predicate ended up."
```

```quiz
id: hv-rollup-difference
question: "With `GROUP BY ROLLUP (region)`, why does `HAVING region <> 'west'` drop the grand-total row while the same predicate in WHERE does not?"
options:
  - text: "The total row's region is null, so the comparison is unknown there and HAVING drops it"
    correct: true
  - text: "HAVING is applied before the rollup adds the total row"
  - text: "ROLLUP requires every predicate to be in WHERE"
  - text: "The total row is not a group, so HAVING cannot see it"
explain: "This is why the planner refuses to push the predicate down in a rollup: moving it would change the answer. The WHERE version filters rows first and then totals the seven that survived."
```

```quiz
id: hv-no-group-by
question: "How many rows can `SELECT count(*) FROM sale HAVING count(*) > 5` return?"
options:
  - text: "One or none"
    correct: true
  - text: "Always exactly one"
  - text: "One per row in the table"
  - text: "None; HAVING requires GROUP BY"
explain: "The single implicit group is still a group, so HAVING gates the whole result. It is a useful shape for 'report only if there is enough data', and a trap for code that assumes an aggregate query always returns a row."
```

```quiz
id: hv-duplicates
question: "Which query finds the column values that appear more than once?"
options:
  - text: "SELECT col, count(*) FROM t GROUP BY col HAVING count(*) > 1"
    correct: true
  - text: "SELECT DISTINCT col FROM t WHERE count(*) > 1"
  - text: "SELECT col FROM t GROUP BY col WHERE count(*) > 1"
  - text: "SELECT col, count(*) FROM t HAVING count(*) > 1"
explain: "Run it over the columns you are about to declare unique and you learn, before the constraint does, whether the data allows it. The two WHERE variants are rejected outright, and the last has no GROUP BY so it asks about the whole table."
```

```mistakes
- **Putting an aggregate in `WHERE`.** It is rejected; the clause runs before the groups exist.
- **Using an output alias in `HAVING`.** `GROUP BY` takes one, `HAVING` does not. Repeat the aggregate.
- **Putting a row condition in `HAVING` out of habit.** Same answer for a plain group by, different answer under `ROLLUP`, and it misleads the reader either way.
- **Assuming `HAVING` on the grouping key is slower.** PostgreSQL pushes it to the scan; check the plan rather than the folklore.
- **Writing a bare ungrouped column in `HAVING`.** Aggregate it, and notice that `max(x) > n` asks a different question from `sum(x) > n`.
- **Expecting an aggregate query with `HAVING` to always return a row.** With no `GROUP BY` it returns one or none.
- **Using `HAVING count(child) = 0` as an anti join.** It works and builds the whole join first; `NOT EXISTS` does not.
- **Forgetting that `count(DISTINCT col)` skips nulls in a `HAVING` too.** A group with one real value and one missing has a distinct count of one.
```

## Practice

```task
id: hv-filtering-groups
title: "Filtering groups four ways"
goal: |
  In `/home/learner/lab/grouping/having`, the setup has created
  `sale (id, region, rep, amount, qty)` with eight rows across four regions. Two regions have one
  sale each; one sale has no rep.

  1. Write `all.txt`: one line per region, `region|count|sum`, in region order.
  2. Write `many.txt`: the same report restricted to regions with more than one sale.
  3. Write `big.txt`: the same report restricted to regions whose total is more than 300.
  4. Write `both.txt`: the same report restricted to regions that satisfy both conditions.
folder: /home/learner/lab/grouping/having
setup: |
  mkdir -p /home/learner/lab/grouping/having
  rm -f /home/learner/lab/grouping/having/*.txt
  psql -q -c "DROP TABLE IF EXISTS sale CASCADE" \
    -c "CREATE TABLE sale (id int PRIMARY KEY, region text, rep text, amount numeric(8,2), qty int)" \
    -c "INSERT INTO sale VALUES (1,'north','ana',100.00,2),(2,'north','bo',250.00,5),(3,'south','cy',80.00,1),(4,'south','ana',400.00,8),(5,'north','ana',120.00,3),(6,'west','di',60.00,1),(7,'south',NULL,90.00,2),(8,'east','ed',500.00,10)"
  psql -q -c "ANALYZE sale"
hints:
  - "A condition on an aggregate belongs in HAVING, which runs after the groups are built."
  - "The aggregate has to be written out again; the output name is not available in HAVING."
  - "Conditions in HAVING combine with AND like any other predicate."
checks:
  - name: "Four regions"
    run: cat /home/learner/lab/grouping/having/all.txt
    expect: |
      east|1|500.00
      north|3|470.00
      south|3|570.00
      west|1|60.00
  - name: "The single-sale regions are gone"
    run: cat /home/learner/lab/grouping/having/many.txt
    expect: |
      north|3|470.00
      south|3|570.00
  - name: "A one-sale region can still be big"
    run: cat /home/learner/lab/grouping/having/big.txt
    expect: |
      east|1|500.00
      north|3|470.00
      south|3|570.00
  - name: "Only one region satisfies both"
    run: cat /home/learner/lab/grouping/having/both.txt
    expect: "south|3|570.00"
solution: |
  cd /home/learner/lab/grouping/having
  psql -tA -F '|' -c "select region, count(*), sum(amount) from sale group by region order by region" > all.txt
  psql -tA -F '|' -c "select region, count(*), sum(amount) from sale group by region having count(*) > 1 order by region" > many.txt
  psql -tA -F '|' -c "select region, count(*), sum(amount) from sale group by region having sum(amount) > 300 order by region" > big.txt
  psql -tA -F '|' -c "select region, count(*), sum(amount) from sale group by region having count(*) > 1 and sum(amount) > 500 order by region" > both.txt
  cat all.txt many.txt big.txt both.txt
```

```task
id: hv-where-or-having
title: "The same predicate in two clauses, and the shape where it matters"
goal: |
  In `/home/learner/lab/grouping/placement`, the setup has created the same `sale` table.

  1. Write `same.txt`: the number of rows by which a plain grouped report with `region <> 'west'`
     in `HAVING` differs from the same report with that predicate in `WHERE`, computed with
     `EXCEPT`. For a plain `GROUP BY` the two agree.
  2. Write `roll_h.txt`: one line per group, `region|count`, from a report grouped by
     `ROLLUP (region)` with the predicate in `HAVING`, printing the total row's missing region as
     `(total)`, ordered by the printed value.
  3. Write `roll_w.txt`: the same report with the predicate in `WHERE` instead.
  4. Write `plans.txt`: one line, `a|b|c|d`, the number of lines in the rollup `HAVING` plan whose
     filter sits directly under the aggregate node, the number whose filter sits under the scan,
     and then the same two numbers for the rollup `WHERE` plan. A filter under the aggregate is
     indented by two spaces and one under the scan by eight.
folder: /home/learner/lab/grouping/placement
setup: |
  mkdir -p /home/learner/lab/grouping/placement
  rm -f /home/learner/lab/grouping/placement/*.txt
  psql -q -c "DROP TABLE IF EXISTS sale CASCADE" \
    -c "CREATE TABLE sale (id int PRIMARY KEY, region text, rep text, amount numeric(8,2), qty int)" \
    -c "INSERT INTO sale VALUES (1,'north','ana',100.00,2),(2,'north','bo',250.00,5),(3,'south','cy',80.00,1),(4,'south','ana',400.00,8),(5,'north','ana',120.00,3),(6,'west','di',60.00,1),(7,'south',NULL,90.00,2),(8,'east','ed',500.00,10)"
  psql -q -c "ANALYZE sale"
hints:
  - "The grand total row has no region, so a comparison against it is unknown and HAVING drops it."
  - "The WHERE version filters the rows first, so the total covers only the survivors."
  - "Run explain through grep with an anchored pattern that counts the leading spaces."
checks:
  - name: "For a plain group by the two placements agree"
    run: cat /home/learner/lab/grouping/placement/same.txt
    expect: "0"
  - name: "HAVING lost the total row"
    run: cat /home/learner/lab/grouping/placement/roll_h.txt
    expect: |
      east|1
      north|3
      south|3
  - name: "WHERE kept it, over seven rows"
    run: cat /home/learner/lab/grouping/placement/roll_w.txt
    expect: |
      (total)|7
      east|1
      north|3
      south|3
  - name: "The filter stayed on the aggregate in one and moved in the other"
    run: cat /home/learner/lab/grouping/placement/plans.txt
    expect: "1|0|0|1"
solution: |
  cd /home/learner/lab/grouping/placement
  psql -tA -c "select count(*) from ((select region, count(*) from sale group by region having region <> 'west') except (select region, count(*) from sale where region <> 'west' group by region)) x" > same.txt
  psql -tA -F '|' -c "select coalesce(region,'(total)'), count(*) from sale group by rollup (region) having region <> 'west' order by 1" > roll_h.txt
  psql -tA -F '|' -c "select coalesce(region,'(total)'), count(*) from sale where region <> 'west' group by rollup (region) order by 1" > roll_w.txt
  a=$(psql -tA -c "explain select region, count(*) from sale group by rollup (region) having region <> 'west'" | grep -c '^  Filter:')
  b=$(psql -tA -c "explain select region, count(*) from sale group by rollup (region) having region <> 'west'" | grep -c '^        Filter:')
  c=$(psql -tA -c "explain select region, count(*) from sale where region <> 'west' group by rollup (region)" | grep -c '^  Filter:')
  d=$(psql -tA -c "explain select region, count(*) from sale where region <> 'west' group by rollup (region)" | grep -c '^        Filter:')
  printf '%s|%s|%s|%s\n' "$a" "$b" "$c" "$d" > plans.txt
  cat same.txt roll_h.txt roll_w.txt plans.txt
```

```task
id: hv-duplicates-and-gates
title: "Hunting duplicates, and the gate that returns one row or none"
goal: |
  In `/home/learner/lab/grouping/dupes`, the setup has created the same `sale` table.

  1. Write `dup.txt`: one line per rep that appears more than once, `rep|count`, in rep order.
  2. Write `duppair.txt`: one line per region-and-rep pair that appears more than once,
     `region|rep|count`, in region then rep order.
  3. Write `distinct.txt`: one line per region with more than one different rep,
     `region|reps`, in region order. The rep that is missing does not count as one.
  4. Write `gate.txt`: one line, `a|b`, the number of rows returned by an aggregate over the whole
     table gated on there being more than 500 rows, and the number returned when the gate is more
     than 5 rows. Neither query has a `GROUP BY`.
folder: /home/learner/lab/grouping/dupes
setup: |
  mkdir -p /home/learner/lab/grouping/dupes
  rm -f /home/learner/lab/grouping/dupes/*.txt
  psql -q -c "DROP TABLE IF EXISTS sale CASCADE" \
    -c "CREATE TABLE sale (id int PRIMARY KEY, region text, rep text, amount numeric(8,2), qty int)" \
    -c "INSERT INTO sale VALUES (1,'north','ana',100.00,2),(2,'north','bo',250.00,5),(3,'south','cy',80.00,1),(4,'south','ana',400.00,8),(5,'north','ana',120.00,3),(6,'west','di',60.00,1),(7,'south',NULL,90.00,2),(8,'east','ed',500.00,10)"
  psql -q -c "ANALYZE sale"
hints:
  - "Group by the columns you want to be unique and keep the groups whose count exceeds one."
  - "count(DISTINCT col) skips the rows where that column has no value."
  - "A HAVING with no GROUP BY gates the single implicit group, so it returns one row or none."
checks:
  - name: "One rep appears three times"
    run: cat /home/learner/lab/grouping/dupes/dup.txt
    expect: "ana|3"
  - name: "Exactly one pair repeats"
    run: cat /home/learner/lab/grouping/dupes/duppair.txt
    expect: "north|ana|2"
  - name: "Two regions have two reps each"
    run: cat /home/learner/lab/grouping/dupes/distinct.txt
    expect: |
      north|2
      south|2
  - name: "None, then one"
    run: cat /home/learner/lab/grouping/dupes/gate.txt
    expect: "0|1"
solution: |
  cd /home/learner/lab/grouping/dupes
  psql -tA -F '|' -c "select rep, count(*) from sale group by rep having count(*) > 1 order by rep" > dup.txt
  psql -tA -F '|' -c "select region, rep, count(*) from sale group by region, rep having count(*) > 1 order by region, rep" > duppair.txt
  psql -tA -F '|' -c "select region, count(distinct rep) from sale group by region having count(distinct rep) > 1 order by region" > distinct.txt
  psql -tA -F '|' -c "select (select count(*) from (select count(*) from sale having count(*) > 500) x), (select count(*) from (select count(*) from sale having count(*) > 5) y)" > gate.txt
  cat dup.txt duppair.txt distinct.txt gate.txt
```
