---
id: fan-out-and-duplicates
title: "Fan-out and duplicates"
summary: "Why a total doubles when a second one-to-many table joins the first: both sides are repeated by the other's multiplicity, and every aggregate over the result is multiplied by a number that nothing in the query mentions. How to spot it in one line, the two fixes that always work — aggregate before joining, or aggregate inside a lateral — the SELECT DISTINCT that patches the symptom, the SUM(DISTINCT) that is right until two rows share a value, and the duplicate in a lookup table that fans a join out when the schema said it could not."
minutes: 22
objectives:
  - Explain why joining two one-to-many tables multiplies both sides
  - Detect fan-out by comparing the row count with a distinct key count
  - Fix a doubled total by aggregating before the join
  - Write the same fix with lateral subqueries
  - Say why SUM(DISTINCT) is not a fix
  - Recognise fan-out caused by a duplicate in a table you expected to be unique
sources:
  - title: "PostgreSQL aggregate functions"
    url: https://www.postgresql.org/docs/18/functions-aggregate.html
  - title: "PostgreSQL LATERAL subqueries"
    url: https://www.postgresql.org/docs/18/queries-table-expressions.html#QUERIES-LATERAL
resources:
  - title: "PostgreSQL GROUP BY and HAVING"
    url: https://www.postgresql.org/docs/18/queries-table-expressions.html#QUERIES-GROUP
    kind: reference
    note: "Where grouping is specified, which is the half of this lesson the fix lives in."
  - title: "PostgreSQL unique constraints"
    url: https://www.postgresql.org/docs/18/ddl-constraints.html#DDL-CONSTRAINTS-UNIQUE-CONSTRAINTS
    kind: reference
    note: "The constraint that stops a lookup table from fanning a join out in the first place."
---

This is the last join lesson because it is the one that produces wrong numbers rather than wrong rows, and wrong numbers are the ones that reach a report.

Three orders, three items, three payments:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS items CASCADE" -c "DROP TABLE IF EXISTS payments CASCADE" -c "DROP TABLE IF EXISTS orders CASCADE" \
  -c "CREATE TABLE orders (id int primary key, customer text)" \
  -c "CREATE TABLE items (order_id int references orders(id), sku text, qty int, price numeric(6,2))" \
  -c "CREATE TABLE payments (order_id int references orders(id), amount numeric(6,2))" \
  -c "INSERT INTO orders VALUES (1,'ana'),(2,'bo'),(3,'cy')" \
  -c "INSERT INTO items VALUES (1,'aa',2,10.00),(1,'bb',3,5.00),(2,'aa',1,7.00)" \
  -c "INSERT INTO payments VALUES (1,20.00),(1,15.00),(2,7.00)"
$ psql -q -c "ANALYZE orders" -c "ANALYZE items" -c "ANALYZE payments"
$ psql -c "select * from orders order by id" -c "select * from items order by order_id, sku" -c "select * from payments order by order_id, amount"
 id | customer
----+----------
  1 | ana
  2 | bo
  3 | cy
(3 rows)

 order_id | sku | qty | price
----------+-----+-----+-------
        1 | aa  |   2 | 10.00
        1 | bb  |   3 |  5.00
        2 | aa  |   1 |  7.00
(3 rows)

 order_id | amount
----------+--------
        1 |  15.00
        1 |  20.00
        2 |   7.00
(3 rows)
```

Order 1 has two items worth 35 in total, and two payments adding to 35. Order 2 has one of each, worth 7. Order 3 has neither.

## The report that doubled

```console runnable
$ psql -c "select o.id, o.customer, sum(i.qty * i.price) as goods, sum(p.amount) as paid, count(*) as rows from orders o join items i on i.order_id = o.id join payments p on p.order_id = o.id group by o.id, o.customer order by o.id"
 id | customer | goods | paid  | rows
----+----------+-------+-------+------
  1 | ana      | 70.00 | 70.00 |    4
  2 | bo       |  7.00 |  7.00 |    1
(2 rows)

```

Seventy against thirty-five. The query is a normal-looking three-table join with a normal-looking group-by, and both totals are exactly twice what they should be. Looking at the rows explains it immediately:

```console runnable
$ psql -c "select o.id, i.sku, i.qty * i.price as line, p.amount from orders o join items i on i.order_id = o.id join payments p on p.order_id = o.id order by o.id, i.sku, p.amount"
 id | sku | line  | amount
