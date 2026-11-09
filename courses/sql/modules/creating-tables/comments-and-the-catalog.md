---
id: comments-and-the-catalog
title: "Comments and the catalog"
summary: "Where a schema keeps what it knows about itself. The COMMENT statement and the one catalog table every comment lands in, the backslash commands that show it and the ones that do not, the two catalogs that answer questions about your tables, which one hides what you may not use, and how to read a column list out of either by hand."
minutes: 35
objectives:
  - Attach a comment to a table, a column, a constraint, an index, a view, a function and a database
  - Read a comment back with obj_description and col_description, and find the row behind it
  - Remove a comment, and say what a rollback and a DROP do to one
  - Query information_schema for a table's columns, types and constraints
  - Query pg_catalog for the same answers, and name what each catalog has that the other does not
  - Explain why information_schema shows a role fewer tables than pg_class does
sources:
  - title: "PostgreSQL COMMENT"
    url: https://www.postgresql.org/docs/18/sql-comment.html
  - title: "PostgreSQL the information schema"
    url: https://www.postgresql.org/docs/18/information-schema.html
  - title: "PostgreSQL system catalogs"
    url: https://www.postgresql.org/docs/18/catalogs.html
resources:
  - title: "PostgreSQL pg_description"
    url: https://www.postgresql.org/docs/18/catalog-pg-description.html
    kind: reference
  - title: "PostgreSQL object identifier types"
    url: https://www.postgresql.org/docs/18/datatype-oid.html
    kind: reference
  - title: "PostgreSQL psql"
    url: https://www.postgresql.org/docs/18/app-psql.html
    kind: reference
---

A table name is eight characters of documentation and the only documentation most tables ever get.
`pages` is an integer, and nothing in the schema says whether a null means an unknown page count or
a book with no pages at all. The person who knew left, and the comment they wrote went with the
ticket.

The server has somewhere to put that sentence. `COMMENT ON` attaches text to almost any object in
the database, and the text lives in the catalog beside the object, not in a wiki next to it. It is
dumped with the schema, it arrives in every restore, and `psql` prints it when you look the object
up. [[backup-and-restore]] has what a dump carries.

Reading the schema back out is the other half of the same skill. There are two catalogs to ask.
`information_schema` is the one the SQL standard defines, the same views in every standard-shaped
database, carefully polite about what you are allowed to know. `pg_catalog` is the server's own
bookkeeping, where the real columns live, under names like `relnamespace` and `attnotnull`. This
lesson writes comments, finds where they land, and then reads one table out of both catalogs so you
can see what each one is for.

## A sentence attached to a table

Make a table worth documenting, then say the two things about it that the column names cannot:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS cc_t CASCADE"
$ psql -c "CREATE TABLE cc_t (id int PRIMARY KEY, title text NOT NULL, pages int)"
CREATE TABLE
$ psql -c "COMMENT ON TABLE cc_t IS 'One row per book on the shelf'"
COMMENT
$ psql -c "COMMENT ON COLUMN cc_t.pages IS 'Printed pages, null when unknown'"
COMMENT
```

`COMMENT` is the whole tag. It is not `UPDATE 1`, because there is no row count to report that would
mean anything, and it is the same tag whether you set a comment, changed one or removed it.

Two functions read them back. `obj_description` takes the object, `col_description` takes the object
and a column number:

```console runnable
$ psql -tA -c "select obj_description('cc_t'::regclass)"
One row per book on the shelf
$ psql -tA -c "select col_description('cc_t'::regclass, 3)"
Printed pages, null when unknown
```

The `3` is the column's position, not its name, which is the first sign that comments are stored
positionally. `'cc_t'::regclass` is a cast from text to an object identifier, and it is how you name
a relation to any function in the catalog.

## Where the sentence actually lives

Every comment in the database is a row in one table, `pg_description`. The table's own comment and
the column's comment are two rows that differ in one small integer:

```console runnable
$ psql -tA -F '|' -c "select objoid::regclass::text, classoid::regclass::text, objsubid, description from pg_description where objoid = 'cc_t'::regclass order by objsubid"
cc_t|pg_class|0|One row per book on the shelf
cc_t|pg_class|3|Printed pages, null when unknown
```

Three columns identify the thing being described. `objoid` is the object's own identifier, here the
table's. `classoid` says which catalog that identifier is a row of, here `pg_class`, the catalog of
relations. `objsubid` is `0` for the object itself and the column number for a column. Those three
together are the key, and the server enforces it:

```console runnable
$ psql -tA -c "select indexdef from pg_indexes where tablename = 'pg_description'"
CREATE UNIQUE INDEX pg_description_o_c_o_index ON pg_catalog.pg_description USING btree (objoid, classoid, objsubid)
```

`classoid` is in that key because object identifiers are only unique within a catalog. A function
and a table can share a number, so asking for a comment means saying which catalog you mean.
`obj_description` has a two-argument form for exactly that, and the one-argument form you have
already used is the two-argument form with `pg_class` assumed:

```console runnable
$ psql -tA -c "select obj_description('cc_t'::regclass, 'pg_class')"
One row per book on the shelf
$ psql -tA -c "select obj_description('cc_t'::regclass, 'pg_proc') is null"
t
```

Asking the wrong catalog is not an error. It is a null, which is the kind of answer worth knowing
about before you build a report on it. [[the-catalogs]] takes `pg_description` and its neighbours
apart properly.

## Which command shows it

A table comment and a column comment come back from different `psql` commands, and knowing which is
which saves a lot of confusion. `\d+` prints a Description column for the columns, and says nothing
about the table:

```console runnable
$ psql -c "\d+ cc_t"
                                                     Table "public.cc_t"
 Column |  Type   | Collation | Nullable | Default | Storage  | Compression | Stats target |           Description
--------+---------+-----------+----------+---------+----------+-------------+--------------+----------------------------------
 id     | integer |           | not null |         | plain    |             |              |
 title  | text    |           | not null |         | extended |             |              |
 pages  | integer |           |          |         | plain    |             |              | Printed pages, null when unknown
Indexes:
    "cc_t_pkey" PRIMARY KEY, btree (id)
Not-null constraints:
    "cc_t_id_not_null" NOT NULL "id"
    "cc_t_title_not_null" NOT NULL "title"
Access method: heap

```

The table's own comment is in the listing commands instead, the ones that show one row per object:

```console runnable
$ psql -c "\dt+ cc_t"
                                               List of tables
 Schema | Name | Type  |  Owner  | Persistence | Access method |    Size    |          Description
--------+------+-------+---------+-------------+---------------+------------+-------------------------------
 public | cc_t | table | learner | permanent   | heap          | 8192 bytes | One row per book on the shelf
(1 row)

```

And `\dd`, which is named after descriptions and sounds like the obvious one to reach for, shows
neither:

```console runnable
$ psql -c "\dd cc_t"
         Object descriptions
 Schema | Name | Object | Description
--------+------+--------+-------------
(0 rows)

