---
id: self-joins
title: "Self joins"
summary: "One table, two aliases: the join that walks a hierarchy one level at a time, the left join that keeps the person at the top, the chain that reaches a grandparent, the anti-join that finds the leaves, the neighbour comparison that quietly skips a gap and the window function that does not, and the three conditions for pairing rows within a group — one of which returns each pair twice and one of which pairs every row with itself."
minutes: 22
objectives:
  - Join a table to itself with two aliases and explain why the aliases are required
  - Walk a parent link one and two levels, keeping the root with a left join
  - Find the rows at the top and the bottom of a hierarchy
  - Compare a row with its neighbour, and see what a gap does to the result
  - Pair rows within a group once rather than twice
  - Say when a self join should be a window function or a recursive query instead
sources:
  - title: "PostgreSQL joined tables"
    url: https://www.postgresql.org/docs/18/queries-table-expressions.html#QUERIES-JOIN
  - title: "PostgreSQL WITH queries, recursive"
    url: https://www.postgresql.org/docs/18/queries-with.html#QUERIES-WITH-RECURSIVE
resources:
  - title: "PostgreSQL window functions tutorial"
    url: https://www.postgresql.org/docs/18/tutorial-window.html
    kind: guide
    note: "lag and lead, which replace the neighbour self join and handle the gaps it skips."
  - title: "SQL Antipatterns, naive trees"
    url: https://pragprog.com/titles/bksap1/sql-antipatterns/
    kind: book
    note: "The chapter on parent-link tables and what they cost once the hierarchy is deeper than two levels."
---

A self join is a join whose two sides are the same table. There is no special syntax: you write the table twice, give each occurrence a different alias, and from then on they behave like two unrelated tables that happen to hold identical rows.

Two tables for the lesson. A staff list with a parent link:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS staff CASCADE" \
  -c "CREATE TABLE staff (id int primary key, name text, manager_id int references staff(id), team text)" \
  -c "INSERT INTO staff VALUES (1,'ana',NULL,'ops'),(2,'bo',1,'ops'),(3,'cy',1,'labs'),(4,'dee',2,'ops'),(5,'eli',2,'labs'),(6,'fay',3,'labs')"
$ psql -q -c "ANALYZE staff"
$ psql -c "select * from staff order by id"
 id | name | manager_id | team
----+------+------------+------
  1 | ana  |            | ops
  2 | bo   |          1 | ops
  3 | cy   |          1 | labs
  4 | dee  |          2 | ops
  5 | eli  |          2 | labs
  6 | fay  |          3 | labs
(6 rows)
```

And a series of daily readings with a missing day in it:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS readings CASCADE" \
  -c "CREATE TABLE readings (day date, value int)" \
  -c "INSERT INTO readings VALUES ('2024-03-01',10),('2024-03-02',14),('2024-03-03',9),('2024-03-04',9),('2024-03-06',20)"
$ psql -q -c "ANALYZE readings"
$ psql -c "select * from readings order by day"
    day     | value
------------+-------
 2024-03-01 |    10
 2024-03-02 |    14
 2024-03-03 |     9
 2024-03-04 |     9
 2024-03-06 |    20
(5 rows)
```

The aliases are not optional:

```console runnable
$ psql -c "select name from staff join staff on true limit 1"
ERROR:  table name "staff" specified more than once
```

## Walking a parent link

```console runnable
$ psql -c "select e.name, m.name as manager from staff e join staff m on e.manager_id = m.id order by e.name"
 name | manager
------+---------
 bo   | ana
 cy   | ana
 dee  | bo
 eli  | bo
 fay  | cy
(5 rows)
```

Five rows for six people: Ana has no manager, so her `manager_id` is null, and an inner join drops her. That is the outer-join lesson's rule arriving in a table joined to itself — and the fix is the same:

```console runnable
$ psql -c "select e.name, coalesce(m.name,'(none)') as manager from staff e left join staff m on e.manager_id = m.id order by e.name"
 name | manager
------+---------
 ana  | (none)
 bo   | ana
 cy   | ana
 dee  | bo
 eli  | bo
 fay  | cy
(6 rows)
```

