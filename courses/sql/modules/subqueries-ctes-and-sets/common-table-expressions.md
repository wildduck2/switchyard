---
id: common-table-expressions
title: "Common table expressions"
summary: "WITH, which gives a query step a name: one CTE and several, a CTE that reads the one before it, the column alias list, the scope rules and the three errors they produce, what the planner does with a CTE referenced once against one referenced twice, the volatile exception to that, the CTE nobody references and never runs, and the same syntax in SQLite and MySQL."
minutes: 25
objectives:
  - Name a query step with WITH and select from it
  - Chain several CTEs, each reading the one before it
  - Give a CTE a column alias list, and build one from a VALUES list
  - State the scope rules, including why a forward reference fails
  - Show that a CTE referenced once plans exactly like the subquery it replaces
  - Read the CTE and CTE Scan nodes a second reference produces
  - Name the two things that stop a single-reference CTE being inlined
sources:
  - title: "PostgreSQL WITH queries"
    url: https://www.postgresql.org/docs/18/queries-with.html
  - title: "PostgreSQL SELECT"
    url: https://www.postgresql.org/docs/18/sql-select.html
resources:
  - title: "PostgreSQL using EXPLAIN"
    url: https://www.postgresql.org/docs/18/using-explain.html
    kind: guide
---

A subquery in a `FROM` clause has no name you choose and no place to put it except in the middle of
the query that uses it. Three of them nested inside each other are read inside out, and the step
that matters is the one furthest from the margin. `WITH` turns that structure the right way up: each
step gets a name, the steps appear in the order they are computed, and the final `SELECT` reads
like a summary of what came before.

The construct is called a common table expression, which nobody says out loud; everyone says CTE.
It used to come with a performance warning in Postgres, and that warning is now wrong by default —
the second half of this lesson measures exactly what happens instead.

## A table of salaries

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS emp CASCADE" \
  -c "CREATE TABLE emp (id int PRIMARY KEY, name text, dept text, salary numeric(8,2))" \
  -c "INSERT INTO emp VALUES (1,'ana','ops',52000.00),(2,'bo','ops',41000.00),(3,'cy','labs',77000.00),(4,'di','labs',63000.00),(5,'ed','labs',58000.00),(6,'fay','sales',39000.00),(7,'gus','sales',45000.00),(8,'hal','ops',60000.00)"
$ psql -q -c "ANALYZE emp"
$ psql -c "select * from emp order by id"
 id | name | dept  |  salary  
----+------+-------+----------
  1 | ana  | ops   | 52000.00
  2 | bo   | ops   | 41000.00
  3 | cy   | labs  | 77000.00
  4 | di   | labs  | 63000.00
  5 | ed   | labs  | 58000.00
  6 | fay  | sales | 39000.00
  7 | gus  | sales | 45000.00
  8 | hal  | ops   | 60000.00
(8 rows)
```

Three departments, eight people.

## One named step

```console runnable
$ psql -c "with high as (select name, salary from emp where salary > 50000) select * from high order by salary desc"
 name |  salary  
------+----------
 cy   | 77000.00
 di   | 63000.00
 hal  | 60000.00
 ed   | 58000.00
 ana  | 52000.00
(5 rows)
```

`WITH name AS (query)` defines `high` for the duration of the statement, and the statement after it
reads `high` as if it were a table. It is not a table: nothing is created, nothing is dropped,
nothing survives the semicolon. The name is visible to the rest of this one statement and to
nothing else.

Anything that can read a table can read a CTE:

```console runnable
$ psql -tAc "with high as (select * from emp where salary > 50000) select count(*) from high"
5
```

## Column names

A CTE inherits the column names of its query, and can override them with a list after the name.
This is how a `VALUES` list becomes a usable table, since `VALUES` on its own produces `column1`,
`column2` and so on:

```console runnable
$ psql -c "with t(a, b) as (values (1, 'x'), (2, 'y')) select * from t"
 a | b 
---+---
 1 | x
 2 | y
(2 rows)
```

A small lookup table written inline, joined like any other:

```console runnable
$ psql -c "with bonus(dept, pct) as (values ('ops', 5), ('labs', 10)) select e.name, e.dept, b.pct from emp e join bonus b on b.dept = e.dept order by e.id"
 name | dept | pct 
