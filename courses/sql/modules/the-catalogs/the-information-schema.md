---
id: the-information-schema
title: "The information schema"
summary: "Query the standard information schema, say what it filters by privilege, and name the things it has no view for."
minutes: 45
objectives:
  - "Say what the information schema is made of, and where its answers come from."
  - "Read a table, its columns, its constraints and its routines through the standard views."
  - "Say what a role sees in it and what the catalog shows the same role."
  - "Name what it has no view for, and what the other two engines put in its place."
---

Every lesson in this module so far has read the server's own catalogue: tables called `pg_class` and `pg_depend` and `pg_stat_progress_vacuum`, with column names chosen by the people who wrote the server, and shapes that change between major versions. There is a second way to ask the same questions, and it is the one the SQL standard defines: a schema called `information_schema`, present in every database, with view names and column names that are the same in every engine that implements it.

This lesson reads it. The useful part is not that the names are portable, because in practice you will write both kinds of query. The useful part is that the two are not equivalent. The standard's views filter by privilege where the catalogue does not, they describe a column by the standard's idea of a type rather than the server's, and there are whole areas of this server that they have no vocabulary for. Knowing which of the two to reach for is the point.

## The lab

A cluster of our own, so every count in this lesson is the server's own content and nothing anybody else left behind.

```console runnable
$ mkdir -p /home/learner/lab/is && cd /home/learner/lab/is && echo "a folder of our own"
a folder of our own
```

```console runnable
$ initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1 && head -2 initdb.log
The files belonging to this database system will be owned by user "learner".
This user must also own the server process.
```

```console runnable
$ pg_ctl -D pgd -l lab.log -o "-p 5486 -c log_line_prefix= -c unix_socket_directories=/home/learner/lab/is" start > start.log 2>&1 && tail -1 start.log
server started
```

```console runnable
$ P="psql -w -X -h /home/learner/lab/is -p 5486 -d postgres" && echo "a cluster of our own, so every count in this lesson is the server's own content"
a cluster of our own, so every count in this lesson is the server's own content
```

```console runnable
$ $P -tAc "select current_setting('port') || ' ' || current_database() as the_cluster_and_the_database"
5486 postgres
```

## A schema in every database

It is there in a database nobody has touched. It belongs to the role that created the cluster, and the second entry in its access list is the one that matters: `=U/learner` is `USAGE` granted to everybody, which is why any role can query it.

```console runnable
$ $P -c "select nspname, nspowner::regrole as owner, nspacl from pg_namespace where nspname = 'information_schema'"
      nspname       |  owner  |             nspacl              
--------------------+---------+---------------------------------
 information_schema | learner | {learner=UC/learner,=U/learner}
(1 row)
```

What is in it is sixty five views and four ordinary tables.

```console runnable
$ $P -c "select relkind, count(*) from pg_class where relnamespace = 'information_schema'::regnamespace group by 1 order by 1"
 relkind | count 
---------+-------
 r       |     4
 v       |    65
(2 rows)
```

Those four are the odd ones out, and we come back to them at the end. They are the server's own statement about which parts of the standard it implements.

```console runnable
$ $P -c "select relname from pg_class where relnamespace = 'information_schema'::regnamespace and relkind = 'r' order by 1"
         relname         
-------------------------
 sql_features
 sql_implementation_info
 sql_parts
 sql_sizing
(4 rows)
```

Asked about the whole database, its `tables` view divides into base tables and views. The sixty eight base tables are the catalogue's tables plus those four, and the hundred and forty five views are the catalogue's views plus the sixty five here.

```console runnable
$ $P -c "select table_type, count(*) from information_schema.tables group by 1 order by 1"
 table_type | count 
------------+-------
 BASE TABLE |    68
 VIEW       |   145
(2 rows)
```

So it describes itself, exactly as the catalogue does. Sixty nine of those entries are its own.

```console runnable
$ $P -tAc "select count(*) from information_schema.tables where table_schema = 'information_schema'"
69
```

And one view exists only to tell you the name of the database you are connected to, which the standard calls the catalogue.

```console runnable
$ $P -c "select * from information_schema.information_schema_catalog_name"
 catalog_name 
--------------
 postgres
(1 row)
```

## Most of its views are empty

Counting the rows in each of the sixty five views, in a database nobody has used, is a good way to see what the schema is for.

```console runnable
$ for V in $($P -tAc "select table_name from information_schema.views where table_schema = 'information_schema' order by 1"); do N=$($P -tAc "select count(*) from information_schema.$V"); echo "$N $V"; done > census.txt && wc -l < census.txt
65
```

Twenty seven have no rows at all.

```console runnable
$ awk '$1 == 0' census.txt | wc -l
27
```

```console runnable
$ awk '$1 > 0' census.txt | wc -l
38
```

The ones with rows are dominated by privileges and types. There is a row per role per privilege per object, and every built-in type and function is an object, so these counts are the size of the server rather than the size of your schema.

```console runnable
$ sort -k1,1nr census.txt | head -6
12365 data_type_privileges
10468 column_privileges
10468 role_column_grants
6828 parameters
6775 role_routine_grants
6775 routine_privileges
```

Five of the empty ones are not in the standard at all. Their names begin with an underscore, and they are helpers that the other views use.

```console runnable
$ awk '$1 == 0 {print $2}' census.txt | grep -c "^_pg_"
5
```

The rest of the empty ones are features this server does not have, or has under another name: foreign data wrappers with nothing defined, the standard's idea of user defined types, column options.

```console runnable
$ awk '$1 == 0 {print $2}' census.txt | grep -v "^_pg_" | head -10
administrable_role_authorizations
attributes
check_constraint_routine_usage
column_column_usage
column_options
foreign_data_wrapper_options
foreign_data_wrappers
foreign_server_options
foreign_servers
foreign_table_options
```

## The same schema in every database

A second database has the same sixty nine entries, because the schema is created in each database from the template, and the one view that names the catalogue names the database you are in.

```console runnable
$ $P -q -c "create database is_other" && echo "a second database, to see whether the schema is per database"
a second database, to see whether the schema is per database
```

```console runnable
$ psql -w -X -h /home/learner/lab/is -p 5486 -d is_other -c "select count(*) as its_own_entries from information_schema.tables where table_schema = 'information_schema'"
 its_own_entries 
-----------------
              69
(1 row)
```

```console runnable
$ psql -w -X -h /home/learner/lab/is -p 5486 -d is_other -c "select * from information_schema.information_schema_catalog_name"
 catalog_name 
--------------
 is_other
(1 row)
```

```console runnable
$ $P -q -c "drop database is_other" && echo "and dropped again"
and dropped again
```

## None of it is stored

Every view here is a query against the catalogue. The definition of `tables` is a short one to read: three of its columns come straight from `pg_class` and `pg_namespace`, and `table_type` is a `CASE` over `relkind`.

```console runnable
$ $P -tAc "select pg_get_viewdef('information_schema.tables'::regclass, true)" | head -12
 SELECT current_database()::information_schema.sql_identifier AS table_catalog,
    nc.nspname::information_schema.sql_identifier AS table_schema,
    c.relname::information_schema.sql_identifier AS table_name,
        CASE
            WHEN nc.oid = pg_my_temp_schema() THEN 'LOCAL TEMPORARY'::text
            WHEN c.relkind = ANY (ARRAY['r'::"char", 'p'::"char"]) THEN 'BASE TABLE'::text
            WHEN c.relkind = 'v'::"char" THEN 'VIEW'::text
            WHEN c.relkind = 'f'::"char" THEN 'FOREIGN'::text
            ELSE NULL::text
        END::information_schema.character_data AS table_type,
    NULL::name::information_schema.sql_identifier AS self_referencing_column_name,
    NULL::character varying::information_schema.character_data AS reference_generation,
```

The end of the same definition is the whole lesson in five lines.

```console runnable
$ $P -tAc "select pg_get_viewdef('information_schema.tables'::regclass, true)" | tail -5 | sed "s/^ *//"
FROM pg_namespace nc
JOIN pg_class c ON nc.oid = c.relnamespace
LEFT JOIN (pg_type t
JOIN pg_namespace nt ON t.typnamespace = nt.oid) ON c.reloftype = t.oid
WHERE (c.relkind = ANY (ARRAY['r'::"char", 'v'::"char", 'f'::"char", 'p'::"char"])) AND NOT pg_is_other_temp_schema(nc.oid) AND (pg_has_role(c.relowner, 'USAGE'::text) OR has_table_privilege(c.oid, 'SELECT, INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER'::text) OR has_any_column_privilege(c.oid, 'SELECT, INSERT, UPDATE, REFERENCES'::text));
```

It joins `pg_namespace` and `pg_class` and `pg_type`, and then it filters: `pg_has_role`, `has_table_privilege`, `has_any_column_privilege`. A row appears in the standard's view only if you own the table, or hold a privilege on the table, or hold a privilege on one of its columns. Nothing in `pg_class` does that. That one `WHERE` clause is the difference between the two ways of asking, and the rest of this lesson keeps running into it.

Five of the sixty five views are this server's own, and they are the five whose names begin with an underscore.

```console runnable
$ $P -c "select count(*) as views_of_its_own_that_the_standard_does_not_have from information_schema.views where table_schema = 'information_schema' and table_name like '\_pg\_%'"
 views_of_its_own_that_the_standard_does_not_have 
--------------------------------------------------
                                                5
(1 row)
```

## The five domains it defines

The standard says what type each column of each view has, and the names it uses are not this server's names. So the schema defines five domains of its own, and every column of every view is one of them.

```console runnable
$ $P -c "select domain_name, data_type, character_maximum_length from information_schema.domains where domain_schema = 'information_schema' order by 1"
   domain_name   |        data_type         | character_maximum_length 
-----------------+--------------------------+--------------------------
 cardinal_number | integer                  |                         
 character_data  | character varying        |                         
 sql_identifier  | name                     |                         
 time_stamp      | timestamp with time zone |                         
 yes_or_no       | character varying        |                        3
(5 rows)
```

The `tables` view read through them is a column list in which nothing is `text` and nothing is `boolean`.

```console runnable
$ $P -c "select column_name, data_type, domain_name from information_schema.columns where table_schema = 'information_schema' and table_name = 'tables' order by ordinal_position"
         column_name          |     data_type     |  domain_name   
------------------------------+-------------------+----------------
 table_catalog                | name              | sql_identifier
 table_schema                 | name              | sql_identifier
 table_name                   | name              | sql_identifier
 table_type                   | character varying | character_data
 self_referencing_column_name | name              | sql_identifier
 reference_generation         | character varying | character_data
 user_defined_type_catalog    | name              | sql_identifier
 user_defined_type_schema     | name              | sql_identifier
 user_defined_type_name       | name              | sql_identifier
 is_insertable_into           | character varying | yes_or_no
 is_typed                     | character varying | yes_or_no
 commit_action                | character varying | character_data
(12 rows)
```

That is why `is_nullable` comes back as the three characters `YES` rather than as a boolean. The column really is a domain over `varchar(3)`.

```console runnable
$ $P -c "select pg_typeof(is_nullable) as what_the_column_really_is from information_schema.columns limit 1"
  what_the_column_really_is   
------------------------------
 information_schema.yes_or_no
(1 row)
```

A comparison written as if it were a boolean is refused, with the domain named in the error.

```console runnable
$ $P -c "select count(*) from information_schema.columns where is_nullable" 2>&1
ERROR:  argument of WHERE must be type boolean, not type information_schema.yes_or_no
LINE 1: ...ct count(*) from information_schema.columns where is_nullabl...
                                                             ^
```

The comparison you want is against the string. It reads oddly the first time, and it is what the standard says.

```console runnable
$ $P -tAc "select count(*) from information_schema.columns where is_nullable = 'YES'"
1607
```

## One table, and what the standard makes of it

One ordinary table, with something of every kind in it.

```console runnable
$ $P -q -c "create table is_t (id serial primary key, cid int references is_t(id), note varchar(20) not null default 'x', amount numeric(10,2), tags int[], check (amount > 0))" && echo "one ordinary table, with something of every kind in it"
one ordinary table, with something of every kind in it
```

Its row in `tables` has the three part name the standard uses, a type, and a flag saying whether it can be inserted into.

```console runnable
$ $P -c "select table_catalog, table_schema, table_name, table_type, is_insertable_into from information_schema.tables where table_name = 'is_t'"
 table_catalog | table_schema | table_name | table_type | is_insertable_into 
---------------+--------------+------------+------------+--------------------
 postgres      | public       | is_t       | BASE TABLE | YES
(1 row)
```

The one table type that `pg_class` has no letter for is a temporary table. The catalogue records persistence in `relpersistence` and the schema it lives in; the standard rolls both into the type, and `commit_action` is where `ON COMMIT DROP` would show.

```console runnable
$ $P -c "create temp table is_tmp (a int)" -c "select table_name, table_type, commit_action from information_schema.tables where table_name = 'is_tmp'"
CREATE TABLE
 table_name |   table_type    | commit_action 
------------+-----------------+---------------
 is_tmp     | LOCAL TEMPORARY | 
(1 row)
```

## What a role sees

A role that may connect and use the schema, and has no privilege on anything in it.

```console runnable
$ $P -q -c "create role is_r login" -c "grant connect on database postgres to is_r" -c "grant usage on schema public to is_r" && echo "a role that may connect and may use the schema and has no privilege on anything in it"
a role that may connect and may use the schema and has no privilege on anything in it
```

```console runnable
$ R="psql -w -X -h /home/learner/lab/is -p 5486 -d postgres -U is_r" && echo "the same cluster, as that role"
the same cluster, as that role
```

Through the standard's view, our table does not exist.

```console runnable
$ $R -c "select count(*) as rows_in_the_standard_view from information_schema.tables where table_name = 'is_t'"
 rows_in_the_standard_view 
---------------------------
                         0
(1 row)
```

