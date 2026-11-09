---
id: normal-forms
title: "Normal forms"
summary: "Normalisation has a reputation for being theory, and it is the most practical theory in the subject: every rule in it is a repair for a way a table can lie to you. This lesson takes one wide table of orders with a list stuffed into a text column and walks it to third normal form one dependency at a time, writes a function that finds the dependencies in the data instead of guessing them, shows the insertion, update and deletion anomaly each step removes, checks that the decomposition joins back to exactly what it started with, goes one step further to Boyce-Codd and finds the constraint that step gives away, and ends on the two engines that know about functional dependencies in their GROUP BY and the one that cannot add a foreign key to an existing table at all."
minutes: 50
objectives:
  - Recognise a repeating group in a text column and say which three questions it makes expensive
  - Split a repeating group into rows, and find the composite key that the split created
  - Write a query that tests whether one set of columns determines another in the data you have
  - Tell a partial dependency from a transitive one, and name the anomaly each produces
  - Take a table to second normal form by moving a part-key dependency into its own table
  - Take a table to third normal form by moving a non-key dependency into its own table
  - Prove a decomposition is lossless by joining it back and comparing both directions
  - Say what Boyce-Codd normal form asks for beyond third, and when it is worth having
  - Name a constraint that a Boyce-Codd decomposition can no longer express
  - Read the finished shape out of the catalog, and explain why it is bigger on five rows
sources:
  - title: "PostgreSQL constraints"
    url: https://www.postgresql.org/docs/18/ddl-constraints.html
  - title: "PostgreSQL SELECT and the GROUP BY clause"
    url: https://www.postgresql.org/docs/18/sql-select.html
resources:
  - kind: reference
    title: "MySQL detection of functional dependence"
    url: https://dev.mysql.com/doc/refman/8.4/en/group-by-functional-dependence.html
  - kind: reference
    title: "SQLite ALTER TABLE"
    url: https://www.sqlite.org/lang_altertable.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

A normal form is not a style rule. Each one is the answer to a specific way a table can hold two
facts in one place and then let them drift apart. First normal form is about a column that holds a
list. Second is about a column that depends on part of a key. Third is about a column that depends
on another column rather than on the key. Each step is a decomposition - one table becomes two -
and each step buys you something you can point at: a statement that becomes possible, an update
that stops being able to go wrong, a row that can exist on its own.

This lesson does the walk on one table, with every step measured. The table is a plausible one: the
sort of thing that gets written in an afternoon, with the order and the customer and the items all
in one row, because that is the shape the screen wanted.

Clear the ground first. These objects are the whole lesson and the reset is the same list in
reverse.
```console runnable
$ psql -q -c "DROP VIEW IF EXISTS nf_v" -c "DROP TABLE IF EXISTS nf_items, nf_orders, nf_products, nf_customers, nf_wide, nf_t3, nf_teaches, nf_enrol" -c "DROP FUNCTION IF EXISTS nf_fd(text, text, text)"
```

## One table that holds everything

Here is the afternoon's work. An order has a date, a customer, the customer's city, a list of what
was bought, and a total.
```console runnable
$ psql -c "CREATE TABLE nf_wide (order_id int, ordered date, customer text, customer_city text, items text, total numeric(10,2))"
CREATE TABLE
$ psql -q -c "INSERT INTO nf_wide VALUES (1, '2026-03-01', 'ada', 'leeds', 'tea:2,mug:1', 12.50), (2, '2026-03-02', 'ada', 'leeds', 'mug:3', 15.00), (3, '2026-03-02', 'bob', 'york', 'tea:1', 3.50), (4, '2026-03-03', 'cyd', 'leeds', 'pot:1,tea:4', 24.00), (5, '2026-03-04', 'bob', 'york', 'teapot:1', 30.00)"
$ psql -c "select * from nf_wide order by order_id"
 order_id |  ordered   | customer | customer_city |    items    | total
----------+------------+----------+---------------+-------------+-------
        1 | 2026-03-01 | ada      | leeds         | tea:2,mug:1 | 12.50
        2 | 2026-03-02 | ada      | leeds         | mug:3       | 15.00
        3 | 2026-03-02 | bob      | york          | tea:1       |  3.50
        4 | 2026-03-03 | cyd      | leeds         | pot:1,tea:4 | 24.00
        5 | 2026-03-04 | bob      | york          | teapot:1    | 30.00
(5 rows)
```

Five orders, three customers, two cities, and an `items` column that holds a small language of its
own: a stock code, a colon, a quantity, and a comma between the pairs. Everybody has written this
column. It reads well on a screen and it is a trap in every query.

Start with the question the business will ask first: how many orders contain tea?
```console runnable
$ psql -tA -F '|' -c "select count(*) filter (where items like '%tea%'), count(*) filter (where items like '%teapot%') from nf_wide"
4|1
```

Four, says the `LIKE`. The right answer is three. The fifth order contains a teapot, and `%tea%`
cannot tell a stock code from the start of a longer one. The second count is the proof: one of the
four matches is the teapot. There is no pattern that fixes this in general - a code that is a
prefix of another code will always match, and a code that contains a comma or a colon would break
the parse the other way.

To get the real answer the list has to be taken apart. `string_to_array` splits on the comma,
`unnest` turns the array into rows, and `split_part` takes the two halves of each pair.
```console runnable
$ psql -c "select order_id, split_part(x, ':', 1) as sku, split_part(x, ':', 2)::int as qty from nf_wide, unnest(string_to_array(items, ',')) x order by order_id, sku"
 order_id |  sku   | qty
----------+--------+-----
        1 | mug    |   1
        1 | tea    |   2
        2 | mug    |   3
        3 | tea    |   1
        4 | pot    |   1
        4 | tea    |   4
        5 | teapot |   1
(7 rows)
```

Seven rows out of five, which is the first useful number in the lesson: the table holds seven
facts about what was bought and has nowhere to put them. Now the count is honest.
```console runnable
$ psql -tAc "select count(distinct order_id) from nf_wide, unnest(string_to_array(items, ',')) x where split_part(x, ':', 1) = 'tea'"
3
```

Three. The cost of that honesty is in the plan.
```console runnable
$ psql -c "explain (costs off) select count(distinct order_id) from nf_wide, unnest(string_to_array(items, ',')) x where split_part(x, ':', 1) = 'tea'"
                               QUERY PLAN
-------------------------------------------------------------------------
 Aggregate
   ->  Sort
         Sort Key: nf_wide.order_id
         ->  Nested Loop
               ->  Seq Scan on nf_wide
               ->  Function Scan on unnest x
                     Filter: (split_part(x, ':'::text, 1) = 'tea'::text)
(7 rows)
```

A sequential scan over every order, a function scan to expand each one, and the filter applied to
the expanded rows. No index can help: there is nothing to index. The filter is on the output of a
function of a function of a column, and even an expression index could only serve the exact
expression it was built for. See [[indexes]] for what an index can and cannot be built on.

Two more things the column cannot do. It cannot stop you writing `tea:2,tea:3` for the same order,
it cannot hold a quantity the database will check is a number, and its length is a guess that will
one day be wrong.
```console runnable
$ psql -tA -F '|' -c "select max(length(items)), count(*) filter (where items like '%,%') from nf_wide"
11|2
```

Eleven characters at the widest and two of the five rows holding more than one item. On five rows
nothing hurts. On five million, the question about tea reads the whole table every time it is
asked.

First normal form says: one value per column per row. No lists, no repeating groups, no
`item1, item2, item3` columns either - which is the same mistake with a fixed ceiling instead of a
comma.

