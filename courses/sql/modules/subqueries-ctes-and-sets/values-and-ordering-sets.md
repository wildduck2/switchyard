---
id: values-and-ordering-sets
title: "VALUES lists and ordering sets"
summary: "A VALUES list as a table written inside the query, the column names it invents and the ones you give it, how its column types are resolved and what makes it refuse a row, the decode join and the Values Scan node it plans to, the bulk UPDATE and INSERT that read from a list, and then the ordering of a set operation: a tag column per branch, nulls first or last, OFFSET and FETCH FIRST, the expression ORDER BY that is refused and its two fixes, and a custom order supplied by a list."
minutes: 25
objectives:
  - Write a VALUES list as a query and as a table in a FROM clause
  - Name a VALUES list's columns and know what they are called when you do not
  - Explain how its column types are resolved, and read the two errors it raises
  - Join a table against a VALUES list to decode codes, and read the Values Scan node
  - Update and insert many rows from one VALUES list
  - Order a set operation by a tag column, by an ordinal, and with nulls first or last
  - Impose a custom order on a result with a VALUES list or array_position
sources:
  - title: "PostgreSQL VALUES lists"
    url: https://www.postgresql.org/docs/18/queries-values.html
  - title: "PostgreSQL sorting rows"
    url: https://www.postgresql.org/docs/18/queries-order.html
resources:
  - title: "PostgreSQL SELECT, LIMIT and OFFSET"
    url: https://www.postgresql.org/docs/18/sql-select.html
    kind: reference
---

A `VALUES` list is a table written out in the query. You have used it after `INSERT` since the
beginning; it is the same construct, and it works anywhere a table can appear — in a `FROM` clause,
as a branch of a `UNION`, as the right-hand side of an `IN`, as the source of an `UPDATE`. It is how
you get a handful of rows into a query without creating anything.

The second half of this lesson is the other thing you do at the end of a composed query: order it.
A set operation's `ORDER BY` has rules of its own, and a `VALUES` list turns out to be the neatest
way to impose an order that is not alphabetical or numeric.

## A table written in the query

On its own, `VALUES` is already a complete query:

```console runnable
$ psql -c "values (1,'bolt'),(2,'nut'),(3,'washer')"
 column1 | column2 
---------+---------
       1 | bolt
       2 | nut
       3 | washer
(3 rows)
```

No `SELECT` needed, and the columns are called `column1`, `column2` and so on, because nothing in
the statement gave them names. In a `FROM` clause you can, with an alias that names the table and
its columns at once:

```console runnable
$ psql -c "select * from (values (1,'bolt'),(2,'nut')) as part (id, name)"
 id | name 
----+------
  1 | bolt
  2 | nut
(2 rows)
```

That is the form to learn: `(values ...) as name (col, col)`. From there on it behaves like a table
with two columns, and the rest of the query cannot tell the difference.

A single row with a single column is legal and occasionally useful as a one-value query:

```console runnable
$ psql -tAc "values (42)"
42
```

The entries are expressions, not just literals, so a list can compute:

```console runnable
$ psql -c "values (1, upper('bolt'), 2 * 3), (2, upper('nut'), 4 + 1)"
 column1 | column2 | column3 
---------+---------+---------
       1 | BOLT    |       6
       2 | NUT     |       5
(2 rows)
```

## What a list will and will not accept

Every row must be the same length:

```console runnable
$ psql -c "values (1,'a'),(2)"
ERROR:  VALUES lists must all be the same length
LINE 1: values (1,'a'),(2)
                        ^
```

Each column gets one type, resolved across all the rows the same way a `UNION`'s columns are — the
wider type wins, not the first one:

```console runnable
$ psql -c "select pg_typeof(column1) from (values (1),(2.5)) v limit 1"
 pg_typeof 
-----------
 numeric
(1 row)
$ psql -c "select pg_typeof(column1) from (values (1),(2)) v limit 1"
 pg_typeof 
-----------
 integer
(1 row)
```

A quoted literal has no type of its own, so it is coerced to whatever the other rows settled on —
and that is where a mixed column fails:

```console runnable
$ psql -c "values (1),('x')"
ERROR:  invalid input syntax for type integer: "x"
LINE 1: values (1),('x')
                    ^
```