Through the catalogue, it does. Reading `pg_class` needs no privilege at all, as [[roles-and-security]] showed: every role can see the name of every table in the database.

```console runnable
$ $R -c "select count(*) as rows_in_pg_class from pg_class where relname = 'is_t'"
 rows_in_pg_class 
------------------
                1
(1 row)
```

The same split one level down. No rows in the standard's column view.

```console runnable
$ $R -c "select count(*) as columns_in_the_standard_view from information_schema.columns where table_name = 'is_t'"
 columns_in_the_standard_view 
------------------------------
                            0
(1 row)
```

Five rows in `pg_attribute`.

```console runnable
$ $R -c "select count(*) as rows_in_pg_attribute from pg_attribute where attrelid = 'is_t'::regclass and attnum > 0"
 rows_in_pg_attribute 
----------------------
                    5
(1 row)
```

Across the whole database the difference is twenty three tables: this role sees the catalogue's own tables and the four conformance tables, and not ours.

```console runnable
$ $R -tAc "select (select count(*) from information_schema.tables) || ' tables and ' || (select count(*) from pg_class) || ' relations' as what_this_role_can_see"
191 tables and 420 relations
```

```console runnable
$ $P -tAc "select (select count(*) from information_schema.tables) || ' tables and ' || (select count(*) from pg_class) || ' relations' as what_the_owner_can_see"
214 tables and 420 relations
```

One column granted to that role changes it.

```console runnable
$ $P -q -c "grant select (cid) on is_t to is_r" && echo "one column, to one role"
one column, to one role
```

The column view now has exactly one row, which is the column that was granted and not the other four.

```console runnable
$ $R -c "select table_name, column_name from information_schema.columns where table_name = 'is_t' order by 2"
 table_name | column_name 
------------+-------------
 is_t       | cid
(1 row)
```

The privilege itself is a row in another view, with the grantor and the grantee named.

```console runnable
$ $R -c "select grantor, grantee, column_name, privilege_type from information_schema.column_privileges where table_name = 'is_t' order by 3"
 grantor | grantee | column_name | privilege_type 
---------+---------+-------------+----------------
 learner | is_r    | cid         | SELECT
(1 row)
```

And the table appears in `tables`, because a privilege on one column is enough to make the table visible: that is the `has_any_column_privilege` call in the definition.

```console runnable
$ $R -c "select count(*) as rows_in_the_tables_view from information_schema.tables where table_name = 'is_t'"
 rows_in_the_tables_view 
-------------------------
                       1
(1 row)
```

With the whole table granted, all five columns are there.

```console runnable
$ $P -q -c "grant select on is_t to is_r" && echo "and now the whole table"
and now the whole table
```

```console runnable
$ $R -c "select column_name from information_schema.columns where table_name = 'is_t' order by ordinal_position"
 column_name 
-------------
 id
 cid
 note
 amount
 tags
(5 rows)
```

This is the behaviour to know before you write a tool. A query against `information_schema` returns what the connected role may see, which is usually what a tool wants. A query against `pg_class` returns everything, which is what a migration checker wants. Neither is the right answer to both questions.

## Columns, and the standard's idea of a type

Back as the owner. The column list has the standard's type name in `data_type` and the server's type name in `udt_name`.

```console runnable
$ $P -c "select ordinal_position, column_name, data_type, udt_name, is_nullable from information_schema.columns where table_name = 'is_t' order by 1"
 ordinal_position | column_name |     data_type     | udt_name | is_nullable 
------------------+-------------+-------------------+----------+-------------
                1 | id          | integer           | int4     | NO
                2 | cid         | integer           | int4     | YES
                3 | note        | character varying | varchar  | NO
                4 | amount      | numeric           | numeric  | YES
                5 | tags        | ARRAY             | _int4    | YES
(5 rows)
```

The length and the precision are separate columns rather than a modifier to decode, which is the one place the standard's shape is plainly easier to work with than the catalogue's. A `varchar(20)` has a character length; a `numeric(10,2)` has a precision, a radix and a scale; an `integer` has a precision of thirty two in radix two.

```console runnable
$ $P -c "select column_name, character_maximum_length, numeric_precision, numeric_precision_radix, numeric_scale, datetime_precision from information_schema.columns where table_name = 'is_t' order by ordinal_position"
 column_name | character_maximum_length | numeric_precision | numeric_precision_radix | numeric_scale | datetime_precision 
-------------+--------------------------+-------------------+-------------------------+---------------+--------------------
 id          |                          |                32 |                       2 |             0 |                   
 cid         |                          |                32 |                       2 |             0 |                   
 note        |                       20 |                   |                         |               |                   
 amount      |                          |                10 |                      10 |             2 |                   
 tags        |                          |                   |                         |               |                   
(5 rows)
```

What you lose is the written form. `data_type` says `character varying` with the length somewhere else, and says `ARRAY` for a column whose real type is `integer[]`.

```console runnable
$ $P -c "select c.column_name, c.data_type, format_type(a.atttypid, a.atttypmod) as what_the_catalogue_says from information_schema.columns c join pg_attribute a on a.attrelid = 'is_t'::regclass and a.attname = c.column_name where c.table_name = 'is_t' order by a.attnum"
 column_name |     data_type     | what_the_catalogue_says 
-------------+-------------------+-------------------------
 id          | integer           | integer
 cid         | integer           | integer
 note        | character varying | character varying(20)
 amount      | numeric           | numeric(10,2)
 tags        | ARRAY             | integer[]
(5 rows)
```

The default is a column, and so are the two flags that say whether the column is an identity or a generated one.

```console runnable
$ $P -c "select column_name, column_default, is_identity, is_generated, is_updatable from information_schema.columns where table_name = 'is_t' order by ordinal_position"
 column_name |          column_default          | is_identity | is_generated | is_updatable 
-------------+----------------------------------+-------------+--------------+--------------
 id          | nextval('is_t_id_seq'::regclass) | NO          | NEVER        | YES
 cid         |                                  | NO          | NEVER        | YES
 note        | 'x'::character varying           | NO          | NEVER        | YES
 amount      |                                  | NO          | NEVER        | YES
 tags        |                                  | NO          | NEVER        | YES
(5 rows)
```

An array is described by three columns: the category in `data_type`, and the server's name for the element array type in `udt_schema` and `udt_name`. There is no column anywhere that says the array is of integers in so many words.

```console runnable
$ $P -c "select column_name, data_type, udt_schema, udt_name from information_schema.columns where table_name = 'is_t' and column_name = 'tags'"
 column_name | data_type | udt_schema | udt_name 
-------------+-----------+------------+----------
 tags        | ARRAY     | pg_catalog | _int4
(1 row)
```

## A dropped column leaves a hole

The first lesson of this module established that a dropped column keeps its `pg_attribute` row forever, because the rows on disk still have a value in that position.

```console runnable
$ $P -q -c "alter table is_t drop column note" && echo "one column dropped"
one column dropped
```

The standard's view does not show the dropped column, and it does not renumber the ones after it either. `ordinal_position` is the attribute number, so after a drop the positions are 1, 2, 4, 5.

```console runnable
$ $P -c "select ordinal_position, column_name from information_schema.columns where table_name = 'is_t' order by 1"
 ordinal_position | column_name 
------------------+-------------
                1 | id
                2 | cid
                4 | amount
                5 | tags
(4 rows)
```

The catalogue says why.

```console runnable
$ $P -c "select attnum, attname, attisdropped from pg_attribute where attrelid = 'is_t'::regclass and attnum > 0 order by 1"
 attnum |           attname            | attisdropped 
--------+------------------------------+--------------
      1 | id                           | f
      2 | cid                          | f
      3 | ........pg.dropped.3........ | t
      4 | amount                       | f
      5 | tags                         | f
(5 rows)
```

That matters to anything that builds a column list by position. The standard says `ordinal_position` is contiguous; this server's `ordinal_position` is not, and `relnatts` counts the dropped one as well, so three different counts of the same table disagree.

```console runnable
$ $P -tAc "select (select count(*) from information_schema.columns where table_name = 'is_t') || ' columns in the standard view and ' || (select relnatts from pg_class where oid = 'is_t'::regclass) || ' in relnatts' as the_two_counts"
4 columns in the standard view and 5 in relnatts
```

## Domains, enums and composite types

A domain, an enum and a composite type.

```console runnable
$ $P -q -c "create domain is_d as numeric(8,2) check (value > 0)" -c "create type is_e as enum ('a', 'b')" -c "create type is_c as (a int, b text)" && echo "a domain, an enum and a composite type"
a domain, an enum and a composite type
```

```console runnable
$ $P -q -c "alter table is_t add column d is_d" -c "alter table is_t add column e is_e" && echo "two more columns, one of each"
two more columns, one of each
```

A column whose type is a domain reports the domain's base type in `data_type` and the domain's name beside it, so a tool that reads only `data_type` sees a `numeric` and never learns there is a check constraint on it. A column whose type is an enum reports `USER-DEFINED` with the type name in `udt_name`.

```console runnable
$ $P -c "select column_name, data_type, domain_name, udt_name, numeric_precision from information_schema.columns where table_name = 'is_t' and column_name in ('d', 'e', 'tags') order by 1"
 column_name |  data_type   | domain_name | udt_name | numeric_precision 
-------------+--------------+-------------+----------+-------------------
 d           | numeric      | is_d        | numeric  |                 8
 e           | USER-DEFINED |             | is_e     |                  
 tags        | ARRAY        |             | _int4    |                  
(3 rows)
```

The domain has a view of its own, with its precision and scale and default.

```console runnable
$ $P -c "select domain_name, data_type, numeric_precision, numeric_scale, domain_default from information_schema.domains where domain_schema = 'public'"
 domain_name | data_type | numeric_precision | numeric_scale | domain_default 
-------------+-----------+-------------------+---------------+----------------
 is_d        | numeric   |                 8 |             2 | 
(1 row)
```

Its check constraint is in a view of its own as well, joined to the general check constraint view by the constraint name.

```console runnable
$ $P -c "select constraint_name, check_clause from information_schema.domain_constraints dc join information_schema.check_constraints cc using (constraint_schema, constraint_name) where dc.domain_name = 'is_d'"
 constraint_name |      check_clause      
-----------------+------------------------
 is_d_check      | (VALUE > (0)::numeric)
(1 row)
```

The standard's `user_defined_types` view is for structured types, which is its word for a composite.

```console runnable
$ $P -c "select user_defined_type_name, user_defined_type_category, is_instantiable from information_schema.user_defined_types"
 user_defined_type_name | user_defined_type_category | is_instantiable 
------------------------+----------------------------+-----------------
 is_c                   | STRUCTURED                 | YES
(1 row)
```

Its fields are in `attributes`, which is the standard's `pg_attribute` for types rather than for tables.

```console runnable
$ $P -c "select attribute_name, data_type, ordinal_position from information_schema.attributes order by 3"
 attribute_name | data_type | ordinal_position 
----------------+-----------+------------------
 a              | integer   |                1
 b              | text      |                2
(2 rows)
```

The enum is not there at all. The standard has no enumerated type, so a type this server has and the standard does not simply has no row.

```console runnable
$ $P -tAc "select count(*) from information_schema.user_defined_types where user_defined_type_name = 'is_e'"
0
```

## Identity and generated columns

```console runnable
$ $P -q -c "create table is_g (id int generated always as identity, w numeric, g numeric generated always as (w * 2) stored)" && echo "an identity column and a generated one"
an identity column and a generated one
```

An identity column is described by four columns of the column view: the flag, whether it is `ALWAYS` or `BY DEFAULT`, and the sequence's start and increment. The sequence itself does not appear here.

```console runnable
$ $P -c "select column_name, is_identity, identity_generation, identity_start, identity_increment from information_schema.columns where table_name = 'is_g' order by ordinal_position"
 column_name | is_identity | identity_generation | identity_start | identity_increment 
-------------+-------------+---------------------+----------------+--------------------
 id          | YES         | ALWAYS              | 1              | 1
 w           | NO          |                     |                | 
 g           | NO          |                     |                | 
(3 rows)
```

A generated column is described by two more, and the expression is given in the server's own reprinted form, which is the same text `pg_get_expr` returns.

```console runnable
$ $P -c "select column_name, is_generated, generation_expression, is_updatable from information_schema.columns where table_name = 'is_g' order by ordinal_position"
 column_name | is_generated | generation_expression | is_updatable 
-------------+--------------+-----------------------+--------------
 id          | NEVER        |                       | YES
 w           | NEVER        |                       | YES
 g           | ALWAYS       | (w * (2)::numeric)    | YES
(3 rows)
```

## Constraints

Four views carry the four kinds of constraint that [[constraints]] built. The first is one row per constraint on the table, with the deferral flags.

```console runnable
$ $P -c "select constraint_name, constraint_type, is_deferrable, initially_deferred from information_schema.table_constraints where table_name = 'is_t' order by 1"
  constraint_name  | constraint_type | is_deferrable | initially_deferred 
-------------------+-----------------+---------------+--------------------
 is_t_amount_check | CHECK           | NO            | NO
 is_t_cid_fkey     | FOREIGN KEY     | NO            | NO
 is_t_id_not_null  | CHECK           | NO            | NO
 is_t_pkey         | PRIMARY KEY     | NO            | NO
(4 rows)
```

The not null constraint is the interesting row. Since version seventeen this server keeps it as a `pg_constraint` row of type `n`, and the standard has no such type, so the view reports it as a `CHECK`.

```console runnable
$ $P -tAc "select count(*) from pg_constraint where conrelid = 'is_t'::regclass and contype = 'n'"
1
```

The check clause view confirms it: the not null constraints are there as ordinary checks with a generated clause, beside the one check we wrote and the domain's.