Reading the aliases as roles rather than as table names is what makes these queries legible: `e` is the employee, `m` is the manager, and the condition `e.manager_id = m.id` says so out loud. Aliases called `s1` and `s2` work equally well and tell the next reader nothing.

A second copy reaches a second level:

```console runnable
$ psql -c "select e.name, m.name as manager, g.name as grand from staff e join staff m on e.manager_id = m.id join staff g on m.manager_id = g.id order by e.name"
 name | manager | grand
------+---------+-------
 dee  | bo      | ana
 eli  | bo      | ana
 fay  | cy      | ana
(3 rows)
```

Three rows, because only three people have a manager who has a manager. Each extra level is another join and another way to lose rows, which is the honest limit of this technique: **a self join walks a fixed number of levels, decided when you write the query.** For an unknown depth you need a recursive query:

```console runnable
$ psql -c "with recursive chain as (select id, name, manager_id, 1 as depth from staff where manager_id is null union all select s.id, s.name, s.manager_id, c.depth + 1 from staff s join chain c on s.manager_id = c.id) select name, depth from chain order by depth, name"
 name | depth
------+-------
 ana  |     1
 bo   |     2
 cy   |     2
 dee  |     3
 eli  |     3
 fay  |     3
(6 rows)
```

Six rows and the depth of each, from a query that does not know how deep the tree is. [[subqueries-ctes-and-sets]] is where `WITH RECURSIVE` belongs; it is here only so you know when to stop stacking joins.

## The top and the bottom

The root of the tree is a null link, and the leaves are an anti-join — the pattern from the outer-joins lesson, with both sides being the same table:

```console runnable
$ psql -c "select s.name from staff s left join staff c on c.manager_id = s.id where c.id is null order by s.name"
 name
------
 dee
 eli
 fay
(3 rows)
```

Three people manage nobody. The condition reads "join each person to anyone who reports to them, then keep the ones where nobody did".

```console runnable
$ psql -tA -F '|' -c "select (select count(*) from staff where manager_id is null), (select count(*) from staff s left join staff c on c.manager_id = s.id where c.id is null)"
1|3
```

One root, three leaves, and two people in between.

## A row and its neighbour

The other main use of a self join is comparing a row with the one before or after it. Join the readings to themselves, offset by a day:

```console runnable
$ psql -c "select a.day, a.value, b.value as next, b.value - a.value as delta from readings a join readings b on b.day = a.day + 1 order by a.day"
    day     | value | next | delta
------------+-------+------+-------
 2024-03-01 |    10 |   14 |     4
 2024-03-02 |    14 |    9 |    -5
 2024-03-03 |     9 |    9 |     0
(3 rows)
```

Three rows from five readings, and the missing two are the point. The reading for 4 March has no row for 5 March to match, and the reading for 6 March is nobody's next day. The condition `b.day = a.day + 1` means *the calendar day after*, which is not the same as *the next reading*, and the data has a gap.

A window function asks the other question:

```console runnable
$ psql -c "select day, value, value - lag(value) over (order by day) as delta from readings order by day"
    day     | value | delta
------------+-------+-------
 2024-03-01 |    10 |
 2024-03-02 |    14 |     4
 2024-03-03 |     9 |    -5
 2024-03-04 |     9 |     0
 2024-03-06 |    20 |    11
(5 rows)
```

Five rows, one per reading, with a null delta for the first and a delta of 11 across the gap. `lag` means *the previous row in this ordering*, whatever its date.

Neither is more correct; they answer different questions, and the bug is picking one while meaning the other. If you need "the previous reading" from a self join, say so:

```console runnable
$ psql -tA -F '|' -c "select a.day, a.value - b.value from readings a join readings b on b.day = (select max(r.day) from readings r where r.day < a.day) order by a.day"
2024-03-02|4
2024-03-03|-5
2024-03-04|0
2024-03-06|11
```

Four rows and the same deltas as `lag`, at the cost of a correlated subquery per row. That cost is the general argument: a neighbour comparison written as a self join does work proportional to the table twice over, where a window function sorts once. When both express the question, prefer the window function — [[window-functions]] is the module for it.

## Pairing rows within a group

The third use is finding pairs: two people on the same team, two bookings that overlap, two rows with the same value that should have been unique.

