---
id: create-table
title: "CREATE TABLE"
summary: "Create a table with typed columns and read it back four ways: with psql's describe, out of pg_class and pg_attribute, out of information_schema, and off the disk. The six system columns every table carries, the second file a text column brings with it, the four ways a CREATE TABLE is refused, the 1600-column ceiling, and the bytes column order costs on every row."
minutes: 30
objectives:
  - Create a table with typed columns and read its definition back with the describe commands
  - Find a table's row in pg_class and its columns in pg_attribute
  - Name the six system columns the server adds to every table
  - Locate a table's file on disk and watch it grow from nothing
  - Say what a schema qualification and the search path decide
  - Measure what column order costs in bytes on every row
sources:
  - title: "PostgreSQL CREATE TABLE"
    url: https://www.postgresql.org/docs/18/sql-createtable.html
  - title: "PostgreSQL system columns"
    url: https://www.postgresql.org/docs/18/ddl-system-columns.html
resources:
  - title: "PostgreSQL database file layout"
    url: https://www.postgresql.org/docs/18/storage-file-layout.html
    kind: reference
  - title: "PostgreSQL pg_class"
    url: https://www.postgresql.org/docs/18/catalog-pg-class.html
    kind: reference
  - title: "SQLite CREATE TABLE"
    url: https://sqlite.org/lang_createtable.html
    kind: reference
---

Every lesson so far has queried tables that were already there. This one makes them. `CREATE TABLE`
is a short statement with a long shadow: it writes rows into half a dozen catalog tables, opens a
file on disk, adds six columns you did not ask for, and fixes decisions — the column order, the
types, the schema — that are awkward to change afterwards.

The statement itself is a name and a list of name-and-type pairs:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS book CASCADE"
$ psql -c "CREATE TABLE book (id int, title text, pages int)"
CREATE TABLE
```

`CREATE TABLE` is the tag the server returns when it worked. There is no row count, because no rows
were touched.

## Reading the table back

`\d` is psql's describe command, and with a table name it prints the columns:

```console runnable
$ psql -c "\d book"
                Table "public.book"
 Column |  Type   | Collation | Nullable | Default 
--------+---------+-----------+----------+---------
 id     | integer |           |          | 
 title  | text    |           |          | 
 pages  | integer |           |          | 

```

Four things to read there. The title says `public.book`, not `book` — every table lives in a
schema, and this one landed in `public`. The types came back expanded: `int` is a 32-bit integer
whose spelled-out name is `integer`. `Collation` is empty because none was asked for and the text
column takes the database default. `Nullable` is empty because nothing forbids a null yet, and
`Default` is empty because no column has one. Those last two stay empty until the next lesson and
[[constraints]] give them something to say.

`\d+` is the same command with the storage details:

```console runnable
$ psql -c "\d+ book"
                                           Table "public.book"
 Column |  Type   | Collation | Nullable | Default | Storage  | Compression | Stats target | Description 
--------+---------+-----------+----------+---------+----------+-------------+--------------+-------------
 id     | integer |           |          |         | plain    |             |              | 
 title  | text    |           |          |         | extended |             |              | 
 pages  | integer |           |          |         | plain    |             |              | 
Access method: heap

```

`Storage` is `plain` for the two integers and `extended` for the text: a fixed-width value is
always stored in the row, while a variable-width one may be compressed and moved out of it. The
`Access method` line says `heap`, the default table structure — rows in 8kB pages, in no
particular order.

## The row the server wrote

`\d` is not magic. It is a handful of queries against the catalog, and you can ask the same
questions yourself. Every table, index, view and sequence in the database has one row in `pg_class`:

```console runnable
$ psql -x -c "select relname, relkind, relnatts, relhasindex, reltuples, relpages, relfilenode <> 0 as has_file, reltoastrelid <> 0 as has_toast from pg_class where relname = 'book'"
-[ RECORD 1 ]-----
relname     | book
relkind     | r
relnatts    | 3
relhasindex | f
reltuples   | -1
relpages    | 0
has_file    | t
has_toast   | t
```

`relkind` is `r` for an ordinary table. `relnatts` is the number of columns you declared.
`relhasindex` is false because nothing has created one. `reltuples` is -1, which means nobody has
counted the rows yet — not zero, which would be a claim. `relpages` is 0 because the file has no
pages in it. The last two columns are the subject of the next two sections.

## The columns it wrote

The columns live in `pg_attribute`, one row each, keyed by the table's oid — which
`'book'::regclass` produces from the name:

```console runnable
$ psql -c "select attnum, attname, atttypid::regtype as type, attlen, attalign, attnotnull, atthasdef from pg_attribute where attrelid = 'book'::regclass order by attnum"
 attnum | attname  |  type   | attlen | attalign | attnotnull | atthasdef 
--------+----------+---------+--------+----------+------------+-----------
     -6 | tableoid | oid     |      4 | i        | t          | f
     -5 | cmax     | cid     |      4 | i        | t          | f
     -4 | xmax     | xid     |      4 | i        | t          | f
     -3 | cmin     | cid     |      4 | i        | t          | f
     -2 | xmin     | xid     |      4 | i        | t          | f
     -1 | ctid     | tid     |      6 | s        | t          | f
      1 | id       | integer |      4 | i        | f          | f
      2 | title    | text    |     -1 | i        | f          | f
      3 | pages    | integer |      4 | i        | f          | f