```console runnable
$ $P -c "select constraint_name, check_clause from information_schema.check_constraints where constraint_schema = 'public' order by 1"
  constraint_name  |      check_clause       
-------------------+-------------------------
 is_d_check        | (VALUE > (0)::numeric)
 is_g_id_not_null  | id IS NOT NULL
 is_t_amount_check | (amount > (0)::numeric)
 is_t_id_not_null  | id IS NOT NULL
(4 rows)
```

The columns of a key constraint are in `key_column_usage`, one row per column, with the position within the key and the position within the referenced key.

```console runnable
$ $P -c "select constraint_name, column_name, ordinal_position, position_in_unique_constraint from information_schema.key_column_usage where table_name = 'is_t' order by 1, 3"
 constraint_name | column_name | ordinal_position | position_in_unique_constraint 
-----------------+-------------+------------------+-------------------------------
 is_t_cid_fkey   | cid         |                1 |                             1
 is_t_pkey       | id          |                1 |                              
(2 rows)
```

A foreign key's rules are in `referential_constraints`, which is where the match type and the update and delete actions live. The referenced constraint is named rather than the referenced table, which is a difference from the catalogue worth knowing: to find the other table you join on to `constraint_column_usage` or back to `key_column_usage`.

```console runnable
$ $P -c "select constraint_name, unique_constraint_name, match_option, update_rule, delete_rule from information_schema.referential_constraints where constraint_schema = 'public'"
 constraint_name | unique_constraint_name | match_option | update_rule | delete_rule 
-----------------+------------------------+--------------+-------------+-------------
 is_t_cid_fkey   | is_t_pkey              | NONE         | NO ACTION   | NO ACTION
(1 row)
```

And `constraint_column_usage` is every column any constraint on this table refers to, which for a foreign key is the column at the other end.

```console runnable
$ $P -c "select constraint_name, table_name, column_name from information_schema.constraint_column_usage where table_name = 'is_t' order by 1, 3"
  constraint_name  | table_name | column_name 
-------------------+------------+-------------
 is_t_amount_check | is_t       | amount
 is_t_cid_fkey     | is_t       | id
 is_t_id_not_null  | is_t       | id
 is_t_pkey         | is_t       | id
(4 rows)
```

## What it has no view for

Here is the other half of the comparison. Count the columns of the whole schema whose name mentions an index, a partition, a tablespace or an oid.

```console runnable
$ $P -c "select count(*) filter (where column_name like '%index%') as about_indexes, count(*) filter (where column_name like '%partition%') as about_partitions, count(*) filter (where column_name like '%tablespace%') as about_tablespaces, count(*) filter (where column_name like '%oid%') as about_oids from information_schema.columns where table_schema = 'information_schema'"
 about_indexes | about_partitions | about_tablespaces | about_oids 
---------------+------------------+-------------------+------------
             0 |                0 |                 0 |          3
(1 row)
```

No column anywhere mentions an index, a partition or a tablespace. The three that mention an oid are in the underscore views, which are this server's own.

```console runnable
$ $P -c "select distinct table_name, column_name from information_schema.columns where table_schema = 'information_schema' and column_name like '%oid%' order by 1"
        table_name         | column_name 
---------------------------+-------------
 _pg_foreign_data_wrappers | oid
 _pg_foreign_servers       | oid
 _pg_user_mappings         | oid
(3 rows)
```

And no view is named after an index either.

```console runnable
$ $P -tAc "select count(*) from information_schema.tables where table_schema = 'information_schema' and table_name like '%index%'"
0
```

There are none because the standard does not define an index. An index is a physical choice, the standard describes the logical schema, and a view for them would have to be invented by each engine. So the question of what indexes a table has is one you cannot ask here at all, and the catalogue answers it in one line.

```console runnable
$ $P -c "select indexname from pg_indexes where tablename = 'is_t' order by 1"
 indexname 
-----------
 is_t_pkey
(1 row)
```

The same goes for partitioning, for tablespaces, for storage parameters, for toast, for row level security, for extensions, and for operators and access methods. Everything this module opened with has no standard vocabulary, and nor does most of what [[physical-storage]] is about.

## Triggers, which the standard does define

Two views for triggers, so the objects [[triggers]] built do have a standard vocabulary.

```console runnable
$ $P -c "select table_name from information_schema.tables where table_schema = 'information_schema' and table_name like '%trigger%' order by 1"
        table_name        
--------------------------
 triggered_update_columns
 triggers
(2 rows)
```

```console runnable
$ $P -q -c 'create function is_trg() returns trigger language plpgsql as $q$begin return new; end$q$' -c "create trigger is_t_trg before insert or update on is_t for each row execute function is_trg()" && echo "one trigger, on two events"
one trigger, on two events
```

And here is the shape that surprises people the first time. One trigger on two events is two rows.

```console runnable
$ $P -c "select trigger_name, event_manipulation, action_timing, action_orientation from information_schema.triggers where event_object_table = 'is_t' order by 2"
 trigger_name | event_manipulation | action_timing | action_orientation 
--------------+--------------------+---------------+--------------------
 is_t_trg     | INSERT             | BEFORE        | ROW
 is_t_trg     | UPDATE             | BEFORE        | ROW
(2 rows)
```

The catalogue has one row; the standard's view has two, because the standard says a trigger has an `event_manipulation` and that column holds one value.

```console runnable
$ $P -c "select count(*) as rows_in_the_standard_view, (select count(*) from pg_trigger where tgrelid = 'is_t'::regclass and not tgisinternal) as rows_in_pg_trigger from information_schema.triggers where event_object_table = 'is_t'"
 rows_in_the_standard_view | rows_in_pg_trigger 
---------------------------+--------------------
                         2 |                  1
(1 row)
```

A `count(*)` of this view is a count of trigger events, not of triggers. The rest of the row is the timing, the orientation, the function call and the `WHEN` clause.

```console runnable
$ $P -c "select trigger_name, action_statement, action_condition from information_schema.triggers where event_object_table = 'is_t' limit 1"
 trigger_name |     action_statement      | action_condition 
--------------+---------------------------+------------------
 is_t_trg     | EXECUTE FUNCTION is_trg() | 
(1 row)
```

## A partitioned table is just a table

```console runnable
$ $P -q -c "create table is_p (id int, made_on date) partition by range (made_on)" -c "create table is_p1 partition of is_p for values from ('2020-01-01') to ('2021-01-01')" && echo "a partitioned table and one partition"
a partitioned table and one partition
```

Both of them are `BASE TABLE`, and nothing in the view says which is the parent, which is the partition, or what the bound is.

```console runnable
$ $P -c "select table_name, table_type from information_schema.tables where table_name like 'is_p%' order by 1"
 table_name | table_type 
------------+------------
 is_p       | BASE TABLE
 is_p1      | BASE TABLE
(2 rows)
```

The catalogue tells them apart with one letter and one flag.

```console runnable
$ $P -c "select relname, relkind, relispartition from pg_class where relname like 'is_p%' order by 1"
 relname | relkind | relispartition 
---------+---------+----------------
 is_p    | p       | f
 is_p1   | r       | t
(2 rows)
```

## Routines and parameters

Two functions, one in the standard's language and one in the language this server adds.

```console runnable
$ $P -q -c "create function is_f(a int, b text default 'x') returns int language sql as 'select a'" && echo "a function in the standard language"
a function in the standard language
```

```console runnable
$ $P -q -c 'create function is_pl() returns int language plpgsql as $q$begin return 1; end$q$' && echo "and one in the language this server adds"
and one in the language this server adds
```

The routine view carries the kind, the return type, the language and the body kind. A function written in SQL has a `routine_body` of `SQL`; everything else, including the server's own procedural language, is `EXTERNAL`. `is_deterministic` is `NO` for all of them, because this server does not map its volatility classes onto the standard's word.

```console runnable
$ $P -c "select routine_name, routine_type, data_type, external_language, routine_body, security_type, is_deterministic from information_schema.routines where routine_schema = 'public' order by 1"
 routine_name | routine_type | data_type | external_language | routine_body | security_type | is_deterministic 
--------------+--------------+-----------+-------------------+--------------+---------------+------------------
 is_f         | FUNCTION     | integer   | SQL               | SQL          | INVOKER       | NO
 is_pl        | FUNCTION     | integer   | PLPGSQL           | EXTERNAL     | INVOKER       | NO
 is_trg       | FUNCTION     | trigger   | PLPGSQL           | EXTERNAL     | INVOKER       | NO
(3 rows)
```

The body is there for both, as text.

```console runnable
$ $P -c "select routine_name, routine_definition from information_schema.routines where routine_schema = 'public' order by 1"
 routine_name |  routine_definition   
--------------+-----------------------
 is_f         | select a
 is_pl        | begin return 1; end
 is_trg       | begin return new; end
(3 rows)
```

The parameters are a view of their own, keyed by `specific_name` rather than by the routine name, with the default expression as text.

```console runnable
$ $P -c "select regexp_replace(specific_name, '[0-9]+$', 'NNNNN') as specific_name, ordinal_position, parameter_name, data_type, parameter_mode, parameter_default from information_schema.parameters where specific_schema = 'public' order by 1, 2"
 specific_name | ordinal_position | parameter_name | data_type | parameter_mode | parameter_default 
---------------+------------------+----------------+-----------+----------------+-------------------
 is_f_NNNNN    |                1 | a              | integer   | IN             | 
 is_f_NNNNN    |                2 | b              | text      | IN             | 'x'::text
(2 rows)
```

That key is the point of the view. This server allows two functions with one name and different arguments, and the standard does not, so the standard's answer is a name that is unique per routine. Here it is the routine's name with its oid glued on, which is why the output above has the number masked.

```console runnable
$ $P -q -c "create function is_f(a text) returns text language sql as 'select a'" && echo "a second function of the same name"
a second function of the same name
```

```console runnable
$ $P -c "select regexp_replace(specific_name, '[0-9]+$', 'NNNNN') as specific_name, routine_name, data_type from information_schema.routines where routine_name = 'is_f' order by 3"
 specific_name | routine_name | data_type 
---------------+--------------+-----------
 is_f_NNNNN    | is_f         | integer
 is_f_NNNNN    | is_f         | text
(2 rows)
```

## Views

One view that can be written through and one that cannot.

```console runnable
$ $P -q -c "create view is_v as select id, cid from is_t where cid is not null" -c "create view is_v2 as select count(*) as n from is_t" && echo "one view that can be written through and one that cannot"
one view that can be written through and one that cannot
```

The flags are the standard's: `check_option` is the `WITH CHECK OPTION` clause, `is_updatable` is whether the server will accept an update, and `is_trigger_updatable` is whether an `INSTEAD OF` trigger makes it so.

```console runnable
$ $P -c "select table_name, check_option, is_updatable, is_insertable_into, is_trigger_updatable from information_schema.views where table_schema = 'public' order by 1"
 table_name | check_option | is_updatable | is_insertable_into | is_trigger_updatable 
------------+--------------+--------------+--------------------+----------------------
 is_v       | NONE         | YES          | YES                | NO
 is_v2      | NONE         | NO           | NO                 | NO
(2 rows)
```

The definition is the server's reprinted form of the parsed tree, which is the same text `pg_get_viewdef` returned two lessons ago, wrapped to the view's column.

```console runnable
$ $P -c "select view_definition from information_schema.views where table_name = 'is_v'"
      view_definition       
----------------------------
  SELECT id,               +
     cid                   +
    FROM is_t              +
   WHERE (cid IS NOT NULL);
(1 row)
```

Which tables a view reads, and which columns, are two more views. They are the standard's answer to the dependency question, and they are populated here from the same `pg_depend` rows the server walks for a drop.

```console runnable
$ $P -c "select * from information_schema.view_table_usage where view_name = 'is_v'"
 view_catalog | view_schema | view_name | table_catalog | table_schema | table_name 
--------------+-------------+-----------+---------------+--------------+------------
 postgres     | public      | is_v      | postgres      | public       | is_t
(1 row)
```

```console runnable
$ $P -c "select view_name, table_name, column_name from information_schema.view_column_usage where view_name = 'is_v' order by 3"
 view_name | table_name | column_name 
-----------+------------+-------------
 is_v      | is_t       | cid
 is_v      | is_t       | id
(2 rows)
```

The privilege filter reaches them too, and this is the one case where it is likelier to confuse than to help. A role that may select from the view sees the view, and gets a null definition and no usage rows, because it has no privilege on the table underneath.

```console runnable
$ $P -q -c "grant select on is_v to is_r" && echo "the role may read the view"
the role may read the view
```

```console runnable
$ $R -c "select table_name, view_definition is null as no_definition from information_schema.views where table_schema = 'public' order by 1"
 table_name | no_definition 
------------+---------------
 is_v       | t
(1 row)
```

```console runnable
$ $R -c "select count(*) as usage_rows_for_a_role_that_is_not_the_owner from information_schema.view_table_usage where view_name = 'is_v'"
 usage_rows_for_a_role_that_is_not_the_owner 
---------------------------------------------
                                           0
(1 row)
```

## Privileges

The privilege views are the part of the information schema most worth using, because the catalogue's answer is an array of strings in `relacl` and this is already parsed.

```console runnable
$ $P -c "select grantee, privilege_type, is_grantable from information_schema.table_privileges where table_name = 'is_t' order by 1, 2"
 grantee | privilege_type | is_grantable 
---------+----------------+--------------
 is_r    | SELECT         | NO
 learner | DELETE         | YES
 learner | INSERT         | YES
 learner | REFERENCES     | YES
 learner | SELECT         | YES
 learner | TRIGGER        | YES
 learner | TRUNCATE       | YES
 learner | UPDATE         | YES
(8 rows)
```

`role_table_grants` is the same view filtered to grants that involve a role you are a member of, which is the standard's split between what exists and what applies to you.

```console runnable
$ $P -c "select grantee, privilege_type from information_schema.role_table_grants where table_name = 'is_v' order by 1, 2"
 grantee | privilege_type 
---------+----------------
 is_r    | SELECT
 learner | DELETE
 learner | INSERT
 learner | REFERENCES
 learner | SELECT
 learner | TRIGGER
 learner | TRUNCATE
 learner | UPDATE
(8 rows)
```

