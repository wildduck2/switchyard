---
id: denormalizing-on-purpose
title: "Denormalizing on purpose"
summary: "Normalization stores each fact once, which makes writes cheap and correct and makes some reads expensive. This lesson takes those reads back - a total kept on the order, a summary kept per day, a customer name copied into the child - and is strict about the bill. Every copy needs something to keep it true, and in PostgreSQL neither a generated column nor a check constraint can look at another table, so the something is a trigger or a scheduled refresh, and the invariant is only as good as that. It measures the work a trigger adds to every write, the drift a direct UPDATE can introduce in one statement, and the audit query that finds it, and it ends on a materialized view, which is the one denormalization the server maintains for you."
minutes: 50
objectives:
  - Read the plan of the aggregate query that pays for a normalized schema
  - Keep a derived total on the parent row, and query it without the join
  - Find out why neither a generated column nor a check constraint can do this job
  - Maintain the derived column from a trigger on all three statements
  - Write the audit query that proves the copy still agrees with the source
  - Build a materialized view, refresh it, and refresh it without blocking readers
  - Copy a parent column into the child, and keep it current when the parent changes
  - Measure the extra writes a maintained copy costs
sources:
  - title: "PostgreSQL generated columns"
    url: https://www.postgresql.org/docs/18/ddl-generated-columns.html
  - title: "PostgreSQL REFRESH MATERIALIZED VIEW"
    url: https://www.postgresql.org/docs/18/sql-refreshmaterializedview.html
resources:
  - kind: reference
    title: "PostgreSQL cumulative statistics views"
    url: https://www.postgresql.org/docs/18/monitoring-stats.html
  - kind: reference
    title: "MySQL generated column limitations"
    url: https://dev.mysql.com/doc/refman/8.4/en/create-table-generated-columns.html
  - kind: reference
    title: "SQLite generated columns"
    url: https://www.sqlite.org/gencol.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

Everything in this module so far has pushed one way: store each fact once, in the place it belongs, and let joins put it back together. That is the right default, and the reason is not aesthetics - a fact stored once cannot disagree with itself.

Denormalizing is storing a fact twice on purpose, because one particular read is worth it. A total on the order so the list page needs no aggregate. A row per day so the dashboard needs no scan. The customer's name in the order so the invoice needs no join. Each of these is a lie waiting to happen, and the only question that matters is what keeps it honest.

The answer is narrower than people expect. A generated column cannot help, because it may only look at its own row. A check constraint cannot help, for the same reason. So the thing keeping the copy true is a trigger you wrote, or a refresh you scheduled, or nothing at all - and if it is nothing at all, the copy is wrong already and nobody has looked yet.

This lesson does all three, and measures each one.

Start clean.
```console runnable
$ psql -q -c "DROP MATERIALIZED VIEW IF EXISTS dn_daily_mv" -c "DROP TABLE IF EXISTS dn_items, dn_orders, dn_customers" -c "DROP FUNCTION IF EXISTS dn_total(), dn_name_track()"
```
## The query that pays for the schema

Three tables, correctly normalized. Customers, their orders, and the lines on each order.
```console runnable
$ psql -c "CREATE TABLE dn_customers (customer_id bigint generated always as identity primary key, name text not null)"
CREATE TABLE
$ psql -c "CREATE TABLE dn_orders (order_id bigint generated always as identity primary key, customer_id bigint not null references dn_customers, placed_on date not null)"
CREATE TABLE
$ psql -c "CREATE TABLE dn_items (item_id bigint generated always as identity primary key, order_id bigint not null references dn_orders on delete cascade, qty int not null, price numeric(8,2) not null)"
CREATE TABLE
```
Twenty thousand orders with three lines each - small enough to be instant and large enough for the plans to be honest.
```console runnable
$ psql -c "INSERT INTO dn_customers (name) SELECT 'customer ' || g FROM generate_series(1, 2000) g"
INSERT 0 2000
$ psql -c "INSERT INTO dn_orders (customer_id, placed_on) SELECT 1 + (g % 2000), date '2026-01-01' + (g % 90) FROM generate_series(1, 20000) g"
INSERT 0 20000
$ psql -c "INSERT INTO dn_items (order_id, qty, price) SELECT o.order_id, 1 + (o.order_id + k) % 4, (((o.order_id * 7 + k * 13) % 1000)::numeric / 10 + 1) FROM dn_orders o, generate_series(1, 3) k"
INSERT 0 60000
```
An index on the referencing column, which nothing creates for you, and statistics for the planner.
```console runnable
$ psql -q -c "CREATE INDEX dn_items_order ON dn_items (order_id)" -c "ANALYZE dn_customers, dn_orders, dn_items"
$ psql -tA -F '|' -c "select (select count(*) from dn_customers) as customers, (select count(*) from dn_orders) as orders, (select count(*) from dn_items) as items"
2000|20000|60000
```
Now the query the application actually wants: the biggest orders. The total is not stored anywhere, so it has to be computed.
```console runnable
$ psql -c "select o.order_id, sum(i.qty * i.price) as total from dn_orders o join dn_items i using (order_id) group by o.order_id order by total desc, o.order_id limit 5"
 order_id | total
----------+--------
      280 | 899.00
     1280 | 899.00
     2280 | 899.00
     3280 | 899.00
     4280 | 899.00
(5 rows)
```
Here is what that costs, with the timings turned off so only the work shows.
```console runnable
$ psql -c "EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF, SUMMARY OFF, BUFFERS OFF) select o.order_id, sum(i.qty * i.price) as total from dn_orders o join dn_items i using (order_id) group by o.order_id order by total desc, o.order_id limit 5"
                                      QUERY PLAN
--------------------------------------------------------------------------------------
 Limit (actual rows=5.00 loops=1)
   ->  Sort (actual rows=5.00 loops=1)
         Sort Key: (sum(((i.qty)::numeric * i.price))) DESC, o.order_id
         Sort Method: top-N heapsort  Memory: 25kB
         ->  HashAggregate (actual rows=20000.00 loops=1)
               Group Key: o.order_id
               Batches: 1  Memory Usage: 7953kB
               ->  Hash Join (actual rows=60000.00 loops=1)
                     Hash Cond: (i.order_id = o.order_id)
                     ->  Seq Scan on dn_items i (actual rows=60000.00 loops=1)
                     ->  Hash (actual rows=20000.00 loops=1)
                           Buckets: 32768  Batches: 1  Memory Usage: 1038kB
                           ->  Seq Scan on dn_orders o (actual rows=20000.00 loops=1)
(13 rows)
```
Read it from the bottom. Both tables are scanned whole, sixty thousand rows go through a hash join, twenty thousand groups are aggregated, and then the top five of those twenty thousand are kept and the rest are thrown away. The query asked for five rows and the server touched eighty thousand to find them. [[explain-and-the-planner]] has the node types.

That is the real cost of the normalized shape, and it is worth saying what it is not. It is not slow: at this size it is a few milliseconds. It becomes a problem when the table is a hundred times bigger, or when the query runs on every page load, or both - and the shape of the plan tells you that in advance, because the work grows with the whole table rather than with the five rows wanted.

