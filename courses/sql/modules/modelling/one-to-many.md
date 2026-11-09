---
id: one-to-many
title: "One-to-many"
summary: "A customer has orders, an order has lines, a post has comments: one-to-many is the relationship almost every table is in, and it is built out of exactly one decision - which side holds the column. This lesson builds the pair, queries it in both directions, then does it wrongly with an array on the parent to see what that costs, and spends the rest of its length on the two things that are actually hard: whether the link may be empty, and what happens to the children when the parent is deleted. All five referential actions get run, the difference between the two refusals is read off the error message, the foreign key's hidden triggers are counted, the index the database does not create is measured, and the pair of tables that need each other is made to work with a deferred constraint."
minutes: 50
objectives:
  - Put the foreign key on the side that can hold it, and say why the other side cannot
  - Query a parent and its children in both directions, counting children correctly
  - Explain what an array of child keys gives up that a child table keeps
  - Decide whether a link is mandatory or optional, and declare that decision
  - Run all five referential actions and describe what each leaves behind
  - Tell the two refusals apart, and say which one can be deferred to commit time
  - Find the internal triggers a foreign key installs, on both tables
  - Measure what a missing index on the child side costs a parent delete
  - Turn a one-to-many into an at-most-one with a constraint on the child
  - Make two tables that reference each other possible to populate
sources:
  - title: "PostgreSQL constraints"
    url: https://www.postgresql.org/docs/18/ddl-constraints.html
  - title: "PostgreSQL SET CONSTRAINTS"
    url: https://www.postgresql.org/docs/18/sql-set-constraints.html
resources:
  - kind: reference
    title: "MySQL foreign key constraints"
    url: https://dev.mysql.com/doc/refman/8.4/en/create-table-foreign-keys.html
  - kind: reference
    title: "SQLite foreign key support"
    url: https://www.sqlite.org/foreignkeys.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

One-to-many is the relationship you will model most often and the one with the fewest choices in it. A customer has many orders and an order belongs to one customer; a post has many comments and a comment belongs to one post. There is no symmetry here, and that asymmetry decides everything: the side that belongs to exactly one thing can hold a column naming that thing, and the side that has many cannot, because a column holds one value.

So the foreign key goes on the many side. Always. That is the whole of the first decision, and the rest of the lesson is about the two decisions that follow it and are easy to get wrong: whether that column may be null, and what the database should do to the children when their parent is deleted. The first is a modelling question with two honest answers. The second has five answers, all of them legal, and choosing by accident - which is what happens when nobody writes a referential action - gets you the one that refuses deletes forever.

Everything here is in one database and the tables are small except where something has to be measured. Start clean.

## The shape

Two tables, a generated key on each, and the link declared once.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS om_items, om_notes, om_orders, om_customers, om_arr, om_sent, om_kid, om_mf, om_mp, om_x, om_a, om_b, om_big, om_bigp, om_r, om_na"
$ psql -c "CREATE TABLE om_customers (customer_id int generated always as identity primary key, name text not null)"
CREATE TABLE
$ psql -c "INSERT INTO om_customers (name) VALUES ('ada'), ('bob'), ('cyd') RETURNING customer_id, name"
 customer_id | name
-------------+------
           1 | ada
           2 | bob
           3 | cyd
(3 rows)

INSERT 0 3
$ psql -c "CREATE TABLE om_orders (order_id int generated always as identity primary key, customer_id int not null references om_customers, placed date not null, total numeric(10,2) not null)"
CREATE TABLE
$ psql -c "INSERT INTO om_orders (customer_id, placed, total) VALUES (1, '2026-07-01', 12.50), (1, '2026-07-03', 7.25), (2, '2026-07-02', 30.00), (2, '2026-07-04', 4.00), (2, '2026-07-05', 18.75)"
INSERT 0 5
$ psql -c "\d om_orders"
                             Table "public.om_orders"
   Column    |     Type      | Collation | Nullable |           Default
-------------+---------------+-----------+----------+------------------------------
 order_id    | integer       |           | not null | generated always as identity
 customer_id | integer       |           | not null |
 placed      | date          |           | not null |
 total       | numeric(10,2) |           | not null |
Indexes:
    "om_orders_pkey" PRIMARY KEY, btree (order_id)
Foreign-key constraints:
    "om_orders_customer_id_fkey" FOREIGN KEY (customer_id) REFERENCES om_customers(customer_id)
```


Read the table description from the bottom up. The foreign key constraint was named after the table, the column and the word fkey, because nothing was given a name - and a name is worth giving when you intend to alter it later, which we will. The column is `not null`, so every order has a customer. And there is one index, on the primary key, which is the only index either statement created - hold that thought for the section where it matters.

The relationship answers questions from the parent's side with a left join.

```console runnable
$ psql -c "select c.customer_id, c.name, count(o.order_id) as orders, coalesce(sum(o.total), 0) as spent from om_customers c left join om_orders o using (customer_id) group by c.customer_id, c.name order by c.customer_id"
 customer_id | name | orders | spent
-------------+------+--------+-------
           1 | ada  |      2 | 19.75
           2 | bob  |      3 | 52.75
           3 | cyd  |      0 |     0
(3 rows)
```


A left join keeps the parent that has no children, which is exactly why it is the right join for this question: cyd placed no orders, and the row saying so is part of the answer. The count and the sum are both aggregates over the child side, and the coalesce is there because the sum of no rows is null rather than zero. [[grouping-and-aggregates]] has the general case.

There is a trap hiding in that query, and it is the single most common mistake in reporting SQL.

```console runnable
$ psql -tA -F '|' -c "select count(o.order_id), count(*) from om_customers c left join om_orders o using (customer_id)"
5|6
```


Five against six. `count(*)` counts rows of the join, and the join has a row for cyd with nothing in it; `count(o.order_id)` counts rows where that column is not null, which is the number of orders. The first number is wrong by exactly the number of childless parents, and it is wrong silently - which is why the habit of counting a child column rather than counting star is worth forming now.

The other direction - parents with no children at all - is a subquery.

```console runnable
$ psql -c "select name from om_customers c where not exists (select 1 from om_orders o where o.customer_id = c.customer_id) order by name"
 name
------
 cyd
(1 row)
```


## Asking in both directions

The join from the child's side needs no left anything, because every child has a parent.

```console runnable
$ psql -c "select c.name, o.order_id, o.total from om_customers c join om_orders o using (customer_id) order by c.name, o.order_id"
 name | order_id | total
------+----------+-------
 ada  |        1 | 12.50
 ada  |        2 |  7.25
 bob  |        3 | 30.00
 bob  |        4 |  4.00
 bob  |        5 | 18.75
(5 rows)
```


Five rows, one per order, each carrying its customer's name. This is the query the foreign key exists for. [[joins]] covers the forms; the point here is that the link is one condition long because the key is one column.

A question that comes up constantly is the latest child per parent, and the clean answer is a lateral join.

```console runnable
$ psql -c "select c.name, l.order_id, l.total from om_customers c left join lateral (select order_id, total from om_orders o where o.customer_id = c.customer_id order by placed desc, order_id desc limit 1) l on true order by c.name"
 name | order_id | total
------+----------+-------
 ada  |        2 |  7.25
 bob  |        5 | 18.75
 cyd  |          |
(3 rows)
```


One row per customer, the most recent order beside it, and a null pair for the customer with none. The subquery runs once per parent row and can see that row's columns, which is what `lateral` means; the `order by` inside it decides which child wins and the limit takes it. Without the `left`, cyd would disappear.

A count per parent can also be written as a correlated subquery in the select list, and membership can be written three ways.

```console runnable
$ psql -tA -F '|' -c "select c.name, (select count(*) from om_orders o where o.customer_id = c.customer_id) as orders from om_customers c order by c.name"
ada|2
bob|3
cyd|0
$ psql -c "select name from om_customers where customer_id in (select customer_id from om_orders) order by name"
 name
------
 ada
 bob