Privileges on things that are not tables are in views of their own, one per kind of object, and a domain is one of them. The `PUBLIC` row is the grant every domain starts with.

```console runnable
$ $P -c "select object_name, object_type, grantee, privilege_type from information_schema.usage_privileges where object_schema = 'public' order by 1, 3"
 object_name | object_type | grantee | privilege_type 
-------------+-------------+---------+----------------
 is_d        | DOMAIN      | PUBLIC  | USAGE
 is_d        | DOMAIN      | learner | USAGE
(2 rows)
```

Two views answer questions about roles. `enabled_roles` is the roles that are in effect in this session.

```console runnable
$ $R -c "select * from information_schema.enabled_roles order by 1"
 role_name 
-----------
 is_r
(1 row)
```

```console runnable
$ $R -c "select count(*) as applicable_roles from information_schema.applicable_roles"
 applicable_roles 
------------------
                0
(1 row)
```

After a grant of one role to another, the session has two enabled roles and one applicable one.

```console runnable
$ $P -q -c "create role is_team" -c "grant is_team to is_r" && echo "a role granted to the other role"
a role granted to the other role
```

```console runnable
$ $R -c "select * from information_schema.enabled_roles order by 1"
 role_name 
-----------
 is_r
 is_team
(2 rows)
```

```console runnable
$ $R -c "select grantee, role_name, is_grantable from information_schema.applicable_roles order by 1"
 grantee | role_name | is_grantable 
---------+-----------+--------------
 is_r    | is_team   | NO
(1 row)
```

## Schemas, character sets and collations

The schemas, which the standard calls them too. A session that has made a temporary table also gets its own `pg_temp_N` and `pg_toast_temp_N` rows here, which is why this query filters them out.

```console runnable
$ $P -c "select catalog_name, schema_name, schema_owner from information_schema.schemata where schema_name not like 'pg_t%' order by 2"
 catalog_name |    schema_name     |   schema_owner    
--------------+--------------------+-------------------
 postgres     | information_schema | learner
 postgres     | pg_catalog         | learner
 postgres     | public             | pg_database_owner
(3 rows)
```

The same view as the role, which cannot see `public`'s contents but can see the schema.

```console runnable
$ $R -c "select schema_name, schema_owner from information_schema.schemata order by 1"
    schema_name     |   schema_owner    
--------------------+-------------------
 information_schema | learner
 pg_catalog         | learner
 public             | pg_database_owner
(3 rows)
```

One character set, which is the database's encoding described in the standard's terms, as [[localization]] framed it. The three columns that would name the default collation are blank, and the reason is worth knowing.

```console runnable
$ $P -c "select * from information_schema.character_sets"
 character_set_catalog | character_set_schema | character_set_name | character_repertoire | form_of_use | default_collate_catalog | default_collate_schema | default_collate_name 
-----------------------+----------------------+--------------------+----------------------+-------------+-------------------------+------------------------+----------------------
                       |                      | UTF8               | UCS                  | UTF8        | postgres                |                        | 
(1 row)
```

The cluster was created in a locale called `C.UTF-8`, and there is no collation of that name in `pg_collation`. The standard's view can only name a collation that exists as an object, so when the database default is a locale rather than a named collation, those columns are null. A cluster created in the plain `C` locale fills them in.

```console runnable
$ $P -c "select datcollate, datctype from pg_database where datname = 'postgres'"
 datcollate | datctype 
------------+----------
 C.UTF-8    | C.UTF-8
(1 row)
```

Every collation in the database.

```console runnable
$ $P -tAc "select count(*) from information_schema.collations"
915
```

```console runnable
$ $P -c "select collation_name, pad_attribute from information_schema.collations where collation_name in ('C', 'POSIX', 'ucs_basic') order by 1"
 collation_name | pad_attribute 
----------------+---------------
 C              | NO PAD
 POSIX          | NO PAD
 ucs_basic      | NO PAD
(3 rows)
```

A sequence is a standard object, and the view gives the declaration: the type, the start, the increment, the bounds and whether it cycles.

```console runnable
$ $P -c "select sequence_name, data_type, start_value, increment, minimum_value, maximum_value, cycle_option from information_schema.sequences order by 1"
 sequence_name | data_type | start_value | increment | minimum_value | maximum_value | cycle_option 
---------------+-----------+-------------+-----------+---------------+---------------+--------------
 is_t_id_seq   | integer   | 1           | 1         | 1             | 2147483647    | NO
(1 row)
```

What it does not give is the sequence's current value, which is not a declaration but state. For that you go to the catalogue.

```console runnable
$ $P -c "select sequencename, last_value is null as it_has_never_been_called from pg_sequences where sequencename = 'is_t_id_seq'"
 sequencename | it_has_never_been_called 
--------------+--------------------------
 is_t_id_seq  | t
(1 row)
```

## The four tables, which are about the standard itself

The four real tables are the ones nothing else in this lesson has used. They are the server's answer to the question of how much of the standard it implements, and they are the reason the schema has any tables at all rather than only views.

```console runnable
$ $P -c "select count(*) as features from information_schema.sql_features"
 features 
----------
      755
(1 row)
```

Seven hundred and fifty five features, four hundred and fifty nine of them supported. [[the-standard-and-the-versions]] is where that list gets used in anger.

```console runnable
$ $P -c "select is_supported, count(*) from information_schema.sql_features group by 1 order by 1"
 is_supported | count 
--------------+-------
 NO           |   296
 YES          |   459
(2 rows)
```

Each row is a feature of the standard by its identifier, and the answer is yes or no. The ones below are a deliberate mix: embedded C is supported, basic structured types are not, and basic trigger capability says `NO` even though this server has had triggers for thirty years, because what the standard means by that feature is not exactly what this server does.

```console runnable
$ $P -c "select feature_id, feature_name, is_supported from information_schema.sql_features where feature_id in ('B012', 'F052', 'S023', 'T121', 'T211') order by 1"
 feature_id |                  feature_name                  | is_supported 
------------+------------------------------------------------+--------------
 B012       | Embedded C                                     | YES
 F052       | Intervals and datetime arithmetic              | YES
 S023       | Basic structured types                         | NO
 T121       | WITH (excluding RECURSIVE) in query expression | YES
 T211       | Basic trigger capability                       | NO
(5 rows)
```

A feature can have sub features, which is how the standard breaks a large area into parts.

```console runnable
$ $P -c "select feature_id, sub_feature_id, sub_feature_name, is_supported from information_schema.sql_features where feature_id = 'F311' order by 2"
 feature_id | sub_feature_id |            sub_feature_name             | is_supported 
------------+----------------+-----------------------------------------+--------------
 F311       |                |                                         | YES
 F311       | 01             | CREATE SCHEMA                           | YES
 F311       | 02             | CREATE TABLE for persistent base tables | YES
 F311       | 03             | CREATE VIEW                             | YES
 F311       | 04             | CREATE VIEW: WITH CHECK OPTION          | YES
 F311       | 05             | GRANT statement                         | YES
(6 rows)
```

The second table is the parts of the standard, all of which say `NO`, because claiming a part means claiming every feature in it.

```console runnable
$ $P -c "select feature_id, feature_name, is_supported from information_schema.sql_parts order by feature_id::int"
 feature_id |                           feature_name                           | is_supported 
------------+------------------------------------------------------------------+--------------
 1          | Framework (SQL/Framework)                                        | NO
 2          | Foundation (SQL/Foundation)                                      | NO
 3          | Call-Level Interface (SQL/CLI)                                   | NO
 4          | Persistent Stored Modules (SQL/PSM)                              | NO
 9          | Management of External Data (SQL/MED)                            | NO
 10         | Object Language Bindings (SQL/OLB)                               | NO
 11         | Information and Definition Schema (SQL/Schemata)                 | NO
 13         | Routines and Types Using the Java Programming Language (SQL/JRT) | NO
 14         | XML-Related Specifications (SQL/XML)                             | NO
 15         | Multi-Dimensional Arrays (SQL/MDA)                               | NO
 16         | Property Graph Queries (SQL/PGQ)                                 | NO
(11 rows)
```

The third is a handful of facts about this implementation: the name, how identifiers are cased, how nulls sort, what happens to a cursor on commit. Its collating sequence row is blank for the same reason the character set's was.

```console runnable
$ $P -c "select implementation_info_name, character_value, integer_value from information_schema.sql_implementation_info where implementation_info_name <> 'DBMS VERSION' order by 1"
   implementation_info_name    | character_value | integer_value 
-------------------------------+-----------------+---------------
 CATALOG NAME                  | Y               |              
 COLLATING SEQUENCE            |                 |              
 CURSOR COMMIT BEHAVIOR        |                 |             1
 DATA SOURCE NAME              |                 |              
 DBMS NAME                     | PostgreSQL      |              
 DEFAULT TRANSACTION ISOLATION |                 |             2
 IDENTIFIER CASE               |                 |             3
 NULL COLLATION                |                 |             0
 SERVER NAME                   |                 |              
 SPECIAL CHARACTERS            |                 |              
 TRANSACTION CAPABLE           |                 |             2
(11 rows)
```

Its version row is the one value here that changes with the server, so the only claim worth making about it is the major version.

```console runnable
$ $P -tAc "select character_value like '18%' as the_major_version_of_this_server from information_schema.sql_implementation_info where implementation_info_name = 'DBMS VERSION'"
t
```

The fourth is the sizes: the maximum length of a name, the maximum number of columns in various places, where zero means no fixed limit.

```console runnable
$ $P -c "select sizing_name, supported_value from information_schema.sql_sizing order by sizing_id limit 8"
          sizing_name          | supported_value 
-------------------------------+-----------------
 MAXIMUM DRIVER CONNECTIONS    |                
 MAXIMUM CONCURRENT ACTIVITIES |               0
 MAXIMUM COLUMN NAME LENGTH    |              63
 MAXIMUM CURSOR NAME LENGTH    |              63
 MAXIMUM SCHEMA NAME LENGTH    |              63
 MAXIMUM CATALOG NAME LENGTH   |              63
 MAXIMUM TABLE NAME LENGTH     |              63
 MAXIMUM COLUMNS IN GROUP BY   |               0
(8 rows)
```

```console runnable
$ $P -tAc "select count(*) from information_schema.sql_sizing"
23
```

These four tables are the only part of the information schema that is not a view over the catalogue, and the reason is that there is nothing in the catalogue to be a view over. No other part of the server knows which features of the standard it implements. The answer is a list maintained by hand in the source tree and loaded at `initdb` time, which is also why it is a table you can `ANALYZE` and the rest are not.

## MySQL, where the information schema is the catalogue

The other engine implements the same schema, and goes much further with it. Seventy eight tables rather than sixty nine.

```console runnable
$ mysql learner -e "select count(*) as tables_in_the_schema from information_schema.tables where table_schema = 'information_schema'"
tables_in_the_schema
78
```

Thirty one of them are the storage engine's own, with names that begin with `INNODB`, and they are not in the standard either. That is the same move this server makes with its five underscore views, at a different scale.

```console runnable
$ mysql learner -e "select count(*) as of_those_innodb_only from information_schema.tables where table_schema = 'information_schema' and table_name like 'INNODB%'"
of_those_innodb_only
31
```

The standard's own views are wider here too, as [[other-engines]] will come back to. Its `TABLES` has twenty one columns where ours has twelve, because the extra nine are the engine, the row format, the row count, the data length, the auto increment value and the rest: physical facts that the standard has no column for and this engine put in anyway.

```console runnable
$ mysql learner -e "select count(*) as columns_of_the_tables_view from information_schema.columns where table_schema = 'information_schema' and table_name = 'TABLES'"
columns_of_the_tables_view
21
```

Everything in the schema reports itself as a `SYSTEM VIEW`.

```console runnable
$ mysql learner -e "select table_name, table_type, engine from information_schema.tables where table_schema = 'information_schema' order by table_name limit 5"
TABLE_NAME	TABLE_TYPE	ENGINE
ADMINISTRABLE_ROLE_AUTHORIZATIONS	SYSTEM VIEW	NULL
APPLICABLE_ROLES	SYSTEM VIEW	NULL
CHARACTER_SETS	SYSTEM VIEW	NULL
CHECK_CONSTRAINTS	SYSTEM VIEW	NULL
COLLATIONS	SYSTEM VIEW	NULL
```

The same shape of table, in that engine's spelling.

```console runnable
$ mysql learner -e "create table is_m (id int auto_increment primary key, note varchar(20) not null default 'x', amount decimal(10,2), gen int as (amount * 2) stored, check (amount > 0))" && echo "the same shape of table in the other engine"
the same shape of table in the other engine
```

Its row carries the engine and the row format and the collation, none of which exist in the standard's definition.

```console runnable
$ mysql learner -e "select table_name, table_type, engine, row_format, table_collation from information_schema.tables where table_name = 'is_m'"
TABLE_NAME	TABLE_TYPE	ENGINE	ROW_FORMAT	TABLE_COLLATION
is_m	BASE TABLE	InnoDB	Dynamic	utf8mb4_0900_ai_ci
```

The column list has the standard's columns, and then `COLUMN_TYPE` beside `DATA_TYPE`, which is the written form that our `data_type` threw away. `EXTRA` is where this engine puts everything the standard has no column for, and `COLUMN_KEY` says a column is indexed, which is a thing our copy of the schema cannot say at all.

```console runnable
$ mysql learner -e "select ordinal_position, column_name, data_type, column_type, is_nullable, column_default, extra, column_key from information_schema.columns where table_name = 'is_m' order by ordinal_position"
ORDINAL_POSITION	COLUMN_NAME	DATA_TYPE	COLUMN_TYPE	IS_NULLABLE	COLUMN_DEFAULT	EXTRA	COLUMN_KEY
1	id	int	int	NO	NULL	auto_increment	PRI
2	note	varchar	varchar(20)	NO	x		
3	amount	decimal	decimal(10,2)	YES	NULL		
4	gen	int	int	YES	NULL	STORED GENERATED	
```

