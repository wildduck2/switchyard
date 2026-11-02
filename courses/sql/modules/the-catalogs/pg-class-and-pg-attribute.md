---
id: pg-class-and-pg-attribute
title: "pg_class and pg_attribute"
summary: "Read the two tables the server keeps about every relation and every column, and say what each column of them records about a table you created yourself."
minutes: 55
objectives:
  - "Find a table, its columns and their types by joining pg_class, pg_attribute and pg_type."
  - "Say what each flag and each number in a pg_class row means, and which of them the server keeps up to date."
  - "Read a dropped column, a generated column, an inherited column and a system column out of pg_attribute."
  - "Name what MySQL and SQLite keep instead, and what each of them will not let you read."
---

Everything the server knows about your schema is in tables, and the tables are in the same database as yours. There is no separate metadata store, no special file format, no API: a table is a row in `pg_class`, its columns are rows in `pg_attribute`, and both of those are themselves tables with rows in `pg_class` describing them. Once you can read those two tables you can answer any question about a database from SQL, which is what every tool that inspects a Postgres database does, including `psql` itself.

This lesson builds one ordinary table and then reads the two catalogue rows the server wrote for it, column by column, and watches them change as the table changes. Along the way every other thing `pg_class` can hold turns up: a view, a materialized view, a sequence, a composite type, a partitioned table, an index, a toast table and a temporary table, because all nine of those are relations as far as this catalogue is concerned, and the differences between them are a letter in one column. The lab is the course cluster, the course MySQL server and a SQLite file; nothing is installed and nothing is restarted.

```console runnable
$ mkdir -p /home/learner/lab/cat
```

```console runnable
$ cd /home/learner/lab/cat
```

```console runnable
$ Q="psql -w -X -d learner"
```

```console runnable
$ QQ="psql -w -X -q -d learner"
```

The second connection string is the same one with `-q` added, used for the statements whose output is a command tag we do not need to read.

```console runnable
$ $QQ -c "create table ct_t (id int primary key, name text not null, tags text[], price numeric(10,2), made_on date default current_date, note text) with (autovacuum_enabled = false)" ; echo "one table, six columns, a primary key and a text column long enough to be toasted"
one table, six columns, a primary key and a text column long enough to be toasted
```

## The row every relation has

```console runnable
$ $Q -c "select relname, relkind, relnatts, relchecks, relhasindex, relpersistence, relreplident, relispartition from pg_class where relname = 'ct_t'"
 relname | relkind | relnatts | relchecks | relhasindex | relpersistence | relreplident | relispartition 
---------+---------+----------+-----------+-------------+----------------+--------------+----------------
 ct_t    | r       |        6 |         0 | t           | p              | d            | f
(1 row)
```

That is the identity of the table as the server records it. `relkind` is `r` for an ordinary table, and the eight other letters it can hold are what the rest of this lesson works through. `relnatts` is the number of columns, which is six as declared. `relchecks` is the number of check constraints, zero so far. `relhasindex` is already true because the primary key built one. `relpersistence` is `p` for permanent, `relreplident` is `d` for the default replica identity, which the module on [[logical-decoding]] uses, and `relispartition` is false because this table is not part of anything.

A row of `pg_class` has no column called `name` or `id`. The name is `relname` and the identity is the row's `oid`, a system column rather than a declared one, and the type `regclass` is the conversion between the two.

```console runnable
$ $Q -tAc "select 'ct_t'::regclass::oid = (select oid from pg_class where relname = 'ct_t') as the_same_number, 'ct_t'::regclass::text as back_to_a_name"
t|ct_t
```

Casting a string to `regclass` resolves the name the way a query would, through `search_path`, and gives back the oid of the row it found; casting back gives the name again. That is why so much catalogue work is written `'ct_t'::regclass` rather than a subquery on `relname`: it is one lookup through an index, it respects the schema search path, and it raises a clear error if the name does not resolve.

```console runnable
$ $Q -c "select relnamespace::regnamespace as schema, relowner::regrole as owner, reltype::regtype as its_row_type, reloftype, (select amname from pg_am where oid = relam) as access_method, reltablespace from pg_class where relname = 'ct_t'"
 schema |  owner  | its_row_type | reloftype | access_method | reltablespace 
--------+---------+--------------+-----------+---------------+---------------
 public | learner | ct_t         |         0 | heap          |             0
(1 row)
```

Five of those columns are references to other catalogues, and the `reg*` types print them as names instead of numbers. `relnamespace` points at `pg_namespace`, `relowner` at `pg_authid`, `relam` at `pg_am` (the access method, `heap` for an ordinary table), `reltablespace` is zero meaning the database's default, and `reloftype` is zero because this table was not declared as being of a composite type. `reltype` is the one that surprises people: every table has a row type in `pg_type` with the same name as the table.

```console runnable
$ $Q -c "select t.typname, t.typtype, t.typrelid = c.oid as points_back, t.typlen, t.typbyval from pg_type t join pg_class c on c.reltype = t.oid where c.relname = 'ct_t'"
 typname | typtype | points_back | typlen | typbyval 
---------+---------+-------------+--------+----------
 ct_t    | c       | t           |     -1 | f
(1 row)
```

The type is there with `typtype` of `c` for composite, it points back at the `pg_class` row through `typrelid`, and it has a length of -1 and is not passed by value, which is what any variable-length type looks like. That is why a table name can be used as a type name in a function signature, and why `select ct_t from ct_t` is legal: the row type exists because the table does.

One statement created more than one relation, and the catalogue shows them all.

```console runnable
$ $Q -c "select relname ~ '^pg_toast_[0-9]+$' as named_after_an_oid, relkind, relnamespace::regnamespace as schema, relpersistence from pg_class where oid = (select reltoastrelid from pg_class where relname = 'ct_t')"
 named_after_an_oid | relkind |  schema  | relpersistence 
--------------------+---------+----------+----------------
 t                  | t       | pg_toast | p
(1 row)
```

The table has a text column, so the server also created a toast table to hold values too big for a page, named after the oid of the table it belongs to and living in the `pg_toast` schema. The module on [[physical-storage]] is about what goes into it; here it is one more row in `pg_class` with `relkind` of `t`.

```console runnable
$ $Q -tAc "select count(*) as rows_in_pg_class_for_one_table from pg_class where oid in ('ct_t'::regclass, 'ct_t_pkey'::regclass, (select reltoastrelid from pg_class where relname = 'ct_t'), (select i.indexrelid from pg_index i where i.indrelid = (select reltoastrelid from pg_class where relname = 'ct_t')))"
4
```

Four rows for one `create table`: the table, its primary key index, the toast table and the toast table's own index. The catalogue counts objects, not statements, and this is the first reason a database with a thousand tables has rather more than a thousand rows in `pg_class`.

## The numbers the planner reads

```console runnable
$ $Q -c "select relpages, reltuples, relallvisible, relhasindex, relhastriggers, relhassubclass, relrowsecurity, relispopulated from pg_class where relname = 'ct_t'"
 relpages | reltuples | relallvisible | relhasindex | relhastriggers | relhassubclass | relrowsecurity | relispopulated 
----------+-----------+---------------+-------------+----------------+----------------+----------------+----------------
        0 |        -1 |             0 | t           | f              | f              | f              | t
(1 row)
```

`relpages` is the size of the table in pages and `reltuples` is the number of rows, and both of them are what the planner reads when it costs a query. `relpages` is zero and `reltuples` is -1, which is the value that means nobody has looked yet. `relallvisible` is the number of pages known to contain only rows visible to everybody, which is what makes an index-only scan possible. The three booleans after them say the table has an index, no triggers and no children, and `relispopulated` is only ever false for a materialized view that has not been filled.

```console runnable
$ $QQ -c "insert into ct_t select g, 'name ' || g, array['a', 'b'], g / 7.0, current_date, repeat('x', 40) from generate_series(1, 2000) g" ; echo "two thousand rows"
two thousand rows
```

```console runnable
$ $Q -c "select relpages, reltuples, relallvisible from pg_class where relname = 'ct_t'"
 relpages | reltuples | relallvisible 
----------+-----------+---------------
        0 |        -1 |             0
(1 row)
```

Two thousand rows went in and the numbers did not move. Nothing in the server updates `relpages` and `reltuples` as you write; they are set by `analyze` and by `vacuum`, which is the whole reason those two commands exist as separate things from the writes themselves.

```console runnable
$ $QQ -c "analyze ct_t" ; echo "the planner has been told to look"
the planner has been told to look
```

```console runnable
$ $Q -c "select relpages, reltuples, relallvisible from pg_class where relname = 'ct_t'"
 relpages | reltuples | relallvisible 
----------+-----------+---------------
       35 |      2000 |             0
(1 row)
```

```console runnable
$ $QQ -c "vacuum ct_t" ; echo "and the visibility map has been built"
and the visibility map has been built
```

```console runnable
$ $Q -c "select relpages, reltuples, relallvisible from pg_class where relname = 'ct_t'"
 relpages | reltuples | relallvisible 
----------+-----------+---------------
       35 |      2000 |            35
(1 row)
```

So `analyze` set the page count and the row estimate, and `vacuum` set the all-visible count once it had built the visibility map. The module on [[mvcc-and-vacuum]] is about when that happens on its own.

```console runnable
$ $Q -tAc "select (select count(*) from ct_t) as the_real_count, (select reltuples::bigint from pg_class where relname = 'ct_t') as what_the_catalogue_says"
2000|2000
```

Here the estimate is exactly right, because the `analyze` ran over a table nobody had touched since. It is still an estimate.

```console runnable
$ $QQ -c "insert into ct_t select g, 'name ' || g, null, null, null, null from generate_series(2001, 3000) g" ; echo "a thousand more, and nothing analyzed"
a thousand more, and nothing analyzed
```

```console runnable
$ $Q -tAc "select (select count(*) from ct_t) as the_real_count, (select reltuples::bigint from pg_class where relname = 'ct_t') as what_the_catalogue_says"
3000|2000
```

A third of the table is missing from the catalogue's idea of it, and nothing is wrong. `reltuples` is a number the planner uses to choose between plans, not a row count, and the module on [[explain-and-the-planner]] shows what happens when it is far enough out to change a plan. If you want to know how many rows are in a table, count them.

## The file behind the row

```console runnable
$ $Q -tAc "select relfilenode = oid as file_is_named_after_the_oid from pg_class where relname = 'ct_t'"
t
```

`relfilenode` is the name of the file the table lives in, and for a table that has never been rewritten it is the same number as the oid. The two are separate columns because they come apart, and this is the clearest thing in the catalogue about how Postgres handles a rewrite.

```console runnable
$ $Q -tAc "select pg_relation_filepath('ct_t') = 'base/' || (select oid from pg_database where datname = 'learner') || '/' || (select relfilenode from pg_class where relname = 'ct_t') as the_path_is_the_two_numbers"
t
```

The path is the database oid and the filenode under `base`, which is the layout the module on [[physical-storage]] goes into.

```console runnable
$ $Q -tAc "select relfilenode = 0 as a_mapped_catalogue_has_no_file from pg_class where relname = 'pg_class'"
t
```

```console runnable
$ $Q -tAc "select relfilenode <> 0 as an_ordinary_catalogue_has_one from pg_class where relname = 'pg_description'"
t
```

That is the exception worth knowing. The handful of catalogues the server has to read before it can read any catalogue cannot look up their own filenode in a table, so their filenode is kept in a small flat file instead, and their `pg_class` row says zero. `pg_description` is an ordinary catalogue and has a filenode like anything else.

```console runnable
$ $Q -tAc "select relfilenode as before_the_rewrite from pg_class where relname = 'ct_t'" > f1.txt
```

```console runnable
$ $QQ -c "vacuum full ct_t" ; echo "the table rewritten"
the table rewritten
```

```console runnable
$ $Q -tAc "select relfilenode as after_it from pg_class where relname = 'ct_t'" > f2.txt
```

```console runnable
$ $Q -tAc "select (select relfilenode from pg_class where relname = 'ct_t') <> $(cat f1.txt) as the_file_changed, (select oid from pg_class where relname = 'ct_t') = 'ct_t'::regclass::oid as the_oid_did_not"
t|t
```

The filenode changed and the oid did not, which is the contract: everything that refers to this table refers to the oid, so a rewrite can write a new file, swap it in and throw the old one away without a single dependency being updated. `vacuum full`, `cluster`, and most forms of `alter table` that change a column's type all work that way, and the module on [[large-tables]] is about what that costs.

## One row per column

```console runnable
$ $Q -c "select attnum, attname, atttypid::regtype as type, attlen, atttypmod, attnotnull, atthasdef, attidentity, attgenerated, attisdropped from pg_attribute where attrelid = 'ct_t'::regclass order by attnum"
 attnum | attname  |  type   | attlen | atttypmod | attnotnull | atthasdef | attidentity | attgenerated | attisdropped 
--------+----------+---------+--------+-----------+------------+-----------+-------------+--------------+--------------
     -6 | tableoid | oid     |      4 |        -1 | t          | f         |             |              | f
     -5 | cmax     | cid     |      4 |        -1 | t          | f         |             |              | f
     -4 | xmax     | xid     |      4 |        -1 | t          | f         |             |              | f
     -3 | cmin     | cid     |      4 |        -1 | t          | f         |             |              | f
     -2 | xmin     | xid     |      4 |        -1 | t          | f         |             |              | f
     -1 | ctid     | tid     |      6 |        -1 | t          | f         |             |              | f
      1 | id       | integer |      4 |        -1 | t          | f         |             |              | f
      2 | name     | text    |     -1 |        -1 | t          | f         |             |              | f
      3 | tags     | text[]  |     -1 |        -1 | f          | f         |             |              | f
      4 | price    | numeric |     -1 |    655366 | f          | f         |             |              | f
      5 | made_on  | date    |      4 |        -1 | f          | t         |             |              | f
      6 | note     | text    |     -1 |        -1 | f          | f         |             |              | f
(12 rows)
```

Twelve rows for a six-column table. The six with a positive `attnum` are the columns you declared, in the order you declared them, and the six with a negative one are the system columns every table has. `attlen` is the fixed width of the type or -1 for a variable-length one, `atttypmod` is the type's own modifier or -1 if it has none, and the four flags at the end are what this lesson's later sections change one at a time.

```console runnable
$ $Q -tAc "select count(*) as how_many_are_negative from pg_attribute where attrelid = 'ct_t'::regclass and attnum < 0"
6
```

```console runnable
$ $Q -tAc "select string_agg(attname, ' ' order by attnum desc) as their_names from pg_attribute where attrelid = 'ct_t'::regclass and attnum < 0"
ctid xmin cmin xmax cmax tableoid
```

```console runnable
$ $Q -tAc "select count(*) as a_column_called_oid from pg_attribute where attrelid = 'ct_t'::regclass and attname = 'oid'"
0
```

Six negative rows, named for the physical row header: `ctid` is where the row version is, `xmin` and `xmax` are the transactions that created and deleted it, `cmin` and `cmax` are command counters inside those transactions, and `tableoid` is which table the row came from, which only matters when the query reads a whole inheritance tree. There is no row for `oid`, because ordinary tables have not had an oid column since version 12.

```console runnable
$ $Q -c "select ctid, tableoid::regclass, xmin = xmin as there_is_an_xmin from ct_t limit 1"
 ctid  | tableoid | there_is_an_xmin 
-------+----------+------------------
 (0,1) | ct_t     | t
(1 row)
```

```console runnable
$ $Q -c "select ctid from ct_t limit 1"
 ctid  
-------
 (0,1)
(1 row)
```

They are selectable by name like any column.

```console runnable
$ $Q -c "select * from ct_t limit 0"
 id | name | tags | price | made_on | note 
----+------+------+-------+---------+------
(0 rows)
```

But they are not in `*`, which is the one thing that keeps them out of the way. A select of everything gets the six columns you declared, and a system column has to be asked for.

## How a value is stored

```console runnable
$ $Q -c "select attname, attlen, attbyval, attalign, attstorage, attcompression, attndims, attcollation <> 0 as has_a_collation from pg_attribute where attrelid = 'ct_t'::regclass and attnum > 0 order by attnum"
 attname | attlen | attbyval | attalign | attstorage | attcompression | attndims | has_a_collation 
---------+--------+----------+----------+------------+----------------+----------+-----------------
 id      |      4 | t        | i        | p          |                |        0 | f
 name    |     -1 | f        | i        | x          |                |        0 | t
 tags    |     -1 | f        | i        | x          |                |        1 | t
 price   |     -1 | f        | i        | m          |                |        0 | f
 made_on |      4 | t        | i        | p          |                |        0 | f
 note    |     -1 | f        | i        | x          |                |        0 | t
(6 rows)
```

This is the physical half of the row. `attbyval` says whether a value of this type fits in a register and is passed by value, which is true for the four-byte and date columns and false for everything variable-length. `attalign` is the alignment the value needs, `i` meaning four-byte. `attstorage` is the toasting strategy: `p` is plain, meaning never compressed and never moved out of line, `x` is extended, meaning both are allowed, and `m` is main, meaning compress but keep it in the row if at all possible. `attndims` records that `tags` was declared as an array, though the server does not enforce the number of dimensions. `attcollation` is non-zero exactly for the three columns whose types have a collation, which the module on [[localization]] is about.

```console runnable
$ $Q -c "select attname, atttypid::regtype as type, atttypmod, format_type(atttypid, atttypmod) as how_it_was_written from pg_attribute where attrelid = 'ct_t'::regclass and attnum > 0 and atttypmod <> -1 order by attnum"
 attname |  type   | atttypmod | how_it_was_written 
---------+---------+-----------+--------------------
 price   | numeric |    655366 | numeric(10,2)
(1 row)
```