(2 rows)
```


Both are legitimate. The correlated count reads well and the planner usually turns it into the same aggregate the join produced. The `in` form answers the membership question without ever producing a child row, and `exists` answers the same question and is the form to reach for when the subquery might produce many rows per parent.

```console runnable
$ psql -c "explain (costs off) select name from om_customers c where exists (select 1 from om_orders o where o.customer_id = c.customer_id)"
                  QUERY PLAN
----------------------------------------------
 Hash Join
   Hash Cond: (c.customer_id = o.customer_id)
   ->  Seq Scan on om_customers c
   ->  Hash
         ->  HashAggregate
               Group Key: o.customer_id
               ->  Seq Scan on om_orders o
(7 rows)
```


Nothing in the plan says exists: the planner rewrote it into a join against the distinct customer numbers found in the child table, which is what a semi-join is. [[explain-and-the-planner]] reads these plans properly; [[subqueries-ctes-and-sets]] covers the three spellings and when they differ.

## The same thing upside down

It is worth doing it wrongly once, deliberately, because the wrong shape is tempting: keep the children's keys in an array on the parent and save yourself a table.

```console runnable
$ psql -c "CREATE TABLE om_arr (customer_id int primary key, order_ids int[])"
CREATE TABLE
$ psql -c "INSERT INTO om_arr VALUES (1, '{1,2}'), (2, '{3,4,5,999}')"
INSERT 0 2
```


Two rows, five real order numbers and one that does not exist - which the database was happy to accept, because an array of integers is not a reference to anything. Try to make it one.

```console runnable
$ psql -c "ALTER TABLE om_arr ADD FOREIGN KEY (order_ids) REFERENCES om_orders" 2>&1 | head -3
ERROR:  foreign key constraint "om_arr_order_ids_fkey" cannot be implemented
DETAIL:  Key columns "order_ids" of the referencing table and "order_id" of the referenced table are of incompatible types: integer[] and integer.
```


There is no such thing. A foreign key compares a value to a key, and the value here is an array; the types do not match and the constraint cannot be built. There is no syntax in PostgreSQL for a foreign key from each element of an array, which means that shape has no referential integrity at all, ever.

Querying it is possible, and that is what makes the shape survive long enough to hurt.

```console runnable
$ psql -c "select a.customer_id, o.order_id, o.total from om_arr a left join om_orders o on o.order_id = any (a.order_ids) order by a.customer_id, o.order_id"
 customer_id | order_id | total
-------------+----------+-------
           1 |        1 | 12.50
           1 |        2 |  7.25
           2 |        3 | 30.00
           2 |        4 |  4.00
           2 |        5 | 18.75
(5 rows)
$ psql -tA -F '|' -c "select count(*) from om_arr a, unnest(a.order_ids) x where not exists (select 1 from om_orders o where o.order_id = x)"
1
```


The join works - the condition is the array containment operator rather than an equality - and the broken element is findable with an unnest and a not exists. Both of those are work you would never have had to do, and the second one is a repair you would have to schedule rather than a constraint the database enforces.

The last cost is the one that scales.

```console runnable
$ psql -c "explain (costs off) select * from om_arr where 3 = any (order_ids)"
           QUERY PLAN
---------------------------------
 Seq Scan on om_arr
   Filter: (3 = ANY (order_ids))
(2 rows)
$ psql -c "DROP TABLE om_arr"
DROP TABLE
```


A sequential scan, filtering every row of the parent table, because a plain index cannot help a membership test against an array. [[more-data-types]] covers the array operators and the index type that can help one - and once you are reaching for that, you have rebuilt the child table badly. Arrays are for values that are genuinely one value with several parts: a vector, a set of flags, a short tag list. They are not for rows of another table.

## Required, or optional

Now the second decision. The link on `om_orders` is `not null`, so an order must name a customer, and the database refuses both ways of breaking that.

```console runnable
$ psql -c "INSERT INTO om_orders (customer_id, placed, total) VALUES (999, '2026-07-06', 1.00)" 2>&1 | head -3
ERROR:  insert or update on table "om_orders" violates foreign key constraint "om_orders_customer_id_fkey"
DETAIL:  Key (customer_id)=(999) is not present in table "om_customers".
```


A customer who does not exist is a foreign key violation, and the detail names the value and the table it is missing from.

```console runnable
$ psql -c "INSERT INTO om_orders (customer_id, placed, total) VALUES (NULL, '2026-07-06', 1.00)" 2>&1 | head -3
ERROR:  null value in column "customer_id" of relation "om_orders" violates not-null constraint
DETAIL:  Failing row contains (7, null, 2026-07-06, 1.00).
```


No customer at all is a not-null violation, which is a different constraint failing - and notice the detail prints the whole failing row, including the key the identity column had already generated for it.

An optional link is the same column without the `not null`, and it means something specific: the child can exist without a parent, but it still cannot point at a parent that is not there.

```console runnable
$ psql -c "CREATE TABLE om_notes (note_id int generated always as identity primary key, customer_id int references om_customers, body text not null)"
CREATE TABLE
$ psql -c "INSERT INTO om_notes (customer_id, body) VALUES (1, 'called back'), (NULL, 'left on the answerphone')"
INSERT 0 2
```


A note about a customer, and a note about nobody, both accepted.

```console runnable
$ psql -c "INSERT INTO om_notes (customer_id, body) VALUES (999, 'who?')" 2>&1 | head -3
ERROR:  insert or update on table "om_notes" violates foreign key constraint "om_notes_customer_id_fkey"
DETAIL:  Key (customer_id)=(999) is not present in table "om_customers".
```


And a note about customer nine hundred and ninety-nine still refused. That is the whole point of a nullable foreign key: null is not a wrong value, it is the absence of a value, and the constraint only checks values that are there.

```console runnable
$ psql -tA -F '|' -c "select count(*) filter (where customer_id is not null), count(*) filter (where customer_id is null) from om_notes"
1|1
```


So the question to ask when modelling is not whether the column should be nullable but whether the child makes sense on its own. An order with no customer is nonsense; a note with no customer is a note about something else. Answer that, then declare it, and the database holds the answer for you.

Both constraints are in the catalog with everything that was decided about them.

```console runnable
$ psql -tA -F '|' -c "select conname, convalidated, pg_get_constraintdef(oid) from pg_constraint where conrelid in ('om_orders'::regclass, 'om_notes'::regclass) and contype = 'f' order by conname"
om_notes_customer_id_fkey|t|FOREIGN KEY (customer_id) REFERENCES om_customers(customer_id)
om_orders_customer_id_fkey|t|FOREIGN KEY (customer_id) REFERENCES om_customers(customer_id)
```


The definition is printed back in the form you would write it, and the valid flag is true because both constraints were checked against the rows that already existed when they were created. A constraint added with `NOT VALID` on a big table starts out false there - see [[constraints]] for that path, which matters for tables too large to lock.

## What a delete does

Here is where the accidental choice lives. No referential action was written on either foreign key, so both got the default - and the default refuses.

```console runnable
$ psql -c "DELETE FROM om_customers WHERE customer_id = 1" 2>&1 | head -3
ERROR:  update or delete on table "om_customers" violates foreign key constraint "om_orders_customer_id_fkey" on table "om_orders"
DETAIL:  Key (customer_id)=(1) is still referenced from table "om_orders".
```


That is `NO ACTION`, which is what the standard says a foreign key does when nothing else is said. The delete is refused because a child still references the row.

There is a second refusing action, `RESTRICT`, which looks identical until you put it in a transaction. Build one table of each.

```console runnable
$ psql -c "CREATE TABLE om_na (n_id int generated always as identity primary key, customer_id int not null references om_customers DEFERRABLE INITIALLY DEFERRED)"
CREATE TABLE
$ psql -c "CREATE TABLE om_r (r_id int generated always as identity primary key, customer_id int not null references om_customers ON DELETE RESTRICT)"
CREATE TABLE
$ psql -c "INSERT INTO om_na (customer_id) VALUES (3)" -c "INSERT INTO om_r (customer_id) VALUES (3)"
INSERT 0 1
INSERT 0 1
```


Now delete the parent inside a transaction and clean up after it in the same transaction.

```console runnable
$ psql -c "BEGIN" -c "DELETE FROM om_customers WHERE customer_id = 3" -c "DELETE FROM om_r WHERE customer_id = 3" -c "COMMIT" 2>&1 | head -6
BEGIN
ERROR:  update or delete on table "om_customers" violates RESTRICT setting of foreign key constraint "om_r_customer_id_fkey" on table "om_r"
DETAIL:  Key (customer_id)=(3) is referenced from table "om_r".
ERROR:  current transaction is aborted, commands ignored until end of transaction block
ROLLBACK
```


Two things to read here. The refusal came immediately, at the delete, not at the commit - so the later statement never ran and the transaction was aborted. And the message is different from the one before: it says the delete violates the RESTRICT setting of the constraint, which is how you tell the two apart in a log.

Clear that child out and try the same thing against the deferred one.

```console runnable
$ psql -c "DELETE FROM om_r WHERE customer_id = 3"
DELETE 1
$ psql -c "BEGIN" -c "DELETE FROM om_customers WHERE customer_id = 3" -c "select count(*) as customers from om_customers" -c "DELETE FROM om_na WHERE customer_id = 3" -c "COMMIT"
BEGIN
DELETE 1
 customers