## Splitting the list off

The repair is a table of its own. The orders keep what belongs to an order, and each item becomes a
row.
```console runnable
$ psql -c "CREATE TABLE nf_orders (order_id int primary key, ordered date, customer text, customer_city text, total numeric(10,2))"
CREATE TABLE
$ psql -c "INSERT INTO nf_orders select order_id, ordered, customer, customer_city, total from nf_wide"
INSERT 0 5
```

Then the items, with the order they belong to as a foreign key. The expansion from the last section
is the migration.
```console runnable
$ psql -c "CREATE TABLE nf_items (order_id int references nf_orders, sku text, qty int)"
CREATE TABLE
$ psql -c "INSERT INTO nf_items select order_id, split_part(x, ':', 1), split_part(x, ':', 2)::int from nf_wide, unnest(string_to_array(items, ',')) x"
INSERT 0 7
```

Seven rows, which is the number the expansion predicted.
```console runnable
$ psql -c "select * from nf_items order by order_id, sku"
 order_id |  sku   | qty
----------+--------+-----
        1 | mug    |   1
        1 | tea    |   2
        2 | mug    |   3
        3 | tea    |   1
        4 | pot    |   1
        4 | tea    |   4
        5 | teapot |   1
(7 rows)
```

The same question is now a filter on a column.
```console runnable
$ psql -tAc "select count(distinct order_id) from nf_items where sku = 'tea'"
3
```

Three, and this time an index can answer it.
```console runnable
$ psql -c "CREATE INDEX nf_items_sku_idx ON nf_items (sku)"
CREATE INDEX
$ psql -c "explain (costs off) select count(distinct order_id) from nf_items where sku = 'tea'"
                QUERY PLAN
-------------------------------------------
 Aggregate
   ->  Sort
         Sort Key: order_id
         ->  Seq Scan on nf_items
               Filter: (sku = 'tea'::text)
(5 rows)
```

The plan still says sequential scan, and that is the planner being right: seven rows live in one
page, and reading one page beats reading an index and then the page. Turning sequential scans off
is the way to see that the index can answer the query at all - never as a setting to leave on, only
as a question you ask the planner.
```console runnable
$ psql -c "set enable_seqscan = off" -c "explain (costs off) select count(distinct order_id) from nf_items where sku = 'tea'"
SET
                        QUERY PLAN
-----------------------------------------------------------
 Aggregate
   ->  Sort
         Sort Key: order_id
         ->  Index Scan using nf_items_sku_idx on nf_items
               Index Cond: (sku = 'tea'::text)
(5 rows)
```

`Index Scan using nf_items_sku_idx`, with the comparison as an index condition rather than a
filter. On a large table that is the difference the split bought. [[explain-and-the-planner]] is
where the two shapes are read properly.

The split also created a key. An item row is identified by the order it is on and the code of the
product; neither column alone is unique. The test for that is a count against a distinct count.
```console runnable
$ psql -tA -F '|' -c "select count(*), count(distinct (order_id, sku)) from nf_items"
7|7
```

Seven rows, seven distinct pairs. That is evidence, not proof - but it is the evidence you need
before declaring the key, and declaring it is what turns the evidence into a rule.
```console runnable
$ psql -c "ALTER TABLE nf_items ADD PRIMARY KEY (order_id, sku)"
ALTER TABLE
$ psql -c "INSERT INTO nf_items VALUES (1, 'tea', 9)" 2>&1 | head -3
ERROR:  duplicate key value violates unique constraint "nf_items_pkey"
DETAIL:  Key (order_id, sku)=(1, tea) already exists.
```

Now the same order cannot carry the same product twice, and the error names the pair it refused.
More on what a primary key is and what it costs in [[constraints]].

## Finding the dependencies instead of guessing them

Everything from here on is about functional dependencies: X determines Y when every row that
agrees on X agrees on Y. The textbook finds them by reading the domain. You can also find them in
the data, and when you are normalising a table somebody else wrote, the data is often all you
have.

The test is one query: group by the determinant and count the distinct values of the dependent. A
determinant that leaves more than one value anywhere is not a determinant. Wrapping it in a
function makes it something you can run on a whole list of candidates.
```console runnable
$ psql -q -c 'CREATE FUNCTION nf_fd(tbl text, det text, dep text) RETURNS bigint LANGUAGE plpgsql AS $f$ DECLARE n bigint; BEGIN EXECUTE format($q$select count(*) from (select %s from %s group by %s having count(distinct (%s)) > 1) s$q$, det, tbl, det, dep) INTO n; RETURN n; END $f$'
```

`EXECUTE format(...)` builds the statement out of the three names and runs it; the function returns
the number of groups that break the dependency, so zero means the dependency holds in this data.
Dollar quoting keeps the inner statement readable - see [[functions-and-procedures]] for the shape
in general.

Try it by hand first. Does the customer determine the city?
```console runnable
$ psql -c "select customer, count(distinct customer_city) as cities from nf_orders group by customer order by customer"
 customer | cities
----------+--------
 ada      |      1
 bob      |      1
 cyd      |      1
(3 rows)
```

One city each, so the dependency holds. The function says the same thing in one number, and says
it about three candidates at once.
```console runnable
$ psql -tA -F '|' -c "select nf_fd('nf_orders', 'order_id', 'customer'), nf_fd('nf_orders', 'customer', 'customer_city'), nf_fd('nf_orders', 'customer_city', 'customer')"
0|0|1
```

Read that row carefully. The order determines the customer - of course, the order is the key. The
customer determines the city - that is a real dependency and the reason this table is not in third
normal form yet. The city does not determine the customer, and the one violating group is visible
in a sentence.
```console runnable
$ psql -c "select customer_city, string_agg(distinct customer, ', ' order by customer) as customers from nf_orders group by customer_city order by customer_city"
 customer_city | customers
---------------+-----------
 leeds         | ada, cyd
 york          | bob
(2 rows)
```

Leeds has two customers, so city determines nothing. Dependencies have a direction and it matters
which way round you test them.

One warning about this method, and it is the whole warning. Data can refute a dependency; it cannot
prove one. Add one order where a customer appears in a second city and the dependency that held a
moment ago is gone.
```console runnable
$ psql -q -c "INSERT INTO nf_orders VALUES (6, '2026-03-05', 'ada', 'hull', 44.00)"
$ psql -tA -F '|' -c "select nf_fd('nf_orders', 'customer', 'customer_city'), count(*) from nf_orders"
1|6
$ psql -q -c "DELETE FROM nf_orders WHERE order_id = 6"
```

One violating group out of six rows. Nothing about the schema changed; the schema never said
anything about it. That is the point: a dependency you found in the data is a hypothesis about the
domain, and the only way to make it a fact is to write it down as a constraint.

## Second normal form: a column that depends on part of the key

Here is the next mistake, and it is the common one. The item row knows the product code, and
somebody wanted the product's name on the invoice line, so the name went into the item table.
```console runnable
$ psql -c "ALTER TABLE nf_items ADD COLUMN product_name text"
ALTER TABLE
$ psql -q -c "UPDATE nf_items SET product_name = initcap(sku) || ' (loose leaf)' WHERE sku = 'tea'" -c "UPDATE nf_items SET product_name = initcap(sku) WHERE sku <> 'tea'"
$ psql -c "select * from nf_items order by order_id, sku"
 order_id |  sku   | qty |   product_name
----------+--------+-----+------------------
        1 | mug    |   1 | Mug
        1 | tea    |   2 | Tea (loose leaf)
        2 | mug    |   3 | Mug
        3 | tea    |   1 | Tea (loose leaf)
        4 | pot    |   1 | Pot
        4 | tea    |   4 | Tea (loose leaf)
        5 | teapot |   1 | Teapot
(7 rows)
```

