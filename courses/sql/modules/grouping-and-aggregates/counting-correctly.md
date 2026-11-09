---
id: counting-correctly
title: "Counting correctly"
summary: "Three counts that are three different questions: count(*) counts rows, count(column) counts the rows where that column has a value, and count(DISTINCT column) counts the different values it holds. What an empty string does to all three, why SELECT DISTINCT returns one more row than count(DISTINCT) counts, how a left join turns count(*) into a count of the wrong thing, counting a composite and the row of nulls that still counts, counting a condition with CASE, and why PostgreSQL has to read the whole table to tell you how many rows are in it."
minutes: 20
objectives:
  - Choose between count(*), count(column) and count(DISTINCT column) for a given question
  - Predict what an empty string does to each count, and fix it with nullif
  - Explain why count(*) over an outer join counts the wrong thing
  - Count a pair of columns, and say what happens when both are null
  - Count rows matching a condition with CASE
  - Explain why count(*) scans the table, and when the estimate will do
sources:
  - title: "PostgreSQL aggregate functions"
    url: https://www.postgresql.org/docs/18/functions-aggregate.html
  - title: "PostgreSQL row constructors"
    url: https://www.postgresql.org/docs/18/sql-expressions.html#SQL-SYNTAX-ROW-CONSTRUCTORS
resources:
  - title: "PostgreSQL pg_class"
    url: https://www.postgresql.org/docs/18/catalog-pg-class.html
    kind: reference
    note: "Where reltuples lives, which is the estimate an approximate row count comes from."
  - title: "PostgreSQL comparison functions"
    url: https://www.postgresql.org/docs/18/functions-comparison.html
    kind: reference
    note: "nullif and the IS NULL rules a row constructor follows, both of which this lesson leans on."
---

Three spellings of "how many", which answer three different questions. Getting the wrong one is the single commonest way a correct-looking report is wrong.

Seven visits to three pages, with a missing visitor, two missing agents and one empty-string agent:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS visit CASCADE" -c "DROP TABLE IF EXISTS page CASCADE" \
  -c "CREATE TABLE page (id int PRIMARY KEY, path text)" \
  -c "CREATE TABLE visit (id int PRIMARY KEY, page_id int references page(id), visitor text, agent text)" \
  -c "INSERT INTO page VALUES (1,'/'),(2,'/docs'),(3,'/pricing')" \
  -c "INSERT INTO visit VALUES (1,1,'ana','cli'),(2,1,'bo',NULL),(3,2,'ana','cli'),(4,2,NULL,'web'),(5,1,'ana',''),(6,2,'bo','web'),(7,NULL,'cy','web')"
$ psql -q -c "ANALYZE page" -c "ANALYZE visit"
$ psql -c "select * from visit order by id"
 id | page_id | visitor | agent
----+---------+---------+-------
  1 |       1 | ana     | cli
  2 |       1 | bo      |
  3 |       2 | ana     | cli
  4 |       2 |         | web
  5 |       1 | ana     |
  6 |       2 | bo      | web
  7 |         | cy      | web
(7 rows)
```

Row 2's agent is null. Row 5's agent is the empty string, which prints identically and is a different thing entirely.

## The three counts

```console runnable
$ psql -c "select count(*) as rows, count(visitor) as with_name, count(distinct visitor) as names, count(agent) as with_agent, count(distinct agent) as agents from visit"
 rows | with_name | names | with_agent | agents
------+-----------+-------+------------+--------
    7 |         6 |     3 |          6 |      3
