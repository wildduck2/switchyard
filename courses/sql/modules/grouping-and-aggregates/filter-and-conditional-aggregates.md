---
id: filter-and-conditional-aggregates
title: "FILTER and conditional aggregates"
summary: "How to aggregate several different subsets of a group in a single pass: the FILTER (WHERE ...) clause that attaches a condition to one aggregate, the CASE expressions it replaces and the three places where the two are not the same, the pivot and the percentage it makes trivial, the AVG written with ELSE 0 that is wrong in a way nobody notices, and what FILTER can and cannot be attached to."
minutes: 20
objectives:
  - Aggregate a subset of a group with FILTER (WHERE ...)
  - Write the same thing with CASE, and say where the two differ
  - Build a pivot and a percentage in one pass over the table
  - Explain why an AVG with ELSE 0 is wrong
  - Combine FILTER with DISTINCT, with an ordered-set aggregate and with a window
  - Read the error when FILTER is given an aggregate
sources:
  - title: "PostgreSQL aggregate expressions"
    url: https://www.postgresql.org/docs/18/sql-expressions.html#SYNTAX-AGGREGATES
  - title: "PostgreSQL conditional expressions"
    url: https://www.postgresql.org/docs/18/functions-conditional.html
resources:
  - title: "PostgreSQL aggregate functions"
    url: https://www.postgresql.org/docs/18/functions-aggregate.html
    kind: reference
    note: "The list every FILTER attaches to, including the boolean and ordered-set aggregates used here."
  - title: "PostgreSQL window function calls"
    url: https://www.postgresql.org/docs/18/sql-expressions.html#SYNTAX-WINDOW-FUNCTIONS
    kind: reference
    note: "Where FILTER sits in the grammar of a window call, which is before OVER and not after."
---

`HAVING` filters groups. `FILTER` filters the rows that one aggregate sees, which is a different and more useful thing than it sounds.

Eight tickets across three teams, with one missing hour count and one missing urgency:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS ticket CASCADE" \
  -c "CREATE TABLE ticket (id int PRIMARY KEY, team text, status text, hours numeric(6,2), urgent boolean)" \
  -c "INSERT INTO ticket VALUES (1,'web','open',3.00,true),(2,'web','done',5.50,false),(3,'web','done',2.00,true),(4,'api','open',8.00,false),(5,'api','open',NULL,true),(6,'api','done',1.25,false),(7,'ops','done',4.00,NULL),(8,'web','blocked',6.00,false)"
$ psql -q -c "ANALYZE ticket"
$ psql -c "select * from ticket order by id"
 id | team | status  | hours | urgent
----+------+---------+-------+--------
  1 | web  | open    |  3.00 | t
  2 | web  | done    |  5.50 | f
  3 | web  | done    |  2.00 | t
  4 | api  | open    |  8.00 | f
  5 | api  | open    |       | t
  6 | api  | done    |  1.25 | f
  7 | ops  | done    |  4.00 |
  8 | web  | blocked |  6.00 | f
(8 rows)
```

## One aggregate, one condition

```console runnable
$ psql -c "select count(*) as all_rows, count(*) filter (where status = 'done') as done, count(*) filter (where status = 'open') as open, sum(hours) as total, sum(hours) filter (where status = 'done') as done_hours from ticket"
 all_rows | done | open | total | done_hours
----------+------+------+-------+------------
        8 |    4 |    3 | 29.75 |      12.75
(1 row)
```

Five numbers about five different sets of rows, from one query over one group. **`FILTER (WHERE …)` restricts the rows that aggregate sees, and nothing else in the query is affected.** The condition is an ordinary `WHERE` predicate and may mention any column of the table, grouped or not — it is evaluated per row, before the aggregate consumes it.

The syntax is `aggregate(args) FILTER (WHERE predicate)`, and the `WHERE` keyword is required inside the parentheses.

## The pivot

This is where it earns its keep:

```console runnable
$ psql -c "select team, count(*) as total, count(*) filter (where status = 'open') as open, count(*) filter (where status = 'done') as done, count(*) filter (where status = 'blocked') as blocked from ticket group by team order by team"
 team | total | open | done | blocked
