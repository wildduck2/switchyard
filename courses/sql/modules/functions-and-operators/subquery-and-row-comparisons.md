---
id: subquery-and-row-comparisons
title: "Subquery and row comparisons"
summary: "The subquery expressions of chapter 9.23 and the row comparisons of 9.24: EXISTS which asks only whether a row is there and ignores what the subquery selects, IN and ANY and ALL and the answers each gives for an empty set, the scalar subquery that is null for no rows and an error for two, a multi-column IN and a row constructor compared against a subquery, the NOT IN that returns nothing the moment the column has a null in it, and the plans that show EXISTS and IN becoming a semi join and NOT EXISTS an anti join while NOT IN stays a filter."
minutes: 25
objectives:
  - Use EXISTS and NOT EXISTS, and say why the subquery's select list does not matter
  - Give the value of EXISTS, IN, ANY and ALL over an empty set, for each of the four
  - Say what a scalar subquery gives for no rows and what it does for two
  - Compare several columns at once with a row constructor against a subquery
  - Explain why NOT IN over a nullable column returns no rows, and rewrite it as NOT EXISTS
  - Read a plan and recognise a semi join, an anti join, and the filter NOT IN is stuck with
  - Choose between a correlated scalar subquery and a LATERAL join for a per-row aggregate
  - Use EXISTS in a DELETE and a correlated subquery in an UPDATE
sources:
  - title: "PostgreSQL subquery expressions"
    url: https://www.postgresql.org/docs/18/functions-subquery.html
  - title: "PostgreSQL row and array comparisons"
    url: https://www.postgresql.org/docs/18/functions-comparisons.html
resources:
  - title: "SQLite expressions: the IN and EXISTS operators"
    url: https://www.sqlite.org/lang_expr.html
    kind: reference
    note: "The same operators, and the same answers for an empty set and for a null in the list."
  - title: "MySQL subquery optimization"
    url: https://dev.mysql.com/doc/refman/8.4/en/subquery-optimization.html
    kind: reference
    note: "How MySQL rewrites IN and EXISTS, and what it does not rewrite."
---

Four ways to ask a question of another query, and they differ in two places that matter: what they answer for an empty set, and what the planner can do with them. A fifth, the scalar subquery, is not a comparison at all but belongs here because it sits in the same place and fails differently. The fixture for this lesson is two small tables, one of which has a null in its foreign key:

```console runnable
$ psql -c "create table customers (id int primary key, name text); create table orders (id int, customer_id int, total numeric); insert into customers values (1,'ana'),(2,'bo'),(3,'cy'); insert into orders values (10,1,25),(11,1,40),(12,2,15),(13,null,5)"
CREATE TABLE
CREATE TABLE
INSERT 0 3
INSERT 0 4
$ psql -q -c "ANALYZE customers" -c "ANALYZE orders"
```

Ana has two orders, Bo has one, Cy has none, and one order has no customer at all.

## EXISTS

`EXISTS` asks one question: did the subquery produce at least one row? Nothing about the row is used, which is why the convention is `select 1` and why anything at all would do:

```console runnable
$ psql -tAc "select exists (select 1/0 where false) as safe, exists (select null) as selects_null"
f|t
```

The first column would raise if the division were evaluated, and it is not, because no row is produced. The second selects a null and is still true — `EXISTS` counts rows, not values. That makes it the one comparison here that cannot be confused by a null.

```console runnable
$ psql -tAc "select exists (select 1 where false) as e, not exists (select 1 where false) as ne, exists (select 1) as e2"
f|t|t
```

Correlated, it is the standard "has any" query:

```console runnable
$ psql -c "select c.name from customers c where exists (select 1 from orders o where o.customer_id = c.id) order by c.name"
 name
------
 ana
 bo
(2 rows)
```

and negated, the standard "has none":

```console runnable
$ psql -c "select c.name from customers c where not exists (select 1 from orders o where o.customer_id = c.id) order by c.name"
 name
------
 cy
(1 row)
```

## IN, ANY and ALL over an empty set

`x IN (subquery)` is exactly `x = ANY (subquery)`. `ANY` takes any comparison operator, and `SOME` is a synonym for it:

```console runnable
$ psql -tAc "select 3 > any (values (1),(5)) as gt_any, 3 > all (values (1),(5)) as gt_all, 3 >= all (values (1),(3)) as ge_all"
t|f|t
```

```console runnable
$ psql -tAc "select 3 > some (values (1),(5))"
t
```

The empty set is where they part company, and the answers are not arbitrary — they follow from `ANY` being an OR over the rows and `ALL` being an AND:

```console runnable
$ psql -tAc "select 1 in (select 1 where false) as in_, 1 = any (select 1 where false) as any_, 1 <> all (select 1 where false) as all_, 1 > all (select 1 where false) as gt_all"
f|f|t|t
```

An OR of nothing is false; an AND of nothing is true. So a filter written as `<> ALL (…)` passes every row when the subquery is empty, and one written as `= ANY (…)` passes none. Both are defensible and only one is usually intended.

## The null that empties a result set

With a null among the values, `IN` and `ALL` go to unknown rather than to false, and `WHERE` keeps only what is true:

```console runnable
$ psql -tAc "select (1 in (select unnest(array[2, null]))) is null as in_null, (1 <> all (select unnest(array[2, null]))) is null as all_null, not exists (select 1 from unnest(array[2, null]) u where u = 1) as ne"
t|t|t
```

On the real tables, with one order whose `customer_id` is null:

```console runnable
$ psql -tAc "select count(*) from customers c where c.id not in (select o.customer_id from orders o)"
0
```

```console runnable
$ psql -tAc "select count(*) from customers c where not exists (select 1 from orders o where o.customer_id = c.id)"
1
```

Zero against one. Cy has no orders and the `NOT IN` version cannot say so, because `3 <> null` is unknown and the AND across the subquery's rows can therefore never be true. Nothing in the query looks wrong, and nothing warns. This is the single most expensive subquery bug in SQL, and the rule that avoids it is simple: **use `NOT EXISTS` for an anti join**, always, unless you have just proved the column cannot be null.

If you must keep `NOT IN`, the honest spelling adds the condition you are relying on, so a reader can see it: `not in (select o.customer_id from orders o where o.customer_id is not null)`.

## What the planner does with each

The difference is not only about nulls. Ask for the plan of all four:

```console runnable
$ psql -c "explain (costs off) select c.name from customers c where exists (select 1 from orders o where o.customer_id = c.id)"
             QUERY PLAN
-------------------------------------
 Hash Right Semi Join
   Hash Cond: (o.customer_id = c.id)
   ->  Seq Scan on orders o
   ->  Hash
         ->  Seq Scan on customers c
(5 rows)
```

```console runnable
$ psql -c "explain (costs off) select c.name from customers c where c.id in (select o.customer_id from orders o)"
             QUERY PLAN
-------------------------------------
 Hash Right Semi Join
   Hash Cond: (o.customer_id = c.id)
   ->  Seq Scan on orders o
   ->  Hash
         ->  Seq Scan on customers c
(5 rows)
```

Identical. `EXISTS` and `IN` are both turned into a **semi join**: a join that stops at the first match on the right and emits each left row at most once. There is no performance argument between them in PostgreSQL; write whichever reads better, which is `EXISTS` when the subquery is correlated and `IN` when it is a plain list of values.

```console runnable
$ psql -c "explain (costs off) select c.name from customers c where not exists (select 1 from orders o where o.customer_id = c.id)"
             QUERY PLAN
-------------------------------------
 Hash Right Anti Join
   Hash Cond: (o.customer_id = c.id)
   ->  Seq Scan on orders o
   ->  Hash
         ->  Seq Scan on customers c
(5 rows)
```

An **anti join** — the mirror image, emitting left rows with no match. And then:

```console runnable
$ psql -c "explain (costs off) select c.name from customers c where c.id not in (select o.customer_id from orders o)"
                      QUERY PLAN
------------------------------------------------------
 Seq Scan on customers c
   Filter: (NOT (ANY (id = (hashed SubPlan 1).col1)))
   SubPlan 1
     ->  Seq Scan on orders o
(4 rows)
```

No join at all. `NOT IN` is stuck as a filter with a sub-plan, because the three-valued semantics mean the planner cannot treat it as an anti join without changing the answer — exactly the semantics that gave the wrong answer above. So `NOT IN` is both the one that is wrong and the one that is slow, for the same reason. [[explain-and-the-planner]] is where reading these plans properly belongs.

