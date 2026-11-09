---
id: history-and-soft-deletes
title: "History and soft deletes"
summary: "An UPDATE overwrites, and a DELETE removes, and in both cases what was there before is gone. This lesson keeps it three ways. A history table written by a trigger, which leaves the live table alone and records the old version of every row that changes. A valid-range column, which puts the period a row was true in the row itself and lets the database refuse two versions that overlap. And a deleted-at column, which keeps the row and marks it, and then quietly breaks every count, every unique constraint and every foreign key that was written before the column existed. It builds all three, measures what the last one costs on two hundred thousand rows, and ends on the archive table that is usually the better answer."
minutes: 50
objectives:
  - Record the old version of a row in a history table from an AFTER trigger
  - Answer the question of what a row said on a given date
  - Put the period a row was valid in the row, and refuse two overlapping versions
  - Close one period and open the next in one transaction, in either order
  - Add a deleted-at column, and find every query the column just made wrong
  - Keep a unique constraint meaningful when deleted rows stay in the table
  - Move a deleted row to an archive table in one statement
  - Measure what the dead rows cost, and index around them
sources:
  - title: "PostgreSQL trigger procedures"
    url: https://www.postgresql.org/docs/18/plpgsql-trigger.html
  - title: "PostgreSQL range types"
    url: https://www.postgresql.org/docs/18/rangetypes.html
resources:
  - kind: reference
    title: "PostgreSQL CREATE TABLE and EXCLUDE"
    url: https://www.postgresql.org/docs/18/sql-createtable.html
  - kind: reference
    title: "MySQL generated columns"
    url: https://dev.mysql.com/doc/refman/8.4/en/create-table-generated-columns.html
  - kind: reference
    title: "SQLite partial indexes"
    url: https://www.sqlite.org/partialindex.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

A table holds what is true now. An UPDATE replaces one truth with another and keeps no note of the first, and a DELETE takes the row away entirely. For most data that is exactly right. For some of it - a price, a salary, an address, an order status, anything you will later be asked about as of a date - it is a loss, and the loss is silent: nobody notices until the question arrives.

There are three answers, and this lesson builds all three, because they are not interchangeable.

A **history table** is a second table that the live table writes into as it changes. The live table keeps its shape and its speed, and the old versions pile up next door. A **valid-range column** puts the period in the row: the table stops being a set of things and becomes a set of versions, and the current row is the one whose period has no end. A **deleted-at column** - a soft delete - keeps the deleted row in place with a mark on it, which is the cheapest thing to write and the most expensive thing to live with, because every query that was correct before the column existed is now wrong.

Start clean.
```console runnable
$ psql -q -c "DROP VIEW IF EXISTS hs_live, hs_asof" -c "DROP TABLE IF EXISTS hs_hist, hs_ranges, hs_arch, hs_tags, hs_items, hs_big, hs_prices" -c "DROP FUNCTION IF EXISTS hs_track()"
```
## The row that forgets

Here is a price list. The date on each row is when that price took effect, which is already more than most tables bother with.
```console runnable
$ psql -c "CREATE TABLE hs_prices (sku text primary key, amount numeric(8,2) not null, updated_at date not null default '2026-10-01')"
CREATE TABLE
$ psql -c "INSERT INTO hs_prices (sku, amount) VALUES ('tea', 2.50), ('mug', 9.00)"
INSERT 0 2
```
Now the tea goes up.
```console runnable
$ psql -c "UPDATE hs_prices SET amount = 2.95, updated_at = '2026-10-05' WHERE sku = 'tea'" -c "select sku, amount, updated_at from hs_prices order by sku"
UPDATE 1
 sku | amount | updated_at
-----+--------+------------
 mug |   9.00 | 2026-10-01
 tea |   2.95 | 2026-10-05
(2 rows)
```
The table is correct. It is also the only copy, and 2.50 is gone - not archived, not marked, gone. The row count never moved.
```console runnable
$ psql -tA -F '|' -c "select count(*) as rows_now from hs_prices"
2
```
There is one thing worth being precise about here, because it misleads people. PostgreSQL does not overwrite the old row in place: an UPDATE writes a new version and leaves the old one on the page until VACUUM takes it, which is how [[mvcc-and-vacuum]] gives every transaction a consistent view. That old version is not data you can query. It is not addressable by any SQL statement, it will be reclaimed, and it is not a history mechanism. If you want the past, you store it.

## A history table and a trigger

The first design keeps the live table exactly as it is and adds a second table beside it. One row per version that is no longer current, with the period it was valid for and what happened to it.
```console runnable
$ psql -c "CREATE TABLE hs_hist (hist_id bigint generated always as identity primary key, sku text not null, amount numeric(8,2) not null, valid_from date not null, valid_to date not null, op text not null)"
CREATE TABLE
```
Something has to write those rows. Doing it in the application means every statement everywhere has to remember, and the one that forgets is the one that matters. So the database does it, from a trigger - the subject of [[triggers]], used here for the thing it is best at.