One column has a type modifier, and it is a single integer that encodes two numbers. 655366 is 10 and 2 packed together with an offset, and nobody has to decode it by hand: `format_type` turns the type oid and the modifier back into the text that was written in the `create table`. The same is true of `varchar(60)` and `timestamp(3)`; the modifier is the type's own business and the type's own functions are the way to read it.

## The default is somewhere else

```console runnable
$ $Q -c "select a.attname, a.atthasdef, pg_get_expr(d.adbin, d.adrelid) as the_default from pg_attribute a left join pg_attrdef d on d.adrelid = a.attrelid and d.adnum = a.attnum where a.attrelid = 'ct_t'::regclass and a.attnum > 0 and a.atthasdef order by a.attnum"
 attname | atthasdef | the_default  
---------+-----------+--------------
 made_on | t         | CURRENT_DATE
(1 row)
```

`pg_attribute` records that a column has a default and no more than that. The expression lives in `pg_attrdef`, in a column of parsed-tree form that is no use to read directly, and `pg_get_expr` turns it back into SQL. That split is the pattern across the whole catalogue: the flag is on the object, the expression is in a side table, and a `pg_get_*` function is how you get the text back. The lesson on turning catalogue rows back into SQL, later in this module, is about that family of functions.

## A column added without a rewrite

```console runnable
$ $Q -tAc "select relfilenode as before_the_add from pg_class where relname = 'ct_t'" > f3.txt
```

```console runnable
$ $QQ -c "alter table ct_t add column kind text not null default 'plain'" ; echo "a column with a default, added without a rewrite"
a column with a default, added without a rewrite
```

```console runnable
$ $Q -tAc "select (select relfilenode from pg_class where relname = 'ct_t') = $(cat f3.txt) as the_file_is_the_same_one"
t
```

A not-null column with a default was added to a three-thousand-row table and the file did not change, which means no row was rewritten. The catalogue says where the value came from.

```console runnable
$ $Q -c "select attname, attnum, atthasdef, atthasmissing, attmissingval from pg_attribute where attrelid = 'ct_t'::regclass and attname = 'kind'"
 attname | attnum | atthasdef | atthasmissing | attmissingval 
---------+--------+-----------+---------------+---------------
 kind    |      7 | t         | t             | {plain}
(1 row)
```

`atthasmissing` and `attmissingval` are how that works. The new column's value for every row that already existed is kept once, in the catalogue, as a single value; the rows on disk still have six columns in them, and when the server reads one it notices that the row is short and substitutes the missing value. The next write to a row stores the column properly.

```console runnable
$ $Q -tAc "select count(*) as rows_that_say_plain from ct_t where kind = 'plain'"
3000
```

Three thousand rows that say `plain`, none of which were touched. The module on [[changing-a-live-schema]] is about which of these operations are free and which are not.

## A dropped column is still a row

```console runnable
$ $QQ -c "alter table ct_t drop column price" ; echo "and one column dropped"
and one column dropped
```

```console runnable
$ $Q -c "select attnum, attname, atttypid::regtype as type, attisdropped, attnotnull, attlen from pg_attribute where attrelid = 'ct_t'::regclass and attnum > 0 order by attnum"
 attnum |           attname            |  type   | attisdropped | attnotnull | attlen 
--------+------------------------------+---------+--------------+------------+--------
      1 | id                           | integer | f            | t          |      4
      2 | name                         | text    | f            | t          |     -1
      3 | tags                         | text[]  | f            | f          |     -1
      4 | ........pg.dropped.4........ | -       | t            | f          |     -1
      5 | made_on                      | date    | f            | f          |      4
      6 | note                         | text    | f            | f          |     -1
      7 | kind                         | text    | f            | t          |     -1
(7 rows)
```

The row for the dropped column is still there, with `attisdropped` set, its name replaced by a placeholder and its type reset to zero, which is why the type prints as a dash. It cannot be left out, because the rows on disk still have a fourth value in them and the server has to know how wide it was to find the fifth.

```console runnable
$ $Q -c "select relnatts, (select count(*) from pg_attribute where attrelid = 'ct_t'::regclass and attnum > 0) as rows_in_pg_attribute, (select count(*) from pg_attribute where attrelid = 'ct_t'::regclass and attnum > 0 and not attisdropped) as columns_you_can_select from pg_class where relname = 'ct_t'"
 relnatts | rows_in_pg_attribute | columns_you_can_select 
----------+----------------------+------------------------
        7 |                    7 |                      6
(1 row)
```

So `relnatts` counts the dropped column, `pg_attribute` has a row for it, and the number of columns you can actually select is lower than both. Anything that counts columns from the catalogue has to say `and not attisdropped`, and the usual reason a count looks wrong is that it does not.

```console runnable
$ $Q -c "select attname from pg_attribute where attrelid = 'ct_t'::regclass and attisdropped"
           attname            
------------------------------
 ........pg.dropped.4........
(1 row)
```

```console runnable
$ $QQ -c "alter table ct_t add column price numeric(10,2)" ; echo "and a new column of the same name and type"
and a new column of the same name and type
```

```console runnable
$ $Q -c "select attnum, attname, atttypid::regtype as type from pg_attribute where attrelid = 'ct_t'::regclass and attnum > 0 order by attnum"
 attnum |           attname            |  type   
--------+------------------------------+---------
      1 | id                           | integer
      2 | name                         | text
      3 | tags                         | text[]
      4 | ........pg.dropped.4........ | -
      5 | made_on                      | date
      6 | note                         | text
      7 | kind                         | text
      8 | price                        | numeric
(8 rows)
```

The new column got number 8, not 4. Attribute numbers are never reused, because the number is what the on-disk row is addressed by; the dropped column keeps its slot for as long as the table exists. A table that has had columns added and dropped for years has a `relnatts` far larger than the number of columns anybody can see, and the only way to get those slots back is to rewrite the table.

## Identity and generated columns

```console runnable
$ $QQ -c "create table ct_plain (id int generated always as identity, w int, h int, area int generated always as (w * h) stored) with (autovacuum_enabled = false)" ; echo "one identity column and one generated column"
one identity column and one generated column
```

```console runnable
$ $Q -c "select attname, attidentity, attgenerated, attnotnull, atthasdef from pg_attribute where attrelid = 'ct_plain'::regclass and attnum > 0 order by attnum"
 attname | attidentity | attgenerated | attnotnull | atthasdef 
---------+-------------+--------------+------------+-----------
 id      | a           |              | t          | f
 w       |             |              | f          | f
 h       |             |              | f          | f
 area    |             | s            | f          | t
(4 rows)
```

```console runnable
$ $Q -c "select pg_get_expr(adbin, adrelid) as the_expression from pg_attrdef where adrelid = 'ct_plain'::regclass"
 the_expression 
----------------
 (w * h)
(1 row)
```

Two more one-letter columns. `attidentity` is `a` for `generated always as identity` and `d` for `by default`, and the server set `attnotnull` as part of it. `attgenerated` is `s` for a stored generated column, which also counts as having a default, and the expression is in `pg_attrdef` like any other. Nothing in `pg_attribute` holds the sequence an identity column draws from; that is a separate relation with a dependency on the column, which the next lesson picks up.

## Storage and compression

```console runnable
$ $QQ -c "alter table ct_t alter column note set storage external" ; echo "the note column told to stay out of line"
the note column told to stay out of line
```

```console runnable
$ $Q -c "select attname, attstorage, attcompression from pg_attribute where attrelid = 'ct_t'::regclass and attname in ('name', 'note', 'tags') order by attname"
 attname | attstorage | attcompression 
---------+------------+----------------
 name    | x          | 
 note    | e          | 
 tags    | x          | 
(3 rows)
```

```console runnable
$ $Q -c "alter table ct_t alter column note set compression lz4"
ALTER TABLE
```

```console runnable
$ $Q -c "select attname, attstorage, attcompression from pg_attribute where attrelid = 'ct_t'::regclass and attname = 'note'"
 attname | attstorage | attcompression 
---------+------------+----------------
 note    | e          | l
(1 row)
```

`set storage` changed one letter and `set compression` changed another, and neither statement rewrote the table: both of them are instructions about what to do with values written from now on. `attcompression` is blank when the column follows the server's default, and `l` once lz4 was asked for by name.

## What a catalogue looks like to itself

```console runnable
$ $Q -tAc "select count(*) as columns_in_pg_class from pg_attribute where attrelid = 'pg_class'::regclass and attnum > 0"
34
```

```console runnable
$ $Q -tAc "select count(*) as columns_in_pg_attribute from pg_attribute where attrelid = 'pg_attribute'::regclass and attnum > 0"
25
```

Those are the two tables this lesson is about, described by themselves. `pg_class` has thirty-four columns and `pg_attribute` twenty-five, and you can read them the same way you read any table, because they are the same kind of object.

```console runnable
$ $Q -c "select attname, atttypid::regtype as type, attnotnull from pg_attribute where attrelid = 'pg_attribute'::regclass and attnum between 1 and 8 order by attnum"
  attname  |   type   | attnotnull 
-----------+----------+------------
 attrelid  | oid      | t
 attname   | name     | t
 atttypid  | oid      | t
 attlen    | smallint | t
 attnum    | smallint | t
 atttypmod | integer  | t
 attndims  | smallint | t
 attbyval  | boolean  | t
(8 rows)
```

The first eight columns of `pg_attribute`, in the order they are declared. The second one has type `name`, which is the fixed-length 64-byte type the catalogue uses for identifiers, and is the reason an identifier longer than 63 characters is silently truncated rather than rejected.

## A view is a relation with no file

```console runnable
$ $QQ -c "create view ct_v as select id, name from ct_t where id < 10" ; echo "a view over two of the columns"
a view over two of the columns
```

```console runnable
$ $Q -c "select relkind, relnatts, relpages, reltuples, relfilenode, (select amname from pg_am where oid = relam) as access_method, relhasindex, relispopulated from pg_class where relname = 'ct_v'"
 relkind | relnatts | relpages | reltuples | relfilenode | access_method | relhasindex | relispopulated 
---------+----------+----------+-----------+-------------+---------------+-------------+----------------
 v       |        2 |        0 |        -1 |           0 |               | f           | t
(1 row)
```

`relkind` is `v`, there are two columns, and the three numbers are the ones a table that does not exist has: no pages, no estimate, no filenode and no access method. A view is a `pg_class` row and nothing else on disk.

```console runnable
$ $Q -c "select attnum, attname, atttypid::regtype as type, attnotnull from pg_attribute where attrelid = 'ct_v'::regclass and attnum > 0 order by attnum"
 attnum | attname |  type   | attnotnull 
--------+---------+---------+------------
      1 | id      | integer | f
      2 | name    | text    | f
(2 rows)
```

It has `pg_attribute` rows all the same, with the types the query produced, and `attnotnull` false even for the column that comes from a not-null column of the table, because a view's columns are the output of a query and a query can produce a null anywhere.

```console runnable
$ $Q -tAc "select ev_type, ev_enabled, is_instead from pg_rewrite where ev_class = 'ct_v'::regclass"
1|O|t
```

The query itself is a rewrite rule in `pg_rewrite`, of type `1` meaning select, enabled, and marked as instead-of. That is what a view is: a relation with no storage and one rule that replaces a read of it with the query. The module on [[event-triggers-and-rules]] is about the rest of that machinery.

```console runnable
$ $Q -tAc "select pg_get_viewdef('ct_v', true)"
 SELECT id,
    name
   FROM ct_t
  WHERE id < 10;
```

And the text comes back out of the parsed rule when you ask for it.

## A materialized view has both

```console runnable
$ $QQ -c "create materialized view ct_m as select kind, count(*) as n from ct_t group by kind with no data" ; echo "a materialized view with nothing in it yet"
a materialized view with nothing in it yet
```

```console runnable
$ $Q -c "select relkind, relnatts, relpages, relispopulated, relfilenode <> 0 as it_has_a_file from pg_class where relname = 'ct_m'"
 relkind | relnatts | relpages | relispopulated | it_has_a_file 
---------+----------+----------+----------------+---------------
 m       |        2 |        0 | f              | t
(1 row)
```

`relkind` is `m`, and this is the one relation kind that has a file but is allowed to be empty of meaning: `relispopulated` is false, which is what `with no data` did, and a select from it would be refused rather than return no rows.

```console runnable
$ $QQ -c "refresh materialized view ct_m" ; echo "filled"
filled
```

```console runnable
$ $Q -c "select relkind, relpages, reltuples, relispopulated from pg_class where relname = 'ct_m'"
 relkind | relpages | reltuples | relispopulated 
---------+----------+-----------+----------------
 m       |        0 |        -1 | t
(1 row)
```

```console runnable
$ $QQ -c "analyze ct_m" ; echo "and analyzed"
and analyzed
```

```console runnable
$ $Q -c "select relkind, relpages, reltuples, relispopulated from pg_class where relname = 'ct_m'"
 relkind | relpages | reltuples | relispopulated 
---------+----------+-----------+----------------
 m       |        1 |         1 | t
(1 row)
```

So a materialized view is a view's definition with a table's storage, and the numbers behave exactly like a table's: `refresh` filled it, `relispopulated` became true, and the page count and estimate stayed where they were until an `analyze` looked. The module on [[views]] is about when to reach for one.

## A sequence is a relation with one row

```console runnable
$ $QQ -c "create sequence ct_s start 5 increment 3" ; echo "a sequence of our own"
a sequence of our own
```

```console runnable
$ $Q -c "select relkind, relnatts, relpages, relpersistence from pg_class where relname = 'ct_s'"
 relkind | relnatts | relpages | relpersistence 
---------+----------+----------+----------------
 S       |        3 |        1 | p
(1 row)
```

```console runnable
$ $Q -c "select attnum, attname, atttypid::regtype as type from pg_attribute where attrelid = 'ct_s'::regclass and attnum > 0 order by attnum"
 attnum |  attname   |  type   
--------+------------+---------
      1 | last_value | bigint
      2 | log_cnt    | bigint
      3 | is_called  | boolean
(3 rows)
```

`relkind` is `S`, it has three columns and one page, and the three columns are a real row you can select.

```console runnable
$ $Q -c "select seqtypid::regtype as type, seqstart, seqincrement, seqmax, seqmin, seqcache, seqcycle from pg_sequence where seqrelid = 'ct_s'::regclass"
  type  | seqstart | seqincrement |       seqmax        | seqmin | seqcache | seqcycle 
--------+----------+--------------+---------------------+--------+----------+----------
 bigint |        5 |            3 | 9223372036854775807 |      1 |        1 | f
(1 row)
```

```console runnable
$ $Q -c "select last_value, log_cnt, is_called from ct_s"
 last_value | log_cnt | is_called 
------------+---------+-----------
          5 |       0 | f
(1 row)
```

The parameters are in `pg_sequence`, keyed by the sequence's own oid, and the state is in the one-row relation itself. `last_value` is 5 with `is_called` false, meaning the next value handed out is 5. The split is the same one as a column default: the definition is in a side catalogue, the moving part is in the relation.

## A composite type is a relation with no rows

```console runnable
$ $QQ -c "create type ct_c as (a int, b text)" ; echo "a composite type of two fields"
a composite type of two fields
```

```console runnable
$ $Q -c "select relname, relkind, relnatts, relfilenode = 0 as no_file, reltype::regtype as its_type, relam from pg_class where relname = 'ct_c'"
 relname | relkind | relnatts | no_file | its_type | relam 
---------+---------+----------+---------+----------+-------
 ct_c    | c       |        2 | t       | ct_c     |     0
(1 row)
```

```console runnable
$ $Q -c "select attnum, attname, atttypid::regtype as type, attisdropped from pg_attribute where attrelid = 'ct_c'::regclass and attnum > 0 order by attnum"
 attnum | attname |  type   | attisdropped 
--------+---------+---------+--------------
      1 | a       | integer | f
      2 | b       | text    | f
(2 rows)
```

```console runnable
$ $Q -c "select typname, typtype, typrelid = 'ct_c'::regclass as points_at_the_relation from pg_type where typname = 'ct_c'"
 typname | typtype | points_at_the_relation 
---------+---------+------------------------
 ct_c    | c       | t
(1 row)
```

`relkind` of `c` is a composite type, created by `create type` rather than `create table`, with no file, no access method and no rows, existing only so that its fields have somewhere to live. Every table has one of these as its row type, which is what the second reading of this lesson showed from the other side; this one has no table, and the module on [[extending-sql]] is about what you can do with it.

## A partitioned table has no file either

```console runnable
$ $QQ -c "create table ct_part (id int, region text, amount numeric) partition by list (region)" ; echo "a partitioned table"
a partitioned table
```

```console runnable
$ $QQ -c "create table ct_part_a partition of ct_part for values in ('north', 'south')" -c "create table ct_part_b partition of ct_part default" ; echo "and two partitions of it"
and two partitions of it
```

```console runnable
$ $Q -c "select relname, relkind, relfilenode <> 0 as it_has_a_file, relispartition, relhassubclass, relnatts from pg_class where relname like 'ct_part%' order by relname"
  relname  | relkind | it_has_a_file | relispartition | relhassubclass | relnatts 
-----------+---------+---------------+----------------+----------------+----------
 ct_part   | p       | f             | f              | t              |        3
 ct_part_a | r       | t             | t              | f              |        3
 ct_part_b | r       | t             | t              | f              |        3
(3 rows)
```

`relkind` of `p` is a partitioned table, and it has no file at all: every row lives in a partition. The two partitions are ordinary tables with `relispartition` set, and all three have the same `relnatts` because a partition has the parent's columns.