------+------+-----
 ana  | ops  |   5
 bo   | ops  |   5
 cy   | labs |  10
 di   | labs |  10
 ed   | labs |  10
 hal  | ops  |   5
(6 rows)
```

The three people in sales are gone, because an inner join keeps only matched rows and the `VALUES`
list has no row for sales. That is the join doing its job, not the CTE.

## One step after another

Several CTEs are separated by commas, and each one may read any CTE defined before it:

```console runnable
$ psql -c "with per_dept as (select dept, avg(salary) as avg_salary from emp group by dept), rich as (select dept from per_dept where avg_salary > 50000) select * from rich order by dept"
 dept 
------
 labs
 ops
(2 rows)
```

The shape worth learning is the aggregate that is computed once and then joined back to the rows it
came from — everyone paid more than their own department's average:

```console runnable
$ psql -c "with per_dept as (select dept, avg(salary) as avg_salary from emp group by dept) select e.name, e.dept, e.salary, round(d.avg_salary, 2) as dept_avg from emp e join per_dept d on d.dept = e.dept where e.salary > d.avg_salary order by e.id"
 name | dept  |  salary  | dept_avg 
------+-------+----------+----------
 ana  | ops   | 52000.00 | 51000.00
 cy   | labs  | 77000.00 | 66000.00
 gus  | sales | 45000.00 | 42000.00
 hal  | ops   | 60000.00 | 51000.00
(4 rows)
```

Written with a correlated subquery, that is one query per outer row; written this way it is one grouped
scan and a join. The CTE also gives the average a name, so it can be printed beside the salary
without computing it twice.

Three steps are no harder than two:

```console runnable
$ psql -c "with a as (select dept, count(*) as n from emp group by dept), b as (select dept, n from a where n > 1), c as (select sum(n) as total from b) select * from c"
 total 
-------
     8
(1 row)
```

Every department has more than one person, so `b` keeps all three and the total is the whole table.

## The scope rules

A CTE is visible to the statement it is attached to, after the point where it is defined. Four
consequences, each with its own error or its own surprise.

A forward reference fails, and the message says exactly why:

```console runnable
$ psql -c "with a as (select * from b), b as (select 1 as n) select * from a"
ERROR:  relation "b" does not exist
LINE 1: with a as (select * from b), b as (select 1 as n) select * f...
                                 ^
DETAIL:  There is a WITH item named "b", but it cannot be referenced from this part of the query.
HINT:  Use WITH RECURSIVE, or re-order the WITH items to remove forward references.
```

The parser found the name and still refused it. `WITH RECURSIVE` changes this rule, and is the
subject of a later lesson in this module; re-ordering the items is the fix for everything that is
not actually recursive.

Two CTEs cannot share a name:

```console runnable
$ psql -c "with t as (select 1), t as (select 2) select * from t"
ERROR:  WITH query name "t" specified more than once
LINE 1: with t as (select 1), t as (select 2) select * from t
                              ^
```

The name is gone by the next statement. Both of these run in one `psql` invocation, and the second
one fails:

```console runnable
$ psql -c "with x as (select 1 as n) select * from x" -c "select * from x"
 n 
---
 1
(1 row)

ERROR:  relation "x" does not exist
LINE 1: select * from x
                      ^
```

And a CTE may take the name of a real table, in which case it hides it for that statement:

```console runnable
$ psql -c "with emp as (select 'nobody'::text as name) select * from emp"
  name  
--------
 nobody