----+-----+-------+--------
  1 | aa  | 20.00 |  15.00
  1 | aa  | 20.00 |  20.00
  1 | bb  | 15.00 |  15.00
  1 | bb  | 15.00 |  20.00
  2 | aa  |  7.00 |   7.00
(5 rows)
```

Each item appears once per payment and each payment once per item: two items times two payments is four rows for order 1. Nothing is wrong with any individual row — every one is a real (order, item, payment) triple — but the item line of 20.00 is counted twice and so is the payment of 15.00.

The general statement: **joining a row to two one-to-many tables multiplies the rows by the product of the two multiplicities, and every aggregate over the result is multiplied by a factor nothing in the query mentions.** With *m* items and *n* payments you get *m × n* rows, the item sum is *n* times too big, and the payment sum is *m* times too big. Order 2 looks right only because one times one is one.

The true answer:

```console runnable
$ psql -tA -F '|' -c "select o.id, coalesce((select sum(qty*price) from items where order_id = o.id)::text,'-'), coalesce((select sum(amount) from payments where order_id = o.id)::text,'-') from orders o order by o.id"
1|35.00|35.00
2|7.00|7.00
3|-|-
```

Three orders, two with totals, and order 3 with nothing — which the broken report did not mention at all, because an inner join dropped it.

## Spotting it in one line

```console runnable
$ psql -tA -F '|' -c "select count(*), count(distinct o.id), count(*) = count(distinct o.id) from orders o join items i on i.order_id = o.id join payments p on p.order_id = o.id"
5|2|f
```

Five rows for two orders. **If the row count of a join exceeds the distinct count of the key you intend to group by, every aggregate over that join is suspect.** That single comparison is the test, and it is worth running on any reporting query before trusting a number from it.

Two more symptoms, from earlier lessons:

- A total that is a whole multiple of the expected one — two times, three times — rather than off by a little. Data errors give you small discrepancies; fan-out gives you clean multiples.
- `count(*)` disagreeing with `count(distinct key)` in the same report, which is the same test written as a column.

## The fix: aggregate before you join

The problem is that the join happened first. Summing each side on its own, then joining the two summaries, removes the multiplication entirely:

```console runnable
$ psql -c "select o.id, o.customer, coalesce(ig.goods,0) as goods, coalesce(pg.paid,0) as paid from orders o left join (select order_id, sum(qty*price) as goods from items group by order_id) ig on ig.order_id = o.id left join (select order_id, sum(amount) as paid from payments group by order_id) pg on pg.order_id = o.id order by o.id"
 id | customer | goods | paid
----+----------+-------+-------
  1 | ana      | 35.00 | 35.00
  2 | bo       |  7.00 |  7.00
  3 | cy       |     0 |     0
(3 rows)
```

Each derived table has **at most one row per `order_id`**, so neither join can fan out, and the outer query needs no `GROUP BY` at all. Order 3 is back, because the joins are outer ones and `coalesce` supplies its zeros.

That "at most one row per key" is the property to check. A join to something unique in the join key cannot duplicate, which is also why joining to a primary key is always safe and joining to anything else deserves a thought.

The lateral form says the same thing closer to the row:

```console runnable
$ psql -c "select o.id, o.customer, ig.goods, pg.paid from orders o cross join lateral (select coalesce(sum(qty*price),0) as goods from items where order_id = o.id) ig cross join lateral (select coalesce(sum(amount),0) as paid from payments where order_id = o.id) pg order by o.id"
 id | customer | goods | paid
----+----------+-------+-------
  1 | ana      | 35.00 | 35.00
  2 | bo       |  7.00 |  7.00
  3 | cy       |     0 |     0
(3 rows)
```

Identical, including order 3 — an aggregate with no `GROUP BY` always returns one row, as the lateral lesson showed, so a cross join suffices. Which to use is a question of shape and scale: the pre-aggregated form computes every group once and is better for a whole-table report; the lateral form computes only the groups it needs and is better when the outer query is already narrow.

A third form, correlated subqueries in the select list, is what the "true answer" query above used. It is the easiest to write and the easiest to get wrong when there are five of them, and PostgreSQL usually plans it about as well as the lateral.

## Why SUM(DISTINCT) is not the fix

It looks like one:

```console runnable
$ psql -c "select o.id, sum(distinct i.qty * i.price) as goods, sum(distinct p.amount) as paid from orders o join items i on i.order_id = o.id join payments p on p.order_id = o.id group by o.id order by o.id"
 id | goods | paid