It looks harmless. The name is right on every row. And the dependency is there in the data.
```console runnable
$ psql -tA -F '|' -c "select nf_fd('nf_items', 'sku', 'product_name'), nf_fd('nf_items', '(order_id, sku)', 'qty')"
0|0
```

The code determines the name - zero violations - and the full key determines the quantity, which is
as it should be. But the code is only half of the key. That is a partial dependency, and second
normal form is exactly the rule against it: in a table whose key is composite, every non-key
column must depend on the whole key, not part of it.

The cost is an update anomaly, and it is not theoretical. Rename the product on one line.
```console runnable
$ psql -q -c "UPDATE nf_items SET product_name = 'Tea (green)' WHERE order_id = 1 AND sku = 'tea'"
$ psql -c "select sku, count(*) as rows, count(distinct product_name) as names from nf_items group by sku order by sku"
  sku   | rows | names
--------+------+-------
 mug    |    2 |     1
 pot    |    1 |     1
 tea    |    3 |     2
 teapot |    1 |     1
(4 rows)
```

Three rows for tea and two different names among them. The table now holds two answers to one
question and no way to say which is right.
```console runnable
$ psql -tA -F '|' -c "select nf_fd('nf_items', 'sku', 'product_name'), sum(length(product_name)), count(distinct sku) from nf_items"
1|58|4
```

The dependency is broken - one violating group - and the storage number says why this happens:
fifty-eight bytes of product name for four distinct products. The name is stored once per item
line, so every line is an opportunity to disagree.

The repair is a table whose key is the thing the name actually depends on.
```console runnable
$ psql -q -c "UPDATE nf_items SET product_name = 'Tea (loose leaf)' WHERE sku = 'tea'"
$ psql -c "CREATE TABLE nf_products (sku text primary key, product_name text)"
CREATE TABLE
$ psql -c "INSERT INTO nf_products select distinct sku, product_name from nf_items"
INSERT 0 4
```

Four products from seven item rows. Then the column comes off the item table and the code becomes
a reference instead.
```console runnable
$ psql -c "ALTER TABLE nf_items DROP COLUMN product_name"
ALTER TABLE
$ psql -c "ALTER TABLE nf_items ADD CONSTRAINT nf_items_sku_fk FOREIGN KEY (sku) REFERENCES nf_products (sku)"
ALTER TABLE
```

The product name now lives in exactly one row per product.
```console runnable
$ psql -c "select * from nf_products order by sku"
  sku   |   product_name
--------+------------------
 mug    | Mug
 pot    | Pot
 tea    | Tea (loose leaf)
 teapot | Teapot
(4 rows)
```

Three things got better and each one is visible. The update anomaly is gone, because there is one
row to change.
```console runnable
$ psql -q -c "UPDATE nf_products SET product_name = 'Tea (green)' WHERE sku = 'tea'"
$ psql -tA -F '|' -c "select count(*), count(distinct p.product_name) from nf_items i join nf_products p on p.sku = i.sku where i.sku = 'tea'"
3|1
```

One statement, three item rows affected, one name. The insertion anomaly is gone too: a product can
exist before anybody orders it, which the old shape could not express without inventing an order.
```console runnable
$ psql -c "INSERT INTO nf_products VALUES ('cup', 'Cup')"
INSERT 0 1
$ psql -tA -F '|' -c "select (select count(*) from nf_products), (select count(distinct sku) from nf_items)"
5|4
```

Five products, four of them ordered. And the deletion anomaly is gone in the other direction - the
last item row for a product can be deleted without losing the product, and the product cannot be
deleted while item rows point at it.
```console runnable
$ psql -c "DELETE FROM nf_products WHERE sku = 'mug'" 2>&1 | head -3
ERROR:  update or delete on table "nf_products" violates foreign key constraint "nf_items_sku_fk" on table "nf_items"
DETAIL:  Key (sku)=(mug) is still referenced from table "nf_items".
```

The foreign key is what makes that refusal possible. Before the split there was nothing to refuse:
deleting the last tea line deleted the only record that tea had a name.

## Third normal form: a column that depends on another column

The orders table has the same disease in its other form. Its key is a single column, so there is no
part of the key to depend on - but `customer_city` does not depend on the order at all. It depends
on the customer, and the customer depends on the order.
```console runnable
$ psql -tA -F '|' -c "select nf_fd('nf_orders', 'order_id', 'customer'), nf_fd('nf_orders', 'customer', 'customer_city'), nf_fd('nf_orders', 'order_id', 'customer_city')"
0|0|0
```

All three hold: the order determines the customer, the customer determines the city, and therefore
the order determines the city. That last one is a transitive dependency, and third normal form is
the rule against it - every non-key column must depend on the key, the whole key, and nothing but
the key.

The repair is the same move as before.
```console runnable
$ psql -c "CREATE TABLE nf_customers (customer text primary key, customer_city text)"
CREATE TABLE
$ psql -c "INSERT INTO nf_customers select distinct customer, customer_city from nf_orders"
INSERT 0 3
```

Three customers. Then the column comes off the orders table.
```console runnable
$ psql -c "ALTER TABLE nf_orders DROP COLUMN customer_city"
ALTER TABLE
$ psql -c "ALTER TABLE nf_orders ADD CONSTRAINT nf_orders_customer_fk FOREIGN KEY (customer) REFERENCES nf_customers (customer)"
ALTER TABLE
```

And the city is a fact about a customer again.
```console runnable
$ psql -c "select * from nf_customers order by customer"
 customer | customer_city
----------+---------------
 ada      | leeds
 bob      | york
 cyd      | leeds
(3 rows)
```

Now the check that makes a decomposition trustworthy. A decomposition is lossless when joining the
pieces back gives exactly the original rows - no fewer, no extra. Both directions of an `EXCEPT`
answer that in one query.
```console runnable
$ psql -tA -F '|' -c "with back as (select o.order_id, o.ordered, o.customer, c.customer_city, o.total from nf_orders o join nf_customers c on c.customer = o.customer) select (select count(*) from back), (select count(*) from (select order_id, ordered, customer, customer_city, total from nf_wide except select * from back) d), (select count(*) from (select * from back except select order_id, ordered, customer, customer_city, total from nf_wide) d)"
5|0|0
```

Five rows back, nothing in the original that the join does not produce, nothing in the join that
was not in the original. The join is on a key, which is what guarantees it; a decomposition that
splits on a non-key column is where rows multiply. [[joins]] has the arithmetic.

What third normal form bought here is a customer who can move house.
```console runnable
$ psql -q -c "UPDATE nf_customers SET customer_city = 'hull' WHERE customer = 'ada'"
$ psql -c "select o.order_id, o.customer, c.customer_city from nf_orders o join nf_customers c on c.customer = o.customer order by o.order_id"
 order_id | customer | customer_city
----------+----------+---------------
        1 | ada      | hull
        2 | ada      | hull
        3 | bob      | york
        4 | cyd      | leeds
        5 | bob      | york
(5 rows)
$ psql -q -c "UPDATE nf_customers SET customer_city = 'leeds' WHERE customer = 'ada'"
```

