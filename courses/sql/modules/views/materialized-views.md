---
id: materialized-views
title: "Materialized views"
summary: "A materialized view stores a query's result on disk instead of recomputing it. It has a file, a size, statistics and an index if you build one - and no idea that the table underneath it has changed. REFRESH is the only thing that brings it level, and it rewrites the whole result."
minutes: 45
objectives:
  - Create a materialized view and read the command tag the statement prints
  - Compare a read of the stored result against the query that produced it
  - Find the matview in pg_class and pg_matviews, and fail to find it in information_schema
  - Watch it go stale when the base table changes, and bring it level with REFRESH
  - Know that a refresh writes a new file and takes the strongest lock there is
  - Build an index on a materialized view, and say why a tiny one is not used
  - Say why a materialized view is read-only and takes no constraints
  - Create one WITH NO DATA, read the error it raises, and populate it later
  - Know that nothing records when it was last refreshed, and store that yourself
  - Say what MySQL and SQLite have instead, and build it out of a table
sources:
  - title: "PostgreSQL CREATE MATERIALIZED VIEW"
    url: https://www.postgresql.org/docs/18/sql-creatematerializedview.html
  - title: "PostgreSQL REFRESH MATERIALIZED VIEW"
    url: https://www.postgresql.org/docs/18/sql-refreshmaterializedview.html
resources:
  - title: "PostgreSQL materialized views"
    url: https://www.postgresql.org/docs/18/rules-materializedviews.html
    kind: reference
  - title: "PostgreSQL ALTER MATERIALIZED VIEW"
    url: https://www.postgresql.org/docs/18/sql-altermaterializedview.html
    kind: reference
  - title: "MySQL CREATE TABLE ... SELECT"
    url: https://dev.mysql.com/doc/refman/8.4/en/create-table-selection.html
    kind: reference
  - title: "SQLite INSERT INTO ... SELECT"
    url: https://sqlite.org/lang_insert.html
    kind: reference
---

A view is a name for a query. Every read through it runs the query again, because that is all a view
is - the rewriter pastes the definition into your statement and the planner takes it from there.

A materialized view is a name for a query's **result**. The query runs once, when you say so, and
the rows it produced are written into a file like any table's rows. Reads after that touch the file
and never look at the base tables. The query is still recorded, so the server can run it again on
demand, but nothing runs it on your behalf and nothing notices when the tables underneath change.

That is the whole trade: you stop paying for the computation and start paying for the staleness. This
lesson measures both ends of it on the same query, then takes apart what the stored object actually
is - a table with a query attached, read-only, indexable, and rewritten from scratch by every
refresh.

## The query you would rather not run again

Two hundred thousand orders, five customers, and an aggregate over all of it.

```console runnable
$ psql -q -c "DROP SCHEMA public CASCADE" -c "CREATE SCHEMA public"
$ psql -q -c "CREATE TABLE mv_t (id int PRIMARY KEY, customer text, amount numeric(10,2), made date)"
$ psql -q -c "INSERT INTO mv_t SELECT g, 'c' || (g % 5), g * 0.75, date '2026-01-01' + (g % 60) FROM generate_series(1,200000) g"
$ psql -tA -F '|' -c "select count(*), pg_size_pretty(pg_relation_size('mv_t')) from mv_t"
200000|10168 kB
```

Ten megabytes. The aggregate reads every row of it to produce five, which is the shape that makes
people reach for a materialized view in the first place: an expensive read whose answer is tiny and
whose inputs change far less often than the answer is asked for.

Time the query. The shell reads a nanosecond clock before and after, the query's output goes to a
file so the timing is not measuring the terminal, and then both are printed.

```console runnable
$ S=$(date +%s%N); psql -q -tA -F '|' -c "select customer, count(*), sum(amount) from mv_t group by customer order by customer" > ~/lab/mv_live.txt; A=$(( ($(date +%s%N) - S) / 1000000 ))
$ cat ~/lab/mv_live.txt
c0|40000|3000075000.00
c1|40000|2999955000.00
c2|40000|2999985000.00
c3|40000|3000015000.00
c4|40000|3000045000.00
$ echo "the live query took ${A}ms"
the live query took 34ms
```

Five rows out of two hundred thousand, in seventy-two milliseconds. Some of that is psql starting up
and connecting; the rest is the sequential scan and the hash aggregate. Run it a thousand times an
hour from a dashboard and you have bought yourself a permanent sequential scan of the whole table.

## CREATE MATERIALIZED VIEW

The statement looks like CREATE VIEW with one extra word, and it does something a CREATE VIEW never
does - it runs the query.

```console runnable
$ S=$(date +%s%N); psql -c "CREATE MATERIALIZED VIEW mv_sum AS SELECT customer, count(*) AS orders, sum(amount) AS total FROM mv_t GROUP BY customer"; B=$(( ($(date +%s%N) - S) / 1000000 ))
SELECT 5
$ echo "the create took ${B}ms"
the create took 38ms
```

Look at the command tag. A CREATE VIEW reports `CREATE VIEW`; this reports `SELECT 5`, the tag of
the query that ran inside it, with the number of rows it stored. Sixty-six milliseconds, which is
the seventy-two from before plus the writing. Creating a materialized view costs one run of the
query, and on a big one that is a maintenance window, not a statement you fire during the day.

Now read the stored result.

```console runnable
$ S=$(date +%s%N); psql -q -tA -F '|' -c "select customer, orders, total from mv_sum order by customer" > ~/lab/mv_read.txt; C=$(( ($(date +%s%N) - S) / 1000000 ))
$ cat ~/lab/mv_read.txt
c0|40000|3000075000.00
c1|40000|2999955000.00
c2|40000|2999985000.00
c3|40000|3000015000.00
c4|40000|3000045000.00
$ echo "reading the matview took ${C}ms"
reading the matview took 16ms
```

The same five rows in thirty-two milliseconds. Do not read too much into the ratio: most of those
thirty-two milliseconds are psql connecting, and the part that is actually the query has gone from a
scan of two hundred thousand rows to a scan of one page. The saving in the server is far larger than
the saving on the clock, and it grows with the table while the thirty-two does not.

## It is a table that remembers a query

A view has no storage. A materialized view has all of it.

```console runnable
$ psql -tA -F '|' -c "select relkind, relispopulated, reltuples, pg_size_pretty(pg_relation_size(oid)) from pg_class where relname = 'mv_sum'"
m|t|-1|8192 bytes
```