```console runnable
$ psql -c "select a.name, b.name from staff a join staff b on a.team = b.team and a.id < b.id order by a.name, b.name"
 name | name
------+------
 ana  | bo
 ana  | dee
 bo   | dee
 cy   | eli
 cy   | fay
 eli  | fay
(6 rows)
```

Six pairs: three in ops and three in labs. The `a.id < b.id` is the whole trick, and the alternatives are both wrong:

```console runnable
$ psql -tA -F '|' -c "select (select count(*) from staff a join staff b on a.team = b.team and a.id < b.id), (select count(*) from staff a join staff b on a.team = b.team and a.id <> b.id), (select count(*) from staff a join staff b on a.team = b.team)"
6|12|18
```

- `a.id < b.id` gives each pair **once**: 6.
- `a.id <> b.id` gives each pair **twice**, once in each order: 12.
- no condition at all pairs every row with **itself** as well: 18, which is three squared plus three squared.

So the rule is to use `<`, not `<>`, whenever the two rows play the same role, and to remember that without any condition a self join includes the diagonal.

The same shape finds people who share a manager:

```console runnable
$ psql -tA -F '|' -c "select a.name, b.name from staff a join staff b on a.manager_id = b.manager_id and a.id < b.id order by a.name, b.name"
bo|cy
dee|eli
```

And the same shape finds duplicates in a column that was supposed to be unique: join the table to itself on the column, keep the pairs with different keys, and every row returned is a collision. If the column has a unique constraint it returns nothing, which is a cheap way to check one before adding it.

## The plan

```console runnable
$ psql -c "explain (costs off) select e.name, m.name from staff e join staff m on e.manager_id = m.id"
             QUERY PLAN
------------------------------------
 Hash Join
   Hash Cond: (e.manager_id = m.id)
   ->  Seq Scan on staff e
   ->  Hash
         ->  Seq Scan on staff m
(5 rows)
```

The planner treats the two aliases as two independent scans of the same table, with the same algorithms and the same index choices as any other join. There is no "self join" node and no special cost: the table is read twice, so an index on the key being followed matters twice as much. [[explain-and-the-planner]] reads these properly, and [[indexes]] is where the index for `manager_id` would come from.

```quiz
id: self-aliases
question: "`select name from staff join staff on true` fails with 'table name staff specified more than once'. What does that tell you about self joins?"
options:
  - text: "The two occurrences need different aliases, after which they behave like two unrelated tables"
    correct: true
  - text: "A table cannot be joined to itself without a recursive query"
  - text: "The ON clause must name the primary key for a self join to be allowed"
  - text: "The second occurrence must be a subquery rather than the table name"
explain: "A self join is an ordinary join whose two sides happen to be the same table, and the only requirement is that each side can be named unambiguously. Aliases that describe the role — e for employee, m for manager — make the condition read as the sentence it is."
```

```quiz
id: self-root-dropped
question: "`staff e JOIN staff m ON e.manager_id = m.id` returns five rows from a six-row table. Who is missing and why?"
options:
  - text: "The person at the top, whose manager_id is null and therefore matches nothing; a LEFT JOIN keeps them"
    correct: true
  - text: "The person at the bottom, who has no reports"
  - text: "A person whose manager_id points at a deleted row"
  - text: "Nobody is missing; one person appears twice and another not at all"
explain: "An inner join drops rows whose key is null, and the root of a parent-link hierarchy is exactly such a row. Switching to a LEFT JOIN and coalescing the manager's name is the standard fix."
```

```quiz
id: self-pair-condition
question: "Pairing staff within a team gives 6 rows with `a.id < b.id`, 12 with `a.id <> b.id` and 18 with no condition. What are the 12 and the 18?"
options:
  - text: "12 is every pair counted twice, once in each order; 18 adds each row paired with itself"
    correct: true
  - text: "12 excludes the pairs within one team; 18 is the full product of the table"
  - text: "12 counts ordered pairs across teams; 18 includes the null team"
  - text: "12 is a planner artefact and 18 is the correct count"
explain: "With rows playing symmetric roles, <> keeps both (x, y) and (y, x), and dropping the condition keeps (x, x) too. Comparing the keys with < picks exactly one of each unordered pair and excludes the diagonal in the same stroke."
```

