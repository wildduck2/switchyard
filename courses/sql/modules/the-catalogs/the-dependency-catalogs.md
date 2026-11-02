---
id: the-dependency-catalogs
title: "The dependency catalogs"
summary: "Read pg_depend and pg_shdepend, work out what a drop would refuse and what a cascade would take, and say why a built-in object has no row at all."
minutes: 45
objectives:
  - "Read a pg_depend row: the two object addresses, the column numbers and the letter that says what the dependency is."
  - "Tell auto, internal and normal dependencies apart by what each one does to a drop."
  - "Work out what a cascade will take before you run it, and say why a recursive query of your own is not the same answer."
  - "Read pg_shdepend for a role, and say what MySQL and SQLite record in place of all of this."
---

The last lesson read the two tables the server keeps about relations and columns. This one reads the two it keeps about how objects hang off each other.

Every `DROP` you have run in this course consulted them. When the server refuses to drop a table because a view reads it, when `CASCADE` prints a notice listing three objects it took with it, when `DROP ROLE` tells you the role still owns something in another database: all of that is one of these two catalogues being walked. Nothing else in the server knows what depends on what, and neither catalogue is written by hand.

The lab is the course cluster, a second database we create and drop again, the course MySQL and one SQLite file. Nothing is installed and nothing is restarted.

```console runnable
$ cd /home/learner/lab/dep
```

```console runnable
$ Q="psql -w -X -d learner"
```

```console runnable
$ QQ="psql -w -X -q -d learner"
```

## The two catalogues

`pg_depend` has seven columns and they are two addresses and a letter.

```console runnable
$ $Q -c "select attname, format_type(atttypid, atttypmod) as the_type from pg_attribute where attrelid = 'pg_depend'::regclass and attnum > 0 order by attnum"
   attname   | the_type 
-------------+----------
 classid     | oid
 objid       | oid
 objsubid    | integer
 refclassid  | oid
 refobjid    | oid
 refobjsubid | integer
 deptype     | "char"
(7 rows)
```

The first three are the dependent object: the catalogue it lives in, its row's oid in that catalogue, and a sub-id which is a column number when the object is a column of a table and zero otherwise. The next three are the same thing for the object it depends on. The last says what kind of dependency it is.

That shape is why one catalogue can record a dependency between any two objects in the server. There is no column for a table oid or a function oid, because `classid` says which catalogue to read `objid` against. A row saying that a view's rule depends on a column of a table is written in the same seven columns as a row saying that a cast depends on a function.

`pg_shdepend` has the same shape plus one column at the front.

```console runnable
$ $Q -c "select attname, format_type(atttypid, atttypmod) as the_type from pg_attribute where attrelid = 'pg_shdepend'::regclass and attnum > 0 order by attnum"
  attname   | the_type 
------------+----------
 dbid       | oid
 classid    | oid
 objid      | oid
 objsubid   | integer
 refclassid | oid
 refobjid   | oid
 deptype    | "char"
(7 rows)
```

The extra column is the database the dependent object is in, and the reason for it is in the next reading.

```console runnable
$ $Q -c "select relname, relkind, relisshared, relhasindex from pg_class where relname in ('pg_depend', 'pg_shdepend') order by relname"
   relname   | relkind | relisshared | relhasindex 
-------------+---------+-------------+-------------
 pg_depend   | r       | f           | t
 pg_shdepend | r       | t           | t
(2 rows)
```

`pg_shdepend` is shared: one copy for the whole cluster, not one per database, which is what the lesson on [[roles-and-security]] meant when it said a role is a cluster-wide object. A table in your database may depend on a role, and the role has no idea which database that is unless the row says so. `pg_depend` needs no such column because both of its objects are always in the database the row is in.

Neither catalogue has a primary key.

```console runnable
$ $Q -c "select indexrelid::regclass as the_index, indisprimary, indisunique, indnatts from pg_index where indrelid = 'pg_depend'::regclass order by 1"
         the_index         | indisprimary | indisunique | indnatts 
---------------------------+--------------+-------------+----------
 pg_depend_depender_index  | f            | f           |        3
 pg_depend_reference_index | f            | f           |        3
(2 rows)
```

Two indexes, neither of them unique, because a dependency is not an identity: the same pair of objects can perfectly well be recorded twice, as you will see when a view reads two columns of one table. The first index is on the dependent object and the second on the object depended upon, which are the two directions the server walks: what does this object need, and what needs this object.

## What has no row at all

The letter in `deptype` has had a seventh value in older versions, for pinned objects, and this is what it counts now.

```console runnable
$ $Q -c "select count(*) as pinned_rows from pg_depend where deptype = 'p'"
 pinned_rows 
-------------
           0
(1 row)
```

Nothing. A built-in object used to get a row in `pg_depend` saying it was pinned, one for every type and function and operator the server was built with, which was tens of thousands of rows that never changed and never would. Since version 14 the server decides it from the oid instead.

```console runnable
$ $Q -c "select count(*) as rows_about_the_integer_type from pg_depend where refclassid = 'pg_type'::regclass and refobjid = 'int4'::regtype"
 rows_about_the_integer_type 
-----------------------------
                           0
(1 row)
```

```console runnable
$ $Q -c "select 'int4'::regtype::oid < 16384 as it_is_below_the_line"
 it_is_below_the_line 
----------------------
 t
(1 row)
```

The integer type is below the line the last lesson drew at sixteen thousand three hundred and eighty four, so it was built in, so it is protected, and no row is needed to say so. This also means `pg_depend` has nothing to say about the overwhelming majority of the objects in your database: it records the dependencies of what you created, and the server's own objects are kept safe by arithmetic.

What the protection looks like from the client is a refusal that does not mention dependencies at all.

```console runnable
$ $Q -c "drop type int4" 2>&1
ERROR:  cannot drop type integer because it is required by the database system
```

```console runnable
$ $Q -c "drop function now()" 2>&1
ERROR:  cannot drop function now() because it is required by the database system
```

Compare that with every other refusal in this lesson, each of which names the object that is in the way. Here there is nothing in the way. The oid is small, so the answer is no.

## One statement, and everything the server made with it

Two tables, an index and a view.

```console runnable
$ $Q -c "create table dp_c (id int primary key, label text)"
CREATE TABLE
```

```console runnable
$ $Q -c "create table dp_t (id serial primary key, cid int references dp_c (id), note text, made_on date default current_date)"
CREATE TABLE
```

```console runnable
$ $Q -c "create index dp_t_note on dp_t (note)"
CREATE INDEX
```

```console runnable
$ $Q -c "create view dp_v as select id, note from dp_t"
CREATE VIEW
```

Now every row that mentions the second table, in either direction.

```console runnable
$ $Q -c "select regexp_replace(pg_describe_object(classid, objid, objsubid), '[0-9]{4,}', 'NNNNN', 'g') as the_object, deptype, pg_describe_object(refclassid, refobjid, refobjsubid) as it_depends_on from pg_depend where (refclassid = 'pg_class'::regclass and refobjid = 'dp_t'::regclass) or (classid = 'pg_class'::regclass and objid = 'dp_t'::regclass) order by deptype, 1, 3"
                   the_object                   | deptype |        it_depends_on         
------------------------------------------------+---------+------------------------------
 constraint dp_t_cid_fkey on table dp_t         | a       | column cid of table dp_t
 constraint dp_t_id_not_null on table dp_t      | a       | column id of table dp_t
 constraint dp_t_pkey on table dp_t             | a       | column id of table dp_t
 default value for column id of table dp_t      | a       | column id of table dp_t
 default value for column made_on of table dp_t | a       | column made_on of table dp_t
 index dp_t_note                                | a       | column note of table dp_t
 sequence dp_t_id_seq                           | a       | column id of table dp_t
 toast table pg_toast.pg_toast_NNNNN            | i       | table dp_t
 type dp_t                                      | i       | table dp_t
 rule _RETURN on view dp_v                      | n       | column id of table dp_t
 rule _RETURN on view dp_v                      | n       | column note of table dp_t
 table dp_t                                     | n       | schema public
(12 rows)
```

Twelve rows for one `create table` plus one index and one view, and reading them is the whole lesson in one block. The toast table's name holds the oid of the table it belongs to, so it is masked here and in one later reading; everything else is as the server wrote it.

The seven rows with `a` are the objects the statement created along with the table: the sequence behind the serial column, the primary key constraint, the not-null constraint, the foreign key constraint, the two column defaults and the index. Each of them depends on a *column*, not on the table, which is why `it_depends_on` says column rather than table for all seven.

The two rows with `i` are the toast table and the row type, and they depend on the table itself.

The three rows with `n` are the table's dependency on the schema it is in, and the view's rule depending on two columns of the table. A view is a rule, as the lesson on [[views]] showed, and it is the rule that carries the dependency.

The letters divide our twelve rows three ways.

```console runnable
$ $Q -c "select deptype, count(*) from pg_depend where refclassid = 'pg_class'::regclass and refobjid = 'dp_t'::regclass group by deptype order by deptype"
 deptype | count 
---------+-------
 a       |     7
 i       |     2
 n       |     2
(3 rows)
```

And the objects divide by the catalogue each lives in.

```console runnable
$ $Q -c "select classid::regclass as the_catalogue_it_is_in, count(*) from pg_depend where refclassid = 'pg_class'::regclass and refobjid = 'dp_t'::regclass group by 1 order by 1"
 the_catalogue_it_is_in | count 
------------------------+-------
 pg_type                |     1
 pg_class               |     3
 pg_attrdef             |     2
 pg_constraint          |     3
 pg_rewrite             |     2
(5 rows)
```

Five catalogues for one table: relations, column defaults, constraints, types and rewrite rules. A query that wants to know what depends on a table has to be ready for the answer to be a row in any catalogue in the server, which is exactly why the next two functions exist.

## Reading a row back as an object

An address is a pair of oids, and nobody wants to read that. The server has three functions that turn one back into something you can read.

```console runnable
$ $Q -c "select * from pg_identify_object('pg_class'::regclass, 'dp_t'::regclass, 0)"
 type  | schema | name |  identity   
-------+--------+------+-------------
 table | public | dp_t | public.dp_t
(1 row)
```

`pg_describe_object` is the one used everywhere above: three arguments, one line of text. `pg_identify_object` is the structured form, and the useful part is that the sub-id is not ignored.

```console runnable
$ $Q -c "select * from pg_identify_object('pg_class'::regclass, 'dp_t'::regclass, 3)"
     type     | schema | name |     identity     
--------------+--------+------+------------------
 table column | public | dp_t | public.dp_t.note
(1 row)
```

The same two oids with a three in the third argument is a different object: the third column of that table. That is the pair the last lesson called the identity of a column, and this is the function that prints it.

```console runnable
$ $Q -c "select * from pg_identify_object_as_address('pg_class'::regclass, 'dp_v'::regclass, 0)"
 type | object_names  | object_args 
------+---------------+-------------
 view | {public,dp_v} | {}
(1 row)
```

`pg_identify_object_as_address` is the machine-readable one: a type name and an array of names, which is the form the other direction's function takes, and the form a dump uses to refer to an object without an oid.

The sub-id is how a dependency on one column is told from a dependency on the table.

```console runnable
$ $Q -c "select refobjsubid as the_column_number, (select attname from pg_attribute where attrelid = refobjid and attnum = refobjsubid) as its_name, pg_describe_object(classid, objid, objsubid) as the_object from pg_depend where refclassid = 'pg_class'::regclass and refobjid = 'dp_t'::regclass and classid = 'pg_rewrite'::regclass order by 1"
 the_column_number | its_name |        the_object         
-------------------+----------+---------------------------
                 1 | id       | rule _RETURN on view dp_v
                 3 | note     | rule _RETURN on view dp_v
(2 rows)
```

```console runnable
$ $Q -c "select count(*) as rows_that_name_a_column from pg_depend where refclassid = 'pg_class'::regclass and refobjid = 'dp_t'::regclass and refobjsubid > 0"
 rows_that_name_a_column 
-------------------------
                       9
(1 row)
```

Nine of our twelve rows name a column of this table rather than the table: the seven the statement created, which hang off the column each belongs to, and the two the view's rule needs. The view reads two columns, so the rule has two rows, and dropping either of those columns is what the server checks against. The other three rows are the two internal ones and the table's own dependency on its schema, which name the table itself.

## Auto: it goes when the thing it hangs off goes

Seven of our rows say `a`, and all seven are objects the server created for us.