One update, two orders now in Hull, and no row anywhere still claiming Leeds. In the wide table that
same change was an update to every order the customer had ever placed, with a transaction around it
and a window in which half the rows disagreed.

## Boyce-Codd: when the determinant is not a key

Third normal form has a gap, and it opens when a table has more than one candidate key. The
textbook example is a timetable and it is worth building, because this is the one case where the
rule stops being obvious.

A pupil takes a subject with a tutor. The key is the pupil and the subject. Each tutor teaches
exactly one subject.
```console runnable
$ psql -c "CREATE TABLE nf_enrol (student text, course text, teacher text, primary key (student, course))"
CREATE TABLE
$ psql -q -c "INSERT INTO nf_enrol VALUES ('ada', 'sql', 'codd'), ('bob', 'sql', 'codd'), ('ada', 'maths', 'boole'), ('cyd', 'maths', 'boole'), ('bob', 'logic', 'tarski')"
$ psql -c "select * from nf_enrol order by student, course"
 student | course | teacher
---------+--------+---------
 ada     | maths  | boole
 ada     | sql    | codd
 bob     | logic  | tarski
 bob     | sql    | codd
 cyd     | maths  | boole
(5 rows)
```

Five enrolments, three tutors. Both dependencies hold.
```console runnable
$ psql -tA -F '|' -c "select nf_fd('nf_enrol', '(student, course)', 'teacher'), nf_fd('nf_enrol', 'teacher', 'course'), count(*), count(distinct teacher) from nf_enrol"
0|0|5|3
```

The key determines the tutor, zero violations. The tutor determines the subject, zero violations.
And the tutor is not a key: five rows, three tutors. That is the Boyce-Codd violation - a
determinant that is not a candidate key. Third normal form does not catch it, because the subject
is part of a candidate key, and third normal form only polices columns that are not.

The anomaly is the familiar one wearing a timetable.
```console runnable
$ psql -c "select teacher, count(*) as rows, count(distinct course) as courses from nf_enrol group by teacher order by teacher"
 teacher | rows | courses
---------+------+---------
 boole   |    2 |       1
 codd    |    2 |       1
 tarski  |    1 |       1
(3 rows)
```

Boole appears twice and teaches one subject, so the fact that Boole teaches maths is stored twice.
Change it in one place and the table disagrees with itself.
```console runnable
$ psql -q -c "UPDATE nf_enrol SET course = 'logic' WHERE teacher = 'boole' AND student = 'ada'"
$ psql -tA -F '|' -c "select nf_fd('nf_enrol', 'teacher', 'course'), count(*) from nf_enrol" 2>&1 | head -3
1|5
```

One violating group. There is also a fact the table cannot hold at all: a tutor who has no pupils
yet teaches a subject, and there is no row to put that in.

The decomposition splits the determinant out, exactly as before.
```console runnable
$ psql -q -c "UPDATE nf_enrol SET course = 'maths' WHERE teacher = 'boole'" 2>&1 | head -3
$ psql -c "CREATE TABLE nf_teaches (teacher text primary key, course text)"
CREATE TABLE
$ psql -c "INSERT INTO nf_teaches select distinct teacher, course from nf_enrol"
INSERT 0 3
```

Three tutors with their subjects, and then the pairs.
```console runnable
$ psql -c "CREATE TABLE nf_t3 (student text, teacher text references nf_teaches, primary key (student, teacher))"
CREATE TABLE
$ psql -c "INSERT INTO nf_t3 select distinct student, teacher from nf_enrol"
INSERT 0 5
$ psql -c "select * from nf_teaches order by teacher"
 teacher | course
---------+--------
 boole   | maths
 codd    | sql
 tarski  | logic
(3 rows)
```

The join is lossless.
```console runnable
$ psql -tA -F '|' -c "select (select count(*) from nf_t3 t join nf_teaches h on h.teacher = t.teacher), (select count(*) from (select student, course from nf_enrol except select t.student, h.course from nf_t3 t join nf_teaches h on h.teacher = t.teacher) d)"
5|0
```

Five rows, nothing lost. And now the part that makes Boyce-Codd a judgement rather than a rule.
The original table had a primary key on the pupil and the subject, which said: a pupil takes a
subject once. After the split, nothing says that. Add a second tutor for an existing subject and
give a pupil both.
```console runnable
$ psql -q -c "INSERT INTO nf_teaches VALUES ('date', 'sql')" -c "INSERT INTO nf_t3 VALUES ('ada', 'date')"
$ psql -c "select t.student, h.course, count(*) from nf_t3 t join nf_teaches h on h.teacher = t.teacher group by t.student, h.course having count(*) > 1"
 student | course | count
---------+--------+-------
 ada     | sql    |     2
(1 row)
```

Ada now takes SQL twice, with two tutors, and both tables are perfectly happy: the tutor table has
unique tutors, the pair table has unique pupil and tutor pairs, and the constraint that was
violated spans the join. It cannot be written on either table. A trigger or a redundant column with
a unique index can enforce it, at the cost of the thing you were trying to avoid.

That is what the literature means by a decomposition that is not dependency preserving, and it is
why third normal form is the usual stopping point: it can always be reached without giving a
constraint away, and Boyce-Codd sometimes cannot.
```console runnable
$ psql -q -c "DELETE FROM nf_t3 WHERE student = 'ada' AND teacher = 'date'" -c "DELETE FROM nf_teaches WHERE teacher = 'date'"
```

## What the finished shape looks like

Four tables where there was one. The item table is where all the keys meet.
```console runnable
$ psql -c "\\d nf_items"
               Table "public.nf_items"
  Column  |  Type   | Collation | Nullable | Default
----------+---------+-----------+----------+---------
 order_id | integer |           | not null |
 sku      | text    |           | not null |
 qty      | integer |           |          |
Indexes:
    "nf_items_pkey" PRIMARY KEY, btree (order_id, sku)
    "nf_items_sku_idx" btree (sku)
Foreign-key constraints:
    "nf_items_order_id_fkey" FOREIGN KEY (order_id) REFERENCES nf_orders(order_id)
    "nf_items_sku_fk" FOREIGN KEY (sku) REFERENCES nf_products(sku)
```

Two not-null columns from the primary key, one index for the key and one for the code, and two
foreign keys - one up to the order, one across to the product. The catalog says the same thing
about every table at once.
```console runnable
$ psql -tA -F '|' -c "select conrelid::regclass, conname, contype from pg_constraint where connamespace = 'public'::regnamespace and conrelid::regclass::text like 'nf%' order by 1, 2"
nf_orders|nf_orders_customer_fk|f
nf_orders|nf_orders_order_id_not_null|n
nf_orders|nf_orders_pkey|p
nf_items|nf_items_order_id_fkey|f
nf_items|nf_items_order_id_not_null|n
nf_items|nf_items_pkey|p
nf_items|nf_items_sku_fk|f
nf_items|nf_items_sku_not_null|n
nf_products|nf_products_pkey|p
nf_products|nf_products_sku_not_null|n
nf_customers|nf_customers_customer_not_null|n
nf_customers|nf_customers_pkey|p
nf_enrol|nf_enrol_course_not_null|n
nf_enrol|nf_enrol_pkey|p
nf_enrol|nf_enrol_student_not_null|n
nf_teaches|nf_teaches_pkey|p
nf_teaches|nf_teaches_teacher_not_null|n
nf_t3|nf_t3_pkey|p
nf_t3|nf_t3_student_not_null|n
nf_t3|nf_t3_teacher_fkey|f
nf_t3|nf_t3_teacher_not_null|n
```