```

`\dd` is for the object kinds that have no listing command of their own. Constraints, rules,
triggers and operator classes end up there, and tables, columns, indexes and views are covered
elsewhere. There is a constraint comment later in this lesson that makes `\dd` print something.

## Setting one to nothing

There is no `UNCOMMENT`. You set the comment to null, and the row goes away:

```console runnable
$ psql -tA -c "select count(*) from pg_description where objoid = 'cc_t'::regclass"
2
$ psql -c "COMMENT ON COLUMN cc_t.pages IS NULL"
COMMENT
$ psql -tA -c "select count(*) from pg_description where objoid = 'cc_t'::regclass"
1
```

The empty string does the same thing, which is friendlier than it sounds. A comment of `''` is not
stored as an empty description that reports as present and reads as blank:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS cc_e"
$ psql -q -c "CREATE TABLE cc_e (a int)"
$ psql -q -c "COMMENT ON TABLE cc_e IS ''"
$ psql -tA -c "select count(*) from pg_description where objoid = 'cc_e'::regclass"
0
$ psql -q -c "DROP TABLE IF EXISTS cc_e"
$ psql -q -c "COMMENT ON COLUMN cc_t.pages IS 'Printed pages, null when unknown'"
```

## It is a transaction like everything else

A comment is a catalog row, and catalog rows obey the transaction they were written in. This is
worth proving because the sequence you met earlier in this module does not:

```console runnable
$ printf "BEGIN;\nCOMMENT ON TABLE cc_t IS 'rolled back';\nselect obj_description('cc_t'::regclass);\nROLLBACK;\nselect obj_description('cc_t'::regclass);\n" | psql -tA
BEGIN
COMMENT
rolled back
ROLLBACK
One row per book on the shelf
```

Inside the transaction the new text is what every statement sees. After the rollback the old text is
back, because the row that replaced it was never committed. Documentation can therefore ride along
in the same migration as the change it documents, and fail with it, which is the habit
[[migrations]] builds on.

## It dies with the object

A comment is not a separate thing that outlives what it describes. Take a table's identifier, drop
the table, and look for the row:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS cc_tmp"
$ psql -q -c "CREATE TABLE cc_tmp (a int)"
$ psql -q -c "COMMENT ON TABLE cc_tmp IS 'here for a moment'"
$ CC_OID=$(psql -tAc "select oid from pg_class where relname = 'cc_tmp'")
$ psql -tAc "select count(*) from pg_description where objoid = $CC_OID"
1
$ psql -c "DROP TABLE cc_tmp"
DROP TABLE
$ psql -tAc "select count(*) from pg_description where objoid = $CC_OID"
0
```

That is the one thing to watch in a migration that rebuilds a table instead of altering it. Drop and
recreate, and every comment on the table and on all of its columns is gone, with nothing in the log
to say so. The same applies to a `CREATE TABLE AS` copy, which starts with no comments at all.
[[changing-a-live-schema]] has the alternative, which is to alter the table instead of rebuilding
it.

## Quoting what you want to say

The comment is a string literal, so a quote inside it is doubled, exactly as in any other string:

```console runnable
$ psql -c "COMMENT ON TABLE cc_t IS 'a shelf''s worth of books'"
COMMENT
$ psql -tA -c "select obj_description('cc_t'::regclass)"
a shelf's worth of books
```

Newlines are allowed, and the escape-string syntax is the shortest way to get one in from a
command line:

```console runnable
$ psql -c "COMMENT ON TABLE cc_t IS E'line one\nline two'"
COMMENT
$ psql -tA -c "select obj_description('cc_t'::regclass)"
line one
line two
$ psql -tA -c "select length(obj_description('cc_t'::regclass))"
17
```

Seventeen characters for two lines of eight, because the newline between them is a character like
any other. `psql` keeps the shape when it prints the row, and marks the wrap with a plus sign:

```console runnable
$ psql -c "\dt+ cc_t"
                                      List of tables
 Schema | Name | Type  |  Owner  | Persistence | Access method |    Size    | Description
--------+------+-------+---------+-------------+---------------+------------+-------------
 public | cc_t | table | learner | permanent   | heap          | 8192 bytes | line one   +
        |      |       |         |             |               |            | line two
(1 row)

$ psql -q -c "COMMENT ON TABLE cc_t IS 'One row per book on the shelf'"
```

There is no length limit worth planning around. The column is `text`, so a paragraph is as legal as
a sentence, and the only reason to keep it short is that the listing commands get hard to read.

## Everything else you can comment on

Almost every object in the database takes a comment, and the statement names the object the same way
the `CREATE` did. A constraint needs the table it belongs to, because constraint names are only
unique per table:

```console runnable
$ psql -c "COMMENT ON CONSTRAINT cc_t_pkey ON cc_t IS 'The shelf number, one book to a slot'"
COMMENT
$ psql -c "\dd cc_t*"
                             Object descriptions
 Schema |   Name    |      Object      |             Description
--------+-----------+------------------+--------------------------------------
 public | cc_t_pkey | table constraint | The shelf number, one book to a slot
(1 row)

```

There is `\dd` finally earning its name. The row lands in the same `pg_description`, with a
different `classoid`:

```console runnable
$ psql -tA -F '|' -c "select classoid::regclass::text, objsubid, description from pg_description where objoid in (select oid from pg_constraint where conname = 'cc_t_pkey')"
pg_constraint|0|The shelf number, one book to a slot
```

An index and a view each have their own listing command, and each shows its own comment there:

```console runnable
$ psql -q -c "DROP INDEX IF EXISTS cc_t_title_idx"
$ psql -q -c "CREATE INDEX cc_t_title_idx ON cc_t (title)"
$ psql -c "COMMENT ON INDEX cc_t_title_idx IS 'For the title search box'"
COMMENT
$ psql -c "\di+ cc_t_title_idx"
                                                     List of indexes
 Schema |      Name      | Type  |  Owner  | Table | Persistence | Access method |    Size    |       Description
--------+----------------+-------+---------+-------+-------------+---------------+------------+--------------------------
 public | cc_t_title_idx | index | learner | cc_t  | permanent   | btree         | 8192 bytes | For the title search box
(1 row)

```

```console runnable
$ psql -q -c "DROP VIEW IF EXISTS cc_v"
$ psql -q -c "CREATE VIEW cc_v AS SELECT id, title FROM cc_t"
$ psql -q -c "COMMENT ON VIEW cc_v IS 'Titles only'"
$ psql -q -c "COMMENT ON COLUMN cc_v.title IS 'copied from the table'"
$ psql -c "\dv+ cc_v"
                            List of views
 Schema | Name | Type |  Owner  | Persistence |  Size   | Description
--------+------+------+---------+-------------+---------+-------------
 public | cc_v | view | learner | permanent   | 0 bytes | Titles only
(1 row)

```

A view's columns take comments too, and they are not copied from the table the view reads. That one
came from the `COMMENT ON COLUMN cc_v.title` above, and `\d+` shows it where it shows any column
comment:

```console runnable
$ psql -c "\d+ cc_v"
                                  View "public.cc_v"
 Column |  Type   | Collation | Nullable | Default | Storage  |      Description
--------+---------+-----------+----------+---------+----------+-----------------------
 id     | integer |           |          |         | plain    |
 title  | text    |           |          |         | extended | copied from the table
View definition:
 SELECT id,
    title
   FROM cc_t;