```quiz
id: self-neighbour-gap
question: "A self join on `b.day = a.day + 1` over five daily readings with one missing day returns three rows, while `lag(value) over (order by day)` returns five. Which is right?"
options:
  - text: "Both — the join asks for the calendar next day and the window function asks for the next row, and the gap is where they differ"
    correct: true
  - text: "The window function; the self join is missing rows because it needs a LEFT JOIN"
  - text: "The self join; lag invents a delta across the gap that does not exist"
  - text: "Neither; a gap requires a generated date series before either can work"
explain: "Each answers a different question. If the report must show a line per reading, lag is right. If it must compare consecutive calendar days and show nothing where a day is missing, the join is right — and a generated date series plus a left join is how you show the gap itself."
```

```quiz
id: self-depth
question: "Walking a parent link two levels needs three copies of the table. What should you reach for when the depth is unknown?"
options:
  - text: "A recursive CTE, which follows the link until it runs out rather than a fixed number of times"
    correct: true
  - text: "A self join inside a loop in the application"
  - text: "A full join, which follows the link in both directions"
  - text: "More copies of the table, one per level the data might have"
explain: "Each self join is one fixed level, so a query written for three levels silently truncates a four-level tree. WITH RECURSIVE follows the link to whatever depth exists and can carry a depth counter and a path with it."
```

```quiz
id: self-duplicates
question: "How do you find rows that share a value in a column that was supposed to be unique, using a self join?"
options:
  - text: "Join the table to itself on that column with different keys on the two sides; every row returned is a collision, and an empty result means the column is unique"
    correct: true
  - text: "Join the table to itself on the primary key and count the rows"
  - text: "Cross join the table to itself and filter where the values differ"
  - text: "There is no self join for this; only GROUP BY HAVING can find duplicates"
explain: "The pairing shape finds duplicates directly, and it returns the colliding rows rather than just the values, which GROUP BY HAVING gives. It is a cheap check to run before adding a unique constraint, since an empty result is exactly the precondition."
```

```mistakes
- **Forgetting the aliases.** The table name cannot appear twice unaliased, and the error says so.
- **An inner join on a parent link.** It drops the root, every time. Use a LEFT JOIN when the top matters.
- **`a.id <> b.id` for symmetric pairs.** Each pair comes back twice. Use `<`.
- **No condition at all when pairing.** Every row pairs with itself as well.
- **Stacking joins for an unknown depth.** Three copies handle three levels and silently truncate the fourth. Use a recursive CTE.
- **`day + 1` when you meant the next row.** A gap in the data turns one into the other, and nothing warns.
- **Writing a neighbour comparison as a self join out of habit.** It reads the table twice; `lag` and `lead` sort it once.
- **Forgetting the table is read twice.** An index on the followed key matters twice as much, not half as much.
```

## Practice