```console runnable
$ mysql learner -e "select column_name, generation_expression from information_schema.columns where table_name = 'is_m' and generation_expression <> ''"
COLUMN_NAME	GENERATION_EXPRESSION
gen	(`amount` * 2)
```

The constraints come back under generated names, and the not null constraints are not rows at all here, which is the opposite of what this server does with them.

```console runnable
$ mysql learner -e "select constraint_name, constraint_type from information_schema.table_constraints where table_name = 'is_m' order by 1"
CONSTRAINT_NAME	CONSTRAINT_TYPE
is_m_chk_1	CHECK
PRIMARY	PRIMARY KEY
```

```console runnable
$ mysql learner -e "select constraint_name, check_clause from information_schema.check_constraints where constraint_schema = 'learner'"
CONSTRAINT_NAME	CHECK_CLAUSE
is_m_chk_1	(`amount` > 0)
```

The index that the standard has no view for is in a view this engine added, called `STATISTICS`, one row per column per index.

```console runnable
$ mysql learner -e "create index is_m_note on is_m (note)" && echo "an index, which the standard has no view for"
an index, which the standard has no view for
```

```console runnable
$ mysql learner -e "select index_name, seq_in_index, column_name, non_unique, index_type from information_schema.statistics where table_name = 'is_m' order by index_name, seq_in_index"
INDEX_NAME	SEQ_IN_INDEX	COLUMN_NAME	NON_UNIQUE	INDEX_TYPE
is_m_note	1	note	1	BTREE
PRIMARY	1	id	0	BTREE
```

And a dropped column renumbers the ones after it, because the alter rewrote the table. Our hole at position three has no equivalent.

```console runnable
$ mysql learner -e "alter table is_m drop column note" && echo "and the same column dropped"
and the same column dropped
```

```console runnable
$ mysql learner -e "select ordinal_position, column_name from information_schema.columns where table_name = 'is_m' order by ordinal_position"
ORDINAL_POSITION	COLUMN_NAME
1	id
2	amount
3	gen
```

Its `SCHEMATA` carries the default character set and collation per schema, which is a per database setting there and a per cluster one here.

```console runnable
$ mysql learner -e "select schema_name, default_character_set_name, default_collation_name from information_schema.schemata order by 1"
SCHEMA_NAME	DEFAULT_CHARACTER_SET_NAME	DEFAULT_COLLATION_NAME
information_schema	utf8mb3	utf8mb3_general_ci
learner	utf8mb4	utf8mb4_0900_ai_ci
mysql	utf8mb4	utf8mb4_0900_ai_ci
performance_schema	utf8mb4	utf8mb4_0900_ai_ci
sys	utf8mb4	utf8mb4_0900_ai_ci
```

What it does not have is the conformance tables. There is no list of features and no list of parts, so the question of what the engine implements has no answer inside the engine.

```console runnable
$ mysql learner -e "select count(*) as conformance_tables from information_schema.tables where table_schema = 'information_schema' and table_name like 'SQL%'"
conformance_tables
0
```

The reason is worth a sentence. In this engine the information schema is not a standard veneer over a private catalogue: since version eight the private catalogue is a set of InnoDB tables in the `mysql` schema that no account may read, and these views are the only supported way to read it. So the engine had every reason to widen them.

```console runnable
$ mysql learner -e "select * from mysql.tables limit 1" 2>&1 | head -1
ERROR 3554 (HY000) at line 1: Access to data dictionary table 'mysql.tables' is rejected.
```

```console runnable
$ mysql learner -e "drop table is_m" && echo "and cleared up"
and cleared up
```

## SQLite, which has none of it

A file with one table in it.

```console runnable
$ sqlite3 is.db "create table t (id integer primary key, note text)" && sqlite3 -table is.db "select count(*) as rows_in_the_catalogue from sqlite_schema"
+-----------------------+
| rows_in_the_catalogue |
+-----------------------+
| 1                     |
+-----------------------+
```

There is no information schema. The name resolves to nothing, and nothing in the file is called anything like it.

```console runnable
$ sqlite3 is.db "select count(*) from information_schema.tables" 2>&1 | head -1
Error: in prepare, no such table: information_schema.tables
```

```console runnable
$ sqlite3 is.db "select count(*) as anything_named_information from sqlite_schema where name like 'information%'"
0
```

```console runnable
$ sqlite3 -table is.db "select name from pragma_pragma_list where name like '%schema%' order by 1"
+-----------------+
|      name       |
+-----------------+
| schema_version  |
| trusted_schema  |
| writable_schema |
+-----------------+
```

What there is instead is the one catalogue table this module described in its first lesson, and a pragma per question. The column list is a table valued function over the stored text rather than a view.

```console runnable
$ sqlite3 -table is.db "select name, type from pragma_table_info('t')"
+------+---------+
| name |  type   |
+------+---------+
| id   | INTEGER |
| note | TEXT    |
+------+---------+
```

That is the whole trade in one line. The standard's schema costs sixty five views and five domains and a privilege test in every one of them. This engine answers the same questions with a pragma, in a library with no roles, no privileges and no second connection to filter for.

## Clearing up

```console runnable
$ $P -q -c "drop owned by is_r cascade" -c "drop role is_r" -c "drop role is_team" && echo "the roles are gone"
the roles are gone
```

```console runnable
$ $P -tAc "select count(*) from pg_roles where rolname like 'is_%'"
0
```

```console runnable
$ cd /home/learner && pg_ctl -D /home/learner/lab/is/pgd -m fast stop > stop.log 2>&1 && grep -c "server stopped" stop.log
1
```

```console runnable
$ mysql learner -N -e "select count(*) from information_schema.tables where table_schema = 'learner'"
0
```

```console runnable
$ rm -rf /home/learner/lab/is && test -d /home/learner/lab/is || echo "the folder of our own is gone"
the folder of our own is gone
```

```console runnable
$ pgrep -c -x postgres
9
```

## What to remember

The information schema is sixty five views and four tables, present in every database, and every view is a query against the catalogue with a privilege test in its `WHERE` clause.

That privilege test is the difference that matters: it shows you what the connected role may see, where `pg_class` shows every role everything.

Its types are five domains, so `is_nullable` is the string `YES` and not a boolean, and a `WHERE` clause that treats it as one is an error.

`data_type` is the standard's type name with the length and precision in separate columns, and `udt_name` is the server's. The written form of the type is in neither.

`ordinal_position` is the attribute number, so a dropped column leaves a hole in it, and three ways of counting a table's columns can give three answers.

One trigger on two events is two rows, because `event_manipulation` holds one value.

There is no view for an index, a partition, a tablespace or anything else physical, and no column anywhere whose name mentions one.

The four real tables are the conformance lists, which are a hand maintained claim about the standard rather than a view over anything.

MySQL widened the same schema until it became the catalogue, and SQLite does not have it at all.

```quiz
id: q-is-what-it-is-made-of
question: "What is the information schema made of in this server?"
options:
  - text: "Sixty five views over the catalogue, plus four ordinary tables holding the conformance lists"
    correct: true
    explain: "Every view is a query against pg_class and friends. Only sql_features, sql_parts, sql_implementation_info and sql_sizing are real tables, because nothing in the catalogue could supply them."
  - text: "Sixty nine views, all of them over the catalogue"
    why: "Four of the sixty nine entries are tables with rows of their own, not views. A count of the views gives sixty five."
  - text: "A copy of the catalogue, refreshed when the schema changes"
    why: "Nothing is copied and nothing is refreshed. The views read the same rows the catalogue does, at query time."
  - text: "A set of tables maintained by the server as objects are created"
    why: "Only the four conformance tables hold rows, and they are loaded once at initdb time. Everything else is a view."
```

```quiz
id: q-is-the-where-clause
question: "What does the WHERE clause at the end of the information_schema.tables definition do?"
options:
  - text: "Hides any table the connected role neither owns nor holds a privilege on"
    correct: true
    explain: "It calls pg_has_role, has_table_privilege and has_any_column_privilege, so a role with no privilege on a table gets no row for it."
  - text: "Hides the system schemas, so only your own tables appear"
    why: "The catalogue's own tables are in the view. The filter is about privileges, not about schemas."
  - text: "Restricts the view to the current database"
    why: "Every view in the schema is already restricted to the current database, because the catalogue it reads is."
  - text: "Nothing, in practice: a superuser sees everything, and the clause is for other engines"
    why: "It applies to every role. A superuser passes every test, which is why the filtering is easy to miss until an ordinary role runs the query."
```

```quiz
id: q-is-yes-or-no
question: "Why is select count(*) from information_schema.columns where is_nullable an error?"
options:
  - text: "Because is_nullable is a domain over varchar(3) holding the characters YES or NO, not a boolean"
    correct: true
    explain: "The standard says that column is character data, so the schema declares it as the yes_or_no domain, and a WHERE clause needs a boolean."
  - text: "Because the column is called is_nullable and the parser reserves names beginning with is_"
    why: "Nothing is reserved about the name. The problem is the type of the value."
  - text: "Because a WHERE clause may not name a column of a view without a comparison"
    why: "A boolean column of a view is a perfectly good WHERE clause. This one is not a boolean."
  - text: "Because the column is nullable, and a null cannot drive a WHERE clause"
    why: "A null in a WHERE clause is false, not an error. The refusal names the type, and the type is the domain."
```

```quiz
id: q-is-data-type
question: "A column is declared as varchar(20). What does the standard's column view say about it?"
options:
  - text: "data_type is character varying, character_maximum_length is 20, and udt_name is varchar"
    correct: true
    explain: "The standard splits the type from its modifier, so the length is a column of its own and the written form appears nowhere."
  - text: "data_type is varchar(20), with the modifier included"
    why: "data_type is the standard's type name and never carries a modifier. The length is in character_maximum_length."
  - text: "data_type is varchar, and the length is only in the catalogue's atttypmod"
    why: "The length is in the view, in its own column. The server's name varchar is in udt_name rather than data_type."
  - text: "data_type is character varying(20), which is what format_type returns"
    why: "That is what format_type returns from the catalogue. The standard's view keeps the two apart."
```

```quiz
id: q-is-ordinal-position
question: "A table had its third column dropped. What does ordinal_position look like afterwards?"
options:
  - text: "1, 2, 4, 5: the positions are attribute numbers, and the dropped number is never reused"
    correct: true
    explain: "ordinal_position is attnum, and the rows on disk still have a value in position three, so the number stays out of use and the view has a hole in it."
  - text: "1, 2, 3, 4: the view renumbers, since it does not show the dropped column"
    why: "No renumbering happens. The view filters out the dropped column and reports the remaining attribute numbers as they are."
  - text: "1, 2, 3, 4, 5, with a placeholder name at position three"
    why: "The placeholder name is in pg_attribute. The standard's view has no row for a dropped column at all."
  - text: "1, 2, 4, 5 until the next VACUUM FULL, which renumbers the columns"
    why: "A rewrite does not renumber columns. The on disk layout is addressed by attribute number, and that is why they are never reused."
```

```quiz
id: q-is-trigger-rows
question: "One trigger fires BEFORE INSERT OR UPDATE on a table. How many rows does information_schema.triggers have for it?"
options:
  - text: "Two, one per event, because event_manipulation holds a single value"
    correct: true
    explain: "The standard describes a trigger as having one event, so a trigger on two events is reported as two rows with the same name. pg_trigger has one row."
  - text: "One, with event_manipulation reading INSERT OR UPDATE"
    why: "The column holds one value. There is no row with two events in it."
  - text: "One, because the view is keyed by trigger name"
    why: "Nothing in the view is unique. The name repeats across the two event rows."
  - text: "Two, one BEFORE and one AFTER"
    why: "The split is by event, not by timing. Both rows read BEFORE."
```

```quiz
id: q-is-no-view-for
question: "Which of these can you not ask the information schema about?"
options:
  - text: "The indexes on a table: no view is named for them and no column mentions one"
    correct: true
    explain: "An index is a physical choice and the standard describes the logical schema, so there is nothing to read. pg_indexes answers it in one line."
  - text: "The constraints on a table, which are physical rather than logical"
    why: "Constraints are logical and the standard has four views for them, including the referential rules."
  - text: "The parameters of a function, which this server allows to be overloaded"
    why: "Parameters have a view, keyed by specific_name so that overloads can coexist in a schema the standard says has none."
  - text: "The privileges on a table, which the standard leaves to the implementation"
    why: "The privilege views are the part of the schema most worth using, because the catalogue's answer is an unparsed array."
```

```quiz
id: q-is-four-tables
question: "Why are sql_features and its three companions tables rather than views?"
options:
  - text: "Because nothing in the catalogue records which parts of the standard the server implements"
    correct: true
    explain: "The lists are maintained by hand in the source tree and loaded once at initdb time. There is nothing for a view to read."
  - text: "Because they change too often for a view to keep up"
    why: "They change once per major version. Being a table is about there being no underlying rows, not about how often they change."
  - text: "Because the standard says they must be tables"
    why: "The standard describes the contents of the schema and not how an engine stores them. The other sixty five are views here."
  - text: "Because they hold rows for every database in the cluster"
    why: "They are per database like everything else in the schema, and each database gets the same rows from the template."
```