(1 row)
```

Eight rows in the table, one row in the answer. Shadowing is legal and occasionally useful for
testing a query against fabricated rows, but a CTE named after a table that the same query also
means to read is a bug waiting in the margin.

Nesting works in both directions. A CTE may contain its own `WITH`:

```console runnable
$ psql -tAc "with outer_cte as (with inner_cte as (select 3 as n) select n * 2 as n from inner_cte) select n from outer_cte"
6
```

And a subquery may contain one:

```console runnable
$ psql -tAc "select n from (with inner_cte as (select 7 as n) select n from inner_cte) s"
7
```

## Is it slower?

For years the answer was yes, and deliberately so: before Postgres 12 every CTE was an optimization
fence, evaluated on its own and handed to the rest of the query as a finished result, which
prevented the planner from pushing a filter into it. People used that on purpose. They also tripped
over it constantly.

Since 12, a CTE that is referenced exactly once, is not recursive, and contains no volatile
functions or data modification is folded into the query that uses it. Which means this:

```console runnable
$ psql -tAq -c "explain (costs off) with high as (select * from emp where salary > 50000) select count(*) from high"
Aggregate
  ->  Seq Scan on emp
        Filter: (salary > '50000'::numeric)
```

and this:

```console runnable
$ psql -tAq -c "explain (costs off) select count(*) from (select * from emp where salary > 50000) high"
Aggregate
  ->  Seq Scan on emp
        Filter: (salary > '50000'::numeric)
```

are the same plan, node for node. No `CTE` node appears, because there is no CTE left by the time
the plan is built. Folding also lets conditions move across the boundary — here the outer `WHERE`
ends up inside the one scan, ANDed to the CTE's own filter:

```console runnable
$ psql -tAq -c "explain (costs off) with high as (select * from emp where salary > 50000) select name from high where dept = 'labs'"
Seq Scan on emp
  Filter: ((salary > '50000'::numeric) AND (dept = 'labs'::text))
```

Two references is a different matter. The CTE is then computed once and stored, because computing
it twice could be worse and, for anything non-trivial, would be:

```console runnable
$ psql -tAq -c "explain (costs off) with high as (select * from emp where salary > 50000) select (select count(*) from high) as n, (select max(salary) from high) as top"
Result
  CTE high
    ->  Seq Scan on emp
          Filter: (salary > '50000'::numeric)
  InitPlan 2
    ->  Aggregate
          ->  CTE Scan on high
  InitPlan 3
    ->  Aggregate
          ->  CTE Scan on high high_1
```

`CTE high` is where it is computed, and the two `CTE Scan` nodes are where the stored rows are read
back. With `ANALYZE` the storage shows up as well:

```console runnable
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) with high as (select * from emp where salary > 50000) select (select count(*) from high) as n, (select max(salary) from high) as top"
Result (actual rows=1.00 loops=1)
  CTE high
    ->  Seq Scan on emp (actual rows=5.00 loops=1)
          Filter: (salary > '50000'::numeric)
          Rows Removed by Filter: 3
  InitPlan 2
    ->  Aggregate (actual rows=1.00 loops=1)
          ->  CTE Scan on high (actual rows=5.00 loops=1)
                Storage: Memory  Maximum Storage: 17kB
  InitPlan 3
    ->  Aggregate (actual rows=1.00 loops=1)
          ->  CTE Scan on high high_1 (actual rows=5.00 loops=1)
                Storage: Memory  Maximum Storage: 17kB
```

The table is scanned once, five rows are kept in seventeen kilobytes of memory, and both aggregates
read that. `Storage: Memory` becomes `Storage: Disk` when the result outgrows `work_mem`, and that
is the number to watch on a CTE holding millions of rows.

The answer itself, for completeness:

```console runnable
$ psql -tA -F '|' -c "with high as (select * from emp where salary > 50000) select (select count(*) from high) as n, (select max(salary) from high) as top"
5|77000.00
```

One reference is not quite enough on its own. A volatile function in the CTE blocks the folding,
because evaluating it a different number of times could change the answer:

```console runnable
$ psql -tAq -c "explain (costs off) with r as (select id, random() as x from emp) select count(*) from r"
Aggregate
  CTE r
    ->  Seq Scan on emp
  ->  CTE Scan on r
```

```console runnable
$ psql -tAq -c "explain (costs off) with r as (select id, salary from emp) select count(*) from r"
Aggregate
  ->  Seq Scan on emp
