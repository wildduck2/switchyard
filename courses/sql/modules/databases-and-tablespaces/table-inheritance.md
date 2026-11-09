---
id: table-inheritance
title: "Table inheritance"
summary: "A table can inherit from another table. The child gets the parent's columns and check constraints, a query on the parent reads the children too, and ONLY turns that off. What the child does not get is the parent's indexes, its primary key or anything referencing it, which is the reason this feature stopped being the way to partition a table. Learn it because it is still the mechanism under a handful of real schemas, because the catalog and the plans it produces look exactly like the ones partitioning produces, and because knowing what it does not promise is what tells you to use declarative partitioning instead."
minutes: 45
objectives:
  - Create a child table with INHERITS and read what the catalog recorded
  - Say which columns and constraints a child inherits and which it declares itself
  - Query a parent with and without ONLY and read the Append plan behind it
  - Name what an ALTER on the parent propagates and what it refuses to let you undo on the child
  - Show that a primary key on the parent does not constrain the children
  - Show that a foreign key referencing the parent does not see child rows
  - Say why an index on the parent is not an index on the child
  - Write through a parent with UPDATE, DELETE and TRUNCATE, with and without ONLY
  - Attach and detach a child with INHERIT and NO INHERIT
  - Build the historical constraint-exclusion partitioning pattern and watch the planner skip a child
  - Compare it against declarative partitioning, which routes rows and reports a tree
  - Compare MySQL, which has no inheritance and native partitioning instead, and SQLite, which has a view
sources:
  - title: "PostgreSQL Inheritance"
    url: https://www.postgresql.org/docs/18/ddl-inherit.html
  - title: "PostgreSQL CREATE TABLE"
    url: https://www.postgresql.org/docs/18/sql-createtable.html
resources:
  - kind: reference
    title: "PostgreSQL Table Partitioning"
    url: https://www.postgresql.org/docs/18/ddl-partitioning.html
  - kind: reference
    title: "PostgreSQL ALTER TABLE"
    url: https://www.postgresql.org/docs/18/sql-altertable.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

Inheritance is the oldest structural feature in PostgreSQL, older than the company that sells it, and
it does something no other mainstream engine does: it makes one table a parent of another, so that a
query against the parent reads the parent's rows and every descendant's rows as one result. It was
borrowed from the object-relational ideas of the nineties - the manual still calls a parent a
superclass - and for about fifteen years it was also the only way to split a large table into pieces.

Both of those facts matter, in opposite directions. The second one is why inheritance shows up in
real schemas you will inherit from someone else, and why the plans it produces look like the plans a
partitioned table produces. The first one is why you should not reach for it in a new design: the
guarantees stop at the boundary of one table, so a primary key on a parent constrains the parent and
nothing else, and a foreign key pointing at the parent cannot see a row in a child. Declarative
partitioning, which [[large-tables]] covers properly, exists because those two holes could not be
patched.

This lesson builds a hierarchy, reads everything the catalog records about it, finds each hole by
walking into it, and then builds the same thing both ways - once as the constraint-exclusion pattern
people used before PostgreSQL 10, and once as a declarative partition - so the difference is a thing
you have seen rather than a thing you have been told.

## What INHERITS creates

The clause goes on the child, at the end of its definition, and the child declares only the columns
the parent does not already have.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS ti_m" -c "DROP TABLE IF EXISTS ti_c" -c "DROP TABLE IF EXISTS ti_q" -c "DROP TABLE IF EXISTS ti_p" -c "CREATE TABLE ti_p (id int, name text)" -c "CREATE TABLE ti_c (extra text) INHERITS (ti_p)"
```


Nothing printed, which is what a quiet psql does on success. Look at both tables.

```console runnable
$ psql -c "\d ti_p"
                Table "public.ti_p"
 Column |  Type   | Collation | Nullable | Default
--------+---------+-----------+----------+---------
 id     | integer |           |          |
 name   | text    |           |          |
Number of child tables: 1 (Use \d+ to list them.)
$ psql -c "\d ti_c"
                Table "public.ti_c"
 Column |  Type   | Collation | Nullable | Default
--------+---------+-----------+----------+---------
 id     | integer |           |          |
 name   | text    |           |          |
 extra  | text    |           |          |
Inherits: ti_p
```


The parent gained a line at the bottom counting its children. The child shows three columns - the two
it inherited and the one it declared - and a line naming its parent. Notice that the inherited columns
come first and in the parent's order: a child's column numbering starts with the parent's, and the
locally declared ones follow.

## What the catalog records

One row per parent-child link, in `pg_inherits`.

```console runnable
$ psql -tA -F '|' -c "select inhrelid::regclass, inhparent::regclass, inhseqno from pg_inherits where inhparent = 'ti_p'::regclass"
ti_c|ti_p|1
```


`inhseqno` is the position of this parent in the child's list of parents, counting from one. A child
with two parents has two rows here with sequence numbers 1 and 2, which is a thing we will do later.
[[the-catalogs]] has the rest of the catalog.

The interesting part is on the columns, in two fields of `pg_attribute` that exist entirely for this
feature.

```console runnable
$ psql -tA -F '|' -c "select attname, attnum, attinhcount, attislocal from pg_attribute where attrelid = 'ti_c'::regclass and attnum > 0 and not attisdropped order by attnum"
id|1|1|f
name|2|1|f
extra|3|0|t
```


`attinhcount` counts how many parents contributed this column, and `attislocal` says whether the
column was also declared on this table directly. The two inherited columns were contributed by one
parent each and are not local; `extra` has no contributing parent and is local. Those two numbers are
what the server consults when you try to drop a column, and they are why the next section's refusal
happens.

## Querying the parent, and querying ONLY

Put a row in each table and read the parent.

```console runnable
$ psql -q -c "INSERT INTO ti_p VALUES (1, 'in the parent')" -c "INSERT INTO ti_c VALUES (2, 'in the child', 'x')"
$ psql -tA -F '|' -c "select tableoid::regclass, id, name from ti_p order by id"
ti_p|1|in the parent
ti_c|2|in the child
$ psql -tA -F '|' -c "select (select count(*) from ti_p), (select count(*) from ONLY ti_p), (select count(*) from ti_c)"
2|1|1
```


One insert into each table, two rows out of the parent. This is the whole point of the feature: the
name of the parent in a `FROM` clause means the parent and everything below it. `tableoid` - one of
the system columns this module already covered - is how you tell which table a row actually came out
of, and it is the only way, because nothing in the row itself says.

`ONLY` before the table name turns the expansion off and reads just that table. The counts show it:
two rows through the parent, one in the parent itself, one in the child.

The plans make the mechanism visible.

```console runnable
$ psql -c "explain (costs off) select id from ti_p"
          QUERY PLAN