The function reads `OLD`, the row as it was before the statement touched it, and inserts it into the history table. The period it was valid for runs from its own `updated_at` to the new one. `TG_OP` is the statement that fired the trigger, and the branch exists because a DELETE has no `NEW` row at all: reading `NEW.updated_at` in a delete would be an error, not a null.
```console runnable
$ psql -c "CREATE FUNCTION hs_track() RETURNS trigger LANGUAGE plpgsql AS 'BEGIN IF TG_OP = ''DELETE'' THEN INSERT INTO hs_hist (sku, amount, valid_from, valid_to, op) VALUES (OLD.sku, OLD.amount, OLD.updated_at, OLD.updated_at, TG_OP); RETURN OLD; ELSE INSERT INTO hs_hist (sku, amount, valid_from, valid_to, op) VALUES (OLD.sku, OLD.amount, OLD.updated_at, NEW.updated_at, TG_OP); RETURN NEW; END IF; END'"
CREATE FUNCTION
$ psql -c "CREATE TRIGGER hs_track_t AFTER UPDATE OR DELETE ON hs_prices FOR EACH ROW EXECUTE FUNCTION hs_track()"
CREATE TRIGGER
```
Two more price changes.
```console runnable
$ psql -c "UPDATE hs_prices SET amount = 3.20, updated_at = '2026-10-10' WHERE sku = 'tea'" -c "UPDATE hs_prices SET amount = 3.50, updated_at = '2026-10-15' WHERE sku = 'tea'"
UPDATE 1
UPDATE 1
```
Two history rows, written by nobody who knew they were being written.
```console runnable
$ psql -c "select hist_id, sku, amount, valid_from, valid_to, op from hs_hist order by hist_id"
 hist_id | sku | amount | valid_from |  valid_to  |   op
---------+-----+--------+------------+------------+--------
       1 | tea |   2.95 | 2026-10-05 | 2026-10-10 | UPDATE
       2 | tea |   3.20 | 2026-10-10 | 2026-10-15 | UPDATE
(2 rows)
```
The live table still holds exactly one row per sku, which is the whole point of this design.
```console runnable
$ psql -c "select sku, amount, updated_at from hs_prices order by sku"
 sku | amount | updated_at
-----+--------+------------
 mug |   9.00 | 2026-10-01
 tea |   3.50 | 2026-10-15
(2 rows)
```
Now the mug is discontinued. A delete has a problem the update does not: there is no new row, so there is no new date to close the period with. The honest answer is to stamp the row and then delete it, in one transaction, so the history knows when the end came.
```console runnable
$ psql -c "BEGIN" -c "UPDATE hs_prices SET updated_at = '2026-10-20' WHERE sku = 'mug'" -c "DELETE FROM hs_prices WHERE sku = 'mug'" -c "COMMIT"
BEGIN
UPDATE 1
DELETE 1
COMMIT
```
Two rows for the mug, written by the two statements. The UPDATE closed the period that was open, and the DELETE recorded the row one last time with a period of zero length and the word DELETE in it - which is how you can tell "the price has not changed since the 20th" from "it stopped existing on the 20th".
```console runnable
$ psql -c "select hist_id, sku, amount, valid_from, valid_to, op from hs_hist where sku = 'mug' order by hist_id"
 hist_id | sku | amount | valid_from |  valid_to  |   op
---------+-----+--------+------------+------------+--------
       3 | mug |   9.00 | 2026-10-01 | 2026-10-20 | UPDATE
       4 | mug |   9.00 | 2026-10-20 | 2026-10-20 | DELETE
(2 rows)
```
A history table on its own answers "what changed". Stacked on the live table, it answers "what did this say on that date", which is the question people actually ask. The current row is the version with no end, so the view gives it an end far enough away to compare against.
```console runnable
$ psql -c "CREATE VIEW hs_asof AS select sku, amount, valid_from, valid_to, false as current from hs_hist union all select sku, amount, updated_at, date '9999-12-31', true from hs_prices"
CREATE VIEW
```
What did the tea cost on the 12th.
```console runnable
$ psql -c "select sku, amount, valid_from, valid_to from hs_asof where sku = 'tea' and date '2026-10-12' >= valid_from and date '2026-10-12' < valid_to"
 sku | amount | valid_from |  valid_to
-----+--------+------------+------------
 tea |   3.20 | 2026-10-10 | 2026-10-15
(1 row)
```
And the whole life of one sku, in order, with the current version marked.
```console runnable
$ psql -c "select sku, amount, current from hs_asof where sku = 'tea' order by valid_from"
 sku | amount | current
-----+--------+---------
 tea |   2.95 | f
 tea |   3.20 | f
 tea |   3.50 | t
(3 rows)
```
The trigger is visible in the catalog, and what it says there is worth reading: the definition PostgreSQL stores back is not quite the text you typed. `tgenabled` is `O`, meaning it fires in the ordinary case, and the other values - disabled, replica-only, always - are what `ALTER TABLE ... ENABLE` and `DISABLE TRIGGER` write there. [[the-catalogs]] has the rest of the table.
```console runnable
$ psql -tA -F '|' -c "select tgname, tgenabled, pg_get_triggerdef(oid) from pg_trigger where tgrelid = 'hs_prices'::regclass and not tgisinternal"
hs_track_t|O|CREATE TRIGGER hs_track_t AFTER DELETE OR UPDATE ON public.hs_prices FOR EACH ROW EXECUTE FUNCTION hs_track()
```
Now the gap in this design. The trigger is `FOR EACH ROW`, and TRUNCATE does not have rows - it discards the whole file. So a truncate empties the live table and writes nothing at all to the history.
```console runnable
$ psql -c "BEGIN" -c "TRUNCATE hs_prices" -c "select count(*) as history from hs_hist" -c "ROLLBACK"
BEGIN
TRUNCATE TABLE
 history
---------
       4
(1 row)

ROLLBACK
```
The rollback put the rows back, so the live table survived the demonstration. The history still has the four rows it had before, and had that transaction committed it would still have had four - with nothing left to be the history of. If a table has a history trigger, TRUNCATE on it is a bug; the fix is a separate `FOR EACH STATEMENT` trigger on TRUNCATE, or not granting the privilege.
```console runnable
$ psql -tA -F '|' -c "select (select count(*) from hs_prices) as live, (select count(*) from hs_hist) as history"
1|4
```
Four history rows for one live row is the shape of this design: the live table stays small and fast, and the history grows once per change forever. That is a trade you make deliberately, and [[large-tables]] has the partitioning that keeps the growing side manageable.

## The period in the row

The second design does not have two tables. It has one table where the row is not a thing but a version of a thing, with the period it was true for written in it.

