---
id: group-by
title: "GROUP BY"
summary: "How one row per group replaces one row per row: what GROUP BY does to the shape of a result, why every selected column must be grouped or aggregated and what the error says when one is not, the exception the planner makes for a primary key, grouping by two columns and by an expression, the alias and the ordinal that both work here when they do not work in WHERE, the single group you get with no GROUP BY at all and the zero groups you get with one, and where GROUP BY sits among the clauses that run before and after it."
minutes: 20
objectives:
  - Group rows by one column and read the one row per group that comes back
  - Explain why a selected column must be grouped or aggregated, and read the error when it is not
  - Group by several columns, and by an expression
  - Use the output name and the ordinal that GROUP BY accepts
  - Distinguish no GROUP BY, GROUP BY (), and a GROUP BY whose source is empty
  - Place GROUP BY among WHERE, HAVING and ORDER BY
sources:
  - title: "PostgreSQL GROUP BY and HAVING"
    url: https://www.postgresql.org/docs/18/queries-table-expressions.html#QUERIES-GROUP
  - title: "PostgreSQL aggregate functions"
    url: https://www.postgresql.org/docs/18/functions-aggregate.html
resources:
  - title: "PostgreSQL SELECT"
    url: https://www.postgresql.org/docs/18/sql-select.html
    kind: reference
    note: "The clause-by-clause description, including the order the clauses are evaluated in."
  - title: "PostgreSQL DISTINCT"
    url: https://www.postgresql.org/docs/18/queries-select-lists.html#QUERIES-DISTINCT
    kind: reference
    note: "The other way of collapsing duplicate rows, and the one GROUP BY can always replace."
---

Everything up to here returned one row per row. An aggregate returns one row per *group*, and `GROUP BY` is how you say what a group is.

Seven sales, three regions, four reps, and two columns with a hole in them:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS sale CASCADE" \
  -c "CREATE TABLE sale (id int PRIMARY KEY, region text, rep text, amount numeric(8,2), qty int)" \
  -c "INSERT INTO sale VALUES (1,'north','ana',100.00,2),(2,'north','bo',250.00,5),(3,'south','cy',80.00,1),(4,'south','ana',400.00,8),(5,'north','ana',120.00,3),(6,NULL,'di',60.00,1),(7,'south',NULL,90.00,2)"
$ psql -q -c "ANALYZE sale"
$ psql -c "select * from sale order by id"
 id | region | rep | amount | qty
----+--------+-----+--------+-----
  1 | north  | ana | 100.00 |   2
  2 | north  | bo  | 250.00 |   5
  3 | south  | cy  |  80.00 |   1
  4 | south  | ana | 400.00 |   8
  5 | north  | ana | 120.00 |   3
  6 |        | di  |  60.00 |   1
  7 | south  |     |  90.00 |   2
(7 rows)
```

Row 6 has no region and row 7 has no rep. Both matter later.

## One group, with no GROUP BY at all

An aggregate on its own treats the whole result as a single group:

```console runnable
$ psql -c "select count(*), sum(amount), round(avg(amount),2) from sale"
 count |   sum   | round
-------+---------+--------
     7 | 1100.00 | 157.14
(1 row)
```

One row out of seven, and it would still be one row out of seven million. This is the shape to keep in mind: **an aggregate query returns one row per group, and with no `GROUP BY` there is exactly one group.**

PostgreSQL will let you say so explicitly, which is occasionally useful when a query is being generated:

```console runnable
$ psql -c "select count(*), sum(amount) from sale group by ()"
 count |   sum
-------+---------
     7 | 1100.00
(1 row)
```

`GROUP BY ()` is the empty grouping set, and it means the same as leaving the clause out.

## One group per value

```console runnable
$ psql -c "select region, count(*), sum(amount) from sale group by region order by region"
 region | count |  sum
--------+-------+--------
 north  |     3 | 470.00
 south  |     3 | 570.00
        |     1 |  60.00
(3 rows)
```

Three groups, because the column holds three distinct values: `north`, `south` and nothing at all. **The missing value is a group.** It is not skipped and it is not merged into anything; `GROUP BY` puts every row with no region into one group, exactly as it puts every row with `north` into one group. That is `GROUP BY` using the same "not distinct from" comparison that `DISTINCT` uses, rather than the ordinary equality that would have made every null its own group or no group at all.

It prints as a blank, which in a report is a problem of its own. Fill it in:

```console runnable
$ psql -c "select coalesce(region,'(none)') as region, count(*) from sale group by region order by region nulls last"
 region | count