The error is a coercion failure, not a type mismatch: `1` made the column an integer and `x` is not
one. When every entry in a column is a quoted literal, nothing fixes the type and the column comes
out as `text`:

```console runnable
$ psql -c "select pg_typeof(column1) from (values ('a'),('b')) v limit 1"
 pg_typeof 
-----------
 text
(1 row)
```

So put a cast on the first row when you need something else — one cast is enough, and the rest of
the column follows it:

```console runnable
$ psql -c "select pg_typeof(column1) from (values ('2026-01-01'::date),('2026-02-01')) v limit 1"
 pg_typeof 
-----------
 date
(1 row)
```

The list is not a set: duplicates stay, and the rows come back in the order you wrote them, which is
true in practice and promised nowhere.

```console runnable
$ psql -tAq -c "values (2),(1),(2)"
2
1
2
$ psql -tAq -c "select distinct column1 from (values (2),(1),(2)) v order by 1"
1
2
```

An empty list is not a thing:

```console runnable
$ psql -c "values ()"
ERROR:  syntax error at or near ")"
LINE 1: values ()
                ^
```

`ORDER BY`, `LIMIT` and `OFFSET` all work on a bare `VALUES` query, with the invented column names
as the sort keys or an ordinal:

```console runnable
$ psql -c "values (3,'c'),(1,'a'),(2,'b') order by 1 limit 2 offset 1"
 column1 | column2 
---------+---------
       2 | b
       3 | c
(2 rows)
```

## Joining against a list

The common use is decoding: a table stores a short code and the labels live in the query rather
than in a lookup table.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS ticket CASCADE" \
  -c "CREATE TABLE ticket (id int, status char(1))" \
  -c "INSERT INTO ticket VALUES (1,'o'),(2,'c'),(3,'o'),(4,'p')"
$ psql -c "select t.id, s.label from ticket t join (values ('o','open'),('c','closed'),('p','pending')) as s (code, label) on s.code = t.status order by t.id"
 id |  label  
----+---------
  1 | open
  2 | closed
  3 | open
  4 | pending
(4 rows)
```

An inner join quietly drops a row whose code is not in the list, which is the trap. A left join
reports it instead:

```console runnable
$ psql -q -c "INSERT INTO ticket VALUES (5,'x')"
$ psql -c "select t.id, s.label from ticket t left join (values ('o','open'),('c','closed'),('p','pending')) as s (code, label) on s.code = t.status order by t.id"
 id |  label  
----+---------
  1 | open
  2 | closed
  3 | open
  4 | pending
  5 | 
(5 rows)
```

In the plan the list appears as a `Values Scan` over a relation Postgres calls `*VALUES*`:

```console runnable
$ psql -tAq -c "explain (costs off) select * from (values (1,'bolt'),(2,'nut')) as part (id, name)"
Values Scan on "*VALUES*"
$ psql -tAq -c "explain (costs off) select t.id, s.label from ticket t join (values ('o','open'),('c','closed'),('p','pending')) as s (code, label) on s.code = t.status"
Hash Join
  Hash Cond: ((t.status)::text = "*VALUES*".column1)
  ->  Seq Scan on ticket t
  ->  Hash
        ->  Values Scan on "*VALUES*"
```

As a filter, a list and an array answer the same question with different plans:

```console runnable
$ psql -tAq -c "select id from ticket where status in (select code from (values ('o'),('p')) v (code)) order by id"
1
3
4
$ psql -tAq -c "explain (costs off) select id from ticket where status in (select code from (values ('o'),('p')) v (code))"
Hash Semi Join
  Hash Cond: ((ticket.status)::text = "*VALUES*".column1)
  ->  Seq Scan on ticket
  ->  Hash
        ->  Values Scan on "*VALUES*"
$ psql -tAq -c "select id from ticket where status = any (array['o','p']) order by id"
1
3
4
$ psql -tAq -c "explain (costs off) select id from ticket where status = any (array['o','p'])"
Seq Scan on ticket
  Filter: ((status)::text = ANY ('{o,p}'::text[]))