(9 rows)
```

Nine rows for a three-column table. `attnum` numbers your columns from 1 in the order you wrote
them, and that number is how the row is stored for ever — the name is a label on top of it.
`attlen` is the width in bytes, and -1 means variable, which is what makes `text` different in kind
from `integer` and not merely wider. `attalign` is the alignment the value needs: `i` for four
bytes, `s` for two, `d` for eight, `c` for one. `attnotnull` and `atthasdef` are the two columns
`\d` left empty.

## Six columns you did not ask for

The six negative `attnum` rows are the system columns, and every table has them:

```console runnable
$ psql -c "select attnum, attname, atttypid::regtype as type, attlen from pg_attribute where attrelid = 'book'::regclass and attnum < 0 order by attnum"
 attnum | attname  | type | attlen 
--------+----------+------+--------
     -6 | tableoid | oid  |      4
     -5 | cmax     | cid  |      4
     -4 | xmax     | xid  |      4
     -3 | cmin     | cid  |      4
     -2 | xmin     | xid  |      4
     -1 | ctid     | tid  |      6
(6 rows)
```

`ctid` is the physical address of the row version, a page number and a slot inside it. `xmin` and
`xmax` are the transactions that created and deleted the row version, which is how one statement
can still see a row another statement has deleted. `cmin` and `cmax` are command counters inside a
transaction. `tableoid` is the table the row came from, which only matters when one query reads
several tables at once through inheritance or a partition.

They are selectable, but never by `select *`:

```console runnable
$ psql -q -c "INSERT INTO book VALUES (1,'Dune',412)"
$ psql -c "select ctid, id, title from book"
 ctid  | id | title 
-------+----+-------
 (0,1) |  1 | Dune
(1 row)
```

`(0,1)` is page 0, slot 1 — the first row of the first page.

## The portable version

`information_schema` is the SQL standard's view of the same thing, and it is the one that works
unchanged on other engines:

```console runnable
$ psql -c "select column_name, data_type, is_nullable, ordinal_position from information_schema.columns where table_name = 'book' and table_schema = 'public' order by ordinal_position"
 column_name | data_type | is_nullable | ordinal_position 
-------------+-----------+-------------+------------------
 id          | integer   | YES         |                1
 title       | text      | YES         |                2
 pages       | integer   | YES         |                3
(3 rows)
```

Three rows, not nine: the system columns are a PostgreSQL detail and the standard view does not
show them. `is_nullable` is the text `YES` rather than a boolean, and `ordinal_position` is
`attnum` under a longer name. Use `information_schema` for anything that has to run on more than
one engine, and `pg_catalog` when you want what PostgreSQL actually knows.

## The file on disk

A table is a file. `pg_relation_filepath` says which one, relative to the data directory:

```console runnable
$ psql -tA -c "show data_directory"
/var/lib/postgresql/18/main
$ psql -tA -c "select pg_relation_filepath('book')"
base/16385/25934
```

`base` is where ordinary databases live, `16385` is this database's oid and `25934` is the table's
`relfilenode`. Both numbers will be different on your machine, and the second one changes if the
table is ever rewritten, so never store a path like that anywhere.

A table with no rows has a file of zero bytes, and the first insert makes it one 8kB page:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS fresh CASCADE"
$ psql -q -c "CREATE TABLE fresh (a int)"
$ psql -tA -F '|' -c "select pg_relation_size('fresh'), (pg_stat_file(pg_relation_filepath('fresh'))).size"
0|0
$ psql -q -c "INSERT INTO fresh VALUES (1)"
$ psql -tA -F '|' -c "select pg_relation_size('fresh'), (pg_stat_file(pg_relation_filepath('fresh'))).size"
8192|8192
$ psql -q -c "DROP TABLE fresh"
```

`pg_relation_size` is what the server thinks the table's own file holds, and `pg_stat_file` reads
the size off the filesystem. One row costs a whole page, because a page is the unit the server
reads and writes. Two hundred more rows would still cost one page.

## The second file a text column brings

`has_toast` was true back in `pg_class`, and this is why:

```console runnable
$ psql -tA -F '|' -c "select t.relname, t.relnamespace::regnamespace from pg_class c join pg_class t on t.oid = c.reltoastrelid where c.relname = 'book'"
pg_toast_25934|pg_toast
```

A table with any variable-width column gets a second table, in the `pg_toast` schema, named after
the main table's oid — so that number differs on your machine too. Values too large for a page go
there in pieces, compressed, and the row keeps a pointer to them. That is what `Storage: extended`
meant. A table whose every column is fixed-width needs no such thing:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS tiny CASCADE"
$ psql -q -c "CREATE TABLE tiny (a int, b bigint)"
$ psql -tA -F '|' -c "select relname, reltoastrelid <> 0 as has_toast from pg_class where relname in ('book','tiny') order by relname"
book|t
tiny|f
```

It also means `pg_relation_size` and `pg_total_relation_size` disagree about `book`:

```console runnable
$ psql -tA -F '|' -c "select pg_relation_size('book') as heap, pg_total_relation_size('book') as with_toast"
8192|16384
```

The extra 8kB is the TOAST table's own index, which exists from the start whether anything has been
stored in it or not.

## Already there

A second `CREATE TABLE` with a name that is taken is an error, and `IF NOT EXISTS` turns it into a
notice:

```console runnable
$ psql -c "CREATE TABLE book (id int)"
ERROR:  relation "book" already exists
$ psql -c "CREATE TABLE IF NOT EXISTS book (id int)"
NOTICE:  relation "book" already exists, skipping
CREATE TABLE
```

Read the second one carefully. It says `CREATE TABLE`, the same tag as a real creation, and the
table still has its three original columns — the `(id int)` you just asked for was ignored
entirely. `IF NOT EXISTS` means *if a table of this name exists, do nothing*, not *make the table
look like this*. That is why it is safe in a setup script and useless as a migration.

## Four ways to be refused

A column name used twice:

```console runnable
$ psql -c "CREATE TABLE dup (a int, a text)"
ERROR:  column "a" specified more than once
```

A type that does not exist, with the caret pointing at it:

```console runnable
$ psql -c "CREATE TABLE bad (a strng)"
ERROR:  type "strng" does not exist
LINE 1: CREATE TABLE bad (a strng)
                            ^