A `daterange` holds both ends at once, which lets the database do something it cannot do with two separate date columns: refuse two versions of the same sku whose periods overlap. That is an exclusion constraint, and over a text column and a range it needs GiST support for both - which is what `btree_gist` adds. [[extensions]] covers the mechanics.
```console runnable
$ psql -c "CREATE EXTENSION btree_gist"
ERROR:  extension "btree_gist" already exists
```
Read the constraint as a sentence: no two rows may have the same sku *and* overlapping periods. Equality for the sku, the overlap operator for the period.
```console runnable
$ psql -c "CREATE TABLE hs_ranges (sku text not null, amount numeric(8,2) not null, period daterange not null, EXCLUDE USING gist (sku WITH =, period WITH &&) DEFERRABLE)"
CREATE TABLE
```
Three versions of the tea. A `daterange` is half-open by default - the lower bound is in, the upper is out - so `[2026-10-01,2026-10-05)` and `[2026-10-05,2026-10-10)` touch without overlapping, and the last one with a null upper bound runs to forever.
```console runnable
$ psql -c "INSERT INTO hs_ranges VALUES ('tea', 2.50, daterange('2026-10-01', '2026-10-05')), ('tea', 2.95, daterange('2026-10-05', '2026-10-10')), ('tea', 3.50, daterange('2026-10-10', NULL))"
INSERT 0 3
```
Now a fourth version that overlaps the first two. This is the row a pair of plain date columns would have accepted without comment.
```console runnable
$ psql -c "INSERT INTO hs_ranges VALUES ('tea', 9.99, daterange('2026-10-03', '2026-10-07'))" 2>&1 | head -3
ERROR:  conflicting key value violates exclusion constraint "hs_ranges_sku_period_excl"
DETAIL:  Key (sku, period)=(tea, [2026-10-03,2026-10-07)) conflicts with existing key (sku, period)=(tea, [2026-10-01,2026-10-05)).
```
The detail names both periods and the operator classes they clashed on. Notice what the constraint did *not* object to: a different sku in the same period is a different thing entirely.
```console runnable
$ psql -c "INSERT INTO hs_ranges VALUES ('mug', 9.00, daterange('2026-10-03', '2026-10-07'))"
INSERT 0 1
```
`\d` shows the exclusion constraint under Indexes, because that is what it is underneath - it is enforced by an index, not by a check.
```console runnable
$ psql -c "\d hs_ranges"
                Table "public.hs_ranges"
 Column |     Type     | Collation | Nullable | Default
--------+--------------+-----------+----------+---------
 sku    | text         |           | not null |
 amount | numeric(8,2) |           | not null |
 period | daterange    |           | not null |
Indexes:
    "hs_ranges_sku_period_excl" EXCLUDE USING gist (sku WITH =, period WITH &&) DEFERRABLE
```
The as-of query that needed a view and a union in the previous design is now one containment operator. `@>` asks whether the range contains the date.
```console runnable
$ psql -c "select sku, amount, period from hs_ranges where sku = 'tea' and period @> date '2026-10-07'"
 sku | amount |         period
-----+--------+-------------------------
 tea |   2.95 | [2026-10-05,2026-10-10)
(1 row)
```
And the current version is the one whose period has no upper bound, which `upper_inf` answers without any comparison against today.
```console runnable
$ psql -c "select sku, amount, lower(period) as from_date from hs_ranges where upper_inf(period) order by sku"
 sku | amount | from_date
-----+--------+------------
 tea |   3.50 | 2026-10-10
(1 row)
```
Changing the price now means two statements: close the period that is open, and open a new one. In this order it works, because after the UPDATE there is a gap for the INSERT to land in.
```console runnable
$ psql -c "BEGIN" -c "UPDATE hs_ranges SET period = daterange(lower(period), '2026-10-20') WHERE sku = 'tea' AND upper_inf(period)" -c "INSERT INTO hs_ranges VALUES ('tea', 3.95, daterange('2026-10-20', NULL))" -c "COMMIT"
BEGIN
UPDATE 1
INSERT 0 1
COMMIT
```
Four versions, each picking up where the last left off.
```console runnable
$ psql -c "select sku, amount, period from hs_ranges where sku = 'tea' order by lower(period)"
 sku | amount |         period
-----+--------+-------------------------
 tea |   2.50 | [2026-10-01,2026-10-05)
 tea |   2.95 | [2026-10-05,2026-10-10)
 tea |   3.50 | [2026-10-10,2026-10-20)
 tea |   3.95 | [2026-10-20,)
(4 rows)
```
In the other order it does not work, and this is the thing to understand about the constraint. Insert first and there are momentarily two rows covering the 5th, which is exactly what the constraint is for.
```console runnable
$ psql -c "BEGIN" -c "INSERT INTO hs_ranges VALUES ('mug', 9.50, daterange('2026-10-05', NULL))" -c "UPDATE hs_ranges SET period = daterange(lower(period), '2026-10-05') WHERE sku = 'mug' AND upper(period) = '2026-10-07'" -c "COMMIT" 2>&1 | head -5
BEGIN
ERROR:  conflicting key value violates exclusion constraint "hs_ranges_sku_period_excl"
DETAIL:  Key (sku, period)=(mug, [2026-10-05,)) conflicts with existing key (sku, period)=(mug, [2026-10-03,2026-10-07)).
ERROR:  current transaction is aborted, commands ignored until end of transaction block
ROLLBACK
```
The second ERROR is the shape of an aborted transaction - once a statement fails, nothing else runs until the block ends, which [[transactions]] goes into. The constraint was declared DEFERRABLE, though, so the check can be moved to commit time, and then the order stops mattering: the state in the middle is allowed to be wrong as long as the state at the end is right.
```console runnable
$ psql -c "BEGIN" -c "SET CONSTRAINTS ALL DEFERRED" -c "INSERT INTO hs_ranges VALUES ('mug', 9.50, daterange('2026-10-05', NULL))" -c "UPDATE hs_ranges SET period = daterange(lower(period), '2026-10-05') WHERE sku = 'mug' AND upper(period) = '2026-10-07'" -c "COMMIT"
BEGIN
SET CONSTRAINTS
INSERT 0 1
UPDATE 1
COMMIT
```
Both statements ran, the commit checked, and the mug now has two tidy periods.
```console runnable
$ psql -c "select sku, amount, period from hs_ranges where sku = 'mug' order by lower(period)"
 sku | amount |         period
-----+--------+-------------------------
 mug |   9.00 | [2026-10-03,2026-10-05)
 mug |   9.50 | [2026-10-05,)
(2 rows)
```
The index the constraint created is a GiST index over both columns, and nothing else was asked for. Note what the `indexdef` does *not* say - the operators are in the constraint, not the index definition.
```console runnable
$ psql -tA -F '|' -c "select indexname, indexdef from pg_indexes where tablename = 'hs_ranges'"
hs_ranges_sku_period_excl|CREATE INDEX hs_ranges_sku_period_excl ON public.hs_ranges USING gist (sku, period)
```
In `pg_constraint` the exclusion constraint has contype `x`, beside the three not-null constraints PostgreSQL 18 records as constraints in their own right. [[constraints]] has the whole set of letters.
```console runnable
$ psql -tA -F '|' -c "select conname, contype, pg_get_constraintdef(oid) from pg_constraint where conrelid = 'hs_ranges'::regclass"
hs_ranges_sku_not_null|n|NOT NULL sku
hs_ranges_amount_not_null|n|NOT NULL amount
hs_ranges_period_not_null|n|NOT NULL period
hs_ranges_sku_period_excl|x|EXCLUDE USING gist (sku WITH =, period WITH &&) DEFERRABLE
```
Counting versions is now a plain aggregate over one table, with no union and no second table to keep in step.
```console runnable
$ psql -c "select sku, count(*) as versions, min(lower(period)) as first_seen from hs_ranges group by sku order by sku"
 sku | versions | first_seen
-----+----------+------------
 mug |        2 | 2026-10-03
 tea |        4 | 2026-10-01
(2 rows)
```
So the range design buys the overlap check, the as-of query without a view, and one table instead of two. It costs the thing people trip over: every query that used to mean "the current price" now has to say so, and the primary key is no longer the sku - it cannot be, because the sku appears several times. Children that referenced it need to reference something else, which is the same problem the next section has in a worse form.

## Soft deletes

