---
id: system-columns
title: "System columns"
summary: "Every table has six columns you did not declare. They are not in the output of a star select and they are not in a dump, but they are queryable, and each one answers a question about the physical row rather than the data in it - which page it is on, which transaction wrote it, and for a partitioned table, which partition it came out of. Two of them are genuinely useful in everyday work and the rest are how you look inside MVCC."
minutes: 45
objectives:
  - List the six system columns and read them out of the catalog
  - Read a ctid and say which page and which line pointer it names
  - Watch an UPDATE move a row to a new ctid and VACUUM FULL renumber them
  - Use ctid to delete duplicate rows that have no key to tell them apart
  - Read xmin and prove it is the inserting transaction id
  - Find xmax set on a row that is not deleted, twice over
  - Say what freezing does and where to read it, since xmin will not show it
  - Use tableoid to find which partition or which child table a row came from
  - Explain why a ctid is unique within a relation and not within a query
  - Say why storing a ctid in a column is a bug
  - Compare MySQL, which hides its row identifiers, and SQLite, which hands you rowid
sources:
  - title: "PostgreSQL System Columns"
    url: https://www.postgresql.org/docs/18/ddl-system-columns.html
  - title: "PostgreSQL Transaction Id Functions"
    url: https://www.postgresql.org/docs/18/functions-info.html
resources:
  - kind: reference
    title: "PostgreSQL Database Page Layout"
    url: https://www.postgresql.org/docs/18/storage-page-layout.html
  - kind: reference
    title: "PostgreSQL Routine Vacuuming"
    url: https://www.postgresql.org/docs/18/routine-vacuuming.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

A row in a PostgreSQL table carries more than the columns you declared. Six more, to be exact, and
they are all queryable by name: `ctid`, `xmin`, `xmax`, `cmin`, `cmax` and `tableoid`. None of them
appear in a star select, none of them are in a dump, and none of them can be inserted or updated. They
are windows onto the row as the storage layer sees it - where the row physically is, which transaction
created it, which transaction may be deleting it - and they exist because the server needs that
information and there was no reason to hide it.

Two of them earn their keep in ordinary work. `tableoid` tells you which partition or which child
table a row came out of, which is otherwise surprisingly hard to find out. `ctid` gives you a handle
on a physical row when the data gives you nothing to go on, which is how duplicate rows with no
distinguishing column get deleted. The other four are how you read MVCC with a plain `SELECT`
instead of a debugger, and they are worth an afternoon even if you never use them again.

The one rule that matters: none of these values are stable. A `ctid` changes when the row is updated
and again when the table is rewritten. An `xmin` changes when the row is updated. Reading them is
fine; storing them is a bug, and this lesson ends by demonstrating exactly how that bug shows up.

## Six columns you did not declare

Start with a small table and read a system column alongside the real ones.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS sy_t" -c "CREATE TABLE sy_t (id int, label text)" -c "INSERT INTO sy_t select i, 'row ' || i from generate_series(1, 5) i"
$ psql -tA -F '|' -c "select ctid, id, label from sy_t order by id"
(0,1)|1|row 1
(0,2)|2|row 2
(0,3)|3|row 3
(0,4)|4|row 4
(0,5)|5|row 5
```


`ctid` prints as a pair in parentheses. Five rows, five consecutive values, because a new table is
written sequentially from the first page.

The system columns are not part of the table as far as a star select is concerned.

```console runnable
$ psql -c "select * from sy_t order by id limit 2"
 id | label
----+-------
  1 | row 1
  2 | row 2
(2 rows)
```


Two columns, the two that were declared. That is the rule: a system column has to be named explicitly
to appear, which is what keeps them out of dumps, out of `SELECT *` in application code, and out of
the way generally.

Name four of them and they all come back.

```console runnable
$ psql -tA -F '|' -c "select ctid, xmax, cmin, cmax, tableoid::regclass from sy_t where id = 1"
(0,1)|0|0|0|sy_t
```


`xmax` is zero, `cmin` and `cmax` are zero, and `tableoid` cast to `regclass` prints the name of the
table the row came from. The cast matters - `tableoid` on its own is a number, an oid, and
`::regclass` turns it into the name, resolved at display time.

They are in the catalog too, with negative attribute numbers.

```console runnable
$ psql -tA -F '|' -c "select attname, attnum from pg_attribute where attrelid = 'sy_t'::regclass and attnum < 0 order by attnum"
tableoid|-6
cmax|-5
xmax|-4
cmin|-3
xmin|-2
ctid|-1
```


Six rows, `attnum` running from -1 to -6, and no gaps. There used to be a seventh, `oid`, which
tables had only if they were created `WITH OIDS`; that option was removed in PostgreSQL 12 and the
remaining columns were renumbered to close the gap it left. Asking for the column that no longer exists gives a plain
error, and the names are reserved, so you cannot declare a column that collides with one.

```console runnable
$ psql -c "select oid from sy_t" 2>&1 | head -3
ERROR:  column "oid" does not exist
LINE 1: select oid from sy_t
               ^
$ psql -c "CREATE TABLE sy_bad (ctid int)" 2>&1 | head -2
ERROR:  column name "ctid" conflicts with a system column name
```


`column name "ctid" conflicts with a system column name` is the refusal, and it comes from
`CREATE TABLE` rather than from anything later. The six names are off limits for your own columns in
every table.

## What a ctid is

A `ctid` is two numbers: the page the row is on, counting from zero, and the line pointer within that
page, counting from one. It is a physical address, and the planner has a scan type for it.

```console runnable
$ psql -tAc "select ctid from sy_t where id = 3"
(0,3)
$ psql -c "explain (costs off) select * from sy_t where ctid = '(0,3)'"
            QUERY PLAN