`relkind` is `m`, not `v`. `relispopulated` is true. There is a real `pg_relation_size`, eight
kilobytes, which is one page - five rows fit easily. And `reltuples` is minus one, the value that
means nobody has gathered statistics yet; it is the same minus one a freshly created table carries,
because this is a freshly created table. Analyse it and the planner gets a row count.

```console runnable
$ psql -q -c "ANALYZE mv_sum"
$ psql -tA -F '|' -c "select relkind, relispopulated, reltuples from pg_class where relname = 'mv_sum'"
m|t|5
```

Five rows, as counted by ANALYZE. A matview is in `pg_class` with a filenode, in `pg_statistic` once
analysed, in the autovacuum worker's sights, and in every other place a table is - see
[[physical-storage]] for what the file itself looks like and [[mvcc-and-vacuum]] for what vacuum does
with it.

The query is recorded too, in the same place a view's is.

```console runnable
$ psql -tA -F '|' -c "select rulename, ev_type, is_instead from pg_rewrite where ev_class = 'mv_sum'::regclass"
_RETURN|1|t
```

An `_RETURN` rule, `ev_type` 1 for SELECT, `is_instead` true - byte for byte the arrangement a plain
view has, which is how the definition survives and how REFRESH knows what to run. The difference is
that reads of a matview do not go through the rule. The rewriter leaves the relation alone, because
there is a heap to read.

The standard has no materialized views, so `information_schema` has nowhere to put one.

```console runnable
$ psql -tA -F '|' -c "select (select count(*) from information_schema.tables where table_name = 'mv_sum'), (select count(*) from information_schema.views where table_name = 'mv_sum'), (select count(*) from pg_matviews where matviewname = 'mv_sum')"
0|0|1
```

Not a table, not a view, and one row in `pg_matviews`, which is PostgreSQL's own catalog view for
them. Anything that walks `information_schema.tables` to inventory a schema will miss every
materialized view in it; see [[the-catalogs]] for the general version of that trap.

```console runnable
$ psql -tA -F '|' -c "select schemaname, matviewname, matviewowner, hasindexes, ispopulated from pg_matviews where matviewname = 'mv_sum'"
public|mv_sum|learner|f|t
```

Schema, name, owner, whether it has indexes, and whether it holds data. `pg_matviews` carries the
definition as well.

```console runnable
$ psql -tAc "select definition from pg_matviews where matviewname = 'mv_sum'"
 SELECT customer,
    count(*) AS orders,
    sum(amount) AS total
   FROM mv_t
  GROUP BY customer;
```

The regenerated query, printed the way the parse tree says it, with the trailing semicolon - the same
treatment a view's definition gets. The general-purpose function works on a matview too, and prints
the same thing.

```console runnable
$ psql -tAc "select pg_get_viewdef('mv_sum'::regclass, true)"
 SELECT customer,
    count(*) AS orders,
    sum(amount) AS total
   FROM mv_t
  GROUP BY customer;
```

Now plan a read of it.

```console runnable
$ psql -c "explain (costs off) select customer, total from mv_sum where customer = 'c3'"
            QUERY PLAN
-----------------------------------
 Seq Scan on mv_sum
   Filter: (customer = 'c3'::text)
(2 rows)
```

`Seq Scan on mv_sum`. Nothing about `mv_t`, nothing about grouping, no aggregate node. Compare that
with a plain view over the same query, whose plan is the plan of the underlying query with the base
table and the hash aggregate in it - that comparison is the whole reason a matview exists, and
[[explain-and-the-planner]] has the rest of the vocabulary for reading these.

## Staleness is the price

Add ten orders for `c0` to the table and ask both the matview and the live query.

```console runnable
$ psql -q -c "INSERT INTO mv_t SELECT g, 'c0', 1.00, date '2026-03-01' FROM generate_series(200001, 200010) g"
$ psql -tA -F '|' -c "select customer, orders, total from mv_sum where customer = 'c0'"
c0|40000|3000075000.00
$ psql -tA -F '|' -c "select customer, count(*), sum(amount) from mv_t where customer = 'c0' group by customer"
c0|40010|3000075010.00
```

Forty thousand against forty thousand and ten. The matview is wrong and perfectly happy. No error,
no warning, no flag in the catalog that says so - `relispopulated` is about whether it has ever been
filled, not about whether what it holds is current. A materialized view is a cache with no
invalidation, and whether that is acceptable is a question about your data, not about PostgreSQL.

REFRESH runs the query again and replaces everything. Note the filenode captured before it.

```console runnable
$ F=$(psql -tAc "select pg_relation_filenode('mv_sum'::regclass)")
$ S=$(date +%s%N); psql -c "REFRESH MATERIALIZED VIEW mv_sum"; D=$(( ($(date +%s%N) - S) / 1000000 ))
REFRESH MATERIALIZED VIEW
$ echo "the refresh took ${D}ms"
the refresh took 44ms
```

Forty-four milliseconds, the cost of the query plus the write. REFRESH is not incremental: it does
not look at what changed, it runs the whole query and stores the whole answer, so a refresh of a
matview over a billion rows costs a scan of a billion rows whether one row changed or none did.

```console runnable
$ psql -tA -F '|' -c "select customer, orders, total from mv_sum where customer = 'c0'"
c0|40010|3000075010.00
$ psql -tAc "select pg_relation_filenode('mv_sum'::regclass) <> '$F'::oid"
t
```

The two numbers agree again, and the filenode is not the one from before - the result went into a new
file and the old one was dropped. That is where the lock comes from. Building a new heap and swapping
it in cannot be done underneath a reader.

```console runnable
$ psql -tA -F '|' -c "BEGIN; REFRESH MATERIALIZED VIEW mv_sum; SELECT mode, granted FROM pg_locks WHERE relation = 'mv_sum'::regclass; ROLLBACK"
BEGIN
REFRESH MATERIALIZED VIEW
ShareLock|t
ExclusiveLock|t
AccessExclusiveLock|t
ROLLBACK
```

Three locks on the matview inside that transaction, the strongest of them `AccessExclusiveLock` - the
same lock a DROP takes. Every read of the matview waits for the refresh to finish, and the refresh
waits for every read that started before it. On a dashboard query that runs every ten seconds and a
refresh that takes a minute, that is a minute of stalled dashboards once an hour. The next lesson is
about the form of REFRESH that does not do this, and [[locking]] is the general picture of who waits
for whom.