------+-------+------+------+---------
 api  |     3 |    2 |    1 |       0
 ops  |     1 |    0 |    1 |       0
 web  |     4 |    1 |    2 |       1
(3 rows)
```

Rows into columns, one column per status, in a single pass. The alternative without `FILTER` is four separate queries joined together, or a `CASE` per column, and the alternative with `FILTER` is this.

Note the zeros. `ops` has no open tickets and the cell says `0`, not blank — because `count` of an empty set is zero, as the aggregate-functions lesson of this module established. That is exactly what a pivot table wants.

A percentage comes out of the same pass:

```console runnable
$ psql -c "select team, count(*) as n, count(*) filter (where status = 'done') as done, round(100.0 * count(*) filter (where status = 'done') / count(*), 1) as pct from ticket group by team order by team"
 team | n | done |  pct
------+---+------+-------
 api  | 3 |    1 |  33.3
 ops  | 1 |    1 | 100.0
 web  | 4 |    2 |  50.0
(3 rows)
```

The `100.0` is doing real work: it is `numeric`, so the division is numeric division rather than the integer division that would have given 0, 1 and 0. That trap is the one from the aggregate-functions lesson, met again.

And the plan is a single pass:

```console runnable
$ psql -tA -c "explain select team, count(*) filter (where status = 'open'), count(*) filter (where status = 'done') from ticket group by team"
HashAggregate  (cost=1.18..1.21 rows=3 width=20)
  Group Key: team
  ->  Seq Scan on ticket  (cost=0.00..1.08 rows=8 width=9)
```

One scan, one aggregate node, however many filtered aggregates you write. Compare that with the same report built from subqueries, which reads the table once per column.

## What it replaces

Before `FILTER`, which SQL gained in the 2003 standard and PostgreSQL in 9.4, you wrote a `CASE` inside the aggregate:

```console runnable
$ psql -c "select count(case when status = 'done' then 1 end) as c_case, count(*) filter (where status = 'done') as c_filter, sum(case when status = 'done' then hours else 0 end) as s_case, sum(hours) filter (where status = 'done') as s_filter from ticket"
 c_case | c_filter | s_case | s_filter
--------+----------+--------+----------
      4 |        4 |  12.75 |    12.75
