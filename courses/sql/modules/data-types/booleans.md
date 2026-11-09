---
id: booleans
title: Booleans
summary: "A one-byte type with twelve accepted spellings and three states, the IS TRUE family that flattens the third one, what an index on a boolean is worth and when a partial index is worth more, and the two engines that have no boolean at all."
minutes: 30
objectives:
  - Write a boolean literal in each of the forms the server accepts
  - Use a boolean column directly in WHERE, without comparing it to true
  - Distinguish NOT active from active IS NOT TRUE on a nullable column
  - Aggregate booleans with bool_and, bool_or and a FILTER clause
  - Decide when an index on a boolean column earns its space
  - Read the integers the other two engines store instead
sources:
  - title: "PostgreSQL boolean type"
    url: https://www.postgresql.org/docs/18/datatype-boolean.html
  - title: "PostgreSQL comparison functions and operators"
    url: https://www.postgresql.org/docs/18/functions-comparison.html
  - title: "PostgreSQL partial indexes"
    url: https://www.postgresql.org/docs/18/indexes-partial.html
resources:
  - title: "PostgreSQL aggregate functions"
    url: https://www.postgresql.org/docs/18/functions-aggregate.html
    kind: reference
    note: "Where bool_and, bool_or, every and the FILTER clause are defined, with the rule that aggregates skip nulls."
---

## One byte, three states

```console runnable
$ psql -tAc "SELECT pg_column_size(true), pg_typeof(true), true, false, NULL::boolean IS NULL"
1|boolean|t|f|t
```

One byte, and `psql` prints the two values as `t` and `f`. The third state is the null that every type has, and in a boolean column it is the one that causes trouble, because a reader's instinct is that a flag is either on or off.

The input is generous:

```console runnable
$ psql -tAc "SELECT 'true'::boolean, 't'::boolean, 'yes'::boolean, 'on'::boolean, '1'::boolean, 'y'::boolean"
t|t|t|t|t|t
```

```console runnable
$ psql -tAc "SELECT 'false'::boolean, 'f'::boolean, 'no'::boolean, 'off'::boolean, '0'::boolean, 'n'::boolean"
f|f|f|f|f|f
```

Twelve spellings, two values, and the leading characters are enough: `tr`, `ye`, `on` and `1` are all true. Anything else is not:

```console runnable
$ psql -c "SELECT '2'::boolean"
ERROR:  invalid input syntax for type boolean: "2"
LINE 1: SELECT '2'::boolean
               ^
```

The string `2` is rejected, and the integer 2 is not:

```console runnable
$ psql -tAc "SELECT true::int, false::int, 1::boolean, 0::boolean, 2::boolean"
1|0|t|f|t
```

Casting an integer to a boolean is zero or not-zero, as in C, and casting the other way gives 1 or 0. Casting to text gives the long spelling, which is worth knowing because it is not what `psql` displays:

```console runnable
$ psql -tAc "SELECT (1 = 1)::text, 'yes'::boolean::text, true::varchar"
true|true|true
```

So a boolean written into a text column or a JSON document says `true`, while the same value in a query result shows as `t`. The `t` is a display convention of the client, not the value.

## The third state, in a WHERE clause

```console runnable
$ psql -q -c "CREATE TABLE flags (id int, active boolean)" -c "INSERT INTO flags VALUES (1,true),(2,false),(3,NULL)"
```

```console runnable
$ psql -tAc "SELECT id, active, active IS TRUE, active IS NOT TRUE, active IS NOT FALSE, active IS NULL FROM flags ORDER BY id"
1|t|t|f|t|f
2|f|f|t|f|f
3||f|t|t|t
```

Read row 3. The column is null, so `IS TRUE` is false and `IS NOT TRUE` is true, and both of those are plain booleans with no third state of their own. That is the whole point of the `IS` family: it collapses three states into two, and it is the only way to write a predicate about a boolean that cannot itself come out null.

The difference shows up in a count:

```console runnable
$ psql -tAc "SELECT count(*) FROM flags WHERE active"
1
```

```console runnable
$ psql -tAc "SELECT count(*) FROM flags WHERE NOT active"
1
```

```console runnable
$ psql -tAc "SELECT count(*) FROM flags WHERE active IS NOT TRUE"
2
```