(1 row)
```

- **`count(*)`** counts rows. It takes no argument, so it has nothing to skip, and it is the only count that can never be smaller than the others.
- **`count(visitor)`** counts the rows where `visitor` has a value: six, because row 4 has none.
- **`count(distinct visitor)`** counts the *different* values: three, being `ana`, `bo` and `cy`. The three `ana` rows contribute one, and the null contributes nothing.

Put in words, the three questions are: how many visits, how many visits we know the visitor of, and how many visitors.

`count(1)` and `count('x')` are `count(*)` with extra steps — a literal is never null, so every row is counted:

```console runnable
$ psql -tA -F '|' -c "select count(*), count(1), count('x'), count(id) from visit"
7|7|7|7
```

They plan identically, so the folklore that one is faster than another is just folklore. `count(id)` matches only because `id` is a primary key and cannot be null; on any nullable column it would be a different number, which is the whole point of this lesson.

## The empty string is not nothing

```console runnable
$ psql -tA -F '|' -c "select count(*), count(agent), count(nullif(agent,'')), count(distinct agent), count(distinct nullif(agent,'')) from visit"
7|6|5|3|2
```

Six rows have an agent as far as SQL is concerned; five have an agent you would call an agent. And `count(distinct agent)` is three — `cli`, `web` and the empty string — where the honest answer is two. `nullif(agent,'')` returns null when the value is the empty string and the value otherwise, which converts one kind of emptiness into the other so the counts agree with the intent.

This is worth a habit: in a column imported from a form, a CSV or a web request, the empty string and the null both mean "nothing was entered", and only one of them is skipped by the counts. [[constraints]] is where you stop one of the two from getting in.

## SELECT DISTINCT counts one more

```console runnable
$ psql -tA -F '|' -c "select (select count(*) from visit), (select count(distinct visitor) from visit), (select count(*) from (select distinct visitor from visit) x), (select count(*) from (select distinct page_id, visitor from visit) y)"
7|3|4|6
```

Seven rows, three distinct visitors — and four rows from `SELECT DISTINCT visitor`. **`SELECT DISTINCT` keeps the null as a row; `count(DISTINCT …)` does not count it.** Both are right about their own question, and a report that says "4 visitors" when one of them is the absence of a visitor is a report that has conflated the two.

The fourth column is `SELECT DISTINCT` over a pair, which gives six distinct combinations of page and visitor.

## Counting a pair

The aggregate version needs the pair wrapped in parentheses, because otherwise it reads as two arguments:

```console runnable
$ psql -c "select count(distinct page_id, visitor) from visit"
ERROR:  function count(integer, text) does not exist
LINE 1: select count(distinct page_id, visitor) from visit
               ^
HINT:  No function matches the given name and argument types. You might need to add explicit type casts.
```

```console runnable
$ psql -tA -F '|' -c "select count(*), count((page_id, visitor)), count(distinct (page_id, visitor)) from visit"
7|7|6
```

`(page_id, visitor)` is a row constructor, and `count` of it counts every row — seven, not six, even though one row's `visitor` is null and another's `page_id` is. A row value is only null when **every** field is null, and these all have at least one.

So what happens when a row does have both fields missing? Add one:

```console runnable
$ psql -c "insert into visit values (8,NULL,NULL,'web')"
INSERT 0 1
```

```console runnable
$ psql -tA -F '|' -c "select count(*), count((page_id, visitor)), count(distinct (page_id, visitor)) from visit"
8|8|7
```

Eight rows, and `count((page_id, visitor))` is still eight. Yet SQL will tell you that row's pair is null:

```console runnable
$ psql -tA -c "select (page_id, visitor) is null from visit where id = 8"
t
```

`IS NULL` on a row constructor is defined as "every field is null", which is true here. But the row value itself is not a SQL null, so `count` counts it. The two statements are consistent and the combination is genuinely confusing — it is the one place in SQL where `IS NULL` being true does not mean an aggregate will skip the value. `count(distinct …)` went from six to seven because the all-null pair is a new distinct value.

```console runnable
$ psql -c "delete from visit where id = 8"
DELETE 1
```

If this matters to your query, count the fields you mean rather than the row: `count(page_id)` and `count(visitor)` have no such subtlety.

## Counting across a left join

```console runnable
$ psql -tA -F '|' -c "select p.path, count(*), count(v.id), count(v.visitor), count(distinct v.visitor) from page p left join visit v on v.page_id = p.id group by p.path order by p.path"
/|3|3|3|2
/docs|3|3|2|2
/pricing|1|0|0|0
```

Four counts per page, and `/pricing` is the row that explains why. No visit matched it, so the left join padded one row with nulls:

- `count(*)` says **1**, because there is one row in the group. There were no visits.
- `count(v.id)` says **0**, which is the number of visits, because the padded row has no `v.id`.
- `count(v.visitor)` says **0** too.
- `count(distinct v.visitor)` says **0**.

**After an outer join, `count(*)` counts padded rows as if they were real.** Count a column from the outer side that cannot be null in a genuine match — a primary key is the obvious choice — and the zero comes out right.

Compare `/docs`: three rows, three visits, but only two of those visits recorded a visitor, and those two visitors were different people. Four numbers, four questions, and the only way to pick is to know which one the report is asking.

## Counting a condition

`count` skips nulls, which means an expression that is null where the condition fails counts exactly the rows where it holds:

```console runnable
$ psql -tA -F '|' -c "select p.path, count(case when v.agent = 'web' then 1 end), sum(case when v.agent = 'web' then 1 else 0 end) from page p left join visit v on v.page_id = p.id group by p.path order by p.path"
/|0|0
/docs|2|2
/pricing|0|0
```

A `CASE` with no `ELSE` returns null when nothing matched, so `count` ignores those rows. The `sum` form with an explicit `else 0` gets the same answer by a different route, and differs in one respect: over an empty group, the `count` returns 0 and the `sum` returns null.

Both of these are the old way of writing it. The next lesson of this module replaces them with a clause that says what it means.

## Why counting is slow

PostgreSQL does not keep a row count anywhere, so `count(*)` reads something:

```console runnable
$ psql -tAq -c "set enable_seqscan = off" -c "explain select count(*) from visit"
Aggregate  (cost=12.26..12.27 rows=1 width=8)
  ->  Index Only Scan using visit_pkey on visit  (cost=0.13..12.24 rows=7 width=0)