Primary keys, foreign keys and not-null constraints, with a letter for each kind: `p`, `f` and `n`.
Twenty-one rows of enforced truth where the wide table had none. [[the-catalogs]] is the tour of
these tables.

Now the honest part. On this data the normalised schema is bigger.
```console runnable
$ psql -tA -F '|' -c "select pg_size_pretty(pg_total_relation_size('nf_wide')), pg_size_pretty(pg_total_relation_size('nf_orders') + pg_total_relation_size('nf_items') + pg_total_relation_size('nf_products') + pg_total_relation_size('nf_customers'))"
16 kB|144 kB
```

Sixteen kilobytes against a hundred and forty-four. Four tables, four primary key indexes, one
extra index and the per-table overhead, against one heap of five rows. Normalisation is not a
space optimisation at this scale and nobody should claim it is: every table costs at least eight
kilobytes of index and a page of heap. What it saves is per-row repetition, which is a win that
arrives with the millionth row and not before. What it buys immediately is the constraints -
twenty-one of them - and the statements that became possible.

If the application wanted the old shape back, that is a view.
```console runnable
$ psql -c "CREATE VIEW nf_v AS select o.order_id, o.ordered, o.customer, c.customer_city, p.product_name, i.qty from nf_orders o join nf_customers c on c.customer = o.customer join nf_items i on i.order_id = o.order_id join nf_products p on p.sku = i.sku"
CREATE VIEW
$ psql -c "select * from nf_v order by order_id, product_name"
 order_id |  ordered   | customer | customer_city | product_name | qty
----------+------------+----------+---------------+--------------+-----
        1 | 2026-03-01 | ada      | leeds         | Mug          |   1
        1 | 2026-03-01 | ada      | leeds         | Tea (green)  |   2
        2 | 2026-03-02 | ada      | leeds         | Mug          |   3
        3 | 2026-03-02 | bob      | york          | Tea (green)  |   1
        4 | 2026-03-03 | cyd      | leeds         | Pot          |   1
        4 | 2026-03-03 | cyd      | leeds         | Tea (green)  |   4
        5 | 2026-03-04 | bob      | york          | Teapot       |   1
(7 rows)
```

The same seven rows the wide table was hiding, with one row per item instead of a list, and the
product name coming from the one place it lives. [[views]] is the rest of that story, and
denormalising on purpose - adding a derived column back, with a constraint to keep it honest - is
the next lesson but one.

One last thing PostgreSQL will tell you about dependencies, and it is a surprise the first time.
Grouping by a primary key lets you select any other column of that table, because the server knows
the key determines them.
```console runnable
$ psql -c "select order_id, customer from nf_orders group by order_id order by order_id"
 order_id | customer
----------+----------
        1 | ada
        2 | ada
        3 | bob
        4 | cyd
        5 | bob
(5 rows)
```

No aggregate on the customer, no complaint. Group by a column that is not a key and the rule comes
back.
```console runnable
$ psql -c "select customer, total from nf_orders group by customer" 2>&1 | head -4
ERROR:  column "nf_orders.total" must appear in the GROUP BY clause or be used in an aggregate function
LINE 1: select customer, total from nf_orders group by customer
                         ^
```

The server is doing the same reasoning this lesson has been doing by hand, and it will only do it
where a declared key justifies it. [[grouping-and-aggregates]] has the whole of that rule.

## Other engines

MySQL does the same reasoning, and says so in the error. Group by the primary key and the other
columns come along.
```console runnable
$ mysql learner -e "DROP TABLE IF EXISTS nf_o; CREATE TABLE nf_o (order_id int primary key, customer varchar(20), total decimal(10,2)); INSERT INTO nf_o VALUES (1, 'ada', 12.50), (2, 'ada', 15.00), (3, 'bob', 3.50); select order_id, customer from nf_o group by order_id;"
order_id	customer
1	ada
2	ada
3	bob
```

Group by something that is not a key and the message names the thing this lesson is about.
```console runnable
$ mysql learner -e "select customer, total from nf_o group by customer;" 2>&1 | head -3
ERROR 1055 (42000) at line 1: Expression #2 of SELECT list is not in GROUP BY clause and contains nonaggregated column 'learner.nf_o.total' which is not functionally dependent on columns in GROUP BY clause; this is incompatible with sql_mode=only_full_group_by
```

`not functionally dependent on columns in GROUP BY clause` - the term itself, in an error message,
in the default configuration. `ONLY_FULL_GROUP_BY` has been on by default since MySQL 5.7, and
turning it off is how people end up with a column whose value is whichever row the engine happened
to read last. The keys are in `information_schema` rather than a catalog of its own.
```console runnable
$ mysql learner -e "select table_name, constraint_name, constraint_type from information_schema.table_constraints where table_schema = 'learner' and table_name = 'nf_o';"
TABLE_NAME	CONSTRAINT_NAME	CONSTRAINT_TYPE
nf_o	PRIMARY	PRIMARY KEY
$ mysql learner -e "DROP TABLE nf_o"
```

SQLite is the interesting one, because normalising an existing database there is a different
operation. Foreign keys are off by default and the pragma is per connection.
```console runnable
$ mkdir -p /home/learner/lab/nf ; rm -f /home/learner/lab/nf/nf.db
$ sqlite3 /home/learner/lab/nf/nf.db "PRAGMA foreign_keys"
0
```

Zero. The reference in a column definition is parsed and remembered and not enforced, so a child
row can point at nothing at all.
```console runnable
$ sqlite3 /home/learner/lab/nf/nf.db "create table nf_p (sku text primary key, name text); create table nf_i (order_id int, sku text references nf_p (sku)); insert into nf_p values ('tea', 'Tea'); insert into nf_i values (1, 'nosuch'); select count(*) from nf_i;"
1
```

One row, pointing at a code that does not exist. Switch the pragma on in the same connection and
the same insert is refused.
```console runnable
$ sqlite3 /home/learner/lab/nf/nf.db "PRAGMA foreign_keys = ON; insert into nf_i values (2, 'nothing');" 2>&1 | head -3
Error: stepping, FOREIGN KEY constraint failed (19)
```

So the constraint was in the schema all along and only the enforcement was missing. What you cannot
do is add one to a table that was created without it.
```console runnable
$ sqlite3 /home/learner/lab/nf/nf.db "alter table nf_i add constraint nf_i_fk foreign key (sku) references nf_p (sku);" 2>&1 | head -3
Error: in prepare, near "constraint": syntax error
  alter table nf_i add constraint nf_i_fk foreign key (sku) references nf_p (sku
                       ^--- error here
$ sqlite3 /home/learner/lab/nf/nf.db ".schema nf_i"
CREATE TABLE nf_i (order_id int, sku text references nf_p (sku));
```

`ALTER TABLE` in SQLite can rename a table, rename a column, add a column and drop a column. It
cannot add a constraint. The documented answer is to rebuild: create the table you wanted, copy the
rows in, drop the old one, rename the new one into its place.
```console runnable
$ sqlite3 /home/learner/lab/nf/nf.db "PRAGMA foreign_keys = ON; create table nf_i2 (order_id int, sku text not null references nf_p (sku)); insert into nf_i2 select order_id, sku from nf_i where sku in (select sku from nf_p); drop table nf_i; alter table nf_i2 rename to nf_i; select count(*) from nf_i;"
0
$ sqlite3 /home/learner/lab/nf/nf.db ".schema nf_i"
CREATE TABLE IF NOT EXISTS "nf_i" (order_id int, sku text not null references nf_p (sku));
```