```quiz
id: q-is-other-engines
question: "What do the other two engines do with the information schema?"
options:
  - text: "MySQL widened it until it became the catalogue, and SQLite does not have it at all"
    correct: true
    explain: "There the standard's views are the only supported way to read a dictionary no account may query, so they carry the engine and the row format and the indexes. SQLite answers the same questions with one catalogue table and a pragma per question."
  - text: "Both implement it, and both keep strictly to the standard's columns"
    why: "MySQL's TABLES has twenty one columns against this server's twelve, and thirty one of its tables are the storage engine's own."
  - text: "MySQL has no information schema, and SQLite implements it over its one catalogue table"
    why: "It is the other way round. SQLite has no such schema, and the name does not resolve to anything."
  - text: "Both have it, and both include the conformance tables"
    why: "MySQL has no table of features or parts, so there is no answer inside the engine to what it implements."
```

```task
id: p-is-schema
title: "The schema itself, and the privilege filter"
folder: /home/learner/lab/is1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/is1
  cd /home/learner/lab/is1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf /home/learner/lab/is1/pgd
  rm -f shape.txt census.txt census-raw.txt domains.txt privilege.txt initdb.log lab.log start.log stop.log
  echo "a folder for the schema itself and the privilege filter"
goal: |
  1. Start a cluster of your own on port 5487 and read back its port into shape.txt. Then group the relations of the information_schema by kind, list the ones that are ordinary tables, and group the whole database's entry in its own tables view by type. Read the one view that names the catalogue, read the schema's access list out of pg_namespace, and count the lines of the last line of the tables view definition that call has_table_privilege.
  2. In census.txt, count the rows in every one of the sixty five views and write a line per view. Then count the views, how many are empty, how many have rows, the three largest, how many of the empty ones have a name beginning with an underscore and pg, and how many views in all have such a name.
  3. In domains.txt, count the domains the schema defines for itself, list them with their type and length, and read the real type of the is_nullable column with pg_typeof. Use that column in a where clause as if it were a boolean to see the refusal, then count the columns that are nullable the way the standard means it. Then list the columns of the tables view with the domain each one is.
  4. In privilege.txt, make a table of three columns and a role that may log in, connect and use the schema, and nothing else. As that role, count the rows for the table in the standard view and in pg_class, then count its columns in the standard view and in pg_attribute, and compare the number of tables the role can see with the number of relations there are.
  5. Grant select on one column to the role. As the role, list the columns of the table it can now see, read the privilege out of the column privileges view, and count the rows the table has in the tables view.
  6. Grant select on the whole table and list the columns again. Then drop what the role owns and the role, count the roles left with that name, stop the cluster and count the line that says it stopped.
hints:
  - 'Loop over the view names with a shell for loop and run a count for each one, writing the count and the name on one line so the file can be sorted and counted afterwards'
  - 'The underscore in a like pattern matches any character, so a pattern for the helper views has to escape it'
  - 'The refusal from the boolean where clause goes to standard error, so redirect it into the file after the append'
  - 'A connection as another role needs the host form with the socket directory, because the cluster was initialised to trust connections'
solution: |
  cd /home/learner/lab/is1
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  pg_ctl -D pgd -l lab.log -o "-p 5487 -c log_line_prefix= -c unix_socket_directories=/home/learner/lab/is1" start > start.log 2>&1
  P="psql -w -X -h /home/learner/lab/is1 -p 5487 -d postgres"
  $P -tAc "select current_setting('port') as a_cluster_of_our_own" > shape.txt
  $P -c "select relkind, count(*) from pg_class where relnamespace = 'information_schema'::regnamespace group by 1 order by 1" >> shape.txt
  $P -c "select relname from pg_class where relnamespace = 'information_schema'::regnamespace and relkind = 'r' order by 1" >> shape.txt
  $P -c "select table_type, count(*) from information_schema.tables group by 1 order by 1" >> shape.txt
  $P -c "select * from information_schema.information_schema_catalog_name" >> shape.txt
  $P -c "select nspacl from pg_namespace where nspname = 'information_schema'" >> shape.txt
  $P -tAc "select pg_get_viewdef('information_schema.tables'::regclass, true)" | tail -1 | grep -c "has_table_privilege" >> shape.txt
  for V in $($P -tAc "select table_name from information_schema.views where table_schema = 'information_schema' order by 1"); do N=$($P -tAc "select count(*) from information_schema.$V"); echo "$N $V"; done > census-raw.txt
  wc -l < census-raw.txt > census.txt
  awk '$1 == 0' census-raw.txt | wc -l >> census.txt
  awk '$1 > 0' census-raw.txt | wc -l >> census.txt
  sort -k1,1nr census-raw.txt | head -3 >> census.txt
  awk '$1 == 0 {print $2}' census-raw.txt | grep -c "^_pg_" >> census.txt
  $P -tAc "select count(*) from information_schema.views where table_schema = 'information_schema' and table_name like '\_pg\_%'" >> census.txt
  $P -tAc "select count(*) as its_own_domains from information_schema.domains where domain_schema = 'information_schema'" > domains.txt
  $P -c "select domain_name, data_type, character_maximum_length from information_schema.domains where domain_schema = 'information_schema' order by 1" >> domains.txt
  $P -c "select pg_typeof(is_nullable) as what_the_column_really_is from information_schema.columns limit 1" >> domains.txt
  $P -c "select count(*) from information_schema.columns where is_nullable" >> domains.txt 2>&1
  $P -tAc "select count(*) from information_schema.columns where is_nullable = 'YES'" >> domains.txt
  $P -c "select column_name, data_type, domain_name from information_schema.columns where table_schema = 'information_schema' and table_name = 'tables' order by ordinal_position" >> domains.txt
  $P -q -c "create table t1 (id serial primary key, a int, b text)"
  $P -q -c "create role is1_r login"
  $P -q -c "grant connect on database postgres to is1_r"
  $P -q -c "grant usage on schema public to is1_r"
  R="psql -w -X -h /home/learner/lab/is1 -p 5487 -d postgres -U is1_r"
  $R -tAc "select count(*) as rows_in_the_standard_view from information_schema.tables where table_name = 't1'" > privilege.txt
  $R -c "select count(*) as rows_in_pg_class from pg_class where relname = 't1'" >> privilege.txt
  $R -c "select count(*) as columns_in_the_standard_view from information_schema.columns where table_name = 't1'" >> privilege.txt
  $R -c "select count(*) as rows_in_pg_attribute from pg_attribute where attrelid = 't1'::regclass and attnum > 0" >> privilege.txt
  $R -c "select (select count(*) from information_schema.tables) < (select count(*) from pg_class) as it_sees_fewer_tables_than_there_are_relations" >> privilege.txt
  $P -q -c "grant select (a) on t1 to is1_r"
  $R -c "select table_name, column_name from information_schema.columns where table_name = 't1' order by 2" >> privilege.txt
  $R -c "select grantor, grantee, column_name, privilege_type from information_schema.column_privileges where table_name = 't1' order by 3" >> privilege.txt
  $R -c "select count(*) as rows_in_the_tables_view from information_schema.tables where table_name = 't1'" >> privilege.txt
  $P -q -c "grant select on t1 to is1_r"
  $R -c "select column_name from information_schema.columns where table_name = 't1' order by ordinal_position" >> privilege.txt
  $P -q -c "drop owned by is1_r cascade"
  $P -q -c "drop role is1_r"
  $P -tAc "select count(*) as roles_left from pg_roles where rolname = 'is1_r'" >> privilege.txt
  pg_ctl -D pgd -m fast stop > stop.log 2>&1
  grep -c "server stopped" stop.log >> privilege.txt
checks:
  - name: "the shape of the schema itself"
    run: cd /home/learner/lab/is1 && test -s shape.txt && cat shape.txt
    expect: |
      5487
       relkind | count 
      ---------+-------
       r       |     4
       v       |    65
      (2 rows)

               relname         
      -------------------------
       sql_features
       sql_implementation_info
       sql_parts
       sql_sizing
      (4 rows)

       table_type | count 
      ------------+-------
       BASE TABLE |    68
       VIEW       |   145
      (2 rows)

       catalog_name 
      --------------
       postgres
      (1 row)

                   nspacl              
      ---------------------------------
       {learner=UC/learner,=U/learner}
      (1 row)

      1
  - name: "a count of every view in it"
    run: cd /home/learner/lab/is1 && test -s census.txt && cat census.txt
    expect: |
      65
      27
      38
      12365 data_type_privileges
      10468 column_privileges
      10468 role_column_grants
      5
      5
  - name: "the five domains it defines"
    run: cd /home/learner/lab/is1 && test -s domains.txt && cat domains.txt
    expect: |
      5
         domain_name   |        data_type         | character_maximum_length 
      -----------------+--------------------------+--------------------------
       cardinal_number | integer                  |                         
       character_data  | character varying        |                         
       sql_identifier  | name                     |                         
       time_stamp      | timestamp with time zone |                         
       yes_or_no       | character varying        |                        3
      (5 rows)

        what_the_column_really_is   
      ------------------------------
       information_schema.yes_or_no
      (1 row)

      ERROR:  argument of WHERE must be type boolean, not type information_schema.yes_or_no
      LINE 1: ...ct count(*) from information_schema.columns where is_nullabl...
                                                                   ^
      1607
               column_name          |     data_type     |  domain_name   
      ------------------------------+-------------------+----------------
       table_catalog                | name              | sql_identifier
       table_schema                 | name              | sql_identifier
       table_name                   | name              | sql_identifier
       table_type                   | character varying | character_data
       self_referencing_column_name | name              | sql_identifier
       reference_generation         | character varying | character_data
       user_defined_type_catalog    | name              | sql_identifier
       user_defined_type_schema     | name              | sql_identifier
       user_defined_type_name       | name              | sql_identifier
       is_insertable_into           | character varying | yes_or_no
       is_typed                     | character varying | yes_or_no
       commit_action                | character varying | character_data
      (12 rows)
  - name: "what a role sees and what the catalog shows it"
    run: cd /home/learner/lab/is1 && test -s privilege.txt && cat privilege.txt
    expect: |
      0
       rows_in_pg_class 
      ------------------
                      1
      (1 row)

       columns_in_the_standard_view 
      ------------------------------
                                  0
      (1 row)

       rows_in_pg_attribute 
      ----------------------
                          3
      (1 row)

       it_sees_fewer_tables_than_there_are_relations 
      -----------------------------------------------
       t
      (1 row)

       table_name | column_name 
      ------------+-------------
       t1         | a
      (1 row)

       grantor | grantee | column_name | privilege_type 
      ---------+---------+-------------+----------------
       learner | is1_r   | a           | SELECT
      (1 row)

       rows_in_the_tables_view 
      -------------------------
                             1
      (1 row)

       column_name 
      -------------
       id
       a
       b
      (3 rows)

      0
      1
```

