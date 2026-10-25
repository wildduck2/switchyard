---
id: using-natural-and-on
title: "USING, NATURAL and ON"
summary: "Three ways to say the same join and the differences hiding behind them: ON spells out the comparison and leaves both key columns in the output, USING names the shared column and merges it into one, NATURAL names nothing and joins on every column the two tables happen to share. The duplicate column that stops a view being created, the merged key in an outer join that is never null when either side has a value, the column somebody adds in a migration that turns a working NATURAL JOIN into an empty result, and the NATURAL JOIN of two tables with nothing in common, which is a product."
minutes: 20
objectives:
  - Write the same join with ON, USING and NATURAL and say what each returns
  - Count the columns each form produces and explain the difference
  - Create a view over a join, and fix the duplicate-column error
  - Read the merged key of a USING outer join and know why it is never null
  - Show how adding a column changes what a NATURAL JOIN means
  - Explain why a NATURAL JOIN with no shared column is a product
sources:
  - title: "PostgreSQL joined tables"
    url: https://www.postgresql.org/docs/18/queries-table-expressions.html#QUERIES-JOIN
  - title: "PostgreSQL CREATE VIEW"
    url: https://www.postgresql.org/docs/18/sql-createview.html
resources:
  - title: "MySQL outer join simplification and NATURAL JOIN"
    url: https://dev.mysql.com/doc/refman/8.4/en/join.html
    kind: reference
    note: "MySQL's own note that NATURAL and USING joins are rewritten into equivalent ON joins before execution."
  - title: "SQLite query language, join constraints"
    url: https://www.sqlite.org/lang_select.html#jointypes
    kind: reference
    note: "Where USING and NATURAL are defined, including what SQLite does when the tables share no column."
---

Three ways to write the same join. They produce the same rows here, different column lists, and only one of them keeps meaning what you meant after somebody changes a table.

Two small tables, where only the key is shared:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS emp CASCADE" -c "DROP TABLE IF EXISTS dept CASCADE" \
  -c "CREATE TABLE emp (emp_id int primary key, name text, dept_id int)" \
  -c "CREATE TABLE dept (dept_id int primary key, label text)" \
  -c "INSERT INTO emp VALUES (1,'ana',10),(2,'bo',20),(3,'cy',10)" \
  -c "INSERT INTO dept VALUES (10,'ops'),(20,'labs')"
$ psql -q -c "ANALYZE emp" -c "ANALYZE dept"
$ psql -c "select * from emp order by emp_id" -c "select * from dept order by dept_id"
 emp_id | name | dept_id
--------+------+---------
      1 | ana  |      10
      2 | bo   |      20
      3 | cy   |      10
(3 rows)

 dept_id | label
---------+-------
      10 | ops
      20 | labs
(2 rows)
```

## The same rows, three column lists

```console runnable
$ psql -c "select * from emp e join dept d on e.dept_id = d.dept_id order by e.emp_id"
 emp_id | name | dept_id | dept_id | label
--------+------+---------+---------+-------
      1 | ana  |      10 |      10 | ops
      2 | bo   |      20 |      20 | labs
      3 | cy   |      10 |      10 | ops
(3 rows)
```

```console runnable
$ psql -c "select * from emp e join dept d using (dept_id) order by e.emp_id"
 dept_id | emp_id | name | label
---------+--------+------+-------
      10 |      1 | ana  | ops
      20 |      2 | bo   | labs
      10 |      3 | cy   | ops
(3 rows)
```

```console runnable
$ psql -c "select * from emp e natural join dept d order by e.emp_id"
 dept_id | emp_id | name | label
---------+--------+------+-------
      10 |      1 | ana  | ops
      20 |      2 | bo   | labs
      10 |      3 | cy   | ops