```console runnable
$ $Q -tAc "select c.relname, pg_get_expr(c.relpartbound, c.oid) from pg_class c where c.relname like 'ct_part_%' order by c.relname"
ct_part_a|FOR VALUES IN ('north', 'south')
ct_part_b|DEFAULT
```

```console runnable
$ $Q -c "select partstrat, partnatts, partattrs::text, partdefid <> 0 as there_is_a_default from pg_partitioned_table where partrelid = 'ct_part'::regclass"
 partstrat | partnatts | partattrs | there_is_a_default 
-----------+-----------+-----------+--------------------
 l         |         1 | 2         | t
(1 row)
```

```console runnable
$ $Q -tAc "select inhrelid::regclass::text, inhparent::regclass::text, inhseqno from pg_inherits where inhparent = 'ct_part'::regclass order by 1"
ct_part_a|ct_part|1
ct_part_b|ct_part|1
```

The bound is kept on the partition, as an expression you read back with `pg_get_expr`. The strategy is in `pg_partitioned_table`: `l` for list, one partitioning column, column number 2, and a default partition exists. The parent-child links are in `pg_inherits`, which is the same catalogue that records old-style inheritance, because partitioning was built on top of it.

## An index is a relation with a row of its own

```console runnable
$ $QQ -c "create index ct_t_name on ct_t (name)" ; echo "an index on the name column"
an index on the name column
```

```console runnable
$ $Q -c "select relkind, relnatts, relpages > 0 as it_has_pages, (select amname from pg_am where oid = relam) as access_method, relowner::regrole as owner, relhasindex from pg_class where relname = 'ct_t_name'"
 relkind | relnatts | it_has_pages | access_method |  owner  | relhasindex 
---------+----------+--------------+---------------+---------+-------------
 i       |        1 | t            | btree         | learner | f
(1 row)
```

`relkind` is `i`, it has one column, it has pages because it was built over three thousand rows, its access method is `btree`, and `relhasindex` is false because an index does not have indexes. An index is a relation: it has a name, an owner, a file and a size, and the module on [[indexes]] reads those sizes from here.

```console runnable
$ $Q -c "select indnatts, indnkeyatts, indisunique, indisprimary, indisexclusion, indimmediate, indisclustered, indisvalid, indisready, indislive, indisreplident from pg_index where indexrelid = 'ct_t_name'::regclass"
 indnatts | indnkeyatts | indisunique | indisprimary | indisexclusion | indimmediate | indisclustered | indisvalid | indisready | indislive | indisreplident 
----------+-------------+-------------+--------------+----------------+--------------+----------------+------------+------------+-----------+----------------
        1 |           1 | f           | f            | f              | t            | f              | t          | t          | t         | f
(1 row)
```

The index's own catalogue is `pg_index`, keyed by the index's oid, and this is where everything about it being an index lives. `indnatts` is the number of columns and `indnkeyatts` the number of them that are key columns, equal here. The flags say it is not unique, not a primary key, not an exclusion constraint, immediate rather than deferred, not clustered, and valid, ready and live, which are the three a failed or in-progress `create index concurrently` turns off one at a time.

```console runnable
$ $Q -tAc "select indkey::text as column_numbers, indcollation::text as collations, indoption::text as per_column_flags from pg_index where indexrelid = 'ct_t_name'::regclass"
2|100|0
```

Three arrays of one element each: the table column the index is on, the collation to use, and the per-column flags, which hold descending and nulls-first. They are arrays because an index can have several columns, and they are parallel arrays rather than rows in a side table, which is the older style of catalogue design and still how indexes are recorded.

```console runnable
$ $Q -tAc "select pg_get_indexdef('ct_t_name'::regclass)"
CREATE INDEX ct_t_name ON public.ct_t USING btree (name)
```

## Keys and payload

```console runnable
$ $QQ -c "create unique index ct_t_u on ct_t (id) include (name)" ; echo "a unique index with a payload column"
a unique index with a payload column
```

```console runnable
$ $Q -c "select indnatts, indnkeyatts, indisunique from pg_index where indexrelid = 'ct_t_u'::regclass"
 indnatts | indnkeyatts | indisunique 
----------+-------------+-------------
        2 |           1 | t
(1 row)
```

```console runnable
$ $Q -tAc "select attnum, attname, atttypid::regtype::text from pg_attribute where attrelid = 'ct_t_u'::regclass and attnum > 0 order by attnum"
1|id|integer
2|name|text
```

A unique index with an `include` column has two attributes and one key attribute, which is the only place that difference is recorded. The included column is in the index's own `pg_attribute` rows, because the index is a relation and its attributes are the columns stored in it. The module on [[the-other-index-types]] is about which access methods support that.

## A predicate and an expression

```console runnable
$ $QQ -c "create index ct_t_part on ct_t (id) where kind = 'plain'" ; echo "a partial index"
a partial index
```

```console runnable
$ $QQ -c "create index ct_t_lower on ct_t (lower(name))" ; echo "and an index on an expression"
and an index on an expression
```

```console runnable
$ $Q -tAc "select pg_get_expr(indpred, indrelid) as the_predicate from pg_index where indexrelid = 'ct_t_part'::regclass"
(kind = 'plain'::text)
```

```console runnable
$ $Q -tAc "select indkey::text as column_numbers, pg_get_expr(indexprs, indrelid) as the_expression from pg_index where indexrelid = 'ct_t_lower'::regclass"
0|lower(name)
```

```console runnable
$ $Q -tAc "select attname, atttypid::regtype::text, attnum from pg_attribute where attrelid = 'ct_t_lower'::regclass and attnum > 0"
lower|text|1
```

Two more parsed trees, read back the same way. A partial index keeps its `where` clause in `indpred`; an expression index has a zero in `indkey` where a column number would be, meaning the value does not come from a column, and the expression is the next entry in `indexprs`. The index's own attribute is called `lower`, after the function, because the index stores the result rather than the input.

## A primary key is two objects

```console runnable
$ $Q -c "select conname, contype, conkey::text, conindid = 'ct_t_pkey'::regclass as names_the_index, condeferrable from pg_constraint where conrelid = 'ct_t'::regclass order by conname"
      conname       | contype | conkey | names_the_index | condeferrable 
--------------------+---------+--------+-----------------+---------------
 ct_t_id_not_null   | n       | {1}    | f               | f
 ct_t_kind_not_null | n       | {7}    | f               | f
 ct_t_name_not_null | n       | {2}    | f               | f
 ct_t_pkey          | p       | {1}    | t               | f
(4 rows)
```

Four constraint rows for this table, and only one of them has an index. `contype` of `p` is the primary key, whose `conindid` is the index the server built for it, so a primary key is a constraint row and an index row that point at each other. The other three have `contype` of `n`: since version 17 a not-null constraint is a `pg_constraint` row as well as a flag on the column, which is what makes it possible to name one and to drop it by name. The module on [[constraints]] is about the rest of them.

## Persistence

```console runnable
$ $QQ -c "create unlogged table ct_log (id int) with (autovacuum_enabled = false)" ; echo "an unlogged table with autovacuum turned off for it"
an unlogged table with autovacuum turned off for it
```

```console runnable
$ $Q -c "create temp table ct_tmp (id int)" -c "select relname, relpersistence, relkind, relnamespace::regnamespace::text like 'pg_temp%' as in_a_temp_schema from pg_class where relname in ('ct_t', 'ct_log', 'ct_tmp') order by relname" -c "select pg_relation_filepath('ct_tmp') like 'base/%' as it_has_a_file_while_the_session_lasts"
CREATE TABLE
 relname | relpersistence | relkind | in_a_temp_schema 
---------+----------------+---------+------------------
 ct_log  | u              | r       | f
 ct_t    | p              | r       | f
 ct_tmp  | t              | r       | t
(3 rows)

 it_has_a_file_while_the_session_lasts 
---------------------------------------
 t
(1 row)
```

Three letters in one column: `p` is permanent, `u` is unlogged, which means the table is not written to the write-ahead log and is emptied after a crash, and `t` is temporary. A temporary table is in a per-session schema with a name like `pg_temp_3`, and it has a file for as long as the session lasts.

```console runnable
$ $Q -tAc "select count(*) as rows_for_it_in_the_next_session from pg_class where relname = 'ct_tmp'"
0
```

The next session does not see it at all. That is the one case where a `pg_class` row is private: temporary relations are in the catalogue, in a schema only one backend reads, and they are removed when the session ends. A long-lived connection pool that creates temporary tables leaves rows in `pg_class` for as long as its connections live, which is a real cause of catalogue bloat.

## Every kind at once

```console runnable
$ $Q -c "select relkind, count(*) from pg_class where relname like 'ct%' or oid = (select reltoastrelid from pg_class where relname = 'ct_t') group by relkind order by relkind"
 relkind | count 
---------+-------
 S       |     2
 c       |     1
 i       |     5
 m       |     1
 p       |     1
 r       |     5
 t       |     1
 v       |     1
(8 rows)
```

Eight letters, from one lesson's worth of objects: two sequences (the one we made and the one behind the identity column), one composite type, five indexes, one materialized view, one partitioned table, five ordinary tables and one toast table. There are two more letters this lesson has already shown, `v` for a view and `I` for a partitioned index.

```console runnable
$ $Q -c "select relkind, count(*) from pg_class where relnamespace = 'pg_catalog'::regnamespace group by relkind order by relkind"
 relkind | count 
---------+-------
 i       |   124
 r       |    64
 v       |    80
(3 rows)
```

And the server's own schema is the same three kinds you would expect: tables, indexes and views, with no sequences and no partitions anywhere in it.

```console runnable
$ $Q -tAc "select count(*) as rows_in_pg_class from pg_class where relname like 'ct_t%' or oid = (select reltoastrelid from pg_class where relname = 'ct_t')"
7
```

```console runnable
$ $Q -tAc "select count(*) as rows_in_pg_attribute from pg_attribute where attrelid in (select oid from pg_class where relname like 'ct_t%')"
20
```

Seven rows in `pg_class` and twenty in `pg_attribute` for the objects whose names start with the name of one table. That is the arithmetic of the catalogue: a schema is not a list of tables, it is several rows per object, and every tool that reads it joins at least these two.

## The options are a text array

```console runnable
$ $Q -c "select relname, reloptions from pg_class where relname in ('ct_t', 'ct_log') order by relname"
 relname |         reloptions         
---------+----------------------------
 ct_log  | {autovacuum_enabled=false}
 ct_t    | {autovacuum_enabled=false}
(2 rows)
```

`reloptions` is a text array of `name=value` strings, not a column per option, which is how the server can add a storage parameter without changing the shape of `pg_class`.

```console runnable
$ $QQ -c "alter table ct_t set (fillfactor = 70, autovacuum_vacuum_scale_factor = 0.05)" ; echo "two storage options set"
two storage options set
```

```console runnable
$ $Q -c "select relname, reloptions from pg_class where relname = 'ct_t'"
 relname |                                  reloptions                                  
---------+------------------------------------------------------------------------------
 ct_t    | {autovacuum_enabled=false,fillfactor=70,autovacuum_vacuum_scale_factor=0.05}
(1 row)
```

```console runnable
$ $QQ -c "alter table ct_t reset (fillfactor)" ; echo "and one of them reset"
and one of them reset
```

```console runnable
$ $Q -tAc "select array_length(reloptions, 1) as how_many_options from pg_class where relname = 'ct_t'"
2
```

Set appends, reset removes, and what you read back is whatever is currently set with no sign of the defaults. There is no way to ask this column what the effective fillfactor is: an option that is not in the array is the server's default, and the module on [[configuration]] is about where those come from.

## Privileges live in the row too

```console runnable
$ $Q -tAc "select relacl is null as nothing_granted_yet from pg_class where relname = 'ct_t'"
t
```

```console runnable
$ $QQ -c "create role ct_reader login password 'labpass'" > /dev/null 2>&1 ; echo "a role with no privileges of its own"
a role with no privileges of its own
```

```console runnable
$ $QQ -c "grant select on ct_t to ct_reader" ; echo "select on the table"
select on the table
```

```console runnable
$ $Q -tAc "select unnest(relacl)::text from pg_class where relname = 'ct_t'"
learner=arwdDxtm/learner
ct_reader=r/learner
```

`relacl` is null until the first grant, and then it is an array of access control entries, each of them `grantee=privileges/grantor`. The owner's own entry appeared at the same time, because the array has to be complete once it exists: a null `relacl` means the default privileges apply, and the default is that the owner has everything.

```console runnable
$ $QQ -c "grant update (name) on ct_t to ct_reader" ; echo "and update on one column of it"
and update on one column of it
```

```console runnable
$ $Q -c "select attname, unnest(attacl)::text as one_entry from pg_attribute where attrelid = 'ct_t'::regclass and attacl is not null"
 attname |      one_entry      
---------+---------------------
 name    | ct_reader=w/learner
(1 row)
```

A column-level grant is in `pg_attribute`, in `attacl`, in exactly the same format. That is the whole of column-level privileges: a second array in a second catalogue, checked after the table-level one.

```console runnable
$ $Q -tAc "select has_table_privilege('ct_reader', 'ct_t', 'select') as may_read, has_column_privilege('ct_reader', 'ct_t', 'name', 'update') as may_write_one_column, has_column_privilege('ct_reader', 'ct_t', 'note', 'update') as and_not_another"
t|t|f
```

Reading those arrays by hand is not how you answer a question about privileges. The `has_*_privilege` functions take the role, the object and the privilege and give you a boolean that accounts for role membership, inherited grants and the public pseudo-role, none of which is visible in the array. The module on [[roles-and-security]] is about the rest of them.

## An index on a partitioned table

```console runnable
$ $QQ -c "create index ct_part_region on ct_part (region)" ; echo "an index on the partitioned table"
an index on the partitioned table
```

```console runnable
$ $Q -c "select relname, relkind, relfilenode = 0 as no_file_of_its_own, relispartition from pg_class where relname like 'ct_part%' and relkind in ('i', 'I') order by relname"
       relname        | relkind | no_file_of_its_own | relispartition 
----------------------+---------+--------------------+----------------
 ct_part_a_region_idx | i       | f                  | t
 ct_part_b_region_idx | i       | f                  | t
 ct_part_region       | I       | t                  | f
(3 rows)
```

`relkind` of `I` is a partitioned index: it has no file of its own, and the two real indexes under it are ordinary `i` relations on the partitions, created automatically and marked `relispartition`.

```console runnable
$ $Q -tAc "select c.relname, i.indisvalid, i.indisready, (select p.relname from pg_class p where p.oid = i.indrelid) as on_which_table from pg_class c join pg_index i on i.indexrelid = c.oid where c.relname like '%region%' order by c.relname"
ct_part_a_region_idx|t|t|ct_part_a
ct_part_b_region_idx|t|t|ct_part_b
ct_part_region|t|t|ct_part
```

```console runnable
$ $Q -tAc "select inhrelid::regclass::text as child_index, inhparent::regclass::text as parent_index from pg_inherits where inhparent = 'ct_part_region'::regclass order by 1"
ct_part_a_region_idx|ct_part_region
ct_part_b_region_idx|ct_part_region
```

All three are valid, each real index is on its own partition, and `pg_inherits` records the two children of the parent index. An index on a partitioned table is not one index; it is a declaration plus one index per partition, and `indisvalid` on the parent is false until every child exists, which is what you watch during a concurrent build.

## What a catalogue of its own looks like

```console runnable
$ $Q -c "select relname, relkind, relisshared, relpersistence, relfilenode = 0 as mapped, relhasindex from pg_class where relname in ('pg_class', 'pg_attribute', 'pg_database', 'pg_authid', 'pg_description') order by relname"
    relname     | relkind | relisshared | relpersistence | mapped | relhasindex 
----------------+---------+-------------+----------------+--------+-------------
 pg_attribute   | r       | f           | p              | t      | t
 pg_authid      | r       | t           | p              | t      | t
 pg_class       | r       | f           | p              | t      | t
 pg_database    | r       | t           | p              | t      | t
 pg_description | r       | f           | p              | f      | t
(5 rows)
```

Two of those five rows are shared: `pg_database` and `pg_authid` have one copy for the whole cluster rather than one per database, which is why a role is a cluster-wide object and a table is not. Four of the five are mapped, with no filenode in the row. All of them are ordinary tables with indexes.

```console runnable
$ $Q -tAc "select c.relname as index_name, pg_get_indexdef(c.oid) from pg_class c join pg_index i on i.indexrelid = c.oid where i.indrelid = 'pg_attribute'::regclass order by 1"
pg_attribute_relid_attnam_index|CREATE UNIQUE INDEX pg_attribute_relid_attnam_index ON pg_catalog.pg_attribute USING btree (attrelid, attname)
pg_attribute_relid_attnum_index|CREATE UNIQUE INDEX pg_attribute_relid_attnum_index ON pg_catalog.pg_attribute USING btree (attrelid, attnum)
```

The two indexes on `pg_attribute` are the two ways the server looks a column up: by table and name, and by table and number. Every catalogue has indexes like these, declared in the source tree beside the table, and the lesson on how a catalogue is declared, at the end of this module, is about where they come from.

```console runnable
$ $Q -tAc "select count(*) as relations_in_pg_catalog from pg_class where relnamespace = 'pg_catalog'::regnamespace"
268
```

Two hundred and sixty-eight relations in `pg_catalog`, which is what a running server needs to describe itself.

## The catalogue is not yours to write

```console runnable
$ PGPASSWORD=labpass psql -w -X -h 127.0.0.1 -U ct_reader -d learner -c "update pg_class set relname = 'nope' where relname = 'ct_t'" 2>&1 | head -2
ERROR:  permission denied for table pg_class
```