```

Even with an index to scan, it reads every entry. This is a consequence of MVCC: different transactions see different numbers of rows, so a single stored counter could not be right for all of them. On a table with a hundred million rows, `SELECT count(*)` is a job, not a question.

When an approximation will do, the planner's own estimate is free:

```console runnable
$ psql -tA -c "select reltuples::bigint = (select count(*) from visit) from pg_class where relname = 'visit'"
t
```

Right after `ANALYZE` the estimate is exact. It drifts as rows are inserted and deleted, and is refreshed by `ANALYZE` and by autovacuum, so treat it as "roughly how many" — which is all a dashboard showing a row count usually needs.

`count(DISTINCT …)` has its own cost, visible in the plan:

```console runnable
$ psql -tA -c "explain select count(distinct visitor) from visit"
Aggregate  (cost=1.20..1.21 rows=1 width=8)
  ->  Sort  (cost=1.17..1.19 rows=7 width=3)
        Sort Key: visitor
        ->  Seq Scan on visit  (cost=0.00..1.07 rows=7 width=3)
```

```console runnable
$ psql -tA -c "explain select count(visitor) from visit"
Aggregate  (cost=1.09..1.10 rows=1 width=8)
  ->  Seq Scan on visit  (cost=0.00..1.07 rows=7 width=3)
```

The plain count streams; the distinct one sorts first, because deduplicating needs the equal values adjacent. On a big column that sort is the whole cost of the query, and `select count(*) from (select distinct …)` is sometimes faster because it can use a hash instead.

## Counting after a fan-out

The lesson [[joins]] ended on is the same lesson in count form:

```console runnable
$ psql -tA -F '|' -c "select count(*), count(distinct v.id), count(distinct v.visitor) from visit v join page p on p.id = v.page_id join visit w on w.page_id = p.id"
18|6|2
```

Eighteen rows from a join that multiplied the visits of each page by themselves; six actual visits; two actual visitors. **`count(*)` over a join counts join results, which is a number about the query rather than about the data.** `count(DISTINCT key)` is the safe form after any join you are not certain about, and comparing the two is the fan-out test from the join module.

```quiz
id: cc-three-questions
question: "A table of visits has 7 rows, 6 with a visitor name, 3 distinct names. Which count answers how many visitors there were?"
options:
  - text: "count(distinct visitor), which is 3"
    correct: true
  - text: "count(*), which is 7"
  - text: "count(visitor), which is 6"
  - text: "count(distinct *), which is not valid SQL"