-------------------------------
 Append
   ->  Seq Scan on ti_p ti_p_1
   ->  Seq Scan on ti_c ti_p_2
(3 rows)
$ psql -c "explain (costs off) select id from ONLY ti_p"
    QUERY PLAN
------------------
 Seq Scan on ti_p
(1 row)
```


An `Append` node with one scan per table in the hierarchy, and the aliases `ti_p_1` and `ti_p_2`
because both scans are standing in for the one name you wrote. With `ONLY`, no `Append` at all - just
the single scan. That is the same node a partitioned table produces, which is why [[explain-and-the-planner]]
treats the two cases together.

What the parent cannot do is see a column it does not have.

```console runnable
$ psql -c "select extra from ti_p" 2>&1 | head -2
ERROR:  column "extra" does not exist
LINE 1: select extra from ti_p
```


The expansion is one-way. A parent query reads the children's rows but only through the parent's
columns, so `extra` is invisible from up here. Query the child directly when you want it.

## What an ALTER on the parent propagates

Add a column to the parent.

```console runnable
$ psql -q -c "ALTER TABLE ti_p ADD COLUMN added int DEFAULT 7"
$ psql -tA -F '|' -c "select attname, attinhcount, attislocal from pg_attribute where attrelid = 'ti_c'::regclass and attname = 'added'"
added|1|f
$ psql -tA -F '|' -c "select id, added from ti_c"
2|7
```


The column appeared on the child, with `attinhcount` 1 and `attislocal` false - the same shape as the
columns the child inherited at creation time. The default came with it, which is why the child's
existing row already reports 7. Column additions, type changes, defaults, `NOT NULL` and check
constraints all propagate down the tree; [[changing-a-live-schema]] covers what each of those costs.

The propagation is not advisory. The child cannot opt out.

```console runnable
$ psql -c "ALTER TABLE ti_c DROP COLUMN added" 2>&1 | head -2
ERROR:  cannot drop inherited column "added"
$ psql -q -c "ALTER TABLE ti_p DROP COLUMN added"
$ psql -tAc "select count(*) from pg_attribute where attrelid = 'ti_c'::regclass and attname = 'added'"
0
```


An inherited column is refused on the child and dropped on the parent, and dropping it on the parent
takes it off the child as well. This is the rule to carry: the shape of a child's inherited columns is
not the child's to change. If you need a child without a column the parent has, you need a different
parent.

## Constraints come down; keys do not

Check constraints behave like columns.

```console runnable
$ psql -c "ALTER TABLE ti_p ADD CONSTRAINT ti_id_positive CHECK (id > 0)"
ALTER TABLE
$ psql -tA -F '|' -c "select conrelid::regclass, conname, coninhcount, conislocal from pg_constraint where conname = 'ti_id_positive' order by 1"
ti_p|ti_id_positive|0|t
ti_c|ti_id_positive|1|f
```


Two rows for one constraint name, one per table, and the same pair of counters as the columns had:
`coninhcount` and `conislocal`. The parent's copy is local and inherited from nobody; the child's
copy came from one parent and was not declared locally. And the child enforces it.

```console runnable
$ psql -c "INSERT INTO ti_c VALUES (-1, 'bad', 'y')" 2>&1 | head -3
ERROR:  new row for relation "ti_c" violates check constraint "ti_id_positive"
DETAIL:  Failing row contains (-1, bad, y).
```


The error names the child, because that is the table the row was going into. So far everything the
parent declares, the child honours.

Now the hole. Add a primary key.

```console runnable
$ psql -c "ALTER TABLE ti_p ADD PRIMARY KEY (id)"
ALTER TABLE
$ psql -tA -F '|' -c "select conrelid::regclass, contype from pg_constraint where contype = 'p' and conrelid in ('ti_p'::regclass, 'ti_c'::regclass)"
ti_p|p
```


One row. The primary key is a constraint on `ti_p` and there is no copy of it on `ti_c`, because a
primary key is backed by a unique index and an index covers exactly one table. Watch what that means.

```console runnable
$ psql -c "INSERT INTO ti_c VALUES (1, 'the same id as the parent row', 'z')"
INSERT 0 1
$ psql -tA -F '|' -c "select tableoid::regclass, id, name from ti_p where id = 1 order by name"
ti_p|1|in the parent
ti_c|1|the same id as the parent row
```


The child accepted a duplicate of the parent's id, and a query through the parent now returns two
rows with id 1. There is no way to stop this with a constraint, because every constraint PostgreSQL
has that enforces uniqueness is backed by an index on one table. This is the first of the two holes,
and it is the reason the manual says inheritance is not a substitute for a key.

The second hole follows from the first: if nothing can guarantee that an id in the hierarchy is
unique, nothing can reference it either.

```console runnable
$ psql -q -c "CREATE TABLE ti_ref (pid int REFERENCES ti_p (id))"
$ psql -c "INSERT INTO ti_ref VALUES (2)" 2>&1 | head -3
ERROR:  insert or update on table "ti_ref" violates foreign key constraint "ti_ref_pid_fkey"
DETAIL:  Key (pid)=(2) is not present in table "ti_p".
$ psql -c "INSERT INTO ti_ref VALUES (1)"
INSERT 0 1
$ psql -q -c "DROP TABLE ti_ref"
```


A foreign key to `ti_p` is a foreign key to the parent table alone. The row with id 2 exists in the
hierarchy - a `SELECT` through the parent finds it - and the constraint says it is not present. The id
that lives in the parent itself is accepted. A referencing table therefore cannot point at a
hierarchy, only at one table of one, which is usually not what the schema meant. [[constraints]] has
the general rules these two demos are special cases of.

## Indexes are not inherited either

Count the indexes before and after creating one on the parent.

```console runnable
$ psql -tA -F '|' -c "select (select count(*) from pg_index where indrelid = 'ti_p'::regclass), (select count(*) from pg_index where indrelid = 'ti_c'::regclass)"
1|0
$ psql -q -c "CREATE INDEX ti_p_name_idx ON ti_p (name)"
$ psql -tA -F '|' -c "select (select count(*) from pg_index where indrelid = 'ti_p'::regclass), (select count(*) from pg_index where indrelid = 'ti_c'::regclass)"
2|0
```


One index on the parent to begin with, which is the primary key's; two after; zero on the child
throughout. An index is a structure over one relation's rows, so a `CREATE INDEX` on a parent is not a
`CREATE INDEX` on the tree. If you want the children indexed, you issue one statement per child, you
name each index yourself, and you remember to do it again every time somebody adds a child. Doing that
by hand is exactly the chore that `CREATE INDEX` on a partitioned parent took away, which [[indexes]]
describes.

## Writing through the parent

Deleting that duplicate first, so the rest of this section reads cleanly. An `UPDATE` naming the
parent updates the whole hierarchy.

```console runnable
$ psql -q -c "DELETE FROM ti_c where extra = 'z'"
$ psql -c "UPDATE ti_p set name = name || ' touched'"
UPDATE 2
$ psql -tA -F '|' -c "select tableoid::regclass, name from ti_p order by name"
ti_c|in the child touched
ti_p|in the parent touched
```


Two rows changed, one in each table. `ONLY` applies to writes the same way it applies to reads.

```console runnable
$ psql -c "UPDATE ONLY ti_p set name = 'only the parent'"
UPDATE 1
$ psql -tA -F '|' -c "select tableoid::regclass, name from ti_p order by name"
ti_c|in the child touched
ti_p|only the parent
```


One row changed, the parent's; the child's still carries the text from the previous statement.
`DELETE` takes the same modifier.

```console runnable
$ psql -c "DELETE FROM ONLY ti_p"
DELETE 1
$ psql -tA -F '|' -c "select (select count(*) from ti_p), (select count(*) from ONLY ti_p)"
1|0
```


The parent's own row is gone and the child's remains, so the hierarchy still answers one. `TRUNCATE`
also takes it, and this is the one worth memorising, because the two forms differ in a way that
destroys data if you get it backwards.

An insert, on the other hand, goes exactly where you sent it.

```console runnable
$ psql -q -c "INSERT INTO ti_p VALUES (10, 'stays here')"
$ psql -tA -F '|' -c "select tableoid::regclass, id from ti_p order by id"
ti_c|2
ti_p|10
```


The new row with id 10 is in the parent itself. There is no routing in inheritance: the parent is an
ordinary table that happens to have children, and a row inserted into it stays in it. Getting rows
into the right child is the application's job, usually through a trigger or a rule, which is the
single biggest practical difference from declarative partitioning and which [[triggers]] covers.

Now the `TRUNCATE` pair.

```console runnable
$ psql -c "TRUNCATE ONLY ti_p"
TRUNCATE TABLE
$ psql -tA -F '|' -c "select (select count(*) from ti_p), (select count(*) from ONLY ti_p)"
1|0
$ psql -c "TRUNCATE ti_p"
TRUNCATE TABLE
$ psql -tAc "select count(*) from ti_p"
0
```


`TRUNCATE ONLY ti_p` emptied the parent and left the child, so the hierarchy still answers one.
`TRUNCATE ti_p` emptied everything. Both printed the same tag. If you reach for the second when you
meant the first, nothing warns you and nothing can be rolled back once the transaction commits.

## Attaching and detaching

A child can be cut loose from its parent without being dropped.

```console runnable
$ psql -c "ALTER TABLE ti_c NO INHERIT ti_p"
ALTER TABLE
$ psql -tA -F '|' -c "select attname, attinhcount, attislocal from pg_attribute where attrelid = 'ti_c'::regclass and attnum > 0 and not attisdropped order by attnum"
id|0|t
name|0|t
extra|0|t
$ psql -tA -F '|' -c "select (select count(*) from pg_inherits where inhparent = 'ti_p'::regclass), (select count(*) from ti_p)"
0|0
```


After `NO INHERIT`, every column reports no contributing parent and is local, the link in
`pg_inherits` is gone, and the parent's count is its own rows alone. The child keeps the columns and
the data; it just stops being a child. The reverse works on any table whose columns already match.

```console runnable
$ psql -c "ALTER TABLE ti_c INHERIT ti_p"
ALTER TABLE
```


That is how you add a child to an existing hierarchy without recreating it, and it is the operation
declarative partitioning renamed to `ATTACH PARTITION` and gave a validation step.

## What you cannot do

A parent with children cannot be dropped on its own.

```console runnable
$ psql -c "DROP TABLE ti_p" 2>&1 | head -4
ERROR:  cannot drop table ti_p because other objects depend on it
DETAIL:  table ti_c depends on table ti_p
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
```


The dependency is recorded like any other, so the usual `CASCADE` applies, and the usual warning
applies with it: the cascade drops the children, data and all.

A child's inherited columns have to be type-compatible with the parent's.

```console runnable
$ psql -c "CREATE TABLE ti_bad (id text) INHERITS (ti_p)" 2>&1 | head -3
NOTICE:  merging column "id" with inherited definition
ERROR:  column "id" has a type conflict
DETAIL:  integer versus text
```


The notice tells you the server tried to merge the two definitions of `id`; the error says it could
not. The notice is worth recognising on its own, because the merge succeeds silently whenever the
types do match, which is how a child ends up with a column it thought it was declaring itself.

Multiple inheritance is allowed, and the merge is how it works.

```console runnable
$ psql -q -c "CREATE TABLE ti_q (id int, qty int)"
$ psql -c "CREATE TABLE ti_m () INHERITS (ti_p, ti_q)" 2>&1 | head -3
NOTICE:  merging multiple inherited definitions of column "id"
CREATE TABLE
$ psql -tA -F '|' -c "select attname, attnum, attinhcount from pg_attribute where attrelid = 'ti_m'::regclass and attnum > 0 and not attisdropped order by attnum"
id|1|2
name|2|1
qty|3|1
```


The child declared nothing, inherited `name` from one parent and `qty` from the other, and got one
`id` column contributed by both - `attinhcount` 2. Column order follows the order of the parents in
the clause. This is a real feature, not an accident, but it is also most of the reason the catalog
needs those counters, and a hierarchy that uses it is a hierarchy nobody will enjoy reading.

```console runnable
$ psql -q -c "DROP TABLE ti_m" -c "DROP TABLE ti_q" -c "DROP TABLE ti_c" -c "DROP TABLE ti_p"
```


## The pattern this was built for

Before PostgreSQL 10, a large table was split by hand: one parent with no rows, one child per range,
a check constraint on each child naming its range, and the planner left to work out which children a
query could skip. The planner's half of that deal is a setting.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS ti_log_2024" -c "DROP TABLE IF EXISTS ti_log_2025" -c "DROP TABLE IF EXISTS ti_log" -c "CREATE TABLE ti_log (id int, ts date)" -c "CREATE TABLE ti_log_2024 (CHECK (ts >= '2024-01-01' AND ts < '2025-01-01')) INHERITS (ti_log)" -c "CREATE TABLE ti_log_2025 (CHECK (ts >= '2025-01-01' AND ts < '2026-01-01')) INHERITS (ti_log)"
$ psql -q -c "INSERT INTO ti_log_2024 VALUES (1, '2024-03-01'), (2, '2024-09-01')" -c "INSERT INTO ti_log_2025 VALUES (3, '2025-04-01')"
$ psql -tAc "show constraint_exclusion"
partition
```