```console runnable
$ PGPASSWORD=labpass psql -w -X -h 127.0.0.1 -U ct_reader -d learner -tAc "select count(*) as but_it_may_be_read from pg_class where relname = 'ct_t'" 2>&1 | head -2
1
```

A role with `select` on our table may read `pg_class` and may not write it. Reading the catalogue needs no privilege at all: every role can see every row of `pg_class`, including the names of tables it cannot read, which is worth knowing before you put anything secret in an object name.

```console runnable
$ $Q -c "alter table pg_class add column mine int" 2>&1 | head -2
ERROR:  permission denied: "pg_class" is a system catalog
```

```console runnable
$ $Q -c "alter table pg_attribute drop column attndims" 2>&1 | head -2
ERROR:  permission denied: "pg_attribute" is a system catalog
```

Even the superuser is refused, and the refusal is about the object rather than the role: a system catalogue is not something `alter table` will touch.

```console runnable
$ $Q -tAc "show allow_system_table_mods"
off
```

There is a setting that allows it, it is off, and turning it on is how a cluster gets destroyed. The way to change a catalogue is a new major version of the server, which the lesson on how a catalogue is declared comes back to.

## The two numbers that name a column

```console runnable
$ $Q -tAc "select pg_get_indexdef('pg_attribute_relid_attnum_index'::regclass)"
CREATE UNIQUE INDEX pg_attribute_relid_attnum_index ON pg_catalog.pg_attribute USING btree (attrelid, attnum)
```

```console runnable
$ $Q -tAc "select indisunique, indisprimary, indnatts from pg_index where indexrelid = 'pg_attribute_relid_attnum_index'::regclass"
t|t|2
```

The second index on `pg_attribute` is the primary key, on the table's oid and the column's number, and that pair is the identity of a column everywhere in the server. A trigger that fires on a column, a privilege granted on a column, a statistics row, an index definition: all of them record the table oid and the small integer, never the name.

```console runnable
$ $Q -c "select attrelid::regclass as which_table, attnum, attname from pg_attribute where attnum = 2 and attrelid in ('ct_t'::regclass, 'ct_c'::regclass, 'ct_s'::regclass) order by attrelid::regclass::text"
 which_table | attnum | attname 
-------------+--------+---------
 ct_c        |      2 | b
 ct_s        |      2 | log_cnt
 ct_t        |      2 | name
(3 rows)
```

Column 2 of three different relations, three different names. The number is only meaningful with the table, which is why every query against `pg_attribute` in this lesson starts with `attrelid =`.

## The flags a statement sets

```console runnable
$ $Q -c "select relchecks, relhastriggers, relhassubclass, relrowsecurity, relforcerowsecurity from pg_class where relname = 'ct_t'"
 relchecks | relhastriggers | relhassubclass | relrowsecurity | relforcerowsecurity 
-----------+----------------+----------------+----------------+---------------------
         0 | f              | f              | f              | f
(1 row)
```

```console runnable
$ $QQ -c "alter table ct_t add constraint ct_t_price_positive check (price is null or price >= 0)" ; echo "a check constraint"
a check constraint
```

```console runnable
$ $QQ -c 'create function ct_trg() returns trigger language plpgsql as $q$ begin return new; end $q$' ; echo "a trigger function"
a trigger function
```

```console runnable
$ $QQ -c "create trigger ct_t_before before insert on ct_t for each row execute function ct_trg()" ; echo "a trigger that calls it"
a trigger that calls it
```

```console runnable
$ $QQ -c "alter table ct_t enable row level security" ; echo "and row level security turned on"
and row level security turned on
```

```console runnable
$ $Q -c "select relchecks, relhastriggers, relhassubclass, relrowsecurity, relforcerowsecurity from pg_class where relname = 'ct_t'"
 relchecks | relhastriggers | relhassubclass | relrowsecurity | relforcerowsecurity 
-----------+----------------+----------------+----------------+---------------------
         1 | t              | f              | t              | f
(1 row)
```

Four statements, four changes in one row. `relchecks` went to one, `relhastriggers` and `relrowsecurity` became true, and `relforcerowsecurity` is still false because that is the separate `force` form. These flags are a shortcut: the server keeps them so that a statement on the table can skip looking in `pg_constraint` and `pg_trigger` when there is nothing there.

```console runnable
$ $Q -c "select conname, contype, pg_get_constraintdef(oid) as what_it_says from pg_constraint where conrelid = 'ct_t'::regclass and contype = 'c'"
       conname       | contype |                     what_it_says                     
---------------------+---------+------------------------------------------------------
 ct_t_price_positive | c       | CHECK (((price IS NULL) OR (price >= (0)::numeric)))
(1 row)
```

```console runnable
$ $Q -tAc "select tgname, tgtype, tgenabled from pg_trigger where tgrelid = 'ct_t'::regclass and not tgisinternal"
ct_t_before|7|O
```

The real rows are in those two catalogues, with the definitions read back the same way as everything else. The module on [[triggers]] is about `tgtype`, which is a bit mask of when the trigger fires.

## And the flags it does not clear

```console runnable
$ $QQ -c "drop trigger ct_t_before on ct_t" ; echo "the trigger dropped"
the trigger dropped
```

```console runnable
$ $Q -c "select relchecks, relhastriggers from pg_class where relname = 'ct_t'"
 relchecks | relhastriggers 
-----------+----------------
         1 | t
(1 row)
```

```console runnable
$ $QQ -c "alter table ct_t drop constraint ct_t_price_positive" ; echo "the constraint dropped"
the constraint dropped
```

```console runnable
$ $Q -c "select relchecks, relhastriggers from pg_class where relname = 'ct_t'"
 relchecks | relhastriggers 
-----------+----------------
         0 | t
(1 row)
```

```console runnable
$ $QQ -c "alter table ct_t disable row level security" ; echo "and row level security turned off again"
and row level security turned off again
```

`relchecks` went back to zero when the constraint was dropped, and `relhastriggers` stayed true after the only trigger was dropped. Both behaviours are correct. The count has to be right because the server uses it as a count; the boolean is allowed to be pessimistic, because its only job is to let a statement skip a lookup that would find nothing, and clearing it would mean checking whether any other trigger remains. A true `relhastriggers` means there may be triggers, and `relhassubclass` is the same kind of promise.

## Inheritance sets one of them

```console runnable
$ $QQ -c "create table ct_child () inherits (ct_t)" ; echo "a child table that inherits everything"
a child table that inherits everything
```

```console runnable
$ $Q -c "select relname, relhassubclass, relispartition, relnatts from pg_class where relname in ('ct_t', 'ct_child') order by relname"
 relname  | relhassubclass | relispartition | relnatts 
----------+----------------+----------------+----------
 ct_child | f              | f              |        7
 ct_t     | t              | f              |        8
(2 rows)
```

The parent's `relhassubclass` is true, and the child has seven columns where the parent has eight, because a child does not inherit a dropped column: there is nothing on disk to line up with, so the numbering is compacted.

```console runnable
$ $Q -tAc "select inhrelid::regclass::text as child, inhparent::regclass::text as parent, inhseqno from pg_inherits where inhparent = 'ct_t'::regclass"
ct_child|ct_t|1
```

```console runnable
$ $Q -c "select attname, attnum, attinhcount, attislocal from pg_attribute where attrelid = 'ct_child'::regclass and attnum > 0 and not attisdropped order by attnum"
 attname | attnum | attinhcount | attislocal 
---------+--------+-------------+------------
 id      |      1 |           1 | f
 name    |      2 |           1 | f
 tags    |      3 |           1 | f
 made_on |      4 |           1 | f
 note    |      5 |           1 | f
 kind    |      6 |           1 | f
 price   |      7 |           1 | f
(7 rows)
```

`attinhcount` is the number of parents a column came from and `attislocal` says whether it was declared on this table, and those two together are what a `drop column` on the parent uses to decide whether the child's column goes too. The module on [[modelling]] is about when inheritance is worth it at all.

```console runnable
$ $QQ -c "drop table ct_child" ; echo "the child dropped"
the child dropped
```

```console runnable
$ $Q -tAc "select relhassubclass as still_set_after_the_child_is_gone from pg_class where relname = 'ct_t'"
t
```

And the flag stays set after the only child is gone, for the same reason as the trigger flag.

## Where the file is

```console runnable
$ $Q -tAc "select pg_relation_filepath('ct_t') like 'base/%' as under_the_database_directory"
t
```

```console runnable
$ $Q -tAc "select pg_relation_filepath('pg_authid') like 'global/%' as a_shared_catalogue_is_elsewhere"
t
```

```console runnable
$ $Q -tAc "select pg_relation_filepath('pg_class') like 'base/%' as a_mapped_one_still_has_a_file, (select relfilenode from pg_class where relname = 'pg_class') = 0 as though_the_row_says_nothing"
t|t
```

```console runnable
$ $Q -tAc "select pg_relation_filepath('ct_log') like 'base/%' as the_unlogged_table_has_one"
t
```

Four paths. An ordinary relation is under `base` and the database oid; a shared catalogue is under `global`, because it belongs to the cluster; a mapped catalogue still resolves to a path even though its row says it has no filenode, because the server looks the filenode up in the map file instead; and an unlogged table has a file like any other.

```console runnable
$ $Q -tAc "select count(*) as files_for_the_unlogged_table from pg_ls_dir('base/' || (select oid from pg_database where datname = 'learner')) f where f like (select relfilenode from pg_class where relname = 'ct_log')::text || '%'"
2
```

```console runnable
$ $Q -tAc "select count(*) as files_for_the_logged_one from pg_ls_dir('base/' || (select oid from pg_database where datname = 'learner')) f where f like (select relfilenode from pg_class where relname = 'ct_t')::text || '%'"
1
```

The unlogged table has two files and the logged one has one. The second is the init fork: a copy of the empty relation that the server copies over the real file after a crash, which is how an unlogged table is emptied rather than recovered. The module on [[durability-and-recovery]] is about the rest of that.

```console runnable
$ $Q -tAc "select pg_relation_filepath('ct_v') is null as a_view_has_no_file"
t
```

And a view has no path at all, which is the same answer as its zero filenode from the other side.

## The numbers that are built in

```console runnable
$ $Q -tAc "select max(oid) < 16384 as every_catalogue_oid_is_below_the_line from pg_class where relnamespace = 'pg_catalog'::regnamespace"
t
```

```console runnable
$ $Q -tAc "select min(oid) >= 16384 as and_ours_is_above_it from pg_class where relname like 'ct_%'"
t
```

Everything the server was built with has an oid below 16384, and everything anybody creates afterwards is above it. That line is how a dump knows what not to dump, how a `drop` knows what it may not drop, and how you tell a built-in object from one of yours in a query.

```console runnable
$ $Q -tAc "select 'pg_class'::regclass::oid as the_number_pg_class_has_had_since_1996"
1259
```

```console runnable
$ $Q -tAc "select 'pg_attribute'::regclass::oid as and_pg_attribute"
1249
```

Those two numbers are in the server's source tree as constants, and they do not change between versions, because C code refers to `pg_class` by number. That is one of the reasons a catalogue change needs a new major version rather than an upgrade in place.

## The freeze horizon in the row

```console runnable
$ $Q -tAc "select relfrozenxid <> '0'::xid as a_table_has_one, relminmxid <> '0'::xid as and_a_multixact_one from pg_class where relname = 'ct_t'"
t|t
```

```console runnable
$ $Q -tAc "select relfrozenxid = '0'::xid as a_view_has_neither, relminmxid = '0'::xid from pg_class where relname = 'ct_v'"
t|t
```

```console runnable
$ $Q -tAc "select age(relfrozenxid) > 0 as it_is_behind_the_present from pg_class where relname = 'ct_t'"
t
```

`relfrozenxid` is the transaction id before which every row in this table is known to be frozen, and `relminmxid` is the same for multixacts. They are in `pg_class` because the horizon is per relation: autovacuum reads these columns across the whole cluster to decide what to vacuum next, and the module on [[mvcc-and-vacuum]] is about what happens when they fall too far behind. A view has zero in both, because there is nothing to freeze.

## A table with nothing to toast

```console runnable
$ $QQ -c "create table ct_small (a int, b bigint, c date, d boolean) with (autovacuum_enabled = false)" ; echo "four columns, none of them of variable length"
four columns, none of them of variable length
```

```console runnable
$ $Q -c "select relname, reltoastrelid = 0 as no_toast_table, relnatts from pg_class where relname in ('ct_small', 'ct_t') order by relname"
 relname  | no_toast_table | relnatts 
----------+----------------+----------
 ct_small | t              |        4
 ct_t     | f              |        8
(2 rows)
```

A table of four fixed-width columns has no toast table at all: `reltoastrelid` is zero. The server creates one only when some column could need it, which means a text or array or numeric or any variable-length type.

```console runnable
$ $Q -c "select regexp_replace(relname, '[0-9]+', 'NNNNN') as the_name, relkind, relnatts, relam::text, relpages from pg_class where oid = (select reltoastrelid from pg_class where relname = 'ct_t')"
    the_name    | relkind | relnatts | relam | relpages 
----------------+---------+----------+-------+----------
 pg_toast_NNNNN | t       |        3 | 2     |        0
(1 row)
```

```console runnable
$ $Q -tAc "select attnum, attname, atttypid::regtype::text, attlen from pg_attribute where attrelid = (select reltoastrelid from pg_class where relname = 'ct_t') and attnum > 0 order by attnum"
1|chunk_id|oid|4
2|chunk_seq|integer|4
3|chunk_data|bytea|-1
```

The toast table's three columns are the whole of the toast design: an oid identifying the value, a sequence number for the chunk, and the bytes. The name holds the oid of the table it belongs to, which is masked here because it differs from one run to the next. Its access method is a number rather than a name because it was asked for as a number, and it has no pages because nothing in our table is big enough to have been moved out of line.

```console runnable
$ $QQ -c "drop table ct_small" ; echo "that one dropped again"
that one dropped again
```

## What it costs to describe itself

```console runnable
$ $Q -tAc "select count(*) as tables_in_pg_catalog from pg_class where relnamespace = 'pg_catalog'::regnamespace and relkind = 'r'"
64
```

```console runnable
$ $Q -tAc "select count(*) as columns_they_have_between_them from pg_attribute where attrelid in (select oid from pg_class where relnamespace = 'pg_catalog'::regnamespace and relkind = 'r') and attnum > 0"
601
```

```console runnable
$ $Q -tAc "select count(*) as and_the_negative_rows_for_them from pg_attribute where attrelid in (select oid from pg_class where relnamespace = 'pg_catalog'::regnamespace and relkind = 'r') and attnum < 0"
384
```

```console runnable
$ $Q -c "select relname, relnatts from pg_class where relnamespace = 'pg_catalog'::regnamespace and relkind = 'r' order by relnatts desc limit 3"
   relname    | relnatts 
--------------+----------
 pg_class     |       34
 pg_type      |       32
 pg_statistic |       31
(3 rows)
```

Sixty-four catalogue tables, six hundred and one declared columns between them, and three hundred and eighty-four rows for their system columns. `pg_class` is the widest of them at thirty-four columns, which is what this lesson has been reading, and the next two are `pg_type` and `pg_statistic`.

## The schema is what the name is resolved against

```console runnable
$ $QQ -c "create schema ct_other" -c "create table ct_other.ct_t (id int)" ; echo "a second schema with a table of the same name in it"
a second schema with a table of the same name in it
```

```console runnable
$ $Q -tAc "select count(*) as tables_called_ct_t from pg_class where relname = 'ct_t' and relkind = 'r'"
2
```

```console runnable
$ $Q -tAc "select relnamespace::regnamespace::text as schema, oid = 'ct_t'::regclass as this_is_the_one_the_name_finds from pg_class where relname = 'ct_t' and relkind = 'r' order by schema"
ct_other|f
public|t
```

```console runnable
$ $Q -tAc "show search_path"
"$user", public
```

```console runnable
$ $Q -tAc "select count(*) as and_only_one_is_visible from pg_class where relname = 'ct_t' and relkind = 'r' and pg_table_is_visible(oid)"
1
```

Two tables with the same name, one row each, and `pg_class` is perfectly happy with that because its uniqueness is on the schema and the name together. Which one a bare `ct_t` means depends on `search_path`, `pg_table_is_visible` is the function that answers it, and a query against `relname` with no namespace predicate is the single commonest bug in catalogue queries: it finds both.

## The same table in MySQL

```console runnable
$ mysql learner -e "drop table if exists ct_t" > /dev/null 2>&1 ; echo "nothing of ours in the other engine"
nothing of ours in the other engine
```

```console runnable
$ mysql learner -e "create table ct_t (id int primary key, name varchar(60) not null, price decimal(10,2), made_on date default (current_date), note text)"
```

```console runnable
$ mysql learner -e "select table_name, table_type, engine, row_format, table_collation from information_schema.tables where table_schema = 'learner' and table_name = 'ct_t'"
TABLE_NAME	TABLE_TYPE	ENGINE	ROW_FORMAT	TABLE_COLLATION
ct_t	BASE TABLE	InnoDB	Dynamic	utf8mb4_0900_ai_ci
```

The nearest thing that engine gives you is `information_schema`, which is the standard's view of a schema rather than the server's own. You get the engine, the row format and the collation, which are real facts about the table, and you get them as a view over a data dictionary you are not allowed to query directly.