## Comparing more than one column

`IN` takes a row on the left, which is the clean way to compare a pair:

```console runnable
$ psql -tAc "select (1, 'a') in (select 1, 'a') as pair, (1, 'a') in (select 2, 'a') as other"
t|f
```

A row constructor can be compared against a subquery with the ordering operators too, and the comparison is lexicographic — first field, then second only if the first ties:

```console runnable
$ psql -tAc "select row(1, 2) = (select 1, 2) as eq, row(1, 2) < (select 1, 3) as lt"
t|t
```

```console runnable
$ psql -tAc "select (1, 'a') = any (values (1,'a'), (2,'b')) as present"
t
```

That lexicographic row comparison is what keyset pagination is built on: `where (created_at, id) > (:last_at, :last_id) order by created_at, id` continues exactly where the previous page stopped, with one index scan and no `OFFSET`.

## The scalar subquery

A subquery in a value position must produce one row and one column. No rows is not an error — it is null:

```console runnable
$ psql -tAc "select (select 1 where false) is null"
t
```

Two rows is:

```console runnable
$ psql -tAc "select (select g from generate_series(1,2) g)"
ERROR:  more than one row returned by a subquery used as an expression
```

That error arrives at runtime, on the day the data first has two matching rows, which is why a scalar subquery meant to find "the one match" should carry an `ORDER BY … LIMIT 1` or a uniqueness guarantee.

The common use is a per-row aggregate:

```console runnable
$ psql -tAc "select c.name, (select count(*) from orders o where o.customer_id = c.id) as n from customers c order by c.name"
ana|2
bo|1
cy|0
```

Note that Cy gets 0, not null: `count` over no rows is 0, and the subquery did return a row. A subquery selecting a value rather than an aggregate gives null instead:

```console runnable
$ psql -tAc "select c.name, (select o.total from orders o where o.customer_id = c.id order by o.total desc limit 1) as biggest from customers c order by c.name"
ana|40
bo|15
cy|
```

A `LATERAL` join does the same job and scales better when you want several values from the same subquery, because it is computed once rather than once per output column:

```console runnable
$ psql -tAc "select c.name, o.n from customers c left join lateral (select count(*) as n from orders o where o.customer_id = c.id) o on true order by c.name"
ana|2
bo|1
cy|0
```

## In a DELETE and an UPDATE

The same expressions work wherever a condition does, and `EXISTS` is how a delete finds orphans:

```console runnable
$ psql -c "delete from orders o where not exists (select 1 from customers c where c.id = o.customer_id); select count(*) from orders"
DELETE 1
 count
-------
     3
(1 row)
```

The deleted row is the one with the null `customer_id` — `not exists` found no matching customer for it, as it would for any value with no match. And a correlated subquery fills a column:

```console runnable
$ psql -tAc "alter table customers add column n int; update customers c set n = (select count(*) from orders o where o.customer_id = c.id); select string_agg(name || '=' || n, ',' order by name) from customers"
ALTER TABLE
UPDATE 3
ana=2,bo=1,cy=0
```

Writing that as `UPDATE … FROM` with a join instead would leave Cy's `n` as null, because a join has no row for Cy; the scalar subquery runs for every row of `customers` regardless. [[writing-data]] covers which of the two to reach for.

## The other two engines

All three agree on the empty set and on the null:

```console runnable
$ sqlite3 ":memory:" "select exists (select 1 where 0), 1 in (select 1 where 0), 1 not in (select 1 where 0);"
0|0|1
```

```console runnable
$ sqlite3 ":memory:" "with t(v) as (values (2),(null)) select 1 not in (select v from t) is null, not exists (select 1 from t where v = 1);"
1|1
```

```console runnable
$ mysql learner -N -B -e "select exists (select 1 from dual where 0) as a, 1 in (select 1 from dual where 0) as b, 1 not in (select 1 from dual where 0) as c"
0	0	1
```

```console runnable
$ mysql learner -N -B -e "select (1 not in (select v from (select 2 as v union all select null) t)) is null as a"
1
```