A refresh is transactional, which is worth knowing because it is not obvious. Add five more orders,
then refresh and roll back.

```console runnable
$ psql -q -c "INSERT INTO mv_t SELECT g, 'c0', 1.00, date '2026-03-01' FROM generate_series(200011, 200015) g"
$ psql -tA -F '|' -c "BEGIN; REFRESH MATERIALIZED VIEW mv_sum; SELECT orders FROM mv_sum WHERE customer = 'c0'; ROLLBACK"
BEGIN
REFRESH MATERIALIZED VIEW
40015
ROLLBACK
$ psql -tAc "select orders from mv_sum where customer = 'c0'"
40010
```

Inside the transaction the matview reports forty thousand and fifteen. After the rollback it reports
forty thousand and ten. The new heap was built, filled and swapped in, and then thrown away with
everything else the transaction did. You can refresh inside a transaction alongside other work and
have the whole thing be one atomic change - and you can cancel a refresh that is taking too long and
be left exactly where you started, which is not true of most things that rewrite a table.

## Nothing records when it was last refreshed

There is no last-refreshed column anywhere in the catalog. If you want to know how stale a matview
is, you have to store that yourself, and the way to do it is to put the clock in the query - a
function like `now()` is evaluated when the query runs, which for a matview means when it was
refreshed, and the value is then frozen into the stored row.

```console runnable
$ psql -q -c "CREATE MATERIALIZED VIEW mv_when AS SELECT now() AS refreshed_at, count(*) AS n FROM mv_t"
$ W=$(psql -tAc "select refreshed_at from mv_when")
$ psql -q -c "REFRESH MATERIALIZED VIEW mv_when"
$ psql -tA -F '|' -c "select refreshed_at > '$W'::timestamptz, n from mv_when"
t|200015
```

The shell holds the timestamp the matview carried before the refresh, and after it the stored value
is strictly greater. That column is now a refresh clock that costs nothing to maintain, readable by
anything that can read the matview, and it survives a restart because it is in the heap. The count
beside it is two hundred thousand and fifteen, all fifteen of the added orders included, because this
matview was created after they landed.

A matview over a matview does not cascade either, for the same reason nothing else does.

```console runnable
$ psql -c "CREATE MATERIALIZED VIEW mv_chain AS SELECT count(*) AS groups, sum(orders) AS orders FROM mv_sum"
SELECT 1
$ psql -tA -F '|' -c "select groups, orders from mv_chain"
5|200010
$ psql -q -c "REFRESH MATERIALIZED VIEW mv_sum"
$ psql -tA -F '|' -c "select (select orders from mv_chain), (select sum(orders) from mv_sum)"
200010|200015
```

`mv_chain` summed five groups to two hundred thousand and ten orders when it was created. The inner
matview has since been refreshed and now adds up to two hundred thousand and fifteen. The outer one
still says two hundred thousand and ten and will keep saying it until somebody refreshes it too.
Chains of materialized views need their refreshes ordered by hand, inner first, and nothing in the
server will do it for you or warn you when it has not been done.

## There is no CREATE OR REPLACE

A view can be redefined in place. A materialized view cannot.

```console runnable
$ psql -c "CREATE OR REPLACE MATERIALIZED VIEW mv_sum AS SELECT customer, count(*) AS orders, sum(amount) AS total FROM mv_t GROUP BY customer" 2>&1 | head -3
ERROR:  syntax error at or near "MATERIALIZED"
LINE 1: CREATE OR REPLACE MATERIALIZED VIEW mv_sum AS SELECT custome...
                          ^
```

A syntax error, pointing at the word. The grammar has no such statement, so changing the query means
DROP and CREATE - the matview is gone and empty for as long as the rebuild takes, and every dependent
object has to be dropped and rebuilt with it. Plan a change to a matview's query the way you would
plan a table migration, not the way you would edit a view; [[migrations]] has the shape.

What ALTER will do is rename things.

```console runnable
$ psql -c "ALTER MATERIALIZED VIEW mv_sum RENAME COLUMN orders TO n"
ALTER MATERIALIZED VIEW
$ psql -tAc "select pg_get_viewdef('mv_sum'::regclass, true)"
 SELECT customer,
    count(*) AS n,
    sum(amount) AS total
   FROM mv_t
  GROUP BY customer;
```

`ALTER MATERIALIZED VIEW ... RENAME COLUMN` works, and the stored definition grows an alias to keep
the new name attached to the same expression, exactly as it does for a view.

```console runnable
$ psql -c "ALTER MATERIALIZED VIEW mv_sum RENAME TO mv_grouped"
ALTER MATERIALIZED VIEW
$ psql -tA -F '|' -c "select matviewname from pg_matviews order by 1"
mv_chain
mv_grouped
mv_when
```

And the object itself renames, which is the same catalog row update it is for a table. Three matviews
in the database at this point, one of them under its new name. Put both names back before going on.

```console runnable
$ psql -q -c "ALTER MATERIALIZED VIEW mv_grouped RENAME TO mv_sum" -c "ALTER MATERIALIZED VIEW mv_sum RENAME COLUMN n TO orders"
```

## An index on a stored result

This is the thing a plain view cannot have. The rows are real, so an index over them is real.

```console runnable
$ psql -c "CREATE INDEX mv_sum_c ON mv_sum (customer)"
CREATE INDEX
$ psql -c "explain (costs off) select total from mv_sum where customer = 'c3'"
            QUERY PLAN
-----------------------------------
 Seq Scan on mv_sum
   Filter: (customer = 'c3'::text)
(2 rows)
$ psql -tA -F '|' -c "select hasindexes from pg_matviews where matviewname = 'mv_sum'"
t
```

The index is built, `hasindexes` in `pg_matviews` goes true - and the plan does not change. With five
rows in one page the planner is right not to use it: reading the page is cheaper than reading an
index and then the page. On a matview with enough rows for an index to pay, the plan becomes an index
scan, and that is the second half of what materialising buys. Not only is the aggregate already
computed, you can index the computed answer, which is impossible for a view because there is nothing
to index. See [[indexes]] for choosing one and [[query-tuning]] for deciding whether it earns its
keep.