`constraint_exclusion` set to `partition` means the planner tests check constraints against the
query's conditions for inheritance children and declarative partitions, and skips any whose
constraint contradicts the condition. The other values are `on`, which does the test for every table
and costs planning time for no benefit on most of them, and `off`.

Ask for a date that only one child can hold.

```console runnable
$ psql -c "explain (costs off) select count(*) from ti_log where ts = '2025-04-01'"
                   QUERY PLAN
-------------------------------------------------
 Aggregate
   ->  Append
         ->  Seq Scan on ti_log ti_log_1
               Filter: (ts = '2025-04-01'::date)
         ->  Seq Scan on ti_log_2025 ti_log_2
               Filter: (ts = '2025-04-01'::date)
(6 rows)
```


Two scans, not three: `ti_log_2024` was excluded, because its constraint says every row is before
2025 and the condition asks for a date in 2025. The parent is still scanned, because the parent has no
constraint and could hold anything - which is why the pattern always kept the parent empty.

Ask for a date no child can hold.

```console runnable
$ psql -c "explain (costs off) select count(*) from ti_log where ts = '2023-04-01'"
                QUERY PLAN
-------------------------------------------
 Aggregate
   ->  Seq Scan on ti_log
         Filter: (ts = '2023-04-01'::date)
(3 rows)
```