----+-------+-------
  1 | 35.00 | 35.00
  2 |  7.00 |  7.00
(2 rows)
```

Correct — here. Add a third item that happens to cost the same as the first:

```console runnable
$ psql -c "insert into items values (1,'cc',2,10.00)"
INSERT 0 1
```

```console runnable
$ psql -c "select o.id, sum(distinct i.qty * i.price) as wrong, (select sum(qty*price) from items where order_id = o.id) as right from orders o join items i on i.order_id = o.id group by o.id order by o.id"
 id | wrong | right
----+-------+-------
  1 | 35.00 | 55.00
  2 |  7.00 |  7.00
(2 rows)
```

Thirty-five against fifty-five. `DISTINCT` removes duplicate **values**, and the duplicates fan-out creates are duplicate **rows** that happen to carry the same value — but so are two genuinely different items that cost the same. The aggregate cannot tell them apart, and neither can you from the output.

The same argument applies to `SELECT DISTINCT` wrapped around a fanned-out join: it works until two real rows are identical, and then it quietly drops one. Both are patches on the symptom. `count(distinct key)` is the exception that is genuinely safe, because a key is unique by definition — which is why the outer-joins lesson could recommend it.

```console runnable
$ psql -c "delete from items where sku = 'cc'"
DELETE 1
```

## Fan-out from a table that should not have it

The multiplication does not need two child tables. One join to something that was supposed to be unique is enough:

```console runnable
$ psql -c "create table skus (sku text, label text)" -c "insert into skus values ('aa','alpha'),('bb','beta'),('aa','alpha again')"
CREATE TABLE
INSERT 0 3
```

A lookup table of product labels, with `aa` in it twice — a bad import, a soft delete nobody filtered, a second row added for a translation. Joining to it looks harmless:

```console runnable
$ psql -tA -F '|' -c "select (select count(*) from items), (select count(*) from items i join skus s on s.sku = i.sku), (select sum(qty*price) from items), (select sum(i.qty*i.price) from items i join skus s on s.sku = i.sku)"
3|5|42.00|69.00
```

Three items became five rows and a total of 42 became 69, because the two items with sku `aa` each matched twice. Nothing in the query is wrong; the assumption that `skus.sku` is unique is wrong, and the schema never said it was.

This is the strongest argument for declaring a unique constraint on every column you intend to join to as a key. The constraint makes the duplicate impossible to insert, and it also tells the planner the join cannot fan out, which is worth something in the plan as well as in the result. [[constraints]] is where those live.

Revisiting the count from the outer-joins lesson, with the three totals that disagree:

```console runnable
$ psql -tA -F '|' -c "select (select count(*) from orders o left join items i on i.order_id = o.id), (select count(i.order_id) from orders o left join items i on i.order_id = o.id), (select count(distinct o.id) from orders o left join items i on i.order_id = o.id)"
4|3|3
```

Four rows, three item rows, three orders. Three different questions, three different answers, and only one of them is the one your report meant. [[grouping-and-aggregates]] is the module where choosing between them properly belongs.

```quiz
id: fanout-why-double
question: "An order with 2 items and 2 payments joined to both gives 4 rows, and both sums are doubled. What is the general rule?"
options:
  - text: "With m rows on one side and n on the other you get m × n rows; the first side's sum is multiplied by n and the second's by m"
    correct: true
  - text: "The sums are doubled because the join is evaluated twice, once per child table"
  - text: "Only the second join fans out; the first is safe because it comes first"
  - text: "The multiplication happens only when both child tables have the same number of rows"