One row is active, one row is explicitly not active, and two rows are not active as far as anyone asking the question cares. The first two counts do not add up to three, and that is correct: `WHERE` keeps rows where the predicate is true, and for row 3 both predicates are null. If the column can be null, `NOT active` is almost never the predicate you meant.

Note also that a boolean column goes straight into `WHERE` with nothing around it. `WHERE active = true` works and is three words longer; `WHERE active IS TRUE` works and says something slightly different, which only matters for a column that can be null. [[filtering-in-depth]] has the full three-valued truth table, and here is the part of it that catches people:

```console runnable
$ psql -tAc "SELECT true AND NULL, false AND NULL, true OR NULL, false OR NULL, NOT NULL"
|f|t||
```

`false AND NULL` is false and `true OR NULL` is true, because in those two cases the unknown cannot change the answer. The other three are unknown, and print as empty.

## Aggregating booleans

```console runnable
$ psql -tAc "SELECT bool_and(active), bool_or(active), bool_and(active) FILTER (WHERE id < 3), count(*) FILTER (WHERE active) FROM flags"
f|t|f|1
```

`bool_and` is true when every non-null value is true, `bool_or` when any is, and both skip nulls the way every aggregate does. `FILTER` restricts which rows reach one aggregate without touching the others, and `count(*) FILTER (WHERE active)` is the idiomatic way to count the true rows beside other totals in one pass. There is a standard alias:

```console runnable
$ psql -tAc "SELECT every(active), count(active), count(*) FROM flags"
f|2|3
```

`every` is `bool_and` under the name the SQL standard gives it. The two counts differ by the null, because `count(column)` counts non-null values and `count(*)` counts rows. Grouping puts all three states in view:

```console runnable
$ psql -tAc "SELECT active, count(*) FROM flags GROUP BY active ORDER BY active"
f|1
t|1
|1
```

False sorts before true, and the null sorts last, which is the default for ascending order. Three groups, which is the shape to expect whenever a report groups by a nullable flag.

## What an index on a boolean is worth

A boolean has two values, so an index on one is useful exactly when the value you are looking for is rare. Here is a table where it is:

```console runnable
$ psql -q -c "CREATE TABLE evts (id int, active boolean)" -c "INSERT INTO evts SELECT g, g % 1000 = 0 FROM generate_series(1,100000) g" -c "CREATE INDEX evts_active ON evts (active)" -c "ANALYZE evts"
```

A hundred thousand rows, of which a hundred are active:

```console runnable
$ psql -c "EXPLAIN (COSTS OFF) SELECT count(*) FROM evts WHERE active"
                   QUERY PLAN                    
-------------------------------------------------
 Aggregate
   ->  Index Only Scan using evts_active on evts
         Index Cond: (active = true)
(3 rows)
```

The planner used it, and it rewrote the bare column into `active = true` for the index condition. The other direction is hopeless:

```console runnable
$ psql -c "EXPLAIN (COSTS OFF) SELECT count(*) FROM evts WHERE NOT active"
          QUERY PLAN          
------------------------------
 Aggregate
   ->  Seq Scan on evts
         Filter: (NOT active)
(3 rows)
```

Reading an index to find 99.9 percent of a table is slower than reading the table, so it reads the table. That means the index is earning its keep for one of the two queries, while storing an entry for every row:

```console runnable
$ psql -tAc "SELECT pg_size_pretty(pg_relation_size('evts_active'))"
696 kB
```

A partial index says so out loud:

```console runnable
$ psql -q -c "DROP INDEX evts_active" -c "CREATE INDEX evts_part ON evts (id) WHERE active" -c "ANALYZE evts"
```

```console runnable
$ psql -c "EXPLAIN (COSTS OFF) SELECT count(*) FROM evts WHERE active"
                  QUERY PLAN                   
-----------------------------------------------
 Aggregate
   ->  Index Only Scan using evts_part on evts
(2 rows)
```

```console runnable
$ psql -tAc "SELECT pg_size_pretty(pg_relation_size('evts_part')), count(*) FROM evts WHERE active"
16 kB|100
```