(3 rows)
```

Same three rows every time. The column lists differ:

- **`ON`** compares two named columns and leaves both in the output, so `dept_id` appears twice. Five columns.
- **`USING (dept_id)`** requires a column of that name in both tables, compares them, and **merges them into one**, which it puts first. Four columns.
- **`NATURAL JOIN`** takes `USING` and fills in the column list for you: every column name the two tables share. Four columns here, because `dept_id` is the only shared name.

A quick way to see a result's shape without reading any rows is to ask for none of them in CSV, which still prints the header:

```console runnable
$ psql --csv -c "select * from emp e join dept d on e.dept_id = d.dept_id limit 0"
emp_id,name,dept_id,dept_id,label
```

```console runnable
$ psql --csv -c "select * from emp e join dept d using (dept_id) limit 0"
dept_id,emp_id,name,label
```

Counting those fields gives five, four and four.

## The duplicate column is not always harmless

A duplicate column name is tolerated in a query result. It is not tolerated in anything that has to name its columns:

```console runnable
$ psql -c "create view v_on as select * from emp e join dept d on e.dept_id = d.dept_id"
ERROR:  column "dept_id" specified more than once
```

```console runnable
$ psql -c "create view v_using as select * from emp e join dept d using (dept_id)"
CREATE VIEW
```

The `USING` form builds a view straight away, because its merged key leaves one column of that name. The `ON` form has to be written out with an explicit select list first — which is what you should have done anyway. The same restriction applies to `CREATE TABLE AS` and to a `WITH` query someone later selects columns from by name, and [[views]] has the rest of the rules.

This is the practical argument for `USING` over `ON` when the key names match: it removes a duplicate you would otherwise have to clean up by hand.

Qualified names still work after `USING` — the merge adds a column, it does not take the originals away:

```console runnable
$ psql -c "select e.dept_id, d.dept_id from emp e join dept d using (dept_id) order by e.emp_id limit 2"
 dept_id | dept_id
---------+---------
      10 |      10
      20 |      20
(2 rows)
```

And `USING` only works when the names agree. When they do not, it says so rather than guessing:

```console runnable
$ psql -c "select * from emp e join dept d using (emp_id)"
ERROR:  column "emp_id" specified in USING clause does not exist in right table
```

That is the case for `ON`: keys with different names, keys compared with something other than `=`, and conditions that involve more than the keys.

## The merged key in an outer join

`USING` does more than hide a column. In an outer join the merged key is defined as the first non-null of the two, so it has a value wherever either side does:

```console runnable
$ psql -c "insert into dept values (30,'void')" -c "insert into emp values (4,'dee',40)"
INSERT 0 1
INSERT 0 1
```

```console runnable
$ psql -tA -F '|' -c "select dept_id, coalesce(e.emp_id::text,'-'), coalesce(d.label,'-') from emp e full join dept d using (dept_id) order by dept_id"
10|1|ops
10|3|ops
20|2|labs
30|-|void
40|4|-
```

Five rows: three matches, a department nobody is in, and an employee in a department that does not exist. Every one of them has a `dept_id`. Compare the two original columns, which are null exactly where their side did not match:

```console runnable
$ psql -tA -F '|' -c "select dept_id, coalesce(e.dept_id::text,'-'), coalesce(d.dept_id::text,'-') from emp e full join dept d using (dept_id) order by dept_id"
10|10|10
10|10|10
20|20|20
30|-|30
40|40|-
```

The merged `dept_id` is never null here while `e.dept_id` and `d.dept_id` each are, once:

```console runnable
$ psql -tA -F '|' -c "select (select count(*) from (select dept_id from emp e full join dept d using (dept_id)) x where x.dept_id is null), (select count(*) from emp e full join dept d on e.dept_id = d.dept_id where e.dept_id is null or d.dept_id is null)"
0|2
```

For a full join this is exactly what you want: one key column that identifies the row whichever side it came from, instead of two columns and a `coalesce` written by hand. It is also a trap if you were relying on a null key to tell you which side was missing — use the other table's primary key for that, as the outer-joins lesson did.

## The column somebody adds

Everything above is detail. This is the reason `NATURAL JOIN` is rare in code that has to keep working.

`NATURAL` does not name the columns it joins on. It joins on whatever names the two tables share **at the moment the query runs**. Suppose a migration renames `dept.label` to `dept.name`, which is a reasonable tidy-up:

```console runnable
$ psql -c "alter table dept rename column label to name"
ALTER TABLE
```

`emp` already has a column called `name`. Now the natural join matches on `dept_id` **and** `name`, and no employee is called `ops`:

```console runnable
$ psql -c "select * from emp e natural join dept d order by e.emp_id"
 name | dept_id | emp_id