-----------------------------------
 Tid Scan on sy_t
   TID Cond: (ctid = '(0,3)'::tid)
(2 rows)
```


`Tid Scan on sy_t` with a `TID Cond` - the cheapest access path there is, because there is no index
to walk and no page to filter. The server computes the file offset and reads one tuple. That is what
makes `ctid` useful as a handle: given one, you can get back to the row with no key at all.

Now update a row and watch the address change.

```console runnable
$ psql -q -c "UPDATE sy_t set label = 'changed' where id = 3"
$ psql -tA -F '|' -c "select ctid, id from sy_t order by ctid"
(0,1)|1
(0,2)|2
(0,4)|4
(0,5)|5
(0,6)|3
$ psql -tA -F '|' -c "select (ctid::text::point)[0]::int, (ctid::text::point)[1]::int from sy_t where id = 3"
0|6
```


Row 3 is no longer at `(0,3)`. An `UPDATE` in PostgreSQL does not modify a row in place - it writes a
new version of it and marks the old one dead - so the row that was the third line pointer is now the
sixth. The gap at `(0,3)` is the dead version, still occupying a line pointer until a vacuum reclaims
it.

Splitting the pair apart takes a cast through `point`, which is a syntactic trick rather than
anything deep: `ctid::text` gives the string with its parentheses and comma, and `point` happens to
parse exactly that shape. Block 0, offset 6.

The whole table is one page, so every `ctid` so far has started with a zero.

```console runnable
$ psql -tAc "select pg_relation_size('sy_t') / 8192"
1
$ psql -c "VACUUM FULL sy_t"
VACUUM
$ psql -tA -F '|' -c "select ctid, id from sy_t order by ctid"
(0,1)|1
(0,2)|2
(0,3)|4
(0,4)|5
(0,5)|3
```


`VACUUM FULL` rewrites the table into a new file and the line pointers are handed out again from
one. The order is the order the rows were read, which is physical order, so row 3 - which had moved to
the end - stays at the end and gets `(0,5)`. Five rows, five line pointers, no gap.

This is the point to be clear about: `ctid` is a current address, not an identity. It changes on
update and it changes on rewrite, and a rewrite can be triggered by `VACUUM FULL`, by `CLUSTER`, or
by many forms of `ALTER TABLE`. [[physical-storage]] goes through the page layout the two numbers
index into.

## xmin is the transaction that wrote the row

Every row records the transaction that created it. Comparing it against the current transaction id
inside the same transaction proves what it holds.

```console runnable
$ psql -tA -F '|' -c "BEGIN; INSERT INTO sy_t VALUES (9, 'nine'); select xmin = pg_current_xact_id()::xid from sy_t where id = 9; COMMIT"
BEGIN
INSERT 0 1
t
COMMIT
```


True. `pg_current_xact_id()` returns the current transaction's id as a 64-bit value and the cast to
`xid` brings it down to the 32-bit form the row header stores, and the row inserted a statement
earlier carries exactly that. Note that this has to happen inside a transaction block: the insert and
the comparison are two statements, and they only share a transaction id because `BEGIN` made them
one.

Count the distinct values across the table.

```console runnable
$ psql -tA -F '|' -c "select count(*), count(distinct xmin::text) from sy_t"
6|3
```


Six rows and three different `xmin` values. Four rows still carry the id of the one insert statement
that created them. Row 3 carries a different one, from the `UPDATE` - because an update
writes a new row version, and a new row version gets a new `xmin`. Row 9 carries a third, from its
own insert. The cast to `text` is not decoration: `xid` has an equality operator but no ordering
operator, so `count(distinct xmin)` is refused outright and `count(distinct xmin::text)` is the way
around it.

## xmax is not a deletion flag

`xmax` is zero on all these rows. It is set to the id of a transaction that is deleting or locking
the row.

```console runnable
$ psql -tA -F '|' -c "select xmax, cmin, cmax from sy_t where id = 1"
0|0|0
```


Three zeroes. `cmin` and `cmax` are command ids - which statement inside the transaction did the
work - and they are only interesting while that transaction is still running.

To see `xmax` set, something else has to be in the middle of deleting the row. A session that deletes
without committing is enough.

```console runnable
$ (psql -c "BEGIN; DELETE FROM sy_t where id = 9; select pg_sleep(30)" > /dev/null 2>&1 &) ; sleep 1
$ psql -tA -F '|' -c "select id, label, xmax <> '0'::xid from sy_t where id = 9"
9|nine|t
$ psql -tAc "select pg_terminate_backend(pid) from pg_stat_activity where query like '%pg_sleep%' and pid <> pg_backend_pid()"
t
$ psql -tA -F '|' -c "select id, xmax <> '0'::xid from sy_t where id = 9"
9|t
```


The first command starts a background session that deletes row 9 and then sleeps for thirty seconds
without committing. From this session the row is still fully visible - the delete has not committed,
so it has not happened as far as this snapshot is concerned - and its `xmax` is set to the deleting
transaction's id.

Then the deleting session is terminated, which rolls it back, and `xmax` is still set. That is the
important part. A non-zero `xmax` does not mean the row is deleted; it means some transaction wrote
its id there, and that transaction may have committed, may have aborted, or may still be running. The
server resolves which by looking the transaction up in the commit log, and only the combination of
`xmax` and that lookup answers the question. Reading `xmax` alone tells you nothing about visibility.

A lock sets it too, without any intention of deleting.

```console runnable
$ (psql -c "BEGIN; select id from sy_t where id = 1 for update; select pg_sleep(30)" > /dev/null 2>&1 &) ; sleep 1
$ psql -tA -F '|' -c "select id, xmax <> '0'::xid from sy_t where id = 1"
1|t
$ psql -tAc "select pg_terminate_backend(pid) from pg_stat_activity where query like '%pg_sleep%' and pid <> pg_backend_pid()"
t
```


`SELECT ... FOR UPDATE` takes a row lock, and a row lock is recorded in the row itself - there is no
lock table big enough to hold one entry per row, so PostgreSQL writes the locker's transaction id into
`xmax` with a flag saying this is a lock rather than a delete. From the outside, `xmax` is non-zero
again. [[mvcc-and-vacuum]] and [[locking]] both come back to this.

## Transaction ids are handed out lazily

A statement that only reads does not get a transaction id at all.

```console runnable
$ psql -tA -F '|' -c "select pg_current_xact_id_if_assigned() is null"
t
$ psql -tA -F '|' -c "select pg_current_xact_id() is not null, pg_current_xact_id_if_assigned() is not null"
t|t
```


`pg_current_xact_id_if_assigned` returns null in the first case and a value in the second, because
calling `pg_current_xact_id` is itself what forces one to be assigned. Read-only transactions are
free in this respect: nothing is written, no id is consumed, and the counter does not advance. That is
why a reporting replica can run for hours without moving the number that eventually forces a
wraparound vacuum.

The age of a row is a function away.

```console runnable
$ psql -tAc "select count(*) from sy_t where age(xmin) >= 0"
6
```


`age` subtracts a transaction id from the current counter, so `age(xmin)` is how many transactions
have happened since this row was written. It is the standard way to find rows that have been sitting
around - and the standard way to find tables that need freezing, with `age(relfrozenxid)`.

The one thing you cannot get from a row by default is when it was written.

```console runnable
$ psql -c "select pg_xact_commit_timestamp(xmin) from sy_t limit 1" 2>&1 | head -3
ERROR:  could not get commit timestamp data
HINT:  Make sure the configuration parameter "track_commit_timestamp" is set.
```


`could not get commit timestamp data`, with a hint naming the setting. Commit timestamps are not
recorded unless `track_commit_timestamp` is turned on, which costs a little space and a restart to
enable. Without it, `xmin` gives you an ordering and no clock. [[configuration]] has the setting.

## Freezing does not show up in xmin

A row whose transaction is old enough gets frozen, which marks it as visible to everybody forever and
lets the server forget the transaction that wrote it. It would be reasonable to expect `xmin` to
change when that happens. It does not.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS sy_fz" -c "CREATE TABLE sy_fz (id int)" -c "INSERT INTO sy_fz VALUES (1), (2), (3)"
$ psql -tA -F '|' -c "select count(*), count(*) filter (where xmin::text = '2') from sy_fz"
3|0
$ psql -c "VACUUM (FREEZE, VERBOSE) sy_fz" 2>&1 | grep "tuples frozen"
frozen: 1 pages from table (100.00% of total) had 3 tuples frozen
$ psql -tA -F '|' -c "select count(*), count(*) filter (where xmin::text = '2') from sy_fz"
3|0
$ psql -tA -F '|' -c "select relfrozenxid::text = '0', age(relfrozenxid) < 100 from pg_class where relname = 'sy_fz'"
f|t
$ psql -c "VACUUM (FREEZE, VERBOSE) sy_fz" 2>&1 | grep "tuples frozen"
frozen: 0 pages from table (0.00% of total) had 0 tuples frozen
```