```console runnable
$ $Q -c "select pg_describe_object(classid, objid, objsubid) as the_object, deptype from pg_depend where refclassid = 'pg_class'::regclass and refobjid = 'dp_t'::regclass and deptype = 'a' order by 1"
                   the_object                   | deptype 
------------------------------------------------+---------
 constraint dp_t_cid_fkey on table dp_t         | a
 constraint dp_t_id_not_null on table dp_t      | a
 constraint dp_t_pkey on table dp_t             | a
 default value for column id of table dp_t      | a
 default value for column made_on of table dp_t | a
 index dp_t_note                                | a
 sequence dp_t_id_seq                           | a
(7 rows)
```

An automatic dependency means two things at once, and both matter.

The first is that the object can be dropped on its own.

```console runnable
$ $Q -c "drop index dp_t_note" 2>&1
DROP INDEX
```

```console runnable
$ $Q -c "select count(*) as rows_left_about_that_index from pg_depend where classid = 'pg_class'::regclass and objid in (select oid from pg_class where relname = 'dp_t_note')"
 rows_left_about_that_index 
----------------------------
                          0
(1 row)
```

The index went, and so did its row, and the table is untouched. The same is true of the sequence, the defaults and the constraints: each of them is a thing you asked for and a thing you may take back.

```console runnable
$ $Q -c "create index dp_t_note on dp_t (note)"
CREATE INDEX
```

The second is that the drop does not work in the other direction for whatever depends on *it*. The sequence behind a serial column has an automatic dependency on the column, and the column's default has a normal dependency on the sequence, so the sequence cannot go while the default still refers to it.

```console runnable
$ $Q -c "drop sequence dp_t_id_seq" 2>&1
ERROR:  cannot drop sequence dp_t_id_seq because other objects depend on it
DETAIL:  default value for column id of table dp_t depends on sequence dp_t_id_seq
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
```

That pair of rows is the whole of what `serial` is, as the module on [[creating-tables]] set out: a sequence, a column and a default. The sequence belongs to the column, and the default needs the sequence, and those two facts are two rows pointing in opposite directions.

What automatic really buys is the other direction: drop what it hangs off, and it goes quietly. A column with an index on it:

```console runnable
$ $Q -c "alter table dp_t add column tag text"
ALTER TABLE
```

```console runnable
$ $Q -c "create index dp_t_tag on dp_t (tag)"
CREATE INDEX
```

```console runnable
$ $Q -c "alter table dp_t drop column tag" 2>&1
ALTER TABLE
```

```console runnable
$ $Q -c "select count(*) as the_index_went_with_it from pg_class where relname = 'dp_t_tag'"
 the_index_went_with_it 
------------------------
                      0
(1 row)
```

No notice, no refusal, no `CASCADE` needed. The index was automatic on the column, so the column taking it was not something the server felt the need to mention. This is the same rule the lesson on [[changing-a-live-schema]] relied on, and `pg_depend` is where the decision is made.

## Internal: it is part of the thing

Two of our rows say `i`.

```console runnable
$ $Q -c "select regexp_replace(pg_describe_object(classid, objid, objsubid), '[0-9]{4,}', 'NNNNN', 'g') as the_object, deptype, pg_describe_object(refclassid, refobjid, refobjsubid) as it_depends_on from pg_depend where refclassid = 'pg_class'::regclass and refobjid = 'dp_t'::regclass and deptype = 'i' order by 1"
             the_object              | deptype | it_depends_on 
-------------------------------------+---------+---------------
 toast table pg_toast.pg_toast_NNNNN | i       | table dp_t
 type dp_t                           | i       | table dp_t
(2 rows)
```

An internal dependency means the object is not a thing you asked for at all: it is a piece of the implementation of something you asked for. The toast table is where long values go, as the lesson on [[physical-storage]] covers; the row type is the composite type every table has.

The server will not let you drop one by itself, and the refusal is phrased differently from the normal one.

```console runnable
$ $Q -c "drop type dp_t" 2>&1
ERROR:  cannot drop type dp_t because table dp_t requires it
HINT:  You can drop table dp_t instead.
```

There is no `DETAIL` and no hint about `CASCADE`, because cascading is not on offer. There is one hint, and it tells you to drop the thing this object is part of. An internal dependency is the server saying: this is not yours to remove, but the thing it belongs to is.

An identity column shows the same letter in a place where the serial column showed `a`.

```console runnable
$ $Q -c "create table dp_i (id int generated always as identity, note text)"
CREATE TABLE
```

```console runnable
$ $Q -c "select pg_describe_object(classid, objid, objsubid) as the_object, deptype, pg_describe_object(refclassid, refobjid, refobjsubid) as it_depends_on from pg_depend where classid = 'pg_class'::regclass and objid in (select oid from pg_class where relname = 'dp_i_id_seq') order by deptype"
      the_object      | deptype |      it_depends_on      
----------------------+---------+-------------------------
 sequence dp_i_id_seq | i       | column id of table dp_i
 sequence dp_i_id_seq | n       | schema public
(2 rows)
```

```console runnable
$ $Q -c "drop sequence dp_i_id_seq" 2>&1
ERROR:  cannot drop sequence dp_i_id_seq because column id of table dp_i requires it
HINT:  You can drop column id of table dp_i instead.
```

Compare that refusal with the one the serial sequence gave. The serial sequence was refused because something else referred to it, and `CASCADE` was offered. The identity sequence is refused because it is part of the column, and the hint is to drop the column. Two kinds of sequence that behave identically when you insert into them, told apart by one letter in `pg_depend`. An identity column cannot be left pointing at a sequence somebody dropped, because the sequence is not a thing anybody can drop.

```console runnable
$ $Q -c "drop table dp_i"
DROP TABLE
```

## Normal: it stops the drop

Two of our rows say `n`, and one more appears once the other table is in view.

```console runnable
$ $Q -c "select pg_describe_object(classid, objid, objsubid) as the_object, deptype, pg_describe_object(refclassid, refobjid, refobjsubid) as it_depends_on from pg_depend where deptype = 'n' and ((refclassid = 'pg_class'::regclass and refobjid in ('dp_t'::regclass, 'dp_c'::regclass)) or (classid = 'pg_class'::regclass and objid = 'dp_t'::regclass)) order by 1, 3"
               the_object               | deptype |       it_depends_on       
----------------------------------------+---------+---------------------------
 constraint dp_t_cid_fkey on table dp_t | n       | column id of table dp_c
 rule _RETURN on view dp_v              | n       | column id of table dp_t
 rule _RETURN on view dp_v              | n       | column note of table dp_t
 table dp_t                             | n       | schema public
(4 rows)
```

A normal dependency is a reference between two things you created yourself, and the server's rule for it is to refuse.

```console runnable
$ $Q -c "drop table dp_t" 2>&1
ERROR:  cannot drop table dp_t because other objects depend on it
DETAIL:  view dp_v depends on table dp_t
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
```

```console runnable
$ $Q -c "drop table dp_c" 2>&1
ERROR:  cannot drop table dp_c because other objects depend on it
DETAIL:  constraint dp_t_cid_fkey on table dp_t depends on table dp_c
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
```

Three lines each, and all three are worth reading. The first says what cannot be dropped. The `DETAIL` says what is in the way, by name, which is the output of `pg_describe_object` on the other half of the row. The `HINT` says what to type if you meant it.

Notice the second refusal is the foreign key seen from the other side: the constraint on the child table has a normal dependency on the parent's column, so dropping the parent is refused and the constraint is named. The lesson on [[constraints]] described the behaviour; this is the row behind it.

## What a cascade takes, and what a query of your own misses

Two more views on top of the first, so there is a chain.

```console runnable
$ $Q -c "create view dp_v1 as select id from dp_v"
CREATE VIEW
```

```console runnable
$ $Q -c "create view dp_v2 as select id from dp_v1"
CREATE VIEW
```

The obvious thing to do now is to walk the catalogue yourself.

```console runnable
$ $Q -c "with recursive d as (select classid, objid, objsubid, deptype, 1 as depth from pg_depend where refclassid = 'pg_class'::regclass and refobjid = 'dp_t'::regclass union all select p.classid, p.objid, p.objsubid, p.deptype, d.depth + 1 from pg_depend p join d on p.refclassid = d.classid and p.refobjid = d.objid) select depth, deptype, regexp_replace(pg_describe_object(classid, objid, objsubid), '[0-9]{4,}', 'NNNNN', 'g') as the_object from d order by depth, 2, 3"
 depth | deptype |                     the_object                     
-------+---------+----------------------------------------------------
     1 | a       | constraint dp_t_cid_fkey on table dp_t
     1 | a       | constraint dp_t_id_not_null on table dp_t
     1 | a       | constraint dp_t_pkey on table dp_t
     1 | a       | default value for column id of table dp_t
     1 | a       | default value for column made_on of table dp_t
     1 | a       | index dp_t_note
     1 | a       | sequence dp_t_id_seq
     1 | i       | toast table pg_toast.pg_toast_NNNNN
     1 | i       | type dp_t
     1 | n       | rule _RETURN on view dp_v
     1 | n       | rule _RETURN on view dp_v
     2 | a       | index pg_toast.pg_toast_NNNNN_index
     2 | a       | index pg_toast.pg_toast_NNNNN_index
     2 | i       | index dp_t_pkey
     2 | i       | trigger RI_ConstraintTrigger_a_NNNNN on table dp_c
     2 | i       | trigger RI_ConstraintTrigger_a_NNNNN on table dp_c
     2 | i       | trigger RI_ConstraintTrigger_c_NNNNN on table dp_t
     2 | i       | trigger RI_ConstraintTrigger_c_NNNNN on table dp_t
     2 | i       | type dp_t[]
     2 | n       | default value for column id of table dp_t
(20 rows)
```

Twenty rows, two levels, and it is wrong. It finds the toast table's index at level two, and the four triggers the foreign key is implemented by, and the array type of the row type, all correct. What it does not find is `dp_v1` and `dp_v2`, which are the two objects a drop would actually take.

The reason is in the direction of the rows. A view's rule depends on the table: that is the row the walk follows. But the view's rule also has an internal dependency on the view, with the rule as the dependent object again:

```console runnable
$ $Q -c "select pg_describe_object(refclassid, refobjid, refobjsubid) as the_view_the_rule_is_on, deptype from pg_depend where classid = 'pg_rewrite'::regclass and deptype = 'i' and refobjid in ('dp_v'::regclass, 'dp_v1'::regclass, 'dp_v2'::regclass) order by 1"
 the_view_the_rule_is_on | deptype 
-------------------------+---------
 view dp_v               | i
 view dp_v1              | i
 view dp_v2              | i
(3 rows)
```

So from the rule, there is no row pointing at the view. The server gets there by following that internal row *backwards*: an object that is reached by the walk and is internally part of something else means the something else is what gets dropped. Then the walk restarts from the view, finds the rule of the next view, and so on up the chain.

```console runnable
$ $Q -c "drop table dp_t cascade" 2>&1
NOTICE:  drop cascades to 3 other objects
DETAIL:  drop cascades to view dp_v
drop cascades to view dp_v1
drop cascades to view dp_v2
DROP TABLE
```

Three objects, in the right order, and none of them appeared in the recursive query. This is the practical point of the whole lesson: the catalogue tells you what the dependencies are, and `DROP` is the only thing that reads them the way `DROP` does. If you want to know what a cascade will take, run it in a transaction and read the notice, then roll back.

```console runnable
$ $Q -c "select count(*) as views_left from pg_class where relname like 'dp_v%'"
 views_left 
------------
          0
(1 row)
```

```console runnable
$ $Q -c "drop table dp_c" 2>&1
DROP TABLE
```

```console runnable
$ $Q -c "select count(*) as rows_left_about_our_table from pg_depend where refclassid = 'pg_class'::regclass and refobjid in (select oid from pg_class where relname like 'dp_%')"
 rows_left_about_our_table 
---------------------------
                         0
(1 row)
```

Every row about those tables went with them. A dropped object leaves nothing behind in `pg_depend`, which is also why the catalogue stays small: it holds the dependencies of what exists, not a history of what did.

## A type and a function

A dependency is not only a table thing. A composite type and a function that takes it:

```console runnable
$ $Q -c "create type dp_rec as (a int, b text)"
CREATE TYPE
```

```console runnable
$ $Q -c "create function dp_fn(x dp_rec) returns text language sql immutable as 'select x.b'"
CREATE FUNCTION
```

