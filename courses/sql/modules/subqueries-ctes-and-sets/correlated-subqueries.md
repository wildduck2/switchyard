---
id: correlated-subqueries
title: "Correlated subqueries"
summary: "A subquery that reads a column of the row outside it: the per-row count and sum, EXISTS and NOT EXISTS, the scope rule that only works inwards, the unqualified column that silently binds to the inner table, correlating against an aggregate of the same table, two levels of nesting, correlation in ORDER BY, the join and the LATERAL that replace it, the loop count a plan prints for each and what that costs on twenty thousand rows, and the correlated DELETE and UPDATE."
minutes: 25
objectives:
  - Write a scalar subquery that reads a column from the outer row
  - Use EXISTS and NOT EXISTS, and say why the inner select list is irrelevant
  - Explain why the outer query cannot refer to an alias declared inside a subquery
  - Catch the unqualified column that binds to the inner table instead of the outer one
  - Rewrite a correlated count as a join and as a LATERAL, and get the same answer
  - Read the loop count a correlated subplan prints, and compare it with the single pass a join makes
  - Correlate a DELETE and an UPDATE against the table they are changing
sources:
  - title: "PostgreSQL subquery expressions"
    url: https://www.postgresql.org/docs/18/functions-subquery.html
  - title: "PostgreSQL scalar subqueries"
    url: https://www.postgresql.org/docs/18/sql-expressions.html
resources:
  - title: "PostgreSQL using EXPLAIN"
    url: https://www.postgresql.org/docs/18/using-explain.html
    kind: guide
---

Every subquery so far could be cut out of its query, run on its own, and give the same answer. A
correlated subquery cannot. It mentions a column belonging to the query outside it, so it has no
meaning until some outer row is in hand, and the engine has to evaluate it again for every outer
row it considers.

That is the whole idea, and it is both the most useful shape in SQL and the easiest one to make
slow. This lesson writes the common forms, shows the two mistakes that make a correlated subquery
quietly return the wrong number, rewrites one as a join, and then measures what the difference is
worth on a table big enough to notice.

## Two tables

Five customers, seven orders. Customer `di` has none, and two of `cy`'s three orders are for the
same amount, which matters later.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS ord CASCADE" -c "DROP TABLE IF EXISTS cust CASCADE" \
  -c "CREATE TABLE cust (id int PRIMARY KEY, name text, city text)" \
  -c "INSERT INTO cust VALUES (1,'ana','rome'),(2,'bo','oslo'),(3,'cy','rome'),(4,'di','lima'),(5,'ed','oslo')" \
  -c "CREATE TABLE ord (id int PRIMARY KEY, cust_id int, amount numeric(8,2))" \
  -c "INSERT INTO ord VALUES (1,1,40.00),(2,1,15.50),(3,2,80.00),(4,3,22.25),(5,3,22.25),(6,3,5.00),(7,5,60.00)"
$ psql -q -c "ANALYZE cust" -c "ANALYZE ord"
$ psql -c "select * from cust order by id"
 id | name | city 
----+------+------
  1 | ana  | rome
  2 | bo   | oslo
  3 | cy   | rome
  4 | di   | lima
  5 | ed   | oslo
(5 rows)
$ psql -c "select * from ord order by id"
 id | cust_id | amount 
----+---------+--------
  1 |       1 |  40.00
  2 |       1 |  15.50
  3 |       2 |  80.00
  4 |       3 |  22.25
  5 |       3 |  22.25
  6 |       3 |   5.00
  7 |       5 |  60.00