```console runnable
$ mysql learner -e "select column_name, ordinal_position, data_type, column_type, is_nullable, column_default, extra, numeric_precision, numeric_scale, character_maximum_length from information_schema.columns where table_schema = 'learner' and table_name = 'ct_t' order by ordinal_position"
COLUMN_NAME	ORDINAL_POSITION	DATA_TYPE	COLUMN_TYPE	IS_NULLABLE	COLUMN_DEFAULT	EXTRA	NUMERIC_PRECISION	NUMERIC_SCALE	CHARACTER_MAXIMUM_LENGTH
id	1	int	int	NO	NULL		10	0	NULL
name	2	varchar	varchar(60)	NO	NULL		NULL	NULL	60
price	3	decimal	decimal(10,2)	YES	NULL		10	2	NULL
made_on	4	date	date	YES	curdate()	DEFAULT_GENERATED	NULL	NULL	NULL
note	5	text	text	YES	NULL		NULL	NULL	65535
```

The columns come back with the standard's names and one extra convenience: `column_type` is the text that was written, where `data_type` is the type alone, so there is no modifier to decode. `extra` is where that engine puts everything the standard has no column for, and a default of `curdate()` is flagged there as `DEFAULT_GENERATED`.

```console runnable
$ mysql learner -e "select name from mysql.tables where name = 'ct_t'" 2>&1 | head -2
ERROR 3554 (HY000) at line 1: Access to data dictionary table 'mysql.tables' is rejected.
```

```console runnable
$ mysql learner -e "select count(*) as tables_in_the_dictionary from mysql.tables" 2>&1 | head -2
ERROR 3554 (HY000) at line 1: Access to data dictionary table 'mysql.tables' is rejected.
```

The dictionary tables themselves are refused by name, to every account, including the one that owns the server. Since version 8 that engine keeps its dictionary in InnoDB tables inside the `mysql` schema and does not let SQL read them, on the grounds that their shape is an implementation detail; what you are given instead is the `information_schema` views over them. The module on [[other-engines]] is about what that costs you.

There is one window into the storage engine's own idea of the table.

```console runnable
$ mysql learner -e "select table_id > 0 as it_has_an_id, name, n_cols, flag, row_format, space_type from information_schema.innodb_tables where name = 'learner/ct_t'"
it_has_an_id	name	n_cols	flag	row_format	space_type
1	learner/ct_t	8	33	Dynamic	Single
```

Eight columns where we declared five. The three extra are InnoDB's hidden columns: the row id, the transaction id and the rollback pointer, which are the same job as our `ctid`, `xmin` and `xmax`, and the count is the only place this build will show them to you.

```console runnable
$ mysql learner -e "select name, pos, mtype, prtype, len, has_default, default_value is null as no_default from information_schema.innodb_columns where table_id = (select table_id from information_schema.innodb_tables where name = 'learner/ct_t') order by pos"
name	pos	mtype	prtype	len	has_default	no_default
id	0	6	1283	4	0	1
name	1	12	16711951	240	0	1
price	2	3	525558	5	0	1
made_on	3	6	1034	3	0	1
note	4	5	16711932	10	0	1
```

The column list is the one the storage engine keeps, with its own types as numbers rather than names and the lengths in bytes, which is as close as that engine comes to `pg_attribute`. Note the positions: they start at zero, and the hidden columns are not in this view at all.

```console runnable
$ mysql learner -e "alter table ct_t drop column price"
```

```console runnable
$ mysql learner -e "select column_name, ordinal_position, data_type from information_schema.columns where table_schema = 'learner' and table_name = 'ct_t' order by ordinal_position"
COLUMN_NAME	ORDINAL_POSITION	DATA_TYPE
id	1	int
name	2	varchar
made_on	3	date
note	4	text
```

```console runnable
$ mysql learner -e "alter table ct_t add column price decimal(10,2)"
```

```console runnable
$ mysql learner -e "select column_name, ordinal_position from information_schema.columns where table_schema = 'learner' and table_name = 'ct_t' order by ordinal_position"
COLUMN_NAME	ORDINAL_POSITION
id	1
name	2
made_on	3
note	4
price	5
```

```console runnable
$ mysql learner -e "select name, pos from information_schema.innodb_columns where table_id = (select table_id from information_schema.innodb_tables where name = 'learner/ct_t') order by pos"
name	pos
id	0
name	1
made_on	2
note	3
price	4
```

This is the real difference. Dropping a column renumbered the ones after it, in the standard view and in the storage engine both, and adding one put it at the end with the numbering compacted. There is no dropped-column placeholder and no number that is kept out of use, because the `alter table` rebuilt the table rather than writing a flag; that engine's instant-add is the exception rather than the rule, and the price of the simpler catalogue is paid in rewrites.

```console runnable
$ mysql learner -e "drop table if exists ct_g" > /dev/null 2>&1 ; echo "and nothing of ours called ct_g either"
and nothing of ours called ct_g either
```

```console runnable
$ mysql learner -e "create table ct_g (id int auto_increment primary key, w int, h int, area int generated always as (w * h) stored)"
```

```console runnable
$ mysql learner -e "select column_name, column_type, extra, generation_expression from information_schema.columns where table_schema = 'learner' and table_name = 'ct_g' order by ordinal_position"
COLUMN_NAME	COLUMN_TYPE	EXTRA	GENERATION_EXPRESSION
id	int	auto_increment	
w	int		
h	int		
area	int	STORED GENERATED	(`w` * `h`)
```

Generated and auto-increment columns are recorded in `extra` and `generation_expression` rather than in columns of their own, which is the pattern throughout: one text column holds whatever the standard did not anticipate.

## And in SQLite

```console runnable
$ rm -f ct.db ; echo "a fresh file"
a fresh file
```

```console runnable
$ sqlite3 ct.db "create table ct_t (id integer primary key, name text not null, price real, made_on text default current_date, note text)"
```

```console runnable
$ sqlite3 ct.db "create index ct_t_name on ct_t (name)"
```

```console runnable
$ sqlite3 -table ct.db "select type, name, tbl_name, rootpage from sqlite_schema order by rootpage"
+-------+-----------+----------+----------+
| type  |   name    | tbl_name | rootpage |
+-------+-----------+----------+----------+
| table | ct_t      | ct_t     | 2        |
| index | ct_t_name | ct_t     | 3        |
+-------+-----------+----------+----------+
```

That is the whole catalogue: one table called `sqlite_schema` with five columns, holding one row per table, index, view and trigger. `rootpage` is the page the object starts at, which is this engine's entire answer to where a relation lives.

```console runnable
$ sqlite3 ct.db "select sql from sqlite_schema where name = 'ct_t'"
CREATE TABLE ct_t (id integer primary key, name text not null, price real, made_on text default current_date, note text)
```

And the definition is the text you typed, stored verbatim. There is no parsed form, no column table and no type oids: when the engine opens the file it reads these strings and parses them. That is why a `create table` statement comes back exactly as written, down to the spacing, and why there is nothing in this engine like `pg_attribute`.

```console runnable
$ sqlite3 -table ct.db "pragma table_info(ct_t)"
+-----+---------+---------+---------+--------------+----+
| cid |  name   |  type   | notnull |  dflt_value  | pk |
+-----+---------+---------+---------+--------------+----+
| 0   | id      | INTEGER | 0       |              | 1  |
| 1   | name    | TEXT    | 1       |              | 0  |
| 2   | price   | REAL    | 0       |              | 0  |
| 3   | made_on | TEXT    | 0       | current_date | 0  |
| 4   | note    | TEXT    | 0       |              | 0  |
+-----+---------+---------+---------+--------------+----+
```

The column list is produced by a pragma rather than stored, by parsing that text. `cid` is the column number, the declared type comes back as written, and `pk` is the position of the column in the primary key.

```console runnable
$ sqlite3 -table ct.db "select * from pragma_table_list where schema = 'main'"
+--------+---------------+-------+------+----+--------+
| schema |     name      | type  | ncol | wr | strict |
+--------+---------------+-------+------+----+--------+
| main   | ct_t          | table | 5    | 0  | 0      |
| main   | sqlite_schema | table | 5    | 0  | 0      |
+--------+---------------+-------+------+----+--------+
```

```console runnable
$ sqlite3 -table ct.db "select * from pragma_index_list('ct_t')"
+-----+-----------+--------+--------+---------+
| seq |   name    | unique | origin | partial |
+-----+-----------+--------+--------+---------+
| 0   | ct_t_name | 0      | c      | 0       |
+-----+-----------+--------+--------+---------+
```

```console runnable
$ sqlite3 -table ct.db "select * from pragma_index_info('ct_t_name')"
+-------+-----+------+
| seqno | cid | name |
+-------+-----+------+
| 0     | 1   | name |
+-------+-----+------+
```

The other three pragmas are the same idea: a table-valued function that parses the schema text and gives you rows. `pragma_table_list` is the closest thing to `pg_class`, and it lists `sqlite_schema` itself, with a column count and two flags.

```console runnable
$ sqlite3 ct.db "create table ct_g (w int, h int, area int generated always as (w * h) virtual, stored_area int generated always as (w * h) stored)"
```

```console runnable
$ sqlite3 -table ct.db "pragma table_xinfo(ct_g)"
+-----+-------------+------+---------+------------+----+--------+
| cid |    name     | type | notnull | dflt_value | pk | hidden |
+-----+-------------+------+---------+------------+----+--------+
| 0   | w           | INT  | 0       |            | 0  | 0      |
| 1   | h           | INT  | 0       |            | 0  | 0      |
| 2   | area        | INT  | 0       |            | 0  | 2      |
| 3   | stored_area | INT  | 0       |            | 0  | 3      |
+-----+-------------+------+---------+------------+----+--------+
```

Generated columns are the one place the pragma has more to say than `table_info` does: `table_xinfo` adds a `hidden` column, where 2 means a virtual generated column and 3 a stored one, and that is where this engine keeps a distinction Postgres spends a whole column of `pg_attribute` on.

```console runnable
$ sqlite3 ct.db "alter table ct_t drop column price"
```

```console runnable
$ sqlite3 -table ct.db "pragma table_info(ct_t)"
+-----+---------+---------+---------+--------------+----+
| cid |  name   |  type   | notnull |  dflt_value  | pk |
+-----+---------+---------+---------+--------------+----+
| 0   | id      | INTEGER | 0       |              | 1  |
| 1   | name    | TEXT    | 1       |              | 0  |
| 2   | made_on | TEXT    | 0       | current_date | 0  |
| 3   | note    | TEXT    | 0       |              | 0  |
+-----+---------+---------+---------+--------------+----+
```

```console runnable
$ sqlite3 ct.db "select sql from sqlite_schema where name = 'ct_t'"
CREATE TABLE ct_t (id integer primary key, name text not null, made_on text default current_date, note text)
```

A dropped column is simply gone, and the stored text was rewritten to match. There is no placeholder because there is no on-disk column numbering to preserve: a row in this engine is a list of values with its own header, so the fourth value in a row is whatever the current schema says it is.

```console runnable
$ sqlite3 ct.db "insert into ct_t (id, name, note) values (1, 'first', 'n'), (2, 'second', 'n')"
```

```console runnable
$ sqlite3 -table ct.db "select rowid, id, name from ct_t"
+----+----+--------+
| id | id |  name  |
+----+----+--------+
| 1  | 1  | first  |
| 2  | 2  | second |
+----+----+--------+
```

```console runnable
$ sqlite3 -table ct.db "select count(*) as a_column_called_rowid from pragma_table_info('ct_t') where name = 'rowid'"
+-----------------------+
| a_column_called_rowid |
+-----------------------+
| 0                     |
+-----------------------+
```

```console runnable
$ sqlite3 ct.db "create table ct_w (a int, b int) without rowid" 2>&1 | head -1
Error: in prepare, PRIMARY KEY missing on table ct_w
```

The `rowid` is the one thing in this engine that behaves like a Postgres system column, and the comparison is close: it is selectable, it is not in `*`, and it has no row in the catalogue. The difference is that declaring an `integer primary key` makes a column an alias for it, which is why the header prints `id` twice, and that a table may be created without one at the price of needing a declared primary key.

```console runnable
$ sqlite3 ct.db "select count(*) as how_many_pragmas from pragma_pragma_list"
66
```

```console runnable
$ sqlite3 ct.db "select count(*) as rows_in_the_schema from sqlite_schema"
3
```

Sixty-six pragmas in place of a catalogue, and three rows in the schema table for the two tables and one index this section created.

## Clearing up

```console runnable
$ $QQ -c "drop table ct_part cascade" -c "drop table ct_t cascade" -c "drop table ct_plain cascade" -c "drop table ct_log cascade" -c "drop sequence ct_s cascade" -c "drop type ct_c cascade" ; echo "everything of ours in this database, and the views and indexes that hung off it"
NOTICE:  drop cascades to 2 other objects
DETAIL:  drop cascades to view ct_v
drop cascades to materialized view ct_m
everything of ours in this database, and the views and indexes that hung off it
```

```console runnable
$ $QQ -c "drop schema if exists ct_other cascade" -c "drop function if exists ct_trg() cascade" -c "drop role if exists ct_reader" ; echo "and the schema and the function and the role"
NOTICE:  drop cascades to table ct_other.ct_t
and the schema and the function and the role
```

```console runnable
$ $Q -tAc "select count(*) as relations_left from pg_class where relname like 'ct%'"
0
```

```console runnable
$ $Q -tAc "select count(*) as attribute_rows_left from pg_attribute a join pg_class c on c.oid = a.attrelid where c.relname like 'ct%'"
0
```

```console runnable
$ $Q -tAc "select count(*) as roles_left from pg_roles where rolname like 'ct%'"
0
```

```console runnable
$ $Q -tAc "select count(*) as schemas_left from pg_namespace where nspname like 'ct%'"
0
```

```console runnable
$ mysql learner -e "drop table ct_t" ; mysql learner -e "drop table ct_g" ; echo "and the two in the other engine"
and the two in the other engine
```

```console runnable
$ rm -f ct.db f1.txt f2.txt f3.txt ; echo "and the SQLite file and the three the readings wrote"
and the SQLite file and the three the readings wrote
```

```console runnable
$ mysql learner -e "select count(*) as tables_left from information_schema.tables where table_schema = 'learner' and table_name like 'ct%'"
tables_left
0
```

```console runnable
$ ls -1 ct.db 2>&1 | tail -1
ls: cannot access 'ct.db': No such file or directory
```

```console runnable
$ pgrep -c -x postgres
9
```

Nothing of ours is left in any of the three engines, and the course cluster has the nine processes it started with.

## What to remember

A table is a row in `pg_class`, its columns are rows in `pg_attribute`, and both catalogues are ordinary tables you query with ordinary SQL.

A relation's identity is its `oid`, not its name; `'name'::regclass` resolves a name the way a query would and gives you the oid.

`relkind` is the whole difference between a table, an index, a view, a materialized view, a sequence, a composite type, a partitioned table, a partitioned index and a toast table.

`relpages` and `reltuples` are estimates for the planner, set by `analyze` and `vacuum` and by nothing else; `reltuples` of -1 means nobody has looked yet.

`relfilenode` names the file and comes apart from the oid the first time the table is rewritten; a few bootstrap catalogues have no filenode in the row at all.

Every table has six system columns in `pg_attribute` with negative `attnum`, and they are selectable by name but not included in `*`.

A dropped column keeps its row and its number forever, with `attisdropped` set, so any query that counts columns needs `and not attisdropped`.

A column is identified everywhere in the server by the pair of table oid and `attnum`, never by its name.

Expressions are never in `pg_class` or `pg_attribute`: defaults, index predicates, partition bounds and view queries live in side catalogues as parsed trees, and a `pg_get_*` function turns each one back into SQL.

The `relhas*` flags are allowed to stay true after the last trigger or child is gone, because their only job is to let a statement skip a lookup; a count like `relchecks` has to be exact.

Reading the catalogue needs no privilege and writing it is refused to everybody, superuser included.

MySQL gives you the standard `information_schema` over a data dictionary that no account may query, and renumbers columns on a drop; SQLite stores the `create table` text verbatim in `sqlite_schema` and parses it on demand.

```quiz
id: q-cat-kind
question: What distinguishes a table, a view, a sequence and an index in pg_class?
options:
  - text: One letter in relkind, in rows that are otherwise the same shape
    correct: true
    explain: All four are relations with the same thirty-four columns. A view has no file and an index has no indexes, but those are values in the row, not a different table.
  - text: They are in four different catalogues, one per kind
    why: There is one catalogue for all of them. The side catalogues pg_index and pg_sequence hold what is specific to a kind, but the relation row is in pg_class.
  - text: Views and sequences are not in pg_class at all
    why: Both are, with relkind of v and S. A sequence even has selectable columns of its own.
  - text: An index is in pg_index and the others are in pg_class
    why: An index is in both. pg_class has its name, owner, size and access method; pg_index has what makes it an index.
```

```quiz
id: q-cat-reltuples
question: A table has three thousand rows and reltuples says two thousand. What is wrong?
options:
  - text: Nothing. reltuples is a planner estimate, updated by analyze and vacuum and by nothing else
    correct: true
    explain: Writes do not touch it. The last analyze saw two thousand rows, so that is what the column says until something looks again.
  - text: The catalogue is corrupt and needs reindexing
    why: A stale estimate is the normal state of the column. Nothing in the server promises it matches a count.
  - text: A thousand rows are dead and not yet vacuumed
    why: That would also leave a stale estimate, but the figure here is simply older than the inserts. Dead rows are counted in reltuples too.
  - text: The query counted rows a transaction had not committed
    why: A count in the same session sees that session's own rows. The difference is the age of the estimate.
```

```quiz
id: q-cat-filenode
question: Why does pg_class keep both oid and relfilenode?
options:
  - text: So a rewrite can put the table in a new file without anything that refers to the table changing
    correct: true
    explain: Dependencies, constraints and plans all name the oid. vacuum full, cluster and a type change write a new file, swap the filenode and drop the old one.
  - text: Because the oid is per database and the filenode is per cluster
    why: Both are per database for an ordinary relation. Shared catalogues are the exception, and they are shared in both.
  - text: Because an index and its table share an oid but not a file
    why: An index has its own oid and its own row. Nothing shares an oid.
  - text: So the same table can have one file per tablespace
    why: A relation lives in one tablespace at a time. Partitioning is how a logical table spans several.
```