Both children excluded, and the `Append` disappeared with them, leaving a single scan of the empty
parent. That is the whole benefit of the pattern: a query that names a narrow range reads a small
fraction of the data.

The weakness is the one from earlier in the lesson.

```console runnable
$ psql -q -c "INSERT INTO ti_log VALUES (9, '2025-06-01')"
$ psql -tA -F '|' -c "select (select count(*) from ti_log), (select count(*) from ONLY ti_log)"
4|1
```


A row inserted into the parent stays in the parent, so the hierarchy now has a 2025 row that lives
outside the 2025 child, where no constraint describes it and where exclusion cannot reason about it.
Every real deployment of this pattern carried a trigger on the parent to route inserts, and a
convention that nobody ever wrote to the parent directly.

The server does not consider any of this to be partitioning.

```console runnable
$ psql -tAc "select count(*) from pg_partition_tree('ti_log')"
0
$ psql -tA -F '|' -c "select pg_partition_root('ti_log') is null"
t
```


`pg_partition_tree` returns nothing for an inheritance parent and `pg_partition_root` is null. Those
two functions see declarative partitions only, which is a useful way to tell at a glance which kind of
hierarchy you have inherited from a previous team.

## What declarative partitioning does instead

The same shape, built the modern way.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS ti_dp" -c "CREATE TABLE ti_dp (id int, ts date) PARTITION BY RANGE (ts)" -c "CREATE TABLE ti_dp_2025 PARTITION OF ti_dp FOR VALUES FROM ('2025-01-01') TO ('2026-01-01')"
$ psql -q -c "INSERT INTO ti_dp VALUES (1, '2025-06-01')"
$ psql -c "INSERT INTO ti_dp VALUES (2, '2030-06-01')" 2>&1 | head -3
ERROR:  no partition of relation "ti_dp" found for row
DETAIL:  Partition key of the failing row contains (ts) = (2030-06-01).
```


The first row was routed into the 2025 partition without being named. The second had nowhere to go and
was refused, with the failing partition key printed - compare that against the inheritance version,
which silently kept the row in the parent. Routing and refusal are the same mechanism: a partitioned
parent holds no rows of its own, so every row must land in a partition or not land at all.

```console runnable
$ psql -tA -F '|' -c "select relid::regclass, parentrelid::regclass, isleaf, level from pg_partition_tree('ti_dp')"
ti_dp||f|0
ti_dp_2025|ti_dp|t|1
$ psql -tA -F '|' -c "select (select count(*) from ONLY ti_dp), (select count(*) from ti_dp_2025)"
0|1
```


`pg_partition_tree` reports the parent at level 0 as a non-leaf and the partition at level 1 as a
leaf, and the count through `ONLY ti_dp` is zero while the partition holds the row. A partitioned
table has no storage - there is no file for the parent - which is the structural difference behind
every other difference.

The two mechanisms do not mix.

```console runnable
$ psql -c "ALTER TABLE ti_dp INHERIT ti_log" 2>&1 | head -3
ERROR:  cannot change inheritance of partitioned table
```


A partitioned table cannot be made a child of anything or a parent by inheritance; it is one or the
other. What a partitioned table can do, that the inheritance pattern could not, is enforce a primary
key across every partition as long as the partition key is part of it, accept a foreign key that
reaches the whole table, create an index on every partition from one statement, and move a partition
in or out with `ATTACH` and `DETACH`. That list is the list of holes this lesson walked into, which is
why [[large-tables]] is where new work goes.

```console runnable
$ psql -q -c "DROP TABLE ti_dp" -c "DROP TABLE ti_log_2024" -c "DROP TABLE ti_log_2025" -c "DROP TABLE ti_log"
$ psql -tAc "select count(*) from information_schema.tables where table_schema = 'public' and table_name like 'ti%'"
0
```


## Other engines

MySQL has no table inheritance at all, and says so at the parser.

```console runnable
$ mysql learner -e "create table ti_x (id int) inherits (ti_y)" 2>&1 | head -2
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'inherits (ti_y)' at line 1
```


What it has instead is native partitioning, which arrived long before PostgreSQL's and which looks
like a clause on the table rather than a table of its own.

```console runnable
$ mysql learner -B -N -e "drop table if exists ti_pm; create table ti_pm (id int, ts date, primary key (id, ts)) partition by range (year(ts)) (partition p2024 values less than (2025), partition p2025 values less than (2026)); insert into ti_pm values (1, '2024-05-01'), (2, '2025-05-01'); select (select count(*) from ti_pm partition (p2024)), (select count(*) from ti_pm partition (p2025));"
1	1
$ mysql learner -e "insert into ti_pm values (3, '2030-05-01')" 2>&1 | head -2
ERROR 1526 (HY000) at line 1: Table has no partition for value 2030
$ mysql learner -B -N -e "select partition_name, partition_method from information_schema.partitions where table_schema = 'learner' and table_name = 'ti_pm' order by partition_name"
p2024	RANGE
p2025	RANGE
$ mysql learner -e "drop table ti_pm;"
```


One row per partition, selected with a `PARTITION` clause that PostgreSQL has no equivalent of -
PostgreSQL names the partition as a table instead. An unroutable row is refused with the same meaning
and a different number. The partitions are listed in `information_schema.partitions`, and they are
not tables: there is no `ti_pm_p2024` to select from. Note also that the partitioning column has to be
part of every unique key, which is why the primary key there is a pair; PostgreSQL has the same rule
for declarative partitions.

SQLite has neither inheritance nor partitioning. The closest thing is a view over a union.

```console runnable
$ rm -f /home/learner/lab/ti.db
$ sqlite3 /home/learner/lab/ti.db "create table a (id int, name text); create table b (id int, name text); insert into a values (1, 'from a'); insert into b values (2, 'from b'); create view both as select 'a' as src, id, name from a union all select 'b', id, name from b; select * from both order by id;"
a|1|from a
b|2|from b
```


That reads like a parent, with a column standing in for `tableoid`. It does not write like one.

```console runnable
$ sqlite3 /home/learner/lab/ti.db "insert into both values ('a', 3, 'nope');" 2>&1 | head -2
Error: in prepare, cannot modify both because it is a view
```


A view made of a union is not updatable, so every insert has to name its real table, and the
application carries the whole routing problem. [[other-engines]] has the comparison in full.

```console runnable
$ rm -f /home/learner/lab/ti.db
```

```quiz
id: ti-only
question: "A table `s` has two children. What does `select count(*) from ONLY s` count?"
options:
  - text: The rows stored in `s` itself, with no child included
    correct: true
  - text: The rows stored in `s` and in both children, which is what the plain form excludes
    correct: false
  - text: Nothing, because ONLY is a modifier for DELETE and UPDATE and not for SELECT
    correct: false
  - text: The rows of the first child only, in `pg_inherits` sequence order
    correct: false