explain: "Each row of one child is paired with every row of the other, so each contributes once per row of the opposite side. An order with 3 items and 5 payments gives 15 rows, an item total 5 times too big and a payment total 3 times too big — and with one of each it looks correct, which is how these ship."
```

```quiz
id: fanout-detect
question: "What is the one-line test for whether a reporting join has fanned out?"
options:
  - text: "Compare count(*) with count(distinct <the key you group by>); if they differ, every aggregate over the join is suspect"
    correct: true
  - text: "Compare sum(x) with sum(distinct x); if they differ, the join fanned out"
  - text: "Check whether the plan contains a Nested Loop"
  - text: "Compare the row count with the product of the table sizes"
explain: "The grouping key should appear once per group in the joined result; more rows than distinct keys means something was repeated. sum vs sum(distinct) differs whenever two rows share a value, fan-out or not, and the product test only catches a total cross join."
```

```quiz
id: fanout-fix
question: "What makes 'aggregate before joining' a complete fix rather than a patch?"
options:
  - text: "Each derived table has at most one row per key, so neither join can duplicate anything"
    correct: true
  - text: "It removes the duplicate rows after they are produced"
  - text: "It forces the planner to use a hash join, which deduplicates"
  - text: "GROUP BY in a subquery disables fan-out for the rest of the query"
explain: "Fan-out comes from joining to something that has more than one matching row. Summing each child per key first makes each side unique in the join key, and a join to a unique side cannot multiply. The outer query then needs no grouping at all."
```

```quiz
id: fanout-sum-distinct
question: "`sum(distinct i.line)` gives the right total until a second item costs the same as the first. Why?"
options:
  - text: "DISTINCT removes duplicate values, and it cannot tell a duplicated row from two real rows that happen to share a value"
    correct: true
  - text: "sum(distinct …) is only defined for integers and rounds decimals"
  - text: "It breaks because the group-by key is no longer unique"
  - text: "It works correctly; the second item should not have been counted"
explain: "The duplicates fan-out creates are indistinguishable, by value, from legitimate repeats. Two different items at 20.00 each should contribute 40 and contribute 20. count(distinct key) is safe only because a key cannot legitimately repeat."
```

```quiz
id: fanout-lookup
question: "Joining three items to a sku lookup table produces five rows and inflates the total. What is the cause and the durable fix?"
options:
  - text: "The lookup table has a duplicate sku; a unique constraint on that column prevents it and tells the planner the join cannot fan out"
    correct: true
  - text: "The join should have been a LEFT JOIN"
  - text: "The items table is missing a foreign key to skus"
  - text: "The lookup table needs an index on sku to deduplicate the matches"
explain: "A join to a non-unique column duplicates the left row once per match. Declaring the uniqueness makes the bad data impossible and makes the guarantee visible to the planner; an index alone enforces nothing. A foreign key would require the uniqueness, which is why it would also have prevented this."
```

```quiz
id: fanout-lateral-vs-pre
question: "The pre-aggregated and lateral fixes give the same answer. When does each suit better?"
options:
  - text: "Pre-aggregation computes every group once and suits a whole-table report; a lateral computes only the groups the outer query keeps and suits a narrow one"
    correct: true
  - text: "The lateral is always faster, because it uses an index"
  - text: "Pre-aggregation is required when the outer query has a GROUP BY"
  - text: "They differ in result when a group is empty"
explain: "Both make the joined side unique per key, so both are correct. The choice is about how many groups get computed: a report over every order wants one pass over the children, while a page showing ten orders wants ten small aggregates. For empty groups both need a zero — coalesce outside for the first, inside for the second."
```

```mistakes
- **Summing a column after joining two one-to-many tables.** Both totals are multiplied by the other side's count.
- **Trusting a total because the test data had one child row each.** One times one is one, and the bug appears in production.
- **Reading a clean multiple as a data problem.** Two times or three times exactly is fan-out, not bad data.
- **`SUM(DISTINCT …)` as a fix.** Correct until two real rows share a value, then silently wrong.
- **`SELECT DISTINCT` around the whole query.** Same patch, same failure, plus a sort you did not need.
- **Joining to a lookup table with no unique constraint on the key.** One duplicate row and every aggregate moves.
- **Forgetting the empty groups.** The fix is an outer join plus `coalesce`, or an aggregate inside a lateral.
- **Omitting the count check before shipping a report.** `count(*)` against `count(distinct key)` takes one line.
```

## Practice

```task
id: fanout-the-doubled-report
title: "The total that is exactly twice"
goal: |
  In `/home/learner/lab/joins/fanout`, the setup has created `orders` with three rows, `items`
  with three and `payments` with three. Order 1 has two items and two payments, order 2 has one
  of each, and order 3 has neither.

  1. Write `broken.txt`: one line per order in a report that joins all three tables and groups by
     order, `id|customer|goods|paid|rows`, where `goods` sums quantity times price, `paid` sums
     the amounts and `rows` is the count of rows in the group, ordered by id.
  2. Write `truth.txt`: one line per order, `id|goods|paid`, computed with a correlated subquery
     per total and a `-` where there is none, ordered by id.
  3. Write `rows.txt`: one line per row of that three-table join, `id|sku|line|amount`, where
     `line` is quantity times price, ordered by id, then sku, then amount.
  4. Write `detect.txt`: one line, `a|b|c`, the row count of the join, the number of distinct
     order ids in it, and whether the two are equal.