```console runnable
$ mysql learner -N -B -e "select 3 > any (select v from (select 1 as v union all select 5) t) as a, 3 > all (select v from (select 1 as v union all select 5) t) as b"
1	0
```

So the `NOT IN` trap is not a PostgreSQL quirk — it is the standard, and it is waiting in all three. The difference between the engines is what the planner makes of each form, and historically MySQL was much worse at `IN (subquery)` than at `EXISTS`, which is where the folk advice to "always rewrite IN as EXISTS" came from. In PostgreSQL that advice is pointless, as the two identical plans above show; the advice that survives is about `NOT IN`, and it is about correctness.

```quiz
id: sub-empty-set
question: "Over an empty subquery, what are x IN (…), x = ANY (…), x <> ALL (…) and EXISTS (…)?"
options:
  - text: "false, false, true, false — ANY is an OR over no rows and ALL is an AND over no rows"
    correct: true
  - text: "null, null, null, false — every comparison against nothing is unknown"
  - text: "false, false, false, false — nothing matches, so nothing is true"
  - text: "true, true, true, true — the vacuous cases are all true"
explain: "ANY is a disjunction and ALL a conjunction over the subquery's rows. With no rows the disjunction is false and the conjunction is true, so a <> ALL filter lets everything through when its subquery is empty. EXISTS is simply false."
```

```quiz
id: sub-not-in-null
question: "Why does NOT IN over a column that contains a null return no rows, and why can the planner not turn it into an anti join?"
options:
  - text: "x <> null is unknown, so the AND across the rows can never be true; an anti join would change that answer, so the planner must keep it as a filter"
    correct: true
  - text: "The planner can use an anti join, but chooses a filter because the subquery is uncorrelated"
  - text: "NOT IN deduplicates the subquery first, and the null survives deduplication"
  - text: "It returns no rows only when the outer column is also nullable"
explain: "NOT IN expands to an AND of <> over every row of the subquery. One null makes one term unknown, and an AND with an unknown can be false or unknown but never true. An anti join emits left rows with no match, which is a different answer, so the rewrite is not available. NOT EXISTS has neither problem."
```

```quiz
id: sub-exists-select-list
question: "EXISTS (SELECT 1/0 WHERE false) returns false rather than raising. What does that tell you about EXISTS?"
options:
  - text: "The subquery's select list is never evaluated; EXISTS only asks whether a row was produced"
    correct: true
  - text: "PostgreSQL constant-folds 1/0 to null inside a subquery"
  - text: "WHERE false removes the expression from the query before planning, which is specific to constants"
  - text: "EXISTS catches errors in its subquery and returns false"
explain: "EXISTS counts rows, not values — select 1, select *, select null and select 1/0 are all the same to it, because no row means nothing in the list is ever computed. That is also why EXISTS cannot be confused by a null the way IN can."
```

```quiz
id: sub-scalar-two-rows
question: "A scalar subquery in a select list starts failing in production with 'more than one row returned by a subquery used as an expression'. What changed, and what is the fix?"
options:
  - text: "The data gained a second matching row; add ORDER BY … LIMIT 1 or enforce uniqueness"
    correct: true
  - text: "The subquery began returning no rows, which is also an error for a scalar subquery"
  - text: "A second column was added to the subquery's select list"
  - text: "The planner switched to a parallel plan, which evaluates the subquery per worker"
explain: "A scalar subquery is checked at runtime, not at planning time: one row is fine, no rows gives null, two rows raise. The query was always only as correct as the data, and the data changed. Say what you mean with ORDER BY … LIMIT 1, or add the unique constraint that was implied."
```

```quiz
id: sub-semi-anti
question: "EXISTS and IN produce identical plans here, both a semi join. What follows for how you should choose between them?"
options:
  - text: "Choose by readability — correlated conditions read better as EXISTS, plain value lists as IN — since there is no performance difference in PostgreSQL"
    correct: true
  - text: "Always prefer EXISTS; IN is only rewritten when the subquery is small"
  - text: "Always prefer IN; it allows the planner to hash the subquery first"
  - text: "Prefer whichever matches the index on the inner table, since the plans differ by index"
explain: "PostgreSQL turns both into a semi join, so the old advice to rewrite IN as EXISTS for speed — which came from MySQL — buys nothing here. The advice that does survive is about the negated forms: NOT EXISTS becomes an anti join, NOT IN cannot, and NOT IN is also wrong around nulls."
```