```

A function is named with its argument types, because a name alone may mean several functions:

```console runnable
$ psql -q -c "DROP FUNCTION IF EXISTS cc_half(int)"
$ psql -q -c "CREATE FUNCTION cc_half(n int) RETURNS int LANGUAGE sql IMMUTABLE AS 'select n / 2'"
$ psql -c "COMMENT ON FUNCTION cc_half(int) IS 'Halves, rounding down'"
COMMENT
$ psql -tA -F '|' -c "select p.proname, obj_description(p.oid, 'pg_proc') from pg_proc p where p.proname = 'cc_half'"
cc_half|Halves, rounding down
```

[[functions-and-procedures]] has the rest of what a function's signature means here. A schema is
an object like any other:

```console runnable
$ psql -c "COMMENT ON SCHEMA public IS 'the default schema'"
COMMENT
$ psql -tA -c "select obj_description('public'::regnamespace, 'pg_namespace')"
the default schema
```

And then there are the objects that do not belong to one database. A database, a role or a
tablespace is shared by the whole cluster, so its comment cannot live in a per-database table. It
goes to `pg_shdescription` instead, and a different function reads it:

```console runnable
$ psql -c "COMMENT ON DATABASE learner IS 'the lab database'"
COMMENT
$ psql -tA -F '|' -c "select d.datname, s.description from pg_shdescription s join pg_database d on d.oid = s.objoid where d.datname = current_database()"
learner|the lab database
$ psql -tA -c "select shobj_description((select oid from pg_database where datname = current_database()), 'pg_database')"
the lab database
```

The `sh` in both names is for shared. If you ever go looking for a database comment in
`pg_description` and find nothing, that is why.

## Who is allowed to write one

Commenting on an object requires owning it. Not write access to the table, not membership in a
group that can read it: ownership. Make a role with nothing granted to it and try:

```console runnable
$ psql -q -c "DROP ROLE IF EXISTS cc_guest"
$ psql -c "CREATE ROLE cc_guest"
CREATE ROLE
$ printf "SET ROLE cc_guest;\nCOMMENT ON TABLE cc_t IS 'mine now';\nRESET ROLE;\n" | psql -tA
SET
ERROR:  must be owner of table cc_t
RESET
$ psql -tA -c "select obj_description('cc_t'::regclass)"
One row per book on the shelf
```

`SET ROLE` is the cheapest way to see the database as somebody else without opening a second
connection, and it is how the rest of this lesson checks what a role can see. The role is still
there, with no privileges at all, which makes it the perfect test subject for the catalog.
[[roles-and-security]] has ownership, membership and what each one lets you do.

## Two catalogs, and only one of them is in your path

`pg_catalog` is always searched, whether or not you mention it, and it is searched before anything
you listed. `information_schema` is not searched at all unless you put it there:

```console runnable
$ psql -tA -c "show search_path"
"$user", public
$ psql -c "select count(*) from tables"
ERROR:  relation "tables" does not exist
LINE 1: select count(*) from tables
                             ^
$ psql -tA -c "select count(*) from information_schema.tables where table_name = 'cc_t'"
1
$ psql -tA -c "select count(*) from pg_class where relname = 'cc_t'"
1
```

`pg_class` resolved with no schema name and `tables` did not. The implicit search of `pg_catalog`
also means a table of your own with a catalog's name is reachable only when you qualify it:

```console runnable
$ psql -c "CREATE TABLE pg_class (a int)"
CREATE TABLE
$ psql -tA -c "select count(*) > 300 from pg_class"
t
$ psql -tA -c "select count(*) from public.pg_class"
0
$ psql -q -c "DROP TABLE public.pg_class"
```

Three hundred and something rows from the one you did not qualify, zero from the empty table you
just made. Nothing warned you on the way in, and nothing will warn the next person reading the
query. The lesson is not that the server should stop you; it is that `pg_` is a prefix to leave
alone.

## What information_schema answers well

Make a table with something in every interesting column, and ask the standard catalog about it:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS cc_wide CASCADE"
$ psql -q -c "CREATE TABLE cc_wide (id int GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY, code varchar(8) NOT NULL, price numeric(10,2) DEFAULT 0, made timestamptz DEFAULT now(), total numeric GENERATED ALWAYS AS (price * 2) STORED)"
$ psql -tA -F '|' -c "select column_name, data_type, character_maximum_length, numeric_precision, numeric_scale, datetime_precision from information_schema.columns where table_name = 'cc_wide' order by ordinal_position"
id|integer||32|0|
code|character varying|8|||
price|numeric||10|2|
made|timestamp with time zone||||6
total|numeric||||
```

Every type is spelled the way the standard spells it, and the modifiers are broken out into separate
columns instead of being hidden in a type name. `varchar(8)` becomes `character varying` with a
maximum length of 8. `numeric(10,2)` becomes a precision and a scale. `timestamptz` becomes
`timestamp with time zone` with a datetime precision of 6, which is the six digits of fractional
seconds it stores. A bare `numeric` has no precision at all, which is exactly the difference between
it and `numeric(10,2)`.

The same view knows about defaults, identity and generation:

```console runnable
$ psql -tA -F '|' -c "select column_name, udt_name, column_default, is_identity, identity_generation, is_generated, generation_expression from information_schema.columns where table_name = 'cc_wide' order by ordinal_position"
id|int4||YES|BY DEFAULT|NEVER|
code|varchar||NO||NEVER|
price|numeric|0|NO||NEVER|
made|timestamptz|now()|NO||NEVER|
total|numeric||NO||ALWAYS|(price * (2)::numeric)
```

`udt_name` is the escape hatch back to the server's own name for the type, which is how you find out
that `integer` is `int4` underneath. Note what the identity column's `column_default` says, which is
nothing: an identity column has no default in the standard's sense, which is the same fact you
measured earlier in this module from the other side.

Those `YES` and `NO` values are not booleans, and the view's columns are not `text`:

```console runnable
$ psql -tA -F '|' -c "select pg_typeof(table_name), pg_typeof(is_insertable_into) from information_schema.tables limit 1"
information_schema.sql_identifier|information_schema.yes_or_no
```

The standard defines its own domains for these, and the server enforces them, so a `WHERE` clause
that treats one as a boolean is rejected:

```console runnable
$ psql -c "select count(*) from information_schema.tables where table_name = 'cc_t' and is_insertable_into"
ERROR:  argument of AND must be type boolean, not type information_schema.yes_or_no
LINE 1: ...ation_schema.tables where table_name = 'cc_t' and is_inserta...
                                                             ^
```

Compare it to the string, or cast it. Both work, and the cast is the one that reads like what you
meant:

```console runnable
$ psql -tA -c "select count(*) from information_schema.tables where table_name = 'cc_t' and is_insertable_into = 'YES'"
1
$ psql -tA -c "select count(*) from information_schema.tables where table_name = 'cc_t' and cast(is_insertable_into as boolean)"
1
```

## What pg_catalog answers better

The same table out of the server's own catalog is one join and a function call. `pg_attribute` has a
row per column, `format_type` turns a type identifier and its modifier back into the name you would
write, and the default expression is a separate catalog you reach with `pg_get_expr`:

```console runnable
$ psql -tA -F '|' -c "select a.attname, format_type(a.atttypid, a.atttypmod), a.attnotnull, a.attidentity, a.attgenerated, pg_get_expr(d.adbin, d.adrelid) from pg_attribute a left join pg_attrdef d on d.adrelid = a.attrelid and d.adnum = a.attnum where a.attrelid = 'cc_wide'::regclass and a.attnum > 0 order by a.attnum"
id|integer|t|d||
code|character varying(8)|t|||
price|numeric(10,2)|f|||0
made|timestamp with time zone|f|||now()
total|numeric|f||s|(price * (2)::numeric)
```