```console runnable
$ $Q -c "select pg_describe_object(classid, objid, objsubid) as the_object, deptype, pg_describe_object(refclassid, refobjid, refobjsubid) as it_depends_on from pg_depend where classid = 'pg_proc'::regclass and objid in (select oid from pg_proc where proname = 'dp_fn') order by 3"
       the_object       | deptype | it_depends_on 
------------------------+---------+---------------
 function dp_fn(dp_rec) | n       | schema public
 function dp_fn(dp_rec) | n       | type dp_rec
(2 rows)
```

Two rows, both normal: the function depends on the schema it is in and on the type of its argument. Those, with the return type, are a function's whole dependency set when its body is a string literal, because a string literal is text as far as the catalogue is concerned. The names inside it are resolved every time the function runs, which is the freedom the module on [[extending-sql]] builds on, and the next reading is what it costs.

So the type cannot be dropped while the function exists.

```console runnable
$ $Q -c "drop type dp_rec" 2>&1
ERROR:  cannot drop type dp_rec because other objects depend on it
DETAIL:  function dp_fn(dp_rec) depends on type dp_rec
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
```

```console runnable
$ $Q -c "drop type dp_rec cascade" 2>&1
NOTICE:  drop cascades to function dp_fn(dp_rec)
DROP TYPE
```

The notice is the same mechanism as the view chain, with one object in it. A cascade reports what it took, always, which is the one piece of feedback that makes the command safe to use on purpose and dangerous to use by habit.

### A body that is recorded, and one that is not

The function above depended on its argument type. What it did not depend on was anything named inside it, and that is worth one more pair of functions: the same query written two ways.

```console runnable
$ $Q -c "create table dp_body (id int)"
CREATE TABLE
```

```console runnable
$ $Q -c "create function dp_sql1() returns bigint language sql as 'select count(*) from dp_body'"
CREATE FUNCTION
```

```console runnable
$ $Q -c "create function dp_sql2() returns bigint language sql begin atomic select count(*) from dp_body; end"
CREATE FUNCTION
```

```console runnable
$ $Q -c "select p.proname, count(d.refobjid) as rows_naming_the_table from pg_proc p left join pg_depend d on d.classid = 'pg_proc'::regclass and d.objid = p.oid and d.refclassid = 'pg_class'::regclass and d.refobjid = 'dp_body'::regclass where p.proname in ('dp_sql1', 'dp_sql2') group by 1 order by 1"
 proname | rows_naming_the_table 
---------+-----------------------
 dp_sql1 |                     0
 dp_sql2 |                     1
(2 rows)
```

The first function's body is a string literal, and nothing in the catalogue records that the string mentions a table. The second is written with the SQL-standard body, which the server parses at creation time, and it gets a row.

```console runnable
$ $Q -c "drop table dp_body" 2>&1
ERROR:  cannot drop table dp_body because other objects depend on it
DETAIL:  function dp_sql2() depends on table dp_body
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
```

```console runnable
$ $Q -c "drop table dp_body cascade" 2>&1
NOTICE:  drop cascades to function dp_sql2()
DROP TABLE
```

```console runnable
$ $Q -c "select count(*) as functions_left from pg_proc where proname like 'dp_sql%' and pronamespace = 'public'::regnamespace"
 functions_left 
----------------
              1
(1 row)
```

```console runnable
$ $Q -c "drop function dp_sql1()" 2>&1
DROP FUNCTION
```

The drop was refused because of the second function and went through with a cascade that took it. The first function was left behind, still referring to a table that no longer exists, and it will raise at its next call. That is the difference between a body the server understands and a body it stores: the module on [[functions-and-procedures]] showed the two syntaxes, and this is the consequence of choosing one.

## A domain, a collation, and one that is not recorded

A domain, a collation, a table that uses both, and an index with an operator class on it.

```console runnable
$ $Q -c "create domain dp_d as text check (value <> '')"
CREATE DOMAIN
```

```console runnable
$ $Q -c "create collation dp_co (locale = 'C')"
CREATE COLLATION
```

```console runnable
$ $Q -c "create table dp_f (a dp_d, b text collate dp_co)"
CREATE TABLE
```

```console runnable
$ $Q -c "create index dp_f_b on dp_f (b text_pattern_ops)"
CREATE INDEX
```

```console runnable
$ $Q -c "select pg_describe_object(classid, objid, objsubid) as the_object, deptype, pg_describe_object(refclassid, refobjid, refobjsubid) as it_depends_on from pg_depend where refclassid in ('pg_type'::regclass, 'pg_collation'::regclass) and refobjid in ((select oid from pg_type where typname = 'dp_d'), (select oid from pg_collation where collname = 'dp_co')) order by 1, 3"
       the_object       | deptype |  it_depends_on  
------------------------+---------+-----------------
 column a of table dp_f | n       | type dp_d
 column b of table dp_f | n       | collation dp_co
 constraint dp_d_check  | a       | type dp_d
 index dp_f_b           | n       | collation dp_co
 type dp_d[]            | i       | type dp_d
(5 rows)
```

Five rows and four different shapes. The column depends on the domain, which is a type. The other column depends on the collation. The domain's own check constraint is automatic on the domain, which is how `alter domain drop constraint` works and why dropping the domain takes the constraint quietly. The array type of the domain is internal to it, exactly like a table's row type.

The fourth is the index depending on the collation rather than on the column: an index on a text column stores its entries in collation order, as the module on [[localization]] showed, so changing the collation of the column would make the index wrong, and the index records that it needs that collation.

What is *not* there is the operator class.

```console runnable
$ $Q -c "select count(*) as rows_about_the_operator_class from pg_depend where refclassid = 'pg_opclass'::regclass and classid = 'pg_class'::regclass and objid in (select oid from pg_class where relname = 'dp_f_b')"
 rows_about_the_operator_class 
-------------------------------
                             0
(1 row)
```

The index was built with `text_pattern_ops`, which is a built-in operator class, which is below the oid line, which means no row. Had we written our own operator class, as the module on [[the-other-index-types]] does, the index would have a row depending on it and the class could not be dropped out from under it.

Both of our own objects are now in the way of their own drops.

```console runnable
$ $Q -c "drop domain dp_d" 2>&1
ERROR:  cannot drop type dp_d because other objects depend on it
DETAIL:  column a of table dp_f depends on type dp_d
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
```

```console runnable
$ $Q -c "drop collation dp_co" 2>&1
ERROR:  cannot drop collation dp_co because other objects depend on it
DETAIL:  column b of table dp_f depends on collation dp_co
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
```

```console runnable
$ $Q -c "drop table dp_f" 2>&1
DROP TABLE
```

```console runnable
$ $Q -c "drop domain dp_d" 2>&1
DROP DOMAIN
```

```console runnable
$ $Q -c "drop collation dp_co" 2>&1
DROP COLLATION
```

Drop the table, and the two drops that were refused succeed with nothing else said. No cascade was needed anywhere: the normal dependencies were on the table's columns, and the table went first.

## An extension and its members

An extension is the one place where `pg_depend` is not a side effect but the point.

```console runnable
$ $Q -c "create extension citext"
CREATE EXTENSION
```

```console runnable
$ $Q -c "select count(*) as member_rows from pg_depend where deptype = 'e' and refclassid = 'pg_extension'::regclass and refobjid in (select oid from pg_extension where extname = 'citext')"
 member_rows 
-------------
          89
(1 row)
```

Eighty-nine rows for one `create extension`, and the letter on all of them is `e`.

```console runnable
$ $Q -c "select classid::regclass as the_catalogue, count(*) from pg_depend where deptype = 'e' and refclassid = 'pg_extension'::regclass and refobjid in (select oid from pg_extension where extname = 'citext') group by 1 order by 1"
 the_catalogue | count 
---------------+-------
 pg_type       |     2
 pg_proc       |    47
 pg_cast       |     8
 pg_opclass    |     3
 pg_operator   |    26
 pg_opfamily   |     3
(6 rows)
```

Two types, forty-seven functions, twenty-six operators, eight casts, three operator classes and three operator families: that is what the module on [[extensions]] calls a packaged set of objects, and the package is nothing more than eighty-nine rows saying so. There is no directory, no container and no namespace. The objects are ordinary objects in whatever schema they were created in, and what makes them members is a row.

```console runnable
$ $Q -c "select pg_describe_object(classid, objid, objsubid) as the_object, deptype from pg_depend where deptype = 'e' and classid = 'pg_type'::regclass and refobjid in (select oid from pg_extension where extname = 'citext') order by 1"
  the_object   | deptype 
---------------+---------
 type citext   | e
 type citext[] | e
(2 rows)
```

An `e` row means the member goes when the extension goes and may not be dropped on its own, which is the same deal as internal, phrased for extensions.

```console runnable
$ $Q -c "drop type citext" 2>&1
ERROR:  cannot drop type citext because extension citext requires it
HINT:  You can drop extension citext instead.
```

The hint is the useful part: the thing to drop is the extension. And the membership is a row, so it can be rewritten.

```console runnable
$ $Q -c "alter extension citext drop type citext" 2>&1
ALTER EXTENSION
```

```console runnable
$ $Q -c "select count(*) as member_rows_now from pg_depend where deptype = 'e' and refclassid = 'pg_extension'::regclass and refobjid in (select oid from pg_extension where extname = 'citext')"
 member_rows_now 
-----------------
              87
(1 row)
```

```console runnable
$ $Q -c "alter extension citext add type citext" 2>&1
ALTER EXTENSION
```

Two rows fewer while the type was out of the extension, which is the mechanism behind an upgrade script moving an object from one extension to another, and behind `create extension` on objects that already exist. The object never moved, was never rewritten and never changed its oid.

Dropping the extension takes all of them.

```console runnable
$ $Q -c "drop extension citext" 2>&1
DROP EXTENSION
```

```console runnable
$ $Q -c "select count(*) as extensions_named_citext from pg_extension where extname = 'citext'"
 extensions_named_citext 
-------------------------
                       0
(1 row)
```

```console runnable
$ $Q -c "select count(*) as the_type_is_gone from pg_type where typname = 'citext'"
 the_type_is_gone 
------------------
                0
(1 row)
```

No notice listing eighty-nine objects, because members are not cascaded to, they are part of what is being dropped. Compare that with the view chain, where three objects were reported: those were normal dependencies on something that was going away, and this is a package being removed whole.

## The shared one: roles

A table, a role, a grant and a schema owned by the role.

```console runnable
$ $Q -c "create table dp_t (id int primary key, note text)"
CREATE TABLE
```

```console runnable
$ $Q -c "create role dp_r"
CREATE ROLE
```

```console runnable
$ $Q -c "grant select on dp_t to dp_r"
GRANT
```

```console runnable
$ $Q -c "create schema dp_s authorization dp_r"
CREATE SCHEMA
```

```console runnable
$ $Q -c "select pg_describe_object(classid, objid, objsubid) as the_object, deptype, (select rolname from pg_roles where oid = refobjid) as the_role from pg_shdepend where refclassid = 'pg_authid'::regclass and refobjid in (select oid from pg_roles where rolname = 'dp_r') order by 1"
 the_object  | deptype | the_role 
-------------+---------+----------
 schema dp_s | o       | dp_r
 table dp_t  | a       | dp_r
(2 rows)
```

Two rows in `pg_shdepend`, with two more letters that `pg_depend` does not use. `o` means the role owns the object. `a` means the role appears in the object's access control list, which is to say somebody granted it something, as the module on [[roles-and-security]] covers.

```console runnable
$ $Q -c "select dbid = (select oid from pg_database where datname = 'learner') as in_this_database, classid::regclass as the_catalogue, deptype from pg_shdepend where refclassid = 'pg_authid'::regclass and refobjid in (select oid from pg_roles where rolname = 'dp_r') order by 2"
 in_this_database | the_catalogue | deptype 
------------------+---------------+---------
 t                | pg_class      | a
 t                | pg_namespace  | o
(2 rows)
```

Both rows say which database the object is in, and the catalogue it lives in, and nothing about which privilege was granted. That is the division of labour: `pg_shdepend` records only that the role is referred to, and the privilege itself is in the `relacl` array on the table's own row, which the last lesson read.

Two rows is two reasons the role cannot be dropped.

```console runnable
$ $Q -c "drop role dp_r" 2>&1
ERROR:  role "dp_r" cannot be dropped because some objects depend on it
DETAIL:  privileges for table dp_t
owner of schema dp_s
```

Both are listed, and neither is phrased as a dependency on an object you have heard of, because a role is not dropped with `CASCADE`. There are two statements for clearing up after one instead, and they do different things.

```console runnable
$ $Q -c "revoke select on dp_t from dp_r"
REVOKE
```