```quiz
id: sub-scalar-vs-join
question: "A per-customer order count is written as a correlated scalar subquery. A customer with no orders shows 0, but rewriting it as an inner join and GROUP BY makes that customer vanish. Why?"
options:
  - text: "count over no rows is 0 and the subquery still returns a row; an inner join produces no row for that customer at all"
    correct: true
  - text: "The subquery returns null for that customer, which is displayed as 0"
  - text: "GROUP BY drops groups whose aggregate is zero"
  - text: "The join needs DISTINCT, which would restore the missing customer"
explain: "The scalar subquery is evaluated once per outer row, so every customer gets an answer, and count of nothing is 0. A join only produces rows that match; the customer with no orders has none. A LEFT JOIN with coalesce, or a LEFT JOIN LATERAL, restores it."
```

```mistakes
- **`NOT IN` against a nullable column.** One null and the whole result set is empty, with no warning. Use `NOT EXISTS`; if you keep `NOT IN`, write the `IS NOT NULL` you are depending on into the subquery.
- **Rewriting `IN` as `EXISTS` for speed in PostgreSQL.** They plan identically. The rewrite that matters is `NOT IN` to `NOT EXISTS`, and it is about correctness.
- **Writing `<> ALL (…)` as a filter without considering an empty subquery.** It passes every row. `= ANY` over an empty subquery passes none; decide which you meant.
- **Trusting a scalar subquery to stay scalar.** It raises the first day two rows match. Add `ORDER BY … LIMIT 1`, or the unique constraint the query assumed.
- **Expecting a scalar subquery with no rows to raise.** It gives null, which then flows into whatever you did with it. `coalesce` it if a value is required.
- **Replacing a correlated scalar `count` with an inner join.** Rows with no matches disappear, and zero becomes missing rather than 0.
- **Putting work in an `EXISTS` subquery's select list.** It is never evaluated; `select 1` is conventional for exactly that reason, and anything more is noise.
- **Comparing columns pairwise where a row comparison was meant.** `(a, b) > (x, y)` is lexicographic and indexable; `a > x and b > y` is a different condition entirely.
```

## Practice

```task
id: sub-empty-and-null
title: "Empty sets and a poisoned column"
goal: |
  In `/home/learner/lab/functions-and-operators/subqueries`, record what each form answers.

  1. Write `empty.txt`: one line, `in|any|all|exists`, holding `1 in (select 1 where false)`,
     `1 = any (select 1 where false)`, `1 <> all (select 1 where false)` and
     `exists (select 1 where false)`.
  2. Write `ignored.txt`: one line, `a|b`, holding `exists (select 1/0 where false)` and
     `exists (select null)`, showing that the subquery's select list is not evaluated.
  3. Create `customers (id int primary key, name text)` with ana, bo and cy as ids 1 to 3, and
     `orders (id int, customer_id int, total numeric)` with `(10,1,25)`, `(11,1,40)`, `(12,2,15)`
     and `(13,null,5)`.
  4. Write `anti.txt`: one line, `notin|notexists`, the number of customers with no orders as
     `NOT IN` counts them and as `NOT EXISTS` counts them.
folder: /home/learner/lab/functions-and-operators/subqueries
setup: |
  mkdir -p /home/learner/lab/functions-and-operators/subqueries
  rm -f /home/learner/lab/functions-and-operators/subqueries/*.txt
  psql -q -c "DROP TABLE IF EXISTS orders CASCADE" -c "DROP TABLE IF EXISTS customers CASCADE"
hints:
  - "`select 1 where false` is a subquery with no rows and needs no table."
  - "Two scalar subqueries in one select put both counts on one line."
  - "The null row in `orders` is what makes the two counts differ; do not leave it out."
checks:
  - name: "Four answers for an empty set"
    run: cat /home/learner/lab/functions-and-operators/subqueries/empty.txt
    expect: "f|f|t|f"
  - name: "EXISTS never looks at the select list"
    run: cat /home/learner/lab/functions-and-operators/subqueries/ignored.txt
    expect: "f|t"
  - name: "Two counts of the same thing"
    run: cat /home/learner/lab/functions-and-operators/subqueries/anti.txt
    expect: "0|1"
solution: |
  cd /home/learner/lab/functions-and-operators/subqueries
  psql -tA -F '|' -c "select 1 in (select 1 where false), 1 = any (select 1 where false), 1 <> all (select 1 where false), exists (select 1 where false)" > empty.txt
  psql -tA -F '|' -c "select exists (select 1/0 where false), exists (select null)" > ignored.txt
  psql -q -c "drop table if exists orders" -c "drop table if exists customers" -c "create table customers (id int primary key, name text)" -c "create table orders (id int, customer_id int, total numeric)" -c "insert into customers values (1,'ana'),(2,'bo'),(3,'cy')" -c "insert into orders values (10,1,25),(11,1,40),(12,2,15),(13,null,5)"
  psql -tA -F '|' -c "select (select count(*) from customers c where c.id not in (select o.customer_id from orders o)), (select count(*) from customers c where not exists (select 1 from orders o where o.customer_id = c.id))" > anti.txt
```