The per-day version has the same shape and the same problem.
```console runnable
$ psql -c "select o.placed_on, count(*) as orders, sum(i.qty * i.price) as revenue from dn_orders o join dn_items i using (order_id) group by o.placed_on order by o.placed_on limit 5"
 placed_on  | orders | revenue
------------+--------+----------
 2026-01-01 |    666 | 91098.60
 2026-01-02 |    669 | 79280.00
 2026-01-03 |    669 | 90731.40
 2026-01-04 |    669 | 79374.60
 2026-01-05 |    669 | 91031.60
(5 rows)
```
## A total on the parent

The first denormalization: give the order a column holding what the aggregate would have returned.
```console runnable
$ psql -c "ALTER TABLE dn_orders ADD COLUMN total numeric(10,2)"
ALTER TABLE
```
Backfill it from the lines. Twenty thousand correlated subqueries, once, which is fine - it is the write path that matters from here on.
```console runnable
$ psql -c "UPDATE dn_orders o SET total = (select coalesce(sum(qty * price), 0) from dn_items i where i.order_id = o.order_id)"
UPDATE 20000
```
And now that every row has a value, make the column mandatory, so the next INSERT cannot forget it.
```console runnable
$ psql -c "ALTER TABLE dn_orders ALTER COLUMN total SET NOT NULL"
ALTER TABLE
```
The same five orders, from one table.
```console runnable
$ psql -c "select order_id, total from dn_orders order by total desc, order_id limit 5"
 order_id | total
----------+--------
      280 | 899.00
     1280 | 899.00
     2280 | 899.00
     3280 | 899.00
     4280 | 899.00
(5 rows)
```
The plan has lost the join and the aggregate, and is down to a scan of the one table it needs.
```console runnable
$ psql -c "EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF, SUMMARY OFF, BUFFERS OFF) select order_id, total from dn_orders order by total desc, order_id limit 5"
                            QUERY PLAN
------------------------------------------------------------------
 Limit (actual rows=5.00 loops=1)
   ->  Sort (actual rows=5.00 loops=1)
         Sort Key: total DESC, order_id
         Sort Method: top-N heapsort  Memory: 25kB
         ->  Seq Scan on dn_orders (actual rows=20000.00 loops=1)
(5 rows)
```
It can do better than that, because the question is now answerable by an index - which it was not before, since you cannot index a sum across rows.
```console runnable
$ psql -c "CREATE INDEX dn_orders_total ON dn_orders (total DESC, order_id)"
CREATE INDEX
$ psql -c "EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF, SUMMARY OFF, BUFFERS OFF) select order_id, total from dn_orders order by total desc, order_id limit 5"
                                     QUERY PLAN
-------------------------------------------------------------------------------------
 Limit (actual rows=5.00 loops=1)
   ->  Index Only Scan using dn_orders_total on dn_orders (actual rows=5.00 loops=1)
         Heap Fetches: 5
         Index Searches: 1
(4 rows)
```
An Index Only Scan with five heap fetches. Five rows read to answer a question about five rows, where the normalized shape read eighty thousand. [[indexes]] covers the ordering in the index definition that makes the sort disappear.

So that is the win. Now the bill.

## Nothing in the schema can keep it true

The obvious thought is to make the column generated, so the server computes it and nobody can get it wrong.
```console runnable
$ psql -c "ALTER TABLE dn_orders ADD COLUMN total2 numeric GENERATED ALWAYS AS ((select sum(qty * price) from dn_items i where i.order_id = order_id)) STORED" 2>&1 | head -2
ERROR:  cannot use subquery in column generation expression
```
A generated column may only read its own row. The sum lives in another table, so this is not a limitation you can work around with a cleverer expression - it is the whole category of thing a generated column cannot do. [[creating-tables]] has what they can do, which is plenty, as long as the inputs are columns of the same row.

The second thought is a check constraint, asserting that the stored total equals the computed one.
```console runnable
$ psql -c "ALTER TABLE dn_orders ADD CONSTRAINT dn_total_right CHECK (total = (select sum(qty * price) from dn_items i where i.order_id = order_id))" 2>&1 | head -2
ERROR:  cannot use subquery in check constraint
```
Same answer, for the same reason, and the reason is worth understanding rather than memorizing. A check constraint is evaluated per row, at write time, and must give the same answer forever - otherwise a row that was legal when written becomes illegal later and the table can no longer be dumped and restored. A constraint that reads another table would be exactly that. [[constraints]] goes into immutability.

So the invariant cannot be declared. It has to be maintained, and the thing that maintains it is a trigger.
```console runnable
$ psql -c "CREATE FUNCTION dn_total() RETURNS trigger LANGUAGE plpgsql AS 'BEGIN IF TG_OP <> ''INSERT'' THEN UPDATE dn_orders o SET total = (select coalesce(sum(qty * price), 0) from dn_items i where i.order_id = o.order_id) WHERE o.order_id = OLD.order_id; END IF; IF TG_OP <> ''DELETE'' THEN UPDATE dn_orders o SET total = (select coalesce(sum(qty * price), 0) from dn_items i where i.order_id = o.order_id) WHERE o.order_id = NEW.order_id; END IF; RETURN NULL; END'"
CREATE FUNCTION
```
Three statements can change an order's total, and the function has to handle all three - and for an UPDATE, two orders, because a line could be moved from one order to another. Recomputing from the lines rather than adding and subtracting is slower and much harder to get wrong.
```console runnable
$ psql -c "CREATE TRIGGER dn_total_t AFTER INSERT OR UPDATE OR DELETE ON dn_items FOR EACH ROW EXECUTE FUNCTION dn_total()"
CREATE TRIGGER
```
Order 1 as it stands.
```console runnable
$ psql -c "select order_id, total from dn_orders where order_id = 1"
 order_id | total
----------+-------
        1 | 31.80
(1 row)
```
Add a line.
```console runnable
$ psql -c "INSERT INTO dn_items (order_id, qty, price) VALUES (1, 2, 50.00)" -c "select order_id, total from dn_orders where order_id = 1"
INSERT 0 1
 order_id | total
----------+--------
        1 | 131.80
(1 row)
```
Change a quantity.
```console runnable
$ psql -c "UPDATE dn_items SET qty = 10 WHERE order_id = 1 AND qty = 2" -c "select order_id, total from dn_orders where order_id = 1"
UPDATE 1
 order_id | total
----------+--------
        1 | 531.80
(1 row)
```
Remove the line again, and the total comes back to where it started.
```console runnable
$ psql -c "DELETE FROM dn_items WHERE order_id = 1 AND qty = 10" -c "select order_id, total from dn_orders where order_id = 1"
DELETE 1
 order_id | total
----------+-------
        1 | 31.80
(1 row)
```
All three statements, handled. Now the hole that no trigger closes.
```console runnable
$ psql -c "UPDATE dn_orders SET total = 0 WHERE order_id = 2" -c "select order_id, total from dn_orders where order_id = 2"
UPDATE 1
 order_id | total
----------+-------
        2 |  0.00
(1 row)
```
Nothing fired, because nothing changed in `dn_items` - the UPDATE was on `dn_orders` itself, and the column that holds the derived value is an ordinary column that anybody with write access can set to anything. A migration, a data fix, a buggy ORM: the copy is now a lie, and no query will complain.