```

Same single reference, same shape, and only the volatile one keeps its `CTE` node. Both decisions
can be overridden by hand with `MATERIALIZED` and `NOT MATERIALIZED`, which is the next lesson.

## The step nobody takes

A CTE that nothing references is not executed at all. The proof is to put something in it that
would certainly fail:

```console runnable
$ psql -tAc "with t as (select 1/0 as boom) select 'fine' as answer"
fine
```

Division by zero raises an error in Postgres, every time it is evaluated — and it is not evaluated
here. This is tidy for a `SELECT` and a trap for a CTE that writes: a data-modifying CTE is always
executed whether or not anything reads it, which is a rule worth keeping separate in your head.
That lesson comes later in this module.

## A CTE in front of a write

A plain `WITH` can precede an `UPDATE`, a `DELETE` or an `INSERT`, naming the rows the statement
should act on:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS scratch CASCADE" -c "CREATE TABLE scratch (id int, flag bool)" \
  -c "INSERT INTO scratch VALUES (1,false),(2,false),(3,false)"
$ psql -tAq -F '|' -c "with pick as (select id from scratch where id > 1) update scratch set flag = true where id in (select id from pick) returning id, flag"
2|t
3|t
```

The CTE here only selects. Putting the `UPDATE` itself inside the `WITH` is a different and more
powerful construct, with rules of its own about what each part sees.

## The other two engines

`WITH` is standard, and both other engines on this machine have it — SQLite since 3.8.3 and MySQL
since 8.0:

```console runnable
$ sqlite3 ":memory:" "create table e (name text, dept text, salary int); insert into e values ('ana','ops',52000),('bo','ops',41000),('cy','labs',77000); with high as (select name, salary from e where salary > 50000) select name, salary from high order by salary desc;"
cy|77000
ana|52000
```

```console runnable
$ mysql learner -N -B -e "drop table if exists me; create table me (name varchar(9), dept varchar(9), salary int); insert into me values ('ana','ops',52000),('bo','ops',41000),('cy','labs',77000); with high as (select name, salary from me where salary > 50000) select name, salary from high order by salary desc; drop table me;"
cy	77000
ana	52000
```

What differs is the optimizer's treatment, not the syntax. SQLite decides case by case whether to
flatten a CTE, MySQL materializes more eagerly, and neither has Postgres's explicit keywords for
saying which you want. See [[other-engines]] for the wider comparison.

```quiz
id: cte-what-with-does
question: "What does `WITH name AS (query)` create?"
options:
  - text: "A name for a query step, visible only inside the statement it is attached to"
    correct: true
  - text: "A temporary table that lives until the session ends"
  - text: "A view that later statements can also read"
  - text: "A materialized result stored on disk until it is dropped"
explain: "Nothing is created and nothing persists. The name is resolvable for the rest of that one statement, and gone afterwards — a second statement referring to it fails with relation does not exist."
```

```quiz
id: cte-forward-reference
question: "`with a as (select * from b), b as (select 1) select * from a` fails. Why?"
options:
  - text: "A CTE may only reference CTEs defined before it, unless WITH RECURSIVE is used"
    correct: true
  - text: "A CTE may not select from another CTE at all"
  - text: "The name b is reserved"
  - text: "Both CTEs must have explicit column lists"
explain: "Postgres reports relation b does not exist, then adds a DETAIL saying there is a WITH item named b that cannot be referenced from there, and a HINT offering WITH RECURSIVE or a re-ordering."
```

```quiz
id: cte-inlined-once
question: "In current Postgres, how does a non-recursive, side-effect-free CTE referenced exactly once appear in the plan?"
options:
  - text: "It does not appear at all — it is folded into the query that uses it, which plans identically to the same thing written as a subquery"
    correct: true
  - text: "As a CTE node with one CTE Scan above it"
  - text: "As a Materialize node"
  - text: "As a temporary table that is created and dropped"
explain: "Folding happened in Postgres 12. The practical consequence is that outer conditions can move into the CTE's scan, which the old optimization fence prevented."
```

```quiz
id: cte-two-references
question: "A plan shows `CTE high` once and `CTE Scan on high` twice, with `Storage: Memory  Maximum Storage: 17kB`. What happened?"
options:
  - text: "The CTE was referenced twice, so it was computed once and its rows kept in memory for both readers"
    correct: true
  - text: "The CTE was computed twice, once per reader"
  - text: "The planner chose to materialize a single-reference CTE for speed"
  - text: "The rows were written to a temporary table on disk"
explain: "More than one reference turns off the folding. Storage says where the stored rows went, and it reads Disk instead of Memory once the result outgrows work_mem."
```