-----------
         2
(1 row)

DELETE 1
COMMIT
```


It worked. The parent was deleted while a child still referenced it, the count in the middle shows the delete really happened, the child was deleted after it, and the check ran at commit time and found nothing to complain about. That is the real difference between the two refusing actions: `NO ACTION` can be deferred, `RESTRICT` cannot. The deferral is what lets you reorder work inside a transaction - delete the parent first, tidy the children second - and it is the only reason to prefer the default spelling over the explicit one.

```console runnable
$ psql -tA -F '|' -c "select (select count(*) from om_customers), (select count(*) from om_na), (select count(*) from om_r)"
2|0|0
$ psql -q -c "DROP TABLE om_r, om_na"
```


Both children are gone and so is the customer, and the two experiment tables can go with them.

### Cascade, and set null

The other three actions do something rather than refuse. Change both existing foreign keys and add a grandchild so there is something to cascade through.

```console runnable
$ psql -c "ALTER TABLE om_orders DROP CONSTRAINT om_orders_customer_id_fkey" -c "ALTER TABLE om_orders ADD FOREIGN KEY (customer_id) REFERENCES om_customers ON DELETE CASCADE"
ALTER TABLE
ALTER TABLE
$ psql -c "ALTER TABLE om_notes DROP CONSTRAINT om_notes_customer_id_fkey" -c "ALTER TABLE om_notes ADD FOREIGN KEY (customer_id) REFERENCES om_customers ON DELETE SET NULL"
ALTER TABLE
ALTER TABLE
$ psql -c "CREATE TABLE om_items (item_id int generated always as identity primary key, order_id int not null references om_orders ON DELETE CASCADE, sku text not null, qty int not null)"
CREATE TABLE
$ psql -c "INSERT INTO om_items (order_id, sku, qty) VALUES (1, 'tea', 2), (1, 'mug', 1), (2, 'pot', 1), (3, 'tea', 4)"
INSERT 0 4
```


The orders cascade from the customer, the items cascade from the order, and the notes are set to null instead. Count everything first.

```console runnable
$ psql -tA -F '|' -c "select (select count(*) from om_customers), (select count(*) from om_orders), (select count(*) from om_items), (select count(*) from om_notes where customer_id is not null)"
2|5|4|1
$ psql -c "DELETE FROM om_customers WHERE customer_id = 1"
DELETE 1
$ psql -tA -F '|' -c "select (select count(*) from om_customers), (select count(*) from om_orders), (select count(*) from om_items), (select count(*) from om_notes where customer_id is not null)"
1|3|1|0
```


One delete, and the counts tell the whole story: the customer went, both of that customer's orders went with it, three of the four items went because they belonged to those orders, and the note that referenced the customer was not deleted at all.

```console runnable
$ psql -c "select note_id, customer_id, body from om_notes order by note_id"
 note_id | customer_id |          body
---------+-------------+-------------------------
       1 |             | called back
       2 |             | left on the answerphone
(2 rows)
```


It was emptied. `ON DELETE SET NULL` turns the child's link into the absence of a link, which is only possible because that column is nullable - and the two notes are now indistinguishable, which is the honest cost of the action. Cascade through two levels is worth noticing too: nothing in the item's constraint mentions customers, and the items still went, because the cascade is recursive and runs the orders' own delete rules.

### The sentinel, and set default

The fifth action points the child at a default value instead.

```console runnable
$ psql -c "CREATE TABLE om_sent (s_id int generated always as identity primary key, customer_id int not null default 0 references om_customers ON DELETE SET DEFAULT, body text not null)"
CREATE TABLE
$ psql -c "INSERT INTO om_sent (customer_id, body) VALUES (2, 'belongs to bob')"
INSERT 0 1
```


The default is zero, and the plan is that zero is a real row meaning unknown. It is not there yet, and the delete shows what that costs.

```console runnable
$ psql -c "DELETE FROM om_customers WHERE customer_id = 2" 2>&1 | head -4
ERROR:  insert or update on table "om_sent" violates foreign key constraint "om_sent_customer_id_fkey"
DETAIL:  Key (customer_id)=(0) is not present in table "om_customers".
```


The action ran, set the child's column to zero, and then the foreign key checked zero and found no such customer - so the delete failed. `SET DEFAULT` is only safe when the default is a key that exists, which means creating the sentinel row deliberately, with an explicit key.

```console runnable
$ psql -c "INSERT INTO om_customers (customer_id, name) OVERRIDING SYSTEM VALUE VALUES (0, 'unknown')"
INSERT 0 1
$ psql -c "DELETE FROM om_customers WHERE customer_id = 2"
DELETE 1
```


Now it goes through.

```console runnable
$ psql -tA -F '|' -c "select s_id, customer_id, body from om_sent order by s_id"
1|0|belongs to bob
$ psql -tA -F '|' -c "select (select count(*) from om_orders), (select count(*) from om_items), (select count(*) from om_notes where customer_id is not null)"
0|0|0
```


The child survived the deletion of its parent and now points at the unknown customer, and the cascades took the rest of the orders and items with them on the way. That is the whole set of actions: two that refuse, one that deletes, one that empties the link, and one that redirects it.

## Links made of two columns

A parent keyed on two columns forces a child to carry both, and two features exist for exactly that case. First, a referential action can name which columns it touches.

```console runnable
$ psql -c "CREATE TABLE om_mp (region text, code text, name text not null, primary key (region, code))"
CREATE TABLE
$ psql -c "INSERT INTO om_mp VALUES ('eu', 'de', 'Germany'), ('eu', 'cz', 'Czechia')"
INSERT 0 2
$ psql -c "CREATE TABLE om_mf (m_id int generated always as identity primary key, region text, code text, note text, foreign key (region, code) references om_mp ON DELETE SET NULL (code))"
CREATE TABLE
```


The action says to set only the code to null rather than the whole pair, which is only legal with a column list and only for the set actions. Fill it in.

```console runnable
$ psql -c "INSERT INTO om_mf (region, code, note) VALUES ('eu', 'de', 'real pair')"
INSERT 0 1
$ psql -c "INSERT INTO om_mf (region, code, note) VALUES ('eu', NULL, 'half a pair')"
INSERT 0 1
```


A real pair, and a half pair - a region with no code - and the second one was accepted. By default a multi-column foreign key is `MATCH SIMPLE`, which skips the check entirely when any column of the key is null, so half a key is as good as no key at all.

```console runnable
$ psql -c "INSERT INTO om_mf (region, code, note) VALUES ('eu', 'xx', 'no such pair')" 2>&1 | head -3
ERROR:  insert or update on table "om_mf" violates foreign key constraint "om_mf_region_code_fkey"
DETAIL:  Key (region, code)=(eu, xx) is not present in table "om_mp".
```


A complete pair that does not exist is still refused, with both columns named in the detail.

```console runnable
$ psql -c "DELETE FROM om_mp WHERE code = 'de'"
DELETE 1
$ psql -tA -F '|' -c "select m_id, region, code, note from om_mf order by m_id"
1|eu||real pair
2|eu||half a pair
```


The parent went and the action set the code to null on the row that referenced it, leaving the region behind. That is what the column list bought: a child row that keeps the half of the key it still knows.

The other spelling refuses half keys outright.

```console runnable
$ psql -c "CREATE TABLE om_kid (k_id int generated always as identity primary key, region text, code text, foreign key (region, code) references om_mp MATCH FULL)"
CREATE TABLE
$ psql -c "INSERT INTO om_kid (region, code) VALUES ('eu', 'cz')"
INSERT 0 1
$ psql -c "INSERT INTO om_kid (region, code) VALUES ('eu', NULL)" 2>&1 | head -3
ERROR:  insert or update on table "om_kid" violates foreign key constraint "om_kid_region_code_fkey"
DETAIL:  MATCH FULL does not allow mixing of null and nonnull key values.
```


`MATCH FULL` says all or nothing, and the error says so in plain words. All null is the nothing, and it is still allowed.

```console runnable
$ psql -c "INSERT INTO om_kid (region, code) VALUES (NULL, NULL)"
INSERT 0 1
$ psql -tA -F '|' -c "select conname, pg_get_constraintdef(oid) from pg_constraint where conrelid in ('om_mf'::regclass, 'om_kid'::regclass) and contype = 'f' order by conname"
om_kid_region_code_fkey|FOREIGN KEY (region, code) REFERENCES om_mp(region, code) MATCH FULL
om_mf_region_code_fkey|FOREIGN KEY (region, code) REFERENCES om_mp(region, code) ON DELETE SET NULL (code)
```


Both definitions read back with their modifiers, which is the quickest way to find out what somebody else decided.

## The triggers, and the index nobody creates

A foreign key is not magic. It is implemented as a pair of internal triggers on each table - one to check inserts and updates on the child, one to run the action on the parent.

```console runnable
$ psql -tA -F '|' -c "select tgrelid::regclass::text as on_table, count(*) as internal_triggers, count(*) filter (where tgname like 'RI_ConstraintTrigger%') as ri from pg_trigger where tgisinternal and tgrelid in ('om_customers'::regclass, 'om_orders'::regclass, 'om_items'::regclass) group by 1 order by 1"
om_customers|6|6
om_items|2|2
om_orders|4|4
```


Eight on the parent, because four foreign keys currently reference it, and two for each foreign key on the child side. They are internal, they are called constraint triggers, and they are the reason a foreign key costs something on every insert and every delete - see [[triggers]] for the user-visible kind.

Now the thing that catches everybody.

```console runnable
$ psql -tA -F '|' -c "select indexname from pg_indexes where tablename = 'om_orders' order by 1"
om_orders_pkey
```


One index, on the primary key. Declaring a foreign key creates no index on the referencing column, even though the whole purpose of that column is to be looked up. PostgreSQL does not create it because it cannot know whether you need it; the consequence is that deleting a parent row has to find the children somehow, and without an index that means reading the whole child table. Build something big enough to feel it.

```console runnable
$ psql -c "CREATE TABLE om_bigp (p_id int generated always as identity primary key, pad text)"
CREATE TABLE
$ psql -c "INSERT INTO om_bigp (pad) select 'p' from generate_series(1, 10000)"
INSERT 0 10000
$ psql -c "CREATE TABLE om_big (c_id bigint generated always as identity primary key, p_id int not null references om_bigp, pad text)"
CREATE TABLE
$ psql -c "INSERT INTO om_big (p_id, pad) select 1 + (g % 9999), 'c' from generate_series(1, 200000) g"
INSERT 0 200000
$ psql -c "INSERT INTO om_bigp (pad) VALUES ('spare') RETURNING p_id"
 p_id