```console runnable
$ $Q -c "select count(*) as rows_left from pg_shdepend where refclassid = 'pg_authid'::regclass and refobjid in (select oid from pg_roles where rolname = 'dp_r')"
 rows_left 
-----------
         1
(1 row)
```

A revoke removes the `a` row, because the row existed only to record that the role was in an access list. One row left, which is the schema it owns.

```console runnable
$ $Q -c "reassign owned by dp_r to learner" 2>&1
REASSIGN OWNED
```

```console runnable
$ $Q -c "select count(*) as rows_left_now from pg_shdepend where refclassid = 'pg_authid'::regclass and refobjid in (select oid from pg_roles where rolname = 'dp_r')"
 rows_left_now 
---------------
             0
(1 row)
```

```console runnable
$ $Q -c "select nspname, (select rolname from pg_roles where oid = nspowner) as the_owner from pg_namespace where nspname = 'dp_s'"
 nspname | the_owner 
---------+-----------
 dp_s    | learner
(1 row)
```

`reassign owned by` changes the owner of everything the role owns in this database, which is the one you want when a person leaves and their tables must stay. `drop owned by` is the other one, and it drops them. Either way the rows go, and the role can be dropped.

## A role with something in another database

Both of those statements said "in this database", and this is why.

```console runnable
$ createdb dp_db && echo "the second database is there"
the second database is there
```

```console runnable
$ psql -w -X -d dp_db -c "create table dp_other (id int)" -c "alter table dp_other owner to dp_r" 2>&1
CREATE TABLE
ALTER TABLE
```

```console runnable
$ $Q -c "drop role dp_r" 2>&1
ERROR:  role "dp_r" cannot be dropped because some objects depend on it
DETAIL:  1 object in database dp_db
```

The refusal has changed shape. The server cannot name the object, because the object is in another database and this backend is connected to ours: its `pg_class` row is in files this session is not reading. What it can do is count the rows in the shared catalogue and tell you which database to go and look in.

```console runnable
$ $Q -c "select dbid = (select oid from pg_database where datname = 'dp_db') as in_the_other_database, classid::regclass as the_catalogue, deptype from pg_shdepend where refclassid = 'pg_authid'::regclass and refobjid in (select oid from pg_roles where rolname = 'dp_r')"
 in_the_other_database | the_catalogue | deptype 
-----------------------+---------------+---------
 t                     | pg_class      | o
(1 row)
```

One row, in the other database, which is what the extra column at the front of `pg_shdepend` is for and the reason that catalogue is shared at all.

```console runnable
$ $Q -c "drop owned by dp_r" 2>&1
DROP OWNED
```

```console runnable
$ $Q -c "select count(*) as rows_left_after_drop_owned_in_this_database from pg_shdepend where refclassid = 'pg_authid'::regclass and refobjid in (select oid from pg_roles where rolname = 'dp_r')"
 rows_left_after_drop_owned_in_this_database 
---------------------------------------------
                                           1
(1 row)
```

`drop owned by` cleared this database and left the other one, as its name and the error message both say. The only way to finish is to connect to the other database and run it again.

```console runnable
$ psql -w -X -d dp_db -c "drop owned by dp_r" 2>&1
DROP OWNED
```

```console runnable
$ $Q -c "drop role dp_r" 2>&1
DROP ROLE
```

```console runnable
$ dropdb dp_db && echo "and gone again"
and gone again
```

```console runnable
$ $Q -c "drop schema dp_s" 2>&1
DROP SCHEMA
```

```console runnable
$ $Q -c "drop table dp_t"
DROP TABLE
```

That is the whole of why dropping a role in a cluster with many databases is a chore: the dependencies are recorded cluster-wide and can only be cleared one database at a time.

## MySQL: a view that is not checked

That engine has no dependency catalogue. What it has is the standard's view of a foreign key and, for views, a table recording what each one reads.

```console runnable
$ mysql learner -e "create table dp_c (id int primary key, label varchar(20))" && echo "the parent is there"
the parent is there
```

```console runnable
$ mysql learner -e "create table dp_t (id int primary key, cid int, note text, constraint dp_t_cid_fk foreign key (cid) references dp_c (id))" && echo "and the child with its foreign key"
and the child with its foreign key
```

```console runnable
$ mysql learner -e "select constraint_name, table_name, referenced_table_name, update_rule, delete_rule from information_schema.referential_constraints where constraint_schema = 'learner'"
CONSTRAINT_NAME	TABLE_NAME	REFERENCED_TABLE_NAME	UPDATE_RULE	DELETE_RULE
dp_t_cid_fk	dp_t	dp_c	NO ACTION	NO ACTION
```

```console runnable
$ mysql learner -e "select constraint_name, table_name, column_name, referenced_table_name, referenced_column_name from information_schema.key_column_usage where table_schema = 'learner' and referenced_table_name is not null"
CONSTRAINT_NAME	TABLE_NAME	COLUMN_NAME	REFERENCED_TABLE_NAME	REFERENCED_COLUMN_NAME
dp_t_cid_fk	dp_t	cid	dp_c	id
```

Two views of one constraint: one row per constraint with the rules on it, and one row per column pair. Those are the standard's tables, so they appear in every engine that implements the standard, and they are metadata about foreign keys specifically rather than dependencies in general.

The constraint is enforced on a drop.

```console runnable
$ mysql learner -e "drop table dp_c" 2>&1
ERROR 3730 (HY000) at line 1: Cannot drop table 'dp_c' referenced by a foreign key constraint 'dp_t_cid_fk' on table 'dp_t'.
```

A refusal, with the constraint and both tables named, which is the same answer Postgres gave. Foreign keys are where the two engines agree.

Views are where they do not.

```console runnable
$ mysql learner -e "create view dp_v as select id, note from dp_t" && echo "the view is there"
the view is there
```

```console runnable
$ mysql learner -e "select view_name, table_name as it_reads from information_schema.view_table_usage where view_schema = 'learner'"
VIEW_NAME	it_reads
dp_v	dp_t
```

The usage table is the standard's answer to the question this lesson is about, and it is populated. Now drop the table out from under it.

```console runnable
$ mysql learner -e "drop table dp_t" 2>&1 ; echo "the table is gone"
the table is gone
```

```console runnable
$ mysql learner -e "select count(*) as the_view_is_still_there from information_schema.views where table_schema = 'learner' and table_name = 'dp_v'"
the_view_is_still_there
1
```

```console runnable
$ mysql learner -e "select count(*) as and_so_is_the_usage_row from information_schema.view_table_usage where view_schema = 'learner'"
and_so_is_the_usage_row
1
```

The drop went through with nothing said, the view is still in the catalogue, and the row saying it reads a table that no longer exists is still there too. Nothing in that engine checked. The bill arrives when somebody selects from the view.

```console runnable
$ mysql learner -e "select * from dp_v" 2>&1
ERROR 1356 (HY000) at line 1: View 'learner.dp_v' references invalid table(s) or column(s) or function(s) or definer/invoker of view lack rights to use them
```

```console runnable
$ mysql learner -e "check table dp_v" 2>&1
Table	Op	Msg_type	Msg_text
learner.dp_v	check	Error	View 'learner.dp_v' references invalid table(s) or column(s) or function(s) or definer/invoker of view lack rights to use them
learner.dp_v	check	error	Corrupt
```

`check table` on a view reports it as corrupt, which is the only tool the engine offers for finding this, and it has to be asked about a view by name. The trade is the one the module on [[other-engines]] keeps returning to: no dependency tracking means no refusals and no cascades, and the cost is a schema that can be left referring to things that are not there.

```console runnable
$ mysql learner -e "drop view dp_v" && echo "the view is gone"
the view is gone
```

```console runnable
$ mysql learner -e "drop table dp_c" 2>&1 ; echo "and the parent with it"
and the parent with it
```

## SQLite: nothing is recorded at all

```console runnable
$ sqlite3 dep.db "create table dp_c (id integer primary key, label text)" && echo "the parent is there"
the parent is there
```

```console runnable
$ sqlite3 dep.db "create table dp_t (id integer primary key, cid int references dp_c (id), note text)" && echo "and the child with its reference"
and the child with its reference
```

```console runnable
$ sqlite3 dep.db "create view dp_v as select id, note from dp_t" && echo "the view is there"
the view is there
```

```console runnable
$ sqlite3 dep.db "select type, name, tbl_name from sqlite_schema order by type, name"
table|dp_c|dp_c
table|dp_t|dp_t
view|dp_v|dp_v
```

Three rows in the catalogue the last lesson read, and no fourth table of dependencies anywhere in the file. A reference between two tables is text inside the create statement, and the engine parses it when it opens the file.

Whether it enforces it is a per-connection setting.

```console runnable
$ sqlite3 dep.db "pragma foreign_keys"
0
```

```console runnable
$ sqlite3 -table dep.db "select * from pragma_foreign_key_list('dp_t')"
+----+-----+-------+------+----+-----------+-----------+-------+
| id | seq | table | from | to | on_update | on_delete | match |
+----+-----+-------+------+----+-----------+-----------+-------+
| 0  | 0   | dp_c  | cid  | id | NO ACTION | NO ACTION | NONE  |
+----+-----+-------+------+----+-----------+-----------+-------+
```

Off, as it has been since the feature was added, for compatibility with files written before it existed. The foreign key is in the schema and visible through a pragma, and the engine will not check it unless the program that opened the file asks.

```console runnable
$ sqlite3 dep.db "insert into dp_t (id, cid, note) values (1, 99, 'nothing points there')" && echo "one row in"
one row in
```

```console runnable
$ sqlite3 -table dep.db "pragma foreign_key_check"
+-------+-------+--------+------+
| table | rowid | parent | fkid |
+-------+-------+--------+------+
| dp_t  | 1     | dp_c   | 0    |
+-------+-------+--------+------+
```

A row pointing at an id that does not exist went in without complaint, and `pragma foreign_key_check` is the tool for finding such rows afterwards: one line per offending row with the table, the rowid and the parent it failed to find.

With the pragma off, the parent table can simply go.

```console runnable
$ sqlite3 dep.db "drop table dp_c" && echo "the parent is gone"
the parent is gone
```

```console runnable
$ sqlite3 dep.db "select count(*) as the_view_is_still_there from sqlite_schema where name = 'dp_v'"
1
```

```console runnable
$ sqlite3 dep.db "drop table dp_t" && echo "and the child"
and the child
```

```console runnable
$ sqlite3 dep.db "select type, name from sqlite_schema order by type, name"
view|dp_v
```

No refusal for the table, no refusal for the parent, and the view outlives both. The schema is now one row describing a view over nothing.

```console runnable
$ sqlite3 dep.db "select * from dp_v" 2>&1
Error: in prepare, no such table: main.dp_t
```

That is the error, and it arrives at the first query, exactly as in MySQL. The difference is that there is no `check table` here, and the integrity check has nothing to say about it.

```console runnable
$ sqlite3 dep.db "pragma integrity_check"
ok
```

The file is sound. Integrity means the pages and the indexes agree, not that the schema makes sense, which is a useful distinction to keep: a database can be perfectly intact and still describe objects that cannot be read.

```console runnable
$ sqlite3 dep.db "drop view dp_v" && echo "the view is gone"
the view is gone
```

## Clearing up

```console runnable
$ rm -f dep.db && echo "the file is gone"
the file is gone
```

```console runnable
$ $Q -c "select count(*) as relations_left from pg_class where relname like 'dp_%'"
 relations_left 
----------------
              0
(1 row)
```

```console runnable
$ $Q -c "select count(*) as roles_left from pg_roles where rolname like 'dp_%'"
 roles_left 
------------
          0
(1 row)
```

```console runnable
$ $Q -c "select count(*) as databases_left from pg_database where datname like 'dp_%'"
 databases_left 
----------------
              0
(1 row)
```

```console runnable
$ mysql learner -e "select count(*) as mysql_tables_left from information_schema.tables where table_schema = 'learner' and table_name like 'dp_%'"
mysql_tables_left
0
```

```console runnable
$ ls -1 | wc -l
0
```

```console runnable
$ pgrep -c -x postgres
9
```

Nothing of ours in any of the three engines, no second database, an empty folder and the nine processes the course cluster started with.

## What to remember

A `pg_depend` row is two object addresses and a letter, and an address is a catalogue oid, a row oid and a column number.

Nothing in the server knows what depends on what except these two catalogues, and nothing writes them except the statements that create and drop objects.

`a` means the object hangs off something you created and goes quietly when that goes; it can still be dropped on its own.

`i` means the object is part of the implementation of something else: it cannot be dropped on its own, and the refusal offers no cascade, only the thing to drop instead.