```quiz
id: cte-volatile-blocks-folding
question: "Which of these stops a CTE referenced exactly once from being folded into its parent query?"
options:
  - text: "A volatile function such as random() inside it"
    correct: true
  - text: "An ORDER BY inside it"
  - text: "A column alias list after its name"
  - text: "Reading a table that the outer query also reads"
explain: "Folding may change how many times an expression is evaluated, which is only safe for stable and immutable functions. Recursion and data modification block it too."
```

```quiz
id: cte-unreferenced
question: "`with t as (select 1/0 as boom) select 'fine' as answer` returns fine rather than a division error. Why?"
options:
  - text: "Nothing references t, so the CTE is never executed"
    correct: true
  - text: "Division by zero returns null in a CTE"
  - text: "The error is raised but suppressed by the outer select"
  - text: "1/0 is folded to a constant at parse time"
explain: "An unreferenced SELECT CTE is dead code. A data-modifying CTE is the exception — it runs whether or not anything reads it."
```

```quiz
id: cte-shadowing
question: "A statement reads `with emp as (select 'nobody'::text as name) select * from emp`, and the database also has a table called emp. What is returned?"
options:
  - text: "The one row from the CTE, which hides the table for this statement"
    correct: true
  - text: "The table's rows, because a real table takes precedence"
  - text: "An error about an ambiguous name"
  - text: "Both, concatenated"
explain: "A CTE name shadows a table of the same name inside its statement. Legal, occasionally useful for testing against fabricated rows, and a good way to confuse the next reader."
```

```mistakes
- mistake: "Avoiding CTEs because they are an optimization fence"
  fix: "That has not been true by default since Postgres 12. A single-reference, side-effect-free CTE is folded into the parent query and plans identically to the equivalent subquery. Check the plan rather than the folklore."
- mistake: "Relying on a CTE as a fence without saying so"
  fix: "If a query depends on a step being evaluated once and separately, write MATERIALIZED. A query that silently gained a second reference, or lost one, changes plan shape without changing its text."
- mistake: "Referencing a CTE from a later statement"
  fix: "The name lives for one statement. Use a temporary table, or a view, when the result has to outlive the semicolon."
- mistake: "Writing CTEs in the order you thought of them"
  fix: "Each may read only the ones above it. A forward reference fails with a DETAIL saying the WITH item exists but cannot be referenced from there; re-order the items."
- mistake: "Assuming an ORDER BY inside a CTE fixes the order of the final result"
  fix: "Only an ORDER BY on the outermost query guarantees anything. An inner sort may survive because nothing reordered the rows, which is not the same as being promised."
- mistake: "Chaining ten CTEs because each one is readable on its own"
  fix: "Readability is the point, but every reference past the first materializes. Look at the plan for CTE Scan nodes and Storage lines before deciding that the clear version is also the cheap one."
- mistake: "Putting a side effect in a CTE and assuming it runs"
  fix: "A plain SELECT CTE that nothing references is never executed. If something must happen, it belongs in a data-modifying CTE, which always runs, or in its own statement."
```

## Practice