-------
 10001
(1 row)

INSERT 0 1
```


Ten thousand parents, two hundred thousand children spread across all but one of them, and two parents with no children at all.

```console runnable
$ psql -tA -F '|' -c "select count(*) filter (where p_id = 10000), count(*) filter (where p_id = 10001), count(*) filter (where p_id = 9999) from om_big"
0|0|20
```


Now delete a childless parent, with no index on the child side.

```console runnable
$ psql -q -c "\timing on" -c "DELETE FROM om_bigp WHERE p_id = 10000"
Time: 9.354 ms
```


Nine milliseconds to delete one row that nothing references, all of it spent proving that nothing references it by reading two hundred thousand rows. Add the index and do it again.

```console runnable
$ psql -c "CREATE INDEX om_big_p_id_idx ON om_big (p_id)"
CREATE INDEX
$ psql -q -c "\timing on" -c "DELETE FROM om_bigp WHERE p_id = 10001"
Time: 1.235 ms
```


Seven times faster, and the ratio grows with the child table. The same index makes the refusing case fast too.

```console runnable
$ psql -q -c "\timing on" -c "DELETE FROM om_bigp WHERE p_id = 9999" 2>&1 | head -4
ERROR:  update or delete on table "om_bigp" violates foreign key constraint "om_big_p_id_fkey" on table "om_big"
DETAIL:  Key (p_id)=(9999) is still referenced from table "om_big".
Time: 0.975 ms
```


The refusal arrived in about a millisecond rather than after a full scan, because the index found the first referencing row immediately.

```console runnable
$ psql -tA -F '|' -c "select seq_scan, idx_scan from pg_stat_user_tables where relname = 'om_big'"
6|2
```


The statistics confirm what happened: sequential scans of the child table while there was no index, index scans afterwards. [[monitoring]] covers that view properly.

And of course the index is the one your own joins want as well.

```console runnable
$ psql -c "explain (costs off) select count(*) from om_bigp p join om_big c using (p_id) where p.p_id = 42"
                         QUERY PLAN
-------------------------------------------------------------
 Aggregate
   ->  Nested Loop
         ->  Index Only Scan using om_bigp_pkey on om_bigp p
               Index Cond: (p_id = 42)
         ->  Bitmap Heap Scan on om_big c
               Recheck Cond: (p_id = 42)
               ->  Bitmap Index Scan on om_big_p_id_idx
                     Index Cond: (p_id = 42)
(8 rows)
$ psql -q -c "DROP TABLE om_big, om_bigp"
```


The rule, then: index every foreign key column you ever delete a parent of or join on, which in practice is every foreign key column. [[indexes]] has the shape of the index to choose when the column is part of a wider one.

## At most one child

A one-to-many becomes a one-to-at-most-one by constraining the child, not by changing the foreign key. The simplest version makes the child's foreign key its primary key.

```console runnable
$ psql -c "CREATE TABLE om_x (customer_id int primary key references om_customers ON DELETE CASCADE, vat_number text not null)"
CREATE TABLE
$ psql -c "INSERT INTO om_x VALUES (999, 'GB123')" 2>&1 | head -3
ERROR:  insert or update on table "om_x" violates foreign key constraint "om_x_customer_id_fkey"
DETAIL:  Key (customer_id)=(999) is not present in table "om_customers".
```


The constraint still refuses a customer that does not exist.

```console runnable
$ psql -c "INSERT INTO om_customers (name) VALUES ('dee') RETURNING customer_id"
 customer_id
-------------
           4
(1 row)