```task
id: sub-plans
title: "Which forms become a join"
goal: |
  In `/home/learner/lab/functions-and-operators/plans`, use the tables from the previous task and
  look at what the planner makes of each form. Run `analyze` on both tables first so the plans are
  chosen from real statistics.

  1. Write `semi.txt`: the count of plans, out of the `EXISTS` form and the `IN` form, whose
     `explain (costs off)` output mentions a semi join.
  2. Write `anti.txt`: the count of plans, out of the `NOT EXISTS` form alone, whose output
     mentions an anti join.
  3. Write `subplan.txt`: the number of sub-plan nodes in the `NOT IN` plan — the lines whose
     first word is `SubPlan` followed by a number. The word appears inside the `Filter:` line too,
     so anchor the pattern to the start of the line.
  4. Write `rows.txt`: one line, `exists|in|notexists|notin`, the number of customers each of the
     four conditions returns.
folder: /home/learner/lab/functions-and-operators/plans
setup: |
  mkdir -p /home/learner/lab/functions-and-operators/plans
  rm -f /home/learner/lab/functions-and-operators/plans/*.txt
  psql -q -c "DROP TABLE IF EXISTS orders CASCADE" \
    -c "DROP TABLE IF EXISTS customers CASCADE" \
    -c "CREATE TABLE customers (id int primary key, name text)" \
    -c "CREATE TABLE orders (id int, customer_id int, total numeric)" \
    -c "INSERT INTO customers VALUES (1,'ana'),(2,'bo'),(3,'cy')" \
    -c "INSERT INTO orders VALUES (10,1,25),(11,1,40),(12,2,15),(13,NULL,5)"
hints:
  - "`explain (costs off) select … | grep -c -i 'semi join'` counts the matching plan lines."
  - "Run the two EXISTS and IN plans through one pipeline to get a single count."
  - "`analyze customers` and `analyze orders` before planning; a table with no statistics may be planned differently."
  - "`grep -c -E '^ *SubPlan [0-9]+$'` counts the node and not the mention of it in the filter."
checks:
  - name: "Two forms become a semi join"
    run: cat /home/learner/lab/functions-and-operators/plans/semi.txt
    expect: "2"
  - name: "The negated EXISTS becomes an anti join"
    run: cat /home/learner/lab/functions-and-operators/plans/anti.txt
    expect: "1"
  - name: "One sub-plan node under the NOT IN scan"
    run: cat /home/learner/lab/functions-and-operators/plans/subplan.txt
    expect: "1"
  - name: "Four row counts"
    run: cat /home/learner/lab/functions-and-operators/plans/rows.txt
    expect: "2|2|1|0"
solution: |
  cd /home/learner/lab/functions-and-operators/plans
  psql -q -c "analyze customers" -c "analyze orders"
  psql -c "explain (costs off) select c.name from customers c where exists (select 1 from orders o where o.customer_id = c.id)" -c "explain (costs off) select c.name from customers c where c.id in (select o.customer_id from orders o)" | grep -c -i 'semi join' > semi.txt
  psql -c "explain (costs off) select c.name from customers c where not exists (select 1 from orders o where o.customer_id = c.id)" | grep -c -i 'anti join' > anti.txt
  psql -c "explain (costs off) select c.name from customers c where c.id not in (select o.customer_id from orders o)" | grep -c -E '^ *SubPlan [0-9]+$' > subplan.txt
  psql -tA -F '|' -c "select (select count(*) from customers c where exists (select 1 from orders o where o.customer_id = c.id)), (select count(*) from customers c where c.id in (select o.customer_id from orders o)), (select count(*) from customers c where not exists (select 1 from orders o where o.customer_id = c.id)), (select count(*) from customers c where c.id not in (select o.customer_id from orders o))" > rows.txt
```