--------+-------
 (none) |     1
 north  |     3
 south  |     3
(3 rows)
```

Two things happened there worth noticing. `GROUP BY region` still groups by the *table's* column, not by the `coalesce` — inside `GROUP BY`, a name that exists in the table always means the table's column. And `ORDER BY region NULLS LAST` did nothing, because by the time `ORDER BY` runs, the output column called `region` is the `coalesce`, which is never null. `(none)` sorts before `north` because `(` sorts before a letter, and the `NULLS LAST` is dead text.

## Every selected column must be grouped or aggregated

```console runnable
$ psql -c "select region, rep, count(*) from sale group by region"
ERROR:  column "sale.rep" must appear in the GROUP BY clause or be used in an aggregate function
LINE 1: select region, rep, count(*) from sale group by region
                       ^
```

The error says exactly what the rule is, and it is worth reading literally rather than as a complaint. The `north` group holds three rows with two different reps. There is no single value of `rep` for that group, so there is nothing the server could put in the column. Your two honest options are the two the message names: put `rep` in `GROUP BY`, which makes the groups finer, or wrap it in an aggregate such as `min(rep)` or `string_agg(rep, ',')`, which collapses the several values into one.

MySQL, with its default settings since 8.0, raises the same kind of error. Older MySQL, and SQLite to this day, instead pick an arbitrary row's value and say nothing, which is the behaviour that makes people believe the column means something.

## Finer groups

```console runnable
$ psql -c "select region, rep, count(*), sum(amount) from sale group by region, rep order by region, rep"
 region | rep | count |  sum
--------+-----+-------+--------
 north  | ana |     2 | 220.00
 north  | bo  |     1 | 250.00
 south  | ana |     1 | 400.00
 south  | cy  |     1 |  80.00
 south  |     |     1 |  90.00
        | di  |     1 |  60.00
(6 rows)
```

Six groups now, one per distinct pair. `ana` appears twice because she sold in two regions, and each of her two groups has its own total. **Adding a column to `GROUP BY` can only make the groups smaller and more numerous**, never fewer — up to the limit of one group per row.

## Grouping by an expression

Anything you can compute, you can group by:

```console runnable
$ psql -c "select qty > 2 as big, count(*), sum(amount) from sale group by qty > 2 order by 1"
 big | count |  sum
-----+-------+--------
 f   |     4 | 330.00
 t   |     3 | 770.00
(2 rows)
```

Two groups, because the expression has two values here. Had any row's `qty` been null, the comparison would have been unknown and there would have been a third group printing as a blank.

Repeating the expression in two places is tedious, and here — unlike in `WHERE` — the output name works:

```console runnable
$ psql -c "select qty > 2 as big, count(*) from sale group by big order by 1"
 big | count
-----+-------
 f   |     4
 t   |     3
(2 rows)
```

So does the ordinal:

```console runnable
$ psql -c "select region, count(*) from sale group by 1 order by 1"
 region | count
--------+-------
 north  |     3
 south  |     3
        |     1
(3 rows)
```

This is a PostgreSQL extension and not standard SQL, and the resolution order has a trap in it: if a name is both a column of the table and an output alias, `GROUP BY` takes the table's column. That is why the `coalesce` above did not become the grouping key. The ordinal has no such ambiguity, and is the form to reach for when the grouping expression is long. Neither works in `WHERE`, which runs before the select list exists.

## The exception for a primary key

The rule about grouping or aggregating every column has one principled hole:

```console runnable
$ psql -c "select id, region, rep, count(*) from sale group by id order by id"
 id | region | rep | count
----+--------+-----+-------
  1 | north  | ana |     1
  2 | north  | bo  |     1
  3 | south  | cy  |     1
  4 | south  | ana |     1
  5 | north  | ana |     1
  6 |        | di  |     1
  7 | south  |     |     1
(7 rows)
```

`region` and `rep` are neither grouped nor aggregated, and the query is accepted. Grouping by the primary key means each group holds exactly one row of `sale`, so every other column of that table does have a single value per group — the server knows this from the key declaration and allows it. This is the only such case: a `UNIQUE` constraint on a nullable column is not enough, and the dependency does not reach through a join to another table.

Remove the key from the grouping and the exception goes with it:

```console runnable
$ psql -c "select id, count(*) from sale group by region"
ERROR:  column "sale.id" must appear in the GROUP BY clause or be used in an aggregate function
LINE 1: select id, count(*) from sale group by region
               ^
```

In practice this exception is what makes `select p.*, count(c.id) from parent p left join child c on … group by p.id` legal, which is a common and useful shape — see [[joins]] for the join half of it.

## Grouping by what you do not select

Nothing requires the grouping column to appear in the output:

```console runnable
$ psql -c "select count(*), sum(amount) from sale group by region order by 2"
 count |  sum
-------+--------
     1 |  60.00
     3 | 470.00
     3 | 570.00
(3 rows)
```

Three rows of numbers with nothing to say which region each belongs to. The query is legal, the output is useless, and this is a mistake worth recognising when a report comes back with the right count of rows and no way to read them.

## GROUP BY against DISTINCT

A `GROUP BY` with no aggregate is a duplicate remover:

```console runnable
$ psql -tA -c "select region from sale group by region order by region nulls last"
north
south

$ psql -tA -c "select distinct region from sale order by region nulls last"
north
south

```

The blank third line in each is the null group, and the two outputs are identical — they are two spellings of the same operation, and the planner produces much the same plan for both. Prefer `DISTINCT` when you want distinct rows and `GROUP BY` when you want groups to aggregate; writing `SELECT DISTINCT` over an aggregate query is usually a sign that the grouping is wrong, as [[joins]] showed for a fanned-out report.

Four ways of counting the same column, which are four different questions:

```console runnable
$ psql -tA -F '|' -c "select (select count(*) from (select region from sale group by region) a), (select count(distinct region) from sale), (select count(region) from sale), (select count(*) from sale)"
3|2|6|7
```

Three groups, two distinct non-null values, six rows with a region, seven rows. The first two differ only in the null, which the next lesson of this module takes apart properly.

## Where GROUP BY sits

`WHERE` runs first, on rows, before any group exists:

```console runnable
$ psql -c "select coalesce(region,'(none)'), count(*), sum(amount) from sale where amount > 90 group by region order by 1"
 coalesce | count |  sum
----------+-------+--------
 north    |     3 | 470.00
 south    |     1 | 400.00
(2 rows)
```

Four rows survived the `WHERE`, and the null-region row was one of the casualties, so that group has vanished rather than gone to zero. **`WHERE` removes rows; it cannot remove or empty a group, because the groups do not exist yet.** Filtering groups is `HAVING`, two lessons from here.

Which is why an aggregate in `WHERE` is rejected outright:

```console runnable
$ psql -c "select region, count(*) from sale where count(*) > 1 group by region"
ERROR:  aggregate functions are not allowed in WHERE
LINE 1: select region, count(*) from sale where count(*) > 1 group b...
                                                ^
```

And why an aggregate inside another aggregate is too — there is only one level of grouping per query, and summing the counts of groups means grouping twice, which takes a subquery:

```console runnable
$ psql -c "select sum(count(*)) from sale group by region"
ERROR:  aggregate function calls cannot be nested
LINE 1: select sum(count(*)) from sale group by region
                   ^
```

The useful order to remember, which is also roughly the order the server evaluates in: `FROM` and its joins, then `WHERE`, then `GROUP BY`, then the aggregates, then `HAVING`, then the select list's non-aggregate expressions, then `DISTINCT`, then `ORDER BY`, then `LIMIT`. An output alias is available from `ORDER BY` onwards, plus the `GROUP BY` extension above; `WHERE` sits before all of it.

## One group, or none

The two emptiness cases are easy to confuse:

```console runnable
$ psql -tA -F '|' -c "select (select count(*) from (select count(*), sum(amount) from sale where region = 'west') a), (select count(*) from (select region, count(*) from sale where region = 'west' group by region) b)"
1|0
```

No region is `west`, so no rows reach either aggregate. The query without `GROUP BY` still returns **one row** — its single group exists whether or not anything fell into it — holding `0` for the count and null for the sum. The query with `GROUP BY` returns **no rows at all**, because there are no values to form a group from.

This is behind a whole class of reports that come back empty when they should show a zero. The fix is an outer join from a table that does have the rows you want to see, with `coalesce` over the aggregate, which is the shape the fan-out lesson in [[joins]] ends on.

## What it looks like in a plan

```console runnable
$ psql -tA -c "explain select region, count(*) from sale group by region"
HashAggregate  (cost=1.11..1.13 rows=2 width=14)
  Group Key: region
  ->  Seq Scan on sale  (cost=0.00..1.07 rows=7 width=6)
```

`HashAggregate` builds one hash entry per group and is the usual choice; `GroupAggregate` appears instead when the input is already sorted by the grouping key, which an index can arrange. The `Group Key` line is worth checking when a report is wrong — it says what the server thinks the groups are.

Without `GROUP BY` the node is a plain `Aggregate`, since there is nothing to key on:

```console runnable
$ psql -tA -c "explain select count(*) from sale"
Aggregate  (cost=1.09..1.10 rows=1 width=8)
  ->  Seq Scan on sale  (cost=0.00..1.07 rows=7 width=0)
```

Per-row ranking and running totals need neither node, because they do not collapse rows at all — that is [[window-functions]], and the distinction between collapsing and not collapsing is the one thing to carry into it.

```quiz
id: gb-shape
question: "What does GROUP BY change about the shape of a result?"
options:
  - text: "It returns one row per group instead of one row per row"
    correct: true
  - text: "It sorts the result by the grouping columns"
  - text: "It removes rows that do not satisfy the grouping condition"
  - text: "It adds a column holding the group number to each row"
explain: "The collapse is the whole operation. Any ordering you see is incidental to the plan and is not promised, which is why a grouped report still needs ORDER BY."
```

```quiz
id: gb-null-group
question: "A column holds `north`, `south` and, in one row, nothing. How many groups does GROUP BY on that column produce?"
options:
  - text: "Three; every row with no value goes into one group of its own"
    correct: true
  - text: "Two; rows with no value are skipped"
  - text: "Two; the missing value joins whichever group is largest"
  - text: "Four; each missing value forms its own group, as with equality"
explain: "GROUP BY compares with the same not-distinct-from rule DISTINCT uses, so all the nulls land together. It prints as a blank, which is why a report usually wants coalesce around the output copy of the column."
```

```quiz
id: gb-must-appear
question: "Why must a selected column be either grouped or aggregated?"
options:
  - text: "A group may hold several different values for it, so there is no single value to print"
    correct: true
  - text: "Because the server cannot read a column it is not grouping by"
  - text: "Because the standard forbids mixing columns and aggregates in one select list"
  - text: "Because the column might be null in some of the rows"
explain: "The error names both fixes: group by it, making the groups finer, or aggregate it, collapsing the several values into one. SQLite and pre-8.0 MySQL instead pick an arbitrary row's value silently."
```

```quiz
id: gb-pk-exception
question: "Why is `SELECT id, region, count(*) FROM sale GROUP BY id` accepted when region is neither grouped nor aggregated?"
options:
  - text: "id is the primary key, so each group holds one row and every other column of that table has a single value per group"
    correct: true
  - text: "The first column of the select list is exempt from the rule"
  - text: "count(*) covers every column not otherwise mentioned"
  - text: "region is exempt because it may be null"
explain: "The server reads the functional dependency from the key declaration. A UNIQUE constraint on a nullable column does not qualify, and the dependency does not reach across a join, so only this one case is allowed."
```

```quiz
id: gb-alias-in-group-by
question: "`SELECT qty > 2 AS big, count(*) FROM sale GROUP BY big` works, but the same alias in WHERE does not. Why?"
options:
  - text: "GROUP BY accepting an output name is a PostgreSQL extension; WHERE runs before the select list exists, so no alias is available there"
    correct: true
  - text: "WHERE accepts aliases only for plain columns, not expressions"
  - text: "The alias needs double quotes to be visible in WHERE"
  - text: "GROUP BY rewrites the alias into the expression, and WHERE cannot be rewritten"
explain: "The extension also accepts an ordinal. Beware the resolution order: a name that is both a table column and an output alias resolves to the table column in GROUP BY, which is how a coalesce alias fails to become the grouping key."
```

```quiz
id: gb-empty-source
question: "No row matches the WHERE. What do the grouped and the ungrouped aggregate queries return?"
options:
  - text: "The ungrouped one returns one row holding 0 and null; the grouped one returns no rows at all"
    correct: true
  - text: "Both return one row holding 0 and null"
  - text: "Both return no rows"
  - text: "The ungrouped one returns no rows; the grouped one returns one row of nulls"
explain: "The single implicit group exists whether or not anything falls into it; a GROUP BY has no values to form a group from. This is why a report that should show a zero comes back empty, and why the fix is an outer join from the table whose rows you want to see."
```

```quiz
id: gb-where-vs-having
question: "Why is an aggregate rejected in WHERE?"
options:
  - text: "WHERE runs on rows before any group exists, so there is nothing for the aggregate to be computed over"
    correct: true
  - text: "Aggregates may appear only in the select list"
  - text: "WHERE would have to evaluate the aggregate once per row, which is too slow"
  - text: "It is allowed, but only when GROUP BY is also present"
explain: "Filtering groups is HAVING, which runs after the grouping. The same ordering is why a nested aggregate is rejected too: one query has one level of grouping, and a second level needs a subquery."
```

```mistakes
- **Reading an ungrouped column as if it meant something.** PostgreSQL refuses; SQLite and old MySQL hand you an arbitrary row's value.
- **Forgetting that the missing value is a group.** It prints as a blank and is easy to mistake for a formatting fault.
- **Grouping by the table's column while displaying a `coalesce` of it.** Correct, and the reason an `ORDER BY` on the alias cannot use `NULLS LAST`.
- **Expecting `WHERE` to filter groups.** It removes rows, which can make a group vanish rather than go to zero.
- **Expecting a grouped query to return a zero row for an empty group.** It returns nothing; the zero comes from an outer join plus `coalesce`.
- **Leaving the grouping column out of the select list.** Legal, and the numbers come back with nothing to label them.
- **Nesting one aggregate inside another.** One level of grouping per query; the second level is a subquery.
- **Assuming a grouped result is sorted.** `HashAggregate` returns groups in hash order; add `ORDER BY`.
- **Relying on the ordinal or the alias in `GROUP BY` as if it were portable.** Both are extensions, and the alias loses to a same-named table column.
```

## Practice

```task
id: gb-one-row-per-group
title: "One row per group, and the column that cannot be printed"
goal: |
  In `/home/learner/lab/grouping/groups`, the setup has created `sale (id, region, rep, amount, qty)`
  with seven rows, of which one has no region and one has no rep.

  1. Write `regions.txt`: one line per region, `region|count|sum`, where the region with no value
     prints as `(none)`, ordered by the printed region.
  2. Write `pairs.txt`: one line per region-and-rep pair, `region|rep|count|sum`, with `(none)` for
     either missing value, ordered by the two printed columns.
  3. Try to select `rep` alongside a count while grouping only by `region`, and capture the server's
     complaint into `err.txt`.
  4. Write `big.txt`: one line per group, `big|count|sum`, grouping the rows by whether `qty` is
     greater than 2, ordered by that value.
folder: /home/learner/lab/grouping/groups
setup: |
  mkdir -p /home/learner/lab/grouping/groups
  rm -f /home/learner/lab/grouping/groups/*.txt
  psql -q -c "DROP TABLE IF EXISTS sale CASCADE" \
    -c "CREATE TABLE sale (id int PRIMARY KEY, region text, rep text, amount numeric(8,2), qty int)" \
    -c "INSERT INTO sale VALUES (1,'north','ana',100.00,2),(2,'north','bo',250.00,5),(3,'south','cy',80.00,1),(4,'south','ana',400.00,8),(5,'north','ana',120.00,3),(6,NULL,'di',60.00,1),(7,'south',NULL,90.00,2)"
  psql -q -c "ANALYZE sale"
hints:
  - "GROUP BY the table's column, and coalesce only the copy you print."
  - "The complaint goes to the error stream, so redirect it before writing the file."
  - "An expression is a perfectly good grouping key, and the boolean prints as one letter."
checks:
  - name: "Three groups, one of them the missing region"
    run: cat /home/learner/lab/grouping/groups/regions.txt
    expect: |
      (none)|1|60.00
      north|3|470.00
      south|3|570.00
  - name: "Six pairs, and one rep in two regions"
    run: cat /home/learner/lab/grouping/groups/pairs.txt
    expect: |
      (none)|di|1|60.00
      north|ana|2|220.00
      north|bo|1|250.00
      south|(none)|1|90.00
      south|ana|1|400.00
      south|cy|1|80.00
  - name: "The complaint names the rule"
    run: cd /home/learner/lab/grouping/groups && test -s err.txt && grep -c 'must appear in the GROUP BY clause' err.txt
    expect: "1"
  - name: "And it names the column"
    run: cd /home/learner/lab/grouping/groups && grep -c 'sale.rep' err.txt
    expect: "1"
solution: |
  cd /home/learner/lab/grouping/groups
  psql -tA -F '|' -c "select coalesce(region,'(none)'), count(*), sum(amount) from sale group by region order by 1" > regions.txt
  psql -tA -F '|' -c "select coalesce(region,'(none)'), coalesce(rep,'(none)'), count(*), sum(amount) from sale group by region, rep order by 1, 2" > pairs.txt
  psql -c "select region, rep, count(*) from sale group by region" > err.txt 2>&1
  psql -tA -F '|' -c "select qty > 2, count(*), sum(amount) from sale group by qty > 2 order by 1" > big.txt
  cat regions.txt pairs.txt err.txt big.txt
```

```task
id: gb-which-columns
title: "The key that buys an exception, and the duplicate remover"
goal: |
  In `/home/learner/lab/grouping/columns`, the setup has created the same `sale` table.

  1. Write `pk.txt`: one line per row, `id|region|rep|count`, from a query that groups by the
     primary key alone and still selects the other two columns, with `-` for either missing value,
     ordered by id.
  2. Write `names.txt`: the distinct regions, one per line, produced by a `GROUP BY` with no
     aggregate, with `(none)` for the missing one, ordered by the printed value.
  3. Write `same.txt`: the number of rows by which that `GROUP BY` list differs from the same list
     written with `DISTINCT`, computed with `EXCEPT`.
  4. Write `counts.txt`: one line, `a|b|c|d`, the number of groups a `GROUP BY region` produces,
     the number of distinct non-null regions, the number of rows that have a region, and the
     number of rows in the table.
folder: /home/learner/lab/grouping/columns
setup: |
  mkdir -p /home/learner/lab/grouping/columns
  rm -f /home/learner/lab/grouping/columns/*.txt
  psql -q -c "DROP TABLE IF EXISTS sale CASCADE" \
    -c "CREATE TABLE sale (id int PRIMARY KEY, region text, rep text, amount numeric(8,2), qty int)" \
    -c "INSERT INTO sale VALUES (1,'north','ana',100.00,2),(2,'north','bo',250.00,5),(3,'south','cy',80.00,1),(4,'south','ana',400.00,8),(5,'north','ana',120.00,3),(6,NULL,'di',60.00,1),(7,'south',NULL,90.00,2)"
  psql -q -c "ANALYZE sale"
hints:
  - "Grouping by the primary key means one row per group, which is why the other columns are allowed."
  - "`select count(*) from (q1 except q2) x` is zero when the two lists agree."
  - "Four counts, four different questions: groups, distinct values, non-null rows, all rows."
checks:
  - name: "Every column, because the key was the group"
    run: cat /home/learner/lab/grouping/columns/pk.txt
    expect: |
      1|north|ana|1
      2|north|bo|1
      3|south|cy|1
      4|south|ana|1
      5|north|ana|1
      6|-|di|1
      7|south|-|1
  - name: "Three values, including the missing one"
    run: cat /home/learner/lab/grouping/columns/names.txt
    expect: |
      (none)
      north
      south
  - name: "GROUP BY and DISTINCT agree exactly"
    run: cat /home/learner/lab/grouping/columns/same.txt
    expect: "0"
  - name: "Four counts of the same column"
    run: cat /home/learner/lab/grouping/columns/counts.txt
    expect: "3|2|6|7"
solution: |
  cd /home/learner/lab/grouping/columns
  psql -tA -F '|' -c "select id, coalesce(region,'-'), coalesce(rep,'-'), count(*) from sale group by id order by id" > pk.txt
  psql -tA -c "select coalesce(region,'(none)') from sale group by region order by 1" > names.txt
  psql -tA -c "select count(*) from ((select region from sale group by region) except (select distinct region from sale)) x" > same.txt
  psql -tA -F '|' -c "select (select count(*) from (select region from sale group by region) a), (select count(distinct region) from sale), (select count(region) from sale), (select count(*) from sale)" > counts.txt
  cat pk.txt names.txt same.txt counts.txt
```

```task
id: gb-clause-order
title: "What runs before the groups exist"
goal: |
  In `/home/learner/lab/grouping/order`, the setup has created the same `sale` table.

  1. Write `filtered.txt`: one line per region, `region|count|sum`, over only the rows whose amount
     is greater than 90, with `(none)` for a missing region, ordered by the printed region. One
     group disappears entirely rather than going to zero.
  2. Write `empty.txt`: one line, `a|b`, the number of rows returned by an aggregate over the rows
     whose region is `west` with no `GROUP BY`, and the number returned by the same aggregate with
     `GROUP BY region`.
  3. Write `errs.txt`: two lines, the sentence the server gives when an aggregate is put in `WHERE`,
     and the one it gives when an aggregate is nested inside another. Each line should hold the
     sentence alone, with nothing before or after it.
  4. Write `plans.txt`: one line, `a|b`, the number of lines in the plan of the grouped query that
     begin with the hash aggregate node's name, and the number in the plan of the ungrouped query
     that begin with the plain aggregate node's name.
folder: /home/learner/lab/grouping/order
setup: |
  mkdir -p /home/learner/lab/grouping/order
  rm -f /home/learner/lab/grouping/order/*.txt
  psql -q -c "DROP TABLE IF EXISTS sale CASCADE" \
    -c "CREATE TABLE sale (id int PRIMARY KEY, region text, rep text, amount numeric(8,2), qty int)" \
    -c "INSERT INTO sale VALUES (1,'north','ana',100.00,2),(2,'north','bo',250.00,5),(3,'south','cy',80.00,1),(4,'south','ana',400.00,8),(5,'north','ana',120.00,3),(6,NULL,'di',60.00,1),(7,'south',NULL,90.00,2)"
  psql -q -c "ANALYZE sale"
hints:
  - "WHERE removes rows, so a group whose only row is filtered out does not appear at all."
  - "`grep -o` prints just the part of the line that matched, which is how a sentence lands alone in a file."
  - "With `-tA` the plan's top node starts at the beginning of its line."
checks:
  - name: "One group gone, not zeroed"
    run: cat /home/learner/lab/grouping/order/filtered.txt
    expect: |
      north|3|470.00
      south|1|400.00
  - name: "One row with no GROUP BY, none with it"
    run: cat /home/learner/lab/grouping/order/empty.txt
    expect: "1|0"
  - name: "Both refusals, in order"
    run: cat /home/learner/lab/grouping/order/errs.txt
    expect: |
      aggregate functions are not allowed in WHERE
      aggregate function calls cannot be nested
  - name: "One node each"
    run: cat /home/learner/lab/grouping/order/plans.txt
    expect: "1|1"
solution: |
  cd /home/learner/lab/grouping/order
  psql -tA -F '|' -c "select coalesce(region,'(none)'), count(*), sum(amount) from sale where amount > 90 group by region order by 1" > filtered.txt
  psql -tA -F '|' -c "select (select count(*) from (select count(*), sum(amount) from sale where region = 'west') a), (select count(*) from (select region, count(*) from sale where region = 'west' group by region) b)" > empty.txt
  psql -c "select region, count(*) from sale where count(*) > 1 group by region" 2>&1 | grep -o 'aggregate functions are not allowed in WHERE' > errs.txt
  psql -c "select sum(count(*)) from sale group by region" 2>&1 | grep -o 'aggregate function calls cannot be nested' >> errs.txt
  a=$(psql -tA -c "explain select region, count(*) from sale group by region" | grep -c '^HashAggregate')
  b=$(psql -tA -c "explain select count(*) from sale" | grep -c '^Aggregate')
  printf '%s|%s\n' "$a" "$b" > plans.txt
  cat filtered.txt empty.txt errs.txt plans.txt
```