```task
id: cte-pipeline
title: "A pipeline of named steps"
goal: |
  In `/home/learner/lab/subqueries/cte`, the setup has created `score (id, student, subject,
  points)` with six rows — three students, two subjects each.

  1. Write `avg.txt`: `subject|average` for each subject, average rounded to two decimal places,
     in subject order.
  2. Write `above.txt`: `student|subject|points` for every score above its own subject's average,
     in id order. Compute the averages in a CTE and join back to the table.
  3. Write `totals.txt`: `student|total` for the students whose two scores add up to 140 or more,
     in student order, built as two CTEs — one that totals, one that filters.
  4. Write `weighted.txt`: `student|weighted` for every student, where a maths point counts double
     and an art point counts once, in student order. Put the weights in a CTE over a VALUES list
     with a column alias list, and join it.
folder: /home/learner/lab/subqueries/cte
setup: |
  mkdir -p /home/learner/lab/subqueries/cte
  rm -f /home/learner/lab/subqueries/cte/*.txt
  psql -q -c "DROP TABLE IF EXISTS score CASCADE" \
    -c "CREATE TABLE score (id int PRIMARY KEY, student text, subject text, points int)" \
    -c "INSERT INTO score VALUES (1,'ana','math',80),(2,'ana','art',60),(3,'bo','math',50),(4,'bo','art',72),(5,'cy','math',90),(6,'cy','art',63)"
  psql -q -c "ANALYZE score"
hints:
  - "WITH name AS (query) defines a step; several are separated by commas and each may read the ones before it."
  - "round takes a numeric and a count of decimal places; avg of an integer column is already numeric."
  - "A column alias list goes straight after the CTE name, as in w(subject, weight)."
checks:
  - name: "The average of each subject"
    run: cat /home/learner/lab/subqueries/cte/avg.txt
    expect: |
      art|65.00
      math|73.33
  - name: "The scores above their own subject average"
    run: cat /home/learner/lab/subqueries/cte/above.txt
    expect: |
      ana|math|80
      bo|art|72
      cy|math|90
  - name: "The students totalling 140 or more"
    run: cat /home/learner/lab/subqueries/cte/totals.txt
    expect: |
      ana|140
      cy|153
  - name: "Maths counted twice"
    run: cat /home/learner/lab/subqueries/cte/weighted.txt
    expect: |
      ana|220
      bo|172
      cy|243
solution: |
  cd /home/learner/lab/subqueries/cte
  psql -tA -F '|' -c "with per_subject as (select subject, avg(points) as a from score group by subject) select subject, round(a, 2) from per_subject order by subject" > avg.txt
  psql -tA -F '|' -c "with per_subject as (select subject, avg(points) as a from score group by subject) select s.student, s.subject, s.points from score s join per_subject p on p.subject = s.subject where s.points > p.a order by s.id" > above.txt
  psql -tA -F '|' -c "with per_student as (select student, sum(points) as total from score group by student), big as (select student, total from per_student where total >= 140) select * from big order by student" > totals.txt
  psql -tA -F '|' -c "with w(subject, weight) as (values ('math', 2), ('art', 1)) select s.student, sum(s.points * w.weight) from score s join w on w.subject = s.subject group by s.student order by s.student" > weighted.txt
  cat avg.txt above.txt totals.txt weighted.txt
```

```task
id: cte-scope-rules
title: "Four rules about where a name reaches"
goal: |
  In `/home/learner/lab/subqueries/ctescope`, the setup has created `t1 (n)` with three rows. Each
  answer below is one line in its own file, and three of them are counts of lines in an error
  message, so send stderr through the pipe as well.

  1. Write `forward.txt`: the number of lines mentioning `cannot be referenced` in the error
     from `with a as (select * from b), b as (select 1 as n) select * from a`.
  2. Write `dup.txt`: the number of lines mentioning `more than once` in the error from a
     statement that defines two CTEs both called t.
  3. Write `gone.txt`: the number of lines mentioning `does not exist` when a CTE defined in one
     statement is read by the next one. Use two `-c` options on a single psql call.
  4. Write `lazy.txt`: the one-word answer of a query whose CTE computes `1/0` and whose select
     list does not reference it. Have the select return the text fine.
folder: /home/learner/lab/subqueries/ctescope
setup: |
  mkdir -p /home/learner/lab/subqueries/ctescope
  rm -f /home/learner/lab/subqueries/ctescope/*.txt
  psql -q -c "DROP TABLE IF EXISTS t1 CASCADE" -c "CREATE TABLE t1 (n int)" \
    -c "INSERT INTO t1 VALUES (1),(2),(3)"
hints:
  - "psql writes errors to stderr, so a count needs 2>&1 before the pipe."
  - "grep -c counts matching lines rather than printing them."
  - "An unreferenced CTE is never executed, however badly it would fail if it were."
checks:
  - name: "The forward reference is explained"
    run: cat /home/learner/lab/subqueries/ctescope/forward.txt
    expect: "1"
  - name: "Two CTEs cannot share a name"
    run: cat /home/learner/lab/subqueries/ctescope/dup.txt
    expect: "1"
  - name: "The name does not survive the statement"
    run: cat /home/learner/lab/subqueries/ctescope/gone.txt
    expect: "1"
  - name: "The step nobody takes"
    run: cat /home/learner/lab/subqueries/ctescope/lazy.txt
    expect: "fine"
solution: |
  cd /home/learner/lab/subqueries/ctescope
  psql -c "with a as (select * from b), b as (select 1 as n) select * from a" 2>&1 | grep -c 'cannot be referenced' > forward.txt
  psql -c "with t as (select 1), t as (select 2) select * from t" 2>&1 | grep -c 'more than once' > dup.txt
  psql -c "with x as (select 1 as n) select * from x" -c "select * from x" 2>&1 | grep -c 'does not exist' > gone.txt
  psql -tAc "with t as (select 1/0 as boom) select 'fine' as answer" > lazy.txt
  cat forward.txt dup.txt gone.txt lazy.txt
```