The third design is the most popular and the most expensive. Add a nullable date, set it instead of deleting, and the row stays.
```console runnable
$ psql -c "CREATE TABLE hs_items (item_id bigint generated always as identity primary key, name text not null, price numeric(8,2) not null, deleted_at date)"
CREATE TABLE
$ psql -c "INSERT INTO hs_items (name, price) VALUES ('tea', 2.50), ('mug', 9.00), ('pen', 1.20)"
INSERT 0 3
```
The pen is discontinued.
```console runnable
$ psql -c "UPDATE hs_items SET deleted_at = '2026-10-18' WHERE name = 'pen'"
UPDATE 1
```
Nothing was deleted. The table holds three rows, two of them live, and `count(*) filter (where ...)` says all of it in one pass - [[grouping-and-aggregates]] has the filter clause.
```console runnable
$ psql -tA -F '|' -c "select count(*) as all_rows, count(*) filter (where deleted_at is null) as live, count(*) filter (where deleted_at is not null) as deleted from hs_items"
3|2|1
```
And here is the bill. This query was written before the column existed. It was correct then.
```console runnable
$ psql -c "select name, price from hs_items order by name"
 name | price
------+-------
 mug  |  9.00
 pen  |  1.20
 tea  |  2.50
(3 rows)
```
Three rows, one of which is deleted. Every SELECT, every join, every aggregate in the application is now wrong in exactly this way, and nothing in the database will tell you which ones. The sum is wrong by the price of the pen.
```console runnable
$ psql -tA -F '|' -c "select sum(price) as all_rows, sum(price) filter (where deleted_at is null) as live from hs_items"
12.70|11.50
```
Constraints go wrong too, and more quietly. Put a unique constraint on the name, which is a perfectly reasonable rule.
```console runnable
$ psql -c "ALTER TABLE hs_items ADD CONSTRAINT hs_items_name_key UNIQUE (name)"
ALTER TABLE
```
Now stock the pen again. There is no live pen, so this should be allowed.
```console runnable
$ psql -c "INSERT INTO hs_items (name, price) VALUES ('pen', 1.50)" 2>&1 | head -2
ERROR:  duplicate key value violates unique constraint "hs_items_name_key"
DETAIL:  Key (name)=(pen) already exists.
```
The deleted row is still in the table, and the unique constraint can see it. The rule the business wants is "unique among the live rows", which a constraint cannot express - but a partial unique index can, and it is enforced exactly as strictly. [[indexes]] has partial indexes in general.
```console runnable
$ psql -c "ALTER TABLE hs_items DROP CONSTRAINT hs_items_name_key" -c "CREATE UNIQUE INDEX hs_items_live_name ON hs_items (name) WHERE deleted_at IS NULL"
ALTER TABLE
CREATE INDEX
```
The new pen goes in.
```console runnable
$ psql -c "INSERT INTO hs_items (name, price) VALUES ('pen', 1.50)"
INSERT 0 1
```
And a second tea does not, because that one really is a duplicate of something live.
```console runnable
$ psql -c "INSERT INTO hs_items (name, price) VALUES ('tea', 2.95)" 2>&1 | head -2
ERROR:  duplicate key value violates unique constraint "hs_items_live_name"
DETAIL:  Key (name)=(tea) already exists.
```
Two pens in the table, one of them deleted, and the identity column skipped 4 - the insert that the unique constraint refused had already taken its number, which [[creating-tables]] explains.
```console runnable
$ psql -c "select item_id, name, price, deleted_at from hs_items order by item_id"
 item_id | name | price | deleted_at
---------+------+-------+------------
       1 | tea  |  2.50 |
       2 | mug  |  9.00 |
       3 | pen  |  1.20 | 2026-10-18
       5 | pen  |  1.50 |
(4 rows)
```
The partial index shows up in the table description with its WHERE clause, which is the clearest documentation of the rule you are going to get.
```console runnable
$ psql -c "\d hs_items"
                             Table "public.hs_items"
   Column   |     Type     | Collation | Nullable |           Default
------------+--------------+-----------+----------+------------------------------
 item_id    | bigint       |           | not null | generated always as identity
 name       | text         |           | not null |
 price      | numeric(8,2) |           | not null |
 deleted_at | date         |           |          |
Indexes:
    "hs_items_pkey" PRIMARY KEY, btree (item_id)
    "hs_items_live_name" UNIQUE, btree (name) WHERE deleted_at IS NULL
```
Foreign keys have the same blind spot. Here is a child table referencing items.
```console runnable
$ psql -c "CREATE TABLE hs_tags (tag_id bigint generated always as identity primary key, item_id bigint not null references hs_items, label text not null)"
CREATE TABLE
```
Tag item 3 - the deleted pen. The foreign key is perfectly satisfied, because the row is right there.
```console runnable
$ psql -c "INSERT INTO hs_tags (item_id, label) VALUES (3, 'stationery')"
INSERT 0 1
```
A tag on a deleted item, and the database has no opinion about it. A real delete would have been refused or cascaded; a soft delete is an UPDATE, and no referential action in [[constraints]] fires on an UPDATE of a column the key does not include. If deleting a parent should do something to its children, a soft delete means you now write that something yourself.
```console runnable
$ psql -tA -F '|' -c "select t.tag_id, t.label, i.name, i.deleted_at from hs_tags t join hs_items i using (item_id)"
1|stationery|pen|2026-10-18
```
The usual mitigation is to stop letting anybody see the base table. A view with the filter in it is the only safe thing to hand out, and then the filter cannot be forgotten because nobody writes it.
```console runnable
$ psql -c "CREATE VIEW hs_live AS select item_id, name, price from hs_items where deleted_at is null"
CREATE VIEW
```
Three live items.
```console runnable
$ psql -c "select * from hs_live order by item_id"
 item_id | name | price
---------+------+-------
       1 | tea  |  2.50
       2 | mug  |  9.00
       5 | pen  |  1.50
(3 rows)
```
And because this view is a simple one - one table, no aggregate, no DISTINCT - PostgreSQL makes it automatically updatable, so inserts through it work and land in the base table. [[views]] has the rules for when that happens.
```console runnable
$ psql -c "INSERT INTO hs_live (name, price) VALUES ('cup', 4.00)" -c "select count(*) as live from hs_live"
INSERT 0 1
 live
------
    4
(1 row)
```
The trap is the other half of that. A DELETE through the view is a real delete of the underlying row, not a soft one, so the view hides the deleted rows and happily removes live ones.
```console runnable
$ psql -c "DELETE FROM hs_live WHERE name = 'cup'" -c "select count(*) as all_rows from hs_items"
DELETE 1
 all_rows
----------
        4
(1 row)
```
Four rows before, four after - the cup is gone for good. If the point of the column was that nothing is ever really deleted, the view needs the DELETE privilege revoked, or a rule, or a trigger that turns the delete into an update.

## The archive table

Most of the time what people actually want from a soft delete is for the row to leave the working set but still exist somewhere. That is an archive table, and it is one statement.
```console runnable
$ psql -c "CREATE TABLE hs_arch (item_id bigint primary key, name text not null, price numeric(8,2) not null, archived_on date not null)"
CREATE TABLE
```
`WITH d AS (DELETE ... RETURNING ...)` deletes and hands the rows to the INSERT, so the move is atomic and the row is never in both tables or neither. [[writing-data]] has the pattern in full.
```console runnable
$ psql -c "WITH d AS (DELETE FROM hs_items WHERE name = 'pen' AND deleted_at IS NOT NULL RETURNING item_id, name, price) INSERT INTO hs_arch SELECT item_id, name, price, '2026-10-20' FROM d" 2>&1 | head -2
ERROR:  update or delete on table "hs_items" violates foreign key constraint "hs_tags_item_id_fkey" on table "hs_tags"
DETAIL:  Key (item_id)=(3) is still referenced from table "hs_tags".
```
Refused, and for the right reason: the pen still has a tag. This is the referential integrity that the soft delete silently skipped - a real delete has to answer for its children, and here it does. Clear the tag.
```console runnable
$ psql -c "DELETE FROM hs_tags WHERE item_id = 3"
DELETE 1
```
Now the move goes through.
```console runnable
$ psql -c "WITH d AS (DELETE FROM hs_items WHERE name = 'pen' AND deleted_at IS NOT NULL RETURNING item_id, name, price) INSERT INTO hs_arch SELECT item_id, name, price, '2026-10-20' FROM d"
INSERT 0 1
```
The live table has three rows and none of them are deleted, so every query over it is correct without a filter.
```console runnable
$ psql -tA -F '|' -c "select (select count(*) from hs_items) as items, (select count(*) from hs_items where deleted_at is not null) as soft_deleted, (select count(*) from hs_arch) as archived"
3|0|1
```
And the row is in the archive with the date it left.
```console runnable
$ psql -c "select item_id, name, archived_on from hs_arch order by item_id"
 item_id | name | archived_on
---------+------+-------------
       3 | pen  | 2026-10-20
(1 row)
```
That is the trade. The archive table costs a second table and a schema that has to be kept in step with the first, and it buys back the thing the soft delete took away: a live table where `select *` means what it says.

## What it costs

The argument for soft deletes is usually that they are cheap. Here is what they cost when the deleted rows outnumber the live ones, which over a few years they always do.
```console runnable
$ psql -c "CREATE TABLE hs_big (id bigint generated always as identity primary key, label text not null, deleted_at date)"
CREATE TABLE
$ psql -c "INSERT INTO hs_big (label) SELECT 'row ' || g FROM generate_series(1, 200000) g"
INSERT 0 200000
$ psql -c "UPDATE hs_big SET deleted_at = '2026-10-18' WHERE id % 5 <> 0"
UPDATE 160000
```
Two hundred thousand rows, a hundred and sixty thousand of them deleted. The table and its primary key carry all of them.
```console runnable
$ psql -q -c "VACUUM ANALYZE hs_big" -c "select pg_size_pretty(pg_relation_size('hs_big')) as table_size, pg_size_pretty(pg_relation_size('hs_big_pkey')) as pkey_size"
 table_size | pkey_size
------------+-----------
 18 MB      | 8792 kB
(1 row)
```
Forty thousand rows matter.
```console runnable
$ psql -tA -F '|' -c "select count(*) as all_rows, count(*) filter (where deleted_at is null) as live from hs_big"
200000|40000
```
And the count of the ones that matter reads the whole table, because a column that is null four times in five is not selective enough for an index over the whole table to help.
```console runnable
$ psql -c "EXPLAIN (COSTS OFF) select count(*) from hs_big where deleted_at is null"
              QUERY PLAN
--------------------------------------
 Aggregate
   ->  Seq Scan on hs_big
         Filter: (deleted_at IS NULL)
(3 rows)
```
A partial index fixes it, and the fix is the same trick as the unique index above: index the live rows only.
```console runnable
$ psql -c "CREATE INDEX hs_big_live ON hs_big (id) WHERE deleted_at IS NULL"
CREATE INDEX
```
An Index Only Scan - the index holds every row the query needs and the table is not touched at all. [[explain-and-the-planner]] has the plan nodes.
```console runnable
$ psql -q -c "ANALYZE hs_big" -c "EXPLAIN (COSTS OFF) select count(*) from hs_big where deleted_at is null"
                    QUERY PLAN
---------------------------------------------------
 Aggregate
   ->  Index Only Scan using hs_big_live on hs_big
(2 rows)
```
And it is a fifth of the size of the index that covers everything.
```console runnable
$ psql -tA -F '|' -c "select pg_size_pretty(pg_relation_size('hs_big_live')) as partial, pg_size_pretty(pg_relation_size('hs_big_pkey')) as full"
896 kB|8792 kB
```
That number is the honest summary of this whole section: the partial index holds a fifth of the rows and costs a fifth as much, and the dead rows are still in the table, still in every full index, still read by every sequential scan, and the only way to stop paying for them in a particular query is to build something that excludes them. [[query-tuning]] is where that gets systematic.