The copy filtered out the orphan - it was selected against the parent table on the way across -
and the rebuilt table has the not-null the original was missing. Zero rows is the honest outcome:
the one row that existed was never valid. Doing this safely means turning foreign keys off,
wrapping the four statements in a transaction and checking `PRAGMA foreign_key_check` before the
commit, which is the recipe the SQLite documentation spells out step by step.

## Check yourself

```quiz
id: nf-repeating-group
question: "A column holds a comma separated list of stock codes. Which three things does that cost you?"
options:
  - text: A pattern match that cannot tell a code from a longer code, an index that cannot be built, and a constraint that cannot be written
    correct: true
  - text: Only disk space, since the text is longer than the codes would be
    correct: false
  - text: Only readability, since the application has to split the string
    correct: false
  - text: Nothing, as long as every program agrees on the separator
    correct: false
explain: "The pattern is the one that bites first and quietly: a code that is a prefix of another will always match. The index and the constraint are the ones that bite later, when the table is large enough for a scan to hurt and old enough to hold a quantity that is not a number."
```

```quiz
id: nf-1nf
question: "What does first normal form ask for?"
options:
  - text: One value per column per row, so no lists and no numbered repeats either
    correct: true
  - text: A primary key on every table
    correct: false
  - text: No duplicate rows anywhere in the database
    correct: false
  - text: Every column in its own table
    correct: false
explain: "An item1, item2, item3 trio is the same mistake as a comma list with a ceiling added, and it fails for the same reason: the question you want to ask is about items, and the items are not rows."
```

```quiz
id: nf-key-evidence
question: "A count of rows and a count of distinct pairs come back equal. What have you learned?"
options:
  - text: That the pair is unique in the data you have, which is evidence for a key and not a rule
    correct: true
  - text: That the pair is a candidate key, proved
    correct: false
  - text: That the pair has a unique index on it
    correct: false
  - text: Nothing, because a distinct count over a pair is not meaningful
    correct: false
explain: "Declaring the primary key is what turns the evidence into a rule, and the duplicate the next insert tries to write is the proof that it worked."
```

```quiz
id: nf-fd-test
question: "A query groups by one column and counts the distinct values of another, keeping the groups with more than one. What can its answer prove?"
options:
  - text: That the dependency does not hold, if any group survives; it can never prove that it does
    correct: true
  - text: That the dependency holds, if no group survives
    correct: false
  - text: Both, as long as the table has more than a thousand rows
    correct: false
  - text: Neither; dependencies can only be read from the domain
    correct: false
explain: "Data refutes, it does not prove. One row that puts a customer in a second city is enough to kill the dependency, and no number of rows that agree can promise the next one will. The promise has to be written down as a constraint."
```

```quiz
id: nf-partial
question: "A table keyed on an order and a stock code also holds the product name. Which rule does that break, and what goes wrong?"
options:
  - text: Second normal form, because the name depends on part of the key - and the same product can end up with two names
    correct: true
  - text: Third normal form, because the name depends on another non-key column
    correct: false
  - text: First normal form, because the name is not atomic
    correct: false
  - text: Nothing, because the name is a fact about the line
    correct: false
explain: "The repair is a table whose key is the thing the name really depends on, and the payoff is three anomalies at once: one row to update, a product that can exist unordered, and a product that survives the deletion of its last line."
```

```quiz
id: nf-transitive
question: "An orders table keyed on the order id holds the customer and the customer's city. Which rule does that break?"
options:
  - text: Third normal form, because the city depends on the customer, which depends on the key
    correct: true
  - text: Second normal form, because the city depends on part of the key
    correct: false
  - text: Boyce-Codd normal form, because the customer is a determinant
    correct: false
  - text: None of them, because the key does determine the city
    correct: false
explain: "The key does determine the city, transitively, and that is exactly the problem. Second normal form cannot be the answer because the key is a single column, so there is no part of it to depend on."
```

```quiz
id: nf-lossless
question: "How do you check that splitting one table into two lost nothing?"
options:
  - text: Join the pieces back and compare both directions of an EXCEPT against the original
    correct: true
  - text: Compare the row counts of the two new tables with the old one
    correct: false
  - text: Check that both new tables have a primary key
    correct: false
  - text: Count the columns, which must add up with one shared column
    correct: false
explain: "One direction finds rows you lost and the other finds rows you invented, and a split on a non-key column is where the second number stops being zero. The join being on a key is what makes the check come back clean."
```

```quiz
id: nf-bcnf
question: "What does Boyce-Codd normal form ask for beyond third?"
options:
  - text: That every determinant is a candidate key, including ones made of columns that belong to a key
    correct: true
  - text: That every table has exactly one candidate key
    correct: false
  - text: That no column is nullable
    correct: false
  - text: That every foreign key points at a primary key rather than a unique constraint
    correct: false
explain: "Third normal form only polices columns that are not part of any candidate key, which is the gap: a tutor who determines a subject, where the subject is half of the key, passes third and fails Boyce-Codd."
```

```quiz
id: nf-group-by-key
question: "Why does PostgreSQL allow a column with no aggregate when the GROUP BY names the table's primary key?"
options:
  - text: Because the key functionally determines every other column of that table, and the server knows it from the declaration
    correct: true
  - text: Because it silently picks the value from the first row of each group
    correct: false
  - text: Because a primary key group can only ever contain one row, so the column is an aggregate of one
    correct: false
  - text: It does not; the statement is refused like any other
    correct: false
explain: "It is the same reasoning as the rest of this lesson, done by the server, and it only happens where a declared key justifies it. MySQL does it too, and its refusal for the ungrouped case names functional dependence in so many words."
```

```mistakes
- mistake: Keeping a list in a text column because the screen shows it that way
  fix: Store the rows and build the string in the query. A string_agg in a view gives the screen what it wants, and the table keeps a shape you can filter, index and constrain.
- mistake: Replacing a comma list with item1, item2 and item3
  fix: That is the same mistake with a ceiling. The fourth item has nowhere to go and every query about items has to mention three columns.
- mistake: Trusting that a pair is unique because a distinct count says so today
  fix: Declare the primary key. The count is evidence about the rows you have; the constraint is a promise about the rows you have not seen.
- mistake: Testing a dependency in one direction and assuming the other
  fix: Run it both ways. A customer determining a city says nothing about a city determining a customer, and the second one is usually false.
- mistake: Treating a clean dependency query as proof that the dependency holds
  fix: Read it as a refutation that failed. One future row can break it, which is why the finding belongs in a constraint and not in a comment.
- mistake: Copying a product name onto every order line so the invoice can be printed from one table
  fix: Join to the product table, or build a view that does. A name copied per line is a name that can disagree with itself per line.
- mistake: Normalising past third normal form by reflex
  fix: Check what the next split gives away. Boyce-Codd can cost you a constraint that spans the join, and a constraint you can no longer write is worse than a fact stored twice under a key.
- mistake: Splitting a table on a column that is not a key of either piece
  fix: Join it back and compare both directions. Rows that appear in the join and not in the original are the sign that the split was on the wrong column.
- mistake: Expecting the normalised schema to be smaller
  fix: Measure it. Every table costs a page of heap and a page or more of index, so on a small table the normalised version is bigger; the saving is per repeated row and arrives with scale.
- mistake: Adding a foreign key to an existing SQLite table with ALTER TABLE
  fix: Rebuild the table. SQLite can add and drop and rename columns and cannot add a constraint, so the recipe is a new table, a copy, a drop and a rename - inside a transaction, with the foreign key check run before the commit.
```