Everything is a single character here. `attnotnull` is `t` or `f` rather than `YES` or `NO`.
`attidentity` is `d` for an identity declared `BY DEFAULT` and `a` for one declared `ALWAYS`.
`attgenerated` is `s` for stored, and empty for a column that generates nothing. The type comes back
as `character varying(8)`, modifier included, the way `CREATE TABLE` wanted it.

Two more things about that query are worth copying. `attnum > 0` skips the system columns, which have
negative numbers, and a real query also wants `and not a.attisdropped`, because a dropped column
leaves its row behind. The `left join` is a left join because most columns have no default row at
all.

## Constraints, from both sides

The standard's view of the constraints on `cc_wide` is three rows, and two of them are a surprise:

```console runnable
$ psql -tA -F '|' -c "select constraint_name, constraint_type from information_schema.table_constraints where table_name = 'cc_wide' order by constraint_name"
cc_wide_code_not_null|CHECK
cc_wide_id_not_null|CHECK
cc_wide_pkey|PRIMARY KEY
```

The standard has no NOT NULL constraint type. A NOT NULL is a check constraint that happens to say
`column IS NOT NULL`, so that is what the view reports. The server's own catalog keeps them apart:

```console runnable
$ psql -tA -F '|' -c "select conname, contype, pg_get_constraintdef(oid) from pg_constraint where conrelid = 'cc_wide'::regclass order by conname"
cc_wide_code_not_null|n|NOT NULL code
cc_wide_id_not_null|n|NOT NULL id
cc_wide_pkey|p|PRIMARY KEY (id)
```

`contype` is `n` for a not-null, `p` for a primary key, `f` for a foreign key, `c` for a real check
and `u` for a unique constraint, which is the set [[constraints]] works through. `pg_get_constraintdef` is the other half of the trade: one function
call gives you the clause as you would write it, instead of a set of columns you have to assemble.

A foreign key shows the difference clearly. Out of `information_schema` it takes four views joined
together, one each for the constraint, its columns, the columns it points at and the actions:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS cc_kid CASCADE"
$ psql -q -c "CREATE TABLE cc_kid (id int PRIMARY KEY, book int REFERENCES cc_t (id) ON DELETE CASCADE)"
$ psql -tA -F '|' -c "select tc.constraint_name, tc.constraint_type, kcu.column_name, ccu.table_name as refs, rc.delete_rule from information_schema.table_constraints tc join information_schema.key_column_usage kcu on kcu.constraint_name = tc.constraint_name join information_schema.constraint_column_usage ccu on ccu.constraint_name = tc.constraint_name join information_schema.referential_constraints rc on rc.constraint_name = tc.constraint_name where tc.table_name = 'cc_kid'"
cc_kid_book_fkey|FOREIGN KEY|book|cc_t|CASCADE
```

Out of `pg_catalog` it is one row and one function:

```console runnable
$ psql -tA -F '|' -c "select conname, pg_get_constraintdef(oid) from pg_constraint where conrelid = 'cc_kid'::regclass and contype = 'f'"
cc_kid_book_fkey|FOREIGN KEY (book) REFERENCES cc_t(id) ON DELETE CASCADE
```

The standard's version is portable and the server's version is shorter. That is the whole trade, and
it is the reason to know both. A migration tool that has to run on four databases uses the first. A
script you are writing for this server tonight uses the second.

There is a family of these definition functions, and they all take an object identifier.
`pg_get_indexdef` prints an index, `pg_get_viewdef` prints a view, and `pg_get_constraintdef` you
have met:

```console runnable
$ psql -tA -F '|' -c "select indexrelid::regclass::text, pg_get_indexdef(indexrelid) from pg_index where indrelid = 'cc_t'::regclass order by 1"
cc_t_pkey|CREATE UNIQUE INDEX cc_t_pkey ON public.cc_t USING btree (id)
cc_t_title_idx|CREATE INDEX cc_t_title_idx ON public.cc_t USING btree (title)
$ psql -tA -c "select pg_get_viewdef('cc_v'::regclass, true)"
 SELECT id,
    title
   FROM cc_t;
```

`information_schema.views` has the same definition text in a column, which is the standard's answer
to the same question, and [[views]] has what the server does to the text on the way in:

```console runnable
$ psql -tA -F '|' -c "select table_name, view_definition from information_schema.views where table_name = 'cc_v'"
cc_v| SELECT id,
    title
   FROM cc_t;
```

## What information_schema will not tell you

It has no idea about your comments. Not in `tables`, not in `columns`, not anywhere:

```console runnable
$ psql -tA -c "select count(*) from information_schema.columns where table_schema = 'information_schema' and table_name in ('tables', 'columns') and column_name like '%comment%'"
0
$ psql -tA -F '|' -c "select table_name, column_name from information_schema.columns where table_schema = 'information_schema' and column_name like '%comment%' order by table_name"
sql_features|comments
sql_implementation_info|comments
sql_parts|comments
sql_sizing|comments
```

The four columns in the whole schema with `comment` in the name are notes about the SQL standard
itself, which [[the-standard-and-the-versions]] reads for what it is worth, and not about your
tables. Comments are a PostgreSQL extension to the standard, so they live
only in `pg_description`. Any inventory you build out of `information_schema` alone has no
documentation in it.

The second thing it will not tell you is anything you have no privilege on. This is the real
difference between the two catalogs, and it is easy to measure. The guest role from earlier owns
nothing and has been granted nothing:

```console runnable
$ printf "SET ROLE cc_guest;\nselect count(*) from information_schema.tables where table_name = 'cc_t';\nselect count(*) from pg_class where relname = 'cc_t';\nRESET ROLE;\n" | psql -tA
SET
0
1
RESET
```

Zero rows from the standard catalog and one from the server's. The table has not moved. Grant the
role a single privilege on it and ask again:

```console runnable
$ psql -q -c "GRANT SELECT ON cc_t TO cc_guest"
$ printf "SET ROLE cc_guest;\nselect count(*) from information_schema.tables where table_name = 'cc_t';\nselect privilege_type from information_schema.table_privileges where table_name = 'cc_t' and grantee = 'cc_guest';\nRESET ROLE;\n" | psql -tA
SET
1
SELECT
RESET
$ psql -q -c "REVOKE SELECT ON cc_t FROM cc_guest"
$ psql -q -c "DROP ROLE IF EXISTS cc_guest"
```

That is `information_schema` doing its job. Every view in it filters by what the current role may
use, which makes it the right thing to show a user and the wrong thing to audit a database with.
`pg_catalog` filters nothing, which makes it the opposite. An application that asks
`information_schema` whether a table exists and gets no row has learnt that it cannot use the
table, not that the table is missing.

## The catalog is documented too

The comments you have been writing go in the same table as the ones that shipped with the server,
and the server shipped thousands:

```console runnable
$ psql -tA -c "select count(*) > 1000 from pg_description"
t
$ psql -tA -F '|' -c "select classoid::regclass::text from pg_description group by 1 order by count(*) desc limit 3"
pg_proc
pg_collation
pg_operator
```

Functions, collations and operators, in that order. So the one-line description of a built-in
function is a comment like any other, readable with the same function you used on your own table:

```console runnable
$ psql -tA -c "select description from pg_description where objoid = 'now'::regproc and classoid = 'pg_proc'::regclass"
current transaction time
```

The catalog tables themselves are not described, which is worth knowing before you go looking:

```console runnable
$ psql -tA -c "select obj_description('pg_class'::regclass) is null"
t
```

## The backslash commands are only queries

Every `\d` command is SQL that `psql` sends for you, and `-E` prints it before the answer. This is
the fastest way to learn a catalog query you did not know you needed:

```console runnable
$ psql -E -c "\dn" | head -7
/******** QUERY *********/
SELECT n.nspname AS "Name",
  pg_catalog.pg_get_userbyid(n.nspowner) AS "Owner"