## Other engines

MySQL writes history the same way and needs no function to do it: the trigger body is the statement.
```console runnable
$ mysql learner -e "DROP TRIGGER IF EXISTS hs_track; DROP TABLE IF EXISTS hs_hist, hs_prices, hs_items"
$ mysql learner -e "CREATE TABLE hs_prices (sku varchar(8) primary key, amount decimal(8,2) not null, updated_at date not null); CREATE TABLE hs_hist (hist_id int auto_increment primary key, sku varchar(8) not null, amount decimal(8,2) not null, valid_from date not null, valid_to date not null)"
$ mysql learner -e "CREATE TRIGGER hs_track AFTER UPDATE ON hs_prices FOR EACH ROW INSERT INTO hs_hist (sku, amount, valid_from, valid_to) VALUES (OLD.sku, OLD.amount, OLD.updated_at, NEW.updated_at)"
```
One update, one history row.
```console runnable
$ mysql learner -e "INSERT INTO hs_prices VALUES ('tea', 2.50, '2026-10-01'); UPDATE hs_prices SET amount = 2.95, updated_at = '2026-10-05' WHERE sku = 'tea'"
$ mysql learner -t -e "SELECT sku, amount, valid_from, valid_to FROM hs_hist"
+-----+--------+------------+------------+
| sku | amount | valid_from | valid_to   |
+-----+--------+------------+------------+
| tea |   2.50 | 2026-10-01 | 2026-10-05 |
+-----+--------+------------+------------+
```
Soft deletes are where MySQL differs, because it has no partial indexes - a unique key covers every row in the table, full stop. The workaround is to make the indexed value itself disappear when the row is deleted: a generated column that is the name while the row is live and null once it is not, with the unique key on that. Nulls are distinct in a unique key, so any number of deleted rows coexist.
```console runnable
$ mysql learner -e "CREATE TABLE hs_items (item_id int auto_increment primary key, name varchar(20) not null, deleted_at date null, name_live varchar(20) GENERATED ALWAYS AS (IF(deleted_at IS NULL, name, NULL)) VIRTUAL, UNIQUE KEY (name_live))"
```
Insert a tea and a pen, delete the pen, insert a pen again.
```console runnable
$ mysql learner -e "INSERT INTO hs_items (name) VALUES ('tea'), ('pen'); UPDATE hs_items SET deleted_at = '2026-10-18' WHERE name = 'pen'; INSERT INTO hs_items (name) VALUES ('pen')"
```
The generated column is the mechanism: two pens, one with a null in it.
```console runnable
$ mysql learner -t -e "SELECT item_id, name, deleted_at, name_live FROM hs_items"
+---------+------+------------+-----------+
| item_id | name | deleted_at | name_live |
+---------+------+------------+-----------+
|       1 | tea  | NULL       | tea       |
|       2 | pen  | 2026-10-18 | NULL      |
|       3 | pen  | NULL       | pen       |
+---------+------+------------+-----------+
```
A live duplicate is still refused, naming the generated column rather than the one you meant.
```console runnable
$ mysql learner -e "INSERT INTO hs_items (name) VALUES ('tea')" 2>&1 | head -2
ERROR 1062 (23000) at line 1: Duplicate entry 'tea' for key 'hs_items.name_live'
```
And the partial index that would have made the column unnecessary is a syntax error.
```console runnable
$ mysql learner -e "CREATE UNIQUE INDEX hs_items_live ON hs_items (name) WHERE deleted_at IS NULL" 2>&1 | head -2
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'WHERE deleted_at IS NULL' at line 1
```
Exclusion constraints are PostgreSQL only, so the overlap check has no equivalent in either other engine - in MySQL it is a trigger or a stored procedure, and the race between checking and inserting is yours to think about.

SQLite does triggers, and the body goes between BEGIN and END.
```console runnable
$ mkdir -p /home/learner/lab/hs && rm -f /home/learner/lab/hs/hs.db
$ sqlite3 /home/learner/lab/hs/hs.db "create table prices (sku text primary key, amount real not null, updated_at text not null); create table hist (hist_id integer primary key, sku text not null, amount real not null, valid_from text not null, valid_to text not null); create trigger track after update on prices begin insert into hist (sku, amount, valid_from, valid_to) values (old.sku, old.amount, old.updated_at, new.updated_at); end;" ".schema prices"
CREATE TABLE prices (sku text primary key, amount real not null, updated_at text not null);
CREATE TRIGGER track after update on prices begin insert into hist (sku, amount, valid_from, valid_to) values (old.sku, old.amount, old.updated_at, new.updated_at); end;
```
The trigger fires and the history row lands, with the real stored as a float rather than a decimal - 2.5, not 2.50.
```console runnable
$ sqlite3 /home/learner/lab/hs/hs.db "insert into prices values ('tea', 2.50, '2026-10-01'); update prices set amount = 2.95, updated_at = '2026-10-05' where sku = 'tea';" "select * from hist;"
1|tea|2.5|2026-10-01|2026-10-05
```
Partial indexes, though, SQLite has had for years, so the soft-delete problem has the same clean answer it has in PostgreSQL.
```console runnable
$ sqlite3 /home/learner/lab/hs/hs.db "create table items (item_id integer primary key, name text not null, deleted_at text); create unique index items_live on items (name) where deleted_at is null;" "insert into items (name) values ('tea'), ('pen');" "update items set deleted_at = '2026-10-18' where name = 'pen';" "insert into items (name) values ('pen');" "select item_id, name, coalesce(deleted_at, '') from items;"
1|tea|
2|pen|2026-10-18
3|pen|
```
Three rows, two pens, one deleted. A live duplicate is still refused, and the message names the column rather than the index.
```console runnable
$ sqlite3 /home/learner/lab/hs/hs.db "insert into items (name) values ('tea');" 2>&1 | head -2
Error: stepping, UNIQUE constraint failed: items.name (19)
```
There is no range type and no exclusion constraint, so a valid-range table in SQLite gets two text columns and a check that one is after the other - which catches a backwards period and does nothing at all about two periods that overlap.
```console runnable
$ sqlite3 /home/learner/lab/hs/hs.db "create table ranges (sku text not null, amount real not null, valid_from text not null, valid_to text, check (valid_to is null or valid_to > valid_from));" "insert into ranges values ('tea', 2.50, '2026-10-01', '2026-10-05');" "insert into ranges values ('tea', 2.95, '2026-10-03', null);" "select count(*) from ranges;"
2
```
Both rows went in, and the second one covers a period the first already claimed.

`pragma_index_list` reports which indexes are partial, which is how you confirm the WHERE clause survived.
```console runnable
$ sqlite3 /home/learner/lab/hs/hs.db "select name, partial from pragma_index_list('items');"
items_live|1
```
So: history tables work everywhere, valid-range columns are enforceable only in PostgreSQL, and soft deletes are available everywhere and cost the same everywhere - with MySQL charging extra, because the unique constraint you wanted needs a generated column to express.