`n` means a reference between two things you made, and it refuses the drop, names what is in the way and suggests `CASCADE`.

`e` means an extension member: it goes when the extension goes, it cannot be dropped by itself, and the membership itself is a row that `alter extension` can rewrite.

A built-in object has no row at all; it is protected because its oid is below the line, and the refusal says it is required by the database system.

`pg_shdepend` has a database column at the front and is shared, which is why `drop role` can tell you how many objects are in another database and cannot name them.

`reassign owned by` and `drop owned by` clear the rows for one role in one database, and a role with objects in three databases needs three of them.

To find out what a cascade will take, run the drop in a transaction and read the notice, then roll back: a recursive query over `pg_depend` misses what the server reaches by following internal rows backwards.

A function whose body is a string literal records no dependency on anything the body names; a body written with `begin atomic` does, and blocks the drop.

MySQL records foreign keys in the standard's tables and view usage in another, and checks neither on a drop; SQLite records nothing, and both leave a view that fails at its next query.

```quiz
id: q-dep-shape
question: What is in a pg_depend row?
options:
  - text: Two object addresses and a letter, where an address is a catalogue oid, a row oid and a column number
    correct: true
    explain: classid, objid and objsubid are the dependent object; refclassid, refobjid and refobjsubid are what it depends on; deptype is the kind. That shape is why one catalogue can record a dependency between any two objects in the server.
  - text: A table oid and a dependent table oid
    why: Nothing in the row is specific to tables. The dependent object is as likely to be a constraint, a rule, a cast or a column default, and classid is what says which.
  - text: The text of the statement that created the dependency
    why: No statement text is kept anywhere in pg_depend. The row is six oids and a letter, and pg_describe_object is what turns an address into something readable.
  - text: A name for each object and the schema each is in
    why: There are no names. The whole catalogue works on oids, which is why a rename changes no row in it.
```

```quiz
id: q-dep-letters
question: An object has an internal dependency on a table. What happens when you try to drop the object by itself?
options:
  - text: It is refused with a hint naming the table, and no cascade is offered
    correct: true
    explain: An internal dependency means the object is part of the implementation of something else. The server will not remove a piece of an object, and the hint tells you to drop the thing it belongs to instead.
  - text: It is dropped, and the table is left without it
    why: That is what an automatic dependency allows, which is how an index or a column default can be dropped on its own. An internal one does not.
  - text: It is refused unless you add CASCADE, which then drops it
    why: Cascade is what a normal dependency offers. The refusal for an internal dependency has no cascade hint, because cascading would mean removing a piece of a live object.
  - text: The table is dropped with it
    why: No drop takes its parent with it. The direction only works the other way round, where dropping the table takes the internal object with it.
```

```quiz
id: q-dep-pinned
question: Why does dropping the integer type produce a refusal that names no dependent object?
options:
  - text: Built-in objects have no rows in pg_depend at all; they are protected because their oid is below the line
    correct: true
    explain: Pinned rows were removed in version 14. Everything the server was built with has an oid below sixteen thousand three hundred and eighty four, and the check is arithmetic on the oid rather than a lookup.
  - text: There are too many dependent objects to list
    why: The server lists whatever is in the way, however many. Here nothing is in the way; the object itself is not yours to drop.
  - text: The type is in a catalogue the server will not read for a drop
    why: pg_type is read like any other catalogue. The refusal is about the oid, not about where the row is.
  - text: Only a superuser sees the detail, and you are not one
    why: The message is the same for every role. A superuser gets the same refusal, and there is no detail to see.
```

```quiz
id: q-dep-serial
question: A serial column and an identity column both have a sequence. Dropping each sequence is refused differently. Why?
options:
  - text: The serial column's default refers to the sequence, so a normal dependency blocks it; the identity sequence is internal to the column, so it is part of it
    correct: true
    explain: The serial sequence is automatic on the column and the column's default is normal on the sequence. The identity sequence has one internal row on the column, which is why its refusal offers no cascade and tells you to drop the column.
  - text: An identity sequence is not a relation, so it cannot be dropped
    why: It is a relation with a pg_class row and a relkind of S, exactly like the serial one. The difference is the letter in pg_depend.
  - text: The identity column holds its sequence's oid in pg_attribute
    why: pg_attribute records only that the column is an identity column. The link to the sequence is a pg_depend row.
  - text: Serial columns are deprecated, so the server refuses them more loudly
    why: Both refusals are the same loudness. They differ in which object is said to be in the way and in whether a cascade is offered.
```

```quiz
id: q-dep-cascade
question: You want to know what DROP TABLE ... CASCADE will take before you run it. What actually answers the question?
options:
  - text: Run the drop inside a transaction, read the notice, and roll back
    correct: true
    explain: A recursive query over pg_depend misses objects the server reaches by following an internal row backwards, which is how it gets from a view's rule to the view and then to the next view up the chain. The notice is the real answer.
  - text: A recursive query over pg_depend following refobjid to objid
    why: It finds the rules, the toast index and the constraint triggers, but not the views themselves. The step from a rule to its view is recorded with the rule as the dependent object, so the walk has nowhere to go.
  - text: pg_describe_object on every row where refobjid is the table
    why: That describes the first level only. A chain of views is three levels deep and none of the extra levels is in that result.
  - text: Count the rows in pg_depend that name the table
    why: The count includes constraints, defaults and the toast table, which are not reported by a cascade at all, and excludes the views, which are.
```

```quiz
id: q-dep-extension
question: What makes an object a member of an extension?
options:
  - text: A pg_depend row with deptype e, pointing from the object to the extension
    correct: true
    explain: There is no container and no namespace. One citext install wrote eighty-nine such rows across six catalogues, and alter extension add and drop rewrite them without touching the objects.
  - text: Being created in a schema that belongs to the extension
    why: Extension members live in whatever schema they were created in, usually public, alongside objects of your own. The schema says nothing about membership.
  - text: An entry in the extension's control file, read at every query
    why: The control file is read at install time. What the running server consults afterwards is pg_depend.
  - text: A column on each object's own catalogue row
    why: There is no such column on pg_proc, pg_type or any of the others. The membership is recorded once, in the dependency catalogue.
```

```quiz
id: q-dep-shdepend
question: Why is there a second dependency catalogue for roles?
options:
  - text: Because a role is cluster-wide and the objects that refer to it are not, so the row has to say which database each one is in
    correct: true
    explain: pg_shdepend is shared, with one copy for the whole cluster and a dbid column at the front. That is why drop role can count objects in another database and cannot name them.
  - text: Because privileges change often and the server keeps them in a separate catalogue for speed
    why: The privileges themselves are in the relacl and attacl arrays on the object's own row. pg_shdepend records only that the role is referred to.
  - text: Because pg_depend cannot record a dependency on a role
    why: It has the right shape to record anything. The problem is that a row in pg_depend is only visible in the database it is in, and a role is visible everywhere.
  - text: Because roles are dropped with CASCADE and tables are not
    why: A role is never dropped with cascade. The statements for clearing up after one are reassign owned by and drop owned by, and each works on one database.
```

```quiz
id: q-dep-function
question: Two functions run the same query. One has a string literal for a body and one is written with begin atomic. What is the difference in pg_depend?
options:
  - text: Only the begin atomic one has a row for the table, and only it blocks a drop of that table
    correct: true
    explain: The server parses a standard body at creation time and records what it refers to. A string literal is text, resolved at every call, so the catalogue has nothing to say about it and the drop goes through.
  - text: Both have a row, but only the string literal's is checked on a drop
    why: The string literal's body produces no row at all. The function is left referring to a table that is gone, and raises at its next call.
  - text: Neither has a row; a function only ever depends on its argument and return types
    why: That is true of the old-style body only. A standard body adds rows for everything it names, which is the main practical reason to prefer it.
  - text: The begin atomic one depends on the table and the string literal one depends on its schema only
    why: Both depend on their schema and their types. The difference is the row for the table, which only the parsed body has.
```

```quiz
id: q-dep-others
question: In MySQL and SQLite, what happens to a view when the table it reads is dropped?
options:
  - text: The drop succeeds, the view stays in the catalogue, and the error arrives at its next query
    correct: true
    explain: Neither engine tracks dependencies for views. MySQL keeps the usage row as well, and check table reports the view as corrupt; SQLite says nothing, and its integrity check still reports the file as sound.
  - text: The view is dropped with the table in both engines
    why: Neither engine drops it. Both leave a view definition referring to a name that no longer resolves.
  - text: The drop is refused in both, as in Postgres
    why: Both refuse a drop that breaks a foreign key, which is the one case they do enforce. A view is not a foreign key.
  - text: The view is marked invalid in the catalogue at drop time
    why: Nothing is marked at drop time, because nothing looked. MySQL finds out when check table is run against the view by name.
```