```

A column with no type at all. SQL has no such thing, so the parser runs off the end of the
statement looking for one:

```console runnable
$ psql -c "CREATE TABLE bad (a)"
ERROR:  syntax error at end of input
LINE 1: CREATE TABLE bad (a)
                            ^
```

And a table too wide. The ceiling is 1600 columns, and the check is on the statement, not on
anything it wrote:

```console runnable
$ cols=$(seq 1 1601 | sed 's/^/c/; s/$/ int/' | paste -sd, -)
$ psql -c "CREATE TABLE wide ($cols)"
ERROR:  tables can have at most 1600 columns
```

One fewer is accepted:

```console runnable
$ cols=$(seq 1 1600 | sed 's/^/c/; s/$/ int/' | paste -sd, -)
$ psql -c "CREATE TABLE wide ($cols)"
CREATE TABLE
$ psql -tA -F '|' -c "select relname, relnatts from pg_class where relname = 'wide'"
wide|1600
$ psql -q -c "DROP TABLE wide"
```

1600 is the hard limit on what you may declare, and dropped columns count against it until the
table is rewritten. Fewer columns than that can still be too many to store, because a row has to
fit in a page.

## A name the system has taken

The six system columns own their names, and two of the six are names people reach for:

```console runnable
$ psql -c "CREATE TABLE sys (ctid int)"
ERROR:  column name "ctid" conflicts with a system column name
$ psql -c "CREATE TABLE sys (tableoid int)"
ERROR:  column name "tableoid" conflicts with a system column name
$ psql -c "CREATE TABLE sys (oid int)"
CREATE TABLE
$ psql -tA -c "select attname from pg_attribute where attrelid = 'sys'::regclass and attnum > 0"
oid
$ psql -q -c "DROP TABLE sys"
```

`oid` is allowed, because tables stopped having an `oid` system column in PostgreSQL 12. The other
five are still reserved, and a schema that was designed around a column called `xmin` will not
load. For folding and quoting of the names you are allowed, see [[querying-rows]].

## A table with no columns at all

The column list may be empty. The table is legal, has rows, and tells you nothing about them:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS void CASCADE"
$ psql -c "CREATE TABLE void ()"
CREATE TABLE
$ psql -c "\d void"
              Table "public.void"
 Column | Type | Collation | Nullable | Default 
--------+------+-----------+----------+---------

$ psql -c "INSERT INTO void DEFAULT VALUES"
INSERT 0 1
$ psql -q -c "INSERT INTO void DEFAULT VALUES"
$ psql -c "select count(*) from void"
 count 
-------
     2
(1 row)

$ psql -c "select * from void"
--
(2 rows)
```

`\d` prints a header with nothing under it, and `select *` prints a separator line and a row count
with no columns between them. Two rows exist and are indistinguishable, which is the clearest
demonstration in this course that a row is not its values — it is a slot that holds them.

```console runnable
$ psql -q -c "DROP TABLE void"
```

## Where the table went

`book` landed in `public` because that is what the search path says to do:

```console runnable
$ psql -tA -F '|' -c "select current_schema(), (select setting from pg_settings where name = 'search_path')"
public|"$user", public
$ psql -tA -F '|' -c "select relname, relnamespace::regnamespace from pg_class where relname = 'book'"
book|public
```

The path is `"$user", public`: a schema named after the connecting role if one exists, then
`public`. The first entry that exists is where an unqualified `CREATE TABLE` writes, and there is
no schema called `learner`, so `public` wins.

Qualify the name and the table goes elsewhere — and a second table of the same name is then no
conflict at all:

```console runnable
$ psql -q -c "DROP SCHEMA IF EXISTS shelf CASCADE"
$ psql -q -c "CREATE SCHEMA shelf"
$ psql -c "CREATE TABLE shelf.book (id int, title text)"
CREATE TABLE
$ psql -tA -F '|' -c "select relname, relnamespace::regnamespace from pg_class where relname = 'book' order by 2"
book|public
book|shelf
```

Two tables called `book`, two different shapes, and an unqualified query still finds the one on the
path:

```console runnable
$ psql -c "select * from book"
 id | title | pages 
----+-------+-------
  1 | Dune  |   412
(1 row)

$ psql -tA -c "select count(*) from shelf.book"
0
```

The other one is reachable only by its full name until the search path is changed. A schema that
does not exist is an error with the caret on the qualifier:

```console runnable
$ psql -c "CREATE TABLE nosuch.book (a int)"
ERROR:  schema "nosuch" does not exist
LINE 1: CREATE TABLE nosuch.book (a int)
                     ^
```

Put the second one away again before going on, because a duplicate name makes every catalog query
below ambiguous. The schema is not empty, so the drop needs `CASCADE`, and the notice says what
went with it:

```console runnable
$ psql -c "DROP SCHEMA shelf CASCADE"
NOTICE:  drop cascades to table shelf.book
DROP SCHEMA
```

## Copying the shape