```quiz
id: hs-what-an-update-keeps
question: "An UPDATE changes a price. What happened to the old value?"
options:
  - text: It is gone as far as SQL is concerned - the old row version lingers on the page until VACUUM, but no statement can read it
    correct: true
  - text: It is kept in a system table that can be queried with a time travel clause
    correct: false
  - text: It is kept until the next checkpoint and then discarded
    correct: false
  - text: It is written to the WAL, which can be queried as a history
    correct: false
explain: "MVCC keeps the old version so that older transactions still see it, not so that you can ask about it later. It is unaddressable and will be reclaimed. If you want the past, you store it."
```

```quiz
id: hs-why-a-trigger
question: "Why is the history row written by a trigger rather than by the application?"
options:
  - text: Because every statement that changes the table must write one, and the one that forgets is the one that matters
    correct: true
  - text: Because a trigger is faster than a second INSERT
    correct: false
  - text: Because the application cannot read the old values
    correct: false
  - text: Because a history table may only be written by the server
    correct: false
explain: "The application can do it correctly, in every code path, forever. A trigger makes forgetting impossible, including from psql and from the next migration script."
```

```quiz
id: hs-no-new-on-delete
question: "Why does the trigger function branch on TG_OP instead of just reading NEW.updated_at?"
options:
  - text: In a DELETE trigger NEW is not assigned, so reading a field of it raises an error rather than returning null
    correct: true
  - text: Because NEW is read only in AFTER triggers
    correct: false
  - text: Because TG_OP has to be recorded in the history row anyway
    correct: false
  - text: Because a DELETE sets every NEW field to the column default
    correct: false
explain: "An INSERT has no OLD and a DELETE has no NEW. A plpgsql function that reads a field of an unassigned record fails at runtime, so the branch is not style, it is necessary."
```

```quiz
id: hs-truncate-and-the-trigger
question: "A table has a FOR EACH ROW history trigger. What does TRUNCATE write to the history?"
options:
  - text: Nothing - TRUNCATE discards the file rather than deleting rows, so a row level trigger never fires
    correct: true
  - text: One row per deleted row, the same as a DELETE
    correct: false
  - text: One row recording the truncate
    correct: false
  - text: TRUNCATE is refused while a trigger exists on the table
    correct: false
explain: "This is the hole in the design and it is silent. The fix is a separate FOR EACH STATEMENT trigger on TRUNCATE, or not granting TRUNCATE on a table that keeps history."
```

```quiz
id: hs-half-open
question: "Why do the periods [2026-10-01,2026-10-05) and [2026-10-05,2026-10-10) not conflict under an overlap constraint?"
options:
  - text: A daterange is half open by default - the lower bound is included and the upper is not, so they touch without sharing a day
    correct: true
  - text: Because the exclusion constraint only compares lower bounds
    correct: false
  - text: Because adjacent ranges are a special case the operator allows
    correct: false
  - text: Because the ranges belong to the same key, and the constraint only compares different keys
    correct: false
explain: "This is why half open is the default and why you should write it rather than rely on it. With inclusive upper bounds the 5th would be in both rows and the constraint would be right to refuse the pair."
```

```quiz
id: hs-deferrable-exclusion
question: "What does declaring the exclusion constraint DEFERRABLE let you do?"
options:
  - text: Open the new period before closing the old one, because the check moves to commit time and only the final state has to be legal
    correct: true
  - text: Insert overlapping periods permanently, as long as the transaction commits
    correct: false
  - text: Skip the check for one statement with a session setting
    correct: false
  - text: Keep two open ended periods for the same key
    correct: false
explain: "SET CONSTRAINTS ALL DEFERRED moves the check to COMMIT. The intermediate state may overlap; the committed state may not. Only a constraint declared DEFERRABLE can be deferred at all."
```

```quiz
id: hs-soft-delete-unique
question: "A table has a deleted_at column and a plain UNIQUE constraint on the name. What goes wrong?"
options:
  - text: A deleted row still occupies its name, so the name cannot be reused while the rule the business wants is uniqueness among live rows
    correct: true
  - text: The unique constraint stops being enforced once any row is deleted
    correct: false
  - text: Nothing, because nulls are distinct in a unique constraint
    correct: false
  - text: The constraint has to be dropped before deleted_at can be added
    correct: false
explain: "A constraint cannot carry a WHERE clause. A partial unique index can, is enforced just as strictly, and shows the rule in the table description."
```

```quiz
id: hs-soft-delete-fk
question: "A child row references a parent that has just been soft deleted. What does the foreign key do?"
options:
  - text: Nothing - the parent row is still there, so the key is satisfied and no referential action fires
    correct: true
  - text: It refuses the update that set deleted_at
    correct: false
  - text: It cascades to the child, because the parent is logically gone
    correct: false
  - text: It sets the child's column to null if the action allows it
    correct: false
explain: "A soft delete is an UPDATE of a column the key does not include, so the key never notices. Whatever a real delete would have done to the children, you now have to do yourself."
```

```quiz
id: hs-partial-index-size
question: "On a table where four rows in five are soft deleted, why is a partial index on the live rows a fifth of the size of the primary key?"
options:
  - text: Because it has an entry only for the rows that satisfy its WHERE clause
    correct: true
  - text: Because it is built on a narrower column
    correct: false
  - text: Because partial indexes are stored compressed
    correct: false
  - text: Because the planner drops entries that are never read
    correct: false
explain: "An index over the whole table pays for every dead row on every scan and every insert. The partial index is the only way to stop paying, and the size difference is the measurement of it."
```

```mistakes
- mistake: Treating MVCC as a history mechanism, because the old row version is physically still there.
  fix: It is not addressable by any statement and VACUUM will take it. Store the past deliberately, in a history table or a period column.
- mistake: Writing the history row from the application, in each of the places that change the table.
  fix: Put it in an AFTER trigger. Then the statement nobody remembered to change still writes its history, including the one you type in psql.
- mistake: Reading NEW.updated_at in a trigger function that also fires on DELETE.
  fix: NEW is unassigned in a DELETE, and reading a field of it is a runtime error. Branch on TG_OP and use OLD.
- mistake: Deleting a row and expecting the history to know when it stopped existing.
  fix: A delete brings no new timestamp. Stamp the row and delete it in one transaction, or carry the clock into the trigger some other way.
- mistake: Leaving TRUNCATE available on a table whose history is kept by a row level trigger.
  fix: TRUNCATE fires no row trigger and writes no history. Add a statement level trigger for it, or revoke the privilege.
- mistake: Storing a validity period as two date columns and assuming nothing can overlap.
  fix: Nothing stops it. A range column plus EXCLUDE USING gist refuses the overlap; two plain columns refuse nothing at all.
- mistake: Adding deleted_at and leaving the existing queries alone.
  fix: Every count, sum, join and unique rule written before the column is now wrong. Hand out a filtered view and keep the base table private.
- mistake: Deleting through the view that hides soft deleted rows.
  fix: A DELETE through a simple view is a real delete of the underlying row. Revoke it, or turn it into an UPDATE with a trigger.
- mistake: Expecting a foreign key, or a cascade, to notice that the parent was soft deleted.
  fix: The parent row is still present and the key is satisfied. Whatever the cascade would have done is now application code.
- mistake: Choosing a soft delete because it is cheaper than an archive table.
  fix: It is cheaper to write once and more expensive on every query afterwards. A DELETE with RETURNING feeding an INSERT moves the row in one statement and leaves a table where select star means what it says.
```

## Practice

Three labs. The first keeps the past beside the table, the second keeps it in the table, and the third keeps the row and pays for it.