Three fresh rows, none of them with `xmin` equal to 2 - the special frozen transaction id. The verbose
vacuum reports that it froze all three tuples on the one page. And the count is still zero: the
`xmin` column reads exactly what it read before.

Where freezing shows up is `pg_class.relfrozenxid`, the promise that no row in this table has an
`xmin` older than that value, which is now within a few transactions of the present. Run the same
vacuum again and it has nothing to do. So the answer to the question "has this row been frozen" is
not in `xmin` at all; it is in the page header bits, which [[mvcc-and-vacuum]] reads with the
inspection extensions, and in summary in `relfrozenxid`.

## tableoid finds the partition

This is the system column with the most everyday use. Build a partitioned table.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS sy_p" -c "CREATE TABLE sy_p (id int, ts date) PARTITION BY RANGE (ts)" -c "CREATE TABLE sy_p_2024 PARTITION OF sy_p FOR VALUES FROM ('2024-01-01') TO ('2025-01-01')" -c "CREATE TABLE sy_p_2025 PARTITION OF sy_p FOR VALUES FROM ('2025-01-01') TO ('2026-01-01')" -c "INSERT INTO sy_p VALUES (1, '2024-03-01'), (2, '2024-07-01'), (3, '2025-02-01'), (4, '2025-06-01'), (5, '2025-11-01')"
$ psql -tA -F '|' -c "select tableoid::regclass, count(*) from sy_p group by 1 order by 1"
sy_p_2024|2
sy_p_2025|3
```


Two partitions, two counts, and the names printed by the cast. A query against the parent reads both
partitions, and without `tableoid` there is nothing in the result that says which partition a given
row came from - the parent and the partitions have the same columns by definition.

```console runnable
$ psql -tA -F '|' -c "select tableoid::regclass, id, ts from sy_p order by id"
sy_p_2024|1|2024-03-01
sy_p_2024|2|2024-07-01
sy_p_2025|3|2025-02-01
sy_p_2025|4|2025-06-01
sy_p_2025|5|2025-11-01
```


Five rows, each labelled with the relation it is physically stored in. The date column happens to
imply the answer here because the partitioning is by date, but that is a property of this example;
with hash partitioning, or with a partition key you are debugging, `tableoid` is the only thing that
tells you.

It works in a `WHERE` clause too, which makes it a way to query one partition through the parent.

```console runnable
$ psql -tAc "select count(*) from sy_p where tableoid = 'sy_p_2025'::regclass"
3
```


Three. Writing `'sy_p_2025'::regclass` resolves the name to the oid once, and the comparison is on
the oid. In practice you would query the partition directly - it is a table with a name - but this
form is useful in a view or a generated query where the parent is the only name available.

Now the catch, and it is a real one.

```console runnable
$ psql -tA -F '|' -c "select ctid, tableoid::regclass, id from sy_p order by 2, 1"
(0,1)|sy_p_2024|1
(0,2)|sy_p_2024|2
(0,1)|sy_p_2025|3
(0,2)|sy_p_2025|4
(0,3)|sy_p_2025|5
$ psql -tAc "select count(*) from sy_p where ctid = '(0,1)'"
2
```


Every partition starts its own numbering from `(0,1)`, so the same `ctid` appears twice in one
result, and a `WHERE ctid = ...` against the parent matches a row in each partition. A `ctid` is
unique within a relation and nothing more. For a partitioned table, or for an inheritance hierarchy,
the pair that identifies a row is `tableoid` and `ctid` together.

A plain table reports itself, which makes the column safe to use in a query that may or may not be
reading a partitioned parent.

```console runnable
$ psql -tAc "select tableoid::regclass from sy_t limit 1"
sy_t
```


## The same trick on an inheritance hierarchy

Inheritance predates partitioning and `tableoid` works on it identically.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS sy_child" -c "DROP TABLE IF EXISTS sy_parent" -c "CREATE TABLE sy_parent (id int)" -c "CREATE TABLE sy_child (extra text) INHERITS (sy_parent)" -c "INSERT INTO sy_parent VALUES (1), (2)" -c "INSERT INTO sy_child VALUES (3, 'c')"
$ psql -tA -F '|' -c "select tableoid::regclass, id from sy_parent order by id"
sy_parent|1
sy_parent|2
sy_child|3
```