FROM pg_catalog.pg_namespace n
WHERE n.nspname !~ '^pg_' AND n.nspname <> 'information_schema'
ORDER BY 1;
/************************/
```

That is the whole of `\dn`. Bigger commands produce bigger queries, and `\d` on one table sends
several, but they are all readable and they all use the catalogs in this lesson. When you need a
query that lists something `psql` already lists, start by asking `psql` for its own.
[[psql-in-depth]] has the rest of the commands and the flags that change what they print.

## Reading a table out by hand

Put the pieces together and you can print what `\d` prints, for one table, in one query you control:

```console runnable
$ psql -tA -F '|' -c "select a.attnum, a.attname, format_type(a.atttypid, a.atttypmod) as type, a.attnotnull as notnull, col_description(a.attrelid, a.attnum) as about from pg_attribute a where a.attrelid = 'cc_t'::regclass and a.attnum > 0 and not a.attisdropped order by a.attnum"
1|id|integer|t|
2|title|text|t|
3|pages|integer|f|Printed pages, null when unknown
```

That is the column list, the types, the nullability and the documentation, in the order the table
stores them. `psql` says the same thing with a border around it:

```console runnable
$ psql -c "\d cc_t"
                Table "public.cc_t"
 Column |  Type   | Collation | Nullable | Default
--------+---------+-----------+----------+---------
 id     | integer |           | not null |
 title  | text    |           | not null |
 pages  | integer |           |          |
Indexes:
    "cc_t_pkey" PRIMARY KEY, btree (id)
    "cc_t_title_idx" btree (title)
Referenced by:
    TABLE "cc_kid" CONSTRAINT "cc_kid_book_fkey" FOREIGN KEY (book) REFERENCES cc_t(id) ON DELETE CASCADE
```

The difference is that the query is yours. It goes in a view, it joins to something else, it feeds a
report, and it does not care that the next version of `psql` changed a header.

## Names and numbers

Everything in the catalog points at everything else with object identifiers, and every catalog has a
cast that turns a number into a name and back. Five of them cover most work:

```console runnable
$ psql -tA -F '|' -c "select 'cc_t'::regclass::oid > 0 as has_oid, 'public'::regnamespace::text, 'now'::regproc::text, 'int4'::regtype::text, current_user::regrole::text"
t|public|now|integer|learner
```

`regclass` for relations, `regnamespace` for schemas, `regproc` for functions, `regtype` for types,
`regrole` for roles. Each one resolves through the search path on the way in and prints a qualified
name on the way out when it has to. `regtype` is also a translator: `int4` goes in and `integer`
comes out, because that is the name the standard uses.

The cast fails loudly on a name that is not there, which is usually what you want and occasionally
not:

```console runnable
$ psql -c "select 'cc_nope'::regclass"
ERROR:  relation "cc_nope" does not exist
LINE 1: select 'cc_nope'::regclass
               ^
$ psql -tA -c "select to_regclass('cc_nope') is null"
t
```

`to_regclass` is the quiet version, and there is a `to_regproc`, a `to_regtype` and a `to_regrole`
to match. Use them when a missing object is an answer rather than a failure, which is most of what a
script that inspects a schema does.

The same quietness applies to the `COMMENT` statement, which has no `IF EXISTS`:

```console runnable
$ psql -c "COMMENT ON TABLE cc_nope IS 'x'"
ERROR:  relation "cc_nope" does not exist
$ psql -c "COMMENT ON COLUMN cc_t.nope IS 'x'"
ERROR:  column "nope" of relation "cc_t" does not exist
```

## The same job in SQLite

SQLite has no `COMMENT` statement at all. The parser stops at the first word:

```console runnable
$ rm -f ~/lab/cc.db
$ sqlite3 ~/lab/cc.db "create table books (id integer primary key, title text not null, pages int);"
$ sqlite3 ~/lab/cc.db "comment on table books is 'one row per book';"
Error: in prepare, near "comment": syntax error
  comment on table books is 'one row per book';
  ^--- error here
```

What it has instead is better than nothing and worse than a catalog. `sqlite_master` keeps the exact
text of the statement that created each object, so an ordinary SQL comment inside the `CREATE`
survives in the schema:

```console runnable
$ sqlite3 ~/lab/cc.db "create table slots (id integer primary key /* the shelf slot */, title text not null);"
$ sqlite3 ~/lab/cc.db "select sql from sqlite_master where name = 'slots';"
CREATE TABLE slots (id integer primary key /* the shelf slot */, title text not null)
```

A multi-line definition keeps its line breaks and its end-of-line comments too, which is why a
SQLite schema is often laid out to be read:

```console runnable
$ printf 'create table notes (\n  id integer primary key,\n  body text not null -- what the reader wrote\n);\n' | sqlite3 ~/lab/cc.db
$ sqlite3 ~/lab/cc.db "select sql from sqlite_master where name = 'notes';"
CREATE TABLE notes (
  id integer primary key,
  body text not null -- what the reader wrote
)
```

The catch is that it is text, not data. Nothing parses it, nothing indexes it, and the column list
SQLite does hand you has no room for a description:

```console runnable
$ sqlite3 ~/lab/cc.db -cmd ".headers on" "select * from pragma_table_info('notes');"
cid|name|type|notnull|dflt_value|pk
0|id|INTEGER|0||1
1|body|TEXT|1||0
$ rm -f ~/lab/cc.db
```

Six columns, and the only way to the comment is to read the `CREATE TABLE` back out and find it
yourself. SQLite also has no `information_schema`: `sqlite_master`, the `pragma` functions and
`.schema` are the whole catalog. [[other-engines]] has the rest of the comparison.

## The same job in MySQL

MySQL has comments, and puts them somewhere else entirely: inside the column and table definition,
as part of the DDL, where a default or a `NOT NULL` would go.

```console runnable
$ mysql learner -e "drop table if exists cc_t; create table cc_t (id int primary key comment 'shelf slot', title varchar(200) not null, pages int comment 'printed pages, null when unknown') comment = 'one row per book on the shelf';"
$ mysql learner -e "select table_name, table_comment from information_schema.tables where table_schema = 'learner' and table_name = 'cc_t';"
TABLE_NAME	TABLE_COMMENT
cc_t	one row per book on the shelf
$ mysql learner -e "select column_name, column_comment from information_schema.columns where table_schema = 'learner' and table_name = 'cc_t' order by ordinal_position;"
COLUMN_NAME	COLUMN_COMMENT
id	shelf slot
title
pages	printed pages, null when unknown
```

MySQL has only the one catalog, and it is `information_schema`, extended well past the standard with
columns like `table_comment` that PostgreSQL's copy does not have. The comments come back out in the
DDL as well, because that is where they live:

```console runnable
$ mysql learner -e "show create table cc_t\G"
*************************** 1. row ***************************
       Table: cc_t