```

The array is a scalar expression the filter evaluates per row; the list is a relation the planner
joins to. For a filter alone the array is simpler and can drive an index; the list is what you want
as soon as the extra columns matter — a label to display, a priority to sort by, a replacement
value to write.

A list can also stand on the right of a row-valued `IN`, which compares two columns at once — the
list's rows are the pairs you will accept:

```console runnable
$ psql -tAq -c "select id from ticket where (id, status) in (values (2,'c'),(3,'x')) order by id"
2
$ psql -tAq -c "explain (costs off) select id from ticket where (id, status) in (values (2,'c'),(3,'x'))"
Hash Semi Join
  Hash Cond: ((ticket.id = "*VALUES*".column1) AND ((ticket.status)::text = "*VALUES*".column2))
  ->  Seq Scan on ticket
  ->  Hash
        ->  Values Scan on "*VALUES*"
```

Ticket 3 is not in state `x`, so only one row comes back, and the plan shows the two columns being
compared as one condition.

## Writing from a list

`UPDATE ... FROM` turns a list into a bulk update: one statement, one row per change, no `CASE`
pyramid.

```console runnable
$ psql -c "update ticket t set status = v.new_status from (values (1,'c'),(3,'p')) as v (id, new_status) where v.id = t.id"
UPDATE 2
$ psql -tA -F '|' -c "select id, status from ticket order by id"
1|c
2|c
3|p
4|p
5|x
```

`INSERT` can read one too, through a `SELECT`, which is how you insert computed rows or rows whose
columns you want to name:

```console runnable
$ psql -c "insert into ticket (id, status) select * from (values (6,'o'),(7,'c')) as v (id, status)"
INSERT 0 2
$ psql -tAc "select count(*) from ticket"
7
```

And a `WITH` clause takes the same list with its column names in front, which reads better when the
list is used twice:

```console runnable
$ psql -c "with s (code, label) as (values ('o','open'),('c','closed')) select t.id, s.label from ticket t join s on s.code = t.status order by t.id limit 3"
 id | label  
----+--------
  1 | closed
  2 | closed
  6 | open
(3 rows)
```

## Ordering a set operation

Two tables to combine, with a null in one of them:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS site CASCADE" -c "DROP TABLE IF EXISTS depot CASCADE" \
  -c "CREATE TABLE site (name text, kind text)" -c "CREATE TABLE depot (name text, kind text)" \
  -c "INSERT INTO site VALUES ('oslo','shop'),('riga','shop'),('lima',null)" \
  -c "INSERT INTO depot VALUES ('quito','store'),('oslo','shop')"
$ psql -q -c "ANALYZE site" -c "ANALYZE depot"
$ psql -c "select * from site"
 name | kind 
------+------
 oslo | shop
 riga | shop
 lima | 
(3 rows)
$ psql -c "select * from depot"
 name  | kind  
-------+-------
 quito | store
 oslo  | shop
(2 rows)
```

The rule from the previous two lessons still holds: a trailing `ORDER BY` applies to the whole
statement and may name only output columns or their ordinals. The useful consequence is that a
column you add to every branch becomes a sort key — so a tag saying which branch a row came from
gives you a grouped listing:

```console runnable
$ psql -c "select 'site' as src, name from site union all select 'depot', name from depot order by src, name"
  src  | name  
-------+-------
 depot | oslo
 depot | quito
 site  | lima
 site  | oslo
 site  | riga
(5 rows)
$ psql -c "select 1 as src, name from site union all select 2, name from depot order by src, name"
 src | name  
-----+-------
   1 | lima
   1 | oslo
   1 | riga
   2 | oslo
   2 | quito
(5 rows)
```

The number version puts the branches in the order you chose rather than in the alphabetical order of
their names, which is usually what you wanted.

`NULLS FIRST` and `NULLS LAST` work here as anywhere else:

```console runnable
$ psql -c "select name, kind from site union all select name, kind from depot order by kind nulls first"
 name  | kind  
-------+-------
 lima  | 
 oslo  | shop
 riga  | shop
 oslo  | shop
 quito | store
(5 rows)
$ psql -c "select name, kind from site union all select name, kind from depot order by kind nulls last"
 name  | kind  
-------+-------
 oslo  | shop
 riga  | shop
 oslo  | shop
 quito | store
 lima  | 
(5 rows)
```

