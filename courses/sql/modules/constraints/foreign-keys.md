---
id: foreign-keys
title: "Foreign keys"
summary: "A constraint that reads another table. The two errors it raises and the SQLSTATE they share, the index on the parent it depends on and the index on the child it never creates, what NOT VALID buys on a table full of rows, and the five locks the plain statement takes on two tables at once."
minutes: 36
objectives:
  - Declare a reference and read it from both the child and the parent side
  - Read both foreign key errors, the one on insert and the one on delete, and their shared SQLSTATE
  - Explain why a null in the referencing column refers to nothing and is accepted
  - Find the parent index the constraint depends on and the child index it does not create
  - Add a reference to tables that already hold rows, and name the locks each step takes
  - Compare MATCH SIMPLE with MATCH FULL, and say when a self reference needs one statement
sources:
  - title: "PostgreSQL foreign keys"
    url: https://www.postgresql.org/docs/18/ddl-constraints.html
  - title: "PostgreSQL CREATE TABLE"
    url: https://www.postgresql.org/docs/18/sql-createtable.html
  - title: "PostgreSQL ALTER TABLE"
    url: https://www.postgresql.org/docs/18/sql-altertable.html
resources:
  - title: "PostgreSQL pg_constraint"
    url: https://www.postgresql.org/docs/18/catalog-pg-constraint.html
    kind: reference
  - title: "PostgreSQL TRUNCATE"
    url: https://www.postgresql.org/docs/18/sql-truncate.html
    kind: reference
  - title: "SQLite foreign key support"
    url: https://www.sqlite.org/foreignkeys.html
    kind: reference
---

Every constraint so far has looked at the row in front of it, or at the rows of its own table. A
foreign key looks at a different table, which makes it the first constraint that is not a property of
one table at all but an agreement between two. That agreement is enforced in both directions: the
child may not point at a parent that is not there, and the parent may not leave while a child is
pointing at it.

It is also the only constraint in this module implemented with triggers, which is why its errors read
differently, why it has a lock story on two tables rather than one, and why it is the one most
often left out of a schema on performance grounds. This lesson measures what it actually costs.

## A reference, and the two tables that know about it

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS fk_child CASCADE"
$ psql -q -c "DROP TABLE IF EXISTS fk_parent CASCADE"
$ psql -c "CREATE TABLE fk_parent (id int PRIMARY KEY, label text)"
CREATE TABLE
$ psql -c "CREATE TABLE fk_child (id int PRIMARY KEY, parent int REFERENCES fk_parent (id))"
CREATE TABLE
```

The child knows what it references:

```console runnable
$ psql -c "\d fk_child"
              Table "public.fk_child"
 Column |  Type   | Collation | Nullable | Default
--------+---------+-----------+----------+---------
 id     | integer |           | not null |
 parent | integer |           |          |
Indexes:
    "fk_child_pkey" PRIMARY KEY, btree (id)
Foreign-key constraints:
    "fk_child_parent_fkey" FOREIGN KEY (parent) REFERENCES fk_parent(id)

```

And the parent knows who references it, under a heading of its own:

```console runnable
$ psql -c "\d fk_parent"
             Table "public.fk_parent"
 Column |  Type   | Collation | Nullable | Default
--------+---------+-----------+----------+---------
 id     | integer |           | not null |
 label  | text    |           |          |
Indexes:
    "fk_parent_pkey" PRIMARY KEY, btree (id)
Referenced by:
    TABLE "fk_child" CONSTRAINT "fk_child_parent_fkey" FOREIGN KEY (parent) REFERENCES fk_parent(id)