Storage parameters work too, since this is a heap.

```console runnable
$ psql -c "CREATE MATERIALIZED VIEW mv_fill WITH (fillfactor = 70) AS SELECT customer, count(*) AS orders FROM mv_t GROUP BY customer"
SELECT 5
$ psql -tA -F '|' -c "select relname, reloptions from pg_class where relname in ('mv_fill', 'mv_sum') order by relname"
mv_fill|{fillfactor=70}
mv_sum|
```

`fillfactor` on the matview, set at creation time and visible in `reloptions`. What does not work is
anything that constrains the contents.

```console runnable
$ psql -c "ALTER TABLE mv_sum ALTER COLUMN orders SET NOT NULL" 2>&1 | head -2
ERROR:  ALTER action ALTER COLUMN ... SET NOT NULL cannot be performed on relation "mv_sum"
DETAIL:  This operation is not supported for materialized views.
$ psql -c "ALTER TABLE mv_sum ADD CONSTRAINT mv_sum_chk CHECK (orders > 0)" 2>&1 | head -2
ERROR:  ALTER action ADD CONSTRAINT cannot be performed on relation "mv_sum"
DETAIL:  This operation is not supported for materialized views.
```

Both refused, with the DETAIL spelling out that the operation is not supported for materialized
views. That is consistent rather than arbitrary: the contents are not yours to guarantee anything
about, they are whatever the query returned the last time it ran. If a value has to hold, it has to
hold on the base table, where [[constraints]] can enforce it.

## It is read-only

The rows look like table rows, and writing them is refused four different ways.

```console runnable
$ psql -c "INSERT INTO mv_sum VALUES ('c9', 1, 1)" 2>&1 | head -2
ERROR:  cannot change materialized view "mv_sum"
$ psql -c "UPDATE mv_sum SET orders = 0 WHERE customer = 'c0'" 2>&1 | head -2
ERROR:  cannot change materialized view "mv_sum"
$ psql -c "DELETE FROM mv_sum WHERE customer = 'c0'" 2>&1 | head -2
ERROR:  cannot change materialized view "mv_sum"
$ psql -c "TRUNCATE mv_sum" 2>&1 | head -2
ERROR:  "mv_sum" is not a table
```

Insert, update and delete all say `cannot change materialized view` - there is no instead-of trigger
to hang on it and no rule that would make it updatable, because a write has nowhere to go: the heap
is derived data that the next refresh will overwrite. TRUNCATE gives a different message, that the
relation is not a table, because TRUNCATE checks for a plain table before it checks for anything
else. The only statement that changes the contents of a materialized view is REFRESH.

What you can do is build a plain view on top of one, which is a useful way to put a filter or a
narrower column list in front of a stored result.

```console runnable
$ psql -q -c "CREATE VIEW mv_top AS SELECT customer, total FROM mv_sum WHERE total > 1000"
$ psql -c "explain (costs off) select customer from mv_top"
             QUERY PLAN
-------------------------------------
 Seq Scan on mv_sum
   Filter: (total > '1000'::numeric)
(2 rows)
```

The plan reads the matview and filters it. No base table, no aggregate - the view contributed a
WHERE clause to a scan of the stored rows.

That stack is recorded as dependencies, so the ground cannot be pulled out from under it.

```console runnable
$ psql -c "DROP TABLE mv_t" 2>&1 | head -8
ERROR:  cannot drop table mv_t because other objects depend on it
DETAIL:  materialized view mv_sum depends on table mv_t
materialized view mv_chain depends on materialized view mv_sum
view mv_top depends on materialized view mv_sum
materialized view mv_when depends on table mv_t
materialized view mv_fill depends on table mv_t
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
```

Five objects depending on one table, two of them at one remove: the matview depends on the table, the
chain matview and the plain view depend on the matview, and the drop is refused until it is taken
apart with CASCADE or by hand. It is the same `pg_depend` machinery a view builds, with the same
DETAIL lines.

## The query can be anything

An updatable view has to be a simple SELECT from one table. A materialized view has no such limit,
because nothing is going to be written through it.

```console runnable
$ psql -c "CREATE MATERIALIZED VIEW mv_w AS SELECT customer, amount, rank() OVER (PARTITION BY customer ORDER BY amount DESC) AS r FROM mv_t"
SELECT 200015
$ psql -tA -F '|' -c "select customer, amount, r from mv_w where r = 1 order by customer"
c0|150000.00|1
c1|149997.00|1
c2|149997.75|1
c3|149998.50|1
c4|149999.25|1
```

A window function, partitioned and ranked, stored row by row - two hundred thousand and fifteen rows
of it. The top amount per customer is there to read without the server ranking anything again.
[[window-functions]] is where the function comes from; the point here is that it was allowed, where
an updatable view would have been refused.

ORDER BY is allowed too, and it has an effect a view's ORDER BY does not.

```console runnable
$ psql -c "CREATE MATERIALIZED VIEW mv_o AS SELECT customer, sum(amount) AS total FROM mv_t GROUP BY customer ORDER BY 2 DESC"
SELECT 5
$ psql -tA -F '|' -c "select customer, total from mv_o"
c0|3000075015.00
c4|3000045000.00
c3|3000015000.00
c2|2999985000.00
c1|2999955000.00
```

The rows come back in descending order from a query with no ORDER BY, because that is the order they
were written in and a sequential scan reads them in file order. Do not build on that. It is a
coincidence of the storage: one refresh can reorder them, a parallel plan can interleave them, and an
index scan will ignore the file order entirely. If the order matters, say ORDER BY in the query that
reads it.

## WITH NO DATA

Sometimes you want the object without paying for the query - a migration that creates twenty matviews
and fills them later, or a definition that has to exist before the data does.

```console runnable
$ psql -c "CREATE MATERIALIZED VIEW mv_empty AS SELECT customer, sum(amount) AS total FROM mv_t GROUP BY customer WITH NO DATA"
CREATE MATERIALIZED VIEW
$ psql -tA -F '|' -c "select relispopulated from pg_class where relname = 'mv_empty'"
f
$ psql -c "select * from mv_empty" 2>&1 | head -3
ERROR:  materialized view "mv_empty" has not been populated
HINT:  Use the REFRESH MATERIALIZED VIEW command.
```