So do `OFFSET` and the spelled-out `FETCH FIRST`, both attached to the statement:

```console runnable
$ psql -c "select name from site union all select name from depot order by name offset 1 fetch first 2 rows only"
 name 
------
 oslo
 oslo
(2 rows)
```

Sorting by an expression is the one thing the clause refuses, and the hint names both ways around
it:

```console runnable
$ psql -c "select name from site union select name from depot order by length(name)"
ERROR:  invalid UNION/INTERSECT/EXCEPT ORDER BY clause
LINE 1: ...e from site union select name from depot order by length(nam...
                                                             ^
DETAIL:  Only result column names can be used, not expressions or functions.
HINT:  Add the expression/function to every SELECT, or move the UNION into a FROM clause.
```

Move it into a `FROM` clause:

```console runnable
$ psql -c "select name from (select name from site union select name from depot) s order by length(name), name"
 name  
-------
 lima
 oslo
 riga
 quito
(4 rows)
```

Or add the expression to every branch and sort by its name, which also lets you show it:

```console runnable
$ psql -c "select name, length(name) as n from site union select name, length(name) from depot order by n, name"
 name  | n 
-------+---
 lima  | 4
 oslo  | 4
 riga  | 4
 quito | 5
(4 rows)
```

## An order that is neither alphabetical nor numeric

`shop` before `store` is alphabetical by luck. When the order you want is a list someone handed you,
join against that list and sort by its position column:

```console runnable
$ psql -c "select s.name, s.kind from site s left join (values ('shop',1),('store',2)) as ord (kind, pos) on ord.kind = s.kind order by ord.pos nulls last, s.name"
 name | kind 
------+------
 oslo | shop
 riga | shop
 lima | 
(3 rows)
```

A left join keeps the rows whose value is not in the list, and `nulls last` puts them at the end
instead of letting them disappear. The same idea in one expression, with no join, is
`array_position`:

```console runnable
$ psql -c "select name, kind from site order by array_position(array['store','shop'], kind) nulls first, name"
 name | kind 
------+------
 lima | 
 oslo | shop
 riga | shop
(3 rows)
```

Both work on a set operation too, once the union is inside a `FROM` clause — which is the shape to
reach for when the required order is a list of keys:

```console runnable
$ psql -c "select u.name from (select name from site union select name from depot) u join (values ('quito',1),('oslo',2),('riga',3),('lima',4)) as ord (name, pos) on ord.name = u.name order by ord.pos"
 name  
-------
 quito
 oslo
 riga
 lima
(4 rows)
$ psql -tAq -c "explain (costs off) select u.name from (select name from site union select name from depot) u join (values ('quito',1),('oslo',2),('riga',3),('lima',4)) as ord (name, pos) on ord.name = u.name order by ord.pos"
Sort
  Sort Key: "*VALUES*".column2
  ->  Hash Join
        Hash Cond: ("*VALUES*".column1 = site.name)
        ->  Values Scan on "*VALUES*"
        ->  Hash
              ->  HashAggregate
                    Group Key: site.name
                    ->  Append
                          ->  Seq Scan on site
                          ->  Seq Scan on depot
```

The whole union was hashed and the four-row list drove the join. Note that an inner join here also
*filters* — a name not in the list would be dropped — so use a left join if the list is only meant
to order.

## How a list scales

A list joined to a large table is hashed once and probed per row, which is as cheap as the array
form up to the point where the list is long enough to matter:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS big CASCADE" -c "CREATE TABLE big (n int, tag text)" \
  -c "INSERT INTO big SELECT g, 't' || (g % 7) FROM generate_series(1,20000) g"
$ psql -q -c "VACUUM ANALYZE big"
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select count(*) from big b join (values ('t1'),('t3'),('t5')) as w (tag) on w.tag = b.tag"
Aggregate (actual rows=1.00 loops=1)
  ->  Hash Join (actual rows=8572.00 loops=1)
        Hash Cond: (b.tag = "*VALUES*".column1)
        ->  Seq Scan on big b (actual rows=20000.00 loops=1)
        ->  Hash (actual rows=3.00 loops=1)
              Buckets: 1024  Batches: 1  Memory Usage: 9kB
              ->  Values Scan on "*VALUES*" (actual rows=3.00 loops=1)
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select count(*) from big b where b.tag = any (array['t1','t3','t5'])"
Aggregate (actual rows=1.00 loops=1)
  ->  Seq Scan on big b (actual rows=8572.00 loops=1)
        Filter: (tag = ANY ('{t1,t3,t5}'::text[]))
        Rows Removed by Filter: 11428