```task
id: p-dep-rows
title: "A dependency row, and the three letters"
folder: /home/learner/lab/dep1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/dep1
  cd /home/learner/lab/dep1
  rm -f shape.txt census.txt address.txt letters.txt
  psql -w -X -q -d learner -c "drop view if exists d1_v cascade" -c "drop table if exists d1_t cascade" -c "drop table if exists d1_c cascade" -c "drop table if exists d1_i cascade" > /dev/null 2>&1
goal: |
  1. Read the seven columns of pg_depend and the seven of pg_shdepend with their types, which of the two is shared, and the two indexes pg_depend has with whether either is unique.
  2. Show that nothing is pinned any more: count the rows with deptype p, count the rows that mention the integer type, show that its oid is below 16384, and then try to drop that type and the now() function.
  3. Create a parent table and a child with a serial primary key, a foreign key, a text column, a default and an index, then a view over it. Count every pg_depend row that mentions the child table in either direction and read them all with pg_describe_object, masking the four-digit numbers in the toast table's name. Group them by deptype and by the catalogue each dependent object lives in, and count the rows that name a column rather than the table.
  4. Read the table back as an object three ways: pg_describe_object, pg_identify_object with a sub-id of zero and then of three, and pg_identify_object_as_address on the view. Then print the column numbers and names the view's rule depends on.
  5. Work through the three letters: drop the index on its own and show its rows went with it, recreate it, try to drop the sequence behind the serial column, add a column with an index and drop the column to show the index goes quietly, read the internal rows, try to drop the row type, then make a table with an identity column and try to drop its sequence. Finish with the normal rows and the two refusals they cause, and clear up.
hints:
  - 'Every reading of a dependency row wants pg_describe_object on both halves, or you are looking at oids.'
  - 'The toast table is named after an oid, so wrap pg_describe_object in regexp_replace before writing it to a file.'
  - 'Redirect the refusals into the file with 2 greater-than and 1, because the server writes them to standard error.'
  - 'The identity sequence and the serial sequence are refused for different reasons, so read both messages.'
solution: |
  cd /home/learner/lab/dep1
  Q="psql -w -X -d learner"
  QQ="psql -w -X -q -d learner"
  $Q -tAc "select count(*) as columns_in_pg_depend from pg_attribute where attrelid = 'pg_depend'::regclass and attnum > 0" > shape.txt
  $Q -c "select attname, format_type(atttypid, atttypmod) as the_type from pg_attribute where attrelid = 'pg_depend'::regclass and attnum > 0 order by attnum" >> shape.txt
  $Q -c "select attname, format_type(atttypid, atttypmod) as the_type from pg_attribute where attrelid = 'pg_shdepend'::regclass and attnum > 0 order by attnum" >> shape.txt
  $Q -c "select relname, relkind, relisshared from pg_class where relname in ('pg_depend', 'pg_shdepend') order by relname" >> shape.txt
  $Q -c "select indexrelid::regclass as the_index, indisprimary, indisunique, indnatts from pg_index where indrelid = 'pg_depend'::regclass order by 1" >> shape.txt
  $Q -tAc "select (select count(*) from pg_depend where deptype = 'p') as pinned_rows, (select count(*) from pg_depend where refclassid = 'pg_type'::regclass and refobjid = 'int4'::regtype) as rows_about_the_integer_type, 'int4'::regtype::oid < 16384 as it_is_below_the_line" >> shape.txt
  $Q -c "drop type int4" >> shape.txt 2>&1
  $Q -c "drop function now()" >> shape.txt 2>&1
  $QQ -c "create table d1_c (id int primary key, label text)"
  $QQ -c "create table d1_t (id serial primary key, cid int references d1_c (id), note text, made_on date default current_date)"
  $QQ -c "create index d1_t_note on d1_t (note)"
  $QQ -c "create view d1_v as select id, note from d1_t"
  $Q -tAc "select count(*) as rows_about_our_table from pg_depend where (refclassid = 'pg_class'::regclass and refobjid = 'd1_t'::regclass) or (classid = 'pg_class'::regclass and objid = 'd1_t'::regclass)" > census.txt
  $Q -c "select regexp_replace(pg_describe_object(classid, objid, objsubid), '[0-9]{4,}', 'NNNNN', 'g') as the_object, deptype, pg_describe_object(refclassid, refobjid, refobjsubid) as it_depends_on from pg_depend where (refclassid = 'pg_class'::regclass and refobjid = 'd1_t'::regclass) or (classid = 'pg_class'::regclass and objid = 'd1_t'::regclass) order by deptype, 1, 3" >> census.txt
  $Q -c "select deptype, count(*) from pg_depend where refclassid = 'pg_class'::regclass and refobjid = 'd1_t'::regclass group by deptype order by deptype" >> census.txt
  $Q -c "select classid::regclass as the_catalogue_it_is_in, count(*) from pg_depend where refclassid = 'pg_class'::regclass and refobjid = 'd1_t'::regclass group by 1 order by 1" >> census.txt
  $Q -tAc "select count(*) as rows_that_name_a_column from pg_depend where refclassid = 'pg_class'::regclass and refobjid = 'd1_t'::regclass and refobjsubid > 0" >> census.txt
  $Q -tAc "select pg_describe_object('pg_class'::regclass, 'd1_t'::regclass, 0) as described" > address.txt
  $Q -c "select * from pg_identify_object('pg_class'::regclass, 'd1_t'::regclass, 0)" >> address.txt
  $Q -c "select * from pg_identify_object('pg_class'::regclass, 'd1_t'::regclass, 3)" >> address.txt
  $Q -c "select * from pg_identify_object_as_address('pg_class'::regclass, 'd1_v'::regclass, 0)" >> address.txt
  $Q -c "select refobjsubid as the_column_number, (select attname from pg_attribute where attrelid = refobjid and attnum = refobjsubid) as its_name, pg_describe_object(classid, objid, objsubid) as the_object from pg_depend where refclassid = 'pg_class'::regclass and refobjid = 'd1_t'::regclass and classid = 'pg_rewrite'::regclass order by 1" >> address.txt
  $Q -tAc "select count(*) as automatic_rows from pg_depend where refclassid = 'pg_class'::regclass and refobjid = 'd1_t'::regclass and deptype = 'a'" > letters.txt
  $Q -c "select pg_describe_object(classid, objid, objsubid) as the_object, deptype from pg_depend where refclassid = 'pg_class'::regclass and refobjid = 'd1_t'::regclass and deptype = 'a' order by 1" >> letters.txt
  $Q -c "drop index d1_t_note" >> letters.txt 2>&1
  $Q -tAc "select count(*) as rows_left_about_that_index from pg_depend where classid = 'pg_class'::regclass and objid in (select oid from pg_class where relname = 'd1_t_note')" >> letters.txt
  $QQ -c "create index d1_t_note on d1_t (note)"
  $Q -c "drop sequence d1_t_id_seq" >> letters.txt 2>&1
  $QQ -c "alter table d1_t add column tag text"
  $QQ -c "create index d1_t_tag on d1_t (tag)"
  $Q -c "alter table d1_t drop column tag" >> letters.txt 2>&1
  $Q -tAc "select count(*) as the_index_went_with_it from pg_class where relname = 'd1_t_tag'" >> letters.txt
  $Q -c "select regexp_replace(pg_describe_object(classid, objid, objsubid), '[0-9]{4,}', 'NNNNN', 'g') as the_object, deptype, pg_describe_object(refclassid, refobjid, refobjsubid) as it_depends_on from pg_depend where refclassid = 'pg_class'::regclass and refobjid = 'd1_t'::regclass and deptype = 'i' order by 1" >> letters.txt
  $Q -c "drop type d1_t" >> letters.txt 2>&1
  $QQ -c "create table d1_i (id int generated always as identity, note text)"
  $Q -c "select pg_describe_object(classid, objid, objsubid) as the_object, deptype, pg_describe_object(refclassid, refobjid, refobjsubid) as it_depends_on from pg_depend where classid = 'pg_class'::regclass and objid in (select oid from pg_class where relname = 'd1_i_id_seq') order by deptype" >> letters.txt
  $Q -c "drop sequence d1_i_id_seq" >> letters.txt 2>&1
  $Q -c "select pg_describe_object(classid, objid, objsubid) as the_object, deptype, pg_describe_object(refclassid, refobjid, refobjsubid) as it_depends_on from pg_depend where deptype = 'n' and ((refclassid = 'pg_class'::regclass and refobjid in ('d1_t'::regclass, 'd1_c'::regclass)) or (classid = 'pg_class'::regclass and objid = 'd1_t'::regclass)) order by 1, 3" >> letters.txt
  $Q -c "drop table d1_t" >> letters.txt 2>&1
  $Q -c "drop table d1_c" >> letters.txt 2>&1
  $QQ -c "drop table d1_i cascade" -c "drop view d1_v cascade" -c "drop table d1_t cascade" -c "drop table d1_c cascade"
  $Q -tAc "select count(*) as relations_left from pg_class where relname like 'd1_%'" >> letters.txt
checks:
  - name: "The two catalogues and what has no row"
    run: cd /home/learner/lab/dep1 && test -s shape.txt && cat shape.txt
    expect: |
      7
         attname   | the_type 
      -------------+----------
       classid     | oid
       objid       | oid
       objsubid    | integer
       refclassid  | oid
       refobjid    | oid
       refobjsubid | integer
       deptype     | "char"
      (7 rows)

        attname   | the_type 
      ------------+----------
       dbid       | oid
       classid    | oid
       objid      | oid
       objsubid   | integer
       refclassid | oid
       refobjid   | oid
       deptype    | "char"
      (7 rows)

         relname   | relkind | relisshared 
      -------------+---------+-------------
       pg_depend   | r       | f
       pg_shdepend | r       | t
      (2 rows)

               the_index         | indisprimary | indisunique | indnatts 
      ---------------------------+--------------+-------------+----------
       pg_depend_depender_index  | f            | f           |        3
       pg_depend_reference_index | f            | f           |        3
      (2 rows)

      0|0|t
      ERROR:  cannot drop type integer because it is required by the database system
      ERROR:  cannot drop function now() because it is required by the database system
  - name: "Every row one statement wrote"
    run: cd /home/learner/lab/dep1 && test -s census.txt && cat census.txt
    expect: |
      12
                         the_object                   | deptype |        it_depends_on         
      ------------------------------------------------+---------+------------------------------
       constraint d1_t_cid_fkey on table d1_t         | a       | column cid of table d1_t
       constraint d1_t_id_not_null on table d1_t      | a       | column id of table d1_t
       constraint d1_t_pkey on table d1_t             | a       | column id of table d1_t
       default value for column id of table d1_t      | a       | column id of table d1_t
       default value for column made_on of table d1_t | a       | column made_on of table d1_t
       index d1_t_note                                | a       | column note of table d1_t
       sequence d1_t_id_seq                           | a       | column id of table d1_t
       toast table pg_toast.pg_toast_NNNNN            | i       | table d1_t
       type d1_t                                      | i       | table d1_t
       rule _RETURN on view d1_v                      | n       | column id of table d1_t
       rule _RETURN on view d1_v                      | n       | column note of table d1_t
       table d1_t                                     | n       | schema public
      (12 rows)

       deptype | count 
      ---------+-------
       a       |     7
       i       |     2
       n       |     2
      (3 rows)

       the_catalogue_it_is_in | count 
      ------------------------+-------
       pg_type                |     1
       pg_class               |     3
       pg_attrdef             |     2
       pg_constraint          |     3
       pg_rewrite             |     2
      (5 rows)

      9
  - name: "A row read back as an object"
    run: cd /home/learner/lab/dep1 && test -s address.txt && cat address.txt
    expect: |
      table d1_t
       type  | schema | name |  identity   
      -------+--------+------+-------------
       table | public | d1_t | public.d1_t
      (1 row)

           type     | schema | name |     identity     
      --------------+--------+------+------------------
       table column | public | d1_t | public.d1_t.note
      (1 row)

       type | object_names  | object_args 
      ------+---------------+-------------
       view | {public,d1_v} | {}
      (1 row)

       the_column_number | its_name |        the_object         
      -------------------+----------+---------------------------
                       1 | id       | rule _RETURN on view d1_v
                       3 | note     | rule _RETURN on view d1_v
      (2 rows)
  - name: "Auto, internal and normal"
    run: cd /home/learner/lab/dep1 && test -s letters.txt && cat letters.txt
    expect: |
      7
                         the_object                   | deptype 
      ------------------------------------------------+---------
       constraint d1_t_cid_fkey on table d1_t         | a
       constraint d1_t_id_not_null on table d1_t      | a
       constraint d1_t_pkey on table d1_t             | a
       default value for column id of table d1_t      | a
       default value for column made_on of table d1_t | a
       index d1_t_note                                | a
       sequence d1_t_id_seq                           | a
      (7 rows)

      DROP INDEX
      0
      ERROR:  cannot drop sequence d1_t_id_seq because other objects depend on it
      DETAIL:  default value for column id of table d1_t depends on sequence d1_t_id_seq
      HINT:  Use DROP ... CASCADE to drop the dependent objects too.
      ALTER TABLE
      0
                   the_object              | deptype | it_depends_on 
      -------------------------------------+---------+---------------
       toast table pg_toast.pg_toast_NNNNN | i       | table d1_t
       type d1_t                           | i       | table d1_t
      (2 rows)

      ERROR:  cannot drop type d1_t because table d1_t requires it
      HINT:  You can drop table d1_t instead.
            the_object      | deptype |      it_depends_on      
      ----------------------+---------+-------------------------
       sequence d1_i_id_seq | i       | column id of table d1_i
       sequence d1_i_id_seq | n       | schema public
      (2 rows)

      ERROR:  cannot drop sequence d1_i_id_seq because column id of table d1_i requires it
      HINT:  You can drop column id of table d1_i instead.
                     the_object               | deptype |       it_depends_on       
      ----------------------------------------+---------+---------------------------
       constraint d1_t_cid_fkey on table d1_t | n       | column id of table d1_c
       rule _RETURN on view d1_v              | n       | column id of table d1_t
       rule _RETURN on view d1_v              | n       | column note of table d1_t
       table d1_t                             | n       | schema public
      (4 rows)

      ERROR:  cannot drop table d1_t because other objects depend on it
      DETAIL:  view d1_v depends on table d1_t
      HINT:  Use DROP ... CASCADE to drop the dependent objects too.
      ERROR:  cannot drop table d1_c because other objects depend on it
      DETAIL:  constraint d1_t_cid_fkey on table d1_t depends on table d1_c
      HINT:  Use DROP ... CASCADE to drop the dependent objects too.
      0
```