explain: "The three questions are how many visits, how many visits whose visitor we know, and how many visitors. Only the third is about people, and the first is the one most reports accidentally use."
```

```quiz
id: cc-empty-string
question: "An agent column holds `cli`, `web`, one null and one empty string. What does count(distinct agent) return, and what fixes it?"
options:
  - text: "3, because the empty string is a value; count(distinct nullif(agent,'')) returns 2"
    correct: true
  - text: "2, because the empty string is treated as null"
  - text: "4, because both the null and the empty string are counted"
  - text: "3, and the fix is count(distinct agent) with a WHERE clause on the length"
explain: "The empty string is an ordinary value that happens to print as nothing. nullif turns it into a real null so that the counts agree with the intent, which is why it is standard treatment for anything that came from a form or a CSV."
```

```quiz
id: cc-select-distinct
question: "count(distinct visitor) is 3, but SELECT DISTINCT visitor returns 4 rows. Why?"
options:
  - text: "SELECT DISTINCT keeps the null as a row of its own; count(DISTINCT ...) does not count it"
    correct: true
  - text: "SELECT DISTINCT also counts the empty string separately"
  - text: "count(DISTINCT ...) is an estimate on larger tables"
  - text: "SELECT DISTINCT counts rows, not values"
explain: "Both answer their own question correctly. A report that says four visitors when one of them is the absence of a visitor has conflated a value with its absence."
```

```quiz
id: cc-left-join-count
question: "After `page LEFT JOIN visit`, a page with no visits gets count(*) = 1. What should the query count instead?"
options:
  - text: "A column from the visit side that cannot be null in a real match, such as its primary key"
    correct: true
  - text: "count(distinct *) over the whole joined row"
  - text: "count(*) minus the number of pages"
  - text: "Nothing; the 1 is correct because the group has one row"
explain: "count(*) counts rows in the group, and the padded row is a row. Counting the right-hand key makes the zero come out right, which is the difference between a page with no visits and a page with one."
```

```quiz
id: cc-composite
question: "`count((page_id, visitor))` returns 8 on a table of 8 rows, one of which has both columns null, and `(page_id, visitor) IS NULL` is true for that row. Are these consistent?"
options:
  - text: "Yes; IS NULL on a row means every field is null, but the row value itself is not a SQL null, so count counts it"
    correct: true
  - text: "No; it is a known bug in the row-constructor comparison"
  - text: "Yes, because count of a composite is defined as count(*)"
  - text: "No; count should have returned 7 and the IS NULL should have been false"
explain: "It is the one place where IS NULL being true does not imply an aggregate will skip the value. count(DISTINCT ...) does see the all-null pair as a distinct value. Counting the individual columns avoids the whole question."
```

```quiz
id: cc-why-slow
question: "Why does `SELECT count(*)` read the whole table instead of a stored counter?"
options:
  - text: "Under MVCC different transactions see different numbers of rows, so one stored number could not be right for all of them"
    correct: true
  - text: "Because the table has no index on the primary key"
  - text: "Because count(*) has to check each row for nulls"
  - text: "It does use a stored counter; the scan in the plan is for the aggregate node only"
explain: "An index-only scan can make the read cheaper but still reads every entry. When an approximation will do, pg_class.reltuples is free and is exact right after ANALYZE."
```

```quiz
id: cc-distinct-cost
question: "Why does count(DISTINCT visitor) add a Sort to the plan that count(visitor) does not have?"
options:
  - text: "Deduplicating requires equal values to be adjacent, which a sort arranges"
    correct: true
  - text: "DISTINCT forces the result to be ordered"
  - text: "The sort is needed to skip the nulls"
  - text: "count(DISTINCT ...) is implemented as a subquery, which always sorts"