So a denormalized schema needs an audit query, and the audit query is the aggregate you were trying to avoid - run on a schedule rather than on every page load.
```console runnable
$ psql -c "select o.order_id, o.total as stored, coalesce(sum(i.qty * i.price), 0) as computed from dn_orders o left join dn_items i using (order_id) group by o.order_id, o.total having o.total <> coalesce(sum(i.qty * i.price), 0)"
 order_id | stored | computed
----------+--------+----------
        2 |   0.00 |    32.40
(1 row)
```
One row wrong, and the query names it, what it says, and what it should say. Repair it the same way the backfill did.
```console runnable
$ psql -c "UPDATE dn_orders o SET total = (select coalesce(sum(qty * price), 0) from dn_items i where i.order_id = o.order_id) WHERE o.order_id = 2"
UPDATE 1
```
Zero drifted. That number is the thing to put on a dashboard, because it is the only evidence the trigger is working.
```console runnable
$ psql -tA -F '|' -c "select count(*) as drifted from (select o.order_id from dn_orders o left join dn_items i using (order_id) group by o.order_id, o.total having o.total <> coalesce(sum(i.qty * i.price), 0)) d"
0
```
And the trigger itself is in the catalog with its events packed into a single integer - the bits say row level, after, and which three statements. [[the-catalogs]] decodes it.
```console runnable
$ psql -tA -F '|' -c "select tgname, tgtype from pg_trigger where tgrelid = 'dn_items'::regclass and not tgisinternal"
dn_total_t|29
```
## A summary table the server maintains

The per-day dashboard wants a different shape: not a column on an existing row but a table of its own, one row per day. Writing and maintaining that by hand is the same job as above with more moving parts, so start with the version PostgreSQL maintains for you.

A materialized view is a query whose results are stored. It is not a view with a cache - it is a real table, filled when you say so and stale the rest of the time.
```console runnable
$ psql -c "CREATE MATERIALIZED VIEW dn_daily_mv AS select placed_on, count(*) as orders, sum(total) as revenue from dn_orders group by placed_on"
SELECT 90
```
Ninety rows, from twenty thousand.
```console runnable
$ psql -c "select placed_on, orders, revenue from dn_daily_mv order by placed_on limit 5"
 placed_on  | orders | revenue
------------+--------+----------
 2026-01-01 |    222 | 91098.60
 2026-01-02 |    223 | 79280.00
 2026-01-03 |    223 | 90731.40
 2026-01-04 |    223 | 79374.60
 2026-01-05 |    223 | 91031.60
(5 rows)
```
And the plan reads ninety rows, because there are ninety rows to read.
```console runnable
$ psql -c "EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF, SUMMARY OFF, BUFFERS OFF) select placed_on, orders, revenue from dn_daily_mv order by placed_on limit 5"
                           QUERY PLAN
-----------------------------------------------------------------
 Limit (actual rows=5.00 loops=1)
   ->  Sort (actual rows=5.00 loops=1)
         Sort Key: placed_on
         Sort Method: top-N heapsort  Memory: 25kB
         ->  Seq Scan on dn_daily_mv (actual rows=90.00 loops=1)
(5 rows)
```
Twenty-four kilobytes against three and a half megabytes. The summary is a hundred and fifty times smaller than the table it summarizes, which is why this shape wins so decisively when it fits.
```console runnable
$ psql -tA -F '|' -c "select pg_size_pretty(pg_total_relation_size('dn_orders')) as orders, pg_size_pretty(pg_total_relation_size('dn_daily_mv')) as summary"
3752 kB|24 kB
```
Refreshing it rewrites it, and the plain REFRESH takes a lock that excludes readers for the duration. CONCURRENTLY does not, but it has a precondition.
```console runnable
$ psql -c "REFRESH MATERIALIZED VIEW CONCURRENTLY dn_daily_mv" 2>&1 | head -2
ERROR:  cannot refresh materialized view "public.dn_daily_mv" concurrently
HINT:  Create a unique index with no WHERE clause on one or more columns of the materialized view.
```
The hint says what to do, and the reason is that a concurrent refresh computes the new contents and then works out the difference against the old ones, which needs a way to match rows up. Before fixing that, see the staleness it is all about. Add an order.
```console runnable
$ psql -c "INSERT INTO dn_orders (customer_id, placed_on, total) VALUES (1, '2026-01-01', 999.00)"
INSERT 0 1
```
The table has moved and the view has not.
```console runnable
$ psql -tA -F '|' -c "select (select orders from dn_daily_mv where placed_on = '2026-01-01') as in_view, (select count(*) from dn_orders where placed_on = '2026-01-01') as in_table"
222|223
```
Nothing in the database will fix that by itself. A materialized view is exactly as current as its last refresh, and the lag between the refresh schedule and the truth is the thing you are trading for the speed.
```console runnable
$ psql -c "REFRESH MATERIALIZED VIEW dn_daily_mv"
REFRESH MATERIALIZED VIEW
$ psql -tA -F '|' -c "select (select orders from dn_daily_mv where placed_on = '2026-01-01') as in_view, (select count(*) from dn_orders where placed_on = '2026-01-01') as in_table"
223|223
```
Now the unique index the hint asked for, and the refresh that does not block.
```console runnable
$ psql -c "CREATE UNIQUE INDEX dn_daily_mv_day ON dn_daily_mv (placed_on)"
CREATE INDEX
$ psql -c "REFRESH MATERIALIZED VIEW CONCURRENTLY dn_daily_mv"
REFRESH MATERIALIZED VIEW
```
The catalog records it as populated and indexed - and `ispopulated` is there because a materialized view can be created WITH NO DATA, which leaves it defined but unreadable until the first refresh.
```console runnable
$ psql -tA -F '|' -c "select matviewname, hasindexes, ispopulated from pg_matviews where matviewname = 'dn_daily_mv'"
dn_daily_mv|t|t
```
In `pg_class` its relkind is `m`, which is how you tell one from a table and from a view in any catalog query. [[views]] has the plain kind.
```console runnable
$ psql -c "select relname, relkind, relispopulated from pg_class where relname = 'dn_daily_mv'"
   relname   | relkind | relispopulated
-------------+---------+----------------
 dn_daily_mv | m       | t
(1 row)
```
## A copy of the parent's column