$ psql -tA -F '|' -c "select (select count(*) from big b join (values ('t1'),('t3'),('t5')) as w (tag) on w.tag = b.tag), (select count(*) from big b where b.tag = any (array['t1','t3','t5']))"
8572|8572
```

9kB of hash table for three rows, against a filter that evaluates an array membership test 20000
times. Both read the table once; neither is a problem. The reason to prefer one is what you need
from the list, not its cost at this size.

## TABLE as shorthand

While you are writing set operations, this abbreviation saves a `select *`:

```console runnable
$ psql -c "table site"
 name | kind 
------+------
 oslo | shop
 riga | shop
 lima | 
(3 rows)
$ psql -c "table site union table depot order by name"
 name  | kind  
-------+-------
 lima  | 
 oslo  | shop
 quito | store
 riga  | shop
(4 rows)
```

`TABLE x` is exactly `SELECT * FROM x`, and like `VALUES` it is a query in its own right, so it can
be a branch of a set operation.

## The other two engines

SQLite has `VALUES` as a query and in a `FROM` clause, spelled the same way:

```console runnable
$ sqlite3 ":memory:" "select * from (values (1,'a'),(2,'b'));"
1|a
2|b
$ sqlite3 ":memory:" "values (1,'a'),(2,'b');"
1|a
2|b
```

MySQL spells each row with the word `ROW`, and rejects the parenthesised form:

```console runnable
$ mysql learner -N -B -e "values row(1,'a'), row(2,'b');"
1	a
2	b
$ mysql learner -N -B -e "select * from (values row(1,'a'), row(2,'b')) as t;"
1	a
2	b
$ mysql learner -N -B -e "select * from (values (1,'a')) as t;"
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near '(1,'a')) as t' at line 1
```

Both of them, like Postgres, accept `TABLE` as the shorthand for a whole table:

```console runnable
$ mysql learner -N -B -e "drop table if exists tt; create table tt (x int); insert into tt values (1),(2); table tt; drop table tt;"
1
2
```

[[other-engines]] has the rest of the comparison.

```quiz
id: vo-column-names
question: "What are the columns of `values (1,'bolt'),(2,'nut')` called when nothing names them?"
options:
  - text: "column1 and column2"
    correct: true
  - text: "col1 and col2"
  - text: "They have no names and cannot be referenced"
  - text: "v1 and v2"
explain: "Give them names with an alias that lists them: (values ...) as part (id, name). In a WITH clause the names go after the CTE's name instead."
```

```quiz
id: vo-types
question: "Why does `values (1),('x')` fail, and with what kind of error?"
options:
  - text: "The column resolved to integer from the first row, and x cannot be coerced to an integer — it is an input-syntax error"
    correct: true
  - text: "A VALUES list may hold only one type per statement"
  - text: "The rows have different lengths"
  - text: "Quoted literals are not allowed in a VALUES list"
explain: "Each column gets one type resolved over all the rows, exactly as a UNION's columns do. A quoted literal has no type of its own, so it is coerced to whatever the other entries decided — and here it cannot be."
```

```quiz
id: vo-decode-join
question: "You join a table to a VALUES list of status codes to get labels. A row has a code the list does not contain. What happens?"
options:
  - text: "An inner join drops the row; a left join keeps it with a null label"
    correct: true
  - text: "The join raises an error naming the missing code"
  - text: "The row comes back with an empty string label"
  - text: "The row is kept, since a VALUES list never filters"
explain: "This is the usual bug in the decode pattern: a quiet row loss. Write the left join when the list is a convenience rather than a constraint."
```

```quiz
id: vo-plan-node
question: "What does a VALUES list look like in a plan?"
options:
  - text: "A Values Scan on a relation named *VALUES*, usually on the build side of a Hash Join"
    correct: true
  - text: "A Function Scan"
  - text: "A Result node with no children"
  - text: "It is folded into the other side's filter and does not appear"