```quiz
id: q-cat-system-columns
question: Where are a table's system columns, such as ctid and xmin, recorded?
options:
  - text: As rows in pg_attribute with a negative attnum, one set per table
    correct: true
    explain: Six rows, from -1 for ctid to -6 for tableoid. They are selectable by name and left out of a select of everything.
  - text: Nowhere. The server knows them without recording them
    why: They are real rows, which is what lets format and type lookups work on them like any column.
  - text: In pg_class, as a fixed set of columns on the relation row
    why: pg_class has no column for them. The negative attnum rows are in pg_attribute beside the declared columns.
  - text: In pg_attribute, after the declared columns, numbered from relnatts upwards
    why: They are numbered downwards from zero, which is what keeps them from colliding with a column added later.
```

```quiz
id: q-cat-dropped
question: What happens to the pg_attribute row of a dropped column?
options:
  - text: It stays, with attisdropped set, its name replaced and its attnum never reused
    correct: true
    explain: The rows on disk still have a value in that position, so the server needs its width to find the next one. relnatts keeps counting it.
  - text: It is deleted, and the columns after it are renumbered
    why: That is what MySQL does, because the alter rewrote the table. Here nothing is rewritten and no number moves.
  - text: It is deleted once the table is vacuumed
    why: A vacuum reclaims row versions, not catalogue rows. Only a rewrite of the whole table can retire the slot.
  - text: It stays but attnum is set to a negative number
    why: Negative numbers are the system columns. A dropped column keeps the number it had.
```

```quiz
id: q-cat-expression
question: Where is the expression of a column default kept?
options:
  - text: In pg_attrdef, as a parsed tree, with only a flag on the pg_attribute row
    correct: true
    explain: atthasdef says there is one, and pg_get_expr turns the parsed form back into SQL. Index predicates, partition bounds and view queries follow the same pattern.
  - text: In pg_attribute, in a text column beside the type
    why: There is no such column. The catalogue keeps the parsed form in a side table.
  - text: In pg_class, in the reloptions array
    why: reloptions holds storage parameters such as fillfactor. A default is not one.
  - text: Nowhere. The server re-reads it from the create table text
    why: There is no stored statement text in Postgres. The definition is rebuilt from the catalogue when you ask for it.
```

```quiz
id: q-cat-attnum
question: How is a column identified in the rest of the catalogue, for example by a column-level grant?
options:
  - text: By the pair of table oid and attnum
    correct: true
    explain: Privileges, statistics, index definitions and trigger column lists all record the pair. The name is only in pg_attribute.
  - text: By its name, which is unique within the table
    why: The name can be changed without anything else being updated, which is exactly what the pair makes possible.
  - text: By an oid of its own
    why: A column has no oid. attnum is a small integer and is only meaningful with the table.
  - text: By its position among the columns that are not dropped
    why: That position changes as columns are dropped. attnum does not.
```

```quiz
id: q-cat-relhas
question: A table's only trigger is dropped and relhastriggers is still true. Why is that correct?
options:
  - text: The flag only lets a statement skip a lookup, so it is allowed to be pessimistic
    correct: true
    explain: A true value means there may be triggers. Clearing it would mean proving no other trigger remains, and the cost of being wrong is one wasted lookup in pg_trigger.
  - text: It is a bug, fixed by analyzing the table
    why: Nothing clears it short of a rewrite, and nothing needs to.
  - text: The trigger is still there until the transaction commits
    why: The reading was taken after the drop committed. The flag simply is not cleared.
  - text: Dropping a trigger only disables it
    why: The pg_trigger row is gone. Only the flag on pg_class stays.
```

```quiz
id: q-cat-engines
question: What do MySQL and SQLite keep in place of pg_class and pg_attribute?
options:
  - text: MySQL has information_schema views over a data dictionary no account may query, and SQLite stores the create statement text and parses it on demand
    correct: true
    explain: A select from mysql.tables is refused to everybody, and sqlite_schema has one row per object whose sql column is what you typed.
  - text: Both have catalogue tables you can read and write with ordinary SQL
    why: Neither lets you write them, and MySQL does not let you read the dictionary at all.
  - text: MySQL stores the create statement text and SQLite has a column table
    why: It is the other way round. SQLite has no column table at all; its column lists come from pragmas that parse the stored text.
  - text: Both keep their schema in files outside the database, read at startup
    why: MySQL keeps its dictionary in InnoDB tables and SQLite keeps its schema in the database file. Neither is a separate file.
```

```task
id: p-cat-row
title: "The row every relation has"
folder: /home/learner/lab/cat1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/cat1
  cd /home/learner/lab/cat1
  rm -f relation.txt numbers.txt files.txt kinds.txt node1.txt
  psql -w -X -q -d learner -c "drop table if exists t1_p cascade" -c "drop table if exists t1_t cascade" -c "drop sequence if exists t1_s cascade" -c "drop type if exists t1_c cascade" -c "drop view if exists t1_v cascade" > /dev/null 2>&1
goal: |
  1. Create a table with six columns, a primary key, an array column and a text column, and read its pg_class row: relname, relkind, relnatts, relchecks, relhasindex, relpersistence, relreplident and relispartition.
  2. Show that the oid and the name are the same thing read two ways, then read the five columns that point at other catalogues as names, the row type in pg_type, the toast table the statement also created, and how many pg_class rows one create table produced.
  3. Read relpages, reltuples and relallvisible when the table is empty, after two thousand rows, after an analyze and after a vacuum, then compare a real count with the estimate, insert a thousand more rows and compare again.
  4. Show that the filenode is the oid, that the path is the two numbers, that a mapped catalogue has no filenode and an ordinary one does, that a rewrite changes the filenode and not the oid, that a shared catalogue is under global and that a view has no path at all.
  5. Add a view, a sequence, a composite type, a partitioned table with one partition and an index, then count the relkinds of your own objects and of pg_catalog, count the relations in pg_catalog, show that every built-in oid is below 16384 and every one of yours above it, print the two oids pg_class and pg_attribute have always had, and drop everything.
hints:
  - 'Cast a name with the regclass type to get an oid, and cast the oid back to get the name.'
  - 'The toast table is found through reltoastrelid, and the index on it through pg_index.'
  - 'Write the filenode to a file before the rewrite, because the number itself differs from one run to the next.'
  - 'relpages and reltuples are set by analyze and vacuum, so read them before and after each one.'
solution: |
  cd /home/learner/lab/cat1
  Q="psql -w -X -d learner"
  QQ="psql -w -X -q -d learner"
  $QQ -c "create table t1_t (id int primary key, name text not null, tags text[], price numeric(10,2), made_on date default current_date, note text) with (autovacuum_enabled = false)"
  $Q -tAc "select 't1_t'::regclass::oid = (select oid from pg_class where relname = 't1_t') as the_same_number, 't1_t'::regclass::text as back_to_a_name" > relation.txt
  $Q -c "select relname, relkind, relnatts, relchecks, relhasindex, relpersistence, relreplident, relispartition from pg_class where relname = 't1_t'" >> relation.txt
  $Q -c "select relnamespace::regnamespace as schema, relowner::regrole as owner, reltype::regtype as its_row_type, reloftype, (select amname from pg_am where oid = relam) as access_method, reltablespace from pg_class where relname = 't1_t'" >> relation.txt
  $Q -c "select t.typname, t.typtype, t.typrelid = c.oid as points_back, t.typlen, t.typbyval from pg_type t join pg_class c on c.reltype = t.oid where c.relname = 't1_t'" >> relation.txt
  $Q -c "select relname ~ '^pg_toast_[0-9]+$' as named_after_an_oid, relkind, relnamespace::regnamespace as schema from pg_class where oid = (select reltoastrelid from pg_class where relname = 't1_t')" >> relation.txt
  $Q -tAc "select count(*) as rows_in_pg_class_for_one_table from pg_class where oid in ('t1_t'::regclass, 't1_t_pkey'::regclass, (select reltoastrelid from pg_class where relname = 't1_t'), (select i.indexrelid from pg_index i where i.indrelid = (select reltoastrelid from pg_class where relname = 't1_t')))" >> relation.txt
  $Q -tAc "select reltuples = -1 as nobody_has_looked_yet from pg_class where relname = 't1_t'" > numbers.txt
  $Q -c "select relpages, reltuples, relallvisible, relhasindex, relhastriggers, relhassubclass, relispopulated from pg_class where relname = 't1_t'" >> numbers.txt
  $QQ -c "insert into t1_t select g, 'name ' || g, array['a', 'b'], g / 7.0, current_date, repeat('x', 40) from generate_series(1, 2000) g"
  $Q -c "select relpages, reltuples, relallvisible from pg_class where relname = 't1_t'" >> numbers.txt
  $QQ -c "analyze t1_t"
  $Q -c "select relpages, reltuples, relallvisible from pg_class where relname = 't1_t'" >> numbers.txt
  $QQ -c "vacuum t1_t"
  $Q -c "select relpages, reltuples, relallvisible from pg_class where relname = 't1_t'" >> numbers.txt
  $Q -tAc "select (select count(*) from t1_t) as the_real_count, (select reltuples::bigint from pg_class where relname = 't1_t') as what_the_catalogue_says" >> numbers.txt
  $QQ -c "insert into t1_t select g, 'name ' || g, null, null, null, null from generate_series(2001, 3000) g"
  $Q -tAc "select (select count(*) from t1_t) as the_real_count, (select reltuples::bigint from pg_class where relname = 't1_t') as what_the_catalogue_says" >> numbers.txt
  $Q -tAc "select relfilenode = oid as file_is_named_after_the_oid from pg_class where relname = 't1_t'" > files.txt
  $Q -tAc "select pg_relation_filepath('t1_t') = 'base/' || (select oid from pg_database where datname = 'learner') || '/' || (select relfilenode from pg_class where relname = 't1_t') as the_path_is_the_two_numbers" >> files.txt
  $Q -tAc "select relfilenode = 0 as a_mapped_catalogue_has_no_file from pg_class where relname = 'pg_class'" >> files.txt
  $Q -tAc "select relfilenode <> 0 as an_ordinary_catalogue_has_one from pg_class where relname = 'pg_description'" >> files.txt
  $Q -tAc "select relfilenode from pg_class where relname = 't1_t'" > node1.txt
  $QQ -c "vacuum full t1_t"
  $Q -tAc "select (select relfilenode from pg_class where relname = 't1_t') <> $(cat node1.txt) as the_file_changed, (select oid from pg_class where relname = 't1_t') = 't1_t'::regclass::oid as the_oid_did_not" >> files.txt
  $Q -tAc "select pg_relation_filepath('pg_authid') like 'global/%' as a_shared_catalogue_is_elsewhere" >> files.txt
  $QQ -c "create view t1_v as select id, name from t1_t where id < 10" -c "create sequence t1_s" -c "create type t1_c as (a int, b text)"
  $QQ -c "create table t1_p (id int, region text) partition by list (region)" -c "create table t1_p_a partition of t1_p for values in ('north')" -c "create index t1_t_name on t1_t (name)"
  $Q -tAc "select pg_relation_filepath('t1_v') is null as a_view_has_no_file" >> files.txt
  $Q -tAc "select count(*) as relations_of_ours from pg_class where relname like 't1_%'" > kinds.txt
  $Q -c "select relkind, count(*) from pg_class where relname like 't1_%' or oid = (select reltoastrelid from pg_class where relname = 't1_t') group by relkind order by relkind" >> kinds.txt
  $Q -c "select relkind, count(*) from pg_class where relnamespace = 'pg_catalog'::regnamespace group by relkind order by relkind" >> kinds.txt
  $Q -tAc "select count(*) as relations_in_pg_catalog from pg_class where relnamespace = 'pg_catalog'::regnamespace" >> kinds.txt
  $Q -tAc "select max(oid) < 16384 as every_catalogue_oid_is_below_the_line from pg_class where relnamespace = 'pg_catalog'::regnamespace" >> kinds.txt
  $Q -tAc "select min(oid) >= 16384 as and_ours_is_above_it from pg_class where relname like 't1_%'" >> kinds.txt
  $Q -tAc "select 'pg_class'::regclass::oid as the_number_pg_class_has, 'pg_attribute'::regclass::oid as and_pg_attribute" >> kinds.txt
  $QQ -c "drop table t1_p cascade" -c "drop table t1_t cascade" -c "drop sequence t1_s cascade" -c "drop type t1_c cascade"
  $Q -tAc "select count(*) as relations_left from pg_class where relname like 't1_%'" >> kinds.txt
  rm -f node1.txt
checks:
  - name: "The pg_class row and what one statement created"
    run: cd /home/learner/lab/cat1 && test -s relation.txt && cat relation.txt
    expect: |
      t|t1_t
       relname | relkind | relnatts | relchecks | relhasindex | relpersistence | relreplident | relispartition 
      ---------+---------+----------+-----------+-------------+----------------+--------------+----------------
       t1_t    | r       |        6 |         0 | t           | p              | d            | f
      (1 row)

       schema |  owner  | its_row_type | reloftype | access_method | reltablespace 
      --------+---------+--------------+-----------+---------------+---------------
       public | learner | t1_t         |         0 | heap          |             0
      (1 row)

       typname | typtype | points_back | typlen | typbyval 
      ---------+---------+-------------+--------+----------
       t1_t    | c       | t           |     -1 | f
      (1 row)

       named_after_an_oid | relkind |  schema  
      --------------------+---------+----------
       t                  | t       | pg_toast
      (1 row)

      4
  - name: "The numbers the planner reads"
    run: cd /home/learner/lab/cat1 && test -s numbers.txt && cat numbers.txt
    expect: |
      t
       relpages | reltuples | relallvisible | relhasindex | relhastriggers | relhassubclass | relispopulated 
      ----------+-----------+---------------+-------------+----------------+----------------+----------------
              0 |        -1 |             0 | t           | f              | f              | t
      (1 row)

       relpages | reltuples | relallvisible 
      ----------+-----------+---------------
              0 |        -1 |             0
      (1 row)

       relpages | reltuples | relallvisible 
      ----------+-----------+---------------
             35 |      2000 |             0
      (1 row)

       relpages | reltuples | relallvisible 
      ----------+-----------+---------------
             35 |      2000 |            35
      (1 row)

      2000|2000
      3000|2000
  - name: "The file behind the row"
    run: cd /home/learner/lab/cat1 && test -s files.txt && cat files.txt
    expect: |
      t
      t
      t
      t
      t|t
      t
      t
  - name: "Every kind, and the built-in oids"
    run: cd /home/learner/lab/cat1 && test -s kinds.txt && cat kinds.txt
    expect: |
      8
       relkind | count 
      ---------+-------
       S       |     1
       c       |     1
       i       |     2
       p       |     1
       r       |     2
       t       |     1
       v       |     1
      (7 rows)

       relkind | count 
      ---------+-------
       i       |   124
       r       |    64
       v       |    80
      (3 rows)

      268
      t
      t
      1259|1249
      0
```