explain: "On a wide column that sort can dominate the query. `select count(*) from (select distinct ...)` is sometimes faster, because the outer form can deduplicate with a hash instead."
```

```mistakes
- **Using `count(*)` to count things rather than rows.** After any join or outer join it counts the query's output, not the data.
- **Forgetting that the empty string is a value.** It inflates `count(column)` and `count(distinct column)`; `nullif` fixes both.
- **Reading `SELECT DISTINCT` and `count(DISTINCT …)` as the same number.** The first keeps the null row.
- **Counting a nullable column and calling it a row count.** True for a primary key, false for everything else.
- **`count(distinct a, b)`.** That is two arguments; the pair needs its own parentheses.
- **Expecting `count` of a row to skip an all-null one.** `IS NULL` says yes, `count` counts it anyway.
- **Using `sum(case … else 0 end)` over a possibly empty group.** It returns null where `count(case …)` returns zero.
- **Running `count(*)` on a huge table for a dashboard.** `reltuples` is free and good enough.
- **Assuming `count(1)` is faster than `count(*)`.** Identical plans.
```

## Practice

```task
id: cc-the-three-counts
title: "Three counts, three questions"
goal: |
  In `/home/learner/lab/grouping/counting`, the setup has created `page (id, path)` with three rows
  and `visit (id, page_id, visitor, agent)` with seven. One visit has no visitor, two have no
  agent, one has an agent that is the empty string, and one visit belongs to no page.

  1. Write `three.txt`: one line, `rows|named|visitors|agented|agents`, over the whole visit table —
     the row count, the number of rows with a visitor, the number of different visitors, the number
     of rows with an agent, and the number of different agents.
  2. Write `literals.txt`: one line, `a|b|c|d`, the counts of `*`, of the literal 1, of the literal
     `x`, and of the primary key. All four agree, and the goal is to see that they do.
  3. Write `blank.txt`: one line, `rows|agented|real|agents|real_agents`, where the third and fifth
     columns repeat the second and fourth with the empty string treated as a missing value.
  4. Write `distinct.txt`: one line, `a|b|c|d`, the row count, the number of different visitors
     counted by an aggregate, the number of rows a `SELECT DISTINCT` of that column returns, and
     the number of rows a `SELECT DISTINCT` over the page and visitor pair returns.