The tag is `CREATE MATERIALIZED VIEW` this time rather than `SELECT 5`, because no query ran.
`relispopulated` is false, and the server refuses to read it rather than pretending it is empty - the
error says it has not been populated and the hint names the statement that fixes it. That distinction
matters: an unpopulated matview is not a matview with no rows, and a query that would have returned
zero rows is a different thing from a query that was never run.

```console runnable
$ psql -c "REFRESH MATERIALIZED VIEW mv_empty"
REFRESH MATERIALIZED VIEW
$ psql -tA -F '|' -c "select count(*) from mv_empty"
5
```

REFRESH populates it and the count works. The trip can be made in reverse, which is the part people
do not expect.

```console runnable
$ psql -c "REFRESH MATERIALIZED VIEW mv_empty WITH NO DATA"
REFRESH MATERIALIZED VIEW
$ psql -tA -F '|' -c "select relispopulated, pg_relation_size(oid) from pg_class where relname = 'mv_empty'"
f|0
$ psql -c "select count(*) from mv_empty" 2>&1 | head -2
ERROR:  materialized view "mv_empty" has not been populated
HINT:  Use the REFRESH MATERIALIZED VIEW command.
```

`REFRESH ... WITH NO DATA` throws the data away and marks the matview unpopulated again, and the
relation size goes to zero. It is the cheapest way to release the space a matview is holding without
dropping the definition, and it is a foot-gun in a script that meant to refresh: a stray
`WITH NO DATA` turns a refresh into a truncate, and every reader starts getting the error above.

Dropping one is ordinary.

```console runnable
$ psql -tA -F '|' -c "select c.relname, c.relkind, c.relispopulated from pg_class c where c.relkind = 'm' order by 1"
mv_chain|m|t
mv_empty|m|f
mv_fill|m|t
mv_o|m|t
mv_sum|m|t
mv_w|m|t
mv_when|m|t
$ psql -c "DROP MATERIALIZED VIEW mv_empty"
DROP MATERIALIZED VIEW
$ psql -c "DROP MATERIALIZED VIEW IF EXISTS mv_nope" 2>&1
NOTICE:  materialized view "mv_nope" does not exist, skipping
DROP MATERIALIZED VIEW
```

Seven matviews in the database, one of them unpopulated and all of them visible by `relkind`, and
`DROP MATERIALIZED VIEW` to remove them. The `IF EXISTS` form prints the same kind of notice a
missing table gets, with the object type spelled out.

## Vacuum and statistics treat it as a table

Because it is one.

```console runnable
$ psql -q -c "VACUUM ANALYZE mv_sum"
$ psql -tA -F '|' -c "select relname, n_live_tup > 0 from pg_stat_all_tables where relname = 'mv_sum'"
mv_sum|t
```

VACUUM ANALYZE runs on it without complaint and it has a row in `pg_stat_all_tables` with live tuples
counted. Autovacuum will visit it after a refresh churns its rows, the planner will use its
statistics, and [[monitoring]] will show it alongside the tables. The only thing it does not do is
accept writes.

## Other engines

MySQL has no materialized views at all. The words are not in the grammar.

```console runnable
$ mysql learner -e "create materialized view mv_m as select 1;" 2>&1 | head -2
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'materialized view mv_m as select 1' at line 1
```

Error 1064, a syntax error, pointing at `materialized view`. What people build instead is a table
plus a statement that fills it - `CREATE TABLE ... SELECT` for the first fill and a periodic
`INSERT INTO ... SELECT` afterwards, scheduled with the event scheduler or by whatever runs the
application's jobs. The refresh is then yours to make atomic, which usually means filling a second
table and renaming.

SQLite is the same answer with a shorter error.

```console runnable
$ rm -f ~/lab/mv.db
$ sqlite3 ~/lab/mv.db "create table t (a int); create materialized view v as select count(*) from t;" 2>&1 | head -3
Error: in prepare, near "materialized": syntax error
  create materialized view v as select count(*) from t;
         ^--- error here
$ sqlite3 ~/lab/mv.db "create table t_sum (n int); insert into t values (1), (2); insert into t_sum select count(*) from t; select n from t_sum;"
2
```

A syntax error at `materialized`, and then the hand-built version: a table for the summary and an
INSERT that computes it. Two rows in, a stored two out. Neither engine has anything equivalent to
REFRESH, so neither has the one thing that makes a matview safe - a single statement that replaces
the whole result atomically. [[other-engines]] collects the rest of these gaps.

```console runnable
$ rm -f ~/lab/mv.db ~/lab/mv_live.txt ~/lab/mv_read.txt
$ psql -q -c "DROP SCHEMA public CASCADE" -c "CREATE SCHEMA public"
```

A materialized view is the one object in this module that is not a naming device. The others give a
query a name; this one gives a query's answer a place to live, and everything about it follows from
that - the file, the index, the lock, the read-only rows, and the fact that nobody tells you it has
gone out of date.

## Check yourself

```quiz
id: mv-tag
question: "A CREATE MATERIALIZED VIEW over a query that returns five rows prints which command tag?"
options:
  - text: SELECT 5, because the statement ran the query and stored its rows
    correct: true
  - text: CREATE MATERIALIZED VIEW, the way CREATE VIEW prints CREATE VIEW
    correct: false
  - text: INSERT 0 5, because five rows were written
    correct: false
  - text: SELECT 0, because no client read the rows
    correct: false
explain: "Creating a materialized view runs the query, and the tag reported is the query's own tag with the number of rows stored. The CREATE MATERIALIZED VIEW tag is what you get from the WITH NO DATA form, where no query ran."
```

```quiz
id: mv-catalog
question: "Where does a materialized view show up?"
options:
  - text: In pg_class with relkind m and in pg_matviews, but in neither information_schema.tables nor information_schema.views
    correct: true
  - text: In pg_class with relkind v, like any other view
    correct: false
  - text: In information_schema.views, with is_updatable NO
    correct: false
  - text: In information_schema.tables, because it has storage
    correct: false
explain: "The SQL standard has no materialized views, so information_schema has nowhere to record one and a query over it will miss every matview in the schema. PostgreSQL puts them in pg_class with relkind m, and pg_matviews is the convenience view over that."
```