(1 row)
```

Identical. The `CASE` versions work by exploiting the fact that aggregates skip nulls: `CASE` with no `ELSE` is null where nothing matched, so `count` ignores those rows, and `ELSE 0` adds nothing to a sum. They are not wrong, and you will read a great deal of SQL written this way.

`FILTER` is better for three reasons. It says what it means. It works with `count(*)`, which no `CASE` can — `count(case when … then 1 end)` is counting a literal, and `count(*)` filtered is counting rows. And it does not need you to pick a neutral element for every aggregate, which is where the `CASE` form goes wrong.

## Where they differ

**The empty subset.** A `FILTER` that matches nothing gives whatever the aggregate gives for an empty group; a `CASE` with `ELSE 0` gives zero:

```console runnable
$ psql -tA -F '|' -c "select count(*) filter (where status = 'gone'), count(case when status = 'gone' then 1 end), coalesce((sum(hours) filter (where status = 'gone'))::text,'(null)'), sum(case when status = 'gone' then hours else 0 end) from ticket"
0|0|(null)|0
```

Both counts are zero. The filtered sum is **null** and the `CASE` sum is **zero**, and which you want depends on whether "no tickets were gone" should read as nothing or as a total of nothing. Neither is a bug; pick one deliberately and `coalesce` if you want the other.

**The average.** Here the `CASE` form has a trap with no counterpart in `FILTER`:

```console runnable
$ psql -tA -F '|' -c "select round(avg(hours) filter (where status = 'open'),4), round(avg(case when status = 'open' then hours end),4), round(avg(case when status = 'open' then hours else 0 end),4) from ticket"
5.5000|5.5000|1.5714
```

The first two are the average hours of an open ticket, 5.5. The third is 1.5714, which is not the average of anything anybody asked about: the `ELSE 0` fed a zero into the average for every non-open ticket, so it divided by nearly the whole table. **There is no neutral element for an average.** `ELSE 0` is right for `sum`, harmless for `count`, and silently wrong for `avg`, `min`, `max` and every statistical aggregate.

If you learn one thing from this lesson, learn that. It is the commonest arithmetic bug in reporting SQL, and the output looks plausible.

Incidentally, 1.5714 rather than 1.375 because the open ticket with no hours produced a null from the `CASE`, which the average then skipped — the zero substitution and the null skipping interact, and reasoning about the result takes two steps where `FILTER` takes none.

## What FILTER attaches to

Any aggregate, including a `DISTINCT` one:

```console runnable
$ psql -tA -F '|' -c "select count(distinct team), count(distinct team) filter (where status = 'done'), count(distinct status) filter (where urgent) from ticket"
3|3|2
```

Three teams in all, three with at least one done ticket, and two distinct statuses among the urgent tickets. `DISTINCT` goes inside the parentheses and `FILTER` after them, and they do not interfere.

The boolean aggregates too, which makes "is every X in this group a Y" expressible:

```console runnable
$ psql -tA -F '|' -c "select count(*) filter (where urgent), count(*) filter (where urgent is not true), count(urgent), bool_or(urgent) filter (where status = 'done') from ticket"
3|5|7|t
```

Three urgent, five not-definitely-urgent — note `IS NOT TRUE` rather than `= false`, which would have skipped the row whose urgency is unknown — seven rows with an answer at all, and yes, at least one done ticket was urgent. The `FILTER` predicate obeys the ordinary three-valued logic from [[filtering-in-depth]]: a row for which it is unknown is not included.

An ordered-set aggregate takes it after the `WITHIN GROUP` clause:

```console runnable
$ psql -c "select percentile_cont(0.5) within group (order by hours) filter (where status = 'done') as med_done from ticket"
 med_done
----------
        3
(1 row)
```

The done tickets took 1.25, 2.00, 4.00 and 5.50 hours, and the interpolated midpoint of four values is halfway between the middle two.

And a window function, where it goes before `OVER`:

```console runnable
$ psql -c "select id, team, count(*) filter (where status = 'done') over (partition by team) as done_in_team from ticket order by id"
 id | team | done_in_team
----+------+--------------
  1 | web  |            2
  2 | web  |            2
  3 | web  |            2
  4 | api  |            1
  5 | api  |            1
  6 | api  |            1
  7 | ops  |            1
  8 | web  |            2
(8 rows)
```

Every row keeps its identity and gains a count of its team's done tickets. That is [[window-functions]] territory, and `FILTER` works there for the aggregate window functions — `count`, `sum`, `avg` and the rest — though not for the ranking ones such as `row_number`, which have nothing to filter.

## What it cannot hold

The predicate is evaluated per row, so it cannot mention an aggregate:

```console runnable
$ psql -c "select count(*) filter (where count(*) > 1) from ticket"
ERROR:  aggregate functions are not allowed in FILTER
LINE 1: select count(*) filter (where count(*) > 1) from ticket
                                      ^
```

Same reason as `WHERE`, and the message is the same shape. A condition on the group as a whole is `HAVING`; a condition on the rows one aggregate sees is `FILTER`; a condition on the rows the whole query sees is `WHERE`. Three clauses, three scopes, and knowing which you want is most of writing an aggregate query.

```quiz
id: fl-what-it-does
question: "What does `count(*) FILTER (WHERE status = 'done')` do?"
options:
  - text: "Counts only the rows of the group where the predicate is true, leaving every other aggregate in the query unaffected"
    correct: true
  - text: "Filters the whole query's rows, like a second WHERE clause"
  - text: "Filters the groups, like HAVING"
  - text: "Counts the rows and then divides by the number matching the predicate"