folder: /home/learner/lab/grouping/counting
setup: |
  mkdir -p /home/learner/lab/grouping/counting
  rm -f /home/learner/lab/grouping/counting/*.txt
  psql -q -c "DROP TABLE IF EXISTS visit CASCADE" -c "DROP TABLE IF EXISTS page CASCADE" \
    -c "CREATE TABLE page (id int PRIMARY KEY, path text)" \
    -c "CREATE TABLE visit (id int PRIMARY KEY, page_id int references page(id), visitor text, agent text)" \
    -c "INSERT INTO page VALUES (1,'/'),(2,'/docs'),(3,'/pricing')" \
    -c "INSERT INTO visit VALUES (1,1,'ana','cli'),(2,1,'bo',NULL),(3,2,'ana','cli'),(4,2,NULL,'web'),(5,1,'ana',''),(6,2,'bo','web'),(7,NULL,'cy','web')"
  psql -q -c "ANALYZE page" -c "ANALYZE visit"
hints:
  - "count(*) takes no argument, so it has nothing to skip."
  - "A literal is never null, which is why counting one counts every row."
  - "nullif returns null when its two arguments are equal, and the value otherwise."
checks:
  - name: "Seven visits, six named, three visitors"
    run: cat /home/learner/lab/grouping/counting/three.txt
    expect: "7|6|3|6|3"
  - name: "Star, literal and key agree"
    run: cat /home/learner/lab/grouping/counting/literals.txt
    expect: "7|7|7|7"
  - name: "The empty string was being counted"
    run: cat /home/learner/lab/grouping/counting/blank.txt
    expect: "7|6|5|3|2"
  - name: "SELECT DISTINCT keeps the missing one"
    run: cat /home/learner/lab/grouping/counting/distinct.txt
    expect: "7|3|4|6"
solution: |
  cd /home/learner/lab/grouping/counting
  psql -tA -F '|' -c "select count(*), count(visitor), count(distinct visitor), count(agent), count(distinct agent) from visit" > three.txt
  psql -tA -F '|' -c "select count(*), count(1), count('x'), count(id) from visit" > literals.txt
  psql -tA -F '|' -c "select count(*), count(agent), count(nullif(agent,'')), count(distinct agent), count(distinct nullif(agent,'')) from visit" > blank.txt
  psql -tA -F '|' -c "select (select count(*) from visit), (select count(distinct visitor) from visit), (select count(*) from (select distinct visitor from visit) x), (select count(*) from (select distinct page_id, visitor from visit) y)" > distinct.txt
  cat three.txt literals.txt blank.txt distinct.txt
```

```task
id: cc-across-a-join
title: "The page with no visits, and the pair that counts anyway"
goal: |
  In `/home/learner/lab/grouping/joincount`, the setup has created the same two tables.

  1. Write `perpage.txt`: one line per page, `path|rows|visits|named|visitors`, from a left join of
     the pages to the visits grouped by path — the number of rows in the group, the number of
     actual visits, the number of those that recorded a visitor, and the number of different
     visitors — in path order. One page has no visits at all.
  2. Write `pair.txt`: one line, `a|b|c`, the row count of the visit table, the count of the page
     and visitor pair taken as one value, and the count of its distinct values.
  3. Add a visit with no page and no visitor, write `bothnull.txt` as one line, `a|b|c|d`, the same
     three counts plus whether that new row's pair reports itself as null, then remove the row
     again.
  4. Write `fanout.txt`: one line, `a|b|c`, from a join of the visits to their pages and back to
     the visits — the row count, the number of distinct visit ids on the first side, and the number
     of distinct visitors on that side.
folder: /home/learner/lab/grouping/joincount
setup: |
  mkdir -p /home/learner/lab/grouping/joincount
  rm -f /home/learner/lab/grouping/joincount/*.txt
  psql -q -c "DROP TABLE IF EXISTS visit CASCADE" -c "DROP TABLE IF EXISTS page CASCADE" \
    -c "CREATE TABLE page (id int PRIMARY KEY, path text)" \
    -c "CREATE TABLE visit (id int PRIMARY KEY, page_id int references page(id), visitor text, agent text)" \
    -c "INSERT INTO page VALUES (1,'/'),(2,'/docs'),(3,'/pricing')" \
    -c "INSERT INTO visit VALUES (1,1,'ana','cli'),(2,1,'bo',NULL),(3,2,'ana','cli'),(4,2,NULL,'web'),(5,1,'ana',''),(6,2,'bo','web'),(7,NULL,'cy','web')"
  psql -q -c "ANALYZE page" -c "ANALYZE visit"
hints:
  - "The padded row of an outer join is a row, so count(*) counts it; count the visit's key instead."
  - "A pair needs its own parentheses, or count reads it as two arguments."
  - "A row value is null only when every field is null, and count still counts it."
checks:
  - name: "The page with no visits counts one row and no visits"
    run: cat /home/learner/lab/grouping/joincount/perpage.txt
    expect: |
      /|3|3|3|2
      /docs|3|3|2|2
      /pricing|1|0|0|0
  - name: "Every row has at least one of the pair"
    run: cat /home/learner/lab/grouping/joincount/pair.txt
    expect: "7|7|6"
  - name: "IS NULL says yes and count counts it anyway"
    run: cat /home/learner/lab/grouping/joincount/bothnull.txt
    expect: "8|8|7|t"
  - name: "Eighteen rows, six visits, two visitors"
    run: cat /home/learner/lab/grouping/joincount/fanout.txt
    expect: "18|6|2"
solution: |
  cd /home/learner/lab/grouping/joincount
  psql -tA -F '|' -c "select p.path, count(*), count(v.id), count(v.visitor), count(distinct v.visitor) from page p left join visit v on v.page_id = p.id group by p.path order by p.path" > perpage.txt
  psql -tA -F '|' -c "select count(*), count((page_id, visitor)), count(distinct (page_id, visitor)) from visit" > pair.txt
  psql -q -c "insert into visit values (8,NULL,NULL,'web')"
  psql -tA -F '|' -c "select count(*), count((page_id, visitor)), count(distinct (page_id, visitor)), (select (page_id, visitor) is null from visit where id = 8) from visit" > bothnull.txt
  psql -q -c "delete from visit where id = 8"
  psql -tA -F '|' -c "select count(*), count(distinct v.id), count(distinct v.visitor) from visit v join page p on p.id = v.page_id join visit w on w.page_id = p.id" > fanout.txt
  cat perpage.txt pair.txt bothnull.txt fanout.txt
```

```task
id: cc-conditions-and-cost
title: "Counting a condition, and what counting costs"
goal: |
  In `/home/learner/lab/grouping/countcost`, the setup has created the same two tables.

  1. Write `cond.txt`: one line per page, `path|by_count|by_sum`, counting the visits whose agent is
     `web` two ways — with a `CASE` that has no `ELSE` wrapped in `count`, and with a `CASE` that
     returns 1 or 0 wrapped in `sum` — in path order.
  2. Write `estimate.txt`: one line, whether the planner's stored estimate of the visit table's row
     count equals the real count. The setup has already analyzed the table.
  3. Write `sorts.txt`: one line, `a|b`, the number of lines in the plan of a distinct count of the
     visitor column that name a sort key, and the number in the plan of the plain count of that
     same column.
  4. Create an index on the page column of the visit table, then write `scan.txt`: one line, the
     number of lines in the plan of a plain row count that mention an index-only scan, with
     sequential scans turned off for that one session.
folder: /home/learner/lab/grouping/countcost
setup: |
  mkdir -p /home/learner/lab/grouping/countcost
  rm -f /home/learner/lab/grouping/countcost/*.txt
  psql -q -c "DROP TABLE IF EXISTS visit CASCADE" -c "DROP TABLE IF EXISTS page CASCADE" \
    -c "CREATE TABLE page (id int PRIMARY KEY, path text)" \
    -c "CREATE TABLE visit (id int PRIMARY KEY, page_id int references page(id), visitor text, agent text)" \
    -c "INSERT INTO page VALUES (1,'/'),(2,'/docs'),(3,'/pricing')" \
    -c "INSERT INTO visit VALUES (1,1,'ana','cli'),(2,1,'bo',NULL),(3,2,'ana','cli'),(4,2,NULL,'web'),(5,1,'ana',''),(6,2,'bo','web'),(7,NULL,'cy','web')"
  psql -q -c "ANALYZE page" -c "ANALYZE visit"
hints:
  - "A CASE with no ELSE is null where nothing matched, and count skips nulls."
  - "pg_class.reltuples holds the estimate, and it is exact right after ANALYZE."
  - "Deduplicating needs equal values adjacent, which is why one plan sorts and the other does not."
checks:
  - name: "Both ways agree per page"
    run: cat /home/learner/lab/grouping/countcost/cond.txt
    expect: |
      /|0|0
      /docs|2|2
      /pricing|0|0
  - name: "The estimate is exact after analyzing"
    run: cat /home/learner/lab/grouping/countcost/estimate.txt
    expect: "t"
  - name: "One sorts, the other does not"
    run: cat /home/learner/lab/grouping/countcost/sorts.txt
    expect: "1|0"
  - name: "Even a row count reads every entry"
    run: cat /home/learner/lab/grouping/countcost/scan.txt
    expect: "1"
solution: |
  cd /home/learner/lab/grouping/countcost
  psql -tA -F '|' -c "select p.path, count(case when v.agent = 'web' then 1 end), sum(case when v.agent = 'web' then 1 else 0 end) from page p left join visit v on v.page_id = p.id group by p.path order by p.path" > cond.txt
  psql -tA -c "select reltuples::bigint = (select count(*) from visit) from pg_class where relname = 'visit'" > estimate.txt
  a=$(psql -tA -c "explain select count(distinct visitor) from visit" | grep -c 'Sort Key')
  b=$(psql -tA -c "explain select count(visitor) from visit" | grep -c 'Sort Key')
  printf '%s|%s\n' "$a" "$b" > sorts.txt
  psql -q -c "CREATE INDEX visit_page_idx ON visit (page_id)" -c "ANALYZE visit"
  psql -tAq -c "set enable_seqscan = off" -c "explain select count(*) from visit" | grep -c 'Index Only Scan' > scan.txt
  cat cond.txt estimate.txt sorts.txt scan.txt
```