explain: "Seeing Values Scan in a plan is how you confirm the list was treated as a relation. An array in a filter shows up instead as = ANY (...) on a scan node."
```

```quiz
id: vo-bulk-update
question: "Which statement updates several rows to several different values at once?"
options:
  - text: "UPDATE t SET col = v.col FROM (VALUES (1,'a'),(2,'b')) AS v (id, col) WHERE v.id = t.id"
    correct: true
  - text: "UPDATE t SET col = VALUES (1,'a'),(2,'b')"
  - text: "UPDATE t SET (id, col) = ((1,'a'),(2,'b'))"
  - text: "Only one UPDATE per value is possible"
explain: "The list joins to the table in the FROM clause and supplies both the key to match and the value to write. Rows whose key is absent from the list are untouched."
```

```quiz
id: vo-order-branch-tag
question: "How do you list a UNION ALL's rows grouped by which branch they came from?"
options:
  - text: "Add a constant column to every branch and order by it — a number if you want to choose the group order"
    correct: true
  - text: "Order by the branch's table name"
  - text: "It is impossible once the rows are combined"
  - text: "Order by the ordinal 0, which means the branch index"
explain: "After the branches are combined nothing records where a row came from, so the tag has to be selected. Ordering by a text tag sorts the groups alphabetically; ordering by 1, 2, 3 puts them in your order."
```

```quiz
id: vo-order-expression
question: "`select name from a union select name from b order by length(name)` is refused. What are the two documented fixes?"
options:
  - text: "Add length(name) to every branch and order by its output name, or move the union into a FROM clause and order outside it"
    correct: true
  - text: "Order by the ordinal instead, or add an index on length(name)"
  - text: "Use UNION ALL, which allows expressions in ORDER BY"
  - text: "Wrap length(name) in a CASE expression"
explain: "The HINT in the error message names both. UNION ALL is refused for the same reason: the restriction is on the set operation, not on the duplicate removal."
```

```mistakes
- mistake: "Referring to a VALUES list's columns as col1 and col2"
  fix: "They are column1, column2, and so on. Name them yourself with an alias list: (values ...) as t (a, b)."
- mistake: "Mixing a quoted literal into a numeric VALUES column"
  fix: "The column resolves to one type over all rows and the literal is coerced into it. Cast the first entry if you meant a different type."
- mistake: "Decoding codes with an inner join to a VALUES list"
  fix: "Any row whose code is missing from the list vanishes. Use a left join, and show the null so the gap is visible."
- mistake: "Relying on a VALUES list coming back in the order it was written"
  fix: "It does today and is not promised. Add a position column to the list and order by it."
- mistake: "Using a VALUES list to order a result, and losing rows to the join"
  fix: "A join against the ordering list filters as well as orders. Make it a left join with NULLS LAST if the list is incomplete."
- mistake: "Ordering a set operation by an expression"
  fix: "Only output column names and ordinals are accepted. Select the expression in every branch, or wrap the whole statement in a subquery."
- mistake: "Writing a CASE pyramid to update many rows to many values"
  fix: "UPDATE ... FROM (VALUES ...) AS v (key, value) WHERE v.key = t.key is one statement, one line per change, and shows the data as data."
```

## Practice

```task
id: vo-decode-with-a-list
title: "A lookup table that lives in the query"
goal: |
  In `/home/learner/lab/subqueries/vo`, the setup has created `job (id int, state char(1))` with
  five rows, one of which has a state no list below mentions.

  1. Write `labels.txt`: `id|label` for every job whose state is one of `q`, `r`, `d`, decoded
     through a VALUES list of `('q','queued'),('r','running'),('d','done')`, ordered by id.
  2. Write `all.txt`: `id|label` for every job, keeping the unmapped one with an empty label,
     ordered by id.
  3. Write `missing.txt`: one line, the state that is not in the list.
  4. Write `node.txt`: one line, the number of `Values Scan` nodes in the plan of the decode join,
     from `explain (costs off)`.