```quiz
id: mv-stale
question: "Rows are inserted into the table a materialized view was built over. What does a read of the matview report?"
options:
  - text: The answer from the last refresh, with nothing to indicate it is out of date
    correct: true
  - text: The new answer, because the definition is re-evaluated on read
    correct: false
  - text: An error saying the matview is stale
    correct: false
  - text: The old answer, with relispopulated turned false
    correct: false
explain: "Nothing re-evaluates and nothing notices. relispopulated says whether the matview has ever been filled, not whether what it holds is current, so staleness is invisible in the catalog and has to be reasoned about from how often you refresh."
```

```quiz
id: mv-refresh
question: "One row of a million-row table changes. What does REFRESH MATERIALIZED VIEW cost?"
options:
  - text: A full run of the query, the same as it would cost if every row had changed
    correct: true
  - text: One row of work, because the refresh is incremental
    correct: false
  - text: Nothing, because the matview can tell nothing material changed
    correct: false
  - text: A full run only the first time, then an incremental update
    correct: false
explain: "REFRESH is not incremental in any form. It runs the stored query from the top, builds a new heap from the result and swaps it in, so the cost is the cost of the query and is unrelated to how much changed."
```

```quiz
id: mv-lock
question: "A plain REFRESH MATERIALIZED VIEW is running. What happens to a SELECT from that matview?"
options:
  - text: It waits, because the refresh holds an AccessExclusiveLock on the matview
    correct: true
  - text: It reads the old contents, because the refresh builds the new heap beside them
    correct: false
  - text: It fails with a serialization error
    correct: false
  - text: It reads whatever rows the refresh has written so far
    correct: false
explain: "A refresh writes a new file and swaps it in, which cannot happen underneath a reader, so it takes the strongest lock there is - the same one DROP takes. Readers queue behind it for the whole refresh. CONCURRENTLY is the form that trades that away."
```

```quiz
id: mv-replace
question: "How do you change the query behind an existing materialized view?"
options:
  - text: Drop it and create it again, because there is no CREATE OR REPLACE for a matview
    correct: true
  - text: CREATE OR REPLACE MATERIALIZED VIEW, with the same column names and types
    correct: false
  - text: ALTER MATERIALIZED VIEW ... AS, followed by a refresh
    correct: false
  - text: Refresh it, which re-reads the definition from the catalog
    correct: false
explain: "The grammar has no CREATE OR REPLACE MATERIALIZED VIEW and ALTER cannot touch the query, so changing it means DROP and CREATE - the object disappears for the length of the rebuild and dependent objects have to be rebuilt too. Rename is the only thing ALTER will do here."
```

```quiz
id: mv-nodata
question: "A matview was created WITH NO DATA. What does a SELECT from it do?"
options:
  - text: Fails, saying the materialized view has not been populated, with a hint naming REFRESH
    correct: true
  - text: Returns no rows, the same as a matview whose query matched nothing
    correct: false
  - text: Runs the stored query and returns its result
    correct: false
  - text: Fails, saying the relation does not exist
    correct: false
explain: "An unpopulated matview is not an empty one, and the server refuses to pretend otherwise. The error distinguishes a query that was never run from a query that returned nothing, and the hint names the statement that fixes it."
```

```quiz
id: mv-write
question: "What does an INSERT into a materialized view do?"
options:
  - text: Fails with cannot change materialized view, and no trigger or rule will make it work
    correct: true
  - text: Succeeds, and the row survives until the next refresh
    correct: false
  - text: Fails, unless an INSTEAD OF trigger is defined on the matview
    correct: false
  - text: Succeeds, and is written through to the base table
    correct: false
explain: "The contents are derived data that the next refresh overwrites, so there is nowhere for a write to go. Insert, update and delete are all refused outright, TRUNCATE is refused as not a table, and REFRESH is the only statement that changes what a matview holds."
```

```quiz
id: mv-when
question: "How do you find out when a materialized view was last refreshed?"
options:
  - text: Store it yourself - a now() in the query is frozen into the stored rows at refresh time
    correct: true
  - text: Read the last_refresh column from pg_matviews
    correct: false
  - text: Read the refresh timestamp from pg_stat_all_tables
    correct: false
  - text: Subtract the matview's age from pg_postmaster_start_time
    correct: false
explain: "No catalog records it. The usual trick is to put the clock in the query, because a volatile function is evaluated when the query runs - which for a matview is when it was refreshed - and the value is then stored like any other column."
```

```mistakes
- mistake: "Expecting a materialized view to keep itself up to date"
  fix: "Nothing refreshes it. A write to the base table does not touch it, a read of it does not re-evaluate anything, and no catalog column marks it stale. Decide who runs REFRESH and how often before you create one, because that schedule is the matview's accuracy."
- mistake: "Assuming REFRESH only recomputes what changed"
  fix: "It runs the whole query every time. A matview over a billion rows costs a billion-row scan to refresh whether one row changed or none did, so the refresh cost is the query cost and the only lever you have is frequency."
- mistake: "Refreshing on a schedule without thinking about the lock"
  fix: "A plain refresh takes an AccessExclusiveLock, so every reader waits for the whole refresh and the refresh waits for every reader that started first. Either refresh when nobody is reading or use the CONCURRENTLY form, which exists for exactly this."
- mistake: "Inventorying a schema through information_schema and missing the matviews"
  fix: "The standard has no materialized views, so they appear in neither information_schema.tables nor information_schema.views. Use pg_matviews, or pg_class with relkind m, when the answer has to include them."
- mistake: "Reaching for CREATE OR REPLACE MATERIALIZED VIEW"
  fix: "There is no such statement - it is a syntax error. Changing the query means DROP and CREATE, with the matview empty for the length of the rebuild and every dependent object rebuilt with it, which is a migration rather than an edit."
- mistake: "Treating an unpopulated matview as an empty one"
  fix: "A read of it is an error, not zero rows, because WITH NO DATA records that the query has never run. Code that handles no rows will not handle this, so either populate it on creation or check relispopulated first."
- mistake: "Typing WITH NO DATA on a REFRESH"
  fix: "That form discards the contents and marks the matview unpopulated, which turns an intended refresh into a truncate and starts every reader getting the not-populated error. It is useful for releasing space on purpose and dangerous in a script that meant to fill something."
- mistake: "Relying on the order rows come back in from a matview"
  fix: "An ORDER BY in the definition decides the order the rows were written in, and a sequential scan happens to read them that way, but a refresh, an update, an index scan or a parallel plan can all change it. Say ORDER BY in the query that reads it."
- mistake: "Putting a constraint on a materialized view"
  fix: "ALTER refuses both SET NOT NULL and ADD CONSTRAINT, and says so. The contents are whatever the query returned, not something you get to guarantee, so a rule that has to hold belongs on the base table where a constraint can enforce it."
- mistake: "Chaining matviews and expecting one refresh to reach the others"
  fix: "A matview over a matview reads a stored result and stores its own, so refreshing the inner one leaves the outer one exactly as stale as it was. The refresh order is yours to get right, inner first, and nothing will warn you when it has been missed."
```