```task
id: p-dep-drops
title: "What a drop refuses, and what a cascade takes"
folder: /home/learner/lab/dep2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/dep2
  cd /home/learner/lab/dep2
  rm -f refuse.txt walk.txt bodies.txt parts.txt
  psql -w -X -q -d learner -c "drop view if exists d2_v2 cascade" -c "drop view if exists d2_v1 cascade" -c "drop view if exists d2_v cascade" -c "drop table if exists d2_t cascade" -c "drop table if exists d2_c cascade" > /dev/null 2>&1
  psql -w -X -q -d learner -c "drop function if exists d2_sql1() cascade" -c "drop function if exists d2_sql2() cascade" -c "drop table if exists d2_body cascade" > /dev/null 2>&1
  psql -w -X -q -d learner -c "drop table if exists d2_f cascade" -c "drop domain if exists d2_d cascade" -c "drop collation if exists d2_co cascade" > /dev/null 2>&1
goal: |
  1. Build a parent table, a child with a foreign key, and a chain of three views on the child. Count the views, then try to drop the child, the parent and the first view, and read the normal rows behind the chain.
  2. Count the rows a walk would start from, then write a recursive query over pg_depend from the child table and read what it finds, including the toast index and the constraint triggers at the second level. Mask the four-digit numbers in those names.
  3. Show why that query is not the answer: read the internal rows that tie each view's rule to its view, then run the drop with CASCADE inside a transaction, read the notice, roll back, and show that nothing was dropped. Then do it for real and count the views and the rows left.
  4. Create a table and two functions that run the same query, one with a string literal body and one written with begin atomic. Count the rows each has naming the table, try to drop the table, drop it with CASCADE, count the functions left, and call the one that survived.
  5. Create a domain with a check constraint, a collation, a table using both, and an index with a built-in operator class. Show there is no row for the operator class, read the five rows there are, try to drop the domain and the collation, then drop the table and show both now go.
hints:
  - 'A recursive term joins pg_depend to the walk on refclassid and refobjid, which is the dependent direction.'
  - 'begin and rollback can be sent as one psql argument with the drop between them, and the notice arrives before the command tags.'
  - 'The second function needs no quotes around its body, because begin atomic is parsed by the server.'
  - 'A built-in operator class is below the oid line, so count the rows rather than looking for them.'
solution: |
  cd /home/learner/lab/dep2
  Q="psql -w -X -d learner"
  QQ="psql -w -X -q -d learner"
  $QQ -c "create table d2_c (id int primary key, label text)"
  $QQ -c "create table d2_t (id int primary key, cid int references d2_c (id), note text)"
  $QQ -c "create view d2_v as select id, note from d2_t"
  $QQ -c "create view d2_v1 as select id from d2_v"
  $QQ -c "create view d2_v2 as select id from d2_v1"
  $Q -tAc "select count(*) as views_on_our_table from pg_class where relname like 'd2_v%'" > refuse.txt
  $Q -c "drop table d2_t" >> refuse.txt 2>&1
  $Q -c "drop table d2_c" >> refuse.txt 2>&1
  $Q -c "drop view d2_v" >> refuse.txt 2>&1
  $Q -c "select pg_describe_object(classid, objid, objsubid) as the_object, deptype, pg_describe_object(refclassid, refobjid, refobjsubid) as it_depends_on from pg_depend where deptype = 'n' and refclassid = 'pg_class'::regclass and refobjid in ('d2_v'::regclass, 'd2_v1'::regclass) order by 1, 3" >> refuse.txt
  $Q -tAc "select count(*) as rows_the_walk_finds from pg_depend where refclassid = 'pg_class'::regclass and refobjid = 'd2_t'::regclass" > walk.txt
  $Q -c "with recursive d as (select classid, objid, objsubid, deptype, 1 as depth from pg_depend where refclassid = 'pg_class'::regclass and refobjid = 'd2_t'::regclass union all select p.classid, p.objid, p.objsubid, p.deptype, d.depth + 1 from pg_depend p join d on p.refclassid = d.classid and p.refobjid = d.objid) select depth, deptype, regexp_replace(pg_describe_object(classid, objid, objsubid), '[0-9]{4,}', 'NNNNN', 'g') as the_object from d order by depth, 2, 3" >> walk.txt
  $Q -c "select pg_describe_object(refclassid, refobjid, refobjsubid) as the_view_the_rule_is_on, deptype from pg_depend where classid = 'pg_rewrite'::regclass and deptype = 'i' and refobjid in ('d2_v'::regclass, 'd2_v1'::regclass, 'd2_v2'::regclass) order by 1" >> walk.txt
  $Q -c "begin; drop table d2_t cascade; rollback;" >> walk.txt 2>&1
  $Q -tAc "select count(*) as nothing_was_dropped from pg_class where relname like 'd2_v%'" >> walk.txt
  $Q -c "drop table d2_t cascade" >> walk.txt 2>&1
  $Q -tAc "select (select count(*) from pg_class where relname like 'd2_v%') as views_left, (select count(*) from pg_depend where refclassid = 'pg_class'::regclass and refobjid in (select oid from pg_class where relname like 'd2_%')) as rows_left" >> walk.txt
  $QQ -c "drop table d2_c"
  $QQ -c "create table d2_body (id int)"
  $Q -tAc "select count(*) as functions_to_make from (values (1), (2)) v" > bodies.txt
  $Q -c "create function d2_sql1() returns bigint language sql as 'select count(*) from d2_body'" >> bodies.txt 2>&1
  $Q -c "create function d2_sql2() returns bigint language sql begin atomic select count(*) from d2_body; end" >> bodies.txt 2>&1
  $Q -c "select p.proname, count(d.refobjid) as rows_naming_the_table from pg_proc p left join pg_depend d on d.classid = 'pg_proc'::regclass and d.objid = p.oid and d.refclassid = 'pg_class'::regclass and d.refobjid = 'd2_body'::regclass where p.proname in ('d2_sql1', 'd2_sql2') group by 1 order by 1" >> bodies.txt
  $Q -c "drop table d2_body" >> bodies.txt 2>&1
  $Q -c "drop table d2_body cascade" >> bodies.txt 2>&1
  $Q -tAc "select count(*) as functions_left from pg_proc where proname like 'd2_sql%' and pronamespace = 'public'::regnamespace" >> bodies.txt
  $Q -c "select d2_sql1()" >> bodies.txt 2>&1
  $QQ -c "drop function d2_sql1()"
  $QQ -c "create domain d2_d as text check (value <> '')"
  $QQ -c "create collation d2_co (locale = 'C')"
  $QQ -c "create table d2_f (a d2_d, b text collate d2_co)"
  $QQ -c "create index d2_f_b on d2_f (b text_pattern_ops)"
  $Q -tAc "select count(*) as rows_about_the_operator_class from pg_depend where refclassid = 'pg_opclass'::regclass and classid = 'pg_class'::regclass and objid in (select oid from pg_class where relname = 'd2_f_b')" > parts.txt
  $Q -c "select pg_describe_object(classid, objid, objsubid) as the_object, deptype, pg_describe_object(refclassid, refobjid, refobjsubid) as it_depends_on from pg_depend where refclassid in ('pg_type'::regclass, 'pg_collation'::regclass) and refobjid in ((select oid from pg_type where typname = 'd2_d'), (select oid from pg_collation where collname = 'd2_co')) order by 1, 3" >> parts.txt
  $Q -c "drop domain d2_d" >> parts.txt 2>&1
  $Q -c "drop collation d2_co" >> parts.txt 2>&1
  $Q -c "drop table d2_f" >> parts.txt 2>&1
  $Q -c "drop domain d2_d" >> parts.txt 2>&1
  $Q -c "drop collation d2_co" >> parts.txt 2>&1
  $Q -tAc "select count(*) as relations_left from pg_class where relname like 'd2_%'" >> parts.txt
checks:
  - name: "Three refusals and the rows behind them"
    run: cd /home/learner/lab/dep2 && test -s refuse.txt && cat refuse.txt
    expect: |
      3
      ERROR:  cannot drop table d2_t because other objects depend on it
      DETAIL:  view d2_v depends on table d2_t
      view d2_v1 depends on view d2_v
      view d2_v2 depends on view d2_v1
      HINT:  Use DROP ... CASCADE to drop the dependent objects too.
      ERROR:  cannot drop table d2_c because other objects depend on it
      DETAIL:  constraint d2_t_cid_fkey on table d2_t depends on table d2_c
      HINT:  Use DROP ... CASCADE to drop the dependent objects too.
      ERROR:  cannot drop view d2_v because other objects depend on it
      DETAIL:  view d2_v1 depends on view d2_v
      view d2_v2 depends on view d2_v1
      HINT:  Use DROP ... CASCADE to drop the dependent objects too.
               the_object         | deptype |      it_depends_on      
      ----------------------------+---------+-------------------------
       rule _RETURN on view d2_v1 | n       | column id of view d2_v
       rule _RETURN on view d2_v2 | n       | column id of view d2_v1
      (2 rows)
  - name: "The walk, the notice and the rollback"
    run: cd /home/learner/lab/dep2 && test -s walk.txt && cat walk.txt
    expect: |
      7
       depth | deptype |                     the_object                     
      -------+---------+----------------------------------------------------
           1 | a       | constraint d2_t_cid_fkey on table d2_t
           1 | a       | constraint d2_t_id_not_null on table d2_t
           1 | a       | constraint d2_t_pkey on table d2_t
           1 | i       | toast table pg_toast.pg_toast_NNNNN
           1 | i       | type d2_t
           1 | n       | rule _RETURN on view d2_v
           1 | n       | rule _RETURN on view d2_v
           2 | a       | index pg_toast.pg_toast_NNNNN_index
           2 | a       | index pg_toast.pg_toast_NNNNN_index
           2 | i       | index d2_t_pkey
           2 | i       | trigger RI_ConstraintTrigger_a_NNNNN on table d2_c
           2 | i       | trigger RI_ConstraintTrigger_a_NNNNN on table d2_c
           2 | i       | trigger RI_ConstraintTrigger_c_NNNNN on table d2_t
           2 | i       | trigger RI_ConstraintTrigger_c_NNNNN on table d2_t
           2 | i       | type d2_t[]
      (15 rows)

       the_view_the_rule_is_on | deptype 
      -------------------------+---------
       view d2_v               | i
       view d2_v1              | i
       view d2_v2              | i
      (3 rows)

      NOTICE:  drop cascades to 3 other objects
      DETAIL:  drop cascades to view d2_v
      drop cascades to view d2_v1
      drop cascades to view d2_v2
      BEGIN
      DROP TABLE
      ROLLBACK
      3
      NOTICE:  drop cascades to 3 other objects
      DETAIL:  drop cascades to view d2_v
      drop cascades to view d2_v1
      drop cascades to view d2_v2
      DROP TABLE
      0|4
  - name: "Two bodies, one dependency"
    run: cd /home/learner/lab/dep2 && test -s bodies.txt && cat bodies.txt
    expect: |
      2
      CREATE FUNCTION
      CREATE FUNCTION
       proname | rows_naming_the_table 
      ---------+-----------------------
       d2_sql1 |                     0
       d2_sql2 |                     1
      (2 rows)

      ERROR:  cannot drop table d2_body because other objects depend on it
      DETAIL:  function d2_sql2() depends on table d2_body
      HINT:  Use DROP ... CASCADE to drop the dependent objects too.
      NOTICE:  drop cascades to function d2_sql2()
      DROP TABLE
      1
      ERROR:  relation "d2_body" does not exist
      LINE 1: select count(*) from d2_body
                                   ^
      QUERY:  select count(*) from d2_body
      CONTEXT:  SQL function "d2_sql1" during inlining
  - name: "A domain, a collation and one that is not recorded"
    run: cd /home/learner/lab/dep2 && test -s parts.txt && cat parts.txt
    expect: |
      0
             the_object       | deptype |  it_depends_on  
      ------------------------+---------+-----------------
       column a of table d2_f | n       | type d2_d
       column b of table d2_f | n       | collation d2_co
       constraint d2_d_check  | a       | type d2_d
       index d2_f_b           | n       | collation d2_co
       type d2_d[]            | i       | type d2_d
      (5 rows)

      ERROR:  cannot drop type d2_d because other objects depend on it
      DETAIL:  column a of table d2_f depends on type d2_d
      HINT:  Use DROP ... CASCADE to drop the dependent objects too.
      ERROR:  cannot drop collation d2_co because other objects depend on it
      DETAIL:  column b of table d2_f depends on collation d2_co
      HINT:  Use DROP ... CASCADE to drop the dependent objects too.
      DROP TABLE
      DROP DOMAIN
      DROP COLLATION
      0
```