```task
id: xh-a-history-table
title: "Write the past from a trigger"
goal: |
  Work in `/home/learner/lab/hs-lab/hist`. Nothing is built for you.

  Create `xh_rates (code text primary key, rate numeric(6,2) not null, updated_at date not null)`
  and `xh_rates_hist (hist_id bigint generated always as identity primary key, code text not null,
  rate numeric(6,2) not null, valid_from date not null, valid_to date not null, op text not null)`.
  Write a function `xh_track()` and an AFTER UPDATE OR DELETE row trigger `xh_track_t` on
  `xh_rates` that records the old row in the history, with the period running from the row's own
  `updated_at` to the new one, and `TG_OP` in the `op` column. A delete has no new row, so record
  its period as ending where it began.

  Then put `usd` at 1.00 and `eur` at 0.90, both dated 2026-01-01. Move `usd` to 1.10 on
  2026-03-01 and to 1.20 on 2026-06-01. Finally retire `eur` - stamp it 2026-07-01 and delete it,
  in one transaction, so the history knows when it ended.

  Write four files:

  1. `hist.txt`: the whole history, pipe separated, ordered by hist_id - code, rate, valid_from,
     valid_to, op.
  2. `asof.txt`: the usd rate as of 2026-04-01, from the history alone, with nothing else on the line.
  3. `live.txt`: one line, pipe separated - the number of rows left in `xh_rates` and the number
     of history rows for eur.
  4. `trig.txt`: the definition of your trigger as the catalog reports it.
folder: /home/learner/lab/hs-lab/hist
setup: |
  mkdir -p /home/learner/lab/hs-lab/hist
  rm -f /home/learner/lab/hs-lab/hist/*.txt
  psql -q -c "DROP TABLE IF EXISTS xh_rates_hist, xh_rates" 2>/dev/null
  psql -q -c "DROP FUNCTION IF EXISTS xh_track()" 2>/dev/null
hints:
  - "A function body in single quotes needs its own single quotes doubled, so the comparison against DELETE is written with two of them on each side."
  - "The as of question is one row of the history - the period that contains the date, with the lower bound included and the upper excluded."
  - "pg_get_triggerdef takes the oid from pg_trigger, and tgisinternal tells the foreign key machinery apart from your own trigger."
checks:
  - name: The history holds both changes and both ends of the retired row
    run: cd /home/learner/lab/hs-lab/hist && test -s hist.txt && cat hist.txt
    expect: |
      usd|1.00|2026-01-01|2026-03-01|UPDATE
      usd|1.10|2026-03-01|2026-06-01|UPDATE
      eur|0.90|2026-01-01|2026-07-01|UPDATE
      eur|0.90|2026-07-01|2026-07-01|DELETE
  - name: The rate as of a date in the past
    run: cd /home/learner/lab/hs-lab/hist && test -s asof.txt && cat asof.txt
    expect: "1.10"
  - name: One live row left, two history rows for the retired one
    run: cd /home/learner/lab/hs-lab/hist && test -s live.txt && cat live.txt
    expect: "1|2"
  - name: The trigger as the catalog reports it
    run: cd /home/learner/lab/hs-lab/hist && test -s trig.txt && cat trig.txt
    expect: "CREATE TRIGGER xh_track_t AFTER DELETE OR UPDATE ON public.xh_rates FOR EACH ROW EXECUTE FUNCTION xh_track()"
solution: |
  cd ~/lab/hs-lab/hist
  psql -q -c "CREATE TABLE xh_rates (code text primary key, rate numeric(6,2) not null, updated_at date not null)"
  psql -q -c "CREATE TABLE xh_rates_hist (hist_id bigint generated always as identity primary key, code text not null, rate numeric(6,2) not null, valid_from date not null, valid_to date not null, op text not null)"
  psql -q -c "CREATE FUNCTION xh_track() RETURNS trigger LANGUAGE plpgsql AS 'BEGIN IF TG_OP = ''DELETE'' THEN INSERT INTO xh_rates_hist (code, rate, valid_from, valid_to, op) VALUES (OLD.code, OLD.rate, OLD.updated_at, OLD.updated_at, TG_OP); RETURN OLD; ELSE INSERT INTO xh_rates_hist (code, rate, valid_from, valid_to, op) VALUES (OLD.code, OLD.rate, OLD.updated_at, NEW.updated_at, TG_OP); RETURN NEW; END IF; END'"
  psql -q -c "CREATE TRIGGER xh_track_t AFTER UPDATE OR DELETE ON xh_rates FOR EACH ROW EXECUTE FUNCTION xh_track()"
  psql -q -c "INSERT INTO xh_rates VALUES ('usd', 1.00, '2026-01-01'), ('eur', 0.90, '2026-01-01')"
  psql -q -c "UPDATE xh_rates SET rate = 1.10, updated_at = '2026-03-01' WHERE code = 'usd'"
  psql -q -c "UPDATE xh_rates SET rate = 1.20, updated_at = '2026-06-01' WHERE code = 'usd'"
  psql -q -c "BEGIN" -c "UPDATE xh_rates SET updated_at = '2026-07-01' WHERE code = 'eur'" -c "DELETE FROM xh_rates WHERE code = 'eur'" -c "COMMIT"
  psql -q -tA -F '|' -c "select code, rate, valid_from, valid_to, op from xh_rates_hist order by hist_id" > hist.txt
  psql -q -tA -c "select rate from xh_rates_hist where code = 'usd' and date '2026-04-01' >= valid_from and date '2026-04-01' < valid_to" > asof.txt
  psql -q -tA -F '|' -c "select (select count(*) from xh_rates), (select count(*) from xh_rates_hist where code = 'eur')" > live.txt
  psql -q -tA -c "select pg_get_triggerdef(oid) from pg_trigger where tgrelid = 'xh_rates'::regclass and not tgisinternal" > trig.txt
  cat hist.txt asof.txt live.txt trig.txt
```