explain: "Writing the name of a parent means the parent and every descendant, and ONLY turns that expansion off so the statement sees one table. It works on SELECT, UPDATE, DELETE and TRUNCATE alike. The plain form is the one that reads the whole tree, which the plan shows as an Append with one scan per table."
```

```quiz
id: ti-inherits
question: "Which of these does a child table get from its parent at CREATE TABLE time?"
options:
  - text: The columns and the check constraints
    correct: true
  - text: The columns, the check constraints and the indexes
    correct: false
  - text: The columns, the check constraints, the indexes and the primary key
    correct: false
  - text: The columns only, since every constraint has to be declared on each table separately
    correct: false
explain: "Columns, their types, their defaults, their NOT NULL markers and check constraints all come down. Indexes do not, because an index covers one relation, and neither does a primary key or a unique constraint, because both are backed by an index. That boundary is the whole reason declarative partitioning was built."
```

```quiz
id: ti-attinh
question: "A column of a child reports `attinhcount` of 1 and `attislocal` of false. What does that mean?"
options:
  - text: One parent contributed the column and the child did not declare it
    correct: true
  - text: One child inherits the column from this table and nothing declared it locally
    correct: false
  - text: The column exists on one of the parent's children and is missing from the other
    correct: false
  - text: The column was inherited once and has since been dropped, leaving the counter behind
    correct: false
explain: "The two fields are read from the point of view of the table you asked about. attinhcount counts the parents that contributed the column, so a child with two parents that both have it reports 2; attislocal says whether the column also appears in this table's own definition. A column that is inherited and declared locally reports a count and a true, and surviving a NO INHERIT is exactly what that combination buys."
```

```quiz
id: ti-dropcol
question: "`ALTER TABLE child DROP COLUMN c` where `c` was inherited. What happens?"
options:
  - text: It is refused, and dropping the column on the parent removes it from the child instead
    correct: true
  - text: The column is dropped on the child and stays on the parent, which is the point of the feature
    correct: false
  - text: The column is dropped on the child and on the parent, because the two are the same column
    correct: false
  - text: It succeeds with a notice saying the column was detached from its parent definition
    correct: false