Forty times smaller, and the plan has no index condition at all, because every entry in the index is a row the predicate wants. The index column is `id` rather than `active`, since the `WHERE active` in the definition has already said what every entry has in common. This is the right shape for the usual flag: a few rows that are interesting among many that are not, like a work queue of unprocessed items. [[indexes]] returns to partial indexes properly.

## The other two engines

```console runnable
$ sqlite3 ":memory:" "CREATE TABLE t (a boolean); INSERT INTO t VALUES (true),(false),(NULL); SELECT a, typeof(a) FROM t; SELECT 1=1, true, false;"
1|integer
0|integer
|null
1|1|0
```

SQLite has no boolean type. It accepts the word in a declaration and in a literal, and stores 1 and 0 as integers, so the type of the column is whatever happened to go in it. Anything that reads the column has to know that 1 means true.

MySQL is the same underneath, with a name for it:

```console runnable
$ mysql learner -N -B -e "DROP TABLE IF EXISTS mb; CREATE TABLE mb (a boolean); INSERT INTO mb VALUES (true),(false); SELECT a FROM mb; SELECT true, false, 2 IS TRUE, 'x' IS TRUE; SHOW COLUMNS FROM mb"
1
0
1	0	1	0
a	tinyint(1)	YES		NULL	
```

`BOOLEAN` there is a synonym for `tinyint(1)`, as the last line shows, and `TRUE` and `FALSE` are synonyms for 1 and 0. It does have the `IS TRUE` operator, and it applies it to anything: `2 IS TRUE` is true because 2 is not zero, and the string `x` is not true because it converts to zero. A column declared boolean can therefore hold 42, and some client libraries will hand that back as a number while others coerce it.

```quiz
id: bool-not-versus-is-not-true
question: A nullable boolean column has one true row, one false row and one null row. How many rows match NOT active, and how many match active IS NOT TRUE?
options:
  - text: One and two, because NOT applied to a null is null and WHERE keeps only rows where the predicate is true
    correct: true
  - Two and two, because NOT treats a null as false
  - One and one, because the two predicates mean the same thing
  - Two and one, because IS NOT TRUE excludes the null
explain: The IS family collapses three states into two, so its result is never null. On a nullable column, NOT active silently drops the null rows from both sides of the question.
```

```quiz
id: bool-input-spellings
question: Which of these is rejected?
options:
  - text: "The string 2, with invalid input syntax for type boolean"
    correct: true
  - "The string on"
  - "The string y"
  - "The integer 2"
explain: Twelve string spellings are accepted, and a leading tr, ye, on or 1 is enough. An integer cast is zero or not-zero, so 2 as a number is true while 2 as a string is an error.
```

```quiz
id: bool-count-filter
question: What does count(*) FILTER (WHERE active) give that count(active) does not?
options:
  - text: The number of rows where the flag is true, where count(active) gives the number of rows where it is not null
    correct: true
  - Nothing; they are two spellings of the same thing
  - A count that includes the null rows
  - A count per group rather than a total
explain: count of a column counts non-null values, true and false alike. FILTER restricts which rows reach one aggregate, so several differently filtered counts can share a single scan.
```

```quiz
id: bool-partial-index
question: Why is a partial index on WHERE active smaller and better than a plain index on the column?
options:
  - text: It holds entries only for the rows the predicate wants, so there is no index condition left to check and no space spent on the common value
    correct: true
  - Because a partial index is compressed
  - Because an index on a boolean column cannot be used at all
  - Because it stores the boolean once rather than per row
explain: A plain index on the column is used for the rare value and ignored for the common one, while storing an entry for every row. The partial index stores the rare rows only.
```

```mistakes
- **Writing NOT flag on a nullable column.** The null rows match neither flag nor NOT flag. Use IS NOT TRUE, or make the column NOT NULL.
- **Comparing to true.** WHERE active is the same predicate as WHERE active = true, and shorter.
- **Expecting the text form to be t.** Casting to text gives true and false; the single letters are a psql display convention.
- **Assuming a boolean cannot be null.** It can, unless the column says NOT NULL, and a default of false is usually what was meant.
- **Indexing a boolean column whose values are evenly split.** The planner will read the table instead, and the index is pure overhead.
- **Treating the other engines' boolean as a boolean.** It is an integer there, and a column declared boolean in MySQL can hold 42.
- **Forgetting that aggregates skip nulls.** bool_and over a column of nulls is null, not true.
```