Create Table: CREATE TABLE `cc_t` (
  `id` int NOT NULL COMMENT 'shelf slot',
  `title` varchar(200) NOT NULL,
  `pages` int DEFAULT NULL COMMENT 'printed pages, null when unknown',
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='one row per book on the shelf'
$ mysql learner -e "show full columns from cc_t;"
Field	Type	Collation	Null	Key	Default	Extra	Privileges	Comment
id	int	NULL	NO	PRI	NULL		select,insert,update,references	shelf slot
title	varchar(200)	utf8mb4_0900_ai_ci	NO		NULL		select,insert,update,references
pages	int	NULL	YES		NULL		select,insert,update,references	printed pages, null when unknown
```

`show columns` leaves the comment out and `show full columns` puts it in, which is what the word
full means in half a dozen MySQL commands.

Changing a table comment is its own `ALTER`, and it is short:

```console runnable
$ mysql learner -e "alter table cc_t comment = 'the shelf itself';"
$ mysql learner -e "select table_comment from information_schema.tables where table_schema = 'learner' and table_name = 'cc_t';"
TABLE_COMMENT
the shelf itself
```

Changing a column comment is not. There is no statement for the comment alone, so you restate the
column, and anything you leave out of the restatement is dropped:

```console runnable
$ mysql learner -e "alter table cc_t modify column title varchar(200) comment 'the one on the spine';"
$ mysql learner -e "select column_name, is_nullable, column_comment from information_schema.columns where table_schema = 'learner' and table_name = 'cc_t' and column_name = 'title';"
COLUMN_NAME	IS_NULLABLE	COLUMN_COMMENT
title	YES	the one on the spine
```

The comment arrived and the `NOT NULL` left. `MODIFY COLUMN` replaces the definition with exactly
what you typed, and the column was declared `not null` at creation. One sentence of documentation
has quietly made the column nullable, and the only error you will ever get about it is an insert
that should have failed and did not. Restate the whole definition every time:

```console runnable
$ mysql learner -e "alter table cc_t modify column title varchar(200) not null comment 'the one on the spine';"
$ mysql learner -e "select column_name, is_nullable, column_comment from information_schema.columns where table_schema = 'learner' and table_name = 'cc_t' and column_name = 'title';"
COLUMN_NAME	IS_NULLABLE	COLUMN_COMMENT
title	NO	the one on the spine
```

Two smaller differences. The statement PostgreSQL uses is not accepted at all:

```console runnable
$ mysql learner -e "comment on table cc_t is 'nope';"
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'comment on table cc_t is 'nope'' at line 1
```

And the text has a hard limit, 1024 characters for a column and 2048 for a table, where PostgreSQL
has none:

```console runnable
$ mysql learner -e "alter table cc_t modify column pages int comment '$(python3 -c 'print("x" * 1025)')';"
ERROR 1629 (HY000) at line 1: Comment for field 'pages' is too long (max = 1024)
$ mysql learner -e "drop table if exists cc_t;"
```

## Putting the shelf away

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS cc_kid CASCADE"
$ psql -q -c "DROP TABLE IF EXISTS cc_wide CASCADE"
$ psql -q -c "DROP VIEW IF EXISTS cc_v"
$ psql -q -c "DROP TABLE IF EXISTS cc_t CASCADE"
$ psql -q -c "DROP FUNCTION IF EXISTS cc_half(int)"
$ psql -q -c "DROP ROLE IF EXISTS cc_guest"
$ psql -q -c "COMMENT ON SCHEMA public IS NULL"
$ psql -q -c "COMMENT ON DATABASE learner IS NULL"
$ psql -tAc "select count(*) from pg_class where relname like 'cc\_%'"
0
$ psql -tAc "select count(*) from pg_shdescription where objoid = (select oid from pg_database where datname = current_database())"
0
```

```quiz
id: cc-where
question: "You comment on a column. Where does the text end up?"
options:
  - text: "A row in pg_description, keyed by the table's identifier, the catalog that identifier belongs to, and the column number"
    correct: true
  - text: "A column of pg_attribute, beside the column's type and nullability"
  - text: "A column of information_schema.columns"
  - text: "A file next to the table's own file in the data directory"
explain: "Every comment in a database is one row of pg_description. The key is objoid plus classoid plus objsubid, which is why a column comment is positional and why asking for a comment means saying which catalog the identifier came from. Shared objects such as databases and roles go to pg_shdescription instead."
```

```quiz
id: cc-remove
question: "What removes a comment you no longer want?"
options:
  - text: "Setting it to null, or to the empty string, which both delete the row"
    correct: true
  - text: "UNCOMMENT ON TABLE, the statement that undoes COMMENT ON"
  - text: "DELETE FROM pg_description, which is the only way in"
  - text: "Nothing. A comment can be replaced but not removed"
explain: "COMMENT ON with IS NULL deletes the row, and so does IS with an empty string, which is not stored as a blank description. There is no UNCOMMENT, and writing to pg_description by hand is not how any of this is meant to be done."
```

```quiz
id: cc-rollback
question: "A migration opens a transaction, sets a new comment on a table, hits an error and rolls back. What does the catalog say afterwards?"
options:
  - text: "The old comment, because a comment is an ordinary catalog row and obeys the transaction"
    correct: true
  - text: "The new comment, because comments are written outside the transaction like sequence values"
  - text: "No comment at all, because the rollback deletes the row"
  - text: "The new comment, because the server has no way to undo a catalog change"
explain: "A comment is a row in a catalog table, written and rolled back like any other row. That is the difference from nextval, which ignores a rollback on purpose. Documentation can therefore travel in the same transaction as the change it documents and fail with it."
```

```quiz
id: cc-dd
question: "Which psql command prints a table's own comment?"
options:
  - text: "A listing command such as backslash dt plus, which shows one row per object and a Description column"
    correct: true
  - text: "backslash d plus on the table, which shows every detail there is"
  - text: "backslash dd, which is the command named after descriptions"
  - text: "None of them. Only obj_description can read a comment back"
explain: "The listing commands show each object's own comment, so dt plus, di plus, dv plus and l plus all have a Description column. On one table, d plus shows the columns' comments and not the table's. And dd is for the object kinds with no listing command of their own, which is where constraints, rules and triggers appear."
```

```quiz
id: cc-privilege
question: "A role selects from information_schema.tables looking for a table you can see in pg_class, and gets no rows. What has happened?"
options:
  - text: "The role has no privilege on the table, and every information_schema view filters by what the current role may use"
    correct: true
  - text: "The table is a PostgreSQL extension that the standard catalog does not model"
  - text: "information_schema has not been refreshed since the table was created"
  - text: "The role is missing USAGE on the information_schema schema"
explain: "That filtering is the point of the standard catalog, and it makes it the right thing to show a user and the wrong thing to audit a database with. Granting the role one privilege on the table makes the row appear. pg_catalog filters nothing, so a tool that needs to know what exists asks pg_class."
```

```quiz
id: cc-yes-or-no
question: "Why is a WHERE clause of and is_insertable_into rejected?"
options:
  - text: "The column is the standard's yes_or_no domain, not a boolean, so it has to be compared or cast"
    correct: true
  - text: "The column is text and the parser needs a length"
  - text: "The view is a function and cannot be filtered that way"
  - text: "It is only rejected when the table has no rows to test"
explain: "information_schema uses the standard's own domains, so a yes or no answer is the yes_or_no domain and a name is sql_identifier. Compare against the string YES or cast to boolean. The error names the type, which is the clue to what the view is made of."
```

```quiz
id: cc-notnull
question: "information_schema.table_constraints reports a column's NOT NULL as a CHECK. Is something wrong?"
options:
  - text: "No. The standard has no NOT NULL constraint type, so the view reports it as the check constraint it amounts to"
    correct: true
  - text: "Yes. The view only shows a CHECK when the column also has a check constraint on it"
  - text: "Yes. PostgreSQL stores a NOT NULL as a check constraint and that is a known bug"
  - text: "No, because every constraint in the standard is a CHECK"
explain: "pg_constraint keeps them apart with contype, which is n for a not-null, p for a primary key, f for a foreign key, c for a check and u for a unique constraint. The standard view flattens the first into the fourth, which is the kind of difference to expect when the same question is asked of both catalogs."
```

```quiz
id: cc-mysql-modify
question: "In MySQL you add a comment to a column with ALTER TABLE t MODIFY COLUMN c varchar(200) COMMENT 'a note', and the column was declared NOT NULL. What is true afterwards?"
options:
  - text: "The column is nullable, because MODIFY COLUMN replaces the whole definition with what you typed"
    correct: true
  - text: "The column is still NOT NULL, because the comment is the only thing being changed"
  - text: "The statement fails, because MODIFY COLUMN needs the full original definition"
  - text: "The column is still NOT NULL and the comment is ignored"
explain: "A MySQL comment is part of the column definition, so changing it means restating the definition, and anything left out is dropped silently. The statement succeeds and the constraint is gone. Restate the whole definition every time, or read SHOW CREATE TABLE first and edit that line."
```

```mistakes
- mistake: "Looking for comments in information_schema"
  fix: "They are not there. Comments are a PostgreSQL extension to the standard, so the only place they live is pg_description, read with obj_description, col_description or shobj_description. The four columns in information_schema with comment in the name are notes about the SQL standard itself."
- mistake: "Reading a table's own comment with backslash d plus"
  fix: "That command shows the columns' comments and not the table's. The table's comment is in the listing commands, backslash dt plus and friends, and obj_description answers in one line if you only want the text."
- mistake: "Using information_schema to find out whether an object exists"
  fix: "Its views show the current role only what that role may use, so a missing row means no privilege just as often as it means no object. Ask pg_class, pg_constraint or pg_proc when the question is what exists, and ask information_schema when the question is what this role can do."
- mistake: "Treating a yes_or_no column as a boolean"
  fix: "The comparison is rejected with a message naming information_schema.yes_or_no. Compare it to the string YES or cast it to boolean. The same goes for sql_identifier and cardinal_number, which are domains over text and integer and sometimes need a cast before they will join to your own columns."
- mistake: "Rebuilding a table in a migration and expecting the comments to come with it"
  fix: "A comment dies with the object it describes, so a drop and recreate loses the table's comment and every column's, with nothing in the output to say so. A CREATE TABLE AS copy starts with none either. Put the COMMENT statements in the migration beside the CREATE, where they can be read and reviewed."
- mistake: "Commenting on an object you do not own"
  fix: "Ownership is the requirement, not write access, and the error says must be owner of table. Either the migration runs as the owner, or the owner is a role your deploy user is a member of, which is the usual arrangement."
- mistake: "Looking for a database or role comment in pg_description"
  fix: "Those objects belong to the whole cluster rather than one database, so their comments are in pg_shdescription and are read with shobj_description. Nothing is wrong when pg_description has no row for them."
- mistake: "Changing a MySQL column comment with MODIFY COLUMN and typing only the comment"
  fix: "MODIFY COLUMN replaces the definition, so a NOT NULL, a DEFAULT, a character set or an AUTO_INCREMENT you did not retype is dropped without a word. Copy the line out of SHOW CREATE TABLE, add the comment to it, and send the whole thing back."
- mistake: "Documenting a SQLite schema in SQL comments and expecting a tool to read them"
  fix: "SQLite keeps the text of the CREATE statement in sqlite_master, comments included, and that is all. No pragma, no view and no function parses it, so anything that needs the documentation has to read the DDL and find it. Plan for a tool that reads sqlite_master.sql, or keep the notes outside the database."
```

## Practice

```task
id: xc-document-a-table
title: "Write the documentation down"
goal: |
  Work in `/home/learner/lab/creating-tables/comments-and-the-catalog/document`. The setup has
  removed any table called `xc_books`.

  Create `xc_books` with three columns, `id int PRIMARY KEY`, `title text NOT NULL` and `pages int`.
  Give the table the comment `One row per book`, give `title` the comment
  `As printed on the spine`, and give `pages` the comment `Printed pages`.

  Then write three files:

  1. `table.txt`: one line, the table's own comment, read back out of the catalog. Use `-tA` so
     there is no border and no row count.
  2. `cols.txt`: the column comments and nothing else, one line each as `objsubid|description`,
     ordered by `objsubid`. The table's own row must not be in the file.
  3. `after.txt`: one line, the number of comment rows left for this table after you remove the
     comment on `pages`.
folder: /home/learner/lab/creating-tables/comments-and-the-catalog/document
setup: |
  mkdir -p /home/learner/lab/creating-tables/comments-and-the-catalog/document
  rm -f /home/learner/lab/creating-tables/comments-and-the-catalog/document/*.txt
  psql -q -c "DROP TABLE IF EXISTS xc_books CASCADE"
hints:
  - "obj_description takes the table and col_description takes the table and a column number."
  - "The table's own row is the one with objsubid zero, so the columns are the rows above it."
  - "Removing a comment is COMMENT ON with IS NULL, and it deletes the row rather than blanking it."
checks:
  - name: "The table's comment is in the catalog"
    run: cd /home/learner/lab/creating-tables/comments-and-the-catalog/document && test -s table.txt && cat table.txt
    expect: "One row per book"
  - name: "Both column comments, and only those"
    run: cd /home/learner/lab/creating-tables/comments-and-the-catalog/document && test -s cols.txt && cat cols.txt
    expect: |
      2|As printed on the spine
      3|Printed pages
  - name: "Removing one took the row with it"
    run: cd /home/learner/lab/creating-tables/comments-and-the-catalog/document && test -s after.txt && cat after.txt
    expect: "2"
  - name: "The comments really are on the object, not just in the files"
    run: test -s /home/learner/lab/creating-tables/comments-and-the-catalog/document/after.txt && psql -tA -F '|' -c "select obj_description('xc_books'::regclass), col_description('xc_books'::regclass, 2), col_description('xc_books'::regclass, 3) is null"
    expect: "One row per book|As printed on the spine|t"
solution: |
  cd ~/lab/creating-tables/comments-and-the-catalog/document
  psql -q -c "CREATE TABLE xc_books (id int PRIMARY KEY, title text NOT NULL, pages int)"
  psql -q -c "COMMENT ON TABLE xc_books IS 'One row per book'"
  psql -q -c "COMMENT ON COLUMN xc_books.title IS 'As printed on the spine'"
  psql -q -c "COMMENT ON COLUMN xc_books.pages IS 'Printed pages'"
  psql -tA -c "select obj_description('xc_books'::regclass)" > table.txt
  psql -tA -F '|' -c "select objsubid, description from pg_description where objoid = 'xc_books'::regclass and objsubid > 0 order by objsubid" > cols.txt
  psql -q -c "COMMENT ON COLUMN xc_books.pages IS NULL"
  psql -tA -c "select count(*) from pg_description where objoid = 'xc_books'::regclass" > after.txt
  cat table.txt cols.txt after.txt
```

```task
id: xc-read-the-schema
title: "The same table out of both catalogs"
goal: |
  Work in `/home/learner/lab/creating-tables/comments-and-the-catalog/schema`. The setup has created
  a table `xc_wide` with three columns and dropped any files in the folder.

  Write three files, all with `-tA` and the pipe separator, no borders and no row counts:

  1. `pg.txt`: one line per real column of `xc_wide`, as `attnum|attname|type|notnull`, out of
     `pg_attribute`. The type is what `format_type` makes of the column's type and its modifier, so
     a length belongs in it. Skip the system columns and any dropped column, and order by `attnum`.
  2. `std.txt`: one line per column, as
     `column_name|data_type|character_maximum_length|numeric_precision|is_nullable`, out of
     `information_schema.columns`, ordered by `ordinal_position`.
  3. `agree.txt`: one line, `t`, from a single query that counts the columns in each catalog and
     compares the two numbers.
folder: /home/learner/lab/creating-tables/comments-and-the-catalog/schema
setup: |
  mkdir -p /home/learner/lab/creating-tables/comments-and-the-catalog/schema
  rm -f /home/learner/lab/creating-tables/comments-and-the-catalog/schema/*.txt
  psql -q -c "DROP TABLE IF EXISTS xc_wide CASCADE"
  psql -q -c "CREATE TABLE xc_wide (id int GENERATED ALWAYS AS IDENTITY PRIMARY KEY, code varchar(4) NOT NULL, price numeric(8,2) DEFAULT 0)"
hints:
  - "System columns have negative attnum, so attnum greater than zero is the filter, and attisdropped is the other one."
  - "format_type takes atttypid and atttypmod, in that order."
  - "The last file is one select with two scalar subqueries in it, compared with an equals sign."
checks:
  - name: "The catalog's own column list"
    run: cd /home/learner/lab/creating-tables/comments-and-the-catalog/schema && test -s pg.txt && cat pg.txt
    expect: |
      1|id|integer|t
      2|code|character varying(4)|t
      3|price|numeric(8,2)|f
  - name: "The standard's column list"
    run: cd /home/learner/lab/creating-tables/comments-and-the-catalog/schema && test -s std.txt && cat std.txt
    expect: |
      id|integer||32|NO
      code|character varying|4||NO
      price|numeric||8|YES
  - name: "Both catalogs counted the same columns"
    run: cd /home/learner/lab/creating-tables/comments-and-the-catalog/schema && test -s agree.txt && cat agree.txt
    expect: "t"
solution: |
  cd ~/lab/creating-tables/comments-and-the-catalog/schema
  psql -tA -F '|' -c "select a.attnum, a.attname, format_type(a.atttypid, a.atttypmod), a.attnotnull from pg_attribute a where a.attrelid = 'xc_wide'::regclass and a.attnum > 0 and not a.attisdropped order by a.attnum" > pg.txt
  psql -tA -F '|' -c "select column_name, data_type, character_maximum_length, numeric_precision, is_nullable from information_schema.columns where table_name = 'xc_wide' order by ordinal_position" > std.txt
  psql -tA -c "select (select count(*) from pg_attribute where attrelid = 'xc_wide'::regclass and attnum > 0 and not attisdropped) = (select count(*) from information_schema.columns where table_name = 'xc_wide') as agree" > agree.txt
  cat pg.txt std.txt agree.txt
```

```task
id: xc-what-the-role-sees
title: "What the standard catalog keeps back"
goal: |
  Work in `/home/learner/lab/creating-tables/comments-and-the-catalog/role`. The setup has created a
  table `xc_secret` and removed any role called `xc_guest`.

  Create a role `xc_guest` with nothing granted to it, then write `seen.txt` with exactly three
  lines and no other text, in this order:

  1. the number of rows `information_schema.tables` shows that role for `xc_secret`,
  2. the number of rows `pg_class` shows that role for `xc_secret`,
  3. the same `information_schema.tables` count again, after granting the role `SELECT` on the
     table.

  Use `SET ROLE` to ask as the other role, and keep the statement tags out of the file. When you are
  done, remove the role and leave `xc_secret` where it is.
folder: /home/learner/lab/creating-tables/comments-and-the-catalog/role
setup: |
  mkdir -p /home/learner/lab/creating-tables/comments-and-the-catalog/role
  rm -f /home/learner/lab/creating-tables/comments-and-the-catalog/role/*.txt
  psql -q -c "DROP TABLE IF EXISTS xc_secret CASCADE"
  psql -q -c "DROP ROLE IF EXISTS xc_guest"
  psql -q -c "CREATE TABLE xc_secret (a int)"
hints:
  - "SET ROLE and RESET ROLE are statements, so they go through psql with everything else in one session."
  - "grep keeps the numbers and drops the SET and RESET lines."
  - "A role with a privilege granted cannot be dropped until the privilege is revoked."
checks:
  - name: "Nothing, then something, then something again"
    run: cd /home/learner/lab/creating-tables/comments-and-the-catalog/role && test -s seen.txt && cat seen.txt
    expect: |
      0
      1
      1
  - name: "The role was cleaned up"
    run: test -s /home/learner/lab/creating-tables/comments-and-the-catalog/role/seen.txt && psql -tAc "select count(*) from pg_roles where rolname = 'xc_guest'"
    expect: "0"
  - name: "The table is still there"
    run: test -s /home/learner/lab/creating-tables/comments-and-the-catalog/role/seen.txt && psql -tAc "select count(*) from pg_class where relname = 'xc_secret'"
    expect: "1"
solution: |
  cd ~/lab/creating-tables/comments-and-the-catalog/role
  psql -q -c "CREATE ROLE xc_guest"
  printf "SET ROLE xc_guest;\nselect count(*) from information_schema.tables where table_name = 'xc_secret';\nselect count(*) from pg_class where relname = 'xc_secret';\nRESET ROLE;\n" | psql -tA | grep -E '^[0-9]+$' > seen.txt
  psql -q -c "GRANT SELECT ON xc_secret TO xc_guest"
  printf "SET ROLE xc_guest;\nselect count(*) from information_schema.tables where table_name = 'xc_secret';\nRESET ROLE;\n" | psql -tA | grep -E '^[0-9]+$' >> seen.txt
  psql -q -c "REVOKE SELECT ON xc_secret FROM xc_guest"
  psql -q -c "DROP ROLE xc_guest"
  cat seen.txt
```