explain: "An inherited column is not the child's to remove - the error says it cannot drop an inherited column. The shape of the inherited part of a child is decided by the parent, so a drop on the parent is what takes it off both. If you need a child without a column the parent has, the hierarchy is wrong, not the statement."
```

```quiz
id: ti-pk
question: "A parent has a primary key on `id`. A row with `id` of 1 exists in the parent. An insert puts `id` of 1 into a child. What happens?"
options:
  - text: It succeeds, and a query through the parent now returns two rows with that id
    correct: true
  - text: It is refused by the parent's primary key, which covers the hierarchy
    correct: false
  - text: It succeeds and the child's row shadows the parent's, so the query returns one row
    correct: false
  - text: It is refused, because the child inherited the primary key as a unique constraint
    correct: false
explain: "A primary key is backed by a unique index, and an index covers one relation. The child has no copy of the constraint and no index, so the duplicate is accepted and both rows are returned through the parent. Nothing in inheritance can enforce uniqueness across a hierarchy, which is why the manual says it is not a substitute for a key."
```

```quiz
id: ti-fk
question: "A table has a foreign key referencing a parent's `id`. A row with `id` of 7 exists in a child but not in the parent. What does inserting a reference to 7 do?"
options:
  - text: It is refused, because the constraint sees the parent table alone
    correct: true
  - text: It succeeds, because the hierarchy contains the row and a select through the parent finds it
    correct: false
  - text: It succeeds with a warning that the row was found in a descendant
    correct: false
  - text: It is refused only when the foreign key is declared with MATCH FULL
    correct: false
explain: "A foreign key constraint references one table, and the check it runs does not expand to descendants even though a SELECT on the same name does. So the row is visible through the parent and invisible to the constraint, which refuses with the usual not present in table message. A referencing table cannot point at a hierarchy."
```

```quiz
id: ti-insert
question: "A row is inserted into the parent of an inheritance hierarchy whose children each carry a check constraint for a date range. Where does the row go?"
options:
  - text: Into the parent, where no child's constraint describes it
    correct: true
  - text: Into whichever child's check constraint accepts it
    correct: false
  - text: It is refused, because a parent in this pattern is required to be empty
    correct: false
  - text: Into the child with the lowest `inhseqno`, which acts as a default
    correct: false
explain: "Inheritance has no routing. A parent is an ordinary table that happens to have children, so a row inserted into it is stored in it. Every deployment of the pre-10 partitioning pattern carried a trigger or a rule on the parent to move inserts into the right child. Routing a row by its key, and refusing it when no partition accepts it, is something only declarative partitioning does."
```

```quiz
id: ti-truncate
question: "`TRUNCATE p` and `TRUNCATE ONLY p` on a parent with children. What is the difference?"
options:
  - text: The first empties the parent and every descendant; the second empties the parent alone
    correct: true
  - text: The first empties the parent alone; the second empties the parent and every descendant
    correct: false
  - text: There is no difference, because TRUNCATE always stops at the table it names
    correct: false
  - text: The first is refused while children exist, so ONLY is the only form that works
    correct: false
explain: "TRUNCATE takes the same modifier as SELECT, UPDATE and DELETE, and the plain form is the one that reaches the whole tree. Both print the same tag, nothing warns you, and the rows are gone once the transaction commits. Of all the places where the two forms differ, this is the one worth memorising."
```

```quiz
id: ti-tell
question: "You are handed a database and want to know whether a hierarchy is inheritance or declarative partitioning. Which query answers it?"
options:
  - text: "`select count(*) from pg_partition_tree(parent)`, which is zero for inheritance"
    correct: true
  - text: "`select count(*) from pg_inherits where inhparent = parent`, which is zero for inheritance"
    correct: false
  - text: Neither, since the two mechanisms share both catalogs and cannot be told apart from the catalog
    correct: false
  - text: "`select relkind from pg_class`, which reports `r` for a partitioned parent and `p` for an inheritance parent"
    correct: false
explain: "pg_partition_tree and pg_partition_root see declarative partitions only, so an inheritance parent gets no rows and a null root. pg_inherits is the wrong test, because declarative partitioning records its links there too - a partition is an inheritance child with extra rules. The relkind answer has the letters backwards. A partitioned parent is `p` and an ordinary table, child or parent, is `r`."
```

```mistakes
- mistake: Treating a primary key on the parent as a key for the hierarchy
  fix: Use declarative partitioning, where a primary key that includes the partition key is enforced across every partition. In an inheritance hierarchy the key constrains one table, and a child accepts a duplicate without complaint.
- mistake: Pointing a foreign key at an inheritance parent
  fix: Point it at a table whose rows the constraint can actually see, or partition declaratively instead. A reference to a parent is a reference to the parent's own rows, so a row that lives in a child is invisible to it.
- mistake: Running TRUNCATE on a parent when you meant ONLY the parent
  fix: Write TRUNCATE ONLY p. The plain form empties every descendant, prints the same tag as the restricted form, and cannot be undone once the transaction commits.
- mistake: Creating an index on the parent and expecting the children to be indexed
  fix: Create one index per child, or use a partitioned table where CREATE INDEX on the parent builds a matching index on every partition and on every partition added later.
- mistake: Inserting into the parent of a range-partitioned inheritance hierarchy
  fix: Insert into the right child, or put a trigger on the parent that routes the row. A row inserted into the parent stays there, outside every child's check constraint, where constraint exclusion cannot reason about it.
- mistake: Expecting a parent query to see a child's own columns
  fix: Query the child by name. The expansion reads the descendants' rows through the parent's columns only, so a column declared on one child is not selectable from the parent.
- mistake: Trying to drop an inherited column on the child
  fix: Drop it on the parent, which removes it from both. The child is refused outright, because the shape of its inherited columns belongs to the parent.