```task
id: self-the-hierarchy
title: "Walking the parent link"
goal: |
  In `/home/learner/lab/joins/hierarchy`, the setup has created
  `staff (id, name, manager_id, team)` with six rows: one person at the top, two reporting to
  them, and three below those.

  1. Write `pairs.txt`: one line per person who has a manager, `name|manager`, ordered by name.
  2. Write `all.txt`: one line per person, `name|manager`, writing `(none)` for the person at the
     top, ordered by name.
  3. Write `grand.txt`: one line per person whose manager also has a manager,
     `name|manager|grand`, ordered by name.
  4. Write `ends.txt`: one line, `a|b`, the number of people with no manager and the number who
     manage nobody.
folder: /home/learner/lab/joins/hierarchy
setup: |
  mkdir -p /home/learner/lab/joins/hierarchy
  rm -f /home/learner/lab/joins/hierarchy/*.txt
  psql -q -c "DROP TABLE IF EXISTS staff CASCADE" \
    -c "CREATE TABLE staff (id int primary key, name text, manager_id int references staff(id), team text)" \
    -c "INSERT INTO staff VALUES (1,'ana',NULL,'ops'),(2,'bo',1,'ops'),(3,'cy',1,'labs'),(4,'dee',2,'ops'),(5,'eli',2,'labs'),(6,'fay',3,'labs')"
hints:
  - "Two aliases of one table, and a condition that reads employee dot manager id equals manager dot id."
  - "The person at the top has a null link, so only an outer join keeps them."
  - "Somebody who manages nobody is an anti-join: left join to the people who report to them, then keep the rows where none did."
checks:
  - name: "Five people with a manager"
    run: cat /home/learner/lab/joins/hierarchy/pairs.txt
    expect: |
      bo|ana
      cy|ana
      dee|bo
      eli|bo
      fay|cy
  - name: "All six, including the top"
    run: cat /home/learner/lab/joins/hierarchy/all.txt
    expect: |
      ana|(none)
      bo|ana
      cy|ana
      dee|bo
      eli|bo
      fay|cy
  - name: "Three people two levels down"
    run: cat /home/learner/lab/joins/hierarchy/grand.txt
    expect: |
      dee|bo|ana
      eli|bo|ana
      fay|cy|ana
  - name: "One root, three leaves"
    run: cat /home/learner/lab/joins/hierarchy/ends.txt
    expect: "1|3"
solution: |
  cd /home/learner/lab/joins/hierarchy
  psql -tA -F '|' -c "select e.name, m.name from staff e join staff m on e.manager_id = m.id order by e.name" > pairs.txt
  psql -tA -F '|' -c "select e.name, coalesce(m.name,'(none)') from staff e left join staff m on e.manager_id = m.id order by e.name" > all.txt
  psql -tA -F '|' -c "select e.name, m.name, g.name from staff e join staff m on e.manager_id = m.id join staff g on m.manager_id = g.id order by e.name" > grand.txt
  psql -tA -F '|' -c "select (select count(*) from staff where manager_id is null), (select count(*) from staff s left join staff c on c.manager_id = s.id where c.id is null)" > ends.txt
```

```task
id: self-the-neighbour
title: "The next day and the next row"
goal: |
  In `/home/learner/lab/joins/neighbour`, the setup has created `readings (day, value)` with five
  rows covering 1, 2, 3, 4 and 6 March 2024 — the fifth of March is missing.

  1. Write `nextday.txt`: one line per pair of consecutive calendar days,
     `day|value|next|delta`, from a self join whose condition is that the second day is the first
     plus one, ordered by day.
  2. Write `lagged.txt`: one line per reading, `day|value|delta`, where the delta is the value
     minus the previous row's value in day order and `-` where there is none, ordered by day.
  3. Write `counts.txt`: one line, `a|b`, the number of rows the self join produced and the number
     of non-null deltas the window function produced.
  4. Write `prev.txt`: one line per reading that has an earlier one, `day|delta`, from a self join
     matched against the greatest earlier day rather than the calendar day before, ordered by day.
folder: /home/learner/lab/joins/neighbour
setup: |
  mkdir -p /home/learner/lab/joins/neighbour
  rm -f /home/learner/lab/joins/neighbour/*.txt
  psql -q -c "DROP TABLE IF EXISTS readings CASCADE" \
    -c "CREATE TABLE readings (day date, value int)" \
    -c "INSERT INTO readings VALUES ('2024-03-01',10),('2024-03-02',14),('2024-03-03',9),('2024-03-04',9),('2024-03-06',20)"
hints:
  - "Adding an integer to a date gives the date that many days later."
  - "`lag(value) over (order by day)` is the previous row's value; cast the delta to text before coalescing it."
  - "A correlated subquery with max finds the greatest day below the current one."
checks:
  - name: "Three consecutive-day pairs out of five readings"
    run: cat /home/learner/lab/joins/neighbour/nextday.txt
    expect: |
      2024-03-01|10|14|4
      2024-03-02|14|9|-5
      2024-03-03|9|9|0
  - name: "Every reading, and a delta across the gap"
    run: cat /home/learner/lab/joins/neighbour/lagged.txt
    expect: |
      2024-03-01|10|-
      2024-03-02|14|4
      2024-03-03|9|-5
      2024-03-04|9|0
      2024-03-06|20|11
  - name: "Three against four"
    run: cat /home/learner/lab/joins/neighbour/counts.txt
    expect: "3|4"
  - name: "The previous reading, gap and all"
    run: cat /home/learner/lab/joins/neighbour/prev.txt
    expect: |
      2024-03-02|4
      2024-03-03|-5
      2024-03-04|0
      2024-03-06|11
solution: |
  cd /home/learner/lab/joins/neighbour
  psql -tA -F '|' -c "select a.day, a.value, b.value, b.value - a.value from readings a join readings b on b.day = a.day + 1 order by a.day" > nextday.txt
  psql -tA -F '|' -c "select day, value, coalesce((value - lag(value) over (order by day))::text,'-') from readings order by day" > lagged.txt
  psql -tA -F '|' -c "select (select count(*) from readings a join readings b on b.day = a.day + 1), (select count(*) from (select value - lag(value) over (order by day) as d from readings) x where x.d is not null)" > counts.txt
  psql -tA -F '|' -c "select a.day, a.value - b.value from readings a join readings b on b.day = (select max(r.day) from readings r where r.day < a.day) order by a.day" > prev.txt
```