------+---------+--------
(0 rows)
```

Zero rows, no error, and the output has three columns instead of four because two keys were merged:

```console runnable
$ psql --csv -c "select * from emp e natural join dept d limit 0"
name,dept_id,emp_id
```

The other two forms are untouched:

```console runnable
$ psql -tA -F '|' -c "select (select count(*) from emp e natural join dept d), (select count(*) from emp e join dept d using (dept_id)), (select count(*) from emp e join dept d on e.dept_id = d.dept_id)"
0|3|3
```

Nothing about the migration mentioned a join. Nothing in the query mentioned `name`. A report went empty, and the cause is in a different file written by a different person on a different day. That is the whole case against `NATURAL JOIN`, and it applies equally to a column being **added**: a new `created_at` on both tables joins on timestamps nobody intended to compare. [[migrations]] is where the discipline for this belongs, and the discipline cannot help a query that never said what it wanted.

The degenerate case is worse in the other direction. Two tables that share no column name at all:

```console runnable
$ psql -tA -c "select count(*) from emp natural join (values (1),(2)) as t(zzz)"
8
```

Eight, which is four times two: with no common columns there is nothing to join on, so a `NATURAL JOIN` is a cross join. A typo in a column name during a rename can therefore turn a three-row report into a product, which is the failure mode the last lesson described as an emergency.

Write `USING` when the names match and `ON` when they do not. `NATURAL` is worth knowing because you will read it, and worth avoiding because its meaning is stored somewhere other than the query.

## The other two engines

Both have all three forms, and both agree on the rows:

```console runnable
$ sqlite3 ":memory:" "create table e (eid int, name text, did int); create table d (did int, label text); insert into e values (1,'ana',10),(2,'bo',20),(3,'cy',10); insert into d values (10,'ops'),(20,'labs'); select count(*) from e natural join d; select count(*) from e join d using (did);"
3
3
```

```console runnable
$ mysql learner -N -B -e "create table e2 (eid int, name varchar(9), did int); create table d2 (did int, label varchar(9)); insert into e2 values (1,'ana',10),(2,'bo',20),(3,'cy',10); insert into d2 values (10,'ops'),(20,'labs'); select count(*) from e2 natural join d2; select count(*) from e2 join d2 using (did); drop table e2; drop table d2;"
3
3
```

They agree on the degenerate case too — a natural join of two tables with nothing in common returns the product in all three engines, with no warning anywhere:

```console runnable
$ sqlite3 ":memory:" "create table p (a int); create table q (b int); insert into p values (1),(2),(3); insert into q values (1),(2); select count(*) from p natural join q;"
6
```

```console runnable
$ mysql learner -N -B -e "create table p1 (a int); create table q1 (b int); insert into p1 values (1),(2),(3); insert into q1 values (1),(2); select count(*) from p1 natural join q1; drop table p1; drop table q1;"
6
```

[[other-engines]] keeps the rest of the list.

```quiz
id: using-column-counts
question: "`emp` has three columns and `dept` has two, sharing only `dept_id`. How many columns does each of ON, USING and NATURAL return from `select *`?"
options:
  - text: "Five, four and four — ON keeps both key columns, USING merges them into one, NATURAL does what USING would have done for the shared name"
    correct: true
  - text: "Five, five and four — USING keeps both columns but hides one from select *"
  - text: "Four, four and four — every join form deduplicates the key"
  - text: "Five, four and five — NATURAL adds a column recording which names it matched"
explain: "ON compares two columns and leaves both in place, so the key appears twice. USING merges the named column into a single one placed first. NATURAL is USING with the column list filled in from the shared names, which here is just the one."
```

```quiz
id: using-view-error
question: "`create view v as select * from emp e join dept d on e.dept_id = d.dept_id` fails with 'column dept_id specified more than once'. What are the two fixes?"
options:
  - text: "Write an explicit select list, or use USING (dept_id), which merges the key into one column"
    correct: true
  - text: "Add a column alias to the view's name, or create it as a materialized view"
  - text: "Use NATURAL JOIN, which is the only form a view accepts"
  - text: "Nothing — a view cannot be created over a join of two tables that share a column name"
explain: "A query result may have duplicate column names; a view must name each of its columns once. USING removes the duplicate at the source, and naming the columns you actually want removes it and documents the view at the same time."
```

```quiz
id: using-outer-key
question: "In `emp FULL JOIN dept USING (dept_id)`, the merged `dept_id` is never null, but `e.dept_id` and `d.dept_id` each are null for one row. Why?"
options:
  - text: "The merged column is defined as the first non-null of the two, so it has a value whenever either side does"
    correct: true
  - text: "The merged column is taken from the left table and defaults to zero"
  - text: "USING implies an inner join on the key, so unmatched rows are excluded"
  - text: "The merged column is null too; psql prints the key from whichever side matched"