- mistake: Setting constraint_exclusion to on across the board
  fix: Leave it at partition, which is the default. The on setting tests check constraints for every table in every query and costs planning time on the overwhelming majority, where no constraint will ever exclude anything.
- mistake: Reading pg_inherits as proof that a hierarchy is not partitioned
  fix: Read pg_partition_tree instead. Declarative partitions appear in pg_inherits as well, since a partition is an inheritance child with routing and extra guarantees bolted on.
- mistake: Choosing inheritance for a new design because it looks simpler
  fix: Use declarative partitioning unless you need something it genuinely cannot do, such as children with different columns. The simpler-looking feature hands you routing, per-child indexing and the absence of keys as homework.
```

## Practice

```task
id: xi-build
title: "Build a hierarchy and read it"
goal: |
  Work in `/home/learner/lab/databases/inh`. Create a parent `xi_p` with an integer `id` and a text
  `name`, and two children `xi_a` and `xi_b`, each adding a text column `region` of its own.

  Put one row in `xi_p` with id 1, two rows in `xi_a` with ids 2 and 3, and three rows in `xi_b` with
  ids 4, 5 and 6.

  Drop all three tables when you are done.

  Write four files:

  1. `counts.txt`: one line, pipe separated, the count through `xi_p`, the count through `ONLY xi_p`,
     the count in `xi_a`, and the count in `xi_b`.
  2. `labels.txt`: one line, the table each row is stored in, in id order, comma separated.
  3. `links.txt`: one line, the number of rows `pg_inherits` holds for this parent.
  4. `local.txt`: one line, the names of the columns of `xi_a` that `xi_a` declared itself, comma
     separated in column order.