```task
id: p-is-columns
title: "One table, read through the standard views"
folder: /home/learner/lab/is2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/is2
  cd /home/learner/lab/is2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf /home/learner/lab/is2/pgd
  rm -f columns.txt dropped.txt types.txt constraints.txt initdb.log lab.log start.log stop.log
  echo "a folder for one table read through the standard views"
goal: |
  1. Start a cluster of your own on port 5488 and make a table with a serial key, a reference to itself, a varchar of twenty that is not null and has a default, a numeric of ten and two, an array of integers and a check constraint.
  2. In columns.txt, read the type the standard calls the table and whether it can be inserted into, on one line. Then list its columns with the position, the standard type, the server type and the nullable flag, then the length and the three numeric columns, then the standard type beside what format_type makes of the same column, then the default and the identity and generated flags, then the three columns that describe the array.
  3. In dropped.txt, drop the third column. Collect the positions that are left into one line, then list them with their names, then list pg_attribute for the same table, then read the three counts of the table's columns side by side: the standard view, pg_attribute and relnatts.
  4. In types.txt, make a domain over numeric with a check, an enum and a composite type, and add a column of the domain and a column of the enum to the table. Count your own domains, then read the three columns that describe the domain column, the enum column and the array column. Read the domain from the domains view, and its check clause by joining the domain constraints to the check constraints.
  5. Read the composite type out of the user defined types view and its fields out of the attributes view, then count the rows the enum has there. Then make a table with an identity column and a stored generated column and read the four identity columns and the two generated ones.
  6. In constraints.txt, count the constraints on the first table and list them with their type and deferral flags. Count the not null rows pg_constraint has for it, then list every check clause in the schema, then the key columns, then the referential rules, then every column any constraint on the table refers to. Stop the cluster and count the line that says it stopped.
hints:
  - 'The standard type and the written form differ, so join the column view to pg_attribute and print format_type beside data_type to see it'
  - 'A dropped column leaves its attribute number out of use, so collect the positions with string_agg to see the hole on one line'
  - 'The domain constraint view and the check constraint view share the schema and the constraint name, so join them with using'
  - 'Since version seventeen a not null constraint is a pg_constraint row of type n, and the standard has no such type, so look at what the table constraints view calls it'
solution: |
  cd /home/learner/lab/is2
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  pg_ctl -D pgd -l lab.log -o "-p 5488 -c log_line_prefix= -c unix_socket_directories=/home/learner/lab/is2" start > start.log 2>&1
  P="psql -w -X -h /home/learner/lab/is2 -p 5488 -d postgres"
  $P -q -c "create table t2 (id serial primary key, cid int references t2(id), note varchar(20) not null default 'x', amount numeric(10,2), tags int[], check (amount > 0))"
  $P -tAc "select table_type || ' ' || is_insertable_into as what_the_standard_calls_it from information_schema.tables where table_name = 't2'" > columns.txt
  $P -c "select ordinal_position, column_name, data_type, udt_name, is_nullable from information_schema.columns where table_name = 't2' order by 1" >> columns.txt
  $P -c "select column_name, character_maximum_length, numeric_precision, numeric_precision_radix, numeric_scale from information_schema.columns where table_name = 't2' order by ordinal_position" >> columns.txt
  $P -c "select c.column_name, c.data_type, format_type(a.atttypid, a.atttypmod) as what_the_catalogue_says from information_schema.columns c join pg_attribute a on a.attrelid = 't2'::regclass and a.attname = c.column_name where c.table_name = 't2' order by a.attnum" >> columns.txt
  $P -c "select column_name, column_default, is_identity, is_generated from information_schema.columns where table_name = 't2' order by ordinal_position" >> columns.txt
  $P -c "select column_name, data_type, udt_schema, udt_name from information_schema.columns where table_name = 't2' and column_name = 'tags'" >> columns.txt
  $P -q -c "alter table t2 drop column note"
  $P -tAc "select string_agg(ordinal_position::text, ',' order by ordinal_position) as the_positions_that_are_left from information_schema.columns where table_name = 't2'" > dropped.txt
  $P -c "select ordinal_position, column_name from information_schema.columns where table_name = 't2' order by 1" >> dropped.txt
  $P -c "select attnum, attname, attisdropped from pg_attribute where attrelid = 't2'::regclass and attnum > 0 order by 1" >> dropped.txt
  $P -c "select (select count(*) from information_schema.columns where table_name = 't2') as in_the_standard_view, (select count(*) from pg_attribute where attrelid = 't2'::regclass and attnum > 0) as in_pg_attribute, (select relnatts from pg_class where oid = 't2'::regclass) as in_relnatts" >> dropped.txt
  $P -q -c "create domain d2 as numeric(8,2) check (value > 0)"
  $P -q -c "create type e2 as enum ('a', 'b')"
  $P -q -c "create type c2 as (a int, b text)"
  $P -q -c "alter table t2 add column d d2"
  $P -q -c "alter table t2 add column e e2"
  $P -tAc "select count(*) as our_own_domains from information_schema.domains where domain_schema = 'public'" > types.txt
  $P -c "select column_name, data_type, domain_name, udt_name, numeric_precision from information_schema.columns where table_name = 't2' and column_name in ('d', 'e', 'tags') order by 1" >> types.txt
  $P -c "select domain_name, data_type, numeric_precision, numeric_scale, domain_default from information_schema.domains where domain_schema = 'public'" >> types.txt
  $P -c "select constraint_name, check_clause from information_schema.domain_constraints dc join information_schema.check_constraints cc using (constraint_schema, constraint_name) where dc.domain_name = 'd2'" >> types.txt
  $P -c "select user_defined_type_name, user_defined_type_category, is_instantiable from information_schema.user_defined_types" >> types.txt
  $P -c "select attribute_name, data_type, ordinal_position from information_schema.attributes order by 3" >> types.txt
  $P -c "select count(*) as rows_for_the_enum from information_schema.user_defined_types where user_defined_type_name = 'e2'" >> types.txt
  $P -q -c "create table g2 (id int generated always as identity, w numeric, g numeric generated always as (w * 2) stored)"
  $P -c "select column_name, is_identity, identity_generation, identity_start, identity_increment from information_schema.columns where table_name = 'g2' order by ordinal_position" >> types.txt
  $P -c "select column_name, is_generated, generation_expression from information_schema.columns where table_name = 'g2' order by ordinal_position" >> types.txt
  $P -tAc "select count(*) as constraints_on_the_table from information_schema.table_constraints where table_name = 't2'" > constraints.txt
  $P -c "select constraint_name, constraint_type, is_deferrable, initially_deferred from information_schema.table_constraints where table_name = 't2' order by 1" >> constraints.txt
  $P -c "select count(*) as not_null_rows_in_pg_constraint from pg_constraint where conrelid = 't2'::regclass and contype = 'n'" >> constraints.txt
  $P -c "select constraint_name, check_clause from information_schema.check_constraints where constraint_schema = 'public' order by 1" >> constraints.txt
  $P -c "select constraint_name, column_name, ordinal_position, position_in_unique_constraint from information_schema.key_column_usage where table_name = 't2' order by 1, 3" >> constraints.txt
  $P -c "select constraint_name, unique_constraint_name, match_option, update_rule, delete_rule from information_schema.referential_constraints where constraint_schema = 'public'" >> constraints.txt
  $P -c "select constraint_name, table_name, column_name from information_schema.constraint_column_usage where table_name = 't2' order by 1, 3" >> constraints.txt
  pg_ctl -D pgd -m fast stop > stop.log 2>&1
  grep -c "server stopped" stop.log >> constraints.txt
checks:
  - name: "one table through the standard column view"
    run: cd /home/learner/lab/is2 && test -s columns.txt && cat columns.txt
    expect: |
      BASE TABLE YES
       ordinal_position | column_name |     data_type     | udt_name | is_nullable 
      ------------------+-------------+-------------------+----------+-------------
                      1 | id          | integer           | int4     | NO
                      2 | cid         | integer           | int4     | YES
                      3 | note        | character varying | varchar  | NO
                      4 | amount      | numeric           | numeric  | YES
                      5 | tags        | ARRAY             | _int4    | YES
      (5 rows)

       column_name | character_maximum_length | numeric_precision | numeric_precision_radix | numeric_scale 
      -------------+--------------------------+-------------------+-------------------------+---------------
       id          |                          |                32 |                       2 |             0
       cid         |                          |                32 |                       2 |             0
       note        |                       20 |                   |                         |              
       amount      |                          |                10 |                      10 |             2
       tags        |                          |                   |                         |              
      (5 rows)

       column_name |     data_type     | what_the_catalogue_says 
      -------------+-------------------+-------------------------
       id          | integer           | integer
       cid         | integer           | integer
       note        | character varying | character varying(20)
       amount      | numeric           | numeric(10,2)
       tags        | ARRAY             | integer[]
      (5 rows)

       column_name |         column_default         | is_identity | is_generated 
      -------------+--------------------------------+-------------+--------------
       id          | nextval('t2_id_seq'::regclass) | NO          | NEVER
       cid         |                                | NO          | NEVER
       note        | 'x'::character varying         | NO          | NEVER
       amount      |                                | NO          | NEVER
       tags        |                                | NO          | NEVER
      (5 rows)

       column_name | data_type | udt_schema | udt_name 
      -------------+-----------+------------+----------
       tags        | ARRAY     | pg_catalog | _int4
      (1 row)
  - name: "the hole a dropped column leaves"
    run: cd /home/learner/lab/is2 && test -s dropped.txt && cat dropped.txt
    expect: |
      1,2,4,5
       ordinal_position | column_name 
      ------------------+-------------
                      1 | id
                      2 | cid
                      4 | amount
                      5 | tags
      (4 rows)

       attnum |           attname            | attisdropped 
      --------+------------------------------+--------------
            1 | id                           | f
            2 | cid                          | f
            3 | ........pg.dropped.3........ | t
            4 | amount                       | f
            5 | tags                         | f
      (5 rows)

       in_the_standard_view | in_pg_attribute | in_relnatts 
      ----------------------+-----------------+-------------
                          4 |               5 |           5
      (1 row)
  - name: "a domain, an enum and a composite type"
    run: cd /home/learner/lab/is2 && test -s types.txt && cat types.txt
    expect: |
      1
       column_name |  data_type   | domain_name | udt_name | numeric_precision 
      -------------+--------------+-------------+----------+-------------------
       d           | numeric      | d2          | numeric  |                 8
       e           | USER-DEFINED |             | e2       |                  
       tags        | ARRAY        |             | _int4    |                  
      (3 rows)

       domain_name | data_type | numeric_precision | numeric_scale | domain_default 
      -------------+-----------+-------------------+---------------+----------------
       d2          | numeric   |                 8 |             2 | 
      (1 row)

       constraint_name |      check_clause      
      -----------------+------------------------
       d2_check        | (VALUE > (0)::numeric)
      (1 row)

       user_defined_type_name | user_defined_type_category | is_instantiable 
      ------------------------+----------------------------+-----------------
       c2                     | STRUCTURED                 | YES
      (1 row)

       attribute_name | data_type | ordinal_position 
      ----------------+-----------+------------------
       a              | integer   |                1
       b              | text      |                2
      (2 rows)

       rows_for_the_enum 
      -------------------
                       0
      (1 row)

       column_name | is_identity | identity_generation | identity_start | identity_increment 
      -------------+-------------+---------------------+----------------+--------------------
       id          | YES         | ALWAYS              | 1              | 1
       w           | NO          |                     |                | 
       g           | NO          |                     |                | 
      (3 rows)

       column_name | is_generated | generation_expression 
      -------------+--------------+-----------------------
       id          | NEVER        | 
       w           | NEVER        | 
       g           | ALWAYS       | (w * (2)::numeric)
      (3 rows)
  - name: "the four constraint views"
    run: cd /home/learner/lab/is2 && test -s constraints.txt && cat constraints.txt
    expect: |
      4
       constraint_name | constraint_type | is_deferrable | initially_deferred 
      -----------------+-----------------+---------------+--------------------
       t2_amount_check | CHECK           | NO            | NO
       t2_cid_fkey     | FOREIGN KEY     | NO            | NO
       t2_id_not_null  | CHECK           | NO            | NO
       t2_pkey         | PRIMARY KEY     | NO            | NO
      (4 rows)

       not_null_rows_in_pg_constraint 
      --------------------------------
                                    1
      (1 row)

       constraint_name |      check_clause       
      -----------------+-------------------------
       d2_check        | (VALUE > (0)::numeric)
       g2_id_not_null  | id IS NOT NULL
       t2_amount_check | (amount > (0)::numeric)
       t2_id_not_null  | id IS NOT NULL
      (4 rows)

       constraint_name | column_name | ordinal_position | position_in_unique_constraint 
      -----------------+-------------+------------------+-------------------------------
       t2_cid_fkey     | cid         |                1 |                             1
       t2_pkey         | id          |                1 |                              
      (2 rows)

       constraint_name | unique_constraint_name | match_option | update_rule | delete_rule 
      -----------------+------------------------+--------------+-------------+-------------
       t2_cid_fkey     | t2_pkey                | NONE         | NO ACTION   | NO ACTION
      (1 row)

       constraint_name | table_name | column_name 
      -----------------+------------+-------------
       t2_amount_check | t2         | amount
       t2_cid_fkey     | t2         | id
       t2_id_not_null  | t2         | id
       t2_pkey         | t2         | id
      (4 rows)

      1
```