```task
id: cte-folding
title: "Count the CTE nodes the planner leaves behind"
goal: |
  In `/home/learner/lab/subqueries/ctefold`, the setup has created `reading (id, sensor, v)` with
  200 rows. Every answer is one line, measured with `explain (costs off)` and `psql -tAq`.

  1. Write `once.txt`: the number of plan lines mentioning `CTE Scan` for a query whose CTE is
     referenced exactly once — a CTE selecting the rows with v above 100, counted by the outer
     query.
  2. Write `twice.txt`: the number of such lines when that same CTE is referenced twice, once for
     a count and once for a maximum.
  3. Write `same.txt`: the word `same`, printed only if the plan of the single-reference version
     is identical to the plan of the same query written with a subquery in the FROM clause instead
     of a CTE. Compare the two plans rather than reading them.
  4. Write `volatile.txt`: the number of `CTE Scan` lines when the single-reference CTE also
     selects `random()`.
folder: /home/learner/lab/subqueries/ctefold
setup: |
  mkdir -p /home/learner/lab/subqueries/ctefold
  rm -f /home/learner/lab/subqueries/ctefold/*.txt /home/learner/lab/subqueries/ctefold/*.plan
  psql -q -c "DROP TABLE IF EXISTS reading CASCADE" \
    -c "CREATE TABLE reading (id int PRIMARY KEY, sensor text, v int)" \
    -c "INSERT INTO reading SELECT g, 's' || (g % 4), g FROM generate_series(1, 200) g"
  psql -q -c "ANALYZE reading"
hints:
  - "A folded CTE leaves no trace in the plan, so the count can be zero."
  - "Two references mean one CTE node and one CTE Scan per reader."
  - "diff exits zero when two files are identical, which is enough to drive an echo."
checks:
  - name: "One reference is folded away"
    run: cat /home/learner/lab/subqueries/ctefold/once.txt
    expect: "0"
  - name: "Two references are stored and read back twice"
    run: cat /home/learner/lab/subqueries/ctefold/twice.txt
    expect: "2"
  - name: "The folded CTE plans exactly like the subquery"
    run: cat /home/learner/lab/subqueries/ctefold/same.txt
    expect: "same"
  - name: "A volatile function keeps its CTE node"
    run: cat /home/learner/lab/subqueries/ctefold/volatile.txt
    expect: "1"
solution: |
  cd /home/learner/lab/subqueries/ctefold
  psql -tAq -c "explain (costs off) with high as (select * from reading where v > 100) select count(*) from high" > once.plan
  grep -c 'CTE Scan' once.plan > once.txt
  psql -tAq -c "explain (costs off) with high as (select * from reading where v > 100) select (select count(*) from high) as n, (select max(v) from high) as top" | grep -c 'CTE Scan' > twice.txt
  psql -tAq -c "explain (costs off) select count(*) from (select * from reading where v > 100) high" > sub.plan
  diff -q once.plan sub.plan && echo same > same.txt
  psql -tAq -c "explain (costs off) with high as (select id, random() as r from reading where v > 100) select count(*) from high" | grep -c 'CTE Scan' > volatile.txt
  cat once.txt twice.txt same.txt volatile.txt
```