## Practice

```task
id: bool-the-twelve-spellings
title: Twelve spellings and one refusal
goal: |
  The button below empties the working folder. No table is needed.

  Write three files, as bare lines:

  - `true.txt`: one line, pipe separated, the boolean value of the six strings `true`, `t`, `yes`, `on`, `1` and `y`, in that order.
  - `ints.txt`: one line, pipe separated: `true` cast to an integer, `false` cast to an integer, and the integers 0, 1 and 2 cast to boolean, in that order.
  - `refused.txt`: the first line of what the server says when the string `2` is cast to boolean.
folder: /home/learner/lab/data-types/bools
setup: |
  mkdir -p /home/learner/lab/data-types/bools
  rm -f /home/learner/lab/data-types/bools/*.txt
hints:
  - 'A string cast to boolean looks at the leading characters, so tr, ye, on and 1 are all enough.'
  - 'An integer cast to boolean is zero or not-zero.'
  - 'The error goes to standard error, so the redirection has to take both streams.'
checks:
  - name: All six strings are true
    run: cd /home/learner/lab/data-types/bools && test -s true.txt && cat true.txt
    expect: "t|t|t|t|t|t"
  - name: The casts to and from integers go both ways
    run: cd /home/learner/lab/data-types/bools && test -s ints.txt && cat ints.txt
    expect: "1|0|f|t|t"
  - name: The string two is not a boolean
    run: cd /home/learner/lab/data-types/bools && test -s refused.txt && head -1 refused.txt
    expect: 'ERROR:  invalid input syntax for type boolean: "2"'
solution: |
  cd ~/lab/data-types/bools
  psql -tAc "SELECT 'true'::boolean, 't'::boolean, 'yes'::boolean, 'on'::boolean, '1'::boolean, 'y'::boolean" > true.txt
  psql -tAc "SELECT true::int, false::int, 0::boolean, 1::boolean, 2::boolean" > ints.txt
  psql -c "SELECT '2'::boolean" > refused.txt 2>&1
  cat true.txt ints.txt refused.txt
```

```task
id: bool-the-third-state
title: The row that matches neither side
goal: |
  The button below empties a second folder and creates `jobs (id int, done boolean)` holding four rows: ids 1 and 2 are done, id 3 is not, and id 4 is null.

  - `counts.txt`: one line, pipe separated, the number of rows matching `done`, matching `NOT done`, and matching `done IS NOT TRUE`, in that order.
  - `states.txt`: for every row, `id|done IS TRUE|done IS NOT TRUE|done IS NULL`, in id order.
  - `aggs.txt`: one line, pipe separated: `bool_and` of the column, `bool_or` of it, the count of the column and the count of rows.
folder: /home/learner/lab/data-types/three-states
setup: |
  mkdir -p /home/learner/lab/data-types/three-states
  rm -f /home/learner/lab/data-types/three-states/*.txt
  psql -q -c "DROP TABLE IF EXISTS jobs CASCADE" \
    -c "CREATE TABLE jobs (id int, done boolean)" \
    -c "INSERT INTO jobs VALUES (1,true),(2,true),(3,false),(4,NULL)"
hints:
  - 'A WHERE clause keeps a row only when the predicate is true, so a null predicate drops the row from both sides of a question.'
  - 'The IS family never answers null, which is what makes it safe on a nullable column.'
  - 'An aggregate skips nulls, and count of a column counts the values that are not null.'
checks:
  - name: The three counts do not add up the way they look as if they should
    run: cd /home/learner/lab/data-types/three-states && test -s counts.txt && cat counts.txt
    expect: "2|1|2"
  - name: The null row is false to IS TRUE and true to IS NOT TRUE
    run: cd /home/learner/lab/data-types/three-states && test -s states.txt && cat states.txt
    expect: |
      1|t|f|f
      2|t|f|f
      3|f|t|f
      4|f|t|t
  - name: The aggregates skip the null
    run: cd /home/learner/lab/data-types/three-states && test -s aggs.txt && cat aggs.txt
    expect: "f|t|3|4"
solution: |
  cd ~/lab/data-types/three-states
  psql -tAc "SELECT (SELECT count(*) FROM jobs WHERE done), (SELECT count(*) FROM jobs WHERE NOT done), (SELECT count(*) FROM jobs WHERE done IS NOT TRUE)" > counts.txt
  psql -tAc "SELECT id, done IS TRUE, done IS NOT TRUE, done IS NULL FROM jobs ORDER BY id" > states.txt
  psql -tAc "SELECT bool_and(done), bool_or(done), count(done), count(*) FROM jobs" > aggs.txt
  cat counts.txt states.txt aggs.txt
```