explain: "That coalescing is the point of USING in an outer join: one key column that identifies the row whichever side produced it. If you need to know which side was missing, test that table's primary key, not the merged key."
```

```quiz
id: using-natural-breaks
question: "A `NATURAL JOIN` that returned three rows for a year starts returning none after a migration renames `dept.label` to `dept.name`. What happened?"
options:
  - text: "Both tables now have a column called name, so the join matches on dept_id and name together, and no employee is named after a department"
    correct: true
  - text: "The rename invalidated the join's cached plan and it must be recompiled"
  - text: "NATURAL JOIN caches the column list at creation and the rename broke it"
  - text: "The renamed column is now ambiguous, and PostgreSQL resolves the ambiguity by returning nothing"
explain: "NATURAL joins on whatever names the tables share when the query runs, so the set of join columns is stored in the schema rather than in the query. A rename or a new column on both sides silently changes what the query means, with no error to find."
```

```quiz
id: using-natural-nothing
question: "What does `a NATURAL JOIN b` return in PostgreSQL when the two tables share no column name?"
options:
  - text: "The full product, because there is nothing to join on"
    correct: true
  - text: "Zero rows, because no column could match"
  - text: "An error saying no common columns were found"
  - text: "The rows of a, with b's columns null"
explain: "A NATURAL JOIN with an empty set of shared names has an empty join condition, which is a cross join. A mistyped column name during a rename can therefore replace a small result with a product — the worst of the failure modes, because the query still looks correct."
```

```quiz
id: using-when-on
question: "When must the join be written with ON rather than USING?"
options:
  - text: "Whenever the key columns have different names, the comparison is not equality, or the condition involves more than the keys"
    correct: true
  - text: "Whenever the join is an outer join, since USING is inner only"
  - text: "Whenever more than two tables are joined"
  - text: "Whenever either table has a composite primary key"
explain: "USING is a shorthand for equality between same-named columns, and it accepts a list, so composite keys and outer joins are fine. Different names, a range or inequality test, or an extra condition all need ON."
```

```mistakes
- **Using `NATURAL JOIN` in code that ships.** Its join columns live in the schema, so a rename or a new column changes the query's meaning silently.
- **Assuming `NATURAL JOIN` with nothing in common is empty.** It is the product.
- **Creating a view over a `select *` join.** The duplicate key column is an error; merge it with `USING` or name the columns.
- **Testing the merged `USING` key for null in an outer join.** It coalesces, so it is null only when both sides are. Test the other table's primary key.
- **Reaching for `USING` when the names differ.** It fails rather than guessing, which is correct; the answer is `ON`.
- **Letting `select *` across a join into an application.** Two columns called `dept_id` resolve by position, and a client that reads by name gets whichever it gets.
- **Thinking `USING` restricts you to one column.** It takes a list, which is how composite keys are joined.
```

## Practice

```task
id: using-three-spellings
title: "Three spellings of one join"
goal: |
  In `/home/learner/lab/joins/spellings`, the setup has created `emp (emp_id, name, dept_id)` with
  three rows and `dept (dept_id, label)` with two.

  1. Write `cols.txt`: one line, `a|b|c`, the number of columns `select *` returns from the `ON`
     form, the `USING (dept_id)` form and the `NATURAL JOIN` form. A CSV header from a query with
     `limit 0` names them without printing a row.
  2. Write `rows.txt`: one line, `a|b|c`, the row count of each of those three forms.
  3. Write `report.txt`: one line per employee, `emp_id|name|dept`, from the `USING` form, ordered
     by employee id.
  4. Write `nocommon.txt`: the number of rows a natural join of `emp` to the derived table
     `(values (1),(2)) as t(zzz)` returns.