The parent has two rows of its own and the child has one, and a query against the parent returns all
three with the relation each came from. The child's extra column is not in the result, because the
query was written against the parent and only the parent's columns are in scope.

`ONLY` is the keyword that stops the query descending.

```console runnable
$ psql -tA -F '|' -c "select (select count(*) from sy_parent), (select count(*) from ONLY sy_parent)"
3|2
```


Three rows through the parent, two from the parent alone. The next lesson takes inheritance apart
properly; the point here is that `tableoid` is how you tell the rows apart in either structure, and
that it is the only way, because the rows are otherwise indistinguishable.

## A view has none of this

System columns belong to tables, not to result sets.

```console runnable
$ psql -q -c "CREATE VIEW sy_v AS select id, label from sy_t"
$ psql -c "select ctid from sy_v" 2>&1 | head -3
ERROR:  column "ctid" does not exist
LINE 1: select ctid from sy_v
               ^
$ psql -tA -F '|' -c "select count(*) from sy_v"
6
```


`column "ctid" does not exist` on a view that selects straight from one table. The same is true of a
subquery, a CTE and a function returning a set: once the rows have been through a projection they are
values, not tuples in a page, and there is no address to report. Only a base table - or a materialized
view, which stores its own heap - has them. [[views]] has the distinction.

## Deleting duplicates with no key

Here is the job `ctid` is famous for. A table with no primary key has picked up duplicate rows, and
nothing in the data distinguishes the copies.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS sy_dup" -c "CREATE TABLE sy_dup (k int, v text)" -c "INSERT INTO sy_dup VALUES (1, 'a'), (1, 'a'), (2, 'b'), (2, 'b'), (2, 'b')"
$ psql -tA -F '|' -c "select ctid, k, v from sy_dup order by ctid"
(0,1)|1|a
(0,2)|1|a
(0,3)|2|b
(0,4)|2|b
(0,5)|2|b
```


Five rows, two distinct values, and no way to say "delete one of these two" in terms of the columns.
`ctid` gives every copy a distinct handle.

```console runnable
$ psql -c "DELETE FROM sy_dup where ctid not in (select min(ctid) from sy_dup group by k, v)"
DELETE 3
$ psql -tA -F '|' -c "select ctid, k, v from sy_dup order by ctid"
(0,1)|1|a
(0,3)|2|b
```


`DELETE 3`, and one row of each value survives. The subquery groups by every column and takes the
smallest `ctid` in each group, and the outer delete removes everything that is not one of those
survivors. The leftover `ctid` values are `(0,1)` and `(0,3)`, the first of each group, with the
deleted line pointers left as gaps.

Two cautions on this recipe. Group by every column you want to treat as the identity, or you will
delete rows that only look like duplicates. And on a large table `ctid not in (...)` builds a big
list; the version that scales uses `EXISTS` with a self-join or a window function. [[writing-data]]
has the shapes.

## Why storing a ctid is a bug

The temptation is obvious: `ctid` is small, it is fast to look up, and it uniquely identifies the row.
Store it in a column and you have your own pointer.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS sy_ptr" -c "CREATE TABLE sy_ptr (saved tid)" -c "INSERT INTO sy_ptr select ctid from sy_t where id = 1"
$ psql -tA -F '|' -c "select saved from sy_ptr"
(0,1)
$ psql -q -c "UPDATE sy_t set label = 'moved' where id = 1"
$ psql -tA -F '|' -c "select (select count(*) from sy_t where ctid = (select saved from sy_ptr)), (select ctid from sy_t where id = 1)"
0|(0,7)
```