The last shape is the most common and the least defensible, and it is worth doing once to see exactly what it costs. Put the customer's name in the order, so the order list needs no join at all.
```console runnable
$ psql -c "ALTER TABLE dn_orders ADD COLUMN customer_name text"
ALTER TABLE
$ psql -c "UPDATE dn_orders o SET customer_name = c.name FROM dn_customers c WHERE c.customer_id = o.customer_id"
UPDATE 20001
```
The invoice query is now one table, and three columns from one row.
```console runnable
$ psql -c "select order_id, customer_name, total from dn_orders where order_id in (1, 2, 3) order by order_id"
 order_id | customer_name | total
----------+---------------+-------
        1 | customer 2    | 31.80
        2 | customer 3    | 32.40
        3 | customer 4    | 36.80
(3 rows)
```
And the plan is a primary key lookup with nothing else in it.
```console runnable
$ psql -c "EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF, SUMMARY OFF, BUFFERS OFF) select order_id, customer_name, total from dn_orders order by order_id limit 3"
                                  QUERY PLAN
-------------------------------------------------------------------------------
 Limit (actual rows=3.00 loops=1)
   ->  Index Scan using dn_orders_pkey on dn_orders (actual rows=3.00 loops=1)
         Index Searches: 1
(3 rows)
```
Then the customer changes their name, which customers do.
```console runnable
$ psql -c "UPDATE dn_customers SET name = 'Acme Ltd' WHERE customer_id = 1"
UPDATE 1
```
Eleven rows now disagree with the source. Nothing refused the rename, nothing warned, and every one of those eleven orders will print the old name forever.
```console runnable
$ psql -tA -F '|' -c "select count(*) as stale from dn_orders o join dn_customers c using (customer_id) where o.customer_name <> c.name"
11
```
The fix is another trigger, this time on the parent, and this one can be narrower: `AFTER UPDATE OF name` fires only when that column is in the statement's target list, and the WHEN clause skips the case where the value did not actually change.
```console runnable
$ psql -c "CREATE FUNCTION dn_name_track() RETURNS trigger LANGUAGE plpgsql AS 'BEGIN UPDATE dn_orders SET customer_name = NEW.name WHERE customer_id = NEW.customer_id; RETURN NULL; END'"
CREATE FUNCTION
$ psql -c "CREATE TRIGGER dn_name_t AFTER UPDATE OF name ON dn_customers FOR EACH ROW WHEN (OLD.name IS DISTINCT FROM NEW.name) EXECUTE FUNCTION dn_name_track()"
CREATE TRIGGER
```
Repair the eleven, then rename again.
```console runnable
$ psql -c "UPDATE dn_orders o SET customer_name = c.name FROM dn_customers c WHERE c.customer_id = o.customer_id AND o.customer_name <> c.name"
UPDATE 11
$ psql -c "UPDATE dn_customers SET name = 'Acme Holdings' WHERE customer_id = 1"
UPDATE 1
```
Nothing stale.
```console runnable
$ psql -tA -F '|' -c "select count(*) as stale from dn_orders o join dn_customers c using (customer_id) where o.customer_name <> c.name"
0
```
The copies followed.
```console runnable
$ psql -c "select order_id, customer_name from dn_orders where customer_id = 1 order by order_id limit 3"
 order_id | customer_name
----------+---------------
     2000 | Acme Holdings
     4000 | Acme Holdings
     6000 | Acme Holdings
(3 rows)
```
And here is the number that decides whether this design is acceptable: one UPDATE of one row in the parent table rewrote eleven rows in the child. With a customer who has ten thousand orders it rewrites ten thousand, in the transaction that renamed them, holding locks on all of them. [[locking]] is where that becomes somebody's incident.
```console runnable
$ psql -tA -F '|' -c "select count(*) as rows_one_rename_touches from dn_orders where customer_id = 1"
11
```
## What the copies cost to write

The read side has been measured. Here is the write side, from the statistics the server already keeps - [[monitoring]] has the views in full.

Reset the counters, insert a thousand lines, and look at what the one statement actually did.
```console runnable
$ psql -q -tA -c "select pg_stat_reset()"
$ psql -c "INSERT INTO dn_items (order_id, qty, price) SELECT g, 1, 5.00 FROM generate_series(1, 1000) g"
INSERT 0 1000
$ psql -q -tA -c "select pg_stat_force_next_flush()"
$ psql -c "select relname, n_tup_ins, n_tup_upd from pg_stat_user_tables where relname in ('dn_items', 'dn_orders') order by relname"
  relname  | n_tup_ins | n_tup_upd
-----------+-----------+-----------
 dn_items  |      1000 |         0
 dn_orders |         0 |      1000
(2 rows)
```
A thousand rows inserted into `dn_items`, and a thousand rows *updated* in `dn_orders` that the statement never mentioned. That is the trigger, and it is the honest price of the stored total: every write to the child is now also a write to the parent, with the WAL, the dead tuple and the index maintenance that implies.

The same measurement on the parent-side copy.
```console runnable
$ psql -q -tA -c "select pg_stat_reset()"
$ psql -c "UPDATE dn_customers SET name = 'Acme Group' WHERE customer_id = 1"
UPDATE 1
$ psql -q -tA -c "select pg_stat_force_next_flush()"
$ psql -tA -F '|' -c "select relname, n_tup_upd from pg_stat_user_tables where relname in ('dn_customers', 'dn_orders') order by relname"
dn_customers|1
dn_orders|11
```
One row updated by the statement, eleven by the trigger. Write amplification is the word for this, and the ratio is whatever the fan-out of the relationship happens to be.

And the table that carries both copies has grown into the same size as the table of lines it was summarizing.
```console runnable
$ psql -tA -F '|' -c "select pg_size_pretty(pg_relation_size('dn_orders')) as orders, pg_size_pretty(pg_relation_size('dn_items')) as items"
3656 kB|3592 kB
```
So the rule of thumb, stated as a bill rather than a principle. A derived column turns one aggregate query into one extra write per child change, plus an audit query you have to run, plus a trigger you have to maintain. A materialized view costs you staleness and a refresh schedule and nothing else, which is why it is the first thing to reach for. A copied parent column costs a write per child row per parent change, which is unbounded. Reach for them in that order, and only when a measured query asked for it. [[query-tuning]] is where the measurement comes from.

## Other engines