```task
id: sub-scalar-and-rows
title: "A value per row, and a row compared at once"
goal: |
  In `/home/learner/lab/functions-and-operators/scalar`, use the same two tables.

  1. Write `counts.txt`: one line per customer, `name|n`, where `n` comes from a correlated scalar
     subquery counting that customer's orders, ordered by name.
  2. Write `biggest.txt`: one line per customer, `name|total`, where `total` is that customer's
     largest order from a scalar subquery with `order by … limit 1`, and the customer with none
     shows the word `none`.
  3. Write `scalar.txt`: one line, `a|b`, holding whether `(select 1 where false)` is null, and the
     count of lines reporting that more than one row was returned, from attempting
     `select (select g from generate_series(1,2) g)`.
  4. Write `rows.txt`: one line, `a|b|c`, holding `(1,'a') in (select 1, 'a')`,
     `row(1,2) < (select 1, 3)` and `(1,'a') = any (values (1,'a'), (2,'b'))`.
folder: /home/learner/lab/functions-and-operators/scalar
setup: |
  mkdir -p /home/learner/lab/functions-and-operators/scalar
  rm -f /home/learner/lab/functions-and-operators/scalar/*.txt
  psql -q -c "DROP TABLE IF EXISTS orders CASCADE" \
    -c "DROP TABLE IF EXISTS customers CASCADE" \
    -c "CREATE TABLE customers (id int primary key, name text)" \
    -c "CREATE TABLE orders (id int, customer_id int, total numeric)" \
    -c "INSERT INTO customers VALUES (1,'ana'),(2,'bo'),(3,'cy')" \
    -c "INSERT INTO orders VALUES (10,1,25),(11,1,40),(12,2,15),(13,NULL,5)"
hints:
  - "A correlated subquery in the select list is evaluated once per outer row, so every customer gets an answer."
  - "`coalesce((select …)::text, 'none')` fills the customer with no orders."
  - "`psql -c … 2>&1 | grep -c 'more than one row'` counts the runtime error."
checks:
  - name: "A count for every customer, including zero"
    run: cat /home/learner/lab/functions-and-operators/scalar/counts.txt
    expect: |
      ana|2
      bo|1
      cy|0
  - name: "A largest order, or none"
    run: cat /home/learner/lab/functions-and-operators/scalar/biggest.txt
    expect: |
      ana|40
      bo|15
      cy|none
  - name: "Null for no rows, an error for two"
    run: cat /home/learner/lab/functions-and-operators/scalar/scalar.txt
    expect: "t|1"
  - name: "Three row comparisons"
    run: cat /home/learner/lab/functions-and-operators/scalar/rows.txt
    expect: "t|t|t"
solution: |
  cd /home/learner/lab/functions-and-operators/scalar
  psql -tA -F '|' -c "select c.name, (select count(*) from orders o where o.customer_id = c.id) from customers c order by c.name" > counts.txt
  psql -tA -F '|' -c "select c.name, coalesce((select o.total from orders o where o.customer_id = c.id order by o.total desc limit 1)::text, 'none') from customers c order by c.name" > biggest.txt
  a=$(psql -tAc "select (select 1 where false) is null")
  b=$(psql -c "select (select g from generate_series(1,2) g)" 2>&1 | grep -c 'more than one row')
  printf '%s|%s\n' "$a" "$b" > scalar.txt
  psql -tA -F '|' -c "select (1, 'a') in (select 1, 'a'), row(1, 2) < (select 1, 3), (1, 'a') = any (values (1,'a'), (2,'b'))" > rows.txt
```