folder: /home/learner/lab/subqueries/vo
setup: |
  mkdir -p /home/learner/lab/subqueries/vo
  rm -f /home/learner/lab/subqueries/vo/*.txt
  psql -q -c "DROP TABLE IF EXISTS job CASCADE" \
    -c "CREATE TABLE job (id int, state char(1))" \
    -c "INSERT INTO job VALUES (1,'q'),(2,'r'),(3,'d'),(4,'q'),(5,'z')"
hints:
  - "A list in a FROM clause takes an alias that names the table and its columns: (values ...) as s (code, label)."
  - "An inner join drops the unmapped row; a left join keeps it with a null label."
  - "With -tA a null prints as an empty string, which is what the second file wants."
checks:
  - name: "The decoded jobs"
    run: cat /home/learner/lab/subqueries/vo/labels.txt
    expect: |
      1|queued
      2|running
      3|done
      4|queued
  - name: "Every job, including the unmapped one"
    run: cat /home/learner/lab/subqueries/vo/all.txt
    expect: |
      1|queued
      2|running
      3|done
      4|queued
      5|
  - name: "The state the list does not cover"
    run: cat /home/learner/lab/subqueries/vo/missing.txt
    expect: "z"
  - name: "The list is a relation in the plan"
    run: cat /home/learner/lab/subqueries/vo/node.txt
    expect: "1"
solution: |
  cd /home/learner/lab/subqueries/vo
  psql -tA -F '|' -c "select j.id, s.label from job j join (values ('q','queued'),('r','running'),('d','done')) as s (code, label) on s.code = j.state order by j.id" > labels.txt
  psql -tA -F '|' -c "select j.id, s.label from job j left join (values ('q','queued'),('r','running'),('d','done')) as s (code, label) on s.code = j.state order by j.id" > all.txt
  psql -tAc "select j.state from job j left join (values ('q'),('r'),('d')) as s (code) on s.code = j.state where s.code is null" > missing.txt
  psql -tAq -c "explain (costs off) select j.id, s.label from job j join (values ('q','queued'),('r','running'),('d','done')) as s (code, label) on s.code = j.state" | grep -c 'Values Scan' > node.txt
  cat labels.txt all.txt missing.txt node.txt
```

```task
id: vo-write-from-a-list
title: "Many rows, many values, one statement"
goal: |
  In `/home/learner/lab/subqueries/vowrite`, the setup has created `job (id int, state char(1))`
  with five rows, all in state `q`.

  1. Set jobs 2 and 4 to `r` and job 5 to `d` with a single UPDATE that reads a VALUES list, and
     write `updated.txt`: one line, the number of rows it changed — count them with a RETURNING
     clause rather than reading the command tag.
  2. Write `after.txt`: `id|state` for every job, ordered by id.
  3. Add jobs 6 and 7 in states `q` and `d` with a single INSERT that reads a VALUES list through a
     SELECT, and write `count.txt`: one line, the number of rows in the table afterwards.
  4. Write `per_state.txt`: `state|count` for the table, ordered by state.
folder: /home/learner/lab/subqueries/vowrite
setup: |
  mkdir -p /home/learner/lab/subqueries/vowrite
  rm -f /home/learner/lab/subqueries/vowrite/*.txt
  psql -q -c "DROP TABLE IF EXISTS job CASCADE" \
    -c "CREATE TABLE job (id int, state char(1))" \
    -c "INSERT INTO job VALUES (1,'q'),(2,'q'),(3,'q'),(4,'q'),(5,'q')"
hints:
  - "UPDATE t SET col = v.col FROM (VALUES ...) AS v (key, col) WHERE v.key = t.key."
  - "A data-modifying CTE with RETURNING can be counted by the statement around it."
  - "INSERT INTO t (a, b) SELECT * FROM (VALUES ...) AS v (a, b)."
checks:
  - name: "Three rows changed"
    run: cat /home/learner/lab/subqueries/vowrite/updated.txt
    expect: "3"
  - name: "The table after the update"
    run: cat /home/learner/lab/subqueries/vowrite/after.txt
    expect: |
      1|q
      2|r
      3|q
      4|r
      5|d
  - name: "Two rows added"
    run: cat /home/learner/lab/subqueries/vowrite/count.txt
    expect: "7"
  - name: "The states afterwards"
    run: cat /home/learner/lab/subqueries/vowrite/per_state.txt
    expect: |
      d|2
      q|3
      r|2
solution: |
  cd /home/learner/lab/subqueries/vowrite
  psql -tAc "with u as (update job t set state = v.s from (values (2,'r'),(4,'r'),(5,'d')) as v (id, s) where v.id = t.id returning t.id) select count(*) from u" > updated.txt
  psql -tA -F '|' -c "select id, state from job order by id" > after.txt
  psql -q -c "insert into job (id, state) select * from (values (6,'q'),(7,'d')) as v (id, state)"
  psql -tAc "select count(*) from job" > count.txt
  psql -tA -F '|' -c "select state, count(*) from job group by state order by state" > per_state.txt
  cat updated.txt after.txt count.txt per_state.txt
```

```task
id: vo-order-a-set
title: "Order a combined result four ways"
goal: |
  In `/home/learner/lab/subqueries/voorder`, the setup has created `site (name, kind)` and
  `depot (name, kind)`, with one name in both tables and one null kind.

  1. Write `tagged.txt`: `src|name` for every row of both tables stacked, where `src` is `1` for
     `site` and `2` for `depot`, ordered so that all the site rows come first and the names are
     sorted inside each group.
  2. Write `bylen.txt`: `name` for the distinct names of both tables, ordered by the length of the
     name and then the name itself. The ORDER BY cannot hold an expression, so use one of the two
     fixes the error's HINT suggests.
  3. Write `nulls.txt`: `name|kind` for both tables stacked, ordered by kind with the nulls last
     and the names breaking ties.
  4. Write `given.txt`: `name` for the distinct names of both tables in the order
     `quito, oslo, riga, lima`, taken from a VALUES list of positions.
folder: /home/learner/lab/subqueries/voorder
setup: |
  mkdir -p /home/learner/lab/subqueries/voorder
  rm -f /home/learner/lab/subqueries/voorder/*.txt
  psql -q -c "DROP TABLE IF EXISTS site CASCADE" -c "DROP TABLE IF EXISTS depot CASCADE" \
    -c "CREATE TABLE site (name text, kind text)" -c "CREATE TABLE depot (name text, kind text)" \
    -c "INSERT INTO site VALUES ('oslo','shop'),('riga','shop'),('lima',null)" \
    -c "INSERT INTO depot VALUES ('quito','store'),('oslo','shop')"
hints:
  - "A constant column selected in every branch can be ordered by; a number lets you choose the group order."
  - "Either add the expression to every branch under a name, or wrap the whole set operation in a FROM clause."
  - "Join the union to a VALUES list of (name, position) and order by the position."
checks:
  - name: "Grouped by branch"
    run: cat /home/learner/lab/subqueries/voorder/tagged.txt
    expect: |
      1|lima
      1|oslo
      1|riga
      2|oslo
      2|quito
  - name: "Ordered by a length the ORDER BY may not mention"
    run: cat /home/learner/lab/subqueries/voorder/bylen.txt
    expect: |
      lima
      oslo
      riga
      quito
  - name: "Nulls at the end"
    run: cat /home/learner/lab/subqueries/voorder/nulls.txt
    expect: |
      oslo|shop
      oslo|shop
      riga|shop
      quito|store
      lima|
  - name: "The order someone handed you"
    run: cat /home/learner/lab/subqueries/voorder/given.txt
    expect: |
      quito
      oslo
      riga
      lima
solution: |
  cd /home/learner/lab/subqueries/voorder
  psql -tA -F '|' -c "select 1 as src, name from site union all select 2, name from depot order by src, name" > tagged.txt
  psql -tAc "select name from (select name from site union select name from depot) s order by length(name), name" > bylen.txt
  psql -tA -F '|' -c "select name, kind from site union all select name, kind from depot order by kind nulls last, name" > nulls.txt
  psql -tAc "select u.name from (select name from site union select name from depot) u join (values ('quito',1),('oslo',2),('riga',3),('lima',4)) as ord (name, pos) on ord.name = u.name order by ord.pos" > given.txt
  cat tagged.txt bylen.txt nulls.txt given.txt
```