The stored value was `(0,1)` and it was correct when it was written. One `UPDATE` later the row is at
`(0,7)` and the saved pointer finds nothing - the count is zero. It could be worse than nothing: had
another row been written into line pointer 1 of page 0 after a vacuum, the saved pointer would have
found that row instead and pointed at the wrong data with no error at all.

If you need the new address at the moment of the write, ask for it.

```console runnable
$ psql -c "UPDATE sy_t set label = 'again' where id = 2 RETURNING ctid, id"
 ctid  | id
-------+----
 (0,8) |  2
(1 row)

UPDATE 1
```


`RETURNING ctid` hands back the address of the version just written, which is useful inside one
statement and worthless the moment the transaction ends. For an identity that survives, use a key -
see [[constraints]].

```console runnable
$ psql -q -c "DROP VIEW sy_v" -c "DROP TABLE sy_fz" -c "DROP TABLE sy_ptr" -c "DROP TABLE sy_dup" -c "DROP TABLE sy_child" -c "DROP TABLE sy_parent" -c "DROP TABLE sy_p" -c "DROP TABLE sy_t"
$ psql -tAc "select count(*) from information_schema.tables where table_schema = 'public' and table_name like 'sy%'"
0
```


## Other engines

MySQL has the same internal machinery and does not expose it. InnoDB rows carry a hidden row id, a
transaction id and a rollback pointer, and none of the three is queryable.

```console runnable
$ mysql learner -B -N -e "drop table if exists sy_m; create table sy_m (id int primary key, v text); insert into sy_m values (1, 'a'), (2, 'b'); select _rowid, id, v from sy_m;"
1	1	a
2	2	b
$ mysql learner -e "select ctid from sy_m" 2>&1 | head -2
ERROR 1054 (42S22) at line 1: Unknown column 'ctid' in 'field list'
$ mysql learner -B -N -e "select count(*) from information_schema.columns where table_schema = 'learner' and table_name = 'sy_m'"
2
$ mysql learner -e "drop table sy_m;"
```


`_rowid` looks like an exception and is not: it is an alias for the single-column integer primary key,
so it returns the value of `id` rather than any physical address, and a table without such a key has
no `_rowid` to select. Asking for `ctid` gets `Unknown column` in the plainest terms, and
`information_schema.columns` reports the two declared columns and nothing else - there is no catalog
view of hidden columns the way `pg_attribute` has negative attribute numbers.

SQLite goes the other way and makes the row identifier part of the language.

```console runnable
$ rm -f /home/learner/lab/sy.db
$ sqlite3 /home/learner/lab/sy.db "create table t (v text); insert into t values ('a'), ('b'); select rowid, v from t;"
1|a
2|b
$ sqlite3 /home/learner/lab/sy.db "select _rowid_, oid, rowid from t where v = 'b';"
2|2|2
$ sqlite3 /home/learner/lab/sy.db "select count(*) from pragma_table_info('t');"
1
$ sqlite3 /home/learner/lab/sy.db "create table w (k int primary key, v text) without rowid; insert into w values (1, 'x'); select rowid from w;"
Error: in prepare, no such column: rowid
  select rowid from w;
         ^--- error here
$ sqlite3 /home/learner/lab/sy.db "delete from t where rowid = 1; select rowid, v from t;"
2|b
$ rm -f /home/learner/lab/sy.db
```


Every ordinary SQLite table has a `rowid`, which is a 64-bit integer key, and it answers to three
names - `rowid`, `_rowid_` and `oid`. Unlike a `ctid` it is stable: it identifies the row, not its
location, and it survives updates. It is still not an identity you should lean on, because it is
reused after a delete unless the column is declared `INTEGER PRIMARY KEY AUTOINCREMENT`, and a table
declared `WITHOUT ROWID` does not have one at all - the last query there fails with no such column.
`pragma_table_info` lists one column for the two-column illusion, because `rowid` is not a column in
the schema any more than `ctid` is. [[other-engines]] has the rest.