folder: /home/learner/lab/databases/inh
setup: |
  mkdir -p /home/learner/lab/databases/inh
  rm -f /home/learner/lab/databases/inh/*.txt
  psql -q -c "DROP TABLE IF EXISTS xi_a" -c "DROP TABLE IF EXISTS xi_b" -c "DROP TABLE IF EXISTS xi_p" 2>/dev/null
hints:
  - "Four scalar subqueries in one select, with -F pipe, put the four counts on one line."
  - "tableoid::regclass prints the table a row is stored in, and string_agg with an order by puts the labels on one line."
  - "A locally declared column is the one with attislocal true, and the inherited ones are false."
checks:
  - name: The parent reads the whole tree and ONLY reads itself
    run: cd /home/learner/lab/databases/inh && test -s counts.txt && cat counts.txt
    expect: "6|1|2|3"
  - name: Every row says which table it is stored in
    run: cd /home/learner/lab/databases/inh && test -s labels.txt && cat labels.txt
    expect: "xi_p,xi_a,xi_a,xi_b,xi_b,xi_b"
  - name: The catalog records one link per child
    run: cd /home/learner/lab/databases/inh && test -s links.txt && cat links.txt
    expect: "2"
  - name: Only the added column is local to the child
    run: cd /home/learner/lab/databases/inh && test -s local.txt && cat local.txt
    expect: "region"
solution: |
  cd /home/learner/lab/databases/inh
  psql -q -c "CREATE TABLE xi_p (id int, name text)"
  psql -q -c "CREATE TABLE xi_a (region text) INHERITS (xi_p)"
  psql -q -c "CREATE TABLE xi_b (region text) INHERITS (xi_p)"
  psql -q -c "INSERT INTO xi_p VALUES (1, 'top')"
  psql -q -c "INSERT INTO xi_a VALUES (2, 'two', 'north'), (3, 'three', 'north')"
  psql -q -c "INSERT INTO xi_b VALUES (4, 'four', 'south'), (5, 'five', 'south'), (6, 'six', 'south')"
  psql -q -tA -F '|' -c "select (select count(*) from xi_p), (select count(*) from ONLY xi_p), (select count(*) from xi_a), (select count(*) from xi_b)" > counts.txt
  psql -q -tAc "select string_agg(tableoid::regclass::text, ',' order by id) from xi_p" > labels.txt
  psql -q -tAc "select count(*) from pg_inherits where inhparent = 'xi_p'::regclass" > links.txt
  psql -q -tAc "select string_agg(attname, ',' order by attnum) from pg_attribute where attrelid = 'xi_a'::regclass and attnum > 0 and not attisdropped and attislocal" > local.txt
  psql -q -c "DROP TABLE xi_a" -c "DROP TABLE xi_b" -c "DROP TABLE xi_p"
  cat counts.txt labels.txt links.txt local.txt
```

```task
id: xi-holes
title: "Walk into both holes"
goal: |
  Work in `/home/learner/lab/databases/inh`. Create a parent `xi_k` with `id` as an integer primary
  key and a text `name`, and one child `xi_kc` that adds nothing.

  Put id 1 in the parent. Then put id 1 and id 2 in the child, which the parent's key will not stop.
  Create an index on the parent's `name`. Finally create a table `xi_ref` with an integer `pid`
  referencing the parent's `id`, and try to insert a reference to id 2 - the one that lives only in the
  child.

  Drop all three tables when you are done.

  Write four files:

  1. `dup.txt`: one line, the number of rows with id 1 that a query through `xi_k` returns.
  2. `keys.txt`: one line, the number of primary key constraints on `xi_kc`.
  3. `idx.txt`: one line, pipe separated, the number of indexes on `xi_k` and on `xi_kc` after the
     index was created.
  4. `fk.txt`: one line, pipe separated, the number of rows with id 2 that a query through `xi_k`
     returns, and the number of rows in `xi_ref`.
folder: /home/learner/lab/databases/inh
setup: |
  mkdir -p /home/learner/lab/databases/inh
  rm -f /home/learner/lab/databases/inh/*.txt
  psql -q -c "DROP TABLE IF EXISTS xi_ref" -c "DROP TABLE IF EXISTS xi_kc" -c "DROP TABLE IF EXISTS xi_k" 2>/dev/null
hints:
  - "A child that adds nothing is written with an empty pair of parentheses before INHERITS."
  - "contype of p in pg_constraint is a primary key, and conrelid is the table it is on."
  - "The failing insert writes to stderr and changes nothing, so count the referencing table afterwards rather than trying to capture the error."
checks:
  - name: The key on the parent did not stop the duplicate
    run: cd /home/learner/lab/databases/inh && test -s dup.txt && cat dup.txt
    expect: "2"
  - name: The child has no primary key of its own
    run: cd /home/learner/lab/databases/inh && test -s keys.txt && cat keys.txt
    expect: "0"
  - name: The index on the parent is not an index on the child
    run: cd /home/learner/lab/databases/inh && test -s idx.txt && cat idx.txt
    expect: "2|0"
  - name: The reference was refused for a row the parent query returns
    run: cd /home/learner/lab/databases/inh && test -s fk.txt && cat fk.txt
    expect: "1|0"
solution: |
  cd /home/learner/lab/databases/inh
  psql -q -c "CREATE TABLE xi_k (id int PRIMARY KEY, name text)"
  psql -q -c "CREATE TABLE xi_kc () INHERITS (xi_k)"
  psql -q -c "INSERT INTO xi_k VALUES (1, 'in the parent')"
  psql -q -c "INSERT INTO xi_kc VALUES (1, 'same id'), (2, 'child only')"
  psql -q -tAc "select count(*) from xi_k where id = 1" > dup.txt
  psql -q -tAc "select count(*) from pg_constraint where conrelid = 'xi_kc'::regclass and contype = 'p'" > keys.txt
  psql -q -c "CREATE INDEX xi_k_name_idx ON xi_k (name)"
  psql -q -tA -F '|' -c "select (select count(*) from pg_index where indrelid = 'xi_k'::regclass), (select count(*) from pg_index where indrelid = 'xi_kc'::regclass)" > idx.txt
  psql -q -c "CREATE TABLE xi_ref (pid int REFERENCES xi_k (id))"
  psql -c "INSERT INTO xi_ref VALUES (2)"
  psql -q -tA -F '|' -c "select (select count(*) from xi_k where id = 2), (select count(*) from xi_ref)" > fk.txt
  psql -q -c "DROP TABLE xi_ref" -c "DROP TABLE xi_kc" -c "DROP TABLE xi_k"
  cat dup.txt keys.txt idx.txt fk.txt
```

```task
id: xi-exclude
title: "Exclude a child and leave a stray row"
goal: |
  Work in `/home/learner/lab/databases/inh`. Build the pre-10 partitioning pattern. Create a parent
  `xi_e` with an integer `id` and a date `ts`, and two children `xi_e_2024` and `xi_e_2025`, each
  carrying a check constraint that pins `ts` to its own calendar year.

  Put two rows in the 2024 child and one in the 2025 child. Count the sequential scans the planner
  chooses for a count over a date in 2025, and again for a date in 2023 that no child can hold.

  Then insert a row dated in 2025 into the parent itself, and see where it landed.

  Drop all three tables when you are done.

  Write four files:

  1. `plan.txt`: one line, the number of sequential scans in the plan for the 2025 date.
  2. `plan0.txt`: one line, the number of sequential scans in the plan for the 2023 date.
  3. `stray.txt`: one line, pipe separated, the count through `xi_e` and the count through
     `ONLY xi_e`, after the insert into the parent.
  4. `tree.txt`: one line, the number of rows `pg_partition_tree` reports for `xi_e`.
folder: /home/learner/lab/databases/inh
setup: |
  mkdir -p /home/learner/lab/databases/inh
  rm -f /home/learner/lab/databases/inh/*.txt
  psql -q -c "DROP TABLE IF EXISTS xi_e_2024" -c "DROP TABLE IF EXISTS xi_e_2025" -c "DROP TABLE IF EXISTS xi_e" 2>/dev/null
hints:
  - "explain with costs off keeps the plan short, and grep -c counts the scan lines for you."
  - "The parent is scanned every time, because it has no check constraint and could hold anything."
  - "pg_partition_tree is a set returning function, so select count(*) from it rather than selecting it."
checks:
  - name: One child is excluded and the parent still scanned
    run: cd /home/learner/lab/databases/inh && test -s plan.txt && cat plan.txt
    expect: "2"
  - name: Both children are excluded for a year neither holds
    run: cd /home/learner/lab/databases/inh && test -s plan0.txt && cat plan0.txt
    expect: "1"
  - name: The row inserted into the parent stayed in the parent
    run: cd /home/learner/lab/databases/inh && test -s stray.txt && cat stray.txt
    expect: "4|1"
  - name: The server does not call this a partitioned table
    run: cd /home/learner/lab/databases/inh && test -s tree.txt && cat tree.txt
    expect: "0"
solution: |
  cd /home/learner/lab/databases/inh
  psql -q -c "CREATE TABLE xi_e (id int, ts date)"
  psql -q -c "CREATE TABLE xi_e_2024 (CHECK (ts >= '2024-01-01' AND ts < '2025-01-01')) INHERITS (xi_e)"
  psql -q -c "CREATE TABLE xi_e_2025 (CHECK (ts >= '2025-01-01' AND ts < '2026-01-01')) INHERITS (xi_e)"
  psql -q -c "INSERT INTO xi_e_2024 VALUES (1, '2024-03-01'), (2, '2024-09-01')"
  psql -q -c "INSERT INTO xi_e_2025 VALUES (3, '2025-04-01')"
  psql -q -c "explain (costs off) select count(*) from xi_e where ts = '2025-04-01'" | grep -c "Seq Scan" > plan.txt
  psql -q -c "explain (costs off) select count(*) from xi_e where ts = '2023-04-01'" | grep -c "Seq Scan" > plan0.txt
  psql -q -c "INSERT INTO xi_e VALUES (9, '2025-06-01')"
  psql -q -tA -F '|' -c "select (select count(*) from xi_e), (select count(*) from ONLY xi_e)" > stray.txt
  psql -q -tAc "select count(*) from pg_partition_tree('xi_e')" > tree.txt
  psql -q -c "DROP TABLE xi_e_2024" -c "DROP TABLE xi_e_2025" -c "DROP TABLE xi_e"
  cat plan.txt plan0.txt stray.txt tree.txt
```