## Practice

```task
id: xm-store
title: "What the stored result is and what it costs"
goal: |
  Work in `/home/learner/lab/views/matview/store`. The table `xm_t (id int PRIMARY KEY, customer
  text, amount numeric(10,2))` holds fifty thousand rows over five customers, `c0` to `c4`.

  Build two objects over the same query - the customer, a count of rows as `orders` and a sum of
  amounts as `total`, grouped by customer. Make `xm_sum` a materialized view and `xm_v` a plain
  view. Then insert a hundred more rows for `c0`, ids 50001 to 50100 with an amount of 1.00 each,
  and read the order total out of both. Then refresh the materialized view and read it again.

  Write four files:

  1. `kind.txt`: two lines, `relname|relkind|stores` for the two objects ordered by name, where
     `stores` is whether the relation size is greater than zero.
  2. `stale.txt`: one line, `matview|view` - the sum of orders each one reports after the insert.
  3. `fresh.txt`: one line, the sum of orders the materialized view reports after the refresh.
  4. `same.txt`: one line, whether that sum now equals the number of rows in the table.
folder: /home/learner/lab/views/matview/store
setup: |
  mkdir -p /home/learner/lab/views/matview/store
  rm -f /home/learner/lab/views/matview/store/*.txt
  psql -q -c "DROP MATERIALIZED VIEW IF EXISTS xm_sum" 2>/dev/null
  psql -q -c "DROP VIEW IF EXISTS xm_v" 2>/dev/null
  psql -q -c "DROP TABLE IF EXISTS xm_t CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xm_t (id int PRIMARY KEY, customer text, amount numeric(10,2))" 2>/dev/null
  psql -q -c "INSERT INTO xm_t SELECT g, 'c' || (g % 5), g * 0.50 FROM generate_series(1,50000) g" 2>/dev/null
hints:
  - "relkind is a single character and prints as one; the size comparison gives t or f."
  - "Two scalar subqueries in one select list put both totals on one line."
  - "The view needs no refresh and cannot be given one."
checks:
  - name: One of them stores its answer and the other does not
    run: cd /home/learner/lab/views/matview/store && test -s kind.txt && cat kind.txt
    expect: |
      xm_sum|m|t
      xm_v|v|f
  - name: The matview reports the old answer and the view the new one
    run: cd /home/learner/lab/views/matview/store && test -s stale.txt && cat stale.txt
    expect: "50000|50100"
  - name: The refresh brings it level
    run: cd /home/learner/lab/views/matview/store && test -s fresh.txt && cat fresh.txt
    expect: "50100"
  - name: And level means equal to the table
    run: cd /home/learner/lab/views/matview/store && test -s same.txt && cat same.txt
    expect: "t"
solution: |
  cd /home/learner/lab/views/matview/store
  psql -q -c "CREATE MATERIALIZED VIEW xm_sum AS SELECT customer, count(*) AS orders, sum(amount) AS total FROM xm_t GROUP BY customer"
  psql -q -c "CREATE VIEW xm_v AS SELECT customer, count(*) AS orders, sum(amount) AS total FROM xm_t GROUP BY customer"
  psql -q -tA -F '|' -c "select relname, relkind, pg_relation_size(oid) > 0 from pg_class where relname in ('xm_sum', 'xm_v') order by relname" > kind.txt
  psql -q -c "INSERT INTO xm_t SELECT g, 'c0', 1.00 FROM generate_series(50001, 50100) g"
  psql -q -tA -F '|' -c "select (select sum(orders) from xm_sum), (select sum(orders) from xm_v)" > stale.txt
  psql -q -c "REFRESH MATERIALIZED VIEW xm_sum"
  psql -q -tAc "select sum(orders) from xm_sum" > fresh.txt
  psql -q -tAc "select (select sum(orders) from xm_sum) = (select count(*) from xm_t)" > same.txt
  cat kind.txt stale.txt fresh.txt same.txt
```
```task
id: xm-nodata
title: "Created, unpopulated, filled and emptied"
goal: |
  Work in `/home/learner/lab/views/matview/nodata`. The table `xm_n (id int PRIMARY KEY, customer
  text, amount numeric(10,2))` holds a thousand rows over five customers.

  Create the materialized view `xm_e` over the customer and a sum of amounts as `total`, grouped by
  customer, with no data in it. Try to read it. Then refresh it, count its rows, and refresh it with
  no data again. Finally create `xm_f` over the same query the ordinary way, with data.

  Write four files:

  1. `tag.txt`: two lines, the command tag the first create printed, then the tag the second one
     printed.
  2. `err.txt`: two lines, the error and the hint the read of the unpopulated matview printed.
  3. `count.txt`: one line, how many rows `xm_e` held while it was populated.
  4. `pop.txt`: two lines, `relname|relispopulated|empty` for the two matviews ordered by name,
     where `empty` is whether the relation size is zero.
folder: /home/learner/lab/views/matview/nodata
setup: |
  mkdir -p /home/learner/lab/views/matview/nodata
  rm -f /home/learner/lab/views/matview/nodata/*.txt
  psql -q -c "DROP MATERIALIZED VIEW IF EXISTS xm_e" 2>/dev/null
  psql -q -c "DROP MATERIALIZED VIEW IF EXISTS xm_f" 2>/dev/null
  psql -q -c "DROP TABLE IF EXISTS xm_n CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xm_n (id int PRIMARY KEY, customer text, amount numeric(10,2))" 2>/dev/null
  psql -q -c "INSERT INTO xm_n SELECT g, 'c' || (g % 5), g * 0.50 FROM generate_series(1,1000) g" 2>/dev/null
hints:
  - "The clause goes at the very end of the create statement, after the query."
  - "Keep the tag by letting psql print it and taking the first line."
  - "The read fails on standard error, so redirect both streams before trimming."
checks:
  - name: One create ran the query and the other did not
    run: cd /home/learner/lab/views/matview/nodata && test -s tag.txt && cat tag.txt
    expect: |
      CREATE MATERIALIZED VIEW
      SELECT 5
  - name: An unpopulated matview refuses to be read
    run: cd /home/learner/lab/views/matview/nodata && test -s err.txt && cat err.txt
    expect: |
      ERROR:  materialized view "xm_e" has not been populated
      HINT:  Use the REFRESH MATERIALIZED VIEW command.
  - name: A refresh filled it
    run: cd /home/learner/lab/views/matview/nodata && test -s count.txt && cat count.txt
    expect: "5"
  - name: And WITH NO DATA emptied it again
    run: cd /home/learner/lab/views/matview/nodata && test -s pop.txt && cat pop.txt
    expect: |
      xm_e|f|t
      xm_f|t|f
solution: |
  cd /home/learner/lab/views/matview/nodata
  psql -c "CREATE MATERIALIZED VIEW xm_e AS SELECT customer, sum(amount) AS total FROM xm_n GROUP BY customer WITH NO DATA" | sed -n '1p' > tag.txt
  psql -c "select * from xm_e" 2>&1 | head -2 > err.txt
  psql -q -c "REFRESH MATERIALIZED VIEW xm_e"
  psql -q -tAc "select count(*) from xm_e" > count.txt
  psql -q -c "REFRESH MATERIALIZED VIEW xm_e WITH NO DATA"
  psql -c "CREATE MATERIALIZED VIEW xm_f AS SELECT customer, sum(amount) AS total FROM xm_n GROUP BY customer" | sed -n '1p' >> tag.txt
  psql -q -tA -F '|' -c "select relname, relispopulated, pg_relation_size(oid) = 0 from pg_class where relname in ('xm_e', 'xm_f') order by relname" > pop.txt
  cat tag.txt err.txt count.txt pop.txt
```
```task
id: xm-engines
title: "Read-only, indexed, and built by hand elsewhere"
goal: |
  Work in `/home/learner/lab/views/matview/engines`. The table `xm_g (id int PRIMARY KEY, customer
  text, amount numeric(10,2))` holds fifty thousand rows over two thousand customers.

  Create the materialized view `xm_r` over the customer and a sum of amounts as `total`, grouped by
  customer. Try to insert the row `('c9', 1)` into it. Then build an index called `xm_r_c` on its
  customer column, analyse it, and plan a lookup of the total for `c3` with the costs turned off.

  Then build the same idea by hand in the other two engines. In MySQL, in the `learner` database,
  create `xm_m (id int primary key, amount decimal(10,2))` with three rows of 10, 20 and 30, and a
  summary table `xm_m_sum (n int, total decimal(12,2))` filled by one statement from `xm_m`. In
  SQLite, in `xm.db` in the task folder, create `t (a real)` with the rows 1.5 and 2.5 and a
  summary table `t_sum (n int, total real)` filled the same way.

  Write four files:

  1. `ro.txt`: one line, the error the insert printed.
  2. `plan.txt`: one line, the first line of the plan.
  3. `mysql.txt`: one line, `n|total` from the MySQL summary table.
  4. `sqlite.txt`: one line, `n|total` from the SQLite summary table.
folder: /home/learner/lab/views/matview/engines
setup: |
  mkdir -p /home/learner/lab/views/matview/engines
  rm -f /home/learner/lab/views/matview/engines/*.txt /home/learner/lab/views/matview/engines/xm.db
  psql -q -c "DROP MATERIALIZED VIEW IF EXISTS xm_r" 2>/dev/null
  psql -q -c "DROP TABLE IF EXISTS xm_g CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xm_g (id int PRIMARY KEY, customer text, amount numeric(10,2))" 2>/dev/null
  psql -q -c "INSERT INTO xm_g SELECT g, 'c' || (g % 2000), g * 0.50 FROM generate_series(1,50000) g" 2>/dev/null
  mysql learner -e "drop table if exists xm_m_sum, xm_m;" 2>/dev/null
hints:
  - "Unaligned tuples-only output gives the plan with no borders and no leading spaces."
  - "Without statistics the planner may not pick the index, so analyse before you plan."
  - "concat in MySQL and the string operator in SQLite both put two columns on one line."
checks:
  - name: The materialized view refuses the write
    run: cd /home/learner/lab/views/matview/engines && test -s ro.txt && cat ro.txt
    expect: |
      ERROR:  cannot change materialized view "xm_r"
  - name: The index on the stored result is used
    run: cd /home/learner/lab/views/matview/engines && test -s plan.txt && cat plan.txt
    expect: "Index Scan using xm_r_c on xm_r"
  - name: MySQL needs a table and a statement
    run: cd /home/learner/lab/views/matview/engines && test -s mysql.txt && cat mysql.txt
    expect: "3|60.00"
  - name: SQLite needs the same
    run: cd /home/learner/lab/views/matview/engines && test -s sqlite.txt && cat sqlite.txt
    expect: "2|4.0"
solution: |
  cd /home/learner/lab/views/matview/engines
  psql -q -c "CREATE MATERIALIZED VIEW xm_r AS SELECT customer, sum(amount) AS total FROM xm_g GROUP BY customer"
  psql -c "INSERT INTO xm_r VALUES ('c9', 1)" 2>&1 | sed -n '1p' > ro.txt
  psql -q -c "CREATE INDEX xm_r_c ON xm_r (customer)" -c "ANALYZE xm_r"
  psql -tAc "explain (costs off) select total from xm_r where customer = 'c3'" | sed -n '1p' > plan.txt
  mysql learner -e "create table xm_m (id int primary key, amount decimal(10,2)); insert into xm_m values (1, 10), (2, 20), (3, 30); create table xm_m_sum (n int, total decimal(12,2)); insert into xm_m_sum select count(*), sum(amount) from xm_m;"
  mysql learner -B -N -e "select concat(n, '|', total) from xm_m_sum" > mysql.txt
  sqlite3 xm.db "create table t (a real); insert into t values (1.5), (2.5); create table t_sum (n int, total real); insert into t_sum select count(*), sum(a) from t;"
  sqlite3 xm.db "select n || '|' || total from t_sum;" > sqlite.txt
  cat ro.txt plan.txt mysql.txt sqlite.txt
```