```task
id: bool-the-index-that-fits
title: The index that holds only the rows you want
goal: |
  The button below empties a third folder and creates `queue (id int, pending boolean)` with fifty thousand rows, of which every five hundredth is pending.

  - Create a plain index on `pending`, and write `plain.txt`: one line, the number of lines in the plan of `SELECT count(*) FROM queue WHERE pending` that mention an index scan over that index.
  - `nots.txt`: one line, the number of lines in the plan of `SELECT count(*) FROM queue WHERE NOT pending` that mention any index at all.
  - Drop that index and create a partial index on `id` that covers only the pending rows, named `queue_part`.
  - `part.txt`: one line, pipe separated: the number of lines in the plan of the first query that mention `queue_part`, the number of lines in it that mention an index condition, and whether the partial index is smaller than one twentieth of the table.
  - `hits.txt`: one line, the number of pending rows.
folder: /home/learner/lab/data-types/queue
setup: |
  mkdir -p /home/learner/lab/data-types/queue
  rm -f /home/learner/lab/data-types/queue/*.txt
  psql -q -c "DROP TABLE IF EXISTS queue CASCADE" \
    -c "CREATE TABLE queue (id int, pending boolean)" \
    -c "INSERT INTO queue SELECT g, g % 500 = 0 FROM generate_series(1,50000) g" \
    -c "ANALYZE queue"
hints:
  - 'EXPLAIN with the COSTS OFF option prints a plan with no numbers in it, which is what grep and wc can count lines of.'
  - 'A partial index is written CREATE INDEX name ON table (column) WHERE predicate, and the indexed column is the one the query needs rather than the flag.'
  - 'ANALYZE after creating an index gives the planner current statistics to choose with.'
checks:
  - name: The plain index is used for the rare value
    run: cd /home/learner/lab/data-types/queue && test -s plain.txt && cat plain.txt
    expect: "1"
  - name: No index is used for the common value
    run: cd /home/learner/lab/data-types/queue && test -s nots.txt && cat nots.txt
    expect: "0"
  - name: The partial index needs no condition and is a fraction of the size
    run: cd /home/learner/lab/data-types/queue && test -s part.txt && cat part.txt
    expect: "1|0|t"
  - name: The rows are the hundred the arithmetic predicts
    run: cd /home/learner/lab/data-types/queue && test -s hits.txt && test "$(cat hits.txt)" = "$(psql -tAc "SELECT count(*) FROM queue WHERE pending")" && cat hits.txt
    expect: "100"
solution: |
  cd ~/lab/data-types/queue
  psql -q -c "CREATE INDEX queue_pending ON queue (pending)" -c "ANALYZE queue"
  psql -tAc "EXPLAIN (COSTS OFF) SELECT count(*) FROM queue WHERE pending" | grep -c "Index Only Scan using queue_pending" > plain.txt
  psql -tAc "EXPLAIN (COSTS OFF) SELECT count(*) FROM queue WHERE NOT pending" | grep -c "Index" > nots.txt
  psql -q -c "DROP INDEX queue_pending" -c "CREATE INDEX queue_part ON queue (id) WHERE pending" -c "ANALYZE queue"
  plan=$(psql -tAc "EXPLAIN (COSTS OFF) SELECT count(*) FROM queue WHERE pending")
  a=$(echo "$plan" | grep -c queue_part)
  b=$(echo "$plan" | grep -c "Index Cond")
  c=$(psql -tAc "SELECT pg_relation_size('queue_part') < pg_relation_size('queue') / 20")
  echo "$a|$b|$c" > part.txt
  psql -tAc "SELECT count(*) FROM queue WHERE pending" > hits.txt
  cat plain.txt nots.txt part.txt hits.txt
```