folder: /home/learner/lab/joins/fanout
setup: |
  mkdir -p /home/learner/lab/joins/fanout
  rm -f /home/learner/lab/joins/fanout/*.txt
  psql -q -c "DROP TABLE IF EXISTS payments CASCADE" \
    -c "DROP TABLE IF EXISTS items CASCADE" \
    -c "DROP TABLE IF EXISTS orders CASCADE" \
    -c "CREATE TABLE orders (id int primary key, customer text)" \
    -c "CREATE TABLE items (order_id int references orders(id), sku text, qty int, price numeric(6,2))" \
    -c "CREATE TABLE payments (order_id int references orders(id), amount numeric(6,2))" \
    -c "INSERT INTO orders VALUES (1,'ana'),(2,'bo'),(3,'cy')" \
    -c "INSERT INTO items VALUES (1,'aa',2,10.00),(1,'bb',3,5.00),(2,'aa',1,7.00)" \
    -c "INSERT INTO payments VALUES (1,20.00),(1,15.00),(2,7.00)"
hints:
  - "Two items times two payments is four rows for the first order."
  - "A sum with no rows is null; cast it to text before coalescing it to a dash."
  - "An inner join leaves the order with nothing out of the report entirely."
checks:
  - name: "Both totals are twice what they should be"
    run: cat /home/learner/lab/joins/fanout/broken.txt
    expect: |
      1|ana|70.00|70.00|4
      2|bo|7.00|7.00|1
  - name: "What the data actually says"
    run: cat /home/learner/lab/joins/fanout/truth.txt
    expect: |
      1|35.00|35.00
      2|7.00|7.00
      3|-|-
  - name: "Each item once per payment"
    run: cat /home/learner/lab/joins/fanout/rows.txt
    expect: |
      1|aa|20.00|15.00
      1|aa|20.00|20.00
      1|bb|15.00|15.00
      1|bb|15.00|20.00
      2|aa|7.00|7.00
  - name: "More rows than orders"
    run: cat /home/learner/lab/joins/fanout/detect.txt
    expect: "5|2|f"
solution: |
  cd /home/learner/lab/joins/fanout
  psql -tA -F '|' -c "select o.id, o.customer, sum(i.qty * i.price), sum(p.amount), count(*) from orders o join items i on i.order_id = o.id join payments p on p.order_id = o.id group by o.id, o.customer order by o.id" > broken.txt
  psql -tA -F '|' -c "select o.id, coalesce((select sum(qty*price) from items where order_id = o.id)::text,'-'), coalesce((select sum(amount) from payments where order_id = o.id)::text,'-') from orders o order by o.id" > truth.txt
  psql -tA -F '|' -c "select o.id, i.sku, i.qty * i.price, p.amount from orders o join items i on i.order_id = o.id join payments p on p.order_id = o.id order by o.id, i.sku, p.amount" > rows.txt
  psql -tA -F '|' -c "select count(*), count(distinct o.id), count(*) = count(distinct o.id) from orders o join items i on i.order_id = o.id join payments p on p.order_id = o.id" > detect.txt
```

```task
id: fanout-aggregate-first
title: "Summing each side before joining them"
goal: |
  In `/home/learner/lab/joins/preagg`, the setup has created the same three tables.

  1. Write `pre.txt`: one line per order, `id|customer|goods|paid`, from a query that joins the
     orders to two derived tables, each already grouped by order id, with zeros where there is
     nothing, ordered by id.
  2. Write `lat.txt`: the same report written with two lateral subqueries instead, each
     aggregating inside itself.
  3. Write `same.txt`: the number of rows by which the id-and-goods pairs of the first report
     differ from those of the second, computed with `EXCEPT`.
  4. Write `distinct.txt`: one line per order, `id|goods|paid`, from the broken three-table join
     with `sum(distinct …)` on both totals, ordered by id.
folder: /home/learner/lab/joins/preagg
setup: |
  mkdir -p /home/learner/lab/joins/preagg
  rm -f /home/learner/lab/joins/preagg/*.txt
  psql -q -c "DROP TABLE IF EXISTS payments CASCADE" \
    -c "DROP TABLE IF EXISTS items CASCADE" \
    -c "DROP TABLE IF EXISTS orders CASCADE" \
    -c "CREATE TABLE orders (id int primary key, customer text)" \
    -c "CREATE TABLE items (order_id int references orders(id), sku text, qty int, price numeric(6,2))" \
    -c "CREATE TABLE payments (order_id int references orders(id), amount numeric(6,2))" \
    -c "INSERT INTO orders VALUES (1,'ana'),(2,'bo'),(3,'cy')" \
    -c "INSERT INTO items VALUES (1,'aa',2,10.00),(1,'bb',3,5.00),(2,'aa',1,7.00)" \
    -c "INSERT INTO payments VALUES (1,20.00),(1,15.00),(2,7.00)"
hints:
  - "Each derived table has at most one row per order id, so neither join can duplicate anything."
  - "The lateral form needs no outer join, because an aggregate with no GROUP BY always returns a row."
  - "`select count(*) from (q1 except q2) x` is zero when the two agree."
checks:
  - name: "Both totals correct, and the empty order back"
    run: cat /home/learner/lab/joins/preagg/pre.txt
    expect: |
      1|ana|35.00|35.00
      2|bo|7.00|7.00
      3|cy|0|0
  - name: "The same from two laterals"
    run: cat /home/learner/lab/joins/preagg/lat.txt
    expect: |
      1|ana|35.00|35.00
      2|bo|7.00|7.00
      3|cy|0|0
  - name: "No difference between the two fixes"
    run: cat /home/learner/lab/joins/preagg/same.txt
    expect: "0"
  - name: "Right here, for the wrong reason"
    run: cat /home/learner/lab/joins/preagg/distinct.txt
    expect: |
      1|35.00|35.00
      2|7.00|7.00
solution: |
  cd /home/learner/lab/joins/preagg
  psql -tA -F '|' -c "select o.id, o.customer, coalesce(ig.goods,0), coalesce(pg.paid,0) from orders o left join (select order_id, sum(qty*price) as goods from items group by order_id) ig on ig.order_id = o.id left join (select order_id, sum(amount) as paid from payments group by order_id) pg on pg.order_id = o.id order by o.id" > pre.txt
  psql -tA -F '|' -c "select o.id, o.customer, ig.goods, pg.paid from orders o cross join lateral (select coalesce(sum(qty*price),0) as goods from items where order_id = o.id) ig cross join lateral (select coalesce(sum(amount),0) as paid from payments where order_id = o.id) pg order by o.id" > lat.txt
  psql -tA -c "select count(*) from ((select o.id, coalesce(ig.goods,0) as goods from orders o left join (select order_id, sum(qty*price) as goods from items group by order_id) ig on ig.order_id = o.id) except (select o.id, ig.goods from orders o cross join lateral (select coalesce(sum(qty*price),0) as goods from items where order_id = o.id) ig)) x" > same.txt
  psql -tA -F '|' -c "select o.id, sum(distinct i.qty * i.price), sum(distinct p.amount) from orders o join items i on i.order_id = o.id join payments p on p.order_id = o.id group by o.id order by o.id" > distinct.txt
```

```task
id: fanout-the-duplicate
title: "When the patch fails and where the duplicate came from"
goal: |
  In `/home/learner/lab/joins/dupes`, the setup has created the same three tables plus a `skus`
  lookup table holding `aa` twice.

  1. Add a third item to order 1 with sku `cc`, quantity 2 and price 10.00 — the same line value
     as the item `aa`. Then write `break.txt`: one line per order, `id|wrong|right`, where
     `wrong` is `sum(distinct …)` over the join to items and `right` is a correlated subquery
     over items, ordered by id. Remove the extra item afterwards.
  2. Write `lookup.txt`: one line, `a|b|c|d`, the number of items, the number of rows when items
     is joined to `skus` on the sku, the true total of quantity times price, and the total over
     that join.
  3. Write `left.txt`: one line, `a|b|c`, from orders left joined to items: the count of rows,
     the count of item order ids, and the count of distinct order ids.
  4. Write `tests.txt`: one line, `a|b`, whether the row count equals the distinct order count in
     the three-table join, and in the orders-to-pre-aggregated-items join.
folder: /home/learner/lab/joins/dupes
setup: |
  mkdir -p /home/learner/lab/joins/dupes
  rm -f /home/learner/lab/joins/dupes/*.txt
  psql -q -c "DROP TABLE IF EXISTS skus CASCADE" \
    -c "DROP TABLE IF EXISTS payments CASCADE" \
    -c "DROP TABLE IF EXISTS items CASCADE" \
    -c "DROP TABLE IF EXISTS orders CASCADE" \
    -c "CREATE TABLE orders (id int primary key, customer text)" \
    -c "CREATE TABLE items (order_id int references orders(id), sku text, qty int, price numeric(6,2))" \
    -c "CREATE TABLE payments (order_id int references orders(id), amount numeric(6,2))" \
    -c "CREATE TABLE skus (sku text, label text)" \
    -c "INSERT INTO orders VALUES (1,'ana'),(2,'bo'),(3,'cy')" \
    -c "INSERT INTO items VALUES (1,'aa',2,10.00),(1,'bb',3,5.00),(2,'aa',1,7.00)" \
    -c "INSERT INTO payments VALUES (1,20.00),(1,15.00),(2,7.00)" \
    -c "INSERT INTO skus VALUES ('aa','alpha'),('bb','beta'),('aa','alpha again')"
hints:
  - "Two items at 20.00 each should contribute 40, and sum distinct contributes 20."
  - "The lookup table has one sku twice, so every item carrying it matches twice."
  - "The last check needs no join to payments; a derived table grouped by order id cannot fan out."
checks:
  - name: "Thirty-five where fifty-five was owed"
    run: cat /home/learner/lab/joins/dupes/break.txt
    expect: |
      1|35.00|55.00
      2|7.00|7.00
  - name: "Three items, five rows, and a bigger total"
    run: cat /home/learner/lab/joins/dupes/lookup.txt
    expect: "3|5|42.00|69.00"
  - name: "Three answers to three different questions"
    run: cat /home/learner/lab/joins/dupes/left.txt
    expect: "4|3|3"
  - name: "The test fails on one and passes on the other"
    run: cat /home/learner/lab/joins/dupes/tests.txt
    expect: "f|t"
solution: |
  cd /home/learner/lab/joins/dupes
  psql -q -c "insert into items values (1,'cc',2,10.00)"
  psql -tA -F '|' -c "select o.id, sum(distinct i.qty * i.price), (select sum(qty*price) from items where order_id = o.id) from orders o join items i on i.order_id = o.id group by o.id order by o.id" > break.txt
  psql -q -c "delete from items where sku = 'cc'"
  psql -tA -F '|' -c "select (select count(*) from items), (select count(*) from items i join skus s on s.sku = i.sku), (select sum(qty*price) from items), (select sum(i.qty*i.price) from items i join skus s on s.sku = i.sku)" > lookup.txt
  psql -tA -F '|' -c "select (select count(*) from orders o left join items i on i.order_id = o.id), (select count(i.order_id) from orders o left join items i on i.order_id = o.id), (select count(distinct o.id) from orders o left join items i on i.order_id = o.id)" > left.txt
  psql -tA -F '|' -c "select (select count(*) = count(distinct o.id) from orders o join items i on i.order_id = o.id join payments p on p.order_id = o.id), (select count(*) = count(distinct o.id) from orders o left join (select order_id, sum(qty*price) as goods from items group by order_id) ig on ig.order_id = o.id)" > tests.txt
```