```quiz
id: sy-star
question: "Why does SELECT * from a table never return ctid, xmin or tableoid?"
options:
  - text: A system column has to be named explicitly in the select list to appear
    correct: true
  - text: They are only visible to a superuser, and a star select hides them from everybody else
    correct: false
  - text: They exist only while a transaction is open, and a star select is planned before that
    correct: false
  - text: They are stored in a separate relation that a star select does not join to
    correct: false
explain: "The expansion of a star only covers the declared columns, which is what keeps system columns out of dumps, out of application code that selects everything, and out of the way generally. Naming one puts it in the result like any other column, and nothing about privileges or transactions is involved."
```
```quiz
id: sy-ctid-move
question: "A row at ctid (0,3) is updated. What is true immediately afterwards?"
options:
  - text: The row is at a new ctid and the old line pointer holds a dead version until a vacuum reclaims it
    correct: true
  - text: The row is still at (0,3) with its new values written in place
    correct: false
  - text: The row is at a new ctid and (0,3) is immediately reused for the next insert
    correct: false
  - text: The ctid stays the same but xmin changes, which is how an update is recorded
    correct: false
explain: "An update writes a new version of the row and marks the old one dead, so the address changes. The old line pointer is still occupied - a select ordered by ctid shows the gap - and it only becomes available again once a vacuum has established that no transaction can still see the dead version."
```
```quiz
id: sy-ctid-unique
question: "What identifies a physical row in a partitioned table?"
options:
  - text: tableoid and ctid together, since each partition numbers its pages from zero
    correct: true
  - text: ctid alone, which is unique across every partition of one parent
    correct: false
  - text: tableoid alone, since a partition holds one row per tableoid value
    correct: false
  - text: ctid alone, as long as the query goes through the parent rather than a partition
    correct: false
explain: "A ctid is an address within one relation, and every partition starts at page zero, line pointer one. A query against the parent therefore returns the same ctid once per partition, and a where clause on ctid alone matches a row in each. The pair of tableoid and ctid is what is unique, and the same applies to an inheritance hierarchy."
```
```quiz
id: sy-xmax
question: "A row has a non-zero xmax. What does that tell you?"
options:
  - text: Some transaction wrote its id there, for a delete or a lock, and it may have committed, aborted or still be running
    correct: true
  - text: The row has been deleted and is waiting for a vacuum
    correct: false
  - text: The row is locked right now by the transaction whose id is in xmax
    correct: false
  - text: The row has been updated, and xmax points at the transaction that wrote the newer version
    correct: false
explain: "xmax records an id, not an outcome. A delete writes it, a SELECT FOR UPDATE writes it with a flag saying lock rather than delete, and an aborted transaction leaves it behind. The server decides what it means by looking the transaction up in the commit log, so reading xmax on its own tells you nothing about whether the row is still there."
```
```quiz
id: sy-xmin-distinct
question: "count(distinct xmin) is refused with a message about an ordering operator. Why, and what works instead?"
options:
  - text: The xid type has equality but no ordering, so the usual fix is to cast to text first
    correct: true
  - text: System columns cannot be aggregated at all, so the value has to be pulled into a subquery
    correct: false
  - text: DISTINCT needs an index on the column, and there can be no index on a system column
    correct: false
  - text: xmin is only readable one row at a time, so an aggregate over it is rejected
    correct: false
explain: "Aggregates with DISTINCT sort their inputs, and xid has no sort order - deliberately, since transaction ids wrap around and comparing two of them by magnitude is usually wrong. Casting to text gives something sortable for the purposes of counting, and the age function is the right tool when you actually want to compare two ids."
```
```quiz
id: sy-frozen
question: "A vacuum reports that it froze every tuple in a table. What does xmin read afterwards?"
options:
  - text: The same inserting transaction id as before, because freezing is recorded in the page, not in the column
    correct: true
  - text: Two, the frozen transaction id, for every row
    correct: false
  - text: Zero, since the transaction that wrote the row no longer matters
    correct: false
  - text: Null, because the transaction has been forgotten
    correct: false
explain: "The xmin column keeps reporting the transaction that inserted the row. Freezing sets bits in the tuple header and advances pg_class.relfrozenxid, which is the promise that no row in the table has an older xmin. To find out whether a table has been frozen, read relfrozenxid or run a verbose vacuum - xmin will not tell you."
```
```quiz
id: sy-tableoid
question: "What is the most useful thing tableoid does in everyday work?"
options:
  - text: It names the partition or child table a row is physically stored in, which nothing else in the result does
    correct: true
  - text: It gives a stable identifier for the row that survives updates
    correct: false
  - text: It tells you which tablespace the relation lives in
    correct: false
  - text: It distinguishes rows of a view from rows of the table underneath it
    correct: false
explain: "A query against a partitioned parent returns rows that look identical whichever partition they came from, since the columns are the same by definition. Casting tableoid to regclass prints the relation name, which is the answer. It also works in a where clause, and on a plain table it reports that table, so a query that may or may not be reading a parent is safe to write either way."
```
```quiz
id: sy-view
question: "Selecting ctid from a view over a single table fails with column ctid does not exist. Why?"
options:
  - text: The rows coming out of a view are values rather than tuples in a page, so there is no address to report
    correct: true
  - text: The view would have to expose the underlying table's name, which is a privilege problem
    correct: false
  - text: Views support system columns only when they are automatically updatable
    correct: false
  - text: The ctid is there but has to be written as the qualified name of the underlying table
    correct: false
explain: "System columns belong to a stored heap. A view, a subquery, a CTE and a set-returning function all produce projected rows with no page behind them, so none of them has a ctid, an xmin or a tableoid. A materialized view does have them, because it stores its own heap."
```
```quiz
id: sy-store
question: "A table stores a ctid in a column to point at a row in another table. What is the worst thing that happens?"
options:
  - text: The pointer silently finds a different row, because the address was reused after a vacuum
    correct: true
  - text: The insert is refused, since tid is not a storable type
    correct: false
  - text: The pointer always returns no rows once the target is updated, which is easy to notice
    correct: false
  - text: The pointer keeps working until the table is rewritten by VACUUM FULL
    correct: false
explain: "Finding nothing is the lucky outcome and the one that gets noticed. The dangerous one is that an update moved the target row and a later insert, after a vacuum reclaimed the line pointer, put an unrelated row at that address. The stored pointer then resolves to real data with no error at all. A ctid is a current address, so use a key for an identity."
```
```mistakes
- mistake: Storing a ctid as a row identifier
  fix: Use a primary key. A ctid changes on every update and again whenever the table is rewritten by VACUUM FULL, CLUSTER or many forms of ALTER TABLE, and a reused line pointer makes a stale pointer resolve to the wrong row with no error.
- mistake: Reading a non-zero xmax as a deleted row
  fix: Treat xmax as an id, not a flag. A lock writes it, an aborted delete leaves it behind, and only a commit log lookup says what it means. If you want to know whether a row is visible, select it.
- mistake: Expecting xmin to read 2 after a freeze
  fix: Read pg_class.relfrozenxid, or run VACUUM with VERBOSE and look at the frozen line. The xmin column keeps reporting the inserting transaction id whether the tuple is frozen or not.
- mistake: Writing count(distinct xmin)
  fix: Cast to text first. The xid type has equality but no ordering operator, so any aggregate that needs to sort its input is refused outright, and the error talks about an ordering operator rather than about system columns.
- mistake: Identifying a row in a partitioned table by ctid alone
  fix: Use tableoid and ctid together. Each partition numbers its own pages from zero, so one ctid value matches a row in every partition, and a delete written that way removes more than you meant.
- mistake: Expecting a ctid from a view, a CTE or a subquery
  fix: Select it from the base table. Only a stored heap has system columns, so a projection of any kind loses them - a materialized view is the exception, since it stores its own.
- mistake: Running the ctid not in dedupe recipe on a large table
  fix: Use a correlated EXISTS or a window function over the duplicate groups. The not in form builds a list of every surviving ctid in memory, which is fine for thousands of rows and not for millions.
- mistake: Grouping by too few columns in the dedupe recipe
  fix: Group by every column that makes up the identity you mean. Grouping by one column of a many-column table deletes rows that merely share that column, and the delete is not reversible.
- mistake: Declaring a column called ctid or xmin
  fix: Pick another name. CREATE TABLE refuses the six reserved names with a message about conflicting with a system column, and the refusal comes before anything is created.
- mistake: Expecting xmin to tell you when a row was written
  fix: Turn on track_commit_timestamp if you need it, and remember it needs a restart and only records commits made after it was enabled. Without it, pg_xact_commit_timestamp fails outright and xmin gives you an ordering with no clock.
```