```task
id: self-the-pairs
title: "Each pair once"
goal: |
  In `/home/learner/lab/joins/pairs`, the setup has created the same `staff` table. Three people
  are on the team called `ops` and three on `labs`.

  1. Write `teams.txt`: one line per pair of people on the same team, `a|b`, each pair appearing
     once, ordered by both names.
  2. Write `counts.txt`: one line, `a|b|c`, the row counts of that join, of the same join with the
     keys compared using not-equal instead, and of the same join with no key condition at all.
  3. Write `managers.txt`: one line per pair of people who report to the same manager, `a|b`, each
     pair once, ordered by both names.
  4. Write `plan.txt`: the number of lines naming a sequential scan in `explain (costs off)` of
     the employee-and-manager self join.
folder: /home/learner/lab/joins/pairs
setup: |
  mkdir -p /home/learner/lab/joins/pairs
  rm -f /home/learner/lab/joins/pairs/*.txt
  psql -q -c "DROP TABLE IF EXISTS staff CASCADE" \
    -c "CREATE TABLE staff (id int primary key, name text, manager_id int references staff(id), team text)" \
    -c "INSERT INTO staff VALUES (1,'ana',NULL,'ops'),(2,'bo',1,'ops'),(3,'cy',1,'labs'),(4,'dee',2,'ops'),(5,'eli',2,'labs'),(6,'fay',3,'labs')"
hints:
  - "Comparing the keys with less-than picks one of each unordered pair and excludes the diagonal."
  - "People with a null manager cannot pair, since null never matches."
  - "The plan reads the table twice, once per alias."
checks:
  - name: "Three pairs per team"
    run: cat /home/learner/lab/joins/pairs/teams.txt
    expect: |
      ana|bo
      ana|dee
      bo|dee
      cy|eli
      cy|fay
      eli|fay
  - name: "Once, twice, and with the diagonal"
    run: cat /home/learner/lab/joins/pairs/counts.txt
    expect: "6|12|18"
  - name: "Two pairs of colleagues"
    run: cat /home/learner/lab/joins/pairs/managers.txt
    expect: |
      bo|cy
      dee|eli
  - name: "The table is scanned twice"
    run: cat /home/learner/lab/joins/pairs/plan.txt
    expect: "2"
solution: |
  cd /home/learner/lab/joins/pairs
  psql -tA -F '|' -c "select a.name, b.name from staff a join staff b on a.team = b.team and a.id < b.id order by a.name, b.name" > teams.txt
  psql -tA -F '|' -c "select (select count(*) from staff a join staff b on a.team = b.team and a.id < b.id), (select count(*) from staff a join staff b on a.team = b.team and a.id <> b.id), (select count(*) from staff a join staff b on a.team = b.team)" > counts.txt
  psql -tA -F '|' -c "select a.name, b.name from staff a join staff b on a.manager_id = b.manager_id and a.id < b.id order by a.name, b.name" > managers.txt
  psql -c "explain (costs off) select e.name, m.name from staff e join staff m on e.manager_id = m.id" | grep -c 'Seq Scan' > plan.txt
```