```task
id: p-cat-columns
title: "One row per column"
folder: /home/learner/lab/cat2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/cat2
  cd /home/learner/lab/cat2
  rm -f columns.txt added.txt dropped.txt flags.txt node2.txt
  psql -w -X -q -d learner -c "drop table if exists t2_child cascade" -c "drop table if exists t2_t cascade" -c "drop table if exists t2_g cascade" > /dev/null 2>&1
  psql -w -X -q -d learner -c "drop owned by t2_reader" -c "drop role if exists t2_reader" > /dev/null 2>&1
goal: |
  1. Create the same six-column table with a thousand rows in it and read every pg_attribute row it has, including the six with a negative attnum, their names in order, and the absence of a row called oid.
  2. Show that a select of everything returns the six declared columns, then read the physical half of each row: attlen, attbyval, attalign, attstorage, attcompression, attndims and whether the type has a collation. Read the one column with a type modifier beside what format_type makes of it, and the one column with a default beside the expression from pg_attrdef.
  3. Add a not-null column with a default, show that the file did not change, and read atthasmissing and attmissingval and the number of rows that have the value.
  4. Drop a column, read the row that is left behind, compare relnatts with the number of rows in pg_attribute and with the number of columns you can select, print the placeholder name, then add a column of the same name and type and show the attnum it got.
  5. Make a table with an identity column and a stored generated column and read attidentity, attgenerated and the expression. Then set the storage and the compression of one column, grant update on one column to a role and read attacl and the has_column_privilege answers, inherit a child table and read attinhcount and attislocal, read how many columns pg_attribute has itself and the first eight of them, and drop everything including the role.
hints:
  - 'A select of everything leaves the system columns out, which is why they have to be asked for by name.'
  - 'Write the filenode to a file before the add, and compare the new one with it.'
  - 'The dropped column is the row where attisdropped is true, and its type prints as a dash.'
  - 'Use drop owned by before dropping the role, or the grants will hold it.'
solution: |
  cd /home/learner/lab/cat2
  Q="psql -w -X -d learner"
  QQ="psql -w -X -q -d learner"
  $QQ -c "create table t2_t (id int primary key, name text not null, tags text[], price numeric(10,2), made_on date default current_date, note text) with (autovacuum_enabled = false)"
  $QQ -c "insert into t2_t select g, 'name ' || g, array['a'], g / 7.0, current_date, repeat('x', 40) from generate_series(1, 1000) g"
  $Q -tAc "select count(*) as rows_in_pg_attribute from pg_attribute where attrelid = 't2_t'::regclass" > columns.txt
  $Q -c "select attnum, attname, atttypid::regtype as type, attlen, atttypmod, attnotnull, atthasdef, attidentity, attgenerated, attisdropped from pg_attribute where attrelid = 't2_t'::regclass order by attnum" >> columns.txt
  $Q -tAc "select count(*) as how_many_are_negative from pg_attribute where attrelid = 't2_t'::regclass and attnum < 0" >> columns.txt
  $Q -tAc "select string_agg(attname, ' ' order by attnum desc) as their_names from pg_attribute where attrelid = 't2_t'::regclass and attnum < 0" >> columns.txt
  $Q -tAc "select count(*) as a_column_called_oid from pg_attribute where attrelid = 't2_t'::regclass and attname = 'oid'" >> columns.txt
  $Q -c "select * from t2_t limit 0" >> columns.txt
  $Q -c "select attname, attlen, attbyval, attalign, attstorage, attcompression, attndims, attcollation <> 0 as has_a_collation from pg_attribute where attrelid = 't2_t'::regclass and attnum > 0 order by attnum" >> columns.txt
  $Q -c "select attname, atttypid::regtype as type, atttypmod, format_type(atttypid, atttypmod) as how_it_was_written from pg_attribute where attrelid = 't2_t'::regclass and attnum > 0 and atttypmod <> -1 order by attnum" >> columns.txt
  $Q -c "select a.attname, a.atthasdef, pg_get_expr(d.adbin, d.adrelid) as the_default from pg_attribute a left join pg_attrdef d on d.adrelid = a.attrelid and d.adnum = a.attnum where a.attrelid = 't2_t'::regclass and a.atthasdef order by a.attnum" >> columns.txt
  $Q -tAc "select relfilenode from pg_class where relname = 't2_t'" > node2.txt
  $QQ -c "alter table t2_t add column kind text not null default 'plain'"
  $Q -tAc "select (select relfilenode from pg_class where relname = 't2_t') = $(cat node2.txt) as the_file_is_the_same_one" > added.txt
  $Q -c "select attname, attnum, atthasdef, atthasmissing, attmissingval from pg_attribute where attrelid = 't2_t'::regclass and attname = 'kind'" >> added.txt
  $Q -tAc "select count(*) as rows_that_say_plain from t2_t where kind = 'plain'" >> added.txt
  $QQ -c "alter table t2_t drop column price"
  $Q -tAc "select count(*) as rows_for_dropped_columns from pg_attribute where attrelid = 't2_t'::regclass and attisdropped" > dropped.txt
  $Q -c "select attnum, attname, atttypid::regtype as type, attisdropped, attnotnull, attlen from pg_attribute where attrelid = 't2_t'::regclass and attnum > 0 order by attnum" >> dropped.txt
  $Q -c "select relnatts, (select count(*) from pg_attribute where attrelid = 't2_t'::regclass and attnum > 0) as rows_in_pg_attribute, (select count(*) from pg_attribute where attrelid = 't2_t'::regclass and attnum > 0 and not attisdropped) as columns_you_can_select from pg_class where relname = 't2_t'" >> dropped.txt
  $Q -c "select attname from pg_attribute where attrelid = 't2_t'::regclass and attisdropped" >> dropped.txt
  $QQ -c "alter table t2_t add column price numeric(10,2)"
  $Q -tAc "select attnum, attname from pg_attribute where attrelid = 't2_t'::regclass and attname = 'price'" >> dropped.txt
  $QQ -c "create table t2_g (id int generated always as identity, w int, h int, area int generated always as (w * h) stored) with (autovacuum_enabled = false)"
  $Q -c "select attname, attidentity, attgenerated, attnotnull, atthasdef from pg_attribute where attrelid = 't2_g'::regclass and attnum > 0 order by attnum" >> dropped.txt
  $Q -c "select pg_get_expr(adbin, adrelid) as the_expression from pg_attrdef where adrelid = 't2_g'::regclass" >> dropped.txt
  $QQ -c "alter table t2_t alter column note set storage external" -c "alter table t2_t alter column note set compression lz4"
  $Q -tAc "select attstorage as the_storage_we_asked_for from pg_attribute where attrelid = 't2_t'::regclass and attname = 'note'" > flags.txt
  $Q -c "select attname, attstorage, attcompression from pg_attribute where attrelid = 't2_t'::regclass and attname in ('name', 'note', 'tags') order by attname" >> flags.txt
  $QQ -c "create role t2_reader" -c "grant select on t2_t to t2_reader" -c "grant update (name) on t2_t to t2_reader"
  $Q -c "select attname, unnest(attacl)::text as one_entry from pg_attribute where attrelid = 't2_t'::regclass and attacl is not null" >> flags.txt
  $Q -tAc "select has_table_privilege('t2_reader', 't2_t', 'select') as may_read, has_column_privilege('t2_reader', 't2_t', 'name', 'update') as may_write_one_column, has_column_privilege('t2_reader', 't2_t', 'note', 'update') as and_not_another" >> flags.txt
  $QQ -c "create table t2_child () inherits (t2_t)"
  $Q -c "select attname, attnum, attinhcount, attislocal from pg_attribute where attrelid = 't2_child'::regclass and attnum > 0 and not attisdropped order by attnum" >> flags.txt
  $Q -c "select relname, relhassubclass, relnatts from pg_class where relname in ('t2_t', 't2_child') order by relname" >> flags.txt
  $Q -tAc "select count(*) as columns_in_pg_attribute from pg_attribute where attrelid = 'pg_attribute'::regclass and attnum > 0" >> flags.txt
  $Q -c "select attname, atttypid::regtype as type, attnotnull from pg_attribute where attrelid = 'pg_attribute'::regclass and attnum between 1 and 8 order by attnum" >> flags.txt
  $QQ -c "drop table t2_child" -c "drop table t2_t cascade" -c "drop table t2_g" -c "drop owned by t2_reader" -c "drop role t2_reader"
  $Q -tAc "select count(*) as attribute_rows_left from pg_attribute a join pg_class c on c.oid = a.attrelid where c.relname like 't2_%'" >> flags.txt
  $Q -tAc "select count(*) as roles_left from pg_roles where rolname like 't2_%'" >> flags.txt
  rm -f node2.txt
checks:
  - name: "Every row the table has in pg_attribute"
    run: cd /home/learner/lab/cat2 && test -s columns.txt && cat columns.txt
    expect: |
      12
       attnum | attname  |  type   | attlen | atttypmod | attnotnull | atthasdef | attidentity | attgenerated | attisdropped 
      --------+----------+---------+--------+-----------+------------+-----------+-------------+--------------+--------------
           -6 | tableoid | oid     |      4 |        -1 | t          | f         |             |              | f
           -5 | cmax     | cid     |      4 |        -1 | t          | f         |             |              | f
           -4 | xmax     | xid     |      4 |        -1 | t          | f         |             |              | f
           -3 | cmin     | cid     |      4 |        -1 | t          | f         |             |              | f
           -2 | xmin     | xid     |      4 |        -1 | t          | f         |             |              | f
           -1 | ctid     | tid     |      6 |        -1 | t          | f         |             |              | f
            1 | id       | integer |      4 |        -1 | t          | f         |             |              | f
            2 | name     | text    |     -1 |        -1 | t          | f         |             |              | f
            3 | tags     | text[]  |     -1 |        -1 | f          | f         |             |              | f
            4 | price    | numeric |     -1 |    655366 | f          | f         |             |              | f
            5 | made_on  | date    |      4 |        -1 | f          | t         |             |              | f
            6 | note     | text    |     -1 |        -1 | f          | f         |             |              | f
      (12 rows)

      6
      ctid xmin cmin xmax cmax tableoid
      0
       id | name | tags | price | made_on | note 
      ----+------+------+-------+---------+------
      (0 rows)

       attname | attlen | attbyval | attalign | attstorage | attcompression | attndims | has_a_collation 
      ---------+--------+----------+----------+------------+----------------+----------+-----------------
       id      |      4 | t        | i        | p          |                |        0 | f
       name    |     -1 | f        | i        | x          |                |        0 | t
       tags    |     -1 | f        | i        | x          |                |        1 | t
       price   |     -1 | f        | i        | m          |                |        0 | f
       made_on |      4 | t        | i        | p          |                |        0 | f
       note    |     -1 | f        | i        | x          |                |        0 | t
      (6 rows)

       attname |  type   | atttypmod | how_it_was_written 
      ---------+---------+-----------+--------------------
       price   | numeric |    655366 | numeric(10,2)
      (1 row)

       attname | atthasdef | the_default  
      ---------+-----------+--------------
       made_on | t         | CURRENT_DATE
      (1 row)
  - name: "A column added without a rewrite"
    run: cd /home/learner/lab/cat2 && test -s added.txt && cat added.txt
    expect: |
      t
       attname | attnum | atthasdef | atthasmissing | attmissingval 
      ---------+--------+-----------+---------------+---------------
       kind    |      7 | t         | t             | {plain}
      (1 row)

      1000
  - name: "A dropped column and a generated one"
    run: cd /home/learner/lab/cat2 && test -s dropped.txt && cat dropped.txt
    expect: |
      1
       attnum |           attname            |  type   | attisdropped | attnotnull | attlen 
      --------+------------------------------+---------+--------------+------------+--------
            1 | id                           | integer | f            | t          |      4
            2 | name                         | text    | f            | t          |     -1
            3 | tags                         | text[]  | f            | f          |     -1
            4 | ........pg.dropped.4........ | -       | t            | f          |     -1
            5 | made_on                      | date    | f            | f          |      4
            6 | note                         | text    | f            | f          |     -1
            7 | kind                         | text    | f            | t          |     -1
      (7 rows)

       relnatts | rows_in_pg_attribute | columns_you_can_select 
      ----------+----------------------+------------------------
              7 |                    7 |                      6
      (1 row)

                 attname            
      ------------------------------
       ........pg.dropped.4........
      (1 row)

      8|price
       attname | attidentity | attgenerated | attnotnull | atthasdef 
      ---------+-------------+--------------+------------+-----------
       id      | a           |              | t          | f
       w       |             |              | f          | f
       h       |             |              | f          | f
       area    |             | s            | f          | t
      (4 rows)

       the_expression 
      ----------------
       (w * h)
      (1 row)
  - name: "Storage, privileges, inheritance and the catalogue itself"
    run: cd /home/learner/lab/cat2 && test -s flags.txt && cat flags.txt
    expect: |
      e
       attname | attstorage | attcompression 
      ---------+------------+----------------
       name    | x          | 
       note    | e          | l
       tags    | x          | 
      (3 rows)

       attname |      one_entry      
      ---------+---------------------
       name    | t2_reader=w/learner
      (1 row)

      t|t|f
       attname | attnum | attinhcount | attislocal 
      ---------+--------+-------------+------------
       id      |      1 |           1 | f
       name    |      2 |           1 | f
       tags    |      3 |           1 | f
       made_on |      4 |           1 | f
       note    |      5 |           1 | f
       kind    |      6 |           1 | f
       price   |      7 |           1 | f
      (7 rows)

       relname  | relhassubclass | relnatts 
      ----------+----------------+----------
       t2_child | f              |        7
       t2_t     | t              |        8
      (2 rows)

      25
        attname  |   type   | attnotnull 
      -----------+----------+------------
       attrelid  | oid      | t
       attname   | name     | t
       atttypid  | oid      | t
       attlen    | smallint | t
       attnum    | smallint | t
       atttypmod | integer  | t
       attndims  | smallint | t
       attbyval  | boolean  | t
      (8 rows)

      0
      0
```