```task
id: xh-the-period-in-the-row
title: "Put the period in the row and let the server police it"
goal: |
  Work in `/home/learner/lab/hs-lab/period`. The `btree_gist` extension is installed for you and
  nothing else is.

  Create `xh_plans (plan text not null, price numeric(6,2) not null, period daterange not null)`
  with a DEFERRABLE exclusion constraint that refuses two rows with the same plan and overlapping
  periods. Then give the `basic` plan three versions - 9.00 from 2026-01-01 to 2026-04-01, 9.50
  from 2026-04-01 to 2026-07-01, and 10.00 from 2026-07-01 with no end.

  Try to add a fourth version at 1.00 running from 2026-02-01 to 2026-05-01, and keep the first
  line of the refusal.

  Then raise the price to 11.00 from 2026-10-01, in one transaction, inserting the new open period
  *before* closing the old one. That order is illegal in the middle and legal at the end, so the
  transaction has to defer the check.

  Write four files:

  1. `shape.txt`: one line, pipe separated - the number of versions of `basic` and the number of
     them whose period has no upper bound.
  2. `overlap.txt`: one line, the first line of the error the overlapping version earned.
  3. `now.txt`: the current price of `basic`, found without comparing against a date.
  4. `def.txt`: the exclusion constraint as the catalog reports it.
folder: /home/learner/lab/hs-lab/period
setup: |
  mkdir -p /home/learner/lab/hs-lab/period
  rm -f /home/learner/lab/hs-lab/period/*.txt
  psql -q -c "DROP TABLE IF EXISTS xh_plans" 2>/dev/null
  psql -q -c "CREATE EXTENSION IF NOT EXISTS btree_gist" 2>/dev/null
hints:
  - "The constraint needs an operator per column - equality for the plan and the overlap operator for the period."
  - "SET CONSTRAINTS ALL DEFERRED is a statement inside the transaction, and only a constraint declared DEFERRABLE obeys it."
  - "After the new open period exists there are two rows with no upper bound, so the UPDATE that closes the old one has to name it by its lower bound."
checks:
  - name: Four versions and exactly one of them open
    run: cd /home/learner/lab/hs-lab/period && test -s shape.txt && cat shape.txt
    expect: "4|1"
  - name: The overlapping version is refused by name
    run: cd /home/learner/lab/hs-lab/period && test -s overlap.txt && cat overlap.txt
    expect: 'ERROR:  conflicting key value violates exclusion constraint "xh_plans_plan_period_excl"'
  - name: The current price, from the open period
    run: cd /home/learner/lab/hs-lab/period && test -s now.txt && cat now.txt
    expect: "11.00"
  - name: The constraint as the catalog reports it
    run: cd /home/learner/lab/hs-lab/period && test -s def.txt && cat def.txt
    expect: "EXCLUDE USING gist (plan WITH =, period WITH &&) DEFERRABLE"
solution: |
  cd ~/lab/hs-lab/period
  psql -q -c "CREATE TABLE xh_plans (plan text not null, price numeric(6,2) not null, period daterange not null, EXCLUDE USING gist (plan WITH =, period WITH &&) DEFERRABLE)"
  psql -q -c "INSERT INTO xh_plans VALUES ('basic', 9.00, daterange('2026-01-01', '2026-04-01')), ('basic', 9.50, daterange('2026-04-01', '2026-07-01')), ('basic', 10.00, daterange('2026-07-01', NULL))"
  psql -c "INSERT INTO xh_plans VALUES ('basic', 1.00, daterange('2026-02-01', '2026-05-01'))" 2>&1 | head -1 > overlap.txt
  psql -q -c "BEGIN" -c "SET CONSTRAINTS ALL DEFERRED" -c "INSERT INTO xh_plans VALUES ('basic', 11.00, daterange('2026-10-01', NULL))" -c "UPDATE xh_plans SET period = daterange(lower(period), '2026-10-01') WHERE plan = 'basic' AND lower(period) = '2026-07-01'" -c "COMMIT"
  psql -q -tA -F '|' -c "select count(*), count(*) filter (where upper_inf(period)) from xh_plans where plan = 'basic'" > shape.txt
  psql -q -tA -c "select price from xh_plans where plan = 'basic' and upper_inf(period)" > now.txt
  psql -q -tA -c "select pg_get_constraintdef(oid) from pg_constraint where conrelid = 'xh_plans'::regclass and contype = 'x'" > def.txt
  cat shape.txt overlap.txt now.txt def.txt
```

```task
id: xh-soft-deletes-and-the-archive
title: "Keep the row, pay for it, then move it out"
goal: |
  Work in `/home/learner/lab/hs-lab/soft`. Nothing is built for you.

  Create `xh_parts (part_id bigint generated always as identity primary key, code text not null,
  qty int not null, deleted_at date)` holding `bolt` at 10, `nut` at 20 and `screw` at 30, and
  soft delete the nut by setting its `deleted_at` to 2026-10-18.

  Now show the two halves of the unique problem. Add a plain UNIQUE constraint named
  `xh_parts_code_key` on the code, try to stock a new nut, and keep the refusal. Then drop that
  constraint, build a unique index `xh_parts_live_code` that applies only to the live rows, stock
  the new nut successfully, and try a second bolt - which is a real duplicate and must still be
  refused.

  Finally create `xh_parts_arch (part_id bigint primary key, code text not null, qty int not null,
  archived_on date not null)` and move every soft deleted row into it in one statement, stamped
  2026-10-20, so that nothing in `xh_parts` is marked deleted any more.

  Write four files:

  1. `blocked.txt`: two lines, the error and its detail when the plain constraint refuses the new nut.
  2. `index.txt`: the definition of your partial index as the catalog reports it.
  3. `dup.txt`: two lines, the error and its detail when the second bolt is refused.
  4. `counts.txt`: one line, pipe separated - the rows in `xh_parts`, how many of them are marked
     deleted, and the codes in the archive.
folder: /home/learner/lab/hs-lab/soft
setup: |
  mkdir -p /home/learner/lab/hs-lab/soft
  rm -f /home/learner/lab/hs-lab/soft/*.txt
  psql -q -c "DROP TABLE IF EXISTS xh_parts_arch, xh_parts" 2>/dev/null
hints:
  - "A constraint cannot carry a WHERE clause, so the live rule has to be a CREATE UNIQUE INDEX statement."
  - "A DELETE in a WITH clause can RETURNING its rows, and the statement that wraps it can insert them somewhere else."
  - "pg_indexes has the definition, indexed by indexname."
checks:
  - name: The plain constraint refuses a name a deleted row still holds
    run: cd /home/learner/lab/hs-lab/soft && test -s blocked.txt && cat blocked.txt
    expect: |
      ERROR:  duplicate key value violates unique constraint "xh_parts_code_key"
      DETAIL:  Key (code)=(nut) already exists.
  - name: The partial index carries the rule
    run: cd /home/learner/lab/hs-lab/soft && test -s index.txt && cat index.txt
    expect: "CREATE UNIQUE INDEX xh_parts_live_code ON public.xh_parts USING btree (code) WHERE (deleted_at IS NULL)"
  - name: A live duplicate is still refused
    run: cd /home/learner/lab/hs-lab/soft && test -s dup.txt && cat dup.txt
    expect: |
      ERROR:  duplicate key value violates unique constraint "xh_parts_live_code"
      DETAIL:  Key (code)=(bolt) already exists.
  - name: The deleted row left the table and landed in the archive
    run: cd /home/learner/lab/hs-lab/soft && test -s counts.txt && cat counts.txt
    expect: "3|0|nut"
solution: |
  cd ~/lab/hs-lab/soft
  psql -q -c "CREATE TABLE xh_parts (part_id bigint generated always as identity primary key, code text not null, qty int not null, deleted_at date)"
  psql -q -c "INSERT INTO xh_parts (code, qty) VALUES ('bolt', 10), ('nut', 20), ('screw', 30)"
  psql -q -c "UPDATE xh_parts SET deleted_at = '2026-10-18' WHERE code = 'nut'"
  psql -q -c "ALTER TABLE xh_parts ADD CONSTRAINT xh_parts_code_key UNIQUE (code)"
  psql -c "INSERT INTO xh_parts (code, qty) VALUES ('nut', 25)" 2>&1 | head -2 > blocked.txt
  psql -q -c "ALTER TABLE xh_parts DROP CONSTRAINT xh_parts_code_key"
  psql -q -c "CREATE UNIQUE INDEX xh_parts_live_code ON xh_parts (code) WHERE deleted_at IS NULL"
  psql -q -c "INSERT INTO xh_parts (code, qty) VALUES ('nut', 25)"
  psql -c "INSERT INTO xh_parts (code, qty) VALUES ('bolt', 15)" 2>&1 | head -2 > dup.txt
  psql -q -c "CREATE TABLE xh_parts_arch (part_id bigint primary key, code text not null, qty int not null, archived_on date not null)"
  psql -q -c "WITH d AS (DELETE FROM xh_parts WHERE deleted_at IS NOT NULL RETURNING part_id, code, qty) INSERT INTO xh_parts_arch SELECT part_id, code, qty, '2026-10-20' FROM d"
  psql -q -tA -c "select indexdef from pg_indexes where indexname = 'xh_parts_live_code'" > index.txt
  psql -q -tA -F '|' -c "select (select count(*) from xh_parts), (select count(*) from xh_parts where deleted_at is not null), (select string_agg(code, ',') from xh_parts_arch)" > counts.txt
  cat blocked.txt index.txt dup.txt counts.txt
```