```task
id: p-dep-shared
title: "Extensions, roles and the other engines"
folder: /home/learner/lab/dep3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/dep3
  cd /home/learner/lab/dep3
  rm -f extension.txt roles.txt other.txt engines.txt d3.db
  psql -w -X -q -d learner -c "drop extension if exists citext cascade" > /dev/null 2>&1
  psql -w -X -q -d learner -c "drop owned by d3_r cascade" > /dev/null 2>&1
  psql -w -X -q -d learner -c "drop schema if exists d3_s cascade" -c "drop table if exists d3_t cascade" > /dev/null 2>&1
  psql -w -X -q -d learner -c "drop role if exists d3_r" > /dev/null 2>&1
  dropdb --if-exists d3_db > /dev/null 2>&1
  mysql learner -e "drop view if exists d3_v" > /dev/null 2>&1
  mysql learner -e "drop table if exists d3_t" > /dev/null 2>&1
  mysql learner -e "drop table if exists d3_c" > /dev/null 2>&1
goal: |
  1. Install the citext extension and count the member rows it wrote, group them by catalogue, and read the two type members. Try to drop one member, then take the type out of the extension with alter extension, count the rows again, put it back, drop the extension and show that nothing named citext is left.
  2. Create a table, a role, a grant to that role and a schema owned by it. Count the pg_shdepend rows, read them with pg_describe_object and the role name, show which database each is in, and try to drop the role.
  3. Revoke the grant and count the rows, reassign what the role owns and count again, and read the schema's new owner.
  4. Create a second database, make a table in it owned by the same role, and try to drop the role again. Read the row in pg_shdepend that says which database it is in, run drop owned by in this database and count what is left, then run it in the other one and drop the role. Drop the second database and clear up.
  5. In MySQL, make a parent and a child with a foreign key, count the standard's foreign key rows, read the column pair, try to drop the parent, then make a view, read the usage row, drop the table it reads, show the view and the usage row are both still there, select from the view and run check table on it. Then do the same in SQLite: read the catalogue, the foreign keys pragma, the key list, insert a row pointing at nothing, run the foreign key check, drop both tables, show the view survives, select from it and run the integrity check.
hints:
  - 'An extension member cannot be dropped on its own, and the hint in the refusal says what to drop instead.'
  - 'drop owned by works on one database at a time, so the second one needs its own connection.'
  - 'In MySQL nothing checks a view at drop time, so read the catalogue first and then select from it.'
  - 'In SQLite the foreign keys pragma is off, which is why the parent table can simply go.'
solution: |
  cd /home/learner/lab/dep3
  Q="psql -w -X -d learner"
  QQ="psql -w -X -q -d learner"
  $QQ -c "create extension citext"
  $Q -tAc "select count(*) as member_rows from pg_depend where deptype = 'e' and refclassid = 'pg_extension'::regclass and refobjid in (select oid from pg_extension where extname = 'citext')" > extension.txt
  $Q -c "select classid::regclass as the_catalogue, count(*) from pg_depend where deptype = 'e' and refclassid = 'pg_extension'::regclass and refobjid in (select oid from pg_extension where extname = 'citext') group by 1 order by 1" >> extension.txt
  $Q -c "select pg_describe_object(classid, objid, objsubid) as the_object, deptype from pg_depend where deptype = 'e' and classid = 'pg_type'::regclass and refobjid in (select oid from pg_extension where extname = 'citext') order by 1" >> extension.txt
  $Q -c "drop type citext" >> extension.txt 2>&1
  $Q -c "alter extension citext drop type citext" >> extension.txt 2>&1
  $Q -tAc "select count(*) as member_rows_now from pg_depend where deptype = 'e' and refclassid = 'pg_extension'::regclass and refobjid in (select oid from pg_extension where extname = 'citext')" >> extension.txt
  $Q -c "alter extension citext add type citext" >> extension.txt 2>&1
  $Q -c "drop extension citext" >> extension.txt 2>&1
  $Q -tAc "select (select count(*) from pg_extension where extname = 'citext') as extensions_named_citext, (select count(*) from pg_type where typname = 'citext') as types_named_citext" >> extension.txt
  $QQ -c "create table d3_t (id int primary key, note text)"
  $QQ -c "create role d3_r"
  $QQ -c "grant select on d3_t to d3_r"
  $QQ -c "create schema d3_s authorization d3_r"
  $Q -tAc "select count(*) as rows_about_our_role from pg_shdepend where refclassid = 'pg_authid'::regclass and refobjid in (select oid from pg_roles where rolname = 'd3_r')" > roles.txt
  $Q -c "select pg_describe_object(classid, objid, objsubid) as the_object, deptype, (select rolname from pg_roles where oid = refobjid) as the_role from pg_shdepend where refclassid = 'pg_authid'::regclass and refobjid in (select oid from pg_roles where rolname = 'd3_r') order by 1" >> roles.txt
  $Q -c "select dbid = (select oid from pg_database where datname = 'learner') as in_this_database, classid::regclass as the_catalogue, deptype from pg_shdepend where refclassid = 'pg_authid'::regclass and refobjid in (select oid from pg_roles where rolname = 'd3_r') order by 2" >> roles.txt
  $Q -c "drop role d3_r" >> roles.txt 2>&1
  $Q -c "revoke select on d3_t from d3_r" >> roles.txt 2>&1
  $Q -tAc "select count(*) as rows_left from pg_shdepend where refclassid = 'pg_authid'::regclass and refobjid in (select oid from pg_roles where rolname = 'd3_r')" >> roles.txt
  $Q -c "reassign owned by d3_r to learner" >> roles.txt 2>&1
  $Q -tAc "select count(*) as rows_left_now from pg_shdepend where refclassid = 'pg_authid'::regclass and refobjid in (select oid from pg_roles where rolname = 'd3_r')" >> roles.txt
  $Q -c "select nspname, (select rolname from pg_roles where oid = nspowner) as the_owner from pg_namespace where nspname = 'd3_s'" >> roles.txt
  createdb d3_db
  $Q -tAc "select count(*) as databases_of_ours from pg_database where datname = 'd3_db'" > other.txt
  psql -w -X -d d3_db -c "create table d3_other (id int)" -c "alter table d3_other owner to d3_r" >> other.txt 2>&1
  $Q -c "drop role d3_r" >> other.txt 2>&1
  $Q -c "select dbid = (select oid from pg_database where datname = 'd3_db') as in_the_other_database, classid::regclass as the_catalogue, deptype from pg_shdepend where refclassid = 'pg_authid'::regclass and refobjid in (select oid from pg_roles where rolname = 'd3_r')" >> other.txt
  $Q -c "drop owned by d3_r" >> other.txt 2>&1
  $Q -tAc "select count(*) as rows_left_in_this_database from pg_shdepend where refclassid = 'pg_authid'::regclass and refobjid in (select oid from pg_roles where rolname = 'd3_r')" >> other.txt
  psql -w -X -d d3_db -c "drop owned by d3_r" >> other.txt 2>&1
  $Q -c "drop role d3_r" >> other.txt 2>&1
  dropdb d3_db
  $QQ -c "drop schema d3_s" -c "drop table d3_t"
  $Q -tAc "select (select count(*) from pg_database where datname like 'd3_%') as databases_left, (select count(*) from pg_roles where rolname like 'd3_%') as roles_left, (select count(*) from pg_class where relname like 'd3_%') as relations_left" >> other.txt
  mysql learner -e "create table d3_c (id int primary key, label varchar(20))"
  mysql learner -e "create table d3_t (id int primary key, cid int, note text, constraint d3_t_cid_fk foreign key (cid) references d3_c (id))"
  mysql learner -e "select count(*) as foreign_keys from information_schema.referential_constraints where constraint_schema = 'learner'" > engines.txt
  mysql learner -e "select constraint_name, table_name, column_name, referenced_table_name, referenced_column_name from information_schema.key_column_usage where table_schema = 'learner' and referenced_table_name is not null" >> engines.txt
  mysql learner -e "drop table d3_c" >> engines.txt 2>&1
  mysql learner -e "create view d3_v as select id, note from d3_t"
  mysql learner -e "select view_name, table_name as it_reads from information_schema.view_table_usage where view_schema = 'learner'" >> engines.txt
  mysql learner -e "drop table d3_t" >> engines.txt 2>&1
  mysql learner -e "select (select count(*) from information_schema.views where table_schema = 'learner' and table_name = 'd3_v') as the_view_is_there, (select count(*) from information_schema.view_table_usage where view_schema = 'learner') as and_the_usage_row" >> engines.txt
  mysql learner -e "select * from d3_v" >> engines.txt 2>&1
  mysql learner -e "check table d3_v" >> engines.txt 2>&1
  mysql learner -e "drop view d3_v"
  mysql learner -e "drop table d3_c" >> engines.txt 2>&1
  sqlite3 d3.db "create table d3_c (id integer primary key, label text)"
  sqlite3 d3.db "create table d3_t (id integer primary key, cid int references d3_c (id), note text)"
  sqlite3 d3.db "create view d3_v as select id, note from d3_t"
  sqlite3 d3.db "select type, name, tbl_name from sqlite_schema order by type, name" >> engines.txt
  sqlite3 d3.db "pragma foreign_keys" >> engines.txt
  sqlite3 -table d3.db "select * from pragma_foreign_key_list('d3_t')" >> engines.txt
  sqlite3 d3.db "insert into d3_t (id, cid, note) values (1, 99, 'nothing points there')"
  sqlite3 -table d3.db "pragma foreign_key_check" >> engines.txt
  sqlite3 d3.db "drop table d3_c" >> engines.txt 2>&1
  sqlite3 d3.db "drop table d3_t" >> engines.txt 2>&1
  sqlite3 d3.db "select type, name from sqlite_schema order by type, name" >> engines.txt
  sqlite3 d3.db "select * from d3_v" >> engines.txt 2>&1
  sqlite3 d3.db "pragma integrity_check" >> engines.txt
  sqlite3 d3.db "drop view d3_v"
  rm -f d3.db
  mysql learner -e "select count(*) as mysql_tables_left from information_schema.tables where table_schema = 'learner' and table_name like 'd3_%'" >> engines.txt
checks:
  - name: "An extension is eighty-nine rows"
    run: cd /home/learner/lab/dep3 && test -s extension.txt && cat extension.txt
    expect: |
      89
       the_catalogue | count 
      ---------------+-------
       pg_type       |     2
       pg_proc       |    47
       pg_cast       |     8
       pg_opclass    |     3
       pg_operator   |    26
       pg_opfamily   |     3
      (6 rows)

        the_object   | deptype 
      ---------------+---------
       type citext   | e
       type citext[] | e
      (2 rows)

      ERROR:  cannot drop type citext because extension citext requires it
      HINT:  You can drop extension citext instead.
      ALTER EXTENSION
      87
      ALTER EXTENSION
      DROP EXTENSION
      0|0
  - name: "A role, and what holds it"
    run: cd /home/learner/lab/dep3 && test -s roles.txt && cat roles.txt
    expect: |
      2
       the_object  | deptype | the_role 
      -------------+---------+----------
       schema d3_s | o       | d3_r
       table d3_t  | a       | d3_r
      (2 rows)

       in_this_database | the_catalogue | deptype 
      ------------------+---------------+---------
       t                | pg_class      | a
       t                | pg_namespace  | o
      (2 rows)

      ERROR:  role "d3_r" cannot be dropped because some objects depend on it
      DETAIL:  privileges for table d3_t
      owner of schema d3_s
      REVOKE
      1
      REASSIGN OWNED
      0
       nspname | the_owner 
      ---------+-----------
       d3_s    | learner
      (1 row)
  - name: "A role with something in another database"
    run: cd /home/learner/lab/dep3 && test -s other.txt && cat other.txt
    expect: |
      1
      CREATE TABLE
      ALTER TABLE
      ERROR:  role "d3_r" cannot be dropped because some objects depend on it
      DETAIL:  1 object in database d3_db
       in_the_other_database | the_catalogue | deptype 
      -----------------------+---------------+---------
       t                     | pg_class      | o
      (1 row)

      DROP OWNED
      1
      DROP OWNED
      DROP ROLE
      0|0|0
  - name: "MySQL and SQLite"
    run: cd /home/learner/lab/dep3 && test -s engines.txt && cat engines.txt
    expect: |
      foreign_keys
      1
      CONSTRAINT_NAME	TABLE_NAME	COLUMN_NAME	REFERENCED_TABLE_NAME	REFERENCED_COLUMN_NAME
      d3_t_cid_fk	d3_t	cid	d3_c	id
      ERROR 3730 (HY000) at line 1: Cannot drop table 'd3_c' referenced by a foreign key constraint 'd3_t_cid_fk' on table 'd3_t'.
      VIEW_NAME	it_reads
      d3_v	d3_t
      the_view_is_there	and_the_usage_row
      1	1
      ERROR 1356 (HY000) at line 1: View 'learner.d3_v' references invalid table(s) or column(s) or function(s) or definer/invoker of view lack rights to use them
      Table	Op	Msg_type	Msg_text
      learner.d3_v	check	Error	View 'learner.d3_v' references invalid table(s) or column(s) or function(s) or definer/invoker of view lack rights to use them
      learner.d3_v	check	error	Corrupt
      table|d3_c|d3_c
      table|d3_t|d3_t
      view|d3_v|d3_v
      0
      +----+-----+-------+------+----+-----------+-----------+-------+
      | id | seq | table | from | to | on_update | on_delete | match |
      +----+-----+-------+------+----+-----------+-----------+-------+
      | 0  | 0   | d3_c  | cid  | id | NO ACTION | NO ACTION | NONE  |
      +----+-----+-------+------+----+-----------+-----------+-------+
      +-------+-------+--------+------+
      | table | rowid | parent | fkid |
      +-------+-------+--------+------+
      | d3_t  | 1     | d3_c   | 0    |
      +-------+-------+--------+------+
      view|d3_v
      Error: in prepare, no such table: main.d3_t
      ok
      mysql_tables_left
      0
```