`LIKE` inside the column list copies another table's columns and types:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS book_copy CASCADE"
$ psql -c "CREATE TABLE book_copy (LIKE book)"
CREATE TABLE
$ psql -c "\d book_copy"
             Table "public.book_copy"
 Column |  Type   | Collation | Nullable | Default 
--------+---------+-----------+----------+---------
 id     | integer |           |          | 
 title  | text    |           |          | 
 pages  | integer |           |          | 

$ psql -tA -c "select count(*) from book_copy"
0
```

The shape, not the rows, and not the defaults, indexes or constraints unless you ask with
`INCLUDING ALL`. It is a separate table with a file of its own; the next lesson but three builds a
table from a query instead, which copies the rows and loses the types' details.

`\dt` lists tables, and takes a pattern:

```console runnable
$ psql -c "\dt book*"
            List of tables
 Schema |   Name    | Type  |  Owner  
--------+-----------+-------+---------
 public | book      | table | learner
 public | book_copy | table | learner
(2 rows)
```

## Tables are not the only thing in pg_class

A view, an index and a sequence are all rows in the same catalog, told apart by `relkind`:

```console runnable
$ psql -q -c "CREATE VIEW long_book AS select * from book where pages > 400"
$ psql -q -c "CREATE INDEX book_id_idx ON book (id)"
$ psql -q -c "CREATE SEQUENCE book_seq"
$ psql -c "select relname, relkind, relnatts, relpages from pg_class where relname in ('book','long_book','book_id_idx','book_seq') order by relkind, relname"
   relname   | relkind | relnatts | relpages 
-------------+---------+----------+----------
 book_seq    | S       |        3 |        1
 book_id_idx | i       |        1 |        2
 book        | r       |        3 |        1
 long_book   | v       |        3 |        0
(4 rows)
```

`S` is a sequence, `i` an index, `r` an ordinary table, `v` a view. The sequence has three columns
of its own and one page on disk, because a sequence is a one-row table. The index has one column
and two pages. The view has three columns and no pages at all, because it stores a query rather
than rows. There are more kinds — `m` for a materialised view, `p` for a partitioned table, `c`
for a composite type, `t` for a TOAST table — and `relnatts` and `relpages` mean the same thing for
all of them.

```console runnable
$ psql -q -c "DROP VIEW long_book"
$ psql -q -c "DROP INDEX book_id_idx"
$ psql -q -c "DROP SEQUENCE book_seq"
```

## Storage parameters

`WITH` sets per-table options, which are stored as a text array and shown by `\d+`:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS packed CASCADE"
$ psql -q -c "CREATE TABLE packed (a int) WITH (fillfactor = 70)"
$ psql -tA -F '|' -c "select relname, reloptions from pg_class where relname = 'packed'"
packed|{fillfactor=70}
$ psql -c "\d+ packed"
                                         Table "public.packed"
 Column |  Type   | Collation | Nullable | Default | Storage | Compression | Stats target | Description 
--------+---------+-----------+----------+---------+---------+-------------+--------------+-------------
 a      | integer |           |          |         | plain   |             |              | 
Access method: heap
Options: fillfactor=70

$ psql -q -c "DROP TABLE packed"
```

`fillfactor = 70` tells the server to leave three tenths of every page free, so that updates can
keep a new row version on the same page as the old one. It is the one storage parameter worth
knowing early, and the default of 100 is right until a table is updated heavily.

## What column order costs

Column order is not only documentation. A value has to start at an address its type can be read
from, so the server pads between columns, and the padding is in every row:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS pad CASCADE"
$ psql -q -c "CREATE TABLE pad (a smallint, b bigint, c smallint)"
$ psql -q -c "INSERT INTO pad VALUES (1,2,3)"
$ psql -tA -F '|' -c "select pg_column_size(a), pg_column_size(b), pg_column_size(c), pg_column_size(pad) from pad" 
2|8|2|42
$ psql -q -c "DROP TABLE IF EXISTS pad2 CASCADE"
$ psql -q -c "CREATE TABLE pad2 (b bigint, a smallint, c smallint)"
$ psql -q -c "INSERT INTO pad2 VALUES (2,1,3)"
$ psql -tA -F '|' -c "select pg_column_size(pad2) from pad2"
36
```

The same three values, the same three types, 42 bytes a row one way and 36 the other. The columns
cost 12 bytes between them; the rest is the row header, and the six-byte difference is padding the
first order needs and the second does not. The rule is to put the wide fixed-width columns first
and the narrow ones after them.

The effect grows with the number of columns:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS mix1 CASCADE"
$ psql -q -c "CREATE TABLE mix1 (a smallint, b bigint, c smallint, d bigint, e smallint)"
$ psql -q -c "INSERT INTO mix1 VALUES (1,2,3,4,5)"
$ psql -q -c "DROP TABLE IF EXISTS mix2 CASCADE"
$ psql -q -c "CREATE TABLE mix2 (b bigint, d bigint, a smallint, c smallint, e smallint)"
$ psql -q -c "INSERT INTO mix2 VALUES (2,4,1,3,5)"
$ psql -tA -F '|' -c "select (select pg_column_size(mix1) from mix1), (select pg_column_size(mix2) from mix2)"
58|46
```

Twelve bytes a row on five columns, which on ten million rows is 120MB of nothing. The alignment
each type wants is in `pg_type`, beside its length:

```console runnable
$ psql -c "select typname, typlen, typalign, typstorage from pg_type where typname in ('int2','int4','int8','text','numeric','bool','date','timestamptz') order by typlen, typname"
   typname   | typlen | typalign | typstorage 
-------------+--------+----------+------------
 numeric     |     -1 | i        | m
 text        |     -1 | i        | x
 bool        |      1 | c        | p
 int2        |      2 | s        | p
 date        |      4 | i        | p
 int4        |      4 | i        | p
 int8        |      8 | d        | p
 timestamptz |      8 | d        | p
(8 rows)
```

`typlen` -1 is variable width, and those two have a `typstorage` that is not `p`: `x` means the
value may be compressed and moved to the TOAST table, `m` means it may be compressed but not
moved. Variable-width columns carry a length word of their own and are best placed last, after the
fixed-width ones. There is more on the types themselves in [[data-types]].

```console runnable
$ psql -q -c "DROP TABLE pad"
$ psql -q -c "DROP TABLE pad2"
$ psql -q -c "DROP TABLE mix1"
$ psql -q -c "DROP TABLE mix2"
```

## A create is a transaction like any other

DDL in PostgreSQL is transactional. A table created inside a transaction is there for the
statements that follow it, and gone if the transaction rolls back:

```console runnable
$ psql -c "BEGIN; CREATE TABLE ghost (a int); SELECT count(*) FROM ghost; ROLLBACK;"
BEGIN
CREATE TABLE
 count 
-------
     0
(1 row)

ROLLBACK
$ psql -c "select * from ghost"
ERROR:  relation "ghost" does not exist
LINE 1: select * from ghost
                      ^
```

That is worth more than it looks: a migration that creates four tables and fails on the fourth can
leave the database exactly as it found it. MySQL cannot do this — DDL there commits the
transaction around it — which is why migration tools treat the two engines differently.

## What the server knows before you count

`relpages` and `reltuples` are still 0 and -1 after a thousand rows have gone in, and `ANALYZE`
fills them both:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS est CASCADE"
$ psql -q -c "CREATE TABLE est (a int)"
$ psql -q -c "INSERT INTO est SELECT g FROM generate_series(1,1000) g"
$ psql -tA -F '|' -c "select relpages, reltuples from pg_class where relname = 'est'"
0|-1
$ psql -q -c "ANALYZE est"
$ psql -tA -F '|' -c "select relpages, reltuples from pg_class where relname = 'est'"
5|1000
```

Five pages and a thousand rows, which the file agrees with:

```console runnable
$ psql -tA -F '|' -c "select pg_relation_size('est'), pg_relation_size('est') / 8192 as pages"
40960|5
$ psql -q -c "DROP TABLE est"
```

Those two columns are the planner's estimate, not a count, and they are written by `ANALYZE`,
`VACUUM` and the autovacuum daemon rather than by the statement that changed the rows. Run the
first query a minute later rather than immediately and you may find the numbers filled in anyway,
because the daemon got there first — which is exactly why a fixture in this course ends with an
explicit `ANALYZE`. It makes the plan predictable now instead of a minute from now, and
[[explain-and-the-planner]] is where those numbers are spent.

## The other two engines

SQLite keeps the statement you typed and hands it back:

```console runnable
$ sqlite3 ":memory:" "create table book (id integer, title text, pages int);" ".schema book"
CREATE TABLE book (id integer, title text, pages int);
$ sqlite3 ":memory:" "create table book (id integer, title text, pages int);" "pragma table_info(book);"
0|id|INTEGER|0||0
1|title|TEXT|0||0
2|pages|INT|0||0
```

`.schema` prints the original text of the statement, which is what SQLite stores. `pragma
table_info` is its answer to `\d`: the column index counting from zero, the name, the declared type
in upper case, whether it is NOT NULL, its default, and whether it is part of the primary key.

A column there may have no type at all, and the value keeps its own:

```console runnable
$ sqlite3 ":memory:" "create table loose (a, b); insert into loose values (1,'x'); select typeof(a), typeof(b) from loose;"
integer|text
```

A `STRICT` table is the opt-in that makes the declared type a rule:

```console runnable
$ sqlite3 ":memory:" "create table s (a int) strict; insert into s values ('words');"
Error: stepping, cannot store TEXT value in INT column s.a (19)
```

A duplicate name is an error there too, and `IF NOT EXISTS` works the same way:

```console runnable
$ sqlite3 ":memory:" "create table book (a int); create table book (a int);"
Error: in prepare, table book already exists
  create table book (a int);
               ^--- error here
```

MySQL's describe is a statement rather than a client command:

```console runnable
$ mysql learner -e "drop table if exists book; create table book (id int, title text, pages int); describe book;"
Field	Type	Null	Key	Default	Extra
id	int	YES		NULL	
title	text	YES		NULL	
pages	int	YES		NULL	
```

And `SHOW CREATE TABLE` reconstructs the statement, filling in everything it decided for you:

```console runnable
$ mysql learner -e "show create table book\G"
*************************** 1. row ***************************
       Table: book