(7 rows)
```

The `ANALYZE` is there so that every plan further down is read from a table whose row counts the
planner knows. Without it the estimates come from a default guess and the plans you see will not be
the plans printed here.

## A subquery that reads the outer row

The select list can hold a subquery, and that subquery can mention `c`, the alias of the query it
sits in:

```console runnable
$ psql -tA -F '|' -c "select c.name, (select count(*) from ord o where o.cust_id = c.id) from cust c order by c.id"
ana|2
bo|1
cy|3
di|0
ed|1
```

`o.cust_id = c.id` is the correlation. `o` is the subquery's own table; `c` comes from one level
out. Read the statement as a loop: take a customer row, bind `c.id` to its id, run the inner count,
emit the pair, move on. Five customers, five counts.

Two things worth noticing in that output. `di` has no orders at all and still appears, with `0` —
a count over no rows is zero, not null, so the outer row survives. And the result has exactly one
row per customer, which is the reason this shape is reached for so often. No grouping, no
`DISTINCT`, no chance of a customer appearing twice.

`sum` is not as forgiving. Over no rows it is null, so the zero has to be supplied:

```console runnable
$ psql -tA -F '|' -c "select c.name, coalesce((select sum(o.amount) from ord o where o.cust_id = c.id), 0) from cust c order by c.id"
ana|55.50
bo|80.00
cy|49.50
di|0
ed|60.00
```

`di` prints a bare `0` rather than `0.00` because the literal in the `coalesce` is an integer and
the engine keeps it as written; every other row comes from `numeric(8,2)` and carries its two
decimal places. If you want them to match, write `0.00`, or cast.

## EXISTS and NOT EXISTS

When the question is only whether a matching row exists, `EXISTS` says it directly:

```console runnable
$ psql -tA -F '|' -c "select c.id, c.name from cust c where exists (select 1 from ord o where o.cust_id = c.id) order by c.id"
1|ana
2|bo
3|cy
5|ed
```

```console runnable
$ psql -tA -F '|' -c "select c.id, c.name from cust c where not exists (select 1 from ord o where o.cust_id = c.id) order by c.id"
4|di
```

`select 1` is a convention, nothing more. `EXISTS` asks whether the subquery produces a row, and
never looks at what is in it — `select 1`, `select o.id`, `select *` and `select 1/0` all behave
the same, the last one included, because the division is never evaluated. An `ORDER BY` or a
`LIMIT` inside an `EXISTS` is equally pointless, and a `LIMIT 1` in particular is a habit worth
dropping: the engine already stops at the first row.

Correlation is what makes `EXISTS` a per-row question. Drop it and the subquery becomes a constant
for the whole statement:

```console runnable
$ psql -tA -F '|' -c "select count(*) from cust c where exists (select 1 from ord)"
5
```

There is at least one order somewhere, so the condition is true, and it is true identically for
every customer. Five rows in, five rows out. An uncorrelated `EXISTS` is a yes-or-no question about
the database, asked once; it either keeps everything or discards everything.

## The scope rule only works inwards

A subquery can see the aliases of the queries containing it. The containing query cannot see the
aliases inside it:

```console runnable
$ psql -c "select c.name, o.amount from cust c where exists (select 1 from ord o where o.cust_id = c.id)"
ERROR:  missing FROM-clause entry for table "o"
LINE 1: select c.name, o.amount from cust c where exists (select 1 f...
                       ^
```

`o` exists, a few words later in the same line, and the select list still cannot reach it. The
alias is in scope only within the parentheses that declared it. Reaching the other way — out of the
subquery into the enclosing query — is exactly what correlation is, and it is allowed as deep as
you care to nest.

Postgres does not say "the alias is out of scope" here; it says `missing FROM-clause entry`,
because by the time the select list is resolved the name `o` is simply not among the tables this
level has. The caret under `o.amount` is the useful part of the message.

## The unqualified column that binds inwards

This is the mistake that costs the most, because nothing goes wrong. The intent is a per-customer
count; the column in the condition is written without a table name:

```console runnable
$ psql -tA -F '|' -c "select c.name, (select count(*) from ord where id = c.id) from cust c order by c.id"
ana|1
bo|1
cy|1
di|1
ed|1
```

Every customer has exactly one order. That is not what the data says. The subquery's `FROM` is
`ord`, which has a column called `id`, so the unqualified `id` resolves there — to the order's own
primary key — and the condition compares order ids against customer ids. Orders 1 to 5 exist, so
each customer matches one. Written as intended it is a different query and a different answer:

```console runnable
$ psql -tA -F '|' -c "select c.name, (select count(*) from ord where cust_id = c.id) from cust c order by c.id"
ana|2
bo|1
cy|3
di|0
ed|1
```

The rule the engine follows is that an unqualified column binds to the innermost query that has a
column of that name, and only falls outwards if no inner table does. Which means a correlated
subquery is the one place in SQL where adding a column to a table can silently change what an
existing query means: the moment `ord` gains a column that the outer table also has, an unqualified
reference to it stops reaching outwards. Qualify every column inside a correlated subquery, both
sides of every condition, and the problem cannot arise.

## A scalar subquery still has to return one row

Correlation does not relax the rule that a subquery used as a value must produce a single row.
`ana` has two orders:

```console runnable
$ psql -c "select c.name, (select o.amount from ord o where o.cust_id = c.id) from cust c order by c.id"
ERROR:  more than one row returned by a subquery used as an expression
```

The error arrives at run time, not at parse time, and it arrives from whichever outer row happened
to be processed first — which is why a query of this shape can pass every test and then fail in
production on the day a second row appears. There is no `LINE` and no caret, because nothing is
wrong with the text. Either aggregate the inner query, or make it return one row with `max`, `min`
or an `ORDER BY ... LIMIT 1`.

## Correlating against the same table

The subquery may read the table the outer query is reading. The classic use is a per-group maximum
without a `GROUP BY` — every order whose amount is the largest for its own customer:

```console runnable
$ psql -tA -F '|' -c "select o.id, o.cust_id, o.amount from ord o where o.amount = (select max(x.amount) from ord x where x.cust_id = o.cust_id) order by o.id"
1|1|40.00
3|2|80.00
4|3|22.25
5|3|22.25
7|5|60.00
```

Two aliases over one table, `o` and `x`, and they are independent: `x` scans the whole table while
`o` is held at one row. Note that `cy` contributes two rows, 4 and 5, because its two largest
orders tie at 22.25. The query asks for every row equal to the maximum, and both are. If you want
one row per customer no matter what, this is not the shape — `DISTINCT ON` or a window function
from [[window-functions]] is, because they can break the tie deterministically.

Correlation nests. Here the inner subquery is correlated to the middle one, and the middle one to
the outer — the count of each customer's orders that are above that same customer's average:

```console runnable
$ psql -tA -F '|' -c "select c.name, (select count(*) from ord o where o.cust_id = c.id and o.amount > (select avg(x.amount) from ord x where x.cust_id = c.id)) from cust c order by c.id"
ana|1
bo|0
cy|2
di|0
ed|0
```

`ana` averages 27.75 and has one order above it. `bo` and `ed` have a single order each, which is
its own average, and nothing is above it. `cy` averages 16.50 and has the two 22.25 rows above
that. `di` has no orders, so the inner average is null, every comparison is unknown, and the count
is zero.

## Correlation in ORDER BY

A correlated subquery is an expression, so it can sort as well as select or filter:

```console runnable
$ psql -tA -F '|' -c "select c.name from cust c order by (select coalesce(sum(o.amount),0) from ord o where o.cust_id = c.id) desc, c.name"
bo
ed
ana
cy
di
```

Customers by what they have spent, descending, without the total appearing in the output. `bo` is
first with 80.00 and `di` last with nothing. The trailing `c.name` is the tie-break, and it is not
optional ceremony — without it two customers with equal totals could come back in either order on
either run.

## The join that replaces it

A correlated count in the select list is a left join and a group by, written differently:

```console runnable
$ psql -tA -F '|' -c "select c.name, count(o.id) from cust c left join ord o on o.cust_id = c.id group by c.id, c.name order by c.id"
ana|2
bo|1
cy|3
di|0
ed|1
```

Identical numbers. `LATERAL` is a third spelling of the same thing, and the one that looks most
like the correlated form — see [[joins]] for what the keyword does:

```console runnable
$ psql -tA -F '|' -c "select c.name, t.n from cust c cross join lateral (select count(*) as n from ord o where o.cust_id = c.id) t order by c.id"
ana|2
bo|1
cy|3
di|0
ed|1
```

The join version has a trap of its own, and it is the reason to write `count(o.id)` above rather
than the `count(*)` that comes more naturally:

```console runnable
$ psql -tA -F '|' -c "select c.name, count(*) from cust c left join ord o on o.cust_id = c.id group by c.id, c.name order by c.id"
ana|2
bo|1
cy|3
di|1
ed|1
```

`di` now has one order. It has none. The left join invented a row for `di` with every `ord` column
null, and `count(*)` counts rows, including that one. `count(o.id)` counts non-null values of a
column from the right-hand side, which is zero there. The correlated subquery never had this
problem, because it counted rows of `ord` and there were none. Counting correctly over an outer
join is the subject of [[grouping-and-aggregates]]; here it is the asymmetry worth knowing before
rewriting one form as the other.

## What the correlation costs

`EXPLAIN (ANALYZE)` prints a loop count on every node, and that is where a correlated subquery
shows itself. Five customers:

```console runnable
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select c.name, (select count(*) from ord o where o.cust_id = c.id) from cust c"
Seq Scan on cust c (actual rows=5.00 loops=1)
  SubPlan 1
    ->  Aggregate (actual rows=1.00 loops=5)
          ->  Seq Scan on ord o (actual rows=1.40 loops=5)
                Filter: (cust_id = c.id)
                Rows Removed by Filter: 6
```

`SubPlan 1` is the subquery, and `loops=5` is how many times it ran — once per row of the outer
scan, as promised. The numbers beside a node with several loops are per-loop averages, not totals:
`actual rows=1.40` is seven matching rows spread over five executions, and `Rows Removed by
Filter: 6` is the five or six rows each execution read and threw away. Multiply before judging. The
whole `ord` table was scanned five times.

The join does it in one pass each:

```console runnable
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select c.name, count(o.id) from cust c left join ord o on o.cust_id = c.id group by c.id, c.name"
HashAggregate (actual rows=5.00 loops=1)
  Group Key: c.id
  Batches: 1  Memory Usage: 32kB
  ->  Hash Right Join (actual rows=8.00 loops=1)
        Hash Cond: (o.cust_id = c.id)
        ->  Seq Scan on ord o (actual rows=7.00 loops=1)
        ->  Hash (actual rows=5.00 loops=1)
              Buckets: 1024  Batches: 1  Memory Usage: 9kB
              ->  Seq Scan on cust c (actual rows=5.00 loops=1)
```

Every `loops=1`. The five customers go into a hash table, the seven orders stream past it once, and
the aggregate groups the result. On twelve rows the difference is nothing. Scale the tables and it
stops being nothing — two thousand customers and twenty thousand orders:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS bord CASCADE" -c "DROP TABLE IF EXISTS bcust CASCADE" \
  -c "CREATE TABLE bcust (id int PRIMARY KEY, name text)" \
  -c "INSERT INTO bcust SELECT g, 'c' || g FROM generate_series(1, 2000) g" \
  -c "CREATE TABLE bord (id int PRIMARY KEY, cust_id int, amount numeric(8,2))" \
  -c "INSERT INTO bord SELECT g, (g % 2000) + 1, (g % 97) + 1 FROM generate_series(1, 20000) g"
$ psql -q -c "ANALYZE bcust" -c "ANALYZE bord"
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select c.name, (select count(*) from bord o where o.cust_id = c.id) from bcust c"
Seq Scan on bcust c (actual rows=2000.00 loops=1)
  SubPlan 1
    ->  Aggregate (actual rows=1.00 loops=2000)
          ->  Seq Scan on bord o (actual rows=10.00 loops=2000)
                Filter: (cust_id = c.id)
                Rows Removed by Filter: 19990
```

Two thousand loops, and each one reads all twenty thousand orders to keep ten. Forty million row
examinations for a two-thousand-row answer. The join, on the same data:

```console runnable
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select c.name, count(o.id) from bcust c left join bord o on o.cust_id = c.id group by c.id, c.name"
HashAggregate (actual rows=2000.00 loops=1)
  Group Key: c.id
  Batches: 1  Memory Usage: 217kB
  ->  Hash Right Join (actual rows=20000.00 loops=1)
        Hash Cond: (o.cust_id = c.id)
        ->  Seq Scan on bord o (actual rows=20000.00 loops=1)
        ->  Hash (actual rows=2000.00 loops=1)
              Buckets: 2048  Batches: 1  Memory Usage: 102kB
              ->  Seq Scan on bcust c (actual rows=2000.00 loops=1)
```

Twenty thousand rows read once. That is the shape of the difference: the correlated form multiplies
by the number of outer rows, the join does not.

An index on the correlated column does not remove the loops, but it makes each one cheap:

```console runnable
$ psql -q -c "CREATE INDEX bord_cust_idx ON bord (cust_id)"
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select c.name, (select count(*) from bord o where o.cust_id = c.id) from bcust c"
Seq Scan on bcust c (actual rows=2000.00 loops=1)
  SubPlan 1
    ->  Aggregate (actual rows=1.00 loops=2000)
          ->  Bitmap Heap Scan on bord o (actual rows=10.00 loops=2000)
                Recheck Cond: (cust_id = c.id)
                Heap Blocks: exact=20000
                ->  Bitmap Index Scan on bord_cust_idx (actual rows=10.00 loops=2000)
                      Index Cond: (cust_id = c.id)
                      Index Searches: 2000
```

Still two thousand loops, but each one now looks ten rows up instead of reading twenty thousand.
`Index Searches: 2000` and `Heap Blocks: exact=20000` are totals across the loops rather than
per-loop averages, unlike the row counts above them — one index search per execution, and ten heap
blocks each because consecutive orders for one customer are two thousand rows apart on disk. This
is the usual fix in practice: the correlated form is often the clearest way to say what you mean,
and an index on the column it correlates on is what makes it affordable. [[indexes]] and
[[explain-and-the-planner]] go into both halves of that.

One more plan, for contrast. An uncorrelated subquery can be executed once and its result kept:

```console runnable
$ psql -tAq -c "explain (costs off) select c.id from cust c where c.id not in (select cust_id from ord)"
Seq Scan on cust c
  Filter: (NOT (ANY (id = (hashed SubPlan 1).col1)))
  SubPlan 1
    ->  Seq Scan on ord
```

The word is `hashed`. The subquery does not depend on the outer row, so it runs once, its output
goes into a hash table, and each customer is a lookup. Correlation is precisely what forbids that,
and `EXISTS` with a correlation gets something better instead — a semi join, which the planner can
reorder and index like any other join:

```console runnable
$ psql -tAq -c "explain (costs off) select c.id from cust c where exists (select 1 from ord o where o.cust_id = c.id)"
Hash Right Semi Join
  Hash Cond: (o.cust_id = c.id)
  ->  Seq Scan on ord o
  ->  Hash
        ->  Seq Scan on cust c
```

No `SubPlan` at all. A correlated `EXISTS` in a `WHERE` clause is one of the forms Postgres pulls
up into a join by itself, so the loop you wrote is not the loop that runs. A correlated subquery in
the select list, as above, is not pulled up — that one really does loop.

What it is pulled up into is the planner's own choice, and it is not always a node with the word
semi in its name. The same `EXISTS` over the twenty-thousand-row table de-duplicates the inner side
and then joins it normally:

```console runnable
$ psql -tAq -c "explain (costs off) select c.id from bcust c where exists (select 1 from bord o where o.cust_id = c.id)"
Hash Join
  Hash Cond: (c.id = o.cust_id)
  ->  Seq Scan on bcust c
  ->  Hash
        ->  HashAggregate
              Group Key: o.cust_id
              ->  Seq Scan on bord o
```

The `HashAggregate` groups the orders by customer, which leaves one row per customer, after which
an ordinary join cannot multiply the left side. A semi join and a de-duplicate-then-join are two
implementations of one meaning, and the planner chooses between them on cost. `NOT EXISTS` has a
node of its own, and keeps it here:

```console runnable
$ psql -tAq -c "explain (costs off) select c.id from bcust c where not exists (select 1 from bord o where o.cust_id = c.id)"
Hash Anti Join
  Hash Cond: (c.id = o.cust_id)
  ->  Seq Scan on bcust c
  ->  Hash
        ->  Seq Scan on bord o
```

An anti join emits a left row only when the hash side holds nothing for it — the customers with no
orders, in a single pass over each table. That is the practical reason to prefer `NOT EXISTS` for
the question: the hashed subplan its `NOT IN` spelling gets cannot be reordered or driven by an
index, and this node can.

## Correlating a DELETE and an UPDATE

Both statements take a `WHERE`, so both can correlate — including against the table being changed.
Deduplicating a table by keeping the lowest id per label is the standard example:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS dup CASCADE" -c "CREATE TABLE dup (id int PRIMARY KEY, label text)" \
  -c "INSERT INTO dup VALUES (1,'a'),(2,'a'),(3,'b'),(4,'b'),(5,'b'),(6,'c')"
$ psql -tAq -F '|' -c "delete from dup d where exists (select 1 from dup k where k.label = d.label and k.id < d.id) returning id, label"
2|a
4|b
5|b
$ psql -tA -F '|' -c "select * from dup order by id"
1|a
3|b
6|c
```

Read the condition as "there is another row with my label and a smaller id" — true for every
duplicate except the first of each label, which is what is left. The subquery reads `dup` while the
`DELETE` is removing rows from it, and that is safe: the statement sees the table as it was when it
started, so deleting row 2 cannot change the decision made about row 4. [[writing-data]] covers
what `RETURNING` gives back and when.

An `UPDATE` correlates the same way, filling a column from a per-row count:

```console runnable
$ psql -q -c "ALTER TABLE cust ADD COLUMN orders int"
$ psql -tAq -F '|' -c "update cust c set orders = (select count(*) from ord o where o.cust_id = c.id) returning id, name, orders"
1|ana|2
2|bo|1
3|cy|3
4|di|0
5|ed|1
```

A stored count is a cache, with all that implies: the next insert into `ord` makes it wrong. Keep
it only when you also have something — a trigger, a scheduled recount — that keeps it true.

## The other two engines

Correlated subqueries are in the SQL standard and both other engines on this machine support them.
SQLite:

```console runnable
$ sqlite3 ":memory:" "create table c (id int, name text); create table o (id int, cid int); insert into c values (1,'ana'),(2,'bo'); insert into o values (1,1),(2,1); select name, (select count(*) from o where o.cid = c.id) from c order by id;"
ana|2
bo|0
```

MySQL, where `-N` drops the header and `-B` makes the separator a tab:

```console runnable
$ mysql learner -N -B -e "drop table if exists mo; drop table if exists mc; create table mc (id int, name varchar(9)); create table mo (id int, cid int); insert into mc values (1,'ana'),(2,'bo'); insert into mo values (1,1),(2,1); select name, (select count(*) from mo where mo.cid = mc.id) from mc order by id; drop table mo; drop table mc;"
ana	2
bo	0
```

Same answers. What differs between engines is not the syntax but how much of it the planner
rewrites: Postgres pulls a correlated `EXISTS` up into a semi join, and older MySQL versions were
famous for executing exactly the loop you wrote. See [[other-engines]] for the rest of the
comparison.

```quiz
id: co-what-makes-it-correlated
question: "What makes a subquery correlated?"
options:
  - text: "It refers to a column of a query outside it, so it cannot be evaluated on its own"
    correct: true
  - text: "It appears in the WHERE clause rather than the select list"
  - text: "It returns more than one row"
  - text: "It reads the same table as the outer query"
explain: "Correlation is the reference outwards. A subquery that mentions no outer column can be run once, independently, whatever clause it sits in; one that does has no value until an outer row is chosen."
```

```quiz
id: co-scope-one-way
question: "A query reads `select c.name, o.amount from cust c where exists (select 1 from ord o where o.cust_id = c.id)`. What happens?"
options:
  - text: "It fails with a missing FROM-clause entry for o, because an alias declared inside a subquery is not in scope outside it"
    correct: true
  - text: "It works, and o.amount shows the first matching order"
  - text: "It works, and the customer appears once per matching order"
  - text: "It fails because EXISTS subqueries may not be correlated"
explain: "Scope runs inwards only. The subquery can see c; the outer select list cannot see o. Postgres reports it as a missing FROM-clause entry, with a caret under the offending reference."
```

```quiz
id: co-unqualified-binds-inwards
question: "`ord` has columns id and cust_id. Inside `select c.name, (select count(*) from ord where id = c.id) from cust c`, what does the unqualified id refer to?"
options:
  - text: "ord.id, because an unqualified column binds to the innermost query that has a column of that name"
    correct: true
  - text: "cust.id, because the comparison is against c.id"
  - text: "Neither, the query is ambiguous and raises an error"
  - text: "Both, the engine compares the pair"
explain: "It binds inwards and gives a plausible, wrong answer — one per customer here, because the test compares order ids against customer ids. Qualifying every column inside a correlated subquery is what prevents it."
```

```quiz
id: co-exists-select-list
question: "What does the select list of an EXISTS subquery affect?"
options:
  - text: "Nothing, EXISTS only asks whether a row is produced"
    correct: true
  - text: "The value the EXISTS returns"
  - text: "Which column the correlation is made on"
  - text: "Whether the subquery can be correlated"
explain: "select 1, select o.id and select * behave identically, and so does select 1/0, since the expression is never evaluated. A LIMIT 1 inside an EXISTS is equally redundant."
```

```quiz
id: co-loops-are-per-row
question: "A plan shows `Aggregate (actual rows=1.00 loops=2000)` under SubPlan 1, with `Rows Removed by Filter: 19990` below it. How many rows did that filter discard in total?"
options:
  - text: "About forty million, because the figure is a per-loop average over 2000 executions"
    correct: true
  - text: "19990, the number printed"
  - text: "Ten, the rows it kept per loop"
  - text: "It cannot be worked out from the plan"
explain: "Row counts and Rows Removed by Filter are divided by the loop count before printing. Multiply by loops to get the real work. Heap Blocks and Index Searches, by contrast, are printed as totals."
```

```quiz
id: co-correlated-max-ties
question: "`select ... from ord o where o.amount = (select max(x.amount) from ord x where x.cust_id = o.cust_id)` is run on a customer whose two largest orders are both 22.25. How many of that customer's rows come back?"
options:
  - text: "Two, since the query asks for every row equal to the maximum and both are"
    correct: true
  - text: "One, the lower id"
  - text: "One, chosen arbitrarily"
  - text: "None, because the comparison is ambiguous"
explain: "Equality against a per-group maximum keeps ties. For exactly one row per group regardless of ties, use DISTINCT ON or a window function with a deterministic tie-break."
```

```quiz
id: co-count-star-over-left-join
question: "A correlated count is rewritten as a left join with `count(*)`, and a customer with no orders comes back as 1 instead of 0. Why?"
options:
  - text: "The outer join invents a row of nulls for that customer, and count(*) counts rows"
    correct: true
  - text: "count(*) counts the groups rather than the rows"
  - text: "The join condition matched a null to a null"
  - text: "GROUP BY added an extra row for the empty group"
explain: "Count a column from the right-hand table instead — count(o.id) ignores the null that the outer join supplied, and gives 0. The correlated form never had the problem, because it counted rows of ord and there were none."
```

```mistakes
- mistake: "Leaving a column unqualified inside a correlated subquery"
  fix: "Qualify both sides of every condition. An unqualified name binds to the inner table if it has a column of that name, so the query silently stops correlating — and a column added to the inner table later can break a query that was correct when written."
- mistake: "Reading per-loop numbers in EXPLAIN ANALYZE as totals"
  fix: "Rows and Rows Removed by Filter are divided by the loop count before printing. A node showing 10 rows at loops=2000 did twenty thousand rows of work, and its filter may have discarded forty million."
- mistake: "Assuming a correlated subquery in a WHERE clause is executed once per row"
  fix: "A correlated EXISTS or IN in a WHERE clause is usually pulled up into a semi join, and the plan shows no SubPlan at all. A correlated subquery in the select list is not pulled up. Read the plan rather than the text."
- mistake: "Using a correlated sum without coalesce"
  fix: "sum over no matching rows is null, not zero, so a customer with no orders gets a null total. count is the exception that returns zero. Wrap the sum, and match the type of the replacement to the column so the output does not change shape for one row."
- mistake: "Rewriting a correlated count as a left join with count(*)"
  fix: "The outer join supplies a row of nulls for unmatched left rows, and count(*) counts it. Count a right-hand column instead."
- mistake: "Trusting a scalar correlated subquery that happens to return one row today"
  fix: "The error about more than one row returned arrives at run time and only when such a row exists. Aggregate the subquery, or pin it with ORDER BY and LIMIT 1, rather than relying on the data."
- mistake: "Leaving a correlated subquery on a column with no index"
  fix: "Each loop is a full scan of the inner table. Index the correlated column, or rewrite the query as a join. The plan tells you which one you have, from the loop count and the scan type beneath it."
```

## Practice

```task
id: co-per-row
title: "A count, a sum and a per-group maximum, all per outer row"
goal: |
  In `/home/learner/lab/subqueries/corr`, the setup has created `person (id, name)` with four rows
  and `visit (id, person_id, minutes)` with five. Two people have no visits at all, and one
  person's two longest visits tie.

  1. Write `counts.txt`: `name|n` for every person and the number of their visits, in id order,
     using a correlated subquery in the select list.
  2. Write `sums.txt`: `name|total` for every person and the total minutes of their visits, in id
     order, with a person who has none showing `0` rather than an empty field.
  3. Write `none.txt`: one name per line for the people with no visits at all, in id order, asked
     with NOT EXISTS.
  4. Write `longest.txt`: `visit id|name|minutes` for every visit that is the longest for its own
     person, in visit id order. A tie keeps both rows.
folder: /home/learner/lab/subqueries/corr
setup: |
  mkdir -p /home/learner/lab/subqueries/corr
  rm -f /home/learner/lab/subqueries/corr/*.txt
  psql -q -c "DROP TABLE IF EXISTS visit CASCADE" -c "DROP TABLE IF EXISTS person CASCADE" \
    -c "CREATE TABLE person (id int PRIMARY KEY, name text)" \
    -c "INSERT INTO person VALUES (1,'ana'),(2,'bo'),(3,'cy'),(4,'di')" \
    -c "CREATE TABLE visit (id int PRIMARY KEY, person_id int, minutes int)" \
    -c "INSERT INTO visit VALUES (1,1,10),(2,1,25),(3,3,40),(4,3,40),(5,3,5)"
  psql -q -c "ANALYZE person" -c "ANALYZE visit"
hints:
  - "A subquery in the select list may mention the alias of the query it sits in."
  - "count over no rows is zero; sum over no rows is null."
  - "For the last file, correlate the maximum to the outer visit's person_id, then compare the outer row against it."
checks:
  - name: "A count per person, including the people with none"
    run: cat /home/learner/lab/subqueries/corr/counts.txt
    expect: |
      ana|2
      bo|0
      cy|3
      di|0
  - name: "A total per person, with a zero rather than a null"
    run: cat /home/learner/lab/subqueries/corr/sums.txt
    expect: |
      ana|35
      bo|0
      cy|85
      di|0
  - name: "The people with no visits"
    run: cat /home/learner/lab/subqueries/corr/none.txt
    expect: |
      bo
      di
  - name: "The longest visit of each person, ties kept"
    run: cat /home/learner/lab/subqueries/corr/longest.txt
    expect: |
      2|ana|25
      3|cy|40
      4|cy|40
solution: |
  cd /home/learner/lab/subqueries/corr
  psql -tA -F '|' -c "select p.name, (select count(*) from visit v where v.person_id = p.id) from person p order by p.id" > counts.txt
  psql -tA -F '|' -c "select p.name, coalesce((select sum(v.minutes) from visit v where v.person_id = p.id), 0) from person p order by p.id" > sums.txt
  psql -tA -c "select p.name from person p where not exists (select 1 from visit v where v.person_id = p.id) order by p.id" > none.txt
  psql -tA -F '|' -c "select v.id, p.name, v.minutes from visit v join person p on p.id = v.person_id where v.minutes = (select max(x.minutes) from visit x where x.person_id = v.person_id) order by v.id" > longest.txt
  cat counts.txt sums.txt none.txt longest.txt
```

```task
id: co-the-join-that-replaces-it
title: "The same answer as a join, and the count that gets it wrong"
goal: |
  In `/home/learner/lab/subqueries/corrjoin`, the setup has created `shop (id, label)` with three
  rows and `sale (id, shop_id, amount)` with four. One shop has no sales.

  1. Write `corr.txt`: `label|n` for every shop and its number of sales, in id order, using a
     correlated subquery.
  2. Write `join.txt`: the same four lines, obtained with a left join and a GROUP BY instead. It
     must match `corr.txt` exactly.
  3. Write `wrong.txt`: the same left join and GROUP BY but counting with `count(*)`, which gets
     one shop wrong. Leave the wrong number in the file.
  4. Write `same.txt`: one line, the word `same`, printed only if `corr.txt` and `join.txt` are
     identical. Compare the two files rather than retyping the answer.
folder: /home/learner/lab/subqueries/corrjoin
setup: |
  mkdir -p /home/learner/lab/subqueries/corrjoin
  rm -f /home/learner/lab/subqueries/corrjoin/*.txt
  psql -q -c "DROP TABLE IF EXISTS sale CASCADE" -c "DROP TABLE IF EXISTS shop CASCADE" \
    -c "CREATE TABLE shop (id int PRIMARY KEY, label text)" \
    -c "INSERT INTO shop VALUES (1,'north'),(2,'south'),(3,'east')" \
    -c "CREATE TABLE sale (id int PRIMARY KEY, shop_id int, amount numeric(6,2))" \
    -c "INSERT INTO sale VALUES (1,1,10.00),(2,1,4.50),(3,1,7.25),(4,3,99.00)"
  psql -q -c "ANALYZE shop" -c "ANALYZE sale"
hints:
  - "A left join keeps the unmatched left row and fills the right-hand columns with nulls."
  - "count of a column ignores nulls; count(*) counts rows."
  - "diff exits zero when two files are identical, which is enough to drive an echo."
checks:
  - name: "The correlated count"
    run: cat /home/learner/lab/subqueries/corrjoin/corr.txt
    expect: |
      north|3
      south|0
      east|1
  - name: "The join gives the same three lines"
    run: cat /home/learner/lab/subqueries/corrjoin/join.txt
    expect: |
      north|3
      south|0
      east|1
  - name: "count(*) counts the row the outer join invented"
    run: cat /home/learner/lab/subqueries/corrjoin/wrong.txt
    expect: |
      north|3
      south|1
      east|1
  - name: "The two correct files agree"
    run: cat /home/learner/lab/subqueries/corrjoin/same.txt
    expect: "same"
solution: |
  cd /home/learner/lab/subqueries/corrjoin
  psql -tA -F '|' -c "select s.label, (select count(*) from sale v where v.shop_id = s.id) from shop s order by s.id" > corr.txt
  psql -tA -F '|' -c "select s.label, count(v.id) from shop s left join sale v on v.shop_id = s.id group by s.id, s.label order by s.id" > join.txt
  psql -tA -F '|' -c "select s.label, count(*) from shop s left join sale v on v.shop_id = s.id group by s.id, s.label order by s.id" > wrong.txt
  diff -q corr.txt join.txt && echo same > same.txt
  cat corr.txt join.txt wrong.txt same.txt
```

```task
id: co-loops-and-pulling-up
title: "Count the loops, and find the one that is not there"
goal: |
  In `/home/learner/lab/subqueries/corrcost`, the setup has created `acct (id, name)` with 300
  rows and `entry (id, acct_id, cents)` with 3000, both analyzed and neither indexed on the
  correlated column.

  1. Write `loops.txt`: one line, the number of plan lines that report `loops=300` for the
     correlated count in the select list, measured with `explain (analyze, timing off, summary
     off, costs off, buffers off)`. The subquery's aggregate and the scan beneath it both run once
     per outer row.
  2. Write `pass.txt`: one line, the number of plan lines that report `loops=300` for the same
     answer written as a left join with a GROUP BY. A single pass reports none.
  3. Write `top.txt`: one line, the top node of the plan for a correlated EXISTS in a WHERE
     clause, taken from `explain (costs off)` and with its surrounding spaces removed. The planner
     pulls the subquery up into a join over an inner side it de-duplicates first, so the node named
     there is a plain join.
  4. Write `subplan.txt`: one line, the number of plan lines mentioning `SubPlan` in that same
     EXISTS plan.
folder: /home/learner/lab/subqueries/corrcost
setup: |
  mkdir -p /home/learner/lab/subqueries/corrcost
  rm -f /home/learner/lab/subqueries/corrcost/*.txt
  psql -q -c "DROP TABLE IF EXISTS entry CASCADE" -c "DROP TABLE IF EXISTS acct CASCADE" \
    -c "CREATE TABLE acct (id int PRIMARY KEY, name text)" \
    -c "INSERT INTO acct SELECT g, 'a' || g FROM generate_series(1, 300) g" \
    -c "CREATE TABLE entry (id int PRIMARY KEY, acct_id int, cents int)" \
    -c "INSERT INTO entry SELECT g, (g % 300) + 1, g FROM generate_series(1, 3000) g"
  psql -q -c "ANALYZE acct" -c "ANALYZE entry"
hints:
  - "psql -tAq prints the plan with no header and no row count, one node per line."
  - "grep -c counts matching lines, which is all three of the counting answers need."
  - "A correlated EXISTS in a WHERE clause is one of the forms the planner pulls up into a join."
  - "The top node of a plan is its first line."
checks:
  - name: "The subquery ran once per outer row"
    run: cat /home/learner/lab/subqueries/corrcost/loops.txt
    expect: "2"
  - name: "The join made one pass"
    run: cat /home/learner/lab/subqueries/corrcost/pass.txt
    expect: "0"
  - name: "EXISTS became a join"
    run: cat /home/learner/lab/subqueries/corrcost/top.txt
    expect: "Hash Join"
  - name: "And left no subplan behind"
    run: cat /home/learner/lab/subqueries/corrcost/subplan.txt
    expect: "0"
solution: |
  cd /home/learner/lab/subqueries/corrcost
  psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select a.name, (select count(*) from entry e where e.acct_id = a.id) from acct a" | grep -c 'loops=300' > loops.txt
  psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select a.name, count(e.id) from acct a left join entry e on e.acct_id = a.id group by a.id, a.name" | grep -c 'loops=300' > pass.txt
  psql -tAq -c "explain (costs off) select a.id from acct a where exists (select 1 from entry e where e.acct_id = a.id)" | head -1 | sed 's/^ *//; s/ *$//' > top.txt
  psql -tAq -c "explain (costs off) select a.id from acct a where exists (select 1 from entry e where e.acct_id = a.id)" | grep -c 'SubPlan' > subplan.txt
  cat loops.txt pass.txt top.txt subplan.txt
```