## Practice

```task
id: xy-ctid
title: "Watch an address change"
goal: |
  Work in `/home/learner/lab/databases/sysc`. Create a table `xy_t` with an integer `id` and a text
  `label`, and four rows with ids one to four.

  Read the four addresses. Then update the row with id two, read its new address, and check what is
  now at the address it used to have. Rewrite the table with `VACUUM FULL` and read the ids back in
  address order.

  Drop the table when you are done.

  Write four files:

  1. `start.txt`: one line, the four ctid values in id order, comma separated.
  2. `moved.txt`: one line, the ctid of the row with id two after the update.
  3. `gone.txt`: one line, the number of rows now at the address that row used to have.
  4. `after.txt`: one line, the ids in ctid order after the rewrite, comma separated.
folder: /home/learner/lab/databases/sysc
setup: |
  mkdir -p /home/learner/lab/databases/sysc
  rm -f /home/learner/lab/databases/sysc/*.txt
  psql -q -c "DROP TABLE IF EXISTS xy_t" 2>/dev/null
hints:
  - "string_agg over ctid::text with an order by puts the addresses on one line."
  - "A fresh table hands out line pointers in insert order, so the fourth row is at (0,4) and the next version written is (0,5)."
  - "VACUUM FULL rewrites the heap in the order it reads it, which is address order, not id order."
checks:
  - name: A fresh table numbers its rows in order
    run: cd /home/learner/lab/databases/sysc && test -s start.txt && cat start.txt
    expect: "(0,1),(0,2),(0,3),(0,4)"
  - name: The updated row is at the end
    run: cd /home/learner/lab/databases/sysc && test -s moved.txt && cat moved.txt
    expect: "(0,5)"
  - name: And nothing visible is left at the old address
    run: cd /home/learner/lab/databases/sysc && test -s gone.txt && cat gone.txt
    expect: "0"
  - name: A rewrite renumbers from one in physical order
    run: cd /home/learner/lab/databases/sysc && test -s after.txt && cat after.txt
    expect: "1,3,4,2"
solution: |
  cd /home/learner/lab/databases/sysc
  psql -q -c "CREATE TABLE xy_t (id int, label text)"
  psql -q -c "INSERT INTO xy_t select i, 'row ' || i from generate_series(1, 4) i"
  psql -q -tAc "select string_agg(ctid::text, ',' order by id) from xy_t" > start.txt
  psql -q -c "UPDATE xy_t set label = 'changed' where id = 2"
  psql -q -tAc "select ctid from xy_t where id = 2" > moved.txt
  psql -q -tAc "select count(*) from xy_t where ctid = '(0,2)'" > gone.txt
  psql -q -c "VACUUM FULL xy_t"
  psql -q -tAc "select string_agg(id::text, ',' order by ctid) from xy_t" > after.txt
  psql -q -c "DROP TABLE xy_t"
  cat start.txt moved.txt gone.txt after.txt
```
```task
id: xy-part
title: "Which partition did this row come from"
goal: |
  Work in `/home/learner/lab/databases/sysp`. Create a table `xy_p` partitioned by range on a date
  column `ts`, with two partitions - `xy_p_a` for the whole of 2024 and `xy_p_b` for the whole of
  2025 - and an integer `id`. Insert two rows dated in 2024 with ids one and two, and three rows
  dated in 2025 with ids three, four and five.

  Report how many rows each partition holds, which partition holds the row with id four, how many
  rows in the parent answer to the address `(0,1)`, and how many distinct addresses the five rows
  have between them.

  Drop the parent when you are done, which takes the partitions with it.

  Write four files:

  1. `counts.txt`: one line, each partition and its count as name and number separated by a pipe,
     the pairs comma separated and in name order.
  2. `which.txt`: one line, the partition holding the row with id four.
  3. `dup.txt`: one line, the number of rows in the parent whose ctid is `(0,1)`.
  4. `addrs.txt`: one line, the distinct ctid values in the parent, comma separated and sorted.
folder: /home/learner/lab/databases/sysp
setup: |
  mkdir -p /home/learner/lab/databases/sysp
  rm -f /home/learner/lab/databases/sysp/*.txt
  psql -q -c "DROP TABLE IF EXISTS xy_p" 2>/dev/null
hints:
  - "tableoid::regclass prints the relation name, and grouping by it counts the rows per partition."
  - "The cast to text is what lets string_agg order the addresses."
  - "Every partition numbers its own pages from zero, so the five rows do not have five distinct addresses."
checks:
  - name: The rows landed in the partition their date chose
    run: cd /home/learner/lab/databases/sysp && test -s counts.txt && cat counts.txt
    expect: "xy_p_a|2,xy_p_b|3"
  - name: tableoid names the partition for one row
    run: cd /home/learner/lab/databases/sysp && test -s which.txt && cat which.txt
    expect: "xy_p_b"
  - name: One address matches a row in each partition
    run: cd /home/learner/lab/databases/sysp && test -s dup.txt && cat dup.txt
    expect: "2"
  - name: Five rows share three addresses between them
    run: cd /home/learner/lab/databases/sysp && test -s addrs.txt && cat addrs.txt
    expect: "(0,1),(0,2),(0,3)"
solution: |
  cd /home/learner/lab/databases/sysp
  psql -q -c "CREATE TABLE xy_p (id int, ts date) PARTITION BY RANGE (ts)"
  psql -q -c "CREATE TABLE xy_p_a PARTITION OF xy_p FOR VALUES FROM ('2024-01-01') TO ('2025-01-01')"
  psql -q -c "CREATE TABLE xy_p_b PARTITION OF xy_p FOR VALUES FROM ('2025-01-01') TO ('2026-01-01')"
  psql -q -c "INSERT INTO xy_p VALUES (1, '2024-03-01'), (2, '2024-07-01'), (3, '2025-02-01'), (4, '2025-06-01'), (5, '2025-11-01')"
  psql -q -tAc "select string_agg(t || '|' || n, ',' order by t) from (select tableoid::regclass::text as t, count(*)::text as n from xy_p group by 1) s" > counts.txt
  psql -q -tAc "select tableoid::regclass from xy_p where id = 4" > which.txt
  psql -q -tAc "select count(*) from xy_p where ctid = '(0,1)'" > dup.txt
  psql -q -tAc "select string_agg(distinct ctid::text, ',' order by ctid::text) from xy_p" > addrs.txt
  psql -q -c "DROP TABLE xy_p"
  cat counts.txt which.txt dup.txt addrs.txt
```
```task
id: xy-dedup
title: "Delete duplicates with no key to go on"
goal: |
  Work in `/home/learner/lab/databases/sysd`. Create a table `xy_dup` with an integer `k` and a text
  `v`, and seven rows - two copies of one and a, three copies of two and b, and two copies of three
  and c - inserted in that order in one statement.

  Count them. Then delete the duplicates with one statement that keeps the first copy of each
  distinct pair and uses nothing but the address to tell the copies apart, and keep the tag the
  delete prints. Report what survived and at which addresses.

  Drop the table when you are done.

  Write four files:

  1. `before.txt`: one line, the number of rows before the delete.
  2. `deleted.txt`: one line, the tag the delete printed.
  3. `after.txt`: one line, the surviving rows as k and v separated by a pipe, the pairs comma
     separated and in k order.
  4. `kept.txt`: one line, the surviving ctid values in address order, comma separated.
folder: /home/learner/lab/databases/sysd
setup: |
  mkdir -p /home/learner/lab/databases/sysd
  rm -f /home/learner/lab/databases/sysd/*.txt
  psql -q -c "DROP TABLE IF EXISTS xy_dup" 2>/dev/null
hints:
  - "min(ctid) grouped by every column gives you one survivor per distinct row."
  - "Leave the -q off the delete so psql prints the tag, and send that straight to the file."
  - "The survivors keep the addresses they had, so the kept list has gaps in it."
checks:
  - name: Seven rows went in
    run: cd /home/learner/lab/databases/sysd && test -s before.txt && cat before.txt
    expect: "7"
  - name: Four of them were duplicates
    run: cd /home/learner/lab/databases/sysd && test -s deleted.txt && cat deleted.txt
    expect: "DELETE 4"
  - name: One copy of each distinct row survived
    run: cd /home/learner/lab/databases/sysd && test -s after.txt && cat after.txt
    expect: "1|a,2|b,3|c"
  - name: The survivors are the first of each group
    run: cd /home/learner/lab/databases/sysd && test -s kept.txt && cat kept.txt
    expect: "(0,1),(0,3),(0,6)"
solution: |
  cd /home/learner/lab/databases/sysd
  psql -q -c "CREATE TABLE xy_dup (k int, v text)"
  psql -q -c "INSERT INTO xy_dup VALUES (1, 'a'), (1, 'a'), (2, 'b'), (2, 'b'), (2, 'b'), (3, 'c'), (3, 'c')"
  psql -q -tAc "select count(*) from xy_dup" > before.txt
  psql -tAc "DELETE FROM xy_dup where ctid not in (select min(ctid) from xy_dup group by k, v)" > deleted.txt
  psql -q -tAc "select string_agg(k || '|' || v, ',' order by k) from xy_dup" > after.txt
  psql -q -tAc "select string_agg(ctid::text, ',' order by ctid) from xy_dup" > kept.txt
  psql -q -c "DROP TABLE xy_dup"
  cat before.txt deleted.txt after.txt kept.txt
```