```

`Referenced by` is the single most useful line in `\d` when you are about to change a table, and it is
the only place the dependency shows up without a catalog query. The constraint itself lives on the
child: one row, in the child's table, naming the parent.

## The two refusals

A child that points nowhere is refused:

```console runnable
$ psql -q -c "INSERT INTO fk_parent VALUES (1,'p')"
$ psql -q -c "INSERT INTO fk_child VALUES (1,1)"
$ psql -c "INSERT INTO fk_child VALUES (2,9)"
ERROR:  insert or update on table "fk_child" violates foreign key constraint "fk_child_parent_fkey"
DETAIL:  Key (parent)=(9) is not present in table "fk_parent".
```

`insert or update` because the same check runs for both, and a detail line that names the value and
the table it is missing from. The verbose form says where the refusal came from:

```console runnable
$ psql -v VERBOSITY=verbose -c "INSERT INTO fk_child VALUES (2,9)" 2>&1 | head -8
ERROR:  23503: insert or update on table "fk_child" violates foreign key constraint "fk_child_parent_fkey"
DETAIL:  Key (parent)=(9) is not present in table "fk_parent".
SCHEMA NAME:  public
TABLE NAME:  fk_child
CONSTRAINT NAME:  fk_child_parent_fkey
LOCATION:  ri_ReportViolation, ri_triggers.c:2772
```

`ri_triggers.c` is the referential integrity trigger code, which is the honest answer about what a
foreign key is made of. And the other direction gets the same SQLSTATE from the same file, a few
lines further down:

```console runnable
$ psql -c "DELETE FROM fk_parent WHERE id = 1"
ERROR:  update or delete on table "fk_parent" violates foreign key constraint "fk_child_parent_fkey" on table "fk_child"
DETAIL:  Key (id)=(1) is still referenced from table "fk_child".
$ psql -v VERBOSITY=verbose -c "DELETE FROM fk_parent WHERE id = 1" 2>&1 | head -8
ERROR:  23503: update or delete on table "fk_parent" violates foreign key constraint "fk_child_parent_fkey" on table "fk_child"
DETAIL:  Key (id)=(1) is still referenced from table "fk_child".
SCHEMA NAME:  public
TABLE NAME:  fk_child
CONSTRAINT NAME:  fk_child_parent_fkey
LOCATION:  ri_ReportViolation, ri_triggers.c:2799
```

Both are 23503, so an application matching on the SQLSTATE alone cannot tell *you referenced
something that does not exist* from *something still references this*. The two messages differ in
their first three words and in which table the detail line blames, and `TABLE NAME` is the child in
both cases, because the constraint belongs to the child. If your error handling needs to tell a
person which of the two happened, match the constraint name and the first word of the message, not
the code.

## The null that references nothing

```console runnable
$ psql -c "INSERT INTO fk_child VALUES (3,null)"
INSERT 0 1
$ psql -tA -c "select count(*) from fk_child"
2
```

A null in the referencing column means this row references nothing, which is a legitimate thing for a
row to say, so the check is skipped entirely. That is the same three valued logic as everywhere else,
and the same consequence: if every child must have a parent, the column needs `NOT NULL` beside the
reference. A reference on its own says *if there is a value, it points at a real row*.

## What the catalog wrote down

```console runnable
$ psql -tA -F '|' -c "select conname, contype, conrelid::regclass, confrelid::regclass, conkey, confkey from pg_constraint where conname='fk_child_parent_fkey'"
fk_child_parent_fkey|f|fk_child|fk_parent|{2}|{1}
```

`contype` `f`, and this is the first constraint in the module with a `confrelid`, which is the table
being referenced. `conkey` is the columns on this side and `confkey` the columns on that side, both as
attribute numbers, so `{2}` to `{1}` reads as column 2 of the child points at column 1 of the parent.
The rest of the row holds the behaviour:

```console runnable
$ psql -tA -F '|' -c "select confupdtype, confdeltype, confmatchtype, conindid::regclass, pg_get_constraintdef(oid) from pg_constraint where conname='fk_child_parent_fkey'"
a|a|s|fk_parent_pkey|FOREIGN KEY (parent) REFERENCES fk_parent(id)
```

`confupdtype` and `confdeltype` are both `a`, for no action, which is the default and the subject of
the next lesson. `confmatchtype` is `s` for simple, which a later section takes apart. `conindid` is
the surprise: a foreign key has an index, and it is the parent's unique index, not an index of its
own. [[the-catalogs]] has the letters for every one of those columns.

The enforcement is four triggers, two on each table:

```console runnable
$ psql -tA -F '|' -c "select tgrelid::regclass, count(*) from pg_trigger where tgconstraint = (select oid from pg_constraint where conname='fk_child_parent_fkey') group by 1 order by 1"
fk_parent|2
fk_child|2
```

They are internal triggers with generated names, invisible to `\d` and not droppable on their own,
and they are why this constraint costs a little on every write to either table. [[triggers]] is where
the visible kind lives.

The standard views know a foreign key as a third constraint type, and keep its behaviour in a view of
its own:

```console runnable
$ psql -tA -F '|' -c "select constraint_name, constraint_type from information_schema.table_constraints where table_name='fk_child' order by constraint_name"
fk_child_id_not_null|CHECK
fk_child_parent_fkey|FOREIGN KEY
fk_child_pkey|PRIMARY KEY
$ psql -tA -F '|' -c "select constraint_name, unique_constraint_name, match_option, update_rule, delete_rule from information_schema.referential_constraints where constraint_name='fk_child_parent_fkey'"
fk_child_parent_fkey|fk_parent_pkey|NONE|NO ACTION|NO ACTION
```

`unique_constraint_name` is the constraint on the parent this one leans on, and `match_option` reads
`NONE` where PostgreSQL stores `s`, because the standard calls simple matching no match option at
all.

## What the target has to be

The parent column cannot be any old column. It has to be provably unique, or the reference would not
identify a row:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS fk_bad CASCADE"
$ psql -q -c "DROP TABLE IF EXISTS fk_nouniq CASCADE"
$ psql -q -c "CREATE TABLE fk_nouniq (a int)"
$ psql -c "CREATE TABLE fk_bad (b int REFERENCES fk_nouniq (a))"
ERROR:  there is no unique constraint matching given keys for referenced table "fk_nouniq"
```

A primary key is the usual target, and a unique constraint works just as well:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS fk_ok CASCADE"
$ psql -q -c "DROP TABLE IF EXISTS fk_uniq CASCADE"
$ psql -c "CREATE TABLE fk_uniq (a int UNIQUE, b text)"
CREATE TABLE
$ psql -c "CREATE TABLE fk_ok (c int REFERENCES fk_uniq (a))"
CREATE TABLE
$ psql -tA -F '|' -c "select conname, confrelid::regclass, conindid::regclass, pg_get_constraintdef(oid) from pg_constraint where conrelid='fk_ok'::regclass and contype='f'"
fk_ok_c_fkey|fk_uniq|fk_uniq_a_key|FOREIGN KEY (c) REFERENCES fk_uniq(a)
```

Note what `conindid` became: the unique constraint's index this time. A unique index that is not
backed by a constraint cannot be the target, which is the practical difference the previous lesson
was building towards. Leave the column list off altogether and the primary key is assumed:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS fk_nocol CASCADE"
$ psql -c "CREATE TABLE fk_nocol (d int REFERENCES fk_parent)"
CREATE TABLE
$ psql -tA -F '|' -c "select conname, pg_get_constraintdef(oid) from pg_constraint where conrelid='fk_nocol'::regclass and contype='f'"
fk_nocol_d_fkey|FOREIGN KEY (d) REFERENCES fk_parent(id)
```

The stored definition spells out the column you did not write, which is worth knowing when you are
diffing a schema against a migration that used the short form.

## The index it needs, and the index it does not get

The constraint depends on an index on the parent. On the child it creates nothing:

```console runnable
$ psql -tA -c "select indexrelid::regclass from pg_index where indrelid='fk_child'::regclass order by 1"
fk_child_pkey
```

One index, and it is the child's own primary key. Nothing indexes `parent`, which is the column the
constraint reads on every parent delete and every parent key update. With no index there, each of
those statements scans the whole child table to decide whether a row still references the key, and on
a child of any size that turns a one row delete into a sequential scan. Nothing warns you: it is
correct and slow.

```console runnable
$ psql -c "CREATE INDEX fk_child_parent_idx ON fk_child (parent)"
CREATE INDEX
$ psql -tA -c "select indexrelid::regclass from pg_index where indrelid='fk_child'::regclass order by 1"
fk_child_pkey
fk_child_parent_idx
```

That index is also the one your joins want, since joining a child to its parent is the most common
query in any schema with references, so it is rarely a cost you pay only for the constraint.
[[indexes]] has when a column deserves one and MySQL, later in this lesson, does not make you decide.

The asymmetry is worth stating plainly, because it is the single most common foreign key mistake:
PostgreSQL requires an index on the parent and creates one for you only because the parent needed a
primary key or unique constraint anyway. It never creates the child one. Write it yourself.

## Adding one to tables that already have rows