MySQL has generated columns, stored and virtual, and the same restriction - this one is per row, which works.
```console runnable
$ mysql learner -e "DROP TRIGGER IF EXISTS dn_total_t; DROP TABLE IF EXISTS dn_items, dn_orders"
$ mysql learner -e "CREATE TABLE dn_orders (order_id int auto_increment primary key, total decimal(10,2) not null default 0); CREATE TABLE dn_items (item_id int auto_increment primary key, order_id int not null, qty int not null, price decimal(8,2) not null, line decimal(10,2) GENERATED ALWAYS AS (qty * price) STORED)"
```
Reaching into another table does not, and the message calls a subquery a disallowed function.
```console runnable
$ mysql learner -e "ALTER TABLE dn_orders ADD COLUMN computed decimal(10,2) GENERATED ALWAYS AS ((SELECT SUM(line) FROM dn_items WHERE order_id = dn_orders.order_id)) STORED" 2>&1 | head -2
ERROR 3102 (HY000) at line 1: Expression of generated column 'computed' contains a disallowed function.
```
Triggers need no separate function, so the counter trigger is one statement. Note what this one does, because it is the version almost everybody writes first: it adds the new line to the running total instead of recomputing it.
```console runnable
$ mysql learner -e "CREATE TRIGGER dn_total_t AFTER INSERT ON dn_items FOR EACH ROW UPDATE dn_orders SET total = total + NEW.line WHERE order_id = NEW.order_id"
$ mysql learner -e "INSERT INTO dn_orders () VALUES (); INSERT INTO dn_items (order_id, qty, price) VALUES (1, 2, 10.00), (1, 3, 5.00)"
```
Two lines, and a total that agrees with them.
```console runnable
$ mysql learner -t -e "SELECT i.item_id, i.qty, i.price, i.line, o.total FROM dn_items i JOIN dn_orders o USING (order_id)"
+---------+-----+-------+-------+-------+
| item_id | qty | price | line  | total |
+---------+-----+-------+-------+-------+
|       1 |   2 | 10.00 | 20.00 | 35.00 |
|       2 |   3 |  5.00 | 15.00 | 35.00 |
+---------+-----+-------+-------+-------+
```
There are no materialized views in MySQL, so the summary table is a real table that something has to fill.
```console runnable
$ mysql learner -e "CREATE MATERIALIZED VIEW dn_daily AS SELECT order_id, total FROM dn_orders" 2>&1 | head -2
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'MATERIALIZED VIEW dn_daily AS SELECT order_id, total FROM dn_orders' at line 1
```
And now the bug in the trigger above, which has nothing to do with MySQL and everything to do with the pattern. The trigger fires on INSERT only.
```console runnable
$ mysql learner -e "UPDATE dn_items SET qty = 9 WHERE item_id = 1"
$ mysql learner -t -e "SELECT i.item_id, i.line, o.total FROM dn_items i JOIN dn_orders o USING (order_id) WHERE i.item_id = 1"
+---------+-------+-------+
| item_id | line  | total |
+---------+-------+-------+
|       1 | 90.00 | 35.00 |
+---------+-------+-------+
```
The line is 90.00 and the total still says 35.00. An incremental counter has to handle every statement that can change its inputs, and the one it does not handle is silent. This is the single most common way a denormalized column goes wrong, in any engine.

SQLite has generated columns too, stored and virtual, with the same per-row rule.
```console runnable
$ mkdir -p /home/learner/lab/dn && rm -f /home/learner/lab/dn/dn.db
$ sqlite3 /home/learner/lab/dn/dn.db "create table orders (order_id integer primary key, total real not null default 0); create table items (item_id integer primary key, order_id integer not null, qty integer not null, price real not null, line real generated always as (qty * price) stored);" ".schema items"
CREATE TABLE items (item_id integer primary key, order_id integer not null, qty integer not null, price real not null, line real generated always as (qty * price) stored);
```
The subquery is prohibited in so many words.
```console runnable
$ sqlite3 /home/learner/lab/dn/dn.db "alter table orders add column computed real generated always as ((select sum(line) from items where order_id = orders.order_id)) stored;" 2>&1 | head -2
Error: stepping, error in table orders after add column: subqueries prohibited in generated columns
```
Triggers work, with the body between BEGIN and END.
```console runnable
$ sqlite3 /home/learner/lab/dn/dn.db "create trigger total_ins after insert on items begin update orders set total = total + new.line where order_id = new.order_id; end;" "insert into orders (order_id) values (1);" "insert into items (order_id, qty, price) values (1, 2, 10.0), (1, 3, 5.0);" "select item_id, qty, price, line from items;" "select order_id, total from orders;"
1|2|10.0|20.0
2|3|5.0|15.0
1|35.0
```
And the same incomplete trigger makes the same mistake: the lines sum to 105.0 and the stored total still says 35.0.
```console runnable
$ sqlite3 /home/learner/lab/dn/dn.db "update items set qty = 9 where item_id = 1;" "select order_id, total from orders;" "select sum(line) from items;"
1|35.0
105.0
```
There are no materialized views either, so a summary in SQLite is a table and a statement you remember to run.
```console runnable
$ sqlite3 /home/learner/lab/dn/dn.db "create materialized view daily as select order_id, total from orders;" 2>&1 | head -2
Error: in prepare, near "materialized": syntax error
  create materialized view daily as select order_id, total from orders;
```
Which leaves the summary for all three engines. The derived column is available everywhere and correct nowhere by itself - it needs a trigger that covers insert, update and delete, and an audit query, because nothing in any of these three engines will tell you when the copy stopped matching. The one denormalization that maintains itself is the materialized view, and only PostgreSQL has it.

```quiz
id: dn-what-the-plan-says
question: "The top five orders by total, computed from a join and a group by, reads eighty thousand rows to return five. What does that tell you?"
options:
  - text: The work grows with the size of the tables rather than with the number of rows wanted
    correct: true
  - text: The query is missing an index on the total
    correct: false
  - text: The join order is wrong and should be hinted
    correct: false
  - text: Nothing - eighty thousand rows is fast
    correct: false
explain: "It is fast at this size, and that is not the point. A plan whose cost scales with the whole table is the one that stops being fast, and the plan says so before the data arrives."
```

```quiz
id: dn-generated-column-scope
question: "Why can a generated column not hold the sum of the order's lines?"
options:
  - text: A generation expression may only read columns of its own row
    correct: true
  - text: Because the sum is not immutable
    correct: false
  - text: Because generated columns may not be numeric
    correct: false
  - text: It can, as long as the column is STORED rather than VIRTUAL
    correct: false
explain: "Generated columns are computed from the row being written. Anything that needs another table, or another row of the same table, is outside what they can express in any of the three engines."
```

```quiz
id: dn-check-constraint-scope
question: "Why is a check constraint comparing the stored total against the computed one rejected?"
options:
  - text: A check constraint is evaluated per row and must give the same answer forever, so it may not read another table
    correct: true
  - text: Because check constraints may not contain aggregates of any kind
    correct: false
  - text: Because the constraint would have to be deferrable
    correct: false
  - text: Because the total column is nullable
    correct: false
explain: "If a constraint could read another table, a row legal when written could become illegal later, and the dump could no longer be restored. That is why the restriction exists rather than being an oversight."
```

```quiz
id: dn-trigger-statements
question: "Which statements on the child table must a trigger maintaining the parent's total handle?"
options:
  - text: Insert, update and delete - and for an update, both the old and the new parent, because a line can move
    correct: true
  - text: Insert and delete, since an update of a line keeps the total the same
    correct: false
  - text: Insert only, since lines are never changed in practice
    correct: false
  - text: Update and delete, since the insert is covered by the column default
    correct: false
explain: "The trigger that fires on insert only is the most common version of this bug, and it is silent. Recomputing from the lines rather than adding and subtracting removes a second class of mistake."
```