folder: /home/learner/lab/joins/spellings
setup: |
  mkdir -p /home/learner/lab/joins/spellings
  rm -f /home/learner/lab/joins/spellings/*.txt
  psql -q -c "DROP VIEW IF EXISTS v_using" \
    -c "DROP TABLE IF EXISTS emp CASCADE" \
    -c "DROP TABLE IF EXISTS dept CASCADE" \
    -c "CREATE TABLE dept (dept_id int primary key, label text)" \
    -c "CREATE TABLE emp (emp_id int primary key, name text, dept_id int)" \
    -c "INSERT INTO dept VALUES (10,'ops'),(20,'labs')" \
    -c "INSERT INTO emp VALUES (1,'ana',10),(2,'bo',20),(3,'cy',10)"
hints:
  - "`psql --csv -c '… limit 0'` prints the header and no rows; `awk -F, '{print NF}'` counts the fields."
  - "The ON form leaves both key columns in place; the other two merge them."
  - "A natural join of tables with no shared column name has nothing to join on."
checks:
  - name: "Five columns, then four, then four"
    run: cat /home/learner/lab/joins/spellings/cols.txt
    expect: "5|4|4"
  - name: "The same three rows each time"
    run: cat /home/learner/lab/joins/spellings/rows.txt
    expect: "3|3|3"
  - name: "Each employee with a department"
    run: cat /home/learner/lab/joins/spellings/report.txt
    expect: |
      1|ana|ops
      2|bo|labs
      3|cy|ops
  - name: "Nothing in common is a product"
    run: cat /home/learner/lab/joins/spellings/nocommon.txt
    expect: "6"
solution: |
  cd /home/learner/lab/joins/spellings
  A=$(psql --csv -c "select * from emp e join dept d on e.dept_id = d.dept_id limit 0" | head -1 | awk -F, '{print NF}')
  B=$(psql --csv -c "select * from emp e join dept d using (dept_id) limit 0" | head -1 | awk -F, '{print NF}')
  C=$(psql --csv -c "select * from emp e natural join dept d limit 0" | head -1 | awk -F, '{print NF}')
  echo "$A|$B|$C" > cols.txt
  psql -tA -F '|' -c "select (select count(*) from emp e join dept d on e.dept_id = d.dept_id), (select count(*) from emp e join dept d using (dept_id)), (select count(*) from emp e natural join dept d)" > rows.txt
  psql -tA -F '|' -c "select e.emp_id, e.name, d.label from emp e join dept d using (dept_id) order by e.emp_id" > report.txt
  psql -tA -c "select count(*) from emp natural join (values (1),(2)) as t(zzz)" > nocommon.txt
```

```task
id: using-the-added-column
title: "The column somebody renamed"
goal: |
  In `/home/learner/lab/joins/renamed`, the setup has created the same `emp` and `dept`. A
  migration is about to rename `dept.label` to `dept.name`, which `emp` already has.

  1. Write `before.txt`: the row count of `emp NATURAL JOIN dept` as the tables stand.
  2. Rename the column, then write `after.txt`: the row count of the same natural join.
  3. Write `stable.txt`: one line, `a|b`, the row counts of the `USING (dept_id)` and `ON` forms
     after the rename.
  4. Write `shape.txt`: the CSV header of the natural join after the rename, from a query with
     `limit 0`.
folder: /home/learner/lab/joins/renamed
setup: |
  mkdir -p /home/learner/lab/joins/renamed
  rm -f /home/learner/lab/joins/renamed/*.txt
  psql -q -c "DROP TABLE IF EXISTS emp CASCADE" \
    -c "DROP TABLE IF EXISTS dept CASCADE" \
    -c "CREATE TABLE dept (dept_id int primary key, label text)" \
    -c "CREATE TABLE emp (emp_id int primary key, name text, dept_id int)" \
    -c "INSERT INTO dept VALUES (10,'ops'),(20,'labs')" \
    -c "INSERT INTO emp VALUES (1,'ana',10),(2,'bo',20),(3,'cy',10)"
hints:
  - "`alter table dept rename column label to name` is the migration."
  - "Nothing errors; the natural join simply starts matching on two columns."
  - "The header of the natural join loses a field, because two keys were merged instead of one."
checks:
  - name: "Three rows while only the key is shared"
    run: cat /home/learner/lab/joins/renamed/before.txt
    expect: "3"
  - name: "None once a second name is shared"
    run: cat /home/learner/lab/joins/renamed/after.txt
    expect: "0"
  - name: "The two explicit forms are untouched"
    run: cat /home/learner/lab/joins/renamed/stable.txt
    expect: "3|3"
  - name: "Two merged keys, three columns"
    run: cat /home/learner/lab/joins/renamed/shape.txt
    expect: "name,dept_id,emp_id"
solution: |
  cd /home/learner/lab/joins/renamed
  psql -tA -c "select count(*) from emp e natural join dept d" > before.txt
  psql -q -c "alter table dept rename column label to name"
  psql -tA -c "select count(*) from emp e natural join dept d" > after.txt
  psql -tA -F '|' -c "select (select count(*) from emp e join dept d using (dept_id)), (select count(*) from emp e join dept d on e.dept_id = d.dept_id)" > stable.txt
  psql --csv -c "select * from emp e natural join dept d limit 0" | head -1 > shape.txt
```

```task
id: using-the-merged-key
title: "The key an outer join merges"
goal: |
  In `/home/learner/lab/joins/merged`, the setup has created `emp (emp_id, name, dept_id)` with
  four rows — one of whom is in a department that does not exist — and `dept (dept_id, name)` with
  three, one of which has nobody in it.

  1. Write `full.txt`: one line per row of `emp FULL JOIN dept USING (dept_id)`, as
     `dept_id|emp_id|name`, writing `-` for a missing employee id or department name, ordered by
     `dept_id`.
  2. Write `sides.txt`: one line per row of the same join, as `dept_id|e_dept|d_dept`, showing the
     merged key beside each table's own `dept_id`, with `-` for a null, ordered by `dept_id`.
  3. Write `keys.txt`: one line, `a|b`, the number of rows whose merged `dept_id` is null, and the
     number of rows of the `ON` form of the same full join where either table's `dept_id` is null.
  4. Write `err.txt`: the number of lines reporting that a column named in a `USING` clause does
     not exist, from joining `emp` to `dept` using `emp_id`.
folder: /home/learner/lab/joins/merged
setup: |
  mkdir -p /home/learner/lab/joins/merged
  rm -f /home/learner/lab/joins/merged/*.txt
  psql -q -c "DROP TABLE IF EXISTS emp CASCADE" \
    -c "DROP TABLE IF EXISTS dept CASCADE" \
    -c "CREATE TABLE dept (dept_id int primary key, name text)" \
    -c "CREATE TABLE emp (emp_id int primary key, name text, dept_id int)" \
    -c "INSERT INTO dept VALUES (10,'ops'),(20,'labs'),(30,'void')" \
    -c "INSERT INTO emp VALUES (1,'ana',10),(2,'bo',20),(3,'cy',10),(4,'dee',40)"
hints:
  - "`coalesce(e.emp_id::text,'-')` needs the cast, because coalesce wants one type."
  - "The merged key is the first non-null of the two, so it has a value wherever either side does."
  - "Redirect stderr with `2>&1` and count with `grep -c 'does not exist'`."
checks:
  - name: "Every row has a department id"
    run: cat /home/learner/lab/joins/merged/full.txt
    expect: |
      10|1|ops
      10|3|ops
      20|2|labs
      30|-|void
      40|4|-
  - name: "The merged key beside the two it came from"
    run: cat /home/learner/lab/joins/merged/sides.txt
    expect: |
      10|10|10
      10|10|10
      20|20|20
      30|-|30
      40|40|-
  - name: "Never null merged, twice null unmerged"
    run: cat /home/learner/lab/joins/merged/keys.txt
    expect: "0|2"
  - name: "USING refuses a name the other table lacks"
    run: cat /home/learner/lab/joins/merged/err.txt
    expect: "1"
solution: |
  cd /home/learner/lab/joins/merged
  psql -tA -F '|' -c "select dept_id, coalesce(e.emp_id::text,'-'), coalesce(d.name,'-') from emp e full join dept d using (dept_id) order by dept_id" > full.txt
  psql -tA -F '|' -c "select dept_id, coalesce(e.dept_id::text,'-'), coalesce(d.dept_id::text,'-') from emp e full join dept d using (dept_id) order by dept_id" > sides.txt
  psql -tA -F '|' -c "select (select count(*) from (select dept_id from emp e full join dept d using (dept_id)) x where x.dept_id is null), (select count(*) from emp e full join dept d on e.dept_id = d.dept_id where e.dept_id is null or d.dept_id is null)" > keys.txt
  psql -c "select * from emp e join dept d using (emp_id)" 2>&1 | grep -c 'does not exist' > err.txt
```