```task
id: p-is-engines
title: "The gaps, the conformance tables and the other engines"
folder: /home/learner/lab/is3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/is3
  cd /home/learner/lab/is3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf /home/learner/lab/is3/pgd
  rm -f gaps.txt routines.txt standard.txt engines.txt is3.db initdb.log lab.log start.log stop.log
  mysql learner -e "drop table if exists is3_m" > /dev/null 2>&1
  echo "a folder for the gaps, the conformance tables and the other engines"
goal: |
  1. Start a cluster of your own on port 5489, make a table with an index and a sequence, and in gaps.txt count the columns of the whole schema whose name mentions an index. Then count the ones that mention a partition, a tablespace and an oid, and list the views and columns the oid ones are in. Count the views named for an index, then answer the same question from the catalogue with pg_indexes.
  2. List the views whose name mentions a trigger, then make a trigger function and a trigger that fires before insert or update, and read the trigger out of the standard view with its event, timing and orientation. Count the rows it has there beside the rows pg_trigger has. Then make a partitioned table with one partition and read both from the standard view and from pg_class.
  3. In routines.txt, make a function in SQL with a default argument and a function in the server's own language. Count your routines, then read the kind, the return type, the language, the body kind, the security type and the deterministic flag for each, then the definitions, then the parameters with the specific name masked.
  4. Make a second function with the same name and a different argument type, and read both out of the routines view by their specific name. Then make a view and read its flags, its definition and the columns it uses.
  5. In standard.txt, count the features in the conformance table and group them by whether they are supported. Read three of them by identifier, count the parts and how many are claimed, read three rows of the implementation information, and check that the version row begins with the major version. Read the sizing rows whose name is about a name length, count the sizing rows, then read the schemata, the character set and the sequence.
  6. In engines.txt, count the tables in the MySQL information schema, how many are the storage engine's own, and how many columns its tables view has. Make the same shape of table there and read its row, its columns with the written type and the extra and key columns, and its constraints. Add an index and read it out of the statistics view, drop a column and read the positions again, count the conformance tables, and try to read a dictionary table directly. Drop the table. Then make a SQLite file, ask it for the information schema, count anything in its catalogue named after it, and read the column list with a pragma. Remove the file, stop the cluster and count the line that says it stopped.
hints:
  - 'A count of the columns of the whole schema whose name mentions an index is the quickest way to prove there is no view for one'
  - 'One trigger on two events is two rows in the standard view and one row in pg_trigger, so count both in the same query'
  - 'A specific name carries the routines oid, so mask the trailing digits with regexp_replace before writing it to a file'
  - 'The MySQL client needs the database named on the command line, and its first reading can use the flag that leaves out the column headings'
solution: |
  cd /home/learner/lab/is3
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  pg_ctl -D pgd -l lab.log -o "-p 5489 -c log_line_prefix= -c unix_socket_directories=/home/learner/lab/is3" start > start.log 2>&1
  P="psql -w -X -h /home/learner/lab/is3 -p 5489 -d postgres"
  $P -q -c "create table t3 (id int primary key, note text)"
  $P -q -c "create index t3_note on t3 (note)"
  $P -q -c "create sequence q3 start 5 increment 2 maxvalue 99 cycle"
  $P -tAc "select count(*) as columns_mentioning_an_index from information_schema.columns where table_schema = 'information_schema' and column_name like '%index%'" > gaps.txt
  $P -c "select count(*) filter (where column_name like '%partition%') as about_partitions, count(*) filter (where column_name like '%tablespace%') as about_tablespaces, count(*) filter (where column_name like '%oid%') as about_oids from information_schema.columns where table_schema = 'information_schema'" >> gaps.txt
  $P -c "select distinct table_name, column_name from information_schema.columns where table_schema = 'information_schema' and column_name like '%oid%' order by 1" >> gaps.txt
  $P -c "select count(*) as views_named_for_an_index from information_schema.tables where table_schema = 'information_schema' and table_name like '%index%'" >> gaps.txt
  $P -c "select indexname from pg_indexes where tablename = 't3' order by 1" >> gaps.txt
  $P -c "select table_name from information_schema.tables where table_schema = 'information_schema' and table_name like '%trigger%' order by 1" >> gaps.txt
  $P -q -c 'create function f3() returns trigger language plpgsql as $q$begin return new; end$q$'
  $P -q -c "create trigger t3_trg before insert or update on t3 for each row execute function f3()"
  $P -c "select trigger_name, event_manipulation, action_timing, action_orientation from information_schema.triggers where event_object_table = 't3' order by 2" >> gaps.txt
  $P -c "select count(*) as rows_in_the_standard_view, (select count(*) from pg_trigger where tgrelid = 't3'::regclass and not tgisinternal) as rows_in_pg_trigger from information_schema.triggers where event_object_table = 't3'" >> gaps.txt
  $P -q -c "create table p3 (id int, made_on date) partition by range (made_on)"
  $P -q -c "create table p3a partition of p3 for values from ('2020-01-01') to ('2021-01-01')"
  $P -c "select table_name, table_type from information_schema.tables where table_name like 'p3%' order by 1" >> gaps.txt
  $P -c "select relname, relkind, relispartition from pg_class where relname like 'p3%' order by 1" >> gaps.txt
  $P -q -c "create function s3(a int, b text default 'x') returns int language sql as 'select a'"
  $P -q -c 'create function l3() returns int language plpgsql as $q$begin return 1; end$q$'
  $P -tAc "select count(*) as routines_of_our_own from information_schema.routines where routine_schema = 'public'" > routines.txt
  $P -c "select routine_name, routine_type, data_type, external_language, routine_body, security_type, is_deterministic from information_schema.routines where routine_schema = 'public' order by 1" >> routines.txt
  $P -c "select routine_name, routine_definition from information_schema.routines where routine_schema = 'public' order by 1" >> routines.txt
  $P -c "select regexp_replace(specific_name, '[0-9]+$', 'NNNNN') as specific_name, ordinal_position, parameter_name, data_type, parameter_mode, parameter_default from information_schema.parameters where specific_schema = 'public' order by 1, 2" >> routines.txt
  $P -q -c "create function s3(a text) returns text language sql as 'select a'"
  $P -c "select regexp_replace(specific_name, '[0-9]+$', 'NNNNN') as specific_name, routine_name, data_type from information_schema.routines where routine_name = 's3' order by 3" >> routines.txt
  $P -q -c "create view v3 as select id, note from t3 where note is not null"
  $P -c "select table_name, check_option, is_updatable, is_insertable_into, is_trigger_updatable from information_schema.views where table_schema = 'public'" >> routines.txt
  $P -c "select view_definition from information_schema.views where table_name = 'v3'" >> routines.txt
  $P -c "select view_name, table_name, column_name from information_schema.view_column_usage where view_name = 'v3' order by 3" >> routines.txt
  $P -tAc "select count(*) as features from information_schema.sql_features" > standard.txt
  $P -c "select is_supported, count(*) from information_schema.sql_features group by 1 order by 1" >> standard.txt
  $P -c "select feature_id, feature_name, is_supported from information_schema.sql_features where feature_id in ('B012', 'S023', 'T211') order by 1" >> standard.txt
  $P -c "select count(*) as parts, count(*) filter (where is_supported = 'NO') as none_of_them_claimed from information_schema.sql_parts" >> standard.txt
  $P -c "select implementation_info_name, character_value, integer_value from information_schema.sql_implementation_info where implementation_info_name in ('DBMS NAME', 'IDENTIFIER CASE', 'NULL COLLATION') order by 1" >> standard.txt
  $P -c "select character_value like '18%' as the_major_version from information_schema.sql_implementation_info where implementation_info_name = 'DBMS VERSION'" >> standard.txt
  $P -c "select sizing_name, supported_value from information_schema.sql_sizing where sizing_name like '%NAME LENGTH%' order by 1" >> standard.txt
  $P -c "select count(*) as sizing_rows from information_schema.sql_sizing" >> standard.txt
  $P -c "select catalog_name, schema_name, schema_owner from information_schema.schemata where schema_name not like 'pg_t%' order by 2" >> standard.txt
  $P -c "select character_set_name, character_repertoire, form_of_use from information_schema.character_sets" >> standard.txt
  $P -c "select sequence_name, data_type, start_value, increment, cycle_option from information_schema.sequences" >> standard.txt
  mysql learner -N -e "select count(*) as tables_in_the_schema from information_schema.tables where table_schema = 'information_schema'" > engines.txt
  mysql learner -e "select count(*) as of_those_innodb_only from information_schema.tables where table_schema = 'information_schema' and table_name like 'INNODB%'" >> engines.txt
  mysql learner -e "select count(*) as columns_of_the_tables_view from information_schema.columns where table_schema = 'information_schema' and table_name = 'TABLES'" >> engines.txt
  mysql learner -e "create table is3_m (id int auto_increment primary key, note varchar(20) not null default 'x', amount decimal(10,2), check (amount > 0))" && echo "the same shape of table, in the other engine" >> engines.txt
  mysql learner -e "select table_name, table_type, engine, row_format from information_schema.tables where table_name = 'is3_m'" >> engines.txt
  mysql learner -e "select ordinal_position, column_name, data_type, column_type, is_nullable, column_default, extra, column_key from information_schema.columns where table_name = 'is3_m' order by ordinal_position" >> engines.txt
  mysql learner -e "select constraint_name, constraint_type from information_schema.table_constraints where table_name = 'is3_m' order by 1" >> engines.txt
  mysql learner -e "create index is3_m_note on is3_m (note)" && echo "an index, which the standard has no view for" >> engines.txt
  mysql learner -e "select index_name, seq_in_index, column_name, non_unique, index_type from information_schema.statistics where table_name = 'is3_m' order by index_name" >> engines.txt
  mysql learner -e "alter table is3_m drop column note" >> engines.txt
  mysql learner -e "select ordinal_position, column_name from information_schema.columns where table_name = 'is3_m' order by ordinal_position" >> engines.txt
  mysql learner -e "select count(*) as conformance_tables from information_schema.tables where table_schema = 'information_schema' and table_name like 'SQL%'" >> engines.txt
  mysql learner -e "select * from mysql.tables limit 1" >> engines.txt 2>&1
  mysql learner -e "drop table is3_m" && echo "and cleared up" >> engines.txt
  sqlite3 is3.db "create table t (id integer primary key, note text)"
  sqlite3 is3.db "select count(*) from information_schema.tables" >> engines.txt 2>&1
  sqlite3 -table is3.db "select count(*) as anything_named_information from sqlite_schema where name like 'information%'" >> engines.txt
  sqlite3 -table is3.db "select name, type from pragma_table_info('t')" >> engines.txt
  rm -f is3.db
  pg_ctl -D pgd -m fast stop > stop.log 2>&1
  grep -c "server stopped" stop.log >> standard.txt
checks:
  - name: "what the schema has no view for"
    run: cd /home/learner/lab/is3 && test -s gaps.txt && cat gaps.txt
    expect: |
      0
       about_partitions | about_tablespaces | about_oids 
      ------------------+-------------------+------------
                      0 |                 0 |          3
      (1 row)

              table_name         | column_name 
      ---------------------------+-------------
       _pg_foreign_data_wrappers | oid
       _pg_foreign_servers       | oid
       _pg_user_mappings         | oid
      (3 rows)

       views_named_for_an_index 
      --------------------------
                              0
      (1 row)

       indexname 
      -----------
       t3_note
       t3_pkey
      (2 rows)

              table_name        
      --------------------------
       triggered_update_columns
       triggers
      (2 rows)

       trigger_name | event_manipulation | action_timing | action_orientation 
      --------------+--------------------+---------------+--------------------
       t3_trg       | INSERT             | BEFORE        | ROW
       t3_trg       | UPDATE             | BEFORE        | ROW
      (2 rows)

       rows_in_the_standard_view | rows_in_pg_trigger 
      ---------------------------+--------------------
                               2 |                  1
      (1 row)

       table_name | table_type 
      ------------+------------
       p3         | BASE TABLE
       p3a        | BASE TABLE
      (2 rows)

       relname | relkind | relispartition 
      ---------+---------+----------------
       p3      | p       | f
       p3a     | r       | t
      (2 rows)
  - name: "routines, parameters and views"
    run: cd /home/learner/lab/is3 && test -s routines.txt && cat routines.txt
    expect: |
      3
       routine_name | routine_type | data_type | external_language | routine_body | security_type | is_deterministic 
      --------------+--------------+-----------+-------------------+--------------+---------------+------------------
       f3           | FUNCTION     | trigger   | PLPGSQL           | EXTERNAL     | INVOKER       | NO
       l3           | FUNCTION     | integer   | PLPGSQL           | EXTERNAL     | INVOKER       | NO
       s3           | FUNCTION     | integer   | SQL               | SQL          | INVOKER       | NO
      (3 rows)

       routine_name |  routine_definition   
      --------------+-----------------------
       f3           | begin return new; end
       l3           | begin return 1; end
       s3           | select a
      (3 rows)

       specific_name | ordinal_position | parameter_name | data_type | parameter_mode | parameter_default 
      ---------------+------------------+----------------+-----------+----------------+-------------------
       s3_NNNNN      |                1 | a              | integer   | IN             | 
       s3_NNNNN      |                2 | b              | text      | IN             | 'x'::text
      (2 rows)

       specific_name | routine_name | data_type 
      ---------------+--------------+-----------
       s3_NNNNN      | s3           | integer
       s3_NNNNN      | s3           | text
      (2 rows)

       table_name | check_option | is_updatable | is_insertable_into | is_trigger_updatable 
      ------------+--------------+--------------+--------------------+----------------------
       v3         | NONE         | YES          | YES                | NO
      (1 row)

             view_definition       
      -----------------------------
        SELECT id,                +
           note                   +
          FROM t3                 +
         WHERE (note IS NOT NULL);
      (1 row)

       view_name | table_name | column_name 
      -----------+------------+-------------
       v3        | t3         | id
       v3        | t3         | note
      (2 rows)
  - name: "the four tables about the standard itself"
    run: cd /home/learner/lab/is3 && test -s standard.txt && cat standard.txt
    expect: |
      755
       is_supported | count 
      --------------+-------
       NO           |   296
       YES          |   459
      (2 rows)

       feature_id |       feature_name       | is_supported 
      ------------+--------------------------+--------------
       B012       | Embedded C               | YES
       S023       | Basic structured types   | NO
       T211       | Basic trigger capability | NO
      (3 rows)

       parts | none_of_them_claimed 
      -------+----------------------
          11 |                   11
      (1 row)

       implementation_info_name | character_value | integer_value 
      --------------------------+-----------------+---------------
       DBMS NAME                | PostgreSQL      |              
       IDENTIFIER CASE          |                 |             3
       NULL COLLATION           |                 |             0
      (3 rows)

       the_major_version 
      -------------------
       t
      (1 row)

               sizing_name         | supported_value 
      -----------------------------+-----------------
       MAXIMUM CATALOG NAME LENGTH |              63
       MAXIMUM COLUMN NAME LENGTH  |              63
       MAXIMUM CURSOR NAME LENGTH  |              63
       MAXIMUM SCHEMA NAME LENGTH  |              63
       MAXIMUM TABLE NAME LENGTH   |              63
       MAXIMUM USER NAME LENGTH    |              63
      (6 rows)

       sizing_rows 
      -------------
                23
      (1 row)

       catalog_name |    schema_name     |   schema_owner    
      --------------+--------------------+-------------------
       postgres     | information_schema | learner
       postgres     | pg_catalog         | learner
       postgres     | public             | pg_database_owner
      (3 rows)

       character_set_name | character_repertoire | form_of_use 
      --------------------+----------------------+-------------
       UTF8               | UCS                  | UTF8
      (1 row)

       sequence_name | data_type | start_value | increment | cycle_option 
      ---------------+-----------+-------------+-----------+--------------
       q3            | bigint    | 5           | 2         | YES
      (1 row)

      1
  - name: "the same questions in the other two engines"
    run: cd /home/learner/lab/is3 && test -s engines.txt && cat engines.txt
    expect: |
      78
      of_those_innodb_only
      31
      columns_of_the_tables_view
      21
      the same shape of table, in the other engine
      TABLE_NAME	TABLE_TYPE	ENGINE	ROW_FORMAT
      is3_m	BASE TABLE	InnoDB	Dynamic
      ORDINAL_POSITION	COLUMN_NAME	DATA_TYPE	COLUMN_TYPE	IS_NULLABLE	COLUMN_DEFAULT	EXTRA	COLUMN_KEY
      1	id	int	int	NO	NULL	auto_increment	PRI
      2	note	varchar	varchar(20)	NO	x		
      3	amount	decimal	decimal(10,2)	YES	NULL		
      CONSTRAINT_NAME	CONSTRAINT_TYPE
      is3_m_chk_1	CHECK
      PRIMARY	PRIMARY KEY
      an index, which the standard has no view for
      INDEX_NAME	SEQ_IN_INDEX	COLUMN_NAME	NON_UNIQUE	INDEX_TYPE
      is3_m_note	1	note	1	BTREE
      PRIMARY	1	id	0	BTREE
      ORDINAL_POSITION	COLUMN_NAME
      1	id
      2	amount
      conformance_tables
      0
      ERROR 3554 (HY000) at line 1: Access to data dictionary table 'mysql.tables' is rejected.
      and cleared up
      Error: in prepare, no such table: information_schema.tables
      +----------------------------+
      | anything_named_information |
      +----------------------------+
      | 0                          |
      +----------------------------+
      +------+---------+
      | name |  type   |
      +------+---------+
      | id   | INTEGER |
      | note | TEXT    |
      +------+---------+
```