```quiz
id: dn-direct-update
question: "A trigger keeps the order's total correct. Somebody runs UPDATE dn_orders SET total = 0. What happens?"
options:
  - text: The copy is now wrong and nothing in the database will say so
    correct: true
  - text: The trigger fires and recomputes the total
    correct: false
  - text: The UPDATE is refused, because the column is maintained
    correct: false
  - text: The next read of the column recomputes it
    correct: false
explain: "The trigger is on the child table. The derived column is an ordinary column, and anybody who can write the row can write it. This is why a denormalized schema needs an audit query on a schedule."
```

```quiz
id: dn-matview-staleness
question: "A materialized view summarizes a table, and a new row is inserted into that table. What does the view show?"
options:
  - text: The old summary - it is exactly as current as its last refresh
    correct: true
  - text: The new summary, because the view reads the table
    correct: false
  - text: The old summary until the next checkpoint
    correct: false
  - text: An error, because the view is now out of date
    correct: false
explain: "A materialized view stores results. The lag between the refresh schedule and the truth is what you are trading for the speed, and it is the only cost it has."
```

```quiz
id: dn-refresh-concurrently
question: "REFRESH MATERIALIZED VIEW CONCURRENTLY is refused. What does the hint ask for?"
options:
  - text: A unique index with no WHERE clause, so the refresh can match new rows against old ones
    correct: true
  - text: A primary key on the underlying table
    correct: false
  - text: That the view be created WITH NO DATA first
    correct: false
  - text: That no other session is reading the view
    correct: false
explain: "A concurrent refresh computes the new contents and applies the difference, which needs a way to identify a row. The plain REFRESH rewrites the whole thing and excludes readers while it does."
```

```quiz
id: dn-copied-column-cost
question: "The customer's name is copied into every order and kept current by a trigger. What does one rename cost?"
options:
  - text: One row update per order that customer has, inside the renaming transaction
    correct: true
  - text: One row update, because the trigger updates the copy lazily
    correct: false
  - text: Nothing, because the trigger runs after the transaction commits
    correct: false
  - text: One row update per order, but outside the transaction
    correct: false
explain: "The fan-out is unbounded: a customer with ten thousand orders rewrites ten thousand rows and holds locks on all of them. That is why a copied parent column is the least defensible of the three shapes."
```

```quiz
id: dn-which-shape-first
question: "Which denormalization should you reach for first, and why?"
options:
  - text: The materialized view, because the server maintains it and staleness is its only cost
    correct: true
  - text: The copied parent column, because it removes a join entirely
    correct: false
  - text: The derived column, because a trigger keeps it exactly current
    correct: false
  - text: Whichever one the ORM supports
    correct: false
explain: "A derived column adds a write per child change plus an audit query plus a trigger. A copied column adds an unbounded number of writes per parent change. A materialized view adds a schedule."
```

```mistakes
- mistake: Denormalizing before a query has been measured.
  fix: Every copy is a correctness risk bought with a speed gain. Read the plan first and keep the normalized shape until a real query asks for the trade.
- mistake: Trying to express a cross table invariant with a generated column or a check constraint.
  fix: Neither can read another table, in any of the three engines. The invariant has to be a trigger plus an audit query, and you should know that before you choose the design.
- mistake: Writing the counter trigger so that it adds and subtracts rather than recomputing.
  fix: Recomputing from the source is slower and nearly impossible to get wrong. Incremental maintenance has to be exactly right on every path, forever.
- mistake: Firing the maintenance trigger on INSERT only.
  fix: An UPDATE of the line and a DELETE of it both change the total. The missing branch is silent, and the drift accumulates for months before anybody looks.
- mistake: Forgetting that an UPDATE can move a child from one parent to another.
  fix: The trigger has to recompute both the old parent and the new one. Reading OLD and NEW in the same branch is what that looks like.
- mistake: Assuming the trigger makes the derived column trustworthy.
  fix: It is an ordinary column and anybody with write access can set it. Run the audit query on a schedule and alert on a nonzero count.
- mistake: Treating a materialized view as a cache that keeps itself warm.
  fix: It is a stored result set that changes only when refreshed. Decide the refresh schedule deliberately, because it is the staleness you are promising.
- mistake: Running REFRESH MATERIALIZED VIEW on a view that readers depend on.
  fix: The plain form excludes readers for the whole rewrite. Create the unique index the hint asks for and refresh CONCURRENTLY.
- mistake: Copying a parent column into the child and leaving it to the application to keep current.
  fix: The application will forget, in the code path nobody tested. Either maintain it from a trigger on the parent and accept the write amplification, or keep the join.
- mistake: Expecting the copy to be cheap because the parent rarely changes.
  fix: The cost is not the frequency, it is the fan-out of a single change. One rename of a customer with ten thousand orders rewrites ten thousand rows in one transaction.
```

## Practice

Three labs. The first keeps a total and then breaks it, the second keeps a summary and watches it go stale, and the third counts the writes a copied column costs.