explain: "Each aggregate carries its own FILTER, which is what lets one pass produce a column per subset. The predicate is an ordinary row predicate and may mention columns that are neither grouped nor aggregated."
```

```quiz
id: fl-pivot
question: "Why does a FILTER pivot read the table once where the subquery version reads it per column?"
options:
  - text: "All the filtered aggregates are computed in the same aggregate node over the same scan"
    correct: true
  - text: "Because FILTER results are cached between columns"
  - text: "Because the planner rewrites the subqueries into a single scan anyway"
  - text: "It does not; both read the table once per column"
explain: "The plan shows one Seq Scan under one HashAggregate however many filtered aggregates there are. That single-pass property is the main practical argument for the clause."
```

```quiz
id: fl-case-equivalent
question: "Which CASE expression is equivalent to `count(*) FILTER (WHERE p)`?"
options:
  - text: "count(CASE WHEN p THEN 1 END), which relies on count skipping the nulls where p was false"
    correct: true
  - text: "count(CASE WHEN p THEN 1 ELSE 0 END)"
  - text: "sum(CASE WHEN p THEN 1 END)"
  - text: "count(*) with WHERE p added to the query"
explain: "An ELSE 0 would make the expression non-null for every row, so count would count them all. The sum version is close but returns null rather than zero for an empty subset, and the WHERE version changes every other aggregate in the query."
```

```quiz
id: fl-empty-subset
question: "A FILTER matches no rows. What do the filtered count and the filtered sum return?"
options:
  - text: "The count returns 0 and the sum returns null, exactly as for an empty group"
    correct: true
  - text: "Both return 0"
  - text: "Both return null"
  - text: "Both return the unfiltered value, since there was nothing to filter"
explain: "FILTER makes the aggregate see an empty set, and an empty set is an empty set. `sum(CASE ... ELSE 0 END)` gives zero instead, which is the one respect in which the older form is sometimes what you want."
```

```quiz
id: fl-avg-else-zero
question: "Why is `avg(CASE WHEN p THEN x ELSE 0 END)` wrong where `sum(CASE WHEN p THEN x ELSE 0 END)` is right?"
options:
  - text: "Zero is neutral for addition but not for averaging, so every non-matching row drags the mean toward zero"
    correct: true
  - text: "avg cannot take a CASE expression"
  - text: "avg would return null because some rows are zero"
  - text: "It is not wrong; the two give the same answer"
explain: "There is no neutral element for an average. The same applies to min, max and the statistical aggregates, and it is the commonest arithmetic bug in reporting SQL because the output looks plausible."
```

```quiz
id: fl-filter-placement
question: "Where does FILTER go in a window function call?"
options:
  - text: "Between the aggregate's parentheses and OVER"
    correct: true
  - text: "After the OVER clause"
  - text: "Inside the OVER clause, beside PARTITION BY"
  - text: "It cannot be used with a window function at all"
explain: "It works for the aggregate window functions and not for the ranking ones, which have no input rows of their own to filter. An ordered-set aggregate takes it after the WITHIN GROUP clause, by the same rule: FILTER comes last."
```

```quiz
id: fl-three-clauses
question: "Three clauses filter three different things. Which is which?"
options:
  - text: "WHERE filters the query's rows, FILTER filters one aggregate's rows, HAVING filters the groups"
    correct: true
  - text: "WHERE filters rows, FILTER filters groups, HAVING filters the output"
  - text: "WHERE and FILTER are the same; HAVING filters groups"
  - text: "FILTER filters rows before WHERE, which filters them before HAVING"