INSERT 0 1
$ psql -c "INSERT INTO om_x VALUES (4, 'GB123')"
INSERT 0 1
```


One row of extra detail per customer, which is what this shape is usually for: columns that only some customers have, kept out of the main table.

```console runnable
$ psql -c "INSERT INTO om_x VALUES (4, 'GB999')" 2>&1 | head -3
ERROR:  duplicate key value violates unique constraint "om_x_pkey"
DETAIL:  Key (customer_id)=(4) already exists.
```


And a second row for the same customer is refused by the primary key, which is the whole mechanism. A unique constraint on a nullable foreign key column gives the same thing with the row allowed to be absent.

```console runnable
$ psql -c "DELETE FROM om_customers WHERE customer_id = 4"
DELETE 1
$ psql -tA -F '|' -c "select count(*) from om_x"
0
```


The cascade takes the detail row with the customer, as it should: a row that cannot exist without its parent should not outlive it.

## Two tables that need each other

Sometimes the links are mandatory in both directions, and then there is a chicken and egg problem: neither row can be inserted first. The answer is a deferrable constraint.

```console runnable
$ psql -c "CREATE TABLE om_a (a_id int primary key, b_id int not null)"
CREATE TABLE
$ psql -c "CREATE TABLE om_b (b_id int primary key, a_id int not null references om_a)"
CREATE TABLE
$ psql -c "ALTER TABLE om_a ADD FOREIGN KEY (b_id) REFERENCES om_b DEFERRABLE INITIALLY DEFERRED"
ALTER TABLE
```


One ordinary foreign key and one deferrable, initially deferred. Outside a transaction the deferred one behaves like any other, because the statement is its own transaction.

```console runnable
$ psql -c "INSERT INTO om_a VALUES (1, 1)" 2>&1 | head -3
ERROR:  insert or update on table "om_a" violates foreign key constraint "om_a_b_id_fkey"
DETAIL:  Key (b_id)=(1) is not present in table "om_b".
```


Inside one, the order stops mattering.

```console runnable
$ psql -c "BEGIN" -c "INSERT INTO om_a VALUES (1, 1)" -c "INSERT INTO om_b VALUES (1, 1)" -c "COMMIT"
BEGIN
INSERT 0 1
INSERT 0 1
COMMIT
```


Both rows went in with each one referencing a row that did not exist yet, and the check ran at commit and found both. That is the only way to populate a mutually mandatory pair, and it is also how data loads work around ordering - see [[transactions]] for what else a transaction boundary buys.

Deferral is not an escape from the constraint, though.

```console runnable
$ psql -c "BEGIN" -c "INSERT INTO om_a VALUES (2, 2)" -c "COMMIT" 2>&1 | head -5
BEGIN
INSERT 0 1
ERROR:  insert or update on table "om_a" violates foreign key constraint "om_a_b_id_fkey"
DETAIL:  Key (b_id)=(2) is not present in table "om_b".
```


The insert succeeded and the commit failed, which means the transaction rolled back whole. A deferred constraint moves the check to commit time; it does not make it optional.

```console runnable
$ psql -tA -F '|' -c "select conname, condeferrable, condeferred from pg_constraint where conrelid in ('om_a'::regclass, 'om_b'::regclass) and contype = 'f' order by conname"
om_a_b_id_fkey|t|t
om_b_a_id_fkey|f|f
```


The catalog records both flags: whether the constraint may be deferred at all, and whether it starts out deferred. The second can be changed inside a transaction, and the first cannot.

```console runnable
$ psql -c "BEGIN" -c "SET CONSTRAINTS ALL DEFERRED" -c "INSERT INTO om_b VALUES (3, 3)" -c "INSERT INTO om_a VALUES (3, 3)" -c "COMMIT"
BEGIN
SET CONSTRAINTS
ERROR:  insert or update on table "om_b" violates foreign key constraint "om_b_a_id_fkey"
DETAIL:  Key (a_id)=(3) is not present in table "om_a".
ERROR:  current transaction is aborted, commands ignored until end of transaction block
ROLLBACK
```


That is the limit worth remembering: `SET CONSTRAINTS ALL DEFERRED` only affects constraints that were declared deferrable. The insert into the second table fired its own non-deferrable foreign key immediately and the transaction died there. If you want the option, it has to be in the schema.

## Other engines

MySQL supports foreign keys on InnoDB, and does one thing PostgreSQL does not.

```console runnable
$ mysql learner -e "DROP TABLE IF EXISTS om_c, om_p, om_m, om_mp2, om_sn"
$ mysql learner -e "create table om_p (id int primary key, name text) engine=innodb; create table om_c (id int primary key, p int, foreign key (p) references om_p (id) on delete cascade) engine=innodb; show create table om_c\G" 2>&1 | head -12
*************************** 1. row ***************************
       Table: om_c