```task
id: xd-the-derived-total
title: "Keep a total, then find the drift"
goal: |
  Work in `/home/learner/lab/dn-lab/total`. Nothing is built for you.

  Create `xd_orders (order_id bigint generated always as identity primary key, total numeric(10,2)
  not null default 0)` and `xd_lines (line_id bigint generated always as identity primary key,
  order_id bigint not null references xd_orders on delete cascade, amount numeric(8,2) not null)`.

  Write a function `xd_total()` and an AFTER INSERT OR UPDATE OR DELETE row trigger `xd_total_t`
  on `xd_lines` that recomputes the affected order's total from the lines. Handle all three
  statements, and for an update handle both the old order and the new one.

  Then, with the trigger already in place, insert three orders, give order 1 a line of 10.00 and
  one of 20.00 and order 2 a line of 5.00, change the 20.00 line to 25.00, and delete order 2's line.

  Before any of that, try to add the total as a generated column reading the lines, and keep the
  refusal - it is the reason the trigger exists.

  Finally set order 3's total to 99 by hand, find the drift with an audit query, and repair it.

  Write four files:

  1. `gen.txt`: one line, the error a generated column reading another table earns.
  2. `totals.txt`: three lines, pipe separated - each order and its total, ordered by order_id.
  3. `drift.txt`: one line, pipe separated - the drifted order, its stored total and its computed
     total, from a query that compares the two.
  4. `fixed.txt`: the number of drifted orders after the repair.
folder: /home/learner/lab/dn-lab/total
setup: |
  mkdir -p /home/learner/lab/dn-lab/total
  rm -f /home/learner/lab/dn-lab/total/*.txt
  psql -q -c "DROP TABLE IF EXISTS xd_lines, xd_orders" 2>/dev/null
  psql -q -c "DROP FUNCTION IF EXISTS xd_total()" 2>/dev/null
hints:
  - "The generated column attempt has to come before the column exists, and it fails on the subquery rather than on anything about the sum."
  - "TG_OP tells the branches apart, and an AFTER trigger can return NULL because nothing uses the value."
  - "An order with no lines must come out as zero rather than null, which is what coalesce is for in both the trigger and the audit - and the fallback is an integer literal, so the audit prints it without the scale the column has."
checks:
  - name: A generated column cannot read the lines
    run: cd /home/learner/lab/dn-lab/total && test -s gen.txt && cat gen.txt
    expect: "ERROR:  cannot use subquery in column generation expression"
  - name: The trigger handled the insert, the update and the delete
    run: cd /home/learner/lab/dn-lab/total && test -s totals.txt && cat totals.txt
    expect: |
      1|35.00
      2|0.00
      3|0.00
  - name: The audit query finds the row that was set by hand
    run: cd /home/learner/lab/dn-lab/total && test -s drift.txt && cat drift.txt
    expect: "3|99.00|0"
  - name: Nothing drifted after the repair
    run: cd /home/learner/lab/dn-lab/total && test -s fixed.txt && cat fixed.txt
    expect: "0"
solution: |
  cd ~/lab/dn-lab/total
  psql -q -c "CREATE TABLE xd_orders (order_id bigint generated always as identity primary key, total numeric(10,2) not null default 0)"
  psql -q -c "CREATE TABLE xd_lines (line_id bigint generated always as identity primary key, order_id bigint not null references xd_orders on delete cascade, amount numeric(8,2) not null)"
  psql -c "ALTER TABLE xd_orders ADD COLUMN computed numeric GENERATED ALWAYS AS ((select sum(amount) from xd_lines l where l.order_id = order_id)) STORED" 2>&1 | head -1 > gen.txt
  psql -q -c "CREATE FUNCTION xd_total() RETURNS trigger LANGUAGE plpgsql AS 'BEGIN IF TG_OP <> ''INSERT'' THEN UPDATE xd_orders o SET total = (select coalesce(sum(amount), 0) from xd_lines l where l.order_id = o.order_id) WHERE o.order_id = OLD.order_id; END IF; IF TG_OP <> ''DELETE'' THEN UPDATE xd_orders o SET total = (select coalesce(sum(amount), 0) from xd_lines l where l.order_id = o.order_id) WHERE o.order_id = NEW.order_id; END IF; RETURN NULL; END'"
  psql -q -c "CREATE TRIGGER xd_total_t AFTER INSERT OR UPDATE OR DELETE ON xd_lines FOR EACH ROW EXECUTE FUNCTION xd_total()"
  psql -q -c "INSERT INTO xd_orders (total) VALUES (0), (0), (0)"
  psql -q -c "INSERT INTO xd_lines (order_id, amount) VALUES (1, 10.00), (1, 20.00), (2, 5.00)"
  psql -q -c "UPDATE xd_lines SET amount = 25.00 WHERE order_id = 1 AND amount = 20.00"
  psql -q -c "DELETE FROM xd_lines WHERE order_id = 2"
  psql -q -tA -F '|' -c "select order_id, total from xd_orders order by order_id" > totals.txt
  psql -q -c "UPDATE xd_orders SET total = 99 WHERE order_id = 3"
  psql -q -tA -F '|' -c "select o.order_id, o.total, coalesce(sum(l.amount), 0) from xd_orders o left join xd_lines l using (order_id) group by o.order_id, o.total having o.total <> coalesce(sum(l.amount), 0)" > drift.txt
  psql -q -c "UPDATE xd_orders o SET total = (select coalesce(sum(amount), 0) from xd_lines l where l.order_id = o.order_id)"
  psql -q -tA -c "select count(*) from (select o.order_id from xd_orders o left join xd_lines l using (order_id) group by o.order_id, o.total having o.total <> coalesce(sum(l.amount), 0)) d" > fixed.txt
  cat gen.txt totals.txt drift.txt fixed.txt
```

```task
id: xd-the-summary-view
title: "Summarize a table and watch the summary go stale"
goal: |
  Work in `/home/learner/lab/dn-lab/summary`. Nothing is built for you.

  Create `xd_sales (sale_id bigint generated always as identity primary key, sold_on date not null,
  amount numeric(8,2) not null)` and put three sales on 2026-03-01 of 10.00, 20.00 and 30.00, two
  on 2026-03-02 of 5.00 and 15.00, and one on 2026-03-03 of 100.00.

  Build a materialized view `xd_daily` holding one row per day with the number of sales and the
  revenue, and read it.

  Try to refresh it CONCURRENTLY before it has an index, and keep both lines of the answer.

  Then add a fourth sale on 2026-03-01 of 1.00, and show the view disagreeing with the table
  before a refresh and agreeing with it afterwards. Finally create the unique index the hint asked
  for, refresh CONCURRENTLY, and read the view's kind out of the catalog.

  Write four files:

  1. `first.txt`: three lines, pipe separated - day, sales, revenue, ordered by day, as the view
     held them before the fourth sale.
  2. `blocked.txt`: two lines, the error and the hint that a concurrent refresh earns without an index.
  3. `stale.txt`: two lines, each pipe separated - the sales the view reports for 2026-03-01 and the
     sales actually in the table, before the refresh and after it.
  4. `kind.txt`: one line, pipe separated - the relation name, its relkind and whether it is populated.
folder: /home/learner/lab/dn-lab/summary
setup: |
  mkdir -p /home/learner/lab/dn-lab/summary
  rm -f /home/learner/lab/dn-lab/summary/*.txt
  psql -q -c "DROP MATERIALIZED VIEW IF EXISTS xd_daily" 2>/dev/null
  psql -q -c "DROP TABLE IF EXISTS xd_sales" 2>/dev/null
hints:
  - "A materialized view is created with CREATE MATERIALIZED VIEW name AS followed by the query, and it is populated immediately unless you say WITH NO DATA."
  - "The two sides of the staleness comparison are the view and the table, so one line can carry both with two scalar subqueries."
  - "relkind for a materialized view is a single letter, and pg_class has relispopulated beside it."
checks:
  - name: The view holds one row per day
    run: cd /home/learner/lab/dn-lab/summary && test -s first.txt && cat first.txt
    expect: |
      2026-03-01|3|60.00
      2026-03-02|2|20.00
      2026-03-03|1|100.00
  - name: A concurrent refresh needs a unique index first
    run: cd /home/learner/lab/dn-lab/summary && test -s blocked.txt && cat blocked.txt
    expect: |
      ERROR:  cannot refresh materialized view "public.xd_daily" concurrently
      HINT:  Create a unique index with no WHERE clause on one or more columns of the materialized view.
  - name: The view is stale until it is refreshed
    run: cd /home/learner/lab/dn-lab/summary && test -s stale.txt && cat stale.txt
    expect: |
      3|4
      4|4
  - name: The catalog calls it a materialized view and says it is populated
    run: cd /home/learner/lab/dn-lab/summary && test -s kind.txt && cat kind.txt
    expect: "xd_daily|m|t"
solution: |
  cd ~/lab/dn-lab/summary
  psql -q -c "CREATE TABLE xd_sales (sale_id bigint generated always as identity primary key, sold_on date not null, amount numeric(8,2) not null)"
  psql -q -c "INSERT INTO xd_sales (sold_on, amount) VALUES ('2026-03-01', 10.00), ('2026-03-01', 20.00), ('2026-03-01', 30.00), ('2026-03-02', 5.00), ('2026-03-02', 15.00), ('2026-03-03', 100.00)"
  psql -q -c "CREATE MATERIALIZED VIEW xd_daily AS select sold_on, count(*) as sales, sum(amount) as revenue from xd_sales group by sold_on"
  psql -q -tA -F '|' -c "select sold_on, sales, revenue from xd_daily order by sold_on" > first.txt
  psql -c "REFRESH MATERIALIZED VIEW CONCURRENTLY xd_daily" 2>&1 | head -2 > blocked.txt
  psql -q -c "INSERT INTO xd_sales (sold_on, amount) VALUES ('2026-03-01', 1.00)"
  psql -q -tA -F '|' -c "select (select sales from xd_daily where sold_on = '2026-03-01'), (select count(*) from xd_sales where sold_on = '2026-03-01')" > stale.txt
  psql -q -c "REFRESH MATERIALIZED VIEW xd_daily"
  psql -q -tA -F '|' -c "select (select sales from xd_daily where sold_on = '2026-03-01'), (select count(*) from xd_sales where sold_on = '2026-03-01')" >> stale.txt
  psql -q -c "CREATE UNIQUE INDEX xd_daily_day ON xd_daily (sold_on)"
  psql -q -c "REFRESH MATERIALIZED VIEW CONCURRENTLY xd_daily"
  psql -q -tA -F '|' -c "select relname, relkind, relispopulated from pg_class where relname = 'xd_daily'" > kind.txt
  cat first.txt blocked.txt stale.txt kind.txt
```