## Practice

```task
id: xn-one-value-per-column
title: "Take a list out of a column"
goal: |
  Work in `/home/learner/lab/nf-lab/first`. The setup has built `xn_wide (ticket_id int, raised
  date, reporter text, tags text, hours numeric(5,2))` with five rows, where `tags` holds a comma
  separated list and one row is tagged `buildfarm` rather than `build`.

  Measure the trap the list sets, then split it off into `xn_tickets` keyed on the ticket and
  `xn_tags` keyed on the ticket and the tag together, with the tag rows pointing back at the
  tickets.

  Write four files:

  1. `trap.txt`: one line, pipe separated - the number of rows whose `tags` column contains the
     text `build` anywhere, and the number of tickets that really carry the tag `build`.
  2. `rows.txt`: one line, pipe separated - the number of rows in `xn_tickets` and in `xn_tags`
     after the split.
  3. `dup.txt`: two lines, the error and its detail when the tag `bug` is added to ticket 1 a
     second time.
  4. `top.txt`: one line per tag, `tag|tickets`, most used first and alphabetical within a count.
folder: /home/learner/lab/nf-lab/first
setup: |
  mkdir -p /home/learner/lab/nf-lab/first
  rm -f /home/learner/lab/nf-lab/first/*.txt
  psql -q -c "DROP TABLE IF EXISTS xn_tags, xn_tickets, xn_wide" 2>/dev/null
  psql -q -c "CREATE TABLE xn_wide (ticket_id int, raised date, reporter text, tags text, hours numeric(5,2))" 2>/dev/null
  psql -q -c "INSERT INTO xn_wide VALUES (1, '2026-04-01', 'ada', 'bug,ui', 1.50), (2, '2026-04-01', 'bob', 'bug', 0.25), (3, '2026-04-02', 'ada', 'ui,docs,bug', 4.00), (4, '2026-04-03', 'cyd', 'build', 2.00), (5, '2026-04-04', 'bob', 'buildfarm', 0.50)" 2>/dev/null
hints:
  - "string_to_array splits the column on the comma and unnest turns the array into rows, which is both the honest count and the migration."
  - "The composite primary key can go in the CREATE TABLE, and the foreign key is a references clause on the ticket column."
  - "Ordering by the count descending and then by the tag is what makes the last file come out the same way twice."
checks:
  - name: The pattern match counts a tag that is not there
    run: cd /home/learner/lab/nf-lab/first && test -s trap.txt && cat trap.txt
    expect: "2|1"
  - name: Five tickets and eight tag rows
    run: cd /home/learner/lab/nf-lab/first && test -s rows.txt && cat rows.txt
    expect: "5|8"
  - name: The key refuses the same tag twice on one ticket
    run: cd /home/learner/lab/nf-lab/first && test -s dup.txt && cat dup.txt
    expect: |
      ERROR:  duplicate key value violates unique constraint "xn_tags_pkey"
      DETAIL:  Key (ticket_id, tag)=(1, bug) already exists.
  - name: The tags can be counted now
    run: cd /home/learner/lab/nf-lab/first && test -s top.txt && cat top.txt
    expect: |
      bug|3
      ui|2
      build|1
      buildfarm|1
      docs|1
solution: |
  cd ~/lab/nf-lab/first
  psql -q -tA -F '|' -c "select count(*) filter (where tags like '%build%'), (select count(distinct ticket_id) from xn_wide, unnest(string_to_array(tags, ',')) t where t = 'build') from xn_wide" > trap.txt
  psql -q -c "CREATE TABLE xn_tickets (ticket_id int primary key, raised date, reporter text, hours numeric(5,2))"
  psql -q -c "INSERT INTO xn_tickets select ticket_id, raised, reporter, hours from xn_wide"
  psql -q -c "CREATE TABLE xn_tags (ticket_id int references xn_tickets, tag text, primary key (ticket_id, tag))"
  psql -q -c "INSERT INTO xn_tags select ticket_id, t from xn_wide, unnest(string_to_array(tags, ',')) t"
  psql -q -tA -F '|' -c "select (select count(*) from xn_tickets), (select count(*) from xn_tags)" > rows.txt
  psql -c "INSERT INTO xn_tags VALUES (1, 'bug')" 2>&1 | head -2 > dup.txt
  psql -q -tA -F '|' -c "select tag, count(*) from xn_tags group by tag order by 2 desc, 1" > top.txt
  cat trap.txt rows.txt dup.txt top.txt
```

```task
id: xn-find-the-dependencies
title: "Find the dependencies, then split on them"
goal: |
  Work in `/home/learner/lab/nf-lab/third`. The setup has built `xn_sales (sale_id int primary key,
  sold date, clerk text, clerk_branch text, sku text, product text, qty int)` with eight rows.

  Find out which of four candidate dependencies hold in the data, then take the table to third
  normal form: a table of clerks keyed on the clerk, a table of products keyed on the code, and a
  sales table holding the key, the date, the quantity and a foreign key to each of the other two.

  Write four files:

  1. `fd.txt`: one line, pipe separated - the number of violating groups for the clerk determining
     the branch, the code determining the product, the branch determining the clerk, and the
     product determining the code, in that order.
  2. `split.txt`: one line, pipe separated - the number of rows in the clerk table, the product
     table and the sales table.
  3. `back.txt`: one line, pipe separated - the number of rows the three-way join produces, the
     number of original rows it does not produce, and the number of rows it produces that were not
     in the original.
  4. `cons.txt`: one line per table and constraint kind, `table|contype|count`, for the primary
     keys and the foreign keys of the three new tables only, in table name order.
folder: /home/learner/lab/nf-lab/third
setup: |
  mkdir -p /home/learner/lab/nf-lab/third
  rm -f /home/learner/lab/nf-lab/third/*.txt
  psql -q -c "DROP TABLE IF EXISTS xn_s, xn_clerks, xn_prod, xn_sales" 2>/dev/null
  psql -q -c "CREATE TABLE xn_sales (sale_id int primary key, sold date, clerk text, clerk_branch text, sku text, product text, qty int)" 2>/dev/null
  psql -q -c "INSERT INTO xn_sales VALUES (1, '2026-05-01', 'ada', 'leeds', 'tea', 'Tea', 2), (2, '2026-05-01', 'ada', 'leeds', 'mug', 'Mug', 1), (3, '2026-05-02', 'bob', 'york', 'tea', 'Tea', 3), (4, '2026-05-02', 'cyd', 'leeds', 'pot', 'Pot', 1), (5, '2026-05-03', 'bob', 'york', 'mug', 'Mug', 4), (6, '2026-05-03', 'ada', 'leeds', 'pot', 'Pot', 2), (7, '2026-05-04', 'cyd', 'leeds', 'tea', 'Tea', 1), (8, '2026-05-04', 'bob', 'york', 'pot', 'Pot', 5)" 2>/dev/null
hints:
  - "A violating group is one value of the determinant with more than one distinct value of the dependent, which is a group by with a having clause."
  - "Build each new table with a select distinct out of the wide one, and add the foreign keys after the rows are in."
  - "The constraint kinds are a letter each in the catalog, and filtering to the two you want keeps the not-null rows out of the file."
checks:
  - name: Three of the four dependencies hold
    run: cd /home/learner/lab/nf-lab/third && test -s fd.txt && cat fd.txt
    expect: "0|0|1|0"
  - name: Three clerks, three products, eight sales
    run: cd /home/learner/lab/nf-lab/third && test -s split.txt && cat split.txt
    expect: "3|3|8"
  - name: The join gives back exactly what it started with
    run: cd /home/learner/lab/nf-lab/third && test -s back.txt && cat back.txt
    expect: "8|0|0"
  - name: Two foreign keys and three primary keys, declared
    run: cd /home/learner/lab/nf-lab/third && test -s cons.txt && cat cons.txt
    expect: |
      xn_clerks|p|1
      xn_prod|p|1
      xn_s|f|2
      xn_s|p|1
solution: |
  cd ~/lab/nf-lab/third
  psql -q -tA -F '|' -c "select (select count(*) from (select clerk from xn_sales group by clerk having count(distinct clerk_branch) > 1) a), (select count(*) from (select sku from xn_sales group by sku having count(distinct product) > 1) b), (select count(*) from (select clerk_branch from xn_sales group by clerk_branch having count(distinct clerk) > 1) c), (select count(*) from (select product from xn_sales group by product having count(distinct sku) > 1) d)" > fd.txt
  psql -q -c "CREATE TABLE xn_clerks (clerk text primary key, clerk_branch text)"
  psql -q -c "INSERT INTO xn_clerks select distinct clerk, clerk_branch from xn_sales"
  psql -q -c "CREATE TABLE xn_prod (sku text primary key, product text)"
  psql -q -c "INSERT INTO xn_prod select distinct sku, product from xn_sales"
  psql -q -c "CREATE TABLE xn_s (sale_id int primary key, sold date, clerk text references xn_clerks, sku text references xn_prod, qty int)"
  psql -q -c "INSERT INTO xn_s select sale_id, sold, clerk, sku, qty from xn_sales"
  psql -q -tA -F '|' -c "select (select count(*) from xn_clerks), (select count(*) from xn_prod), (select count(*) from xn_s)" > split.txt
  psql -q -tA -F '|' -c "with back as (select s.sale_id, s.sold, s.clerk, c.clerk_branch, s.sku, p.product, s.qty from xn_s s join xn_clerks c on c.clerk = s.clerk join xn_prod p on p.sku = s.sku) select (select count(*) from back), (select count(*) from (select * from xn_sales except select * from back) d), (select count(*) from (select * from back except select * from xn_sales) d)" > back.txt
  psql -q -tA -F '|' -c "select conrelid::regclass::text as t, contype, count(*) from pg_constraint where contype in ('p', 'f') and conrelid::regclass::text in ('xn_clerks', 'xn_prod', 'xn_s') group by 1, 2 order by 1, 2" > cons.txt
  cat fd.txt split.txt back.txt cons.txt
```