Two tables of a thousand rows each, and a reference added after the fact:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS fk_big_child CASCADE"
$ psql -q -c "DROP TABLE IF EXISTS fk_big CASCADE"
$ psql -q -c "CREATE TABLE fk_big (id int PRIMARY KEY)"
$ psql -q -c "INSERT INTO fk_big SELECT g FROM generate_series(1,1000) g"
$ psql -q -c "CREATE TABLE fk_big_child (id int PRIMARY KEY, parent int)"
$ psql -q -c "INSERT INTO fk_big_child SELECT g, g FROM generate_series(1,1000) g"
$ printf "BEGIN;\nALTER TABLE fk_big_child ADD CONSTRAINT fk_bc FOREIGN KEY (parent) REFERENCES fk_big (id);\nselect relation::regclass, mode, granted from pg_locks where relation in ('fk_big'::regclass,'fk_big_child'::regclass) and locktype='relation' order by 1, 2;\nROLLBACK;\n" | psql -q
   relation   |         mode          | granted
--------------+-----------------------+---------
 fk_big       | AccessShareLock       | t
 fk_big       | RowShareLock          | t
 fk_big       | ShareRowExclusiveLock | t
 fk_big_child | AccessShareLock       | t
 fk_big_child | ShareRowExclusiveLock | t
(5 rows)

```

Five locks on two tables, which is the first thing in this module to take a lock on a table the
statement does not mention. `ShareRowExclusiveLock` on both blocks writes, so adding a reference
stops traffic on the parent as well as the child, and it holds while every existing child row is
checked against the parent. On big tables that is a long outage of the wrong kind: not an exclusive
lock that blocks everything, but a write lock that blocks exactly the inserts and updates your
application is made of. [[locking]] has the conflict table.

`NOT VALID` is the way out. It promises for the future without checking the past:

```console runnable
$ printf "BEGIN;\nALTER TABLE fk_big_child ADD CONSTRAINT fk_bc FOREIGN KEY (parent) REFERENCES fk_big (id) NOT VALID;\nselect relation::regclass, mode, granted from pg_locks where relation in ('fk_big'::regclass,'fk_big_child'::regclass) and locktype='relation' order by 1, 2;\nROLLBACK;\n" | psql -q
   relation   |         mode          | granted
--------------+-----------------------+---------
 fk_big       | AccessShareLock       | t
 fk_big       | ShareRowExclusiveLock | t
 fk_big_child | AccessShareLock       | t
 fk_big_child | ShareRowExclusiveLock | t
(4 rows)

```

The same lock modes, minus the `RowShareLock` the scan of the parent needed, and now taken for the
instant it takes to write a catalog row rather than for the length of a full check. The constraint is
live from that moment:

```console runnable
$ psql -q -c "ALTER TABLE fk_big_child ADD CONSTRAINT fk_bc FOREIGN KEY (parent) REFERENCES fk_big (id) NOT VALID"
$ psql -tA -F '|' -c "select conname, convalidated from pg_constraint where conrelid='fk_big_child'::regclass and contype='f'"
fk_bc|f
$ psql -c "INSERT INTO fk_big_child VALUES (2000, 5000)"
ERROR:  insert or update on table "fk_big_child" violates foreign key constraint "fk_bc"
DETAIL:  Key (parent)=(5000) is not present in table "fk_big".
```

`convalidated` is false and the new bad row is refused anyway, which is the same split the check and
not-null lessons measured: not valid describes the rows that were already there, never the rows
arriving now. Then the check of the past, at a weaker lock:

```console runnable
$ printf "BEGIN;\nALTER TABLE fk_big_child VALIDATE CONSTRAINT fk_bc;\nselect relation::regclass, mode, granted from pg_locks where relation in ('fk_big'::regclass,'fk_big_child'::regclass) and locktype='relation' order by 1, 2;\nROLLBACK;\n" | psql -q
   relation   |           mode           | granted
--------------+--------------------------+---------
 fk_big       | AccessShareLock          | t
 fk_big       | RowShareLock             | t
 fk_big_child | AccessShareLock          | t
 fk_big_child | ShareUpdateExclusiveLock | t
(4 rows)

```

`ShareUpdateExclusiveLock` on the child, which lets reads and writes through, and `RowShareLock` on
the parent, which does the same. So the slow half runs without an outage:

```console runnable
$ psql -c "ALTER TABLE fk_big_child VALIDATE CONSTRAINT fk_bc"
ALTER TABLE
$ psql -tA -F '|' -c "select conname, convalidated from pg_constraint where conrelid='fk_big_child'::regclass and contype='f'"
fk_bc|t
```

Two statements instead of one, the second of which you can run at three in the morning.
[[changing-a-live-schema]] makes this the standard shape for every constraint that has a
`NOT VALID` form.

## What the pair cannot do any more

Once two tables are tied together, two statements that used to work stop working. `TRUNCATE` is the
first:

```console runnable
$ psql -c "TRUNCATE fk_big"
ERROR:  cannot truncate a table referenced in a foreign key constraint
DETAIL:  Table "fk_big_child" references "fk_big".
HINT:  Truncate table "fk_big_child" at the same time, or use TRUNCATE ... CASCADE.
```

`TRUNCATE` does not fire row triggers, so it cannot check anything, so it refuses outright rather
than leave the child pointing at nothing. The hint offers the two ways out, and the second one empties
the child as well, which is worth reading twice before you run it on anything you care about.
[[loading-and-unloading-data]] has the rest of what `TRUNCATE` does differently from `DELETE`.

The constraint shows on the child with the name you gave it:

```console runnable
$ psql -c "\d fk_big_child"
            Table "public.fk_big_child"
 Column |  Type   | Collation | Nullable | Default
--------+---------+-----------+----------+---------
 id     | integer |           | not null |
 parent | integer |           |          |
Indexes:
    "fk_big_child_pkey" PRIMARY KEY, btree (id)
Foreign-key constraints:
    "fk_bc" FOREIGN KEY (parent) REFERENCES fk_big(id)