```task
id: p-cat-kinds
title: "Every kind, and the other engines"
folder: /home/learner/lab/cat3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/cat3
  cd /home/learner/lab/cat3
  rm -f kinds.txt catalog.txt mysql.txt sqlite.txt t3.db
  psql -w -X -q -d learner -c "drop table if exists t3_p cascade" -c "drop table if exists t3_t cascade" -c "drop table if exists t3_u cascade" -c "drop sequence if exists t3_s cascade" -c "drop type if exists t3_c cascade" -c "drop view if exists t3_v cascade" -c "drop materialized view if exists t3_m cascade" > /dev/null 2>&1
  psql -w -X -q -d learner -c "drop owned by t3_reader" -c "drop role if exists t3_reader" > /dev/null 2>&1
  mysql learner -e "drop table if exists t3_t" > /dev/null 2>&1
goal: |
  1. Build one of every relation kind over a five-hundred-row table: a view, a materialized view created with no data and then refreshed and analyzed, a sequence, a composite type, a partitioned table with two partitions, and four indexes. Read the pg_class row of each, the rule behind the view, the sequence parameters and its one row, the partition bounds and the partitioning strategy, and the pg_index row of an index with its indkey, indcollation and indoption.
  2. Read the unique index with an included column, the attributes of the index itself, the predicate of a partial index, the expression of an expression index, and the constraint rows the table has with their contype. Then make an unlogged table and a temporary one and read the three persistence letters, and show that the temporary table has no row in the next session.
  3. Read how many columns pg_class and pg_attribute have, which of five catalogues are shared and which are mapped, the two indexes on pg_attribute and which of them is the primary key. Then try to add a column to pg_class and drop one from pg_attribute, read the setting that would allow it, and have a role with select on your table try to update pg_class and then read it.
  4. Count the catalogue tables and the columns they have between them, and print the three widest.
  5. Create the same table in MySQL and read information_schema.tables and information_schema.columns, show that the dictionary table is refused, read the InnoDB column count and column list, then drop a column and add it back and show what happened to the positions in both views. Then create it in SQLite and read sqlite_schema, the stored statement text, table_info, table_list, index_list, index_info, table_xinfo for a generated column, what a dropped column does to the stored text, the rowid, and how many pragmas there are. Drop everything in all three engines.
hints:
  - 'A materialized view created with no data has relispopulated false, and a select from it is refused.'
  - 'An index with an include column has more attributes than key attributes, and the included one is a column of the index.'
  - 'Redirect the refusals into the file with 2 greater-than and 1, because the server writes them to standard error.'
  - 'In MySQL the dictionary tables under the mysql schema are refused to every account, and information_schema is the view over them.'
solution: |
  cd /home/learner/lab/cat3
  Q="psql -w -X -d learner"
  QQ="psql -w -X -q -d learner"
  $QQ -c "create table t3_t (id int primary key, name text not null, kind text, note text) with (autovacuum_enabled = false)"
  $QQ -c "insert into t3_t select g, 'name ' || g, 'plain', repeat('x', 20) from generate_series(1, 500) g"
  $QQ -c "create view t3_v as select id, name from t3_t where id < 10"
  $Q -tAc "select relkind as a_view_is_this_kind from pg_class where relname = 't3_v'" > kinds.txt
  $Q -c "select relkind, relnatts, relpages, reltuples, relfilenode, (select amname from pg_am where oid = relam) as access_method, relhasindex from pg_class where relname = 't3_v'" >> kinds.txt
  $Q -tAc "select ev_type, ev_enabled, is_instead from pg_rewrite where ev_class = 't3_v'::regclass" >> kinds.txt
  $QQ -c "create materialized view t3_m as select kind, count(*) as n from t3_t group by kind with no data"
  $Q -c "select relkind, relispopulated, relfilenode <> 0 as it_has_a_file from pg_class where relname = 't3_m'" >> kinds.txt
  $QQ -c "refresh materialized view t3_m"
  $QQ -c "analyze t3_m"
  $Q -c "select relkind, relpages, reltuples, relispopulated from pg_class where relname = 't3_m'" >> kinds.txt
  $QQ -c "create sequence t3_s start 5 increment 3"
  $Q -c "select relkind, relnatts, relpages, relpersistence from pg_class where relname = 't3_s'" >> kinds.txt
  $Q -c "select attnum, attname, atttypid::regtype as type from pg_attribute where attrelid = 't3_s'::regclass and attnum > 0 order by attnum" >> kinds.txt
  $Q -c "select seqstart, seqincrement, seqmin, seqcache, seqcycle from pg_sequence where seqrelid = 't3_s'::regclass" >> kinds.txt
  $Q -c "select last_value, log_cnt, is_called from t3_s" >> kinds.txt
  $QQ -c "create type t3_c as (a int, b text)"
  $Q -c "select relkind, relnatts, relfilenode = 0 as no_file, reltype::regtype as its_type, relam from pg_class where relname = 't3_c'" >> kinds.txt
  $QQ -c "create table t3_p (id int, region text) partition by list (region)" -c "create table t3_p_a partition of t3_p for values in ('north')" -c "create table t3_p_b partition of t3_p default"
  $Q -c "select relname, relkind, relfilenode <> 0 as it_has_a_file, relispartition, relhassubclass from pg_class where relname like 't3_p%' order by relname" >> kinds.txt
  $Q -tAc "select relname, pg_get_expr(relpartbound, oid) from pg_class where relname like 't3_p_%' order by relname" >> kinds.txt
  $Q -c "select partstrat, partnatts, partattrs::text, partdefid <> 0 as there_is_a_default from pg_partitioned_table where partrelid = 't3_p'::regclass" >> kinds.txt
  $Q -tAc "select inhrelid::regclass::text, inhparent::regclass::text, inhseqno from pg_inherits where inhparent = 't3_p'::regclass order by 1" >> kinds.txt
  $QQ -c "create index t3_t_name on t3_t (name)" -c "create unique index t3_t_u on t3_t (id) include (name)" -c "create index t3_t_part on t3_t (id) where kind = 'plain'" -c "create index t3_t_lower on t3_t (lower(name))"
  $Q -c "select relkind, relnatts, relpages > 0 as it_has_pages, (select amname from pg_am where oid = relam) as access_method, relhasindex from pg_class where relname = 't3_t_name'" >> kinds.txt
  $Q -c "select indnatts, indnkeyatts, indisunique, indisprimary, indisexclusion, indimmediate, indisvalid, indisready, indislive from pg_index where indexrelid = 't3_t_name'::regclass" >> kinds.txt
  $Q -tAc "select indkey::text as column_numbers, indcollation::text as collations, indoption::text as per_column_flags from pg_index where indexrelid = 't3_t_name'::regclass" >> kinds.txt
  $Q -c "select indnatts, indnkeyatts, indisunique from pg_index where indexrelid = 't3_t_u'::regclass" >> kinds.txt
  $Q -tAc "select attnum, attname from pg_attribute where attrelid = 't3_t_u'::regclass and attnum > 0 order by attnum" >> kinds.txt
  $Q -tAc "select pg_get_expr(indpred, indrelid) as the_predicate from pg_index where indexrelid = 't3_t_part'::regclass" >> kinds.txt
  $Q -tAc "select indkey::text as column_numbers, pg_get_expr(indexprs, indrelid) as the_expression from pg_index where indexrelid = 't3_t_lower'::regclass" >> kinds.txt
  $Q -c "select conname, contype, conkey::text, conindid = 't3_t_pkey'::regclass as names_the_index from pg_constraint where conrelid = 't3_t'::regclass order by conname" >> kinds.txt
  $QQ -c "create unlogged table t3_u (id int) with (autovacuum_enabled = false)"
  $Q -c "create temp table t3_tmp (id int)" -c "select relname, relpersistence, relnamespace::regnamespace::text like 'pg_temp%' as in_a_temp_schema from pg_class where relname in ('t3_t', 't3_u', 't3_tmp') order by relname" >> kinds.txt
  $Q -tAc "select count(*) as rows_for_it_in_the_next_session from pg_class where relname = 't3_tmp'" >> kinds.txt
  $Q -tAc "select count(*) as columns_in_pg_class from pg_attribute where attrelid = 'pg_class'::regclass and attnum > 0" > catalog.txt
  $Q -tAc "select count(*) as columns_in_pg_attribute from pg_attribute where attrelid = 'pg_attribute'::regclass and attnum > 0" >> catalog.txt
  $Q -c "select relname, relisshared, relfilenode = 0 as mapped, relhasindex from pg_class where relname in ('pg_class', 'pg_attribute', 'pg_database', 'pg_authid', 'pg_description') order by relname" >> catalog.txt
  $Q -tAc "select c.relname as index_name, pg_get_indexdef(c.oid) from pg_class c join pg_index i on i.indexrelid = c.oid where i.indrelid = 'pg_attribute'::regclass order by 1" >> catalog.txt
  $Q -tAc "select indisunique, indisprimary, indnatts from pg_index where indexrelid = 'pg_attribute_relid_attnum_index'::regclass" >> catalog.txt
  $Q -c "alter table pg_class add column mine int" >> catalog.txt 2>&1
  $Q -c "alter table pg_attribute drop column attndims" >> catalog.txt 2>&1
  $Q -tAc "show allow_system_table_mods" >> catalog.txt
  $QQ -c "create role t3_reader login password 'labpass'" > /dev/null 2>&1
  $QQ -c "grant select on t3_t to t3_reader"
  PGPASSWORD=labpass psql -w -X -h 127.0.0.1 -U t3_reader -d learner -c "update pg_class set relname = 'nope' where relname = 't3_t'" >> catalog.txt 2>&1
  PGPASSWORD=labpass psql -w -X -h 127.0.0.1 -U t3_reader -d learner -tAc "select count(*) as but_it_may_be_read from pg_class where relname = 't3_t'" >> catalog.txt 2>&1
  $Q -tAc "select count(*) as tables_in_pg_catalog from pg_class where relnamespace = 'pg_catalog'::regnamespace and relkind = 'r'" >> catalog.txt
  $Q -tAc "select count(*) as columns_they_have_between_them from pg_attribute where attrelid in (select oid from pg_class where relnamespace = 'pg_catalog'::regnamespace and relkind = 'r') and attnum > 0" >> catalog.txt
  $Q -c "select relname, relnatts from pg_class where relnamespace = 'pg_catalog'::regnamespace and relkind = 'r' order by relnatts desc limit 3" >> catalog.txt
  mysql learner -e "drop table if exists t3_t" > /dev/null 2>&1
  mysql learner -e "create table t3_t (id int primary key, name varchar(60) not null, price decimal(10,2), made_on date default (current_date), note text)"
  mysql learner -e "select table_name, table_type, engine, row_format, table_collation from information_schema.tables where table_schema = 'learner' and table_name = 't3_t'" > mysql.txt
  mysql learner -e "select column_name, ordinal_position, data_type, column_type, is_nullable, column_default, extra from information_schema.columns where table_schema = 'learner' and table_name = 't3_t' order by ordinal_position" >> mysql.txt
  mysql learner -e "select name from mysql.tables where name = 't3_t'" >> mysql.txt 2>&1
  mysql learner -e "select table_id > 0 as it_has_an_id, name, n_cols, row_format, space_type from information_schema.innodb_tables where name = 'learner/t3_t'" >> mysql.txt
  mysql learner -e "select name, pos, mtype, len from information_schema.innodb_columns where table_id = (select table_id from information_schema.innodb_tables where name = 'learner/t3_t') order by pos" >> mysql.txt
  mysql learner -e "alter table t3_t drop column price"
  mysql learner -e "select column_name, ordinal_position from information_schema.columns where table_schema = 'learner' and table_name = 't3_t' order by ordinal_position" >> mysql.txt
  mysql learner -e "alter table t3_t add column price decimal(10,2)"
  mysql learner -e "select name, pos from information_schema.innodb_columns where table_id = (select table_id from information_schema.innodb_tables where name = 'learner/t3_t') order by pos" >> mysql.txt
  mysql learner -e "drop table t3_t"
  rm -f t3.db
  sqlite3 t3.db "create table t3_t (id integer primary key, name text not null, price real, made_on text default current_date, note text)"
  sqlite3 t3.db "create index t3_t_name on t3_t (name)"
  sqlite3 -table t3.db "select type, name, tbl_name, rootpage from sqlite_schema order by rootpage" > sqlite.txt
  sqlite3 t3.db "select sql from sqlite_schema where name = 't3_t'" >> sqlite.txt
  sqlite3 -table t3.db "pragma table_info(t3_t)" >> sqlite.txt
  sqlite3 -table t3.db "select * from pragma_table_list where schema = 'main'" >> sqlite.txt
  sqlite3 -table t3.db "select * from pragma_index_list('t3_t')" >> sqlite.txt
  sqlite3 -table t3.db "select * from pragma_index_info('t3_t_name')" >> sqlite.txt
  sqlite3 t3.db "create table t3_g (w int, h int, area int generated always as (w * h) virtual, stored_area int generated always as (w * h) stored)"
  sqlite3 -table t3.db "pragma table_xinfo(t3_g)" >> sqlite.txt
  sqlite3 t3.db "alter table t3_t drop column price"
  sqlite3 -table t3.db "pragma table_info(t3_t)" >> sqlite.txt
  sqlite3 t3.db "select sql from sqlite_schema where name = 't3_t'" >> sqlite.txt
  sqlite3 t3.db "insert into t3_t (id, name, note) values (1, 'first', 'n'), (2, 'second', 'n')"
  sqlite3 -table t3.db "select rowid, id, name from t3_t" >> sqlite.txt
  sqlite3 -table t3.db "select count(*) as a_column_called_rowid from pragma_table_info('t3_t') where name = 'rowid'" >> sqlite.txt
  sqlite3 t3.db "select count(*) as how_many_pragmas from pragma_pragma_list" >> sqlite.txt
  sqlite3 t3.db "select count(*) as rows_in_the_schema from sqlite_schema" >> sqlite.txt
  $QQ -c "drop table t3_p cascade" -c "drop table t3_t cascade" -c "drop table t3_u cascade" -c "drop sequence t3_s cascade" -c "drop type t3_c cascade" -c "drop owned by t3_reader" -c "drop role t3_reader"
  $Q -tAc "select count(*) as relations_left from pg_class where relname like 't3_%'" >> catalog.txt
  $Q -tAc "select count(*) as roles_left from pg_roles where rolname like 't3_%'" >> catalog.txt
  mysql learner -e "select count(*) as tables_left from information_schema.tables where table_schema = 'learner' and table_name like 't3_%'" >> mysql.txt
  rm -f t3.db
  ls -1 t3.db 2>&1 | tail -1 >> sqlite.txt
checks:
  - name: "One of every relation kind"
    run: cd /home/learner/lab/cat3 && test -s kinds.txt && cat kinds.txt
    expect: |
      v
       relkind | relnatts | relpages | reltuples | relfilenode | access_method | relhasindex 
      ---------+----------+----------+-----------+-------------+---------------+-------------
       v       |        2 |        0 |        -1 |           0 |               | f
      (1 row)

      1|O|t
       relkind | relispopulated | it_has_a_file 
      ---------+----------------+---------------
       m       | f              | t
      (1 row)

       relkind | relpages | reltuples | relispopulated 
      ---------+----------+-----------+----------------
       m       |        1 |         1 | t
      (1 row)

       relkind | relnatts | relpages | relpersistence 
      ---------+----------+----------+----------------
       S       |        3 |        1 | p
      (1 row)

       attnum |  attname   |  type   
      --------+------------+---------
            1 | last_value | bigint
            2 | log_cnt    | bigint
            3 | is_called  | boolean
      (3 rows)

       seqstart | seqincrement | seqmin | seqcache | seqcycle 
      ----------+--------------+--------+----------+----------
              5 |            3 |      1 |        1 | f
      (1 row)

       last_value | log_cnt | is_called 
      ------------+---------+-----------
                5 |       0 | f
      (1 row)

       relkind | relnatts | no_file | its_type | relam 
      ---------+----------+---------+----------+-------
       c       |        2 | t       | t3_c     |     0
      (1 row)

       relname | relkind | it_has_a_file | relispartition | relhassubclass 
      ---------+---------+---------------+----------------+----------------
       t3_p    | p       | f             | f              | t
       t3_p_a  | r       | t             | t              | f
       t3_p_b  | r       | t             | t              | f
      (3 rows)

      t3_p_a|FOR VALUES IN ('north')
      t3_p_b|DEFAULT
       partstrat | partnatts | partattrs | there_is_a_default 
      -----------+-----------+-----------+--------------------
       l         |         1 | 2         | t
      (1 row)

      t3_p_a|t3_p|1
      t3_p_b|t3_p|1
       relkind | relnatts | it_has_pages | access_method | relhasindex 
      ---------+----------+--------------+---------------+-------------
       i       |        1 | t            | btree         | f
      (1 row)

       indnatts | indnkeyatts | indisunique | indisprimary | indisexclusion | indimmediate | indisvalid | indisready | indislive 
      ----------+-------------+-------------+--------------+----------------+--------------+------------+------------+-----------
              1 |           1 | f           | f            | f              | t            | t          | t          | t
      (1 row)

      2|100|0
       indnatts | indnkeyatts | indisunique 
      ----------+-------------+-------------
              2 |           1 | t
      (1 row)

      1|id
      2|name
      (kind = 'plain'::text)
      0|lower(name)
            conname       | contype | conkey | names_the_index 
      --------------------+---------+--------+-----------------
       t3_t_id_not_null   | n       | {1}    | f
       t3_t_name_not_null | n       | {2}    | f
       t3_t_pkey          | p       | {1}    | t
      (3 rows)

      CREATE TABLE
       relname | relpersistence | in_a_temp_schema 
      ---------+----------------+------------------
       t3_t    | p              | f
       t3_tmp  | t              | t
       t3_u    | u              | f
      (3 rows)

      0
  - name: "The catalogue read, and refused"
    run: cd /home/learner/lab/cat3 && test -s catalog.txt && cat catalog.txt
    expect: |
      34
      25
          relname     | relisshared | mapped | relhasindex 
      ----------------+-------------+--------+-------------
       pg_attribute   | f           | t      | t
       pg_authid      | t           | t      | t
       pg_class       | f           | t      | t
       pg_database    | t           | t      | t
       pg_description | f           | f      | t
      (5 rows)

      pg_attribute_relid_attnam_index|CREATE UNIQUE INDEX pg_attribute_relid_attnam_index ON pg_catalog.pg_attribute USING btree (attrelid, attname)
      pg_attribute_relid_attnum_index|CREATE UNIQUE INDEX pg_attribute_relid_attnum_index ON pg_catalog.pg_attribute USING btree (attrelid, attnum)
      t|t|2
      ERROR:  permission denied: "pg_class" is a system catalog
      ERROR:  permission denied: "pg_attribute" is a system catalog
      off
      ERROR:  permission denied for table pg_class
      1
      64
      601
         relname    | relnatts 
      --------------+----------
       pg_class     |       34
       pg_type      |       32
       pg_statistic |       31
      (3 rows)

      0
      0
  - name: "The same table in MySQL"
    run: cd /home/learner/lab/cat3 && test -s mysql.txt && cat mysql.txt
    expect: |
      TABLE_NAME	TABLE_TYPE	ENGINE	ROW_FORMAT	TABLE_COLLATION
      t3_t	BASE TABLE	InnoDB	Dynamic	utf8mb4_0900_ai_ci
      COLUMN_NAME	ORDINAL_POSITION	DATA_TYPE	COLUMN_TYPE	IS_NULLABLE	COLUMN_DEFAULT	EXTRA
      id	1	int	int	NO	NULL	
      name	2	varchar	varchar(60)	NO	NULL	
      price	3	decimal	decimal(10,2)	YES	NULL	
      made_on	4	date	date	YES	curdate()	DEFAULT_GENERATED
      note	5	text	text	YES	NULL	
      ERROR 3554 (HY000) at line 1: Access to data dictionary table 'mysql.tables' is rejected.
      it_has_an_id	name	n_cols	row_format	space_type
      1	learner/t3_t	8	Dynamic	Single
      name	pos	mtype	len
      id	0	6	4
      name	1	12	240
      price	2	3	5
      made_on	3	6	3
      note	4	5	10
      COLUMN_NAME	ORDINAL_POSITION
      id	1
      name	2
      made_on	3
      note	4
      name	pos
      id	0
      name	1
      made_on	2
      note	3
      price	4
      tables_left
      0
  - name: "And in SQLite"
    run: cd /home/learner/lab/cat3 && test -s sqlite.txt && cat sqlite.txt
    expect: |
      +-------+-----------+----------+----------+
      | type  |   name    | tbl_name | rootpage |
      +-------+-----------+----------+----------+
      | table | t3_t      | t3_t     | 2        |
      | index | t3_t_name | t3_t     | 3        |
      +-------+-----------+----------+----------+
      CREATE TABLE t3_t (id integer primary key, name text not null, price real, made_on text default current_date, note text)
      +-----+---------+---------+---------+--------------+----+
      | cid |  name   |  type   | notnull |  dflt_value  | pk |
      +-----+---------+---------+---------+--------------+----+
      | 0   | id      | INTEGER | 0       |              | 1  |
      | 1   | name    | TEXT    | 1       |              | 0  |
      | 2   | price   | REAL    | 0       |              | 0  |
      | 3   | made_on | TEXT    | 0       | current_date | 0  |
      | 4   | note    | TEXT    | 0       |              | 0  |
      +-----+---------+---------+---------+--------------+----+
      +--------+---------------+-------+------+----+--------+
      | schema |     name      | type  | ncol | wr | strict |
      +--------+---------------+-------+------+----+--------+
      | main   | t3_t          | table | 5    | 0  | 0      |
      | main   | sqlite_schema | table | 5    | 0  | 0      |
      +--------+---------------+-------+------+----+--------+
      +-----+-----------+--------+--------+---------+
      | seq |   name    | unique | origin | partial |
      +-----+-----------+--------+--------+---------+
      | 0   | t3_t_name | 0      | c      | 0       |
      +-----+-----------+--------+--------+---------+
      +-------+-----+------+
      | seqno | cid | name |
      +-------+-----+------+
      | 0     | 1   | name |
      +-------+-----+------+
      +-----+-------------+------+---------+------------+----+--------+
      | cid |    name     | type | notnull | dflt_value | pk | hidden |
      +-----+-------------+------+---------+------------+----+--------+
      | 0   | w           | INT  | 0       |            | 0  | 0      |
      | 1   | h           | INT  | 0       |            | 0  | 0      |
      | 2   | area        | INT  | 0       |            | 0  | 2      |
      | 3   | stored_area | INT  | 0       |            | 0  | 3      |
      +-----+-------------+------+---------+------------+----+--------+
      +-----+---------+---------+---------+--------------+----+
      | cid |  name   |  type   | notnull |  dflt_value  | pk |
      +-----+---------+---------+---------+--------------+----+
      | 0   | id      | INTEGER | 0       |              | 1  |
      | 1   | name    | TEXT    | 1       |              | 0  |
      | 2   | made_on | TEXT    | 0       | current_date | 0  |
      | 3   | note    | TEXT    | 0       |              | 0  |
      +-----+---------+---------+---------+--------------+----+
      CREATE TABLE t3_t (id integer primary key, name text not null, made_on text default current_date, note text)
      +----+----+--------+
      | id | id |  name  |
      +----+----+--------+
      | 1  | 1  | first  |
      | 2  | 2  | second |
      +----+----+--------+
      +-----------------------+
      | a_column_called_rowid |
      +-----------------------+
      | 0                     |
      +-----------------------+
      66
      3
      ls: cannot access 't3.db': No such file or directory
```