```task
id: xd-the-copied-name
title: "Copy a parent column and count the writes"
goal: |
  Work in `/home/learner/lab/dn-lab/copy`. Nothing is built for you.

  Create `xd_people (person_id bigint generated always as identity primary key, name text not null)`
  and `xd_notes (note_id bigint generated always as identity primary key, person_id bigint not null
  references xd_people, body text not null, person_name text not null)`, where `person_name` is a
  copy of the parent's name so that reading a note needs no join.

  Put `ada` and `bob` in the parent, give ada four notes - `one`, `two`, `three` and `four` - and
  bob one note, `five`, with each note carrying its person's name.

  Rename ada to `Ada Lovelace` and count the notes that now disagree with the parent. Then write a
  function `xd_name()` and a trigger `xd_name_t` on `xd_people` that fires AFTER UPDATE OF name,
  only when the name really changed, and brings the copies along. Repair the four notes by hand,
  reset the statistics counters, rename ada again to `A. Lovelace`, and read back how many rows each
  table had updated.

  Write four files:

  1. `stale.txt`: the number of notes disagreeing with the parent after the first rename.
  2. `after.txt`: the same number after the second rename, with the trigger in place.
  3. `names.txt`: four lines, pipe separated - the body and the copied name of each of ada's notes,
     ordered by note_id.
  4. `amp.txt`: two lines, pipe separated - each table and the rows updated in it by the second
     rename, ordered by table name.
folder: /home/learner/lab/dn-lab/copy
setup: |
  mkdir -p /home/learner/lab/dn-lab/copy
  rm -f /home/learner/lab/dn-lab/copy/*.txt
  psql -q -c "DROP TABLE IF EXISTS xd_notes, xd_people" 2>/dev/null
  psql -q -c "DROP FUNCTION IF EXISTS xd_name()" 2>/dev/null
hints:
  - "AFTER UPDATE OF name fires when that column is in the statement, and a WHEN clause with IS DISTINCT FROM skips the case where the value did not move."
  - "pg_stat_reset starts the counters again, and pg_stat_force_next_flush makes the backend publish what it has before you read it."
  - "n_tup_upd in pg_stat_user_tables is the column that counts updated rows."
checks:
  - name: The first rename left the copies behind
    run: cd /home/learner/lab/dn-lab/copy && test -s stale.txt && cat stale.txt
    expect: "4"
  - name: The second rename did not
    run: cd /home/learner/lab/dn-lab/copy && test -s after.txt && cat after.txt
    expect: "0"
  - name: The copies carry the new name
    run: cd /home/learner/lab/dn-lab/copy && test -s names.txt && cat names.txt
    expect: |
      one|A. Lovelace
      two|A. Lovelace
      three|A. Lovelace
      four|A. Lovelace
  - name: One row updated in the parent, four in the child
    run: cd /home/learner/lab/dn-lab/copy && test -s amp.txt && cat amp.txt
    expect: |
      xd_notes|4
      xd_people|1
solution: |
  cd ~/lab/dn-lab/copy
  psql -q -c "CREATE TABLE xd_people (person_id bigint generated always as identity primary key, name text not null)"
  psql -q -c "CREATE TABLE xd_notes (note_id bigint generated always as identity primary key, person_id bigint not null references xd_people, body text not null, person_name text not null)"
  psql -q -c "INSERT INTO xd_people (name) VALUES ('ada'), ('bob')"
  psql -q -c "INSERT INTO xd_notes (person_id, body, person_name) VALUES (1, 'one', 'ada'), (1, 'two', 'ada'), (1, 'three', 'ada'), (1, 'four', 'ada'), (2, 'five', 'bob')"
  psql -q -c "UPDATE xd_people SET name = 'Ada Lovelace' WHERE person_id = 1"
  psql -q -tA -c "select count(*) from xd_notes n join xd_people p using (person_id) where n.person_name <> p.name" > stale.txt
  psql -q -c "CREATE FUNCTION xd_name() RETURNS trigger LANGUAGE plpgsql AS 'BEGIN UPDATE xd_notes SET person_name = NEW.name WHERE person_id = NEW.person_id; RETURN NULL; END'"
  psql -q -c "CREATE TRIGGER xd_name_t AFTER UPDATE OF name ON xd_people FOR EACH ROW WHEN (OLD.name IS DISTINCT FROM NEW.name) EXECUTE FUNCTION xd_name()"
  psql -q -c "UPDATE xd_notes n SET person_name = p.name FROM xd_people p WHERE p.person_id = n.person_id AND n.person_name <> p.name"
  psql -q -tA -c "select pg_stat_reset()"
  psql -q -c "UPDATE xd_people SET name = 'A. Lovelace' WHERE person_id = 1"
  psql -q -tA -c "select pg_stat_force_next_flush()"
  psql -q -tA -c "select count(*) from xd_notes n join xd_people p using (person_id) where n.person_name <> p.name" > after.txt
  psql -q -tA -F '|' -c "select body, person_name from xd_notes where person_id = 1 order by note_id" > names.txt
  psql -q -tA -F '|' -c "select relname, n_tup_upd from pg_stat_user_tables where relname in ('xd_people', 'xd_notes') order by relname" > amp.txt
  cat stale.txt after.txt names.txt amp.txt
```