```

And `DROP TABLE` on a parent is the second. It reports every dependency it found, one detail line
each:

```console runnable
$ psql -c "DROP TABLE fk_parent"
ERROR:  cannot drop table fk_parent because other objects depend on it
DETAIL:  constraint fk_child_parent_fkey on table fk_child depends on table fk_parent
constraint fk_nocol_d_fkey on table fk_nocol depends on table fk_parent
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
```

Both references written earlier in this lesson are named, and `CASCADE` here drops the constraints
rather than the tables that hold them, which is the gentler of the two cascades you meet today.
That listing is also the fastest inventory of who depends on a table: try to drop it in a transaction
you roll back, and read the detail lines.

## The two kinds of matching

With a composite reference, a row that is half null is the interesting case. The default is
`MATCH SIMPLE`, which skips the check if any referencing column is null:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS fk_m_simple CASCADE"
$ psql -q -c "DROP TABLE IF EXISTS fk_m_full CASCADE"
$ psql -q -c "DROP TABLE IF EXISTS fk_m_parent CASCADE"
$ psql -q -c "CREATE TABLE fk_m_parent (a int, b int, PRIMARY KEY (a, b))"
$ psql -q -c "INSERT INTO fk_m_parent VALUES (1, 1)"
$ psql -q -c "CREATE TABLE fk_m_simple (x int, y int, FOREIGN KEY (x, y) REFERENCES fk_m_parent (a, b))"
$ psql -q -c "CREATE TABLE fk_m_full (x int, y int, FOREIGN KEY (x, y) REFERENCES fk_m_parent (a, b) MATCH FULL)"
$ psql -c "INSERT INTO fk_m_simple VALUES (1, null)"
INSERT 0 1
$ psql -c "INSERT INTO fk_m_simple VALUES (1, 2)"
ERROR:  insert or update on table "fk_m_simple" violates foreign key constraint "fk_m_simple_x_y_fkey"
DETAIL:  Key (x, y)=(1, 2) is not present in table "fk_m_parent".
```

The pair `1, null` is accepted although no parent row has `a = 1` and `b = null`, because one null in
the pair turns the whole check off. The pair `1, 2` is fully populated, so it is checked, and refused.
That combination is how half referenced rows get into a schema: a one is good enough to look like a
real reference in a report, and nothing ever checks it.

`MATCH FULL` says all or nothing:

```console runnable
$ psql -c "INSERT INTO fk_m_full VALUES (1, null)"
ERROR:  insert or update on table "fk_m_full" violates foreign key constraint "fk_m_full_x_y_fkey"
DETAIL:  MATCH FULL does not allow mixing of null and nonnull key values.
$ psql -c "INSERT INTO fk_m_full VALUES (null, null)"
INSERT 0 1
```

A detail line with no key in it, because the problem is the shape of the key rather than its value.
All null is still accepted, since that is a row that references nothing, and the only way to forbid
it is `NOT NULL` on the columns. The catalog spells out which is which:

```console runnable
$ psql -tA -F '|' -c "select conrelid::regclass, confmatchtype, pg_get_constraintdef(oid) from pg_constraint where confrelid='fk_m_parent'::regclass order by 1"
fk_m_simple|s|FOREIGN KEY (x, y) REFERENCES fk_m_parent(a, b)
fk_m_full|f|FOREIGN KEY (x, y) REFERENCES fk_m_parent(a, b) MATCH FULL
```

The standard also defines `MATCH PARTIAL`, which no release implements. For a composite reference
where every column is nullable, `MATCH FULL` is almost always what you meant; for a single column
reference the two are identical, which is why most schemas never mention it.

## A table that references itself

The parent and the child can be the same table, which is how trees are stored:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS fk_tree CASCADE"
$ psql -c "CREATE TABLE fk_tree (id int PRIMARY KEY, parent int REFERENCES fk_tree (id), label text)"
CREATE TABLE
$ psql -c "INSERT INTO fk_tree VALUES (1, null, 'root')"
INSERT 0 1
$ psql -c "INSERT INTO fk_tree VALUES (2, 1, 'child')"
INSERT 0 1
```

The root has a null parent, because the top of a tree references nothing, which is the one job that
null does well here. A row that points at a parent not yet inserted is refused:

```console runnable
$ psql -c "INSERT INTO fk_tree VALUES (3, 4, 'early')"
ERROR:  insert or update on table "fk_tree" violates foreign key constraint "fk_tree_parent_fkey"
DETAIL:  Key (parent)=(4) is not present in table "fk_tree".
```

But the same two rows in one statement are accepted:

```console runnable
$ psql -c "INSERT INTO fk_tree VALUES (3, 4, 'early'), (4, null, 'late')"
INSERT 0 2
$ psql -tA -F '|' -c "select id, parent, label from fk_tree order by id"
1||root
2|1|child
3|4|early
4||late
```

A multi-row insert inserts every row and then runs the checks, so by the time row 3 is checked row 4
exists. Split that into two statements and the first one fails, which is the whole difference between
loading a tree with one statement and loading it with a loop. The next lesson but one has
`DEFERRABLE`, which buys the same freedom across a whole transaction. `\d` shows both headings on the
one table:

```console runnable
$ psql -c "\d fk_tree"
              Table "public.fk_tree"
 Column |  Type   | Collation | Nullable | Default
--------+---------+-----------+----------+---------
 id     | integer |           | not null |
 parent | integer |           |          |
 label  | text    |           |          |
Indexes:
    "fk_tree_pkey" PRIMARY KEY, btree (id)
Foreign-key constraints:
    "fk_tree_parent_fkey" FOREIGN KEY (parent) REFERENCES fk_tree(id)
Referenced by:
    TABLE "fk_tree" CONSTRAINT "fk_tree_parent_fkey" FOREIGN KEY (parent) REFERENCES fk_tree(id)