Create Table: CREATE TABLE `om_c` (
  `id` int NOT NULL,
  `p` int DEFAULT NULL,
  PRIMARY KEY (`id`),
  KEY `p` (`p`),
  CONSTRAINT `om_c_ibfk_1` FOREIGN KEY (`p`) REFERENCES `om_p` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci
```


Look at the dump: beside the primary key there is a `KEY p (p)` that nobody asked for. MySQL creates an index on the referencing column automatically, because InnoDB requires one to enforce the constraint. That removes the trap from the previous section and takes away the choice.

The actions work the same way.

```console runnable
$ mysql learner -e "insert into om_p values (1, 'ada'); insert into om_c values (10, 1); delete from om_p where id = 1; select count(*) as kids from om_c;"
kids
0
```


The cascade took the child. And a bad key is refused with a numbered error that quotes the whole constraint definition.

```console runnable
$ mysql learner -e "insert into om_p values (2, 'bob'); insert into om_c values (20, 99);" 2>&1 | head -3
ERROR 1452 (23000) at line 1: Cannot add or update a child row: a foreign key constraint fails (`learner`.`om_c`, CONSTRAINT `om_c_ibfk_1` FOREIGN KEY (`p`) REFERENCES `om_p` (`id`) ON DELETE CASCADE)
```


Now the part that catches people migrating old schemas: the storage engine decides whether any of this is real.

```console runnable
$ mysql learner -e "create table om_m (id int primary key, p int, foreign key (p) references om_p (id)) engine=myisam; insert into om_m values (1, 99); select count(*) as orphans from om_m; show create table om_m\G" 2>&1 | head -14
orphans
1
*************************** 1. row ***************************
       Table: om_m
Create Table: CREATE TABLE `om_m` (
  `id` int NOT NULL,
  `p` int DEFAULT NULL,
  PRIMARY KEY (`id`),
  KEY `p` (`p`)
) ENGINE=MyISAM DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci
```


The same table on MyISAM accepted a child whose parent does not exist, and the dump shows why - the foreign key is not in it. MyISAM parses the clause and discards it, keeping only the index, with no error and no warning. A schema that was written for MyISAM may have had no referential integrity for years.

The checks can also be switched off per session, which is how dumps are restored out of order.

```console runnable
$ mysql learner -e "set foreign_key_checks = 0; insert into om_c values (30, 99); set foreign_key_checks = 1; select id, p from om_c;"
id	p
30	99
```


The orphan is in, and switching the checks back on does not go looking for it. That is the equivalent of a deferred constraint with no commit-time check at all, and it is why a restore should be followed by a verification pass.

One refusal is worth seeing, because PostgreSQL allows the same thing and fails later.

```console runnable
$ mysql learner -e "create table om_sn (id int primary key, p int not null, foreign key (p) references om_p (id) on delete set null) engine=innodb;" 2>&1 | head -3
ERROR 1830 (HY000) at line 1: Column 'p' cannot be NOT NULL: needed in a foreign key constraint 'om_sn_ibfk_1' SET NULL
$ mysql learner -e "DROP TABLE IF EXISTS om_c, om_p, om_m"
```


MySQL rejects `SET NULL` on a column that is `not null` when the table is created. PostgreSQL accepts that combination and fails at delete time instead, in the same way the sentinel example failed earlier - two reasonable designs, one of which tells you sooner.

SQLite will do all of it, and does none of it by default.

```console runnable
$ mkdir -p /home/learner/lab/om ; rm -f /home/learner/lab/om/om.db
$ sqlite3 /home/learner/lab/om/om.db "create table om_p (id integer primary key, name text); create table om_c (id integer primary key, p int references om_p (id) on delete cascade); insert into om_p values (1, 'ada'); insert into om_c values (10, 1); pragma foreign_keys = on; delete from om_p where id = 1; select count(*) from om_c;"
0
```


The cascade ran, but only because the pragma was turned on in the same session first - and it has to be turned on in every session, because the default is off for backwards compatibility. A file written by a program that forgot can contain anything.

```console runnable
$ sqlite3 /home/learner/lab/om/om.db "pragma foreign_keys = on; insert into om_p values (2, 'bob'); insert into om_c values (20, 2); delete from om_p where id = 2; select count(*) from om_c;"
0
```


With the pragma on from the start, the delete cascades exactly as it should.

```console runnable
$ sqlite3 /home/learner/lab/om/om.db "pragma index_list(om_c);"
```


No index. Like PostgreSQL and unlike MySQL, SQLite creates nothing for the referencing column, and the documentation recommends you create it yourself.

There is also a verification pass built in, which is the tool for a file you have inherited.

```console runnable
$ sqlite3 /home/learner/lab/om/om.db "insert into om_c values (30, 99); pragma foreign_key_check;"
om_c|30|om_p|0
```


With the pragma off, the orphan went in; the check reports it as a row in the child table, naming the row, the parent table it should have matched, and which foreign key failed. Running that after a load is the SQLite equivalent of validating a constraint.

```console runnable
$ sqlite3 /home/learner/lab/om/om.db "pragma foreign_key_list(om_c);"
0|0|om_p|p|id|NO ACTION|CASCADE|NONE
```


The pragma that lists the foreign keys of a table prints the two actions and the match type, in the order update, delete, match - so this one is no action on update, cascade on delete, match none.

Deferred constraints work too.

```console runnable
$ sqlite3 /home/learner/lab/om/om.db "create table om_d (id integer primary key, p int references om_p (id) deferrable initially deferred); pragma foreign_keys = on; begin; insert into om_d values (1, 7); insert into om_p values (7, 'deferred'); commit; select count(*) from om_d;"
1
```


The child was inserted before the parent inside a transaction and the commit was happy, which is the same mechanism PostgreSQL has.

```console runnable
$ sqlite3 /home/learner/lab/om/om.db "pragma foreign_keys = on; begin; insert into om_d values (2, 8); commit;" 2>&1 | head -3
Error: stepping, FOREIGN KEY constraint failed (19)
```


And the same limit: deferring the check does not remove it. The commit fails, with the error SQLite gives for any foreign key failure - a message that names no constraint, which is the one place its implementation is less helpful than the others.

## Check yourself

```quiz
id: om-which-side
question: "A customer has many orders. Why can the foreign key only live on the orders table?"
options:
  - text: An order belongs to one customer, so one column can name it; a customer has many orders, and a column holds one value
    correct: true
  - text: Because the orders table is the larger of the two
    correct: false
  - text: Because the customer table already has a primary key
    correct: false
  - text: It can live on either side, and the orders side is only a convention
    correct: false
explain: "The asymmetry of the relationship decides where the column goes. The many side belongs to exactly one parent and can hold a reference to it. The one side would need a list, which is not what a column is."
```

```quiz
id: om-count-star
question: "A left join from parents to children is grouped by parent and counted with count(*). What is wrong with the result?"
options:
  - text: Parents with no children are reported as having one
    correct: true
  - text: Parents with no children are missing from the result
    correct: false
  - text: Every count is one too high
    correct: false
  - text: Nothing, as long as the join is on the key
    correct: false
explain: "The left join gives a childless parent one row with nulls in the child columns, and count(*) counts that row. Counting a child column instead ignores it, because count of a column skips nulls."
```

```quiz
id: om-array-fk
question: "Why can an integer array of child keys on the parent row not be given a foreign key?"
options:
  - text: A foreign key compares a value against a key, and the value here is an array rather than an integer
    correct: true
  - text: Arrays cannot be indexed, and a foreign key needs an index
    correct: false
  - text: It can, as long as the array is declared not null
    correct: false
  - text: Arrays are not stored in the row, so the constraint has nothing to read
    correct: false
explain: "The declaration fails with incompatible types, and there is no syntax for a per-element foreign key. A shape like that has no referential integrity at all, so nothing stops an element naming a row that was deleted or never existed."
```

```quiz
id: om-nullable-fk
question: "A child's foreign key column is nullable. A row is inserted naming parent 999, which does not exist. What happens?"
options:
  - text: It is refused, because the constraint checks every value that is present
    correct: true
  - text: It is accepted, because the column is nullable
    correct: false
  - text: It is accepted and the column is set to null
    correct: false
  - text: It is accepted and checked when the row is next read
    correct: false
explain: "Nullable means the absence of a value is allowed, not that a wrong value is. Null skips the check; 999 does not."
```

```quiz
id: om-no-action-vs-restrict
question: "Which is true of NO ACTION but not of RESTRICT?"
options:
  - text: The check can be postponed to commit time, so the parent may be deleted before its children inside one transaction
    correct: true
  - text: It deletes the children rather than refusing
    correct: false
  - text: It is checked only when the table is next analysed
    correct: false
  - text: It allows the parent to be deleted and leaves the children pointing at nothing
    correct: false
explain: "Both refuse a delete that would orphan a child, and the error messages differ. Only NO ACTION can be declared deferrable, which is what lets a transaction tidy up in whatever order is convenient."
```

```quiz
id: om-cascade-depth
question: "Customers cascade to orders, and orders cascade to items. One customer is deleted. What happens to that customer's items?"
options:
  - text: They are deleted, because deleting the orders runs the orders' own delete rules
    correct: true
  - text: They are kept, because the items constraint says nothing about customers
    correct: false
  - text: They are kept but their order reference is set to null
    correct: false
  - text: The delete is refused, because the items still exist
    correct: false
explain: "A cascade is recursive. Each deleted row fires the rules of the foreign keys that reference it, so a two level chain empties both levels from a single statement."
```

```quiz
id: om-set-default
question: "What does ON DELETE SET DEFAULT require to work?"
options:
  - text: A row whose key is the column's default value, already in the parent table
    correct: true
  - text: A nullable foreign key column
    correct: false
  - text: The constraint to be declared deferrable
    correct: false
  - text: Nothing beyond the default, since the constraint is not rechecked
    correct: false
explain: "The action writes the default into the child and the foreign key then checks it like any other value. If no parent row has that key, the delete fails with a foreign key violation, which is why this action goes with a deliberately created sentinel row."
```

```quiz
id: om-match-simple
question: "A foreign key spans two columns and a child row fills in only one of them. What does the default match type do?"
options:
  - text: Skips the check entirely, so half a key is accepted
    correct: true
  - text: Refuses the row, because the key is incomplete
    correct: false
  - text: Checks only the column that is filled in
    correct: false
  - text: Treats the missing column as an empty string and checks the pair
    correct: false
explain: "MATCH SIMPLE, the default, performs no check when any column of the key is null. MATCH FULL refuses the mixture outright and allows only an entirely null key, which is the behaviour most people assume they already have."
```

```quiz
id: om-child-index
question: "What index does PostgreSQL create when a foreign key is declared?"
options:
  - text: None, although the referenced side must already be unique
    correct: true
  - text: One on the referencing column, automatically
    correct: false
  - text: One on each side of the relationship
    correct: false
  - text: A partial index covering the non-null values of the referencing column
    correct: false
explain: "The parent side needs a unique constraint for the key to be a key, and that comes with its index. The child side gets nothing, so every parent delete has to scan the child table to prove nothing references the row. Index it yourself."
```

```mistakes
- mistake: Counting a left join with count(*) and reporting that every childless parent has one child.
  fix: Count a column from the child side. count of a column skips nulls, and the null row is exactly the row the left join invented.
- mistake: Keeping child keys in an array on the parent row to avoid a second table.
  fix: Use a child table. An array cannot carry a foreign key, cannot be joined with an equality, needs a special index type to be searched at all, and has nowhere to put a column that belongs to the link.
- mistake: Declaring a foreign key and assuming the column is now indexed.
  fix: Create the index yourself. PostgreSQL and SQLite create nothing on the referencing side, and a parent delete scans the whole child table without it.
- mistake: Writing no referential action, then being surprised that a parent cannot be deleted.
  fix: That is NO ACTION, the standard default, and it refuses. Decide what should happen to the children and write it down, even if what you want is the refusal.
- mistake: Using ON DELETE RESTRICT and then trying to delete the parent first inside a transaction.
  fix: RESTRICT cannot be deferred. If you want the option of fixing things up later in the transaction, use the default NO ACTION and declare the constraint deferrable.
- mistake: Turning ON DELETE SET DEFAULT on without creating the row the default points at.
  fix: Insert the sentinel parent row with an explicit key first. The action writes the default and the constraint then checks it, so a default with no matching parent only moves the failure.
- mistake: Making a foreign key column nullable because it makes loading easier.
  fix: Decide whether the child can mean anything without a parent. An order with no customer is a bug the column should forbid; if the column is nullable, every query downstream has to cope with the null.
- mistake: Assuming a multi-column foreign key checks the columns that were filled in.
  fix: It does not. The default skips the check when any column is null. Write MATCH FULL if a partial key should be refused, or make the columns not null.
- mistake: Putting ON DELETE CASCADE on rows that are a record rather than a detail.
  fix: Cascade suits rows that cannot mean anything without their parent, such as the lines of an order. Invoices, payments and audit rows should outlive the customer, so refuse or set null instead.
- mistake: Trusting a foreign key that was written for another engine or another setting.
  fix: Check it. MyISAM parses the clause and throws it away, SQLite needs the pragma turned on in every connection, and a MySQL session can switch the checks off entirely. Verify the data after any load that touched those paths.
```

## Practice

```task
id: xm-count-the-children
title: "Build the pair, and count the children correctly"
goal: |
  Work in `/home/learner/lab/om-lab/shape`. The setup has built `xm_teams (team_id bigint
  generated always as identity primary key, name text)` holding `north`, `south` and `west`, and
  `xm_players (player_id bigint generated always as identity primary key, team_id bigint not null
  references xm_teams, name text)` with two players in north, three in south and none in west.

  Report the squad sizes without losing the empty team, show what the lazy spelling of that query
  would have reported, name the teams with nobody in them, and collect the refusal a player for a
  team that does not exist earns.

  Write four files:

  1. `counts.txt`: three lines, pipe separated - each team's name and its number of players,
     ordered by name, with the empty team present and reported as zero.
  2. `wrong.txt`: one line, pipe separated - over the same left join, the count of the child's key
     column and the count of all rows, in that order.
  3. `empty.txt`: the names of the teams with no players, one per line.
  4. `refused.txt`: two lines, the error and its detail when a player is inserted for team 999.
folder: /home/learner/lab/om-lab/shape
setup: |
  mkdir -p /home/learner/lab/om-lab/shape
  rm -f /home/learner/lab/om-lab/shape/*.txt
  psql -q -c "DROP TABLE IF EXISTS xm_players, xm_teams" 2>/dev/null
  psql -q -c "CREATE TABLE xm_teams (team_id bigint generated always as identity primary key, name text)" 2>/dev/null
  psql -q -c "INSERT INTO xm_teams (name) VALUES ('north'), ('south'), ('west')" 2>/dev/null
  psql -q -c "CREATE TABLE xm_players (player_id bigint generated always as identity primary key, team_id bigint not null references xm_teams, name text)" 2>/dev/null
  psql -q -c "INSERT INTO xm_players (team_id, name) VALUES (1, 'ada'), (1, 'bob'), (2, 'cyd'), (2, 'dee'), (2, 'eli')" 2>/dev/null
hints:
  - "A left join keeps the parent with no match, and count of a child column ignores the null row it brings."
  - "The teams with nobody in them can be found with a not exists subquery, or read off the left join."
  - "The refusal is two lines on standard error, so redirect it and keep the first two."
checks:
  - name: Every team is counted, including the empty one
    run: cd /home/learner/lab/om-lab/shape && test -s counts.txt && cat counts.txt
    expect: |
      north|2
      south|3
      west|0
  - name: The two counts over one join disagree by the empty team
    run: cd /home/learner/lab/om-lab/shape && test -s wrong.txt && cat wrong.txt
    expect: "5|6"
  - name: The childless team is named
    run: cd /home/learner/lab/om-lab/shape && test -s empty.txt && cat empty.txt
    expect: "west"
  - name: A player for a team that does not exist is refused
    run: cd /home/learner/lab/om-lab/shape && test -s refused.txt && cat refused.txt
    expect: |
      ERROR:  insert or update on table "xm_players" violates foreign key constraint "xm_players_team_id_fkey"
      DETAIL:  Key (team_id)=(999) is not present in table "xm_teams".
solution: |
  cd ~/lab/om-lab/shape
  psql -q -tA -F '|' -c "select t.name, count(p.player_id) from xm_teams t left join xm_players p using (team_id) group by t.name order by t.name" > counts.txt
  psql -q -tA -F '|' -c "select count(p.player_id), count(*) from xm_teams t left join xm_players p using (team_id)" > wrong.txt
  psql -q -tA -c "select name from xm_teams t where not exists (select 1 from xm_players p where p.team_id = t.team_id) order by name" > empty.txt
  psql -c "INSERT INTO xm_players (team_id, name) VALUES (999, 'nobody')" 2>&1 | head -2 > refused.txt
  cat counts.txt wrong.txt empty.txt refused.txt
```

```task
id: xm-what-a-delete-does
title: "Run the actions and read what each one leaves"
goal: |
  Work in `/home/learner/lab/om-lab/actions`. The setup has built `xm_p (p_id int primary key)`
  holding 1, 2 and 3, and three children of it, each with one row per parent: `xm_restrict
  (r_id int generated always as identity primary key, p_id int not null references xm_p ON DELETE
  RESTRICT)`, `xm_cascade (... ON DELETE CASCADE)` and `xm_null (c_id int generated always as
  identity primary key, p_id int references xm_p ON DELETE SET NULL, note text)`.

  Collect the refusal RESTRICT gives, see what cascade and set null do to parent 2, then add a
  deferrable constraint and use it to delete a parent before its child inside one transaction.

  Write four files:

  1. `restrict.txt`: two lines, the error and its detail from deleting parent 1 - note that this
     wording is not the one a plain foreign key gives.
  2. `actions.txt`: one line, pipe separated - after parent 2 has been deleted, the number of
     cascade rows left for it, the number of set-null rows left for it, and the number of set-null
     rows whose parent column is now null.
  3. `deferred.txt`: one line, pipe separated - the number of rows left in `xm_p` and in `xm_def`,
     after a single transaction has deleted parent 3 first and its `xm_def` child second and
     committed - parent 1 is still there, because its delete was refused. `xm_def (d_id int generated always as identity primary key, p_id int not null
     references xm_p DEFERRABLE INITIALLY DEFERRED)` is yours to create, with one row for parent 3.
  4. `defs.txt`: four lines, pipe separated - the name and definition of each of the four foreign
     key constraints on these children, ordered by name.
folder: /home/learner/lab/om-lab/actions
setup: |
  mkdir -p /home/learner/lab/om-lab/actions
  rm -f /home/learner/lab/om-lab/actions/*.txt
  psql -q -c "DROP TABLE IF EXISTS xm_restrict, xm_cascade, xm_null, xm_def, xm_p" 2>/dev/null
  psql -q -c "CREATE TABLE xm_p (p_id int primary key)" 2>/dev/null
  psql -q -c "INSERT INTO xm_p VALUES (1), (2), (3)" 2>/dev/null
  psql -q -c "CREATE TABLE xm_restrict (r_id int generated always as identity primary key, p_id int not null references xm_p ON DELETE RESTRICT)" 2>/dev/null
  psql -q -c "CREATE TABLE xm_cascade (c_id int generated always as identity primary key, p_id int not null references xm_p ON DELETE CASCADE)" 2>/dev/null
  psql -q -c "CREATE TABLE xm_null (n_id int generated always as identity primary key, p_id int references xm_p ON DELETE SET NULL, note text)" 2>/dev/null
  psql -q -c "INSERT INTO xm_restrict (p_id) VALUES (1), (2), (3)" 2>/dev/null
  psql -q -c "INSERT INTO xm_cascade (p_id) VALUES (1), (2), (3)" 2>/dev/null
  psql -q -c "INSERT INTO xm_null (p_id, note) VALUES (1, 'one'), (2, 'two'), (3, 'three')" 2>/dev/null
hints:
  - "Parent 2 has a restrict child too, so that one has to go before the delete can be tried."
  - "A deferred check runs at commit, so put the whole thing in one psql call with several -c statements."
  - "pg_get_constraintdef prints a constraint the way you would write it, and contype f selects the foreign keys."
checks:
  - name: RESTRICT refuses in its own words
    run: cd /home/learner/lab/om-lab/actions && test -s restrict.txt && cat restrict.txt
    expect: |
      ERROR:  update or delete on table "xm_p" violates RESTRICT setting of foreign key constraint "xm_restrict_p_id_fkey" on table "xm_restrict"
      DETAIL:  Key (p_id)=(1) is referenced from table "xm_restrict".
  - name: One cascaded, one was emptied
    run: cd /home/learner/lab/om-lab/actions && test -s actions.txt && cat actions.txt
    expect: "0|0|1"
  - name: The deferred constraint allowed the parent to go first
    run: cd /home/learner/lab/om-lab/actions && test -s deferred.txt && cat deferred.txt
    expect: "1|0"
  - name: All four constraints read back with their actions
    run: cd /home/learner/lab/om-lab/actions && test -s defs.txt && cat defs.txt
    expect: |
      xm_cascade_p_id_fkey|FOREIGN KEY (p_id) REFERENCES xm_p(p_id) ON DELETE CASCADE
      xm_def_p_id_fkey|FOREIGN KEY (p_id) REFERENCES xm_p(p_id) DEFERRABLE INITIALLY DEFERRED
      xm_null_p_id_fkey|FOREIGN KEY (p_id) REFERENCES xm_p(p_id) ON DELETE SET NULL
      xm_restrict_p_id_fkey|FOREIGN KEY (p_id) REFERENCES xm_p(p_id) ON DELETE RESTRICT
solution: |
  cd ~/lab/om-lab/actions
  psql -c "DELETE FROM xm_p WHERE p_id = 1" 2>&1 | head -2 > restrict.txt
  psql -q -c "DELETE FROM xm_restrict WHERE p_id = 2"
  psql -q -c "DELETE FROM xm_p WHERE p_id = 2"
  psql -q -tA -F '|' -c "select (select count(*) from xm_cascade where p_id = 2), (select count(*) from xm_null where p_id = 2), (select count(*) from xm_null where p_id is null)" > actions.txt
  psql -q -c "DELETE FROM xm_restrict WHERE p_id = 3"
  psql -q -c "CREATE TABLE xm_def (d_id int generated always as identity primary key, p_id int not null references xm_p DEFERRABLE INITIALLY DEFERRED)"
  psql -q -c "INSERT INTO xm_def (p_id) VALUES (3)"
  psql -q -c "BEGIN" -c "DELETE FROM xm_p WHERE p_id = 3" -c "DELETE FROM xm_def WHERE p_id = 3" -c "COMMIT"
  psql -q -tA -F '|' -c "select (select count(*) from xm_p), (select count(*) from xm_def)" > deferred.txt
  psql -q -tA -F '|' -c "select conname, pg_get_constraintdef(oid) from pg_constraint where contype = 'f' and conrelid in ('xm_restrict'::regclass, 'xm_cascade'::regclass, 'xm_null'::regclass, 'xm_def'::regclass) order by conname" > defs.txt
  cat restrict.txt actions.txt deferred.txt defs.txt
```

```task
id: xm-two-column-link
title: "Link on two columns, and choose a match type"
goal: |
  Work in `/home/learner/lab/om-lab/match`. The setup has built `xm_mp (region text, code text,
  name text, primary key (region, code))` holding the pairs `(eu, de)` and `(eu, cz)`.

  Build two children of it with the same two column foreign key and different modifiers, find out
  which one accepts half a key, and watch a partial set-null action keep the half it still knows.

  Write four files:

  1. `half.txt`: one line, pipe separated - the number of rows in `xm_simple (s_id int generated
     always as identity primary key, region text, code text)`, which has the plain two column
     foreign key, and the number of them whose code is null, after you have inserted the real pair
     `(eu, de)` and the half pair `(eu, NULL)`. Both are yours to attempt.
  2. `full.txt`: two lines, the error and its detail when the same half pair is inserted into
     `xm_full`, which has the same foreign key written MATCH FULL. That table is yours to create.
  3. `kept.txt`: one line, pipe separated - the region and the code of the row that referenced
     `(eu, de)` in a third table `xm_part`, which declares the same foreign key with
     ON DELETE SET NULL (code), after the parent pair `(eu, de)` has been deleted. Print an empty
     field for a null, which is what the default output gives you.
  4. `defs.txt`: three lines, pipe separated - the name and definition of the three foreign keys,
     ordered by name.
folder: /home/learner/lab/om-lab/match
setup: |
  mkdir -p /home/learner/lab/om-lab/match
  rm -f /home/learner/lab/om-lab/match/*.txt
  psql -q -c "DROP TABLE IF EXISTS xm_simple, xm_full, xm_part, xm_mp" 2>/dev/null
  psql -q -c "CREATE TABLE xm_mp (region text, code text, name text, primary key (region, code))" 2>/dev/null
  psql -q -c "INSERT INTO xm_mp VALUES ('eu', 'de', 'Germany'), ('eu', 'cz', 'Czechia')" 2>/dev/null
  psql -q -c "CREATE TABLE xm_simple (s_id int generated always as identity primary key, region text, code text, foreign key (region, code) references xm_mp)" 2>/dev/null
hints:
  - "The default match type skips the check when any column of the key is null."
  - "A partial set null action needs the column list in brackets after the action."
  - "The parent row cannot be deleted while a child still holds a complete reference to it under a plain foreign key, so insert the referencing row into the partial table only."
checks:
  - name: The plain two column key accepted half a pair
    run: cd /home/learner/lab/om-lab/match && test -s half.txt && cat half.txt
    expect: "2|1"
  - name: MATCH FULL refuses the mixture
    run: cd /home/learner/lab/om-lab/match && test -s full.txt && cat full.txt
    expect: |
      ERROR:  insert or update on table "xm_full" violates foreign key constraint "xm_full_region_code_fkey"
      DETAIL:  MATCH FULL does not allow mixing of null and nonnull key values.
  - name: The partial action kept the region and dropped the code
    run: cd /home/learner/lab/om-lab/match && test -s kept.txt && cat kept.txt
    expect: "eu|"
  - name: The three constraints read back with their modifiers
    run: cd /home/learner/lab/om-lab/match && test -s defs.txt && cat defs.txt
    expect: |
      xm_full_region_code_fkey|FOREIGN KEY (region, code) REFERENCES xm_mp(region, code) MATCH FULL
      xm_part_region_code_fkey|FOREIGN KEY (region, code) REFERENCES xm_mp(region, code) ON DELETE SET NULL (code)
      xm_simple_region_code_fkey|FOREIGN KEY (region, code) REFERENCES xm_mp(region, code)
solution: |
  cd ~/lab/om-lab/match
  psql -q -c "INSERT INTO xm_simple (region, code) VALUES ('eu', 'de')"
  psql -q -c "INSERT INTO xm_simple (region, code) VALUES ('eu', NULL)"
  psql -q -tA -F '|' -c "select count(*), count(*) filter (where code is null) from xm_simple" > half.txt
  psql -q -c "CREATE TABLE xm_full (f_id int generated always as identity primary key, region text, code text, foreign key (region, code) references xm_mp MATCH FULL)"
  psql -c "INSERT INTO xm_full (region, code) VALUES ('eu', NULL)" 2>&1 | head -2 > full.txt
  psql -q -c "CREATE TABLE xm_part (p_id int generated always as identity primary key, region text, code text, foreign key (region, code) references xm_mp ON DELETE SET NULL (code))"
  psql -q -c "INSERT INTO xm_part (region, code) VALUES ('eu', 'de')"
  psql -q -c "DELETE FROM xm_simple WHERE code = 'de'"
  psql -q -c "DELETE FROM xm_mp WHERE code = 'de'"
  psql -q -tA -F '|' -c "select region, code from xm_part" > kept.txt
  psql -q -tA -F '|' -c "select conname, pg_get_constraintdef(oid) from pg_constraint where contype = 'f' and conrelid in ('xm_simple'::regclass, 'xm_full'::regclass, 'xm_part'::regclass) order by conname" > defs.txt
  cat half.txt full.txt kept.txt defs.txt
```