```task
id: xn-boyce-codd
title: "A determinant that is not a key, and the constraint it costs"
goal: |
  Work in `/home/learner/lab/nf-lab/bcnf`. The setup has built `xn_slot (pupil text, subject text,
  tutor text, primary key (pupil, subject))` with five rows, where each tutor teaches exactly one
  subject.

  Show that the table passes third normal form and fails Boyce-Codd, split it into `xn_tutors`
  keyed on the tutor and `xn_pairs` keyed on the pupil and the tutor, check the split lost nothing,
  and then demonstrate the constraint the split can no longer express by adding a second tutor for
  an existing subject and giving one pupil both tutors.

  Write four files:

  1. `fd.txt`: one line, pipe separated - the violating groups for the key determining the tutor,
     the violating groups for the tutor determining the subject, the number of rows, and the number
     of distinct tutors.
  2. `split.txt`: one line per tutor, `tutor|subject`, in tutor order.
  3. `back.txt`: one line, pipe separated - the number of rows the join of the two new tables
     produces, the number of original rows it does not produce, and the number of rows it produces
     that were not in the original.
  4. `lost.txt`: one line, `pupil|subject|count` for the pupil and subject that the joined tables
     now hold twice.
folder: /home/learner/lab/nf-lab/bcnf
setup: |
  mkdir -p /home/learner/lab/nf-lab/bcnf
  rm -f /home/learner/lab/nf-lab/bcnf/*.txt
  psql -q -c "DROP TABLE IF EXISTS xn_pairs, xn_tutors, xn_slot" 2>/dev/null
  psql -q -c "CREATE TABLE xn_slot (pupil text, subject text, tutor text, primary key (pupil, subject))" 2>/dev/null
  psql -q -c "INSERT INTO xn_slot VALUES ('ada', 'sql', 'codd'), ('bob', 'sql', 'codd'), ('ada', 'maths', 'boole'), ('cyd', 'maths', 'boole'), ('bob', 'logic', 'tarski')" 2>/dev/null
hints:
  - "A determinant made of two columns can be grouped as a pair, and the distinct count of the dependent goes in the having clause either way."
  - "The pairs table keeps the pupil and the tutor only, because the subject arrives through the tutor."
  - "The lost constraint shows up as a group with a count above one once a second tutor shares a subject."
checks:
  - name: Both dependencies hold and the tutor is not unique
    run: cd /home/learner/lab/nf-lab/bcnf && test -s fd.txt && cat fd.txt
    expect: "0|0|5|3"
  - name: Three tutors, one subject each
    run: cd /home/learner/lab/nf-lab/bcnf && test -s split.txt && cat split.txt
    expect: |
      boole|maths
      codd|sql
      tarski|logic
  - name: The split lost nothing
    run: cd /home/learner/lab/nf-lab/bcnf && test -s back.txt && cat back.txt
    expect: "5|0|0"
  - name: The old primary key is no longer enforceable
    run: cd /home/learner/lab/nf-lab/bcnf && test -s lost.txt && cat lost.txt
    expect: "ada|sql|2"
solution: |
  cd ~/lab/nf-lab/bcnf
  psql -q -tA -F '|' -c "select (select count(*) from (select pupil, subject from xn_slot group by pupil, subject having count(distinct tutor) > 1) a), (select count(*) from (select tutor from xn_slot group by tutor having count(distinct subject) > 1) b), (select count(*) from xn_slot), (select count(distinct tutor) from xn_slot)" > fd.txt
  psql -q -c "CREATE TABLE xn_tutors (tutor text primary key, subject text)"
  psql -q -c "INSERT INTO xn_tutors select distinct tutor, subject from xn_slot"
  psql -q -c "CREATE TABLE xn_pairs (pupil text, tutor text references xn_tutors, primary key (pupil, tutor))"
  psql -q -c "INSERT INTO xn_pairs select distinct pupil, tutor from xn_slot"
  psql -q -tA -F '|' -c "select tutor, subject from xn_tutors order by tutor" > split.txt
  psql -q -tA -F '|' -c "with back as (select p.pupil, t.subject, p.tutor from xn_pairs p join xn_tutors t on t.tutor = p.tutor) select (select count(*) from back), (select count(*) from (select pupil, subject, tutor from xn_slot except select pupil, subject, tutor from back) d), (select count(*) from (select pupil, subject, tutor from back except select pupil, subject, tutor from xn_slot) d)" > back.txt
  psql -q -c "INSERT INTO xn_tutors VALUES ('date', 'sql')" -c "INSERT INTO xn_pairs VALUES ('ada', 'date')"
  psql -q -tA -F '|' -c "select p.pupil, t.subject, count(*) from xn_pairs p join xn_tutors t on t.tutor = p.tutor group by 1, 2 having count(*) > 1" > lost.txt
  cat fd.txt split.txt back.txt lost.txt
```