```

Walking that structure takes a recursive query, which [[subqueries-ctes-and-sets]] covers. The
constraint only promises that every parent exists; it does not promise the result is a tree rather
than a ring, and nothing in standard SQL does.

## The same job in SQLite

SQLite parses foreign keys and, by default, ignores them:

```console runnable
$ rm -f ~/lab/fk.db
$ sqlite3 ~/lab/fk.db "pragma foreign_keys;"
0
$ sqlite3 ~/lab/fk.db "create table p (id integer primary key); create table c (id integer primary key, parent int references p (id)); insert into c values (1, 9); select id, parent from c;"
1|9
```

Zero means off, and a child pointing at a parent that does not exist goes straight in. The setting is
per connection, not per database, so it has to be turned on every time something connects:

```console runnable
$ sqlite3 ~/lab/fk.db "pragma foreign_keys = on; insert into c values (2, 9);"
Error: stepping, FOREIGN KEY constraint failed (19)
```

Which leaves the question of what to do about the row that is already in there. There is a pragma for
finding them:

```console runnable
$ sqlite3 ~/lab/fk.db "pragma foreign_keys = on; pragma foreign_key_check;"
c|1|p|0
```

The table, the rowid of the bad row, the table it should have pointed at, and which foreign key of
that table failed. Run it after turning enforcement on for the first time, on any database that has
been running without it. With enforcement on, both directions behave:

```console runnable
$ sqlite3 ~/lab/fk.db "pragma foreign_keys = on; delete from c; insert into p values (1); insert into c values (2, 1); select id, parent from c;"
2|1
$ sqlite3 ~/lab/fk.db "pragma foreign_keys = on; delete from p where id = 1;"
Error: stepping, FOREIGN KEY constraint failed (19)
```

One message for both refusals, with no detail line, no key and no constraint name. The declaration is
readable from a pragma rather than a catalog, and the child index situation is the same as
PostgreSQL's:

```console runnable
$ sqlite3 ~/lab/fk.db "pragma foreign_key_list(c);"
0|0|p|parent|id|NO ACTION|NO ACTION|NONE
$ sqlite3 ~/lab/fk.db "pragma index_list(c);"
```

An empty index list, so the parent delete just scanned the child. Writing the index yourself matters
more here than anywhere, because SQLite's query planner has fewer ways to recover.

## The same job in MySQL

MySQL enforces references by default on InnoDB, and makes the index decision for you:

```console runnable
$ mysql learner -e "drop table if exists fk_mc; drop table if exists fk_mp;"
$ mysql learner -e "create table fk_mp (id int primary key); create table fk_mc (id int primary key, parent int, foreign key (parent) references fk_mp (id));"
$ mysql learner -e "insert into fk_mc values (1, 9);"
ERROR 1452 (23000) at line 1: Cannot add or update a child row: a foreign key constraint fails (`learner`.`fk_mc`, CONSTRAINT `fk_mc_ibfk_1` FOREIGN KEY (`parent`) REFERENCES `fk_mp` (`id`))
```

Error 1452 for the child side, SQLSTATE 23000 rather than 23503, and a message that quotes the whole
constraint definition instead of naming the key that was missing. `fk_mc_ibfk_1` is the name InnoDB
invented, counting from one per table. The created table shows what else it decided:

```console runnable
$ mysql learner -e "show create table fk_mc\G"
*************************** 1. row ***************************
       Table: fk_mc