Create Table: CREATE TABLE `book` (
  `id` int DEFAULT NULL,
  `title` text,
  `pages` int DEFAULT NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci
```

The storage engine, the character set and the collation are part of a MySQL table's definition, and
`DEFAULT NULL` is written out on every nullable column. The duplicate and the missing type produce
numbered errors:

```console runnable
$ mysql learner -e "create table book (id int);"
ERROR 1050 (42S01) at line 1: Table 'book' already exists
$ mysql learner -e "create table if not exists book (id int); show warnings;"
Level	Code	Message
Note	1050	Table 'book' already exists
$ mysql learner -e "create table bad (a);"
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near ')' at line 1
```

`IF NOT EXISTS` there reports a numbered note rather than printing a notice, which `show warnings`
retrieves. The engine and row format are in `information_schema`:

```console runnable
$ mysql learner -N -B -e "select engine, row_format from information_schema.tables where table_name = 'book' and table_schema = 'learner';"
InnoDB	Dynamic
$ mysql learner -e "drop table book;"
```

`information_schema.columns` works on all three of the engines in this sandbox, and is the only
part of this lesson that does. More on the differences in [[other-engines]].

```quiz
id: ct-what-d-shows
question: "What does the title line of psql's describe output tell you that the table name alone does not?"
options:
  - text: "The schema the table is in"
    correct: true
  - text: "The access method the table uses"
  - text: "The database the table is in"
  - text: "The owner of the table"
explain: "It prints schema.table, so a table you thought was in public and is not shows it here. The access method is on the last line of the plus form, and the owner is in the dt listing."
```

```quiz
id: ct-reltuples
question: "A new table has reltuples of -1 in pg_class. What does that mean?"
options:
  - text: "Nobody has counted the rows, so the planner has no estimate for them"
    correct: true
  - text: "The table has no rows"
  - text: "The table has been dropped"
  - text: "The count is kept in another catalog column"
explain: "It is the absence of an estimate, which is different from an estimate of zero. ANALYZE, VACUUM or the autovacuum daemon writes a real number into it; an INSERT does not."
```

```quiz
id: ct-system-columns
question: "How many columns does pg_attribute hold for a table declared with three?"
options:
  - text: "Nine, because six system columns are added"
    correct: true
  - text: "Three, because that is what was declared"
  - text: "Four, because the row identifier is added"
  - text: "Ten, because an oid column is added as well"
explain: "ctid, xmin, xmax, cmin, cmax and tableoid get the negative attnums. They are selectable by name but never by select star, and tables have had no oid column since PostgreSQL 12."
```

```quiz
id: ct-if-not-exists
question: "A table has three columns. What does CREATE TABLE IF NOT EXISTS on the same name with one column do?"
options:
  - text: "Nothing at all, beyond a notice, and the table keeps its three columns"
    correct: true
  - text: "Replaces the table with a one-column one"
  - text: "Adds the missing column"
  - text: "Fails with an error about the column count"
explain: "The clause means do nothing if the name is taken, and it still answers with the CREATE TABLE tag. It is a safe thing to put in a setup script and a useless thing to put in a migration."
```

```quiz
id: ct-toast
question: "Why does a table with a text column report a larger total relation size than its own file?"
options:
  - text: "A variable-width column brings a TOAST table with an index, which exists from the start"
    correct: true
  - text: "The text column is always stored out of line"
  - text: "The total includes the free space in every page"
  - text: "The total includes the table's visibility map"
explain: "pg_relation_size is the table's own file; pg_total_relation_size adds the TOAST table, its index and any indexes of your own. A table whose every column is fixed-width has a reltoastrelid of zero and the two agree."
```

```quiz
id: ct-column-order
question: "Three columns declared smallint, bigint, smallint cost 42 bytes a row, and the same three declared bigint, smallint, smallint cost 36. Where did the six bytes go?"
options:
  - text: "Padding, because the bigint has to start at an address divisible by eight"
    correct: true
  - text: "The row header, which is larger when the first column is narrow"
  - text: "A length word on each smallint"
  - text: "Nowhere, since pg_column_size is an estimate"
explain: "The alignment each type needs is typalign in pg_type: d for eight bytes, i for four, s for two, c for one. Wide fixed-width columns first, then the narrow ones, then the variable-width ones."
```

```quiz
id: ct-ddl-transaction
question: "What happens to a table created inside a transaction that then rolls back?"
options:
  - text: "It is gone, along with everything else the transaction did"
    correct: true
  - text: "It stays, because DDL commits itself"
  - text: "It stays, but empty"
  - text: "The rollback fails while the table exists"
explain: "PostgreSQL DDL is transactional, so a migration that fails halfway leaves nothing behind. MySQL commits the transaction around a DDL statement, which is why the same migration there needs its own undo path."
```

```quiz
id: ct-1600
question: "What is the 1600-column limit a limit on?"
options:
  - text: "The columns a table may have declared, counting ones that were dropped but not yet rewritten away"
    correct: true
  - text: "The columns a single SELECT may return"
  - text: "The bytes a row may occupy"
  - text: "The columns an index may cover"
explain: "It is a ceiling on the table's shape, and a table can be impossible to store well before it reaches it, because a row has to fit in an 8kB page. A row wider than that needs variable-width columns the server can move to TOAST."
```

```mistakes
- mistake: "Reading CREATE TABLE IF NOT EXISTS as make the table look like this"
  fix: "It means do nothing if the name is taken. The existing table keeps whatever shape it has, and the statement still answers CREATE TABLE."
- mistake: "Storing or hard-coding a table's file path from pg_relation_filepath"
  fix: "The path contains the database oid and the relfilenode, and the relfilenode changes whenever the table is rewritten by VACUUM FULL, CLUSTER or some ALTER TABLE forms."
- mistake: "Expecting select star to return ctid or xmin"
  fix: "The system columns are only returned when named explicitly. They exist on every table and are hidden from the wildcard on purpose."
- mistake: "Taking reltuples as a row count"
  fix: "It is the planner's estimate, written by ANALYZE and VACUUM, and -1 means there is none. Use count(*) when you need the number."
- mistake: "Declaring a column called xmin, ctid or tableoid"
  fix: "Five of the six system column names are reserved and the create is refused by name. Only oid is free, because tables stopped having one in PostgreSQL 12."
- mistake: "Treating column order as documentation only"
  fix: "Alignment padding is paid on every row. The measured pair here was 42 bytes against 36 for the same three values; put the wide fixed-width columns first."
- mistake: "Creating a table unqualified and then looking for it in the wrong schema"
  fix: "An unqualified CREATE TABLE writes to the first schema on the search path that exists. Check with the describe title line, which prints schema and name."
- mistake: "Expecting LIKE to bring the rows, the indexes or the constraints"
  fix: "A bare LIKE copies column names and types. INCLUDING ALL brings the defaults, constraints, indexes, comments and storage parameters; nothing brings the rows."
```

## Practice

```task
id: ct-create-and-read
title: "Create a table and read it back out of the catalog"
goal: |
  Work in `/home/learner/lab/creating-tables/create-table/make`. The setup has removed any table
  called `shelf`; this task is about creating it yourself.

  Create `shelf` in the default schema with three columns in this order: `id` of type `int`,
  `label` of type `text`, and `slots` of type `smallint`. Then, using `psql -tA -F '|'`, write four
  files:

  1. `cols.txt`: `attnum|attname|type|attlen` for the three columns you declared, in attnum order,
     with the type printed through `regtype` and nothing else added.
  2. `sys.txt`: one line, `a|b` - the number of rows `pg_attribute` holds for the table, and how
     many of them have a negative `attnum`.
  3. `kind.txt`: one line, `relkind|relnatts|has_toast` from `pg_class`, the third field being
     whether `reltoastrelid` is anything other than zero.
  4. `grow.txt`: two lines, the table's `pg_relation_size` before any row has been inserted, and
     then again after inserting the single row `(1,'top',4)`.
folder: /home/learner/lab/creating-tables/create-table/make
setup: |
  mkdir -p /home/learner/lab/creating-tables/create-table/make
  rm -f /home/learner/lab/creating-tables/create-table/make/*.txt
  psql -q -c "DROP TABLE IF EXISTS shelf CASCADE"
hints:
  - "'shelf'::regclass turns the name into the oid that attrelid is keyed by."
  - "count(*) filter (where attnum < 0) counts the system columns without a second query."
  - "Write the first line of grow.txt before the insert; an empty table's file has no pages at all."
checks:
  - name: "The three columns, as the catalog has them"
    run: cd /home/learner/lab/creating-tables/create-table/make && test -s cols.txt && cat cols.txt
    expect: |
      1|id|integer|4
      2|label|text|-1
      3|slots|smallint|2
  - name: "Nine columns, six of them the server's"
    run: cd /home/learner/lab/creating-tables/create-table/make && test -s sys.txt && cat sys.txt
    expect: "9|6"
  - name: "An ordinary table of three columns, with a TOAST table"
    run: cd /home/learner/lab/creating-tables/create-table/make && test -s kind.txt && cat kind.txt
    expect: "r|3|t"
  - name: "Nothing on disk, then one page"
    run: cd /home/learner/lab/creating-tables/create-table/make && test -s grow.txt && cat grow.txt
    expect: |
      0
      8192
solution: |
  cd ~/lab/creating-tables/create-table/make
  psql -q -c "CREATE TABLE shelf (id int, label text, slots smallint)"
  psql -tA -F '|' -c "select attnum, attname, atttypid::regtype, attlen from pg_attribute where attrelid = 'shelf'::regclass and attnum > 0 order by attnum" > cols.txt
  psql -tA -F '|' -c "select count(*), count(*) filter (where attnum < 0) from pg_attribute where attrelid = 'shelf'::regclass" > sys.txt
  psql -tA -F '|' -c "select relkind, relnatts, reltoastrelid <> 0 from pg_class where relname = 'shelf'" > kind.txt
  psql -tA -c "select pg_relation_size('shelf')" > grow.txt
  psql -q -c "INSERT INTO shelf VALUES (1,'top',4)"
  psql -tA -c "select pg_relation_size('shelf')" >> grow.txt
  cat cols.txt sys.txt kind.txt grow.txt
```

```task
id: ct-four-refusals
title: "Four statements the server will not accept"
goal: |
  Work in `/home/learner/lab/creating-tables/create-table/refuse`.

  Provoke four different refusals and keep the first line of each message - the line that begins
  with `ERROR:` - in a file of its own. Nothing else may be in the file.

  1. `dup.txt`: a `CREATE TABLE` whose column list names the column `a` twice.
  2. `notype.txt`: a `CREATE TABLE` with a column called `a` and no type after it.
  3. `badtype.txt`: a `CREATE TABLE` with a column of type `strng`.
  4. `sysname.txt`: a `CREATE TABLE` with a column called `xmin`.

  The table names are yours to choose; none of the four statements will create anything.
folder: /home/learner/lab/creating-tables/create-table/refuse
setup: |
  mkdir -p /home/learner/lab/creating-tables/create-table/refuse
  rm -f /home/learner/lab/creating-tables/create-table/refuse/*.txt
  psql -q -c "DROP TABLE IF EXISTS dup CASCADE" -c "DROP TABLE IF EXISTS notype CASCADE" \
    -c "DROP TABLE IF EXISTS badtype CASCADE" -c "DROP TABLE IF EXISTS sysname CASCADE"
hints:
  - "psql writes errors to standard error, so redirect it with 2>&1 before the pipe."
  - "head -1 keeps the ERROR line and drops the LINE and caret lines under it."
  - "Five of the six system column names are reserved; xmin is one of them."
checks:
  - name: "The same column twice"
    run: cd /home/learner/lab/creating-tables/create-table/refuse && test -s dup.txt && cat dup.txt
    expect: 'ERROR:  column "a" specified more than once'
  - name: "A column with no type"
    run: cd /home/learner/lab/creating-tables/create-table/refuse && test -s notype.txt && cat notype.txt
    expect: "ERROR:  syntax error at end of input"
  - name: "A type that does not exist"
    run: cd /home/learner/lab/creating-tables/create-table/refuse && test -s badtype.txt && cat badtype.txt
    expect: 'ERROR:  type "strng" does not exist'
  - name: "A name the system has taken"
    run: cd /home/learner/lab/creating-tables/create-table/refuse && test -s sysname.txt && cat sysname.txt
    expect: 'ERROR:  column name "xmin" conflicts with a system column name'
solution: |
  cd ~/lab/creating-tables/create-table/refuse
  psql -c "CREATE TABLE dup (a int, a text)" 2>&1 | head -1 > dup.txt
  psql -c "CREATE TABLE notype (a)" 2>&1 | head -1 > notype.txt
  psql -c "CREATE TABLE badtype (a strng)" 2>&1 | head -1 > badtype.txt
  psql -c "CREATE TABLE sysname (xmin int)" 2>&1 | head -1 > sysname.txt
  cat dup.txt notype.txt badtype.txt sysname.txt
```

```task
id: ct-order-schema-and-copy
title: "Padding, a second schema, a copied shape and a create that never happened"
goal: |
  Work in `/home/learner/lab/creating-tables/create-table/order`. The setup has created
  `shelf (id, label, slots)` in the default schema with one row in it.

  Build four things and measure them, writing each answer with `psql -tA -F '|'`:

  1. `pad.txt`: one line, `a|b`. Create `t_bad (a smallint, b bigint, c smallint, d bigint)` and
     `t_good` with the same four columns and types in the order that pads least, insert one row in
     each, and report `pg_column_size` of the whole row in each table, the badly ordered one first.
  2. `two.txt`: one line, `a|b`. Create a schema called `attic` and a table `attic.shelf` with two
     rows in it, then report the number of rows an unqualified `select` from `shelf` sees, and the
     number the qualified `attic.shelf` sees.
  3. `like.txt`: one line, `a|b`. Create `shelf_copy` from the shape of `shelf` with a `LIKE`
     clause, then report how many columns it declares and how many rows it holds.
  4. `rollback.txt`: one line. Create a table called `ghost2` inside a transaction, roll the
     transaction back, and report how many rows `pg_class` then holds for that name.
folder: /home/learner/lab/creating-tables/create-table/order
setup: |
  mkdir -p /home/learner/lab/creating-tables/create-table/order
  rm -f /home/learner/lab/creating-tables/create-table/order/*.txt
  psql -q -c "DROP TABLE IF EXISTS t_bad CASCADE" -c "DROP TABLE IF EXISTS t_good CASCADE" \
    -c "DROP TABLE IF EXISTS shelf_copy CASCADE" -c "DROP SCHEMA IF EXISTS attic CASCADE" \
    -c "DROP TABLE IF EXISTS shelf CASCADE"
  psql -q -c "CREATE TABLE shelf (id int, label text, slots smallint)" \
    -c "INSERT INTO shelf VALUES (1,'top',4)"
hints:
  - "Alignment wants the eight-byte columns first and the two-byte ones after them."
  - "An unqualified name is resolved against the search path, which does not include a schema you have just created."
  - "A rolled-back CREATE TABLE leaves nothing behind, so the count is the answer and not an error."
checks:
  - name: "The same four values, two column orders"
    run: cd /home/learner/lab/creating-tables/create-table/order && test -s pad.txt && cat pad.txt
    expect: "56|44"
  - name: "Two tables of one name, in two schemas"
    run: cd /home/learner/lab/creating-tables/create-table/order && test -s two.txt && cat two.txt
    expect: "1|2"
  - name: "The shape without the rows"
    run: cd /home/learner/lab/creating-tables/create-table/order && test -s like.txt && cat like.txt
    expect: "3|0"
  - name: "The table that never existed"
    run: cd /home/learner/lab/creating-tables/create-table/order && test -s rollback.txt && cat rollback.txt
    expect: "0"
solution: |
  cd ~/lab/creating-tables/create-table/order
  psql -q -c "CREATE TABLE t_bad (a smallint, b bigint, c smallint, d bigint)" \
    -c "CREATE TABLE t_good (b bigint, d bigint, a smallint, c smallint)" \
    -c "INSERT INTO t_bad VALUES (1,2,3,4)" -c "INSERT INTO t_good VALUES (2,4,1,3)"
  psql -tA -F '|' -c "select (select pg_column_size(t_bad) from t_bad), (select pg_column_size(t_good) from t_good)" > pad.txt
  psql -q -c "CREATE SCHEMA attic" -c "CREATE TABLE attic.shelf (id int)" -c "INSERT INTO attic.shelf VALUES (9),(10)"
  psql -tA -F '|' -c "select (select count(*) from shelf), (select count(*) from attic.shelf)" > two.txt
  psql -q -c "CREATE TABLE shelf_copy (LIKE shelf)"
  psql -tA -F '|' -c "select (select count(*) from pg_attribute where attrelid = 'shelf_copy'::regclass and attnum > 0), (select count(*) from shelf_copy)" > like.txt
  psql -q -c "BEGIN; CREATE TABLE ghost2 (a int); ROLLBACK;"
  psql -tA -c "select count(*) from pg_class where relname = 'ghost2'" > rollback.txt
  cat pad.txt two.txt like.txt rollback.txt
```