explain: "Choosing the right one is most of writing an aggregate query. FILTER and WHERE are both per-row and both reject an aggregate in their predicate, with the same error message."
```

```mistakes
- **`ELSE 0` inside an `avg`, `min` or `max`.** Right for `sum`, silently wrong for everything else. Use `FILTER`.
- **Expecting a filtered `sum` of nothing to be zero.** It is null; `coalesce` it if a report needs a number.
- **Writing `count(CASE WHEN p THEN 1 ELSE 0 END)`.** Counts every row, because the expression is never null.
- **Putting an aggregate in the `FILTER` predicate.** Rejected, same as in `WHERE`; a condition on the group is `HAVING`.
- **Using `= false` in a `FILTER` where `IS NOT TRUE` was meant.** The unknown rows go missing.
- **Building a pivot from one subquery per column.** It reads the table once per column; one `FILTER` pass does the lot.
- **Forgetting the `numeric` literal in a percentage.** `100 * count / count` is integer division.
- **Putting `FILTER` after `OVER`.** It goes before, directly after the aggregate's parentheses.
```

## Practice

```task
id: fl-one-pass
title: "Several subsets in one pass"
goal: |
  In `/home/learner/lab/grouping/filter`, the setup has created
  `ticket (id, team, status, hours, urgent)` with eight rows across three teams. One ticket has no
  hours and one has no urgency recorded.

  1. Write `totals.txt`: one line, `rows|done|open|hours|done_hours`, over the whole table.
  2. Write `pivot.txt`: one line per team, `team|total|open|done|blocked`, in team order. A team
     with none of a status should show a zero, not a blank.
  3. Write `pct.txt`: one line per team, `team|total|done|pct`, where the last column is the done
     tickets as a percentage of the team's total, rounded to one decimal place, in team order.
  4. Write `equiv.txt`: one line, `a|b|c|d`, the count of done tickets written with a `CASE` inside
     `count` and then with `FILTER`, followed by the total done hours written with a `CASE` that
     has an `ELSE 0` and then with `FILTER`. All four pairs agree here.