Create Table: CREATE TABLE `fk_mc` (
  `id` int NOT NULL,
  `parent` int DEFAULT NULL,
  PRIMARY KEY (`id`),
  KEY `parent` (`parent`),
  CONSTRAINT `fk_mc_ibfk_1` FOREIGN KEY (`parent`) REFERENCES `fk_mp` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci
```

`KEY parent (parent)` is an index nobody asked for. InnoDB requires an index on the referencing
columns and creates one if there is none, which is the single biggest behavioural difference from
PostgreSQL in this lesson and the reason a schema ported from MySQL often arrives missing exactly
those indexes. The other three refusals have their own numbers:

```console runnable
$ mysql learner -e "insert into fk_mp values (1); insert into fk_mc values (1,1); select id, parent from fk_mc;"
id	parent
1	1
$ mysql learner -e "delete from fk_mp where id = 1;"
ERROR 1451 (23000) at line 1: Cannot delete or update a parent row: a foreign key constraint fails (`learner`.`fk_mc`, CONSTRAINT `fk_mc_ibfk_1` FOREIGN KEY (`parent`) REFERENCES `fk_mp` (`id`))
$ mysql learner -e "truncate fk_mp;"
ERROR 1701 (42000) at line 1: Cannot truncate a table referenced in a foreign key constraint (`learner`.`fk_mc`, CONSTRAINT `fk_mc_ibfk_1`)
$ mysql learner -e "drop table fk_mp;"
ERROR 3730 (HY000) at line 1: Cannot drop table 'fk_mp' referenced by a foreign key constraint 'fk_mc_ibfk_1' on table 'fk_mc'.
```

1451 for the parent, 1701 for the truncate and 3730 for the drop, where PostgreSQL used one SQLSTATE
for the first two refusals and a dependency error for the last. Matching on numbers is the only
portable thing here, and the numbers are not portable either. The indexes, listed:

```console runnable
$ mysql learner -N -B -e "select index_name, column_name from information_schema.statistics where table_schema='learner' and table_name='fk_mc' order by index_name;"
parent	parent
PRIMARY	id
```

Two indexes on a table that declared one. [[other-engines]] has the rest of the differences, and
MySQL also accepts a foreign key declaration on MyISAM and silently drops it, which is the same trap
as SQLite with the pragma off.

## Putting it away

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS fk_child, fk_nocol, fk_parent, fk_ok, fk_uniq, fk_nouniq CASCADE"
$ psql -q -c "DROP TABLE IF EXISTS fk_big_child, fk_big, fk_m_simple, fk_m_full, fk_m_parent, fk_tree CASCADE"
$ mysql learner -e "drop table if exists fk_mc; drop table if exists fk_mp;"
$ rm -f ~/lab/fk.db
$ psql -tA -c "select count(*) from pg_class where relname like 'fk\_%'"
0
```

The children come down before the parents here, which is the only ordering constraint a drop has to
respect once references exist. Reverse those two statements and the first one fails, with the detail
lines from earlier naming exactly what is in the way.

```quiz
id: fk-two-errors
question: "An application wants to tell one person that the department they chose does not exist, and another that a department cannot be deleted while it has staff. What should it match on?"
options:
  - text: "The constraint name and the first words of the message, because both refusals share SQLSTATE 23503"
    correct: true
  - text: "The SQLSTATE, since the two directions have codes of their own"
    correct: false
  - text: "The TABLE NAME field, which is the parent in one case and the child in the other"
    correct: false
  - text: "The detail line, since only one of the two refusals has one"
    correct: false
explain: "Both say 23503 and both carry a detail line. The first reads insert or update on table child violates, the second update or delete on table parent violates, and the verbose TABLE NAME field is the child in both cases because the constraint belongs to the child. So the code tells you a reference was broken but not which way."
```

```quiz
id: fk-null-child
question: "A referencing column is nullable and a row is inserted with a null in it. What happens?"
options:
  - text: "The row is accepted, because a null means the row references nothing and the check is skipped"
    correct: true
  - text: "The row is refused, since no parent row has a null key"
    correct: false
  - text: "The row is accepted and the constraint is marked not valid"
    correct: false
  - text: "The row is accepted only if the parent table is empty"
    correct: false
explain: "A reference promises that a value, if there is one, names a real row. Null is the absence of a value, so there is nothing to check. If every child must have a parent, the column needs NOT NULL beside the REFERENCES clause, and that is two constraints doing two jobs."
```

```quiz
id: fk-conindid
question: "What does conindid point at for a foreign key row in pg_constraint?"
options:
  - text: "The unique index on the parent that the constraint depends on"
    correct: true
  - text: "An index created on the referencing column of the child"
    correct: false
  - text: "Nothing, since only unique and primary key constraints have an index"
    correct: false
  - text: "The child primary key, because that is the index the triggers use"
    correct: false
explain: "The target of a reference has to be provably unique, so the constraint leans on the parent primary key or unique constraint, and conindid names that index. Try to reference a column with no unique constraint and the declaration is refused with there is no unique constraint matching given keys. A bare unique index with no constraint on top of it is not enough."
```

```quiz
id: fk-child-index
question: "Deleting one row from a small parent table has become slow, on a child table of ten million rows. What is the likely cause?"
options:
  - text: "There is no index on the referencing column, so every parent delete scans the child"
    correct: true
  - text: "The foreign key triggers are disabled and the planner is rechecking by hand"
    correct: false
  - text: "The parent primary key index needs a reindex"
    correct: false
  - text: "The constraint is NOT VALID, so the delete validates it first"
    correct: false
explain: "PostgreSQL creates no index on the child side, and it never warns about it. Every parent delete and every parent key update has to ask whether any child row still references the key, and with nothing to look in, that question is a sequential scan. The index also serves the join you were going to write anyway. MySQL creates it for you, which is why the problem usually arrives with a schema that came from somewhere else."
```

```quiz
id: fk-not-valid
question: "A foreign key is added with NOT VALID to two tables of a hundred million rows. What is true immediately afterwards?"
options:
  - text: "Every new or updated row is checked, while the rows already there are not"
    correct: true
  - text: "Nothing is checked until VALIDATE CONSTRAINT runs"
    correct: false
  - text: "New rows are checked only against parent rows inserted after the alter"
    correct: false
  - text: "The constraint is advisory until the next analyze"
    correct: false
explain: "NOT VALID describes the past, never the present. The catalog row says convalidated is false, and an insert pointing nowhere is refused exactly as it would be under a validated constraint. What it buys is the lock profile: the plain add takes ShareRowExclusiveLock on both tables while it scans the child, and VALIDATE CONSTRAINT later takes ShareUpdateExclusiveLock on the child and RowShareLock on the parent, which let traffic through."
```

```quiz
id: fk-truncate
question: "TRUNCATE on a table that is referenced by a foreign key is refused. Why?"
options:
  - text: "TRUNCATE does not fire row triggers, so it cannot check the children, and refusing is safer than orphaning them"
    correct: true
  - text: "Because the child table might be empty and the server cannot tell"
    correct: false
  - text: "Because TRUNCATE takes a weaker lock than DELETE"
    correct: false
  - text: "Because the constraint has not been validated"
    correct: false
explain: "A foreign key is enforced by triggers and TRUNCATE bypasses them, so it cannot know whether any child row would be left pointing at nothing. The hint offers two ways on, which are to truncate both tables in the same statement or to use CASCADE, and CASCADE here empties the child too rather than just dropping a constraint."
```

```quiz
id: fk-match-full
question: "A composite reference over two nullable columns is declared MATCH FULL. Which rows does it accept?"
options:
  - text: "Rows where both columns are null, and rows where both are non-null and name a real parent"
    correct: true
  - text: "Only rows where both columns are non-null and name a real parent"
    correct: false
  - text: "The same rows as MATCH SIMPLE, since PostgreSQL does not implement MATCH FULL"
    correct: false
  - text: "Rows where at least one column is non-null and names part of a real parent key"
    correct: false
explain: "MATCH FULL refuses a mix with the detail line MATCH FULL does not allow mixing of null and nonnull key values, and that line carries no key because the shape rather than the value is wrong. All null is still a row that references nothing, so it is accepted, and only NOT NULL on the columns forbids it. The default, MATCH SIMPLE, skips the check whenever any column is null, which quietly accepts half referenced rows."
```

```quiz
id: fk-sqlite-pragma
question: "A SQLite database has been running with foreign keys declared but never enforced. What does turning enforcement on require?"
options:
  - text: "Setting the pragma on every connection, and running foreign_key_check once to find the rows already broken"
    correct: true
  - text: "Nothing, since the setting is stored in the database file"
    correct: false
  - text: "Rebuilding each table, because the declarations were never parsed"
    correct: false
  - text: "Setting the pragma once, after which SQLite validates the whole database"
    correct: false
explain: "The pragma defaults to off and lives on the connection, so every client that opens the file has to set it, and one that forgets writes rows nobody checks. Turning it on does not look at existing data either. The foreign_key_check pragma reports the table, the rowid, the parent table and which foreign key failed, one line per bad row."
```

```mistakes
- mistake: "Matching SQLSTATE 23503 and telling the person the referenced row does not exist"
  fix: "Both directions raise 23503. One means the value you sent is not in the parent, the other means something still references the row you are deleting. Match the constraint name together with the first words of the message, and keep your own sentence for each."
- mistake: "Expecting a nullable referencing column to force a parent on every row"
  fix: "A null means this row references nothing, so the check is skipped and the row goes in. Write NOT NULL beside REFERENCES when every child must have a parent, and treat them as two separate rules."
- mistake: "Assuming the reference creates an index on the child"
  fix: "It creates nothing there. Every parent delete and key update then scans the child to look for referencing rows. Create the index yourself on the referencing columns, where it serves your joins too."
- mistake: "Referencing a column that only has a unique index on it"
  fix: "The declaration is refused with there is no unique constraint matching given keys for referenced table. A bare unique index, including a partial or expression one, cannot be a target. Promote it with ADD CONSTRAINT UNIQUE USING INDEX, or reference the primary key."
- mistake: "Adding a foreign key to two busy tables with one plain ALTER TABLE"
  fix: "It takes ShareRowExclusiveLock on both tables and holds them while every child row is checked, which blocks writes on the parent as well as the child. Add it NOT VALID, then run VALIDATE CONSTRAINT separately under a lock that lets traffic through."
- mistake: "Reading convalidated as false and concluding the constraint is not enforced"
  fix: "It is enforced on everything written from that moment. The flag only says the rows that were already there were never checked, which is also why the planner will not use the constraint for optimisation until you validate it."
- mistake: "Leaving a composite reference over nullable columns on the default matching"
  fix: "MATCH SIMPLE skips the check if any one column is null, so a half filled pair that matches no parent at all is accepted. MATCH FULL is usually what you meant, and refuses the mix while still allowing all null."
- mistake: "Loading a self referencing tree one row at a time in arbitrary order"
  fix: "A row whose parent has not arrived yet is refused. Insert the rows in one multi-row statement, which checks after inserting them all, order them parents first, or make the constraint DEFERRABLE and let the whole transaction settle before the check."
- mistake: "Reaching for TRUNCATE or DROP TABLE on a parent and treating the refusal as a bug"
  fix: "TRUNCATE cannot fire the triggers it would need, and DROP TABLE lists every dependent constraint it found. Those detail lines are the fastest inventory of who references the table, and CASCADE means something different in each case."
- mistake: "Porting a schema from MySQL and keeping only what the DDL says"
  fix: "InnoDB silently created an index on each referencing column, so the MySQL table had indexes the CREATE TABLE statement never mentioned. PostgreSQL creates none of them, and SQLite enforces nothing at all unless each connection sets the foreign_keys pragma."
```

## Practice

```task
id: xf-dangling-and-orphan
title: "A reference and its two refusals"
goal: |
  Work in `/home/learner/lab/constraints/foreign-keys/ref`. Nothing exists yet.

  Create a table called `xf_parent` with `id int` as its primary key and a `label text` column, with
  one row whose id is 1 and whose label is p. Then create `xf_child` with `id int` as its primary key
  and a `parent int` column that references `xf_parent (id)`, and put one row in it whose id and
  parent are both 1. Read back the constraint and both refusals, in four files:

  1. `con.txt`: one line, `conname|referenced table|index|definition`, for the foreign key row.
  2. `child.txt`: the first two lines of the error from inserting a child whose parent is 9.
  3. `parent.txt`: the first two lines of the error from deleting the parent row.
  4. `nul.txt`: one line, `nulls|rows`, after adding a child row whose parent is null.
folder: /home/learner/lab/constraints/foreign-keys/ref
setup: |
  mkdir -p /home/learner/lab/constraints/foreign-keys/ref
  rm -f /home/learner/lab/constraints/foreign-keys/ref/*.txt
  psql -q -c "DROP TABLE IF EXISTS xf_child CASCADE" 2>/dev/null
  psql -q -c "DROP TABLE IF EXISTS xf_parent CASCADE" 2>/dev/null
hints:
  - "confrelid and conindid both cast to regclass, and contype f picks the row."
  - "Use id 2 for both the dangling child and the null child."
  - "count(*) filter (where parent is null) and count(*) give the two numbers in one query."
checks:
  - name: "The constraint names the parent and its index"
    run: cd /home/learner/lab/constraints/foreign-keys/ref && test -s con.txt && cat con.txt
    expect: "xf_child_parent_fkey|xf_parent|xf_parent_pkey|FOREIGN KEY (parent) REFERENCES xf_parent(id)"
  - name: "The child side refusal"
    run: cd /home/learner/lab/constraints/foreign-keys/ref && test -s child.txt && cat child.txt
    expect: |
      ERROR:  insert or update on table "xf_child" violates foreign key constraint "xf_child_parent_fkey"
      DETAIL:  Key (parent)=(9) is not present in table "xf_parent".
  - name: "The parent side refusal"
    run: cd /home/learner/lab/constraints/foreign-keys/ref && test -s parent.txt && cat parent.txt
    expect: |
      ERROR:  update or delete on table "xf_parent" violates foreign key constraint "xf_child_parent_fkey" on table "xf_child"
      DETAIL:  Key (id)=(1) is still referenced from table "xf_child".
  - name: "The null child went in"
    run: cd /home/learner/lab/constraints/foreign-keys/ref && test -s nul.txt && cat nul.txt
    expect: "1|2"
solution: |
  cd /home/learner/lab/constraints/foreign-keys/ref
  psql -q -c "CREATE TABLE xf_parent (id int PRIMARY KEY, label text)"
  psql -q -c "INSERT INTO xf_parent VALUES (1,'p')"
  psql -q -c "CREATE TABLE xf_child (id int PRIMARY KEY, parent int REFERENCES xf_parent (id))"
  psql -q -c "INSERT INTO xf_child VALUES (1,1)"
  psql -tA -F '|' -c "select conname, confrelid::regclass, conindid::regclass, pg_get_constraintdef(oid) from pg_constraint where conrelid='xf_child'::regclass and contype='f'" > con.txt
  psql -c "INSERT INTO xf_child VALUES (2,9)" 2>&1 | head -2 > child.txt
  psql -c "DELETE FROM xf_parent WHERE id = 1" 2>&1 | head -2 > parent.txt
  psql -q -c "INSERT INTO xf_child VALUES (3,null)"
  psql -tA -F '|' -c "select count(*) filter (where parent is null), count(*) from xf_child" > nul.txt
```

```task
id: xf-promise-then-prove
title: "Promise now, prove later"
goal: |
  Work in `/home/learner/lab/constraints/foreign-keys/later`. Nothing exists yet.

  Create `xf_big` with `id int` as its primary key, holding the numbers 1 to 1000, and `xf_bc_child`
  with `id int` as its primary key and a `parent int` column, holding the same numbers in both
  columns. Add a foreign key called `xf_bc` from the child to the parent without checking the rows
  that are already there, then show what that did, in four files:

  1. `before.txt`: one line, `conname|convalidated`, right after adding it.
  2. `new.txt`: the first two lines of the error from inserting a child row with id 2000 and parent
     5000.
  3. `after.txt`: one line, `conname|convalidated`, once the existing rows have been checked.
  4. `trunc.txt`: the first three lines of the error from truncating the parent table.
folder: /home/learner/lab/constraints/foreign-keys/later
setup: |
  mkdir -p /home/learner/lab/constraints/foreign-keys/later
  rm -f /home/learner/lab/constraints/foreign-keys/later/*.txt
  psql -q -c "DROP TABLE IF EXISTS xf_bc_child CASCADE" 2>/dev/null
  psql -q -c "DROP TABLE IF EXISTS xf_big CASCADE" 2>/dev/null
hints:
  - "generate_series fills both tables, and SELECT g, g gives the child its matching parent."
  - "NOT VALID goes at the end of the ADD CONSTRAINT clause."
  - "VALIDATE CONSTRAINT is a separate ALTER TABLE statement."
checks:
  - name: "Added without checking the past"
    run: cd /home/learner/lab/constraints/foreign-keys/later && test -s before.txt && cat before.txt
    expect: "xf_bc|f"
  - name: "A new bad row is still refused"
    run: cd /home/learner/lab/constraints/foreign-keys/later && test -s new.txt && cat new.txt
    expect: |
      ERROR:  insert or update on table "xf_bc_child" violates foreign key constraint "xf_bc"
      DETAIL:  Key (parent)=(5000) is not present in table "xf_big".
  - name: "Validated afterwards"
    run: cd /home/learner/lab/constraints/foreign-keys/later && test -s after.txt && cat after.txt
    expect: "xf_bc|t"
  - name: "The parent can no longer be truncated"
    run: cd /home/learner/lab/constraints/foreign-keys/later && test -s trunc.txt && cat trunc.txt
    expect: |
      ERROR:  cannot truncate a table referenced in a foreign key constraint
      DETAIL:  Table "xf_bc_child" references "xf_big".
      HINT:  Truncate table "xf_bc_child" at the same time, or use TRUNCATE ... CASCADE.
solution: |
  cd /home/learner/lab/constraints/foreign-keys/later
  psql -q -c "CREATE TABLE xf_big (id int PRIMARY KEY)"
  psql -q -c "INSERT INTO xf_big SELECT g FROM generate_series(1,1000) g"
  psql -q -c "CREATE TABLE xf_bc_child (id int PRIMARY KEY, parent int)"
  psql -q -c "INSERT INTO xf_bc_child SELECT g, g FROM generate_series(1,1000) g"
  psql -q -c "ALTER TABLE xf_bc_child ADD CONSTRAINT xf_bc FOREIGN KEY (parent) REFERENCES xf_big (id) NOT VALID"
  psql -tA -F '|' -c "select conname, convalidated from pg_constraint where conrelid='xf_bc_child'::regclass and contype='f'" > before.txt
  psql -c "INSERT INTO xf_bc_child VALUES (2000, 5000)" 2>&1 | head -2 > new.txt
  psql -q -c "ALTER TABLE xf_bc_child VALIDATE CONSTRAINT xf_bc"
  psql -tA -F '|' -c "select conname, convalidated from pg_constraint where conrelid='xf_bc_child'::regclass and contype='f'" > after.txt
  psql -c "TRUNCATE xf_big" 2>&1 | head -3 > trunc.txt
```

```task
id: xf-simple-and-full
title: "Half a key"
goal: |
  Work in `/home/learner/lab/constraints/foreign-keys/match`. Nothing exists yet.

  Create `xf_mp` with columns `a int` and `b int` whose primary key is both of them, holding the one
  row 1, 1. Then create two children of it, each with columns `x int` and `y int` referencing
  `xf_mp (a, b)`: `xf_simple` with the default matching and `xf_full` with MATCH FULL. Show how the
  two treat a half filled key, in four files:

  1. `simple.txt`: the row count of `xf_simple` after inserting the pair 1 and null.
  2. `err.txt`: the first two lines of the error from inserting the same pair into `xf_full`.
  3. `full.txt`: the row count of `xf_full` after inserting a pair that is null in both columns.
  4. `match.txt`: two lines, `table|confmatchtype|definition`, for both constraints, ordered by the
     table name as text.
folder: /home/learner/lab/constraints/foreign-keys/match
setup: |
  mkdir -p /home/learner/lab/constraints/foreign-keys/match
  rm -f /home/learner/lab/constraints/foreign-keys/match/*.txt
  psql -q -c "DROP TABLE IF EXISTS xf_simple CASCADE" 2>/dev/null
  psql -q -c "DROP TABLE IF EXISTS xf_full CASCADE" 2>/dev/null
  psql -q -c "DROP TABLE IF EXISTS xf_mp CASCADE" 2>/dev/null
hints:
  - "FOREIGN KEY (x, y) REFERENCES xf_mp (a, b) is a table level clause, with MATCH FULL after it."
  - "Both children are found with confrelid pointing at xf_mp."
  - "Order by conrelid::regclass::text to sort the two rows by name."
checks:
  - name: "The default matching took the half filled pair"
    run: cd /home/learner/lab/constraints/foreign-keys/match && test -s simple.txt && cat simple.txt
    expect: "1"
  - name: "MATCH FULL refused the mix"
    run: cd /home/learner/lab/constraints/foreign-keys/match && test -s err.txt && cat err.txt
    expect: |
      ERROR:  insert or update on table "xf_full" violates foreign key constraint "xf_full_x_y_fkey"
      DETAIL:  MATCH FULL does not allow mixing of null and nonnull key values.
  - name: "MATCH FULL took the all null pair"
    run: cd /home/learner/lab/constraints/foreign-keys/match && test -s full.txt && cat full.txt
    expect: "1"
  - name: "The catalog separates the two"
    run: cd /home/learner/lab/constraints/foreign-keys/match && test -s match.txt && cat match.txt
    expect: |
      xf_full|f|FOREIGN KEY (x, y) REFERENCES xf_mp(a, b) MATCH FULL
      xf_simple|s|FOREIGN KEY (x, y) REFERENCES xf_mp(a, b)
solution: |
  cd /home/learner/lab/constraints/foreign-keys/match
  psql -q -c "CREATE TABLE xf_mp (a int, b int, PRIMARY KEY (a, b))"
  psql -q -c "INSERT INTO xf_mp VALUES (1,1)"
  psql -q -c "CREATE TABLE xf_simple (x int, y int, FOREIGN KEY (x, y) REFERENCES xf_mp (a, b))"
  psql -q -c "CREATE TABLE xf_full (x int, y int, FOREIGN KEY (x, y) REFERENCES xf_mp (a, b) MATCH FULL)"
  psql -q -c "INSERT INTO xf_simple VALUES (1, null)"
  psql -tA -c "select count(*) from xf_simple" > simple.txt
  psql -c "INSERT INTO xf_full VALUES (1, null)" 2>&1 | head -2 > err.txt
  psql -q -c "INSERT INTO xf_full VALUES (null, null)"
  psql -tA -c "select count(*) from xf_full" > full.txt
  psql -tA -F '|' -c "select conrelid::regclass, confmatchtype, pg_get_constraintdef(oid) from pg_constraint where confrelid='xf_mp'::regclass order by conrelid::regclass::text" > match.txt
```