folder: /home/learner/lab/grouping/filter
setup: |
  mkdir -p /home/learner/lab/grouping/filter
  rm -f /home/learner/lab/grouping/filter/*.txt
  psql -q -c "DROP TABLE IF EXISTS ticket CASCADE" \
    -c "CREATE TABLE ticket (id int PRIMARY KEY, team text, status text, hours numeric(6,2), urgent boolean)" \
    -c "INSERT INTO ticket VALUES (1,'web','open',3.00,true),(2,'web','done',5.50,false),(3,'web','done',2.00,true),(4,'api','open',8.00,false),(5,'api','open',NULL,true),(6,'api','done',1.25,false),(7,'ops','done',4.00,NULL),(8,'web','blocked',6.00,false)"
  psql -q -c "ANALYZE ticket"
hints:
  - "The clause is written aggregate(args) FILTER (WHERE predicate), and the WHERE is not optional."
  - "A count of an empty set is zero, which is what makes the pivot cells read correctly."
  - "Multiply by a numeric literal before dividing, or the division is integer division."
checks:
  - name: "Five numbers about five sets of rows"
    run: cat /home/learner/lab/grouping/filter/totals.txt
    expect: "8|4|3|29.75|12.75"
  - name: "Rows turned into columns"
    run: cat /home/learner/lab/grouping/filter/pivot.txt
    expect: |
      api|3|2|1|0
      ops|1|0|1|0
      web|4|1|2|1
  - name: "A percentage from the same pass"
    run: cat /home/learner/lab/grouping/filter/pct.txt
    expect: |
      api|3|1|33.3
      ops|1|1|100.0
      web|4|2|50.0
  - name: "The old form and the new agree"
    run: cat /home/learner/lab/grouping/filter/equiv.txt
    expect: "4|4|12.75|12.75"
solution: |
  cd /home/learner/lab/grouping/filter
  psql -tA -F '|' -c "select count(*), count(*) filter (where status = 'done'), count(*) filter (where status = 'open'), sum(hours), sum(hours) filter (where status = 'done') from ticket" > totals.txt
  psql -tA -F '|' -c "select team, count(*), count(*) filter (where status = 'open'), count(*) filter (where status = 'done'), count(*) filter (where status = 'blocked') from ticket group by team order by team" > pivot.txt
  psql -tA -F '|' -c "select team, count(*), count(*) filter (where status = 'done'), round(100.0 * count(*) filter (where status = 'done') / count(*), 1) from ticket group by team order by team" > pct.txt
  psql -tA -F '|' -c "select count(case when status = 'done' then 1 end), count(*) filter (where status = 'done'), sum(case when status = 'done' then hours else 0 end), sum(hours) filter (where status = 'done') from ticket" > equiv.txt
  cat totals.txt pivot.txt pct.txt equiv.txt
```

```task
id: fl-where-they-differ
title: "The empty subset, and the average that is wrong"
goal: |
  In `/home/learner/lab/grouping/differ`, the setup has created the same `ticket` table.

  1. Write `empty.txt`: one line, `a|b|c|d`, over a status that no ticket has — the filtered count,
     the `CASE` count, the filtered sum printed as `(null)` when it has no value, and the `CASE`
     sum with an `ELSE 0`.
  2. Write `avg.txt`: one line, `a|b|c`, the average hours of an open ticket written with `FILTER`,
     with a `CASE` that has no `ELSE`, and with a `CASE` that has `ELSE 0`, each rounded to four
     decimal places. The third is wrong.
  3. Write `dist.txt`: one line, `a|b|c`, the number of teams, the number of teams with at least
     one done ticket, and the number of different statuses among the urgent tickets.
  4. Write `bools.txt`: one line, `a|b|c|d`, the number of urgent tickets, the number that are not
     definitely urgent, the number whose urgency is recorded at all, and whether any done ticket
     was urgent.
folder: /home/learner/lab/grouping/differ
setup: |
  mkdir -p /home/learner/lab/grouping/differ
  rm -f /home/learner/lab/grouping/differ/*.txt
  psql -q -c "DROP TABLE IF EXISTS ticket CASCADE" \
    -c "CREATE TABLE ticket (id int PRIMARY KEY, team text, status text, hours numeric(6,2), urgent boolean)" \
    -c "INSERT INTO ticket VALUES (1,'web','open',3.00,true),(2,'web','done',5.50,false),(3,'web','done',2.00,true),(4,'api','open',8.00,false),(5,'api','open',NULL,true),(6,'api','done',1.25,false),(7,'ops','done',4.00,NULL),(8,'web','blocked',6.00,false)"
  psql -q -c "ANALYZE ticket"
hints:
  - "A FILTER that matches nothing leaves the aggregate looking at an empty set."
  - "Zero is neutral for addition and not for averaging."
  - "A ticket whose urgency is unknown is not urgent and is not definitely not urgent either."
checks:
  - name: "Two zeros, a null and a zero"
    run: cat /home/learner/lab/grouping/differ/empty.txt
    expect: "0|0|(null)|0"
  - name: "The ELSE 0 average is a different number"
    run: cat /home/learner/lab/grouping/differ/avg.txt
    expect: "5.5000|5.5000|1.5714"
  - name: "DISTINCT inside, FILTER outside"
    run: cat /home/learner/lab/grouping/differ/dist.txt
    expect: "3|3|2"
  - name: "Three counts and a yes"
    run: cat /home/learner/lab/grouping/differ/bools.txt
    expect: "3|5|7|t"
solution: |
  cd /home/learner/lab/grouping/differ
  psql -tA -F '|' -c "select count(*) filter (where status = 'gone'), count(case when status = 'gone' then 1 end), coalesce((sum(hours) filter (where status = 'gone'))::text,'(null)'), sum(case when status = 'gone' then hours else 0 end) from ticket" > empty.txt
  psql -tA -F '|' -c "select round(avg(hours) filter (where status = 'open'),4), round(avg(case when status = 'open' then hours end),4), round(avg(case when status = 'open' then hours else 0 end),4) from ticket" > avg.txt
  psql -tA -F '|' -c "select count(distinct team), count(distinct team) filter (where status = 'done'), count(distinct status) filter (where urgent) from ticket" > dist.txt
  psql -tA -F '|' -c "select count(*) filter (where urgent), count(*) filter (where urgent is not true), count(urgent), bool_or(urgent) filter (where status = 'done') from ticket" > bools.txt
  cat empty.txt avg.txt dist.txt bools.txt
```

```task
id: fl-everywhere-else
title: "Ordered sets, windows, and what FILTER refuses"
goal: |
  In `/home/learner/lab/grouping/attach`, the setup has created the same `ticket` table.

  1. Write `ordset.txt`: one line, the median hours of a done ticket, taken with an interpolating
     percentile and restricted with `FILTER`.
  2. Write `win.txt`: one line per ticket, `id|team|done_in_team`, where the last column is the
     number of done tickets in that ticket's team, computed without collapsing the rows, in id
     order.
  3. Try to put an aggregate inside a `FILTER` predicate, and write `err.txt` as one line: the
     number of lines of the server's reply that say aggregates are not allowed there.
  4. Write `plan.txt`: one line, the number of aggregate nodes in the plan of a two-column
     filtered pivot grouped by team. One pass means one node.
folder: /home/learner/lab/grouping/attach
setup: |
  mkdir -p /home/learner/lab/grouping/attach
  rm -f /home/learner/lab/grouping/attach/*.txt
  psql -q -c "DROP TABLE IF EXISTS ticket CASCADE" \
    -c "CREATE TABLE ticket (id int PRIMARY KEY, team text, status text, hours numeric(6,2), urgent boolean)" \
    -c "INSERT INTO ticket VALUES (1,'web','open',3.00,true),(2,'web','done',5.50,false),(3,'web','done',2.00,true),(4,'api','open',8.00,false),(5,'api','open',NULL,true),(6,'api','done',1.25,false),(7,'ops','done',4.00,NULL),(8,'web','blocked',6.00,false)"
  psql -q -c "ANALYZE ticket"
hints:
  - "An ordered-set aggregate takes FILTER after its WITHIN GROUP clause."
  - "In a window call FILTER goes before OVER, and the partition is the team."
  - "The hash aggregate node's name is what to count in the plan."
checks:
  - name: "Halfway between the middle two"
    run: cat /home/learner/lab/grouping/attach/ordset.txt
    expect: "3"
  - name: "Every row keeps its identity"
    run: cat /home/learner/lab/grouping/attach/win.txt
    expect: |
      1|web|2
      2|web|2
      3|web|2
      4|api|1
      5|api|1
      6|api|1
      7|ops|1
      8|web|2
  - name: "The predicate is per row, so no aggregate"
    run: cat /home/learner/lab/grouping/attach/err.txt
    expect: "1"
  - name: "One aggregate node for the whole pivot"
    run: cat /home/learner/lab/grouping/attach/plan.txt
    expect: "1"
solution: |
  cd /home/learner/lab/grouping/attach
  psql -tA -c "select percentile_cont(0.5) within group (order by hours) filter (where status = 'done') from ticket" > ordset.txt
  psql -tA -F '|' -c "select id, team, count(*) filter (where status = 'done') over (partition by team) from ticket order by id" > win.txt
  psql -c "select count(*) filter (where count(*) > 1) from ticket" 2>&1 | grep -c 'aggregate functions are not allowed in FILTER' > err.txt
  psql -tA -c "explain select team, count(*) filter (where status = 'open'), count(*) filter (where status = 'done') from ticket group by team" | grep -c 'HashAggregate' > plan.txt
  cat ordset.txt win.txt err.txt plan.txt
```
