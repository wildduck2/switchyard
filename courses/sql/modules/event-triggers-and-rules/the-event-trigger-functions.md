---
id: the-event-trigger-functions
title: "What changed"
summary: "Read the change itself with the ddl commands function, the dropped objects of a drop, and the table a rewrite is about."
minutes: 40
objectives:
  - "Read every column the ddl commands function returns for one command"
  - "Say how many rows one statement produces, and which statements produce none at all"
  - "Read the objects a drop removed, and tell the one the statement named from the rest"
  - "Read the table a rewrite is about and the reason the server gives for it"
  - "Say what the other two engines keep instead"
---

The lesson before this one attached a function to a command and read two
variables in it, the event and the tag. That is enough to write a log saying
somebody ran an ALTER TABLE, and not enough to write a log saying what the
ALTER TABLE did. The server has four more functions for that, and they are the
whole content of this lesson.

They are unusual in two ways. They take no arguments, because the thing they
describe is not passed in: it is the command the server is in the middle of
running, and the functions read it out of the state the server keeps while an
event trigger is firing. And each one is tied to one event, so calling the
wrong one is an error rather than an empty answer. Getting that pairing right
is most of the work.

The lab is the course database. Every function body is written to a file first
so it can be read before it is created, the way the module on [[triggers]] did
it, and the three comparisons at the end use the course MySQL and a SQLite file.

## The four functions

Start with what the server has. The names all begin the same way, so one query
finds them.

```console runnable
$ psql -w -tA -F '|' -c "select proname, proretset, prorettype::regtype::text, pronargs from pg_proc where pronamespace = 'pg_catalog'::regnamespace and proname like 'pg#_event#_trigger%' escape '#' order by 1"
pg_event_trigger_ddl_commands|t|record|0
pg_event_trigger_dropped_objects|t|record|0
pg_event_trigger_table_rewrite_oid|f|oid|0
pg_event_trigger_table_rewrite_reason|f|integer|0
```

Two of them return a set of records and two return a scalar. The two scalars
are the pair for a table rewrite: one gives the table and one gives the reason.
The argument count is zero for all four, which is the first thing to notice,
because a function that takes no arguments and returns different answers at
different moments is reading something that is not in its arguments.

The return type of the two set returning ones is worth a second look.

```console runnable
$ psql -w -tA -F '|' -c "select proname, pg_get_function_result(oid) as returns, provolatile from pg_proc where pronamespace = 'pg_catalog'::regnamespace and proname like 'pg#_event#_trigger%' escape '#' order by 1"
pg_event_trigger_ddl_commands|SETOF record|s
pg_event_trigger_dropped_objects|SETOF record|s
pg_event_trigger_table_rewrite_oid|oid|s
pg_event_trigger_table_rewrite_reason|integer|s
```

Both say SETOF record rather than naming their columns, which means the server
will not tell you the column list through the catalogue the way it does for an
ordinary function; the documentation is the only place the names are written
down, and a body that asks for a column that does not exist finds out at run
time. All four are marked stable, which is correct: within one statement the
answer does not change.

Now the pairing. Each function refuses to run outside the event it belongs to,
and the four messages are worth reading as a set, because they are the clearest
statement of which function belongs where.

```console runnable
$ psql -w -c "select * from pg_event_trigger_ddl_commands()" 2>&1
ERROR:  pg_event_trigger_ddl_commands() can only be called in an event trigger function
```

```console runnable
$ psql -w -c "select * from pg_event_trigger_dropped_objects()" 2>&1
ERROR:  pg_event_trigger_dropped_objects() can only be called in a sql_drop event trigger function
```

```console runnable
$ psql -w -c "select pg_event_trigger_table_rewrite_oid()" 2>&1
ERROR:  pg_event_trigger_table_rewrite_oid() can only be called in a table_rewrite event trigger function
```

```console runnable
$ psql -w -c "select pg_event_trigger_table_rewrite_reason()" 2>&1
ERROR:  pg_event_trigger_table_rewrite_reason() can only be called in a table_rewrite event trigger function
```

Read those four messages carefully. The first says only that the caller must be
an event trigger function, with no event named, because the ddl commands
function works in two of the five events. The other three name their event
exactly: the dropped objects function is for the sql drop event and nothing
else, and the two rewrite functions are for the table rewrite event and nothing
else. There is no way to ask for the dropped objects of a command from the end
event, and the lesson comes back to that twice.

## Every column of one command

The first function returns one row per object the command touched, with nine
columns. Rather than describe them, read them: here is a body that prints seven
of them for every row it gets.

```console runnable
$ sed -n '1,11p' eg1.sql
create function eg_cols() returns event_trigger language plpgsql as $$
declare r record;
begin
  for r in select * from pg_event_trigger_ddl_commands() loop
    raise notice 'tag=% class=% type=% schema=% identity=% subid=% in_extension=%',
      r.command_tag, coalesce(r.classid::regclass::text, 'none'), r.object_type,
      coalesce(r.schema_name, 'none'), coalesce(r.object_identity, 'none'),
      coalesce(r.objsubid::text, 'none'), r.in_extension;
  end loop;
end;
$$;
```

The two left out are the object identifier itself, which is a bare number that
changes every time the lab runs, and the command column, which has a section of
its own further down. Everything else is printed as it comes. Note the
coalesce calls: three of these columns can be null, and a raise notice that
concatenates a null without coalesce prints nothing at all for the whole
message, which is a confusing way to learn that a column was null.

Create the four functions from the file.

```console runnable
$ psql -w -q -f eg1.sql && psql -w -tA -F '|' -c "select proname, prorettype::regtype::text, pronargs from pg_proc where proname like 'eg#_%' escape '#' and pronamespace = 'public'::regnamespace order by 1"
eg_cmd|event_trigger|0
eg_cols|event_trigger|0
eg_n|event_trigger|0
eg_rec|event_trigger|0
```

Each of them takes no arguments and returns the event trigger pseudo type,
which is what the module on [[functions-and-procedures]] would call an
unusable return type: nothing can call these except the server, and only while
a command is running.

Attach the first one to the end event.

```console runnable
$ psql -w -q -c "create event trigger eg_e1 on ddl_command_end execute function eg_cols()" && psql -w -tA -F '|' -c "select evtname, evtevent, evtfoid::regprocedure::text, evtenabled from pg_event_trigger where evtname = 'eg_e1'"
eg_e1|ddl_command_end|eg_cols()|O
```

Now a command. This is the reading the whole lesson is built on.

```console runnable
$ psql -w -c "create table eg_t1 (id int primary key, name text)" 2>&1
NOTICE:  tag=CREATE TABLE class=pg_class type=table schema=public identity=public.eg_t1 subid=0 in_extension=f
NOTICE:  tag=CREATE INDEX class=pg_class type=index schema=public identity=public.eg_t1_pkey subid=0 in_extension=f
CREATE TABLE
```

One statement, two rows. The table is one object and the index behind the
primary key is another, and the function was called once with both of them in
front of it. The columns say which catalogue each object lives in, which is
pg_class for both, what kind of thing it is, which schema it is in, and its
identity, which is the name qualified the way the server would write it in a
dump. The subid column is zero, which means the object is the whole thing
rather than one column of it, and the in extension column is false, which means
no extension script is running.

An ALTER TABLE gives one row.

```console runnable
$ psql -w -c "alter table eg_t1 add column note text" 2>&1
NOTICE:  tag=ALTER TABLE class=pg_class type=table schema=public identity=public.eg_t1 subid=0 in_extension=f
ALTER TABLE
```

Here is the first thing that surprises people: the row says the object is the
table, not the column that was added. The ddl commands function reports the
object the command was about, at the granularity the server collected it, and
for most forms of ALTER TABLE that is the table. If you want the column, you
have to read the catalogue yourself inside the body, or wait for the sql drop
event, which does report columns.

## One command, how many rows

The count is not one per statement and it is not one per object in the schema.
It is one per object the server created or altered while carrying out the
command, which is a number you cannot guess from the statement text. A table
with a serial column and a unique constraint makes five.

```console runnable
$ psql -w -c "create table eg_t2 (id serial primary key, tag text unique)" 2>&1
NOTICE:  tag=CREATE SEQUENCE class=pg_class type=sequence schema=public identity=public.eg_t2_id_seq subid=0 in_extension=f
NOTICE:  tag=CREATE TABLE class=pg_class type=table schema=public identity=public.eg_t2 subid=0 in_extension=f
NOTICE:  tag=CREATE INDEX class=pg_class type=index schema=public identity=public.eg_t2_pkey subid=0 in_extension=f
NOTICE:  tag=CREATE INDEX class=pg_class type=index schema=public identity=public.eg_t2_tag_key subid=0 in_extension=f
NOTICE:  tag=ALTER SEQUENCE class=pg_class type=sequence schema=public identity=public.eg_t2_id_seq subid=0 in_extension=f
CREATE TABLE
```

Read the five in order: the sequence behind the serial column, the table, the
index behind the primary key, the index behind the unique constraint, and then
an ALTER SEQUENCE, which is the server making the sequence owned by the column.
The command tag column is not the tag of the statement the client sent; it is
the tag of the sub command that produced this object. A log built on this
function therefore records five rows for one statement, and a log that assumes
one row per statement will keep only the last of them.

Two subcommands in one ALTER TABLE still give one row.

```console runnable
$ psql -w -c "alter table eg_t2 add column a int, add column b int" 2>&1
NOTICE:  tag=ALTER TABLE class=pg_class type=table schema=public identity=public.eg_t2 subid=0 in_extension=f
ALTER TABLE
```

So the granularity is not the subcommand either. Adding two columns touches one
object twice and the function reports the object once.

A rename is an ALTER TABLE as far as this function is concerned, and the
identity it reports is the new name.

```console runnable
$ psql -w -c "alter table eg_t2 rename to eg_t3" 2>&1
NOTICE:  tag=ALTER TABLE class=pg_class type=table schema=public identity=public.eg_t3 subid=0 in_extension=f
ALTER TABLE
```

That is the only name available: by the time the end event fires, the rename has
happened, and nothing in the row says what the table used to be called. A log
that has to record the old name has to read it at the start event, where the
command has not run yet and this function returns nothing, which is the first
real limit of the mechanism.

The two spellings of the same job have tags of their own.

```console runnable
$ psql -w -c "create table eg_t4 as select 1 as id" 2>&1
NOTICE:  tag=CREATE TABLE AS class=pg_class type=table schema=public identity=public.eg_t4 subid=0 in_extension=f
SELECT 1
```

```console runnable
$ psql -w -c "select 1 as id into eg_t5" 2>&1
NOTICE:  tag=SELECT INTO class=pg_class type=table schema=public identity=public.eg_t5 subid=0 in_extension=f
SELECT 1
```

Both produce a table and both report a different tag, so a filter written for
CREATE TABLE catches neither. The command tag of the statement is SELECT 1 in
both cases, which is what the client sees, while the row says CREATE TABLE AS
and SELECT INTO.

A view and a sequence report their own object types.

```console runnable
$ psql -w -c "create view eg_v1 as select id from eg_t1" 2>&1
NOTICE:  tag=CREATE VIEW class=pg_class type=view schema=public identity=public.eg_v1 subid=0 in_extension=f
CREATE VIEW
```

```console runnable
$ psql -w -c "create sequence eg_sq1" 2>&1
NOTICE:  tag=CREATE SEQUENCE class=pg_class type=sequence schema=public identity=public.eg_sq1 subid=0 in_extension=f
CREATE SEQUENCE
```

A schema reports no schema of its own, which reads oddly until you say it out
loud: the schema name column is the schema the object is in, and a schema is not
in a schema.

```console runnable
$ psql -w -c "create schema eg_s1" 2>&1
NOTICE:  tag=CREATE SCHEMA class=pg_namespace type=schema schema=none identity=eg_s1 subid=0 in_extension=f
CREATE SCHEMA
```

A comment is not a new object, and the row says so by naming the table the
comment is on.

```console runnable
$ psql -w -c "comment on table eg_t1 is 'the first table'" 2>&1
NOTICE:  tag=COMMENT class=pg_class type=table schema=public identity=public.eg_t1 subid=0 in_extension=f
COMMENT
```

A grant is the interesting one.

```console runnable
$ psql -w -c "grant select on eg_t1 to public" 2>&1
NOTICE:  tag=GRANT class=none type=TABLE schema=none identity=none subid=none in_extension=f
GRANT
```

Every object column is null, and the object type is TABLE in capitals rather
than the lower case table the other rows use, which is the tell that this row
came from a different part of the server. A grant can name many objects and many
roles, and the function does not break it apart: it reports that a grant
happened and leaves the rest to the command column, which cannot be read from
SQL. So an audit of privilege changes cannot be built on this function, and the
module on [[roles-and-security]] is where the privileges themselves are read.

Partitions report one row each, both for the parent and for the partition.

```console runnable
$ psql -w -c "create table eg_p (id int, name text) partition by range (id)" 2>&1
NOTICE:  tag=CREATE TABLE class=pg_class type=table schema=public identity=public.eg_p subid=0 in_extension=f
CREATE TABLE
```

```console runnable
$ psql -w -c "create table eg_p1 partition of eg_p for values from (1) to (10)" 2>&1
NOTICE:  tag=CREATE TABLE class=pg_class type=table schema=public identity=public.eg_p1 subid=0 in_extension=f
CREATE TABLE
```

And an index on a partitioned parent reports the parent index only.

```console runnable
$ psql -w -c "create index eg_pi on eg_p (name)" 2>&1
NOTICE:  tag=CREATE INDEX class=pg_class type=index schema=public identity=public.eg_pi subid=0 in_extension=f
CREATE INDEX
```

The partitions get their own indexes behind the scenes, and this function does
not report them, which is the partitioned table behaving the way the module on
[[large-tables]] describes everywhere else: the parent is the object you declared
and the children are the server's business.

## What the end event does not see

A drop fires the end event, and the function returns nothing for it.

```console runnable
$ psql -w -c "drop table eg_t5" 2>&1
DROP TABLE
```

No notice at all. The trigger fired, because the lesson before this one proved
the end event fires for a DROP TABLE, and the function it called had no rows to
give it. That is the reason the sql drop event exists, and the second half of
this lesson is about it.

The same function will prove that the start event sees nothing either. Here is a
body that counts rows rather than printing them.

```console runnable
$ sed -n '13,19p' eg1.sql
create function eg_n() returns event_trigger language plpgsql as $$
declare n int;
begin
  select count(*) into n from pg_event_trigger_ddl_commands();
  raise notice '% at % saw % rows', tg_tag, tg_event, n;
end;
$$;
```

Attach it to both events at once.

```console runnable
$ psql -w -q -c "drop event trigger eg_e1" && psql -w -q -c "create event trigger eg_e2 on ddl_command_start execute function eg_n()" && psql -w -q -c "create event trigger eg_e3 on ddl_command_end execute function eg_n()" && psql -w -tA -F '|' -c "select evtname, evtevent from pg_event_trigger where evtname like 'eg#_%' escape '#' order by 1"
eg_e2|ddl_command_start
eg_e3|ddl_command_end
```

Now one command fires both triggers.

```console runnable
$ psql -w -c "create table eg_t5 (id int)" 2>&1
NOTICE:  CREATE TABLE at ddl_command_start saw 0 rows
NOTICE:  CREATE TABLE at ddl_command_end saw 1 rows
CREATE TABLE
```

At the start the function returns no rows, and at the end it returns one. That
is the whole difference between the two events, said in one reading: the start
event knows the tag and nothing else, because nothing has happened yet. A guard
that has to refuse a command before it runs therefore has only the tag to go on,
which is what the next lesson is about.

And a drop sees nothing at either end.

```console runnable
$ psql -w -c "drop table eg_t5" 2>&1
NOTICE:  DROP TABLE at ddl_command_start saw 0 rows
NOTICE:  DROP TABLE at ddl_command_end saw 0 rows
DROP TABLE
```

## The command column

The ninth column is called command, and it is the one piece of the row that
cannot be read from SQL at all.

```console runnable
$ sed -n '21,28p' eg1.sql
create function eg_cmd() returns event_trigger language plpgsql as $$
declare r record;
begin
  for r in select * from pg_event_trigger_ddl_commands() loop
    raise notice 'the command column holds %', r.command;
  end loop;
end;
$$;
```

```console runnable
$ psql -w -q -c "drop event trigger eg_e2" && psql -w -q -c "drop event trigger eg_e3" && psql -w -q -c "create event trigger eg_e4 on ddl_command_end execute function eg_cmd()" && psql -w -c "create table eg_t5 (id int)" 2>&1
ERROR:  cannot display a value of type pg_ddl_command
CONTEXT:  PL/pgSQL function eg_cmd() line 5 at RAISE
```

The type has no output function, so there is nothing to print. It exists for C
code, which can pass it to a function that expands it into the pieces of the
command, and for the one thing SQL can do with it, which is pass it back to
another function that takes the type. In practice a PL/pgSQL body ignores this
column and reads the catalogue instead when it needs more than the identity.

## A log of what changed

Put the three readable columns in a table and the log from the lesson before
becomes a log of what changed rather than a log of what ran.

```console runnable
$ sed -n '30,36p' eg1.sql
create function eg_rec() returns event_trigger language plpgsql as $$
begin
  insert into eg_log (tag, otype, sch, ident)
    select command_tag, object_type, schema_name, object_identity
      from pg_event_trigger_ddl_commands();
end;
$$;
```

The body is one insert from one select, with no loop, because the function
returns a set and an insert takes a set. Four lines of code is the whole
mechanism.

```console runnable
$ psql -w -q -c "drop event trigger eg_e4" && psql -w -q -f eg3.sql && psql -w -tA -F '|' -c "select column_name, data_type from information_schema.columns where table_name = 'eg_log' order by ordinal_position"
id|bigint
tag|text
otype|text
sch|text
ident|text
```

```console runnable
$ psql -w -q -c "create event trigger eg_e5 on ddl_command_end execute function eg_rec()" && psql -w -q -c "create table eg_t5 (id int primary key, name text)" && psql -w -q -c "alter table eg_t5 add column note text" && psql -w -q -c "create index eg_i1 on eg_t5 (name)" && psql -w -tA -F '|' -c "select row_number() over (order by id) as n, tag, otype, sch, ident from eg_log order by id"
1|CREATE TABLE|table|public|public.eg_t5
2|CREATE INDEX|index|public|public.eg_t5_pkey
3|ALTER TABLE|table|public|public.eg_t5
4|CREATE INDEX|index|public|public.eg_i1
```

Three statements, four rows, each naming an object rather than a statement. This
is the shape of every schema change log worth keeping: a row per object, with
the tag that produced it, so the question of when a particular index appeared has
an answer.

A tally of the type column answers the question most people actually ask of such
a log.

```console runnable
$ psql -w -tA -F '|' -c "select otype, count(*) as n from eg_log group by otype order by 1"
index|2
table|2
```

## Naming the object, and finding it again

The identity column is a string the server built for display. Two functions turn
the numbers into the same string and back, and they are the ones to reach for
when a body needs to do more than print.

```console runnable
$ psql -w -tA -F '|' -c "select type, schema, name, identity from pg_identify_object('pg_class'::regclass, 'eg_t5'::regclass, 0)"
table|public|eg_t5|public.eg_t5
```

Pass the catalogue, the object and zero, and the first one gives the type, the
schema, the bare name and the identity. Pass a column number instead of zero and
the same function describes the column.

```console runnable
$ psql -w -tA -F '|' -c "select type, schema, name, identity from pg_identify_object('pg_class'::regclass, 'eg_t5'::regclass, 2)"
table column|public|eg_t5|public.eg_t5.name
```

Which is exactly the information the sql drop event will hand over for a dropped
column, and it comes from the same place.

The second function gives the same object in the form the server uses to write
it down, as a list of names and a list of arguments.

```console runnable
$ psql -w -tA -F '|' -c "select * from pg_identify_object_as_address('pg_class'::regclass, 'eg_t5'::regclass, 0)"
table|{public,eg_t5}|{}
```

And a third turns those two lists back into the three numbers.

```console runnable
$ psql -w -tA -F '|' -c "select classid::regclass::text as class, objid = 'eg_t5'::regclass as the_same_table, objsubid from pg_get_object_address('table', '{public,eg_t5}', '{}')"
pg_class|t|0
```

That round trip is the reason the dropped objects function returns both the
identity and the two arrays: the identity is for people, and the arrays are for
code that has to resolve the object again later. The module on [[the-catalogs]]
uses the same pair of functions for dependencies.

## What a drop removed

Now the other event. A drop reports its objects through a different function, in
a different event, with twelve columns rather than nine.

```console runnable
$ psql -w -q -c "drop event trigger eg_e5" && psql -w -q -f eg2.sql && psql -w -tA -c "select count(*) as functions_in_the_lab from pg_proc where proname like 'eg#_%' escape '#' and pronamespace = 'public'::regnamespace"
10
```

```console runnable
$ sed -n '1,11p' eg2.sql
create function eg_drops() returns event_trigger language plpgsql as $$
declare r record;
begin
  for r in select * from pg_event_trigger_dropped_objects()
           order by object_type, object_identity loop
    raise notice 'type=% class=% original=% normal=% temp=% subid=% identity=%',
      r.object_type, r.classid::regclass, r.original, r.normal, r.is_temporary,
      r.objsubid, regexp_replace(coalesce(r.object_identity, 'none'), '[0-9][0-9][0-9]+', 'N');
  end loop;
end;
$$;
```

The columns are the catalogue and the object and the column number, three
booleans, the type, the schema, the bare name, the identity, and the two address
arrays. The two booleans named original and normal are the two that matter and
the two nobody expects, and the readings below are all about them.

```console runnable
$ psql -w -q -c "create event trigger eg_d1 on sql_drop execute function eg_drops()" && psql -w -tA -F '|' -c "select evtname, evtevent from pg_event_trigger where evtname like 'eg#_%' escape '#' order by 1"
eg_d1|sql_drop
```

Drop one index and the reading is simple.

```console runnable
$ psql -w -c "drop index eg_i1" 2>&1
NOTICE:  type=index class=pg_class original=t normal=f temp=f subid=0 identity=public.eg_i1
DROP INDEX
```

One object, original true, which means this is the object the statement named.

Drop one column and the subid column earns its place.

```console runnable
$ psql -w -c "alter table eg_t5 drop column note" 2>&1
NOTICE:  type=table column class=pg_class original=t normal=f temp=f subid=3 identity=public.eg_t5.note
ALTER TABLE
```

The type is table column, the identity names the column, and the subid is its
attribute number, so a log built on this function can record a dropped column
by name, which the end event cannot. The statement here was an ALTER TABLE
rather than a DROP, which is the point: the sql drop event fires for any command
that removes something, not only for a command whose tag begins with DROP.

Now drop the whole table.

```console runnable
$ psql -w -c "drop table eg_t5" 2>&1
NOTICE:  type=index class=pg_class original=f normal=f temp=f subid=0 identity=pg_toast.pg_toast_N_index
NOTICE:  type=index class=pg_class original=f normal=f temp=f subid=0 identity=public.eg_t5_pkey
NOTICE:  type=table class=pg_class original=t normal=f temp=f subid=0 identity=public.eg_t5
NOTICE:  type=table constraint class=pg_constraint original=f normal=f temp=f subid=0 identity=eg_t5_id_not_null on public.eg_t5
NOTICE:  type=table constraint class=pg_constraint original=f normal=f temp=f subid=0 identity=eg_t5_pkey on public.eg_t5
NOTICE:  type=toast table class=pg_class original=f normal=f temp=f subid=0 identity=pg_toast.pg_toast_N
NOTICE:  type=type class=pg_type original=f normal=f temp=f subid=0 identity=public.eg_t5
NOTICE:  type=type class=pg_type original=f normal=f temp=f subid=0 identity=public.eg_t5[]
DROP TABLE
```

Eight objects for one table. The ordering in the body is by type and identity so
the reading is stable, and the digits in the toast names are masked for the same
reason. Read the list: two indexes, of which one belongs to the toast table, the
table itself, two constraints, of which one is the not null the module on
[[constraints]] showed is a catalogue row of its own in recent versions, the
toast table, and the two types every table has, its row type and the array of
that row type. Exactly one of the eight has original true, and it is the table.

That is what the two booleans are for. Original is true for the object the
statement named. Normal is true for an object that was dropped because it
depended on the named one in the way a cascade reports. Everything else, the
indexes and the types and the constraints, is internal: the server made those
when the table was made and removes them with it, and a log that records all
eight rows is recording the server's bookkeeping rather than the schema change.

A cascade shows the normal flag in use.

```console runnable
$ psql -w -q -c "create table eg_s1.eg_t7 (id int)" && psql -w -c "drop schema eg_s1 cascade" 2>&1
NOTICE:  drop cascades to table eg_s1.eg_t7
NOTICE:  type=schema class=pg_namespace original=t normal=f temp=f subid=0 identity=eg_s1
NOTICE:  type=table class=pg_class original=f normal=t temp=f subid=0 identity=eg_s1.eg_t7
NOTICE:  type=type class=pg_type original=f normal=f temp=f subid=0 identity=eg_s1.eg_t7
NOTICE:  type=type class=pg_type original=f normal=f temp=f subid=0 identity=eg_s1.eg_t7[]
DROP SCHEMA
```

The schema is original and the table inside it is normal, which is the pair the
cascade notice above the rows describes in English. The two types of the dropped
table are neither, because nothing in the statement or in the dependency graph
the user can see mentions them.

A temporary table sets the third boolean.

```console runnable
$ psql -w -c "create temp table eg_tmp (id int)" -c "drop table eg_tmp" 2>&1
CREATE TABLE
NOTICE:  type=table class=pg_class original=t normal=f temp=t subid=0 identity=pg_temp.eg_tmp
NOTICE:  type=type class=pg_type original=f normal=f temp=t subid=0 identity=pg_temp.eg_tmp
NOTICE:  type=type class=pg_type original=f normal=f temp=t subid=0 identity=pg_temp.eg_tmp[]
DROP TABLE
```

The schema is pg_temp and the temp flag is true for all three rows, which is
what a log should filter on unless it wants a row every time a session cleans up
after itself.

And a drop that drops nothing fires nothing.

```console runnable
$ psql -w -c "drop table if exists eg_nosuch" 2>&1
NOTICE:  table "eg_nosuch" does not exist, skipping
DROP TABLE
```

The skipping notice is the server's, not the trigger's. The sql drop event fires
only when something was actually removed, so an IF EXISTS that found nothing
leaves no trace, and the next reading proves the trigger did not run at all
rather than running with no rows.

## How many, and which one

Here is the counting version of the same body.

```console runnable
$ sed -n '13,21p' eg2.sql
create function eg_dropn() returns event_trigger language plpgsql as $$
declare n int;
declare o int;
begin
  select count(*) into n from pg_event_trigger_dropped_objects();
  select count(*) into o from pg_event_trigger_dropped_objects() where original;
  raise notice '% dropped % objects, % of them named by the statement', tg_tag, n, o;
end;
$$;
```

```console runnable
$ psql -w -q -c "drop event trigger eg_d1" && psql -w -q -c "create event trigger eg_d2 on sql_drop execute function eg_dropn()" && psql -w -q -c "create table eg_t5 (id int primary key, name text)" && psql -w -c "drop table eg_t5" 2>&1
NOTICE:  DROP TABLE dropped 8 objects, 1 of them named by the statement
DROP TABLE
```

Eight objects, one named by the statement. Add a dependent view and the count
grows.

```console runnable
$ psql -w -q -c "create table eg_t5 (id int primary key)" && psql -w -q -c "create view eg_v2 as select id from eg_t5" && psql -w -c "drop table eg_t5 cascade" 2>&1
NOTICE:  drop cascades to view eg_v2
NOTICE:  DROP TABLE dropped 10 objects, 1 of them named by the statement
DROP TABLE
```

Ten objects, still one named, because a cascade is still one statement about one
object. This is the number to log and the number to raise on: a guard that wants
to refuse the dropping of a protected table looks at the rows where original is
true and ignores the rest.

And the drop that drops nothing, read with the counting body.

```console runnable
$ psql -w -c "drop table if exists eg_nosuch" 2>&1
NOTICE:  table "eg_nosuch" does not exist, skipping
DROP TABLE
```

No notice at all, which settles the question the previous reading left open: the
trigger did not fire. There is no such thing as an sql drop event with zero
objects.

The last of the three bodies prints the address arrays for the named object
only.

```console runnable
$ sed -n '23,31p' eg2.sql
create function eg_names() returns event_trigger language plpgsql as $$
declare r record;
begin
  for r in select * from pg_event_trigger_dropped_objects() where original loop
    raise notice 'name=% identity=% names=% args=%',
      coalesce(r.object_name, 'none'), r.object_identity, r.address_names, r.address_args;
  end loop;
end;
$$;
```

```console runnable
$ psql -w -q -c "drop event trigger eg_d2" && psql -w -q -c "create event trigger eg_d3 on sql_drop execute function eg_names()" && psql -w -q -c "create table eg_t5 (id int)" && psql -w -c "drop table eg_t5" 2>&1
NOTICE:  name=eg_t5 identity=public.eg_t5 names={public,eg_t5} args={}
DROP TABLE
```

The name column is the bare name and the identity is the qualified one, and the
two arrays are what the address functions above take. A log that stores the two
arrays can resolve the object again later; a log that stores only the identity
has stored a string.

## The wrong function in the wrong event

Both of the errors below are the ones to expect in real work, because the
natural mistake is to write one body and attach it to whichever event seems
closest.

```console runnable
$ psql -w -q -c "drop event trigger eg_d3" && psql -w -q -c "create event trigger eg_d4 on ddl_command_end execute function eg_wrong()" && psql -w -c "create table eg_t5 (id int)" 2>&1
ERROR:  pg_event_trigger_dropped_objects() can only be called in a sql_drop event trigger function
CONTEXT:  SQL statement "select count(*)        from pg_event_trigger_dropped_objects()"
PL/pgSQL function eg_wrong() line 4 at SQL statement
```

```console runnable
$ psql -w -q -c "drop event trigger eg_d4" && psql -w -q -c "create event trigger eg_d5 on ddl_command_end execute function eg_rwwrong()" && psql -w -c "create table eg_t5 (id int)" 2>&1
ERROR:  pg_event_trigger_table_rewrite_oid() can only be called in a table_rewrite event trigger function
CONTEXT:  PL/pgSQL function eg_rwwrong() line 3 at RAISE
```

The first is the dropped objects function called from the end event, and the
second is a rewrite function called from the same place. Both arrive as errors
inside the body, with a context line naming the function and the line, and both
abort the command that fired the trigger, so a mistake of this kind does not
produce a quiet log with missing rows: it stops every schema change in the
database until the trigger is dropped or the switch from the lesson before is
turned off.

## What a rewrite is about

The last event is the one that fires when the server is about to rewrite a whole
table, which is the operation the module on [[changing-a-live-schema]] spends its
time avoiding. It has two functions rather than one, and they are scalars.

```console runnable
$ psql -w -q -c "drop event trigger eg_d5" && psql -w -q -c "create table eg_t5 (id int primary key, name text)" && psql -w -q -c "insert into eg_t5 select g, 'n' || g from generate_series(1, 5) g" && psql -w -tA -c "select count(*) as rows_in_the_table from eg_t5"
5
```

```console runnable
$ sed -n '33,39p' eg2.sql
create function eg_rw() returns event_trigger language plpgsql as $$
begin
  raise notice 'a rewrite of % because %',
    pg_event_trigger_table_rewrite_oid()::regclass,
    pg_event_trigger_table_rewrite_reason();
end;
$$;
```

Attach it and change a column type.

```console runnable
$ psql -w -q -c "create event trigger eg_r1 on table_rewrite execute function eg_rw()" && psql -w -c "alter table eg_t5 alter column name type varchar(50)" 2>&1
NOTICE:  a rewrite of eg_t5 because 4
ALTER TABLE
```

The oid cast to regclass prints the table name, and the reason is a small
integer rather than a word. Four is the reason for a column rewrite, which is
what changing a type is.

A volatile default gives a different reason.

```console runnable
$ psql -w -c "alter table eg_t5 add column r double precision default random()" 2>&1
NOTICE:  a rewrite of eg_t5 because 2
ALTER TABLE
```

Two is the reason for a default value, because a column added with a volatile
default has to be written into every existing row. A constant default needs no
rewrite at all, and the trigger is silent.

```console runnable
$ psql -w -c "alter table eg_t5 add column k int default 7" 2>&1
ALTER TABLE
```

Which is the practical reading of the whole section: the same ALTER TABLE ADD
COLUMN either rewrites the table or does not, depending on one word in the
default, and this event is the only place the server will tell you which
happened.

Changing where the table is written gives the third reason.

```console runnable
$ psql -w -c "alter table eg_t5 set unlogged" 2>&1
NOTICE:  a rewrite of eg_t5 because 1
ALTER TABLE
```

```console runnable
$ psql -w -c "alter table eg_t5 set logged" 2>&1
NOTICE:  a rewrite of eg_t5 because 1
ALTER TABLE
```

One is the reason for a change of persistence, and it is reported in both
directions, because both are rewrites.

The two commands people expect here are not rewrites at all.

```console runnable
$ psql -w -c "vacuum full eg_t5" 2>&1
VACUUM
```

```console runnable
$ psql -w -c "cluster eg_t5 using eg_t5_pkey" 2>&1
CLUSTER
```

Neither fires the event. A VACUUM FULL and a CLUSTER both write a new copy of
the table, and neither is a data definition command, so no event trigger of any
kind sees them. If the question is which tables got rewritten today, this event
answers it for schema changes only, and the module on [[mvcc-and-vacuum]] is
where the rest is read.

The fourth reason is a change of access method, which this lab cannot show,
because only one is installed.

```console runnable
$ psql -w -tA -F '|' -c "select amname, count(*) over () as table_access_methods from pg_am where amtype = 't' order by 1"
heap|1
```

The reason is a bit field rather than a list, so a single ALTER TABLE that
changes a type and the persistence at once reports the sum. Reading it as a
number and testing the bits is the only way to say what the rewrite was for.

Finally, the ordering of the two events, which matters when both are in use.

```console runnable
$ psql -w -q -c "create event trigger eg_e9 on ddl_command_end execute function eg_n()" && psql -w -c "alter table eg_t5 alter column id type bigint" 2>&1
NOTICE:  a rewrite of eg_t5 because 4
NOTICE:  ALTER TABLE at ddl_command_end saw 1 rows
ALTER TABLE
```

The rewrite notice comes first and the end notice second, so a body on the
rewrite event sees the table before the new copy is finished and a body on the
end event sees the schema as it will be. Writing to a log from both is fine;
expecting the end event to tell you a rewrite happened is not, because nothing
in its row says so.

## In extension

The ninth column of the first function is a boolean saying whether the command
was run by an extension's installation script. Creating one reports a single
row.

```console runnable
$ psql -w -q -c "drop event trigger eg_e9" && psql -w -q -c "drop event trigger eg_r1" && psql -w -q -c "create event trigger eg_x1 on ddl_command_end execute function eg_cols()" && psql -w -c "create extension unaccent" 2>&1
NOTICE:  tag=CREATE EXTENSION class=pg_extension type=extension schema=none identity=unaccent subid=0 in_extension=f
CREATE EXTENSION
```

The row is the extension itself, and in extension is false, because the CREATE
EXTENSION statement is the user's command rather than the script's. What the
script created is not reported at all, and the count below is the number of
objects it in fact added.

```console runnable
$ psql -w -tA -c "select count(*) as objects_the_extension_owns from pg_depend d join pg_extension e on e.oid = d.refobjid where d.refclassid = 'pg_extension'::regclass and d.deptype = 'e' and e.extname = 'unaccent'"
6
```

Six objects, one row. So the flag is not a way to find out what an extension
installed: it exists so that a guard can let an extension's own script through
while refusing the same command from a person, and the module on [[extensions]]
is where the script itself is read.

The drop is the other way round, and worth seeing because the sql drop event
does report all of it.

```console runnable
$ psql -w -q -c "drop event trigger eg_x1" && psql -w -q -c "create event trigger eg_x2 on sql_drop execute function eg_dropn()" && psql -w -c "drop extension unaccent" 2>&1
NOTICE:  DROP EXTENSION dropped 7 objects, 1 of them named by the statement
DROP EXTENSION
```

Seven objects, one of them named by the statement. That asymmetry is the one to
remember: the end event tells you an extension was installed, and the drop event
tells you exactly what went away.

```console runnable
$ psql -w -q -c "drop event trigger eg_x2" && psql -w -tA -c "select count(*) as event_triggers_left from pg_event_trigger"
0
```

Nothing of mine is left attached to the database.

## The same job in MySQL

MySQL has no trigger on a schema change, which the lesson before this one
established, so there is no function to read either. What it has instead is the
binary log, which records the statement text.

```console runnable
$ mysql learner -e "select @@log_bin as log_bin, @@binlog_format as fmt"
log_bin	fmt
1	ROW
```

Logging is on and the format is row based, which applies to data changes; a
schema change is written to the same log as the statement itself, in text, and
reading it means reading the log with a separate program rather than querying
anything. There is no row per object and no object identity: there is the
statement the client sent, which is the thing Postgres deliberately does not
give you from SQL.

Without a trigger, the only way to say what changed is to look before and after.

```console runnable
$ mysql learner -e "create table eg_t9 (id int primary key, name text)" && mysql learner -e "select count(*) as columns_before from information_schema.columns where table_schema = 'learner' and table_name = 'eg_t9'"
columns_before
2
```

```console runnable
$ mysql learner -e "alter table eg_t9 add column note text" && mysql learner -e "select count(*) as columns_after from information_schema.columns where table_schema = 'learner' and table_name = 'eg_t9'"
columns_after
3
```

Two columns, then three. That subtraction is the whole technique: a monitoring
job reads the information schema on a schedule and compares, which detects a
change long after it happened and cannot say who made it.

The table itself carries a creation time and nothing useful about alterations.

```console runnable
$ mysql learner -e "select table_name, create_time is not null as has_create_time, update_time is null as no_update_time from information_schema.tables where table_schema = 'learner' and table_name = 'eg_t9'"
TABLE_NAME	has_create_time	no_update_time
eg_t9	1	1
```

The create time exists and the update time is null, and for an InnoDB table the
update time is about data rather than about the schema, so it is not the column
to watch.

The structured description MySQL does give you is the whole definition, printed
back.

```console runnable
$ mysql learner -e "show create table eg_t9"
Table	Create Table
eg_t9	CREATE TABLE `eg_t9` (\n  `id` int NOT NULL,\n  `name` text,\n  `note` text,\n  PRIMARY KEY (`id`)\n) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci
```

Which is a string to diff against the string you stored last week. And the count
of triggers for something other than the three data events is still zero.

```console runnable
$ mysql learner -e "select count(*) as ddl_triggers from information_schema.triggers where event_manipulation not in ('INSERT', 'UPDATE', 'DELETE')" && mysql learner -e "drop table eg_t9"
ddl_triggers
0
```

## And in SQLite

SQLite keeps the schema as the text of the statements that created it, in a
table you can query, and it keeps a counter that says the schema changed.

```console runnable
$ sqlite3 eg.db "create table eg_t (id integer primary key, name text); create index eg_i on eg_t (name)" && sqlite3 -table eg.db "select type, name, tbl_name from sqlite_schema order by name"
+-------+------+----------+
| type  | name | tbl_name |
+-------+------+----------+
| index | eg_i | eg_t     |
| table | eg_t | eg_t     |
+-------+------+----------+
```

Two rows for the table and its index, each with the type and the name. Nothing
here says when, or by whom, because a database is a file and there is nobody to
record.

The counter is a single integer in the file header.

```console runnable
$ sqlite3 eg.db "pragma schema_version"
2
```

Add a column and the stored text changes.

```console runnable
$ sqlite3 eg.db "alter table eg_t add column note text" && sqlite3 -table eg.db "select sql from sqlite_schema where name = 'eg_t'"
+------------------------------------------------------------------+
|                               sql                                |
+------------------------------------------------------------------+
| CREATE TABLE eg_t (id integer primary key, name text, note text) |
+------------------------------------------------------------------+
```

The statement text stored for the table is the original CREATE TABLE with the
new column appended, which is SQLite rewriting the text rather than keeping a
history of alterations. There is no record anywhere of the ALTER that produced
it.

And the counter moved.

```console runnable
$ sqlite3 eg.db "pragma schema_version"
3
```

So an application can tell that the schema changed since it last looked, by
comparing one integer, and that is the whole of what SQLite reports: that
something changed, never what. The column list is still available the usual way.

```console runnable
$ sqlite3 -table eg.db "pragma table_info(eg_t)"
+-----+------+---------+---------+------------+----+
| cid | name |  type   | notnull | dflt_value | pk |
+-----+------+---------+---------+------------+----+
| 0   | id   | INTEGER | 0       |            | 1  |
| 1   | name | TEXT    | 0       |            | 0  |
| 2   | note | TEXT    | 0       |            | 0  |
+-----+------+---------+---------+------------+----+
```

Which is the comparison in three lines. Postgres describes the change as rows in
a function while the command is running. MySQL keeps the statement text in a log
you read with another program. SQLite keeps the current text and a counter, and
leaves the diff to you.

## What to remember

The four functions take no arguments and read the command the server is in the
middle of running, so each one belongs to one event and calling it anywhere else
is an error rather than an empty answer.

The ddl commands function returns one row per object the command created or
altered, not one row per statement, so a table with a serial column and a unique
constraint produces five rows and a log that keeps one row per statement keeps
the wrong one.

The command tag in a row is the tag of the sub command that produced the object,
which is why CREATE TABLE AS and SELECT INTO both appear under tags of their own
while the client sees SELECT.

A grant reports a row with every object column null, so privilege changes cannot
be audited through this function.

The end event sees nothing for a drop and the start event sees nothing at all,
which is why the sql drop event exists and why a guard that must refuse a
command before it runs has only the tag to work with.

The dropped objects function reports every object the server removed, and the
original flag marks the one the statement named while normal marks the ones a
cascade would mention, so a log that ignores those two booleans records the
server's bookkeeping.

An sql drop event with zero objects does not exist, so a drop that found nothing
to drop leaves no trace at all.

The two rewrite functions give the table and a reason that is a bit field, and
the same ALTER TABLE ADD COLUMN rewrites the table or does not depending on
whether its default is volatile, which is the one place the server will say so.

A VACUUM FULL and a CLUSTER rewrite a table and fire no event trigger, because
neither is a data definition command.

The in extension flag marks a command run by an extension's script rather than
listing what the script created, so the end event says an extension was
installed and the drop event says what went away.

MySQL keeps the statement text in the binary log and leaves the comparison to a
monitoring job, and SQLite keeps the current schema text and a counter that says
only that something changed.

```quiz
id: ef-q1
question: A CREATE TABLE with a serial primary key and a unique constraint fires one end event trigger. How many rows does the ddl commands function return to it?
options:
  - text: Five, one for each object the server created while carrying out the command
    correct: true
    explain: The reading gives the sequence, the table, the index behind the primary key, the index behind the unique constraint, and an ALTER SEQUENCE that makes the sequence owned by the column. The granularity is the object rather than the statement, which is why a log that keeps one row per statement keeps the wrong one.
  - text: One, because one statement was run
    why: One statement is one call of the function, but the function returns a set, and here the set has five rows.
  - text: Two, the table and the sequence
    why: The two indexes are objects as well, and so is the ALTER SEQUENCE that ties the sequence to the column.
  - text: Four, because the ALTER SEQUENCE is part of the CREATE TABLE
    why: It is part of the same statement and it still arrives as a row of its own, with its own command tag.
```

```quiz
id: ef-q2
question: The same counting body is attached to the start event and to the end event, and one CREATE TABLE is run. What do the two notices say?
options:
  - text: The start event saw no rows and the end event saw one
    correct: true
    explain: At the start of a command nothing has been created yet, so there is nothing for the function to describe. That is the whole difference between the two events, and it is why a guard that has to refuse a command before it runs has only the tag to work with.
  - text: Both saw one row, because the command is the same command
    why: The function reads what the command has done so far, and at the start event the answer is nothing.
  - text: The start event refused the call with an error
    why: The function is allowed in both events. It returns an empty set at the start rather than refusing.
  - text: The start event saw one row and the end event saw none
    why: That is the wrong way round. The end event is the one with something to report.
```

```quiz
id: ef-q3
question: A GRANT fires an end event trigger. What does its row look like?
options:
  - text: The object type is TABLE in capitals and every object column is null
    correct: true
    explain: A grant can name many objects and many roles, and the function does not break it apart. The capitalised type and the null class, schema, identity and subid are the tell that this row came from a different part of the server, and the practical consequence is that privilege changes cannot be audited through this function.
  - text: One row per object named in the statement, with its identity
    why: A grant reports a single row with no object in it at all.
  - text: One row per role the privilege was granted to
    why: The roles are not reported either. The row says only that a grant happened.
  - text: Nothing, because a grant is not a schema change
    why: It fires, and it produces a row. The row is simply empty of objects.
```

```quiz
id: ef-q4
question: What can a PL/pgSQL body do with the command column of the ddl commands function?
options:
  - text: Nothing that prints it, because the type has no output function
    correct: true
    explain: Raising a notice with it fails with a message saying a value of that type cannot be displayed. The column exists for C code, which can expand it into the pieces of the command, so a procedural body ignores it and reads the catalogue when it needs more than the identity.
  - text: Cast it to text to get the statement the client sent
    why: There is no cast to text. The statement text is not available from this function at all.
  - text: Compare it against another command to see whether they are the same
    why: Without an output function there is no equality operator to use either.
  - text: Read its fields with dot notation, like a composite type
    why: It is a pseudo type rather than a composite, and its contents are reachable only from C.
```

```quiz
id: ef-q5
question: Dropping one table with a primary key and a text column reports eight objects to an sql drop trigger. Which of them has the original flag set?
options:
  - text: Exactly one, the table, because that is the object the statement named
    correct: true
    explain: Original marks the object the statement was about. Normal marks an object dropped because it depended on that one in the way a cascade notice reports. The indexes, the constraints, the toast table and the two types are neither, because the server made them with the table and removes them with it.
  - text: All eight, because the statement caused all eight to be dropped
    why: Causing a drop is not the same as being named by it, which is the distinction the two booleans exist to draw.
  - text: The table and its primary key index, as the two things the statement mentions
    why: The statement mentions neither index. It names the table.
  - text: None, because original is only set for a DROP CASCADE
    why: It is the other way round. Original is the named object, and cascade is what sets the normal flag on the others.
```

```quiz
id: ef-q6
question: An sql drop trigger is attached, and a DROP TABLE IF EXISTS is run against a table that does not exist. What does the trigger do?
options:
  - text: Nothing, because the event fires only when something was actually removed
    correct: true
    explain: The counting body prints no notice at all, which settles it, and there is no such thing as an sql drop event with zero objects. The skipping notice in the output is the server's own. A log built on this event therefore has no row for a drop that found nothing.
  - text: It fires with zero rows, and a counting body prints zero
    why: The counting body printed nothing, so the function was never called.
  - text: It fires with one row whose original flag is false
    why: There is no object to report, so there is no row and no call.
  - text: It raises an error, because the object could not be resolved
    why: The statement succeeds with a notice from the server, and the trigger simply does not run.
```

```quiz
id: ef-q7
question: Two ALTER TABLE ADD COLUMN statements run against a table with rows in it, one with a default of random and one with a default of seven. What does a table rewrite trigger report?
options:
  - text: A rewrite with reason two for the volatile default, and nothing at all for the constant one
    correct: true
    explain: A column added with a volatile default has to be written into every existing row, so the table is rewritten and the reason column says two. A constant default is stored in the catalogue and needs no rewrite, so the event never fires. The same statement shape either rewrites the table or does not, and this event is the only place the server says which.
  - text: A rewrite with reason two for both, because both add a column
    why: Adding a column with a constant default does not touch the existing rows at all.
  - text: Nothing for either, because adding a column never rewrites a table
    why: A volatile default does rewrite it, which is exactly the case the reading shows.
  - text: A rewrite with reason four for the volatile default
    why: Four is the reason for a column rewrite, which is what changing a type gives. A default value is reason two.
```

```quiz
id: ef-q8
question: A body that calls the dropped objects function is attached to the end event by mistake. What happens on the next schema change?
options:
  - text: The command fails with an error saying the function may only be called in an sql drop trigger
    correct: true
    explain: The message arrives inside the body, with a context line naming the function and the line, and it aborts the command that fired the trigger. So the mistake does not produce a quiet log with missing rows; it stops every schema change in the database until the trigger is dropped or the event trigger setting is turned off.
  - text: The function returns an empty set and the log simply gets no rows
    why: Only the ddl commands function returns an empty set in the wrong place. This one refuses.
  - text: The trigger is skipped and the command succeeds
    why: An error in an event trigger body is an error in the command. Nothing is skipped.
  - text: The server refuses to create such a trigger in the first place
    why: Creation succeeds, because the pairing is checked when the function runs rather than when the trigger is made.
```

```quiz
id: ef-q9
question: A table is renamed and an end event trigger reads the row. What name does the identity column hold?
options:
  - text: The new name, and there is no way to get the old one from this event
    correct: true
    explain: By the time the end event fires the rename has happened, and the row describes the object as it now is. The start event is the only place the command has not run yet, and there the function returns no rows at all, so a log that must record the old name has to read the catalogue itself at the start event.
  - text: The old name, because that is what the statement said
    why: The function describes the object after the command, not the text of the statement.
  - text: Both, in the identity and the object name columns
    why: The bare name column is not in this function at all, and the identity holds one name.
  - text: Neither, because a rename does not create or alter an object
    why: It reports one row with the tag ALTER TABLE and the table as its object.
```

```task
id: p-ef-read
title: "What the command touched, and how many rows that is"
folder: /home/learner/lab/ef-read
timeout: 300
setup: |
  mkdir -p /home/learner/lab/ef-read
  rm -f /home/learner/lab/ef-read/functions.txt /home/learner/lab/ef-read/columns.txt /home/learner/lab/ef-read/counts.txt /home/learner/lab/ef-read/nothing.txt
goal: |
  Read the change itself rather than the tag, and find out how many rows one
  statement produces.

  1. `functions.txt` -- the catalogue row of each of the four support functions,
     and the refusal each one gives when called outside its own event, with the
     four statuses
  2. `columns.txt` -- the body that prints every readable column, the catalogue
     row of the trigger, and the rows a CREATE TABLE with a primary key and an
     ALTER TABLE that adds a column produce
  3. `counts.txt` -- the five rows one table with a serial column and a unique
     constraint produces, the one row two subcommands produce, the name a rename
     reports, the two tags of the two spellings of the same job, and the row a
     GRANT produces
  4. `nothing.txt` -- the counting body attached to both the start and the end
     event with what each saw for a create and for a drop, the one column that
     cannot be printed at all, and no event trigger left behind
hints:
  - 'Three of the columns can be null, so wrap them in coalesce before concatenating them into a notice, or a single null erases the whole message.'
  - 'The function returns one row per object the server created or altered, not one per statement, so capture every notice rather than the first.'
  - 'Attach the same counting function to the start event and to the end event at once, and one command then fires both so the two readings sit side by side.'
  - 'The command column has no output function at all, so printing it is an error rather than an empty string.'
solution: |
  cd /home/learner/lab/ef-read
  rm -f functions.txt columns.txt counts.txt nothing.txt
  psql -w -q -c "set event_triggers = off" -c "do \$do\$ declare r record; begin for r in select evtname from pg_event_trigger where evtname like 'ga#_%' escape '#' loop execute format('drop event trigger %I', r.evtname); end loop; end \$do\$" 2>/dev/null
  psql -w -q -c "drop table if exists ga_t1, ga_t2, ga_t3, ga_t4 cascade" 2>/dev/null
  psql -w -q -c "drop function if exists ga_cols(), ga_n(), ga_cmd() cascade" 2>/dev/null
  cat > ga1.sql <<'GA1'
  create function ga_cols() returns event_trigger language plpgsql as $$
  declare r record;
  begin
    for r in select * from pg_event_trigger_ddl_commands() loop
      raise notice 'tag=% class=% type=% schema=% identity=% subid=% ext=%',
        r.command_tag, coalesce(r.classid::regclass::text, 'none'), r.object_type,
        coalesce(r.schema_name, 'none'), coalesce(r.object_identity, 'none'),
        coalesce(r.objsubid::text, 'none'), r.in_extension;
    end loop;
  end;
  $$;

  create function ga_n() returns event_trigger language plpgsql as $$
  declare n int;
  begin
    select count(*) into n from pg_event_trigger_ddl_commands();
    raise notice '% at % saw % rows', tg_tag, tg_event, n;
  end;
  $$;

  create function ga_cmd() returns event_trigger language plpgsql as $$
  declare r record;
  begin
    for r in select * from pg_event_trigger_ddl_commands() loop
      raise notice 'the command column holds %', r.command;
    end loop;
  end;
  $$;
  GA1
  psql -w -q -f ga1.sql
  echo "the four functions:" > functions.txt
  psql -w -tA -F '|' -c "select proname, proretset, prorettype::regtype::text, pronargs, provolatile from pg_proc where pronamespace = 'pg_catalog'::regnamespace and proname like 'pg#_event#_trigger%' escape '#' order by 1" >> functions.txt
  echo "and the event each one belongs to:" >> functions.txt
  psql -w -c "select * from pg_event_trigger_ddl_commands()" >> functions.txt 2>&1; echo "exit $?" >> functions.txt
  psql -w -c "select * from pg_event_trigger_dropped_objects()" >> functions.txt 2>&1; echo "exit $?" >> functions.txt
  psql -w -c "select pg_event_trigger_table_rewrite_oid()" >> functions.txt 2>&1; echo "exit $?" >> functions.txt
  psql -w -c "select pg_event_trigger_table_rewrite_reason()" >> functions.txt 2>&1; echo "exit $?" >> functions.txt
  echo "the body that prints every readable column:" > columns.txt
  sed -n '1,11p' ga1.sql >> columns.txt
  psql -w -q -c "create event trigger ga_e1 on ddl_command_end execute function ga_cols()"
  psql -w -tA -F '|' -c "select evtname, evtevent, evtfoid::regprocedure::text, evtenabled from pg_event_trigger where evtname = 'ga_e1'" >> columns.txt
  echo "a table, and then one more column on it:" >> columns.txt
  psql -w -c "create table ga_t1 (id int primary key, name text)" >> columns.txt 2>&1
  psql -w -c "alter table ga_t1 add column note text" >> columns.txt 2>&1
  echo "one statement, five objects:" > counts.txt
  psql -w -c "create table ga_t2 (id serial primary key, tag text unique)" >> counts.txt 2>&1
  echo "two subcommands, one object:" >> counts.txt
  psql -w -c "alter table ga_t2 add column a int, add column b int" >> counts.txt 2>&1
  echo "and the name a rename reports:" >> counts.txt
  psql -w -c "alter table ga_t2 rename to ga_t3" >> counts.txt 2>&1
  echo "the two spellings of one job:" >> counts.txt
  psql -w -c "create table ga_t4 as select 1 as id" >> counts.txt 2>&1
  psql -w -c "select 1 as id into ga_t2" >> counts.txt 2>&1
  echo "and a grant:" >> counts.txt
  psql -w -c "grant select on ga_t1 to public" >> counts.txt 2>&1
  echo "the same body at both ends of one command:" > nothing.txt
  sed -n '13,19p' ga1.sql >> nothing.txt
  psql -w -q -c "drop event trigger ga_e1"
  psql -w -q -c "create event trigger ga_e2 on ddl_command_start execute function ga_n()"
  psql -w -q -c "create event trigger ga_e3 on ddl_command_end execute function ga_n()"
  psql -w -tA -F '|' -c "select evtname, evtevent from pg_event_trigger where evtname like 'ga#_%' escape '#' order by 1" >> nothing.txt
  psql -w -c "create table ga_t5 (id int)" >> nothing.txt 2>&1
  echo "and a drop, which neither of them can describe:" >> nothing.txt
  psql -w -c "drop table ga_t5" >> nothing.txt 2>&1
  echo "the one column that cannot be printed at all:" >> nothing.txt
  psql -w -q -c "drop event trigger ga_e2"
  psql -w -q -c "drop event trigger ga_e3"
  psql -w -q -c "create event trigger ga_e4 on ddl_command_end execute function ga_cmd()"
  psql -w -c "create table ga_t5 (id int)" >> nothing.txt 2>&1; echo "exit $?" >> nothing.txt
  psql -w -q -c "drop event trigger ga_e4"
  psql -w -tA -c "select count(*) as event_triggers_at_the_end from pg_event_trigger" >> nothing.txt
  psql -w -q -c "drop table if exists ga_t1, ga_t2, ga_t3, ga_t4 cascade" 2>/dev/null
  psql -w -q -c "drop function if exists ga_cols(), ga_n(), ga_cmd() cascade" 2>/dev/null
checks:
  - name: "the four functions and their four refusals"
    run: cd /home/learner/lab/ef-read && test -s functions.txt && cat functions.txt
    expect: |
      the four functions:
      pg_event_trigger_ddl_commands|t|record|0|s
      pg_event_trigger_dropped_objects|t|record|0|s
      pg_event_trigger_table_rewrite_oid|f|oid|0|s
      pg_event_trigger_table_rewrite_reason|f|integer|0|s
      and the event each one belongs to:
      ERROR:  pg_event_trigger_ddl_commands() can only be called in an event trigger function
      exit 1
      ERROR:  pg_event_trigger_dropped_objects() can only be called in a sql_drop event trigger function
      exit 1
      ERROR:  pg_event_trigger_table_rewrite_oid() can only be called in a table_rewrite event trigger function
      exit 1
      ERROR:  pg_event_trigger_table_rewrite_reason() can only be called in a table_rewrite event trigger function
      exit 1
  - name: "every column of two commands"
    run: cd /home/learner/lab/ef-read && test -s columns.txt && cat columns.txt
    expect: |
      the body that prints every readable column:
      create function ga_cols() returns event_trigger language plpgsql as $$
      declare r record;
      begin
        for r in select * from pg_event_trigger_ddl_commands() loop
          raise notice 'tag=% class=% type=% schema=% identity=% subid=% ext=%',
            r.command_tag, coalesce(r.classid::regclass::text, 'none'), r.object_type,
            coalesce(r.schema_name, 'none'), coalesce(r.object_identity, 'none'),
            coalesce(r.objsubid::text, 'none'), r.in_extension;
        end loop;
      end;
      $$;
      ga_e1|ddl_command_end|ga_cols()|O
      a table, and then one more column on it:
      NOTICE:  tag=CREATE TABLE class=pg_class type=table schema=public identity=public.ga_t1 subid=0 ext=f
      NOTICE:  tag=CREATE INDEX class=pg_class type=index schema=public identity=public.ga_t1_pkey subid=0 ext=f
      CREATE TABLE
      NOTICE:  tag=ALTER TABLE class=pg_class type=table schema=public identity=public.ga_t1 subid=0 ext=f
      ALTER TABLE
  - name: "how many rows each statement produces"
    run: cd /home/learner/lab/ef-read && test -s counts.txt && cat counts.txt
    expect: |
      one statement, five objects:
      NOTICE:  tag=CREATE SEQUENCE class=pg_class type=sequence schema=public identity=public.ga_t2_id_seq subid=0 ext=f
      NOTICE:  tag=CREATE TABLE class=pg_class type=table schema=public identity=public.ga_t2 subid=0 ext=f
      NOTICE:  tag=CREATE INDEX class=pg_class type=index schema=public identity=public.ga_t2_pkey subid=0 ext=f
      NOTICE:  tag=CREATE INDEX class=pg_class type=index schema=public identity=public.ga_t2_tag_key subid=0 ext=f
      NOTICE:  tag=ALTER SEQUENCE class=pg_class type=sequence schema=public identity=public.ga_t2_id_seq subid=0 ext=f
      CREATE TABLE
      two subcommands, one object:
      NOTICE:  tag=ALTER TABLE class=pg_class type=table schema=public identity=public.ga_t2 subid=0 ext=f
      ALTER TABLE
      and the name a rename reports:
      NOTICE:  tag=ALTER TABLE class=pg_class type=table schema=public identity=public.ga_t3 subid=0 ext=f
      ALTER TABLE
      the two spellings of one job:
      NOTICE:  tag=CREATE TABLE AS class=pg_class type=table schema=public identity=public.ga_t4 subid=0 ext=f
      SELECT 1
      NOTICE:  tag=SELECT INTO class=pg_class type=table schema=public identity=public.ga_t2 subid=0 ext=f
      SELECT 1
      and a grant:
      NOTICE:  tag=GRANT class=none type=TABLE schema=none identity=none subid=none ext=f
      GRANT
  - name: "what neither event can describe"
    run: cd /home/learner/lab/ef-read && test -s nothing.txt && cat nothing.txt
    expect: |
      the same body at both ends of one command:
      create function ga_n() returns event_trigger language plpgsql as $$
      declare n int;
      begin
        select count(*) into n from pg_event_trigger_ddl_commands();
        raise notice '% at % saw % rows', tg_tag, tg_event, n;
      end;
      $$;
      ga_e2|ddl_command_start
      ga_e3|ddl_command_end
      NOTICE:  CREATE TABLE at ddl_command_start saw 0 rows
      NOTICE:  CREATE TABLE at ddl_command_end saw 1 rows
      CREATE TABLE
      and a drop, which neither of them can describe:
      NOTICE:  DROP TABLE at ddl_command_start saw 0 rows
      NOTICE:  DROP TABLE at ddl_command_end saw 0 rows
      DROP TABLE
      the one column that cannot be printed at all:
      ERROR:  cannot display a value of type pg_ddl_command
      CONTEXT:  PL/pgSQL function ga_cmd() line 5 at RAISE
      exit 1
      0
```

```task
id: p-ef-drop
title: "What a drop removed, and which object was named"
folder: /home/learner/lab/ef-drop
timeout: 300
setup: |
  mkdir -p /home/learner/lab/ef-drop
  rm -f /home/learner/lab/ef-drop/dropped.txt /home/learner/lab/ef-drop/flags.txt /home/learner/lab/ef-drop/counts.txt /home/learner/lab/ef-drop/address.txt
goal: |
  Read the objects a drop removed, tell the one the statement named from the
  rest, and resolve it again afterwards.

  1. `dropped.txt` -- the body that prints every column, the catalogue row of the
     trigger, and the rows one index, one column and one whole table produce
  2. `flags.txt` -- the two flags a cascade sets, the three rows a temporary table
     produces, and what a drop that drops nothing produces
  3. `counts.txt` -- the counting body, the objects one table and one table with a
     view on it report with the count named by the statement, the same drop that
     drops nothing counted, and the refusal the same function meets in the end
     event with its status
  4. `address.txt` -- the two arrays the drop event hands over for the named
     object, the three functions that turn numbers into names and back, and no
     event trigger left behind
hints:
  - 'Order the rows inside the body and mask the digits of the toast names, because neither the order nor the generated numbers are the same twice.'
  - 'Original marks the object the statement named and normal marks one a cascade would mention, so print both booleans for every row.'
  - 'An sql drop event with zero objects does not exist, so a counting body proves whether the trigger ran at all for a drop that found nothing.'
  - 'Pass the catalogue, the object and zero to the identifying function, and a column number instead of zero to describe one column.'
solution: |
  cd /home/learner/lab/ef-drop
  rm -f dropped.txt flags.txt counts.txt address.txt
  psql -w -q -c "set event_triggers = off" -c "do \$do\$ declare r record; begin for r in select evtname from pg_event_trigger where evtname like 'gb#_%' escape '#' loop execute format('drop event trigger %I', r.evtname); end loop; end \$do\$" 2>/dev/null
  psql -w -q -c "drop view if exists gb_v1 cascade" 2>/dev/null
  psql -w -q -c "drop table if exists gb_t1, gb_t2 cascade" 2>/dev/null
  psql -w -q -c "drop schema if exists gb_s1 cascade" 2>/dev/null
  psql -w -q -c "drop function if exists gb_drops(), gb_dropn(), gb_names(), gb_wrong() cascade" 2>/dev/null
  cat > gb1.sql <<'GB1'
  create function gb_drops() returns event_trigger language plpgsql as $$
  declare r record;
  begin
    for r in select * from pg_event_trigger_dropped_objects()
             order by object_type, object_identity loop
      raise notice 'type=% class=% original=% normal=% temp=% subid=% identity=%',
        r.object_type, r.classid::regclass, r.original, r.normal, r.is_temporary,
        r.objsubid, regexp_replace(coalesce(r.object_identity, 'none'), '[0-9][0-9][0-9]+', 'N');
    end loop;
  end;
  $$;

  create function gb_dropn() returns event_trigger language plpgsql as $$
  declare n int;
  declare o int;
  begin
    select count(*) into n from pg_event_trigger_dropped_objects();
    select count(*) into o from pg_event_trigger_dropped_objects() where original;
    raise notice '% dropped % objects, % of them named by the statement', tg_tag, n, o;
  end;
  $$;

  create function gb_names() returns event_trigger language plpgsql as $$
  declare r record;
  begin
    for r in select * from pg_event_trigger_dropped_objects() where original loop
      raise notice 'name=% identity=% names=% args=%',
        coalesce(r.object_name, 'none'), r.object_identity, r.address_names, r.address_args;
    end loop;
  end;
  $$;

  create function gb_wrong() returns event_trigger language plpgsql as $$
  declare n int;
  begin
    select count(*) into n from pg_event_trigger_dropped_objects();
    raise notice 'dropped rows %', n;
  end;
  $$;
  GB1
  psql -w -q -f gb1.sql
  psql -w -q -c "create table gb_t1 (id int primary key, name text)"
  psql -w -q -c "create index gb_i1 on gb_t1 (name)"
  echo "the body that prints every column:" > dropped.txt
  sed -n '1,11p' gb1.sql >> dropped.txt
  psql -w -q -c "create event trigger gb_d1 on sql_drop execute function gb_drops()"
  psql -w -tA -F '|' -c "select evtname, evtevent, evtenabled from pg_event_trigger where evtname = 'gb_d1'" >> dropped.txt
  echo "one index:" >> dropped.txt
  psql -w -c "drop index gb_i1" >> dropped.txt 2>&1
  echo "one column:" >> dropped.txt
  psql -w -c "alter table gb_t1 drop column name" >> dropped.txt 2>&1
  echo "and one whole table:" >> dropped.txt
  psql -w -q -c "create table gb_t2 (id int primary key, name text)"
  psql -w -c "drop table gb_t2" >> dropped.txt 2>&1
  echo "a cascade:" > flags.txt
  psql -w -q -c "create schema gb_s1"
  psql -w -q -c "create table gb_s1.gb_t2 (id int)"
  psql -w -c "drop schema gb_s1 cascade" >> flags.txt 2>&1
  echo "a temporary table:" >> flags.txt
  psql -w -c "create temp table gb_tmp (id int)" -c "drop table gb_tmp" >> flags.txt 2>&1
  echo "and a drop that drops nothing:" >> flags.txt
  psql -w -c "drop table if exists gb_nosuch" >> flags.txt 2>&1
  echo "the counting body:" > counts.txt
  sed -n '13,21p' gb1.sql >> counts.txt
  psql -w -q -c "drop event trigger gb_d1"
  psql -w -q -c "create event trigger gb_d2 on sql_drop execute function gb_dropn()"
  echo "one table:" >> counts.txt
  psql -w -q -c "create table gb_t2 (id int primary key, name text)"
  psql -w -c "drop table gb_t2" >> counts.txt 2>&1
  echo "and one table with a view on it:" >> counts.txt
  psql -w -q -c "create table gb_t2 (id int primary key)"
  psql -w -q -c "create view gb_v1 as select id from gb_t2"
  psql -w -c "drop table gb_t2 cascade" >> counts.txt 2>&1
  echo "the same drop that drops nothing, counted:" >> counts.txt
  psql -w -c "drop table if exists gb_nosuch" >> counts.txt 2>&1
  echo "and the wrong function in the wrong event:" >> counts.txt
  psql -w -q -c "drop event trigger gb_d2"
  psql -w -q -c "create event trigger gb_d3 on ddl_command_end execute function gb_wrong()"
  psql -w -c "create table gb_t2 (id int)" >> counts.txt 2>&1; echo "exit $?" >> counts.txt
  psql -w -q -c "drop event trigger gb_d3"
  echo "the two arrays the drop event hands over:" > address.txt
  sed -n '23,31p' gb1.sql >> address.txt
  psql -w -q -c "create event trigger gb_d4 on sql_drop execute function gb_names()"
  psql -w -q -c "create table gb_t2 (id int)"
  psql -w -c "drop table gb_t2" >> address.txt 2>&1
  psql -w -q -c "drop event trigger gb_d4"
  echo "and the three functions that name an object:" >> address.txt
  psql -w -tA -F '|' -c "select type, schema, name, identity from pg_identify_object('pg_class'::regclass, 'gb_t1'::regclass, 0)" >> address.txt
  psql -w -tA -F '|' -c "select type, schema, name, identity from pg_identify_object('pg_class'::regclass, 'gb_t1'::regclass, 1)" >> address.txt
  psql -w -tA -F '|' -c "select * from pg_identify_object_as_address('pg_class'::regclass, 'gb_t1'::regclass, 0)" >> address.txt
  psql -w -tA -F '|' -c "select classid::regclass::text as class, objid = 'gb_t1'::regclass as the_same_table, objsubid from pg_get_object_address('table', '{public,gb_t1}', '{}')" >> address.txt
  psql -w -tA -c "select count(*) as event_triggers_at_the_end from pg_event_trigger" >> address.txt
  psql -w -q -c "drop view if exists gb_v1 cascade" 2>/dev/null
  psql -w -q -c "drop table if exists gb_t1, gb_t2 cascade" 2>/dev/null
  psql -w -q -c "drop function if exists gb_drops(), gb_dropn(), gb_names(), gb_wrong() cascade" 2>/dev/null
checks:
  - name: "every column of three drops"
    run: cd /home/learner/lab/ef-drop && test -s dropped.txt && cat dropped.txt
    expect: |
      the body that prints every column:
      create function gb_drops() returns event_trigger language plpgsql as $$
      declare r record;
      begin
        for r in select * from pg_event_trigger_dropped_objects()
                 order by object_type, object_identity loop
          raise notice 'type=% class=% original=% normal=% temp=% subid=% identity=%',
            r.object_type, r.classid::regclass, r.original, r.normal, r.is_temporary,
            r.objsubid, regexp_replace(coalesce(r.object_identity, 'none'), '[0-9][0-9][0-9]+', 'N');
        end loop;
      end;
      $$;
      gb_d1|sql_drop|O
      one index:
      NOTICE:  type=index class=pg_class original=t normal=f temp=f subid=0 identity=public.gb_i1
      DROP INDEX
      one column:
      NOTICE:  type=table column class=pg_class original=t normal=f temp=f subid=2 identity=public.gb_t1.name
      ALTER TABLE
      and one whole table:
      NOTICE:  type=index class=pg_class original=f normal=f temp=f subid=0 identity=pg_toast.pg_toast_N_index
      NOTICE:  type=index class=pg_class original=f normal=f temp=f subid=0 identity=public.gb_t2_pkey
      NOTICE:  type=table class=pg_class original=t normal=f temp=f subid=0 identity=public.gb_t2
      NOTICE:  type=table constraint class=pg_constraint original=f normal=f temp=f subid=0 identity=gb_t2_id_not_null on public.gb_t2
      NOTICE:  type=table constraint class=pg_constraint original=f normal=f temp=f subid=0 identity=gb_t2_pkey on public.gb_t2
      NOTICE:  type=toast table class=pg_class original=f normal=f temp=f subid=0 identity=pg_toast.pg_toast_N
      NOTICE:  type=type class=pg_type original=f normal=f temp=f subid=0 identity=public.gb_t2
      NOTICE:  type=type class=pg_type original=f normal=f temp=f subid=0 identity=public.gb_t2[]
      DROP TABLE
  - name: "the cascade, the temporary table and the drop of nothing"
    run: cd /home/learner/lab/ef-drop && test -s flags.txt && cat flags.txt
    expect: |
      a cascade:
      NOTICE:  drop cascades to table gb_s1.gb_t2
      NOTICE:  type=schema class=pg_namespace original=t normal=f temp=f subid=0 identity=gb_s1
      NOTICE:  type=table class=pg_class original=f normal=t temp=f subid=0 identity=gb_s1.gb_t2
      NOTICE:  type=type class=pg_type original=f normal=f temp=f subid=0 identity=gb_s1.gb_t2
      NOTICE:  type=type class=pg_type original=f normal=f temp=f subid=0 identity=gb_s1.gb_t2[]
      DROP SCHEMA
      a temporary table:
      CREATE TABLE
      NOTICE:  type=table class=pg_class original=t normal=f temp=t subid=0 identity=pg_temp.gb_tmp
      NOTICE:  type=type class=pg_type original=f normal=f temp=t subid=0 identity=pg_temp.gb_tmp
      NOTICE:  type=type class=pg_type original=f normal=f temp=t subid=0 identity=pg_temp.gb_tmp[]
      DROP TABLE
      and a drop that drops nothing:
      NOTICE:  table "gb_nosuch" does not exist, skipping
      DROP TABLE
  - name: "how many objects, and which one was named"
    run: cd /home/learner/lab/ef-drop && test -s counts.txt && cat counts.txt
    expect: |
      the counting body:
      create function gb_dropn() returns event_trigger language plpgsql as $$
      declare n int;
      declare o int;
      begin
        select count(*) into n from pg_event_trigger_dropped_objects();
        select count(*) into o from pg_event_trigger_dropped_objects() where original;
        raise notice '% dropped % objects, % of them named by the statement', tg_tag, n, o;
      end;
      $$;
      one table:
      NOTICE:  DROP TABLE dropped 8 objects, 1 of them named by the statement
      DROP TABLE
      and one table with a view on it:
      NOTICE:  drop cascades to view gb_v1
      NOTICE:  DROP TABLE dropped 10 objects, 1 of them named by the statement
      DROP TABLE
      the same drop that drops nothing, counted:
      NOTICE:  table "gb_nosuch" does not exist, skipping
      DROP TABLE
      and the wrong function in the wrong event:
      ERROR:  pg_event_trigger_dropped_objects() can only be called in a sql_drop event trigger function
      CONTEXT:  SQL statement "select count(*)        from pg_event_trigger_dropped_objects()"
      PL/pgSQL function gb_wrong() line 4 at SQL statement
      exit 1
  - name: "the address of the object, and back again"
    run: cd /home/learner/lab/ef-drop && test -s address.txt && cat address.txt
    expect: |
      the two arrays the drop event hands over:
      create function gb_names() returns event_trigger language plpgsql as $$
      declare r record;
      begin
        for r in select * from pg_event_trigger_dropped_objects() where original loop
          raise notice 'name=% identity=% names=% args=%',
            coalesce(r.object_name, 'none'), r.object_identity, r.address_names, r.address_args;
        end loop;
      end;
      $$;
      NOTICE:  name=gb_t2 identity=public.gb_t2 names={public,gb_t2} args={}
      DROP TABLE
      and the three functions that name an object:
      table|public|gb_t1|public.gb_t1
      table column|public|gb_t1|public.gb_t1.id
      table|{public,gb_t1}|{}
      pg_class|t|0
      0
```

```task
id: p-ef-rewrite
title: "What a rewrite is about, and what the other engines keep"
folder: /home/learner/lab/ef-rewrite
timeout: 300
setup: |
  mkdir -p /home/learner/lab/ef-rewrite
  rm -f /home/learner/lab/ef-rewrite/reasons.txt /home/learner/lab/ef-rewrite/silent.txt /home/learner/lab/ef-rewrite/extension.txt /home/learner/lab/ef-rewrite/other.txt
goal: |
  Read the table a rewrite is about and the reason the server gives, then the
  commands that rewrite a table and say nothing, and the same job in the other two
  engines.

  1. `reasons.txt` -- the body with the two scalar functions, the catalogue row of
     the trigger, the rows in the table, and the reason a column type, a volatile
     default and a change of persistence in both directions each give
  2. `silent.txt` -- the constant default that rewrites nothing, the two commands
     that rewrite a table without being a schema change, the count of table access
     methods on this machine, and the refusal the rewrite function meets in the
     end event with its status
  3. `extension.txt` -- the one row the end event reports for an extension, the
     number of objects the extension in fact owns, what the drop event reports for
     the same extension, and no event trigger left behind
  4. `other.txt` -- what MySQL records, the column count before and after an
     alter, the whole definition printed back, its count of triggers for anything
     but the three data events, and the SQLite schema counter before and after
     with the text it stores
hints:
  - 'Cast the oid the rewrite function returns to regclass, because the bare number is different every time the lab runs.'
  - 'A column added with a constant default needs no rewrite at all, so the trigger stays silent and the only output is the command tag.'
  - 'A VACUUM FULL and a CLUSTER are not data definition commands, so capture their tags to prove no event trigger of any kind sees them.'
  - 'MySQL has no trigger on a schema change, so the comparison is a column count before and against after, and SQLite has only a counter in the file header.'
solution: |
  cd /home/learner/lab/ef-rewrite
  rm -f reasons.txt silent.txt extension.txt other.txt
  psql -w -q -c "set event_triggers = off" -c "do \$do\$ declare r record; begin for r in select evtname from pg_event_trigger where evtname like 'gc#_%' escape '#' loop execute format('drop event trigger %I', r.evtname); end loop; end \$do\$" 2>/dev/null
  psql -w -q -c "drop table if exists gc_t1 cascade" 2>/dev/null
  psql -w -q -c "drop function if exists gc_rw(), gc_rwwrong(), gc_cols(), gc_dropn() cascade" 2>/dev/null
  psql -w -q -c "drop extension if exists unaccent" 2>/dev/null
  mysql learner -e "drop table if exists gc_t9" 2>/dev/null
  cat > gc1.sql <<'GC1'
  create function gc_rw() returns event_trigger language plpgsql as $$
  begin
    raise notice 'a rewrite of % because %',
      pg_event_trigger_table_rewrite_oid()::regclass,
      pg_event_trigger_table_rewrite_reason();
  end;
  $$;

  create function gc_rwwrong() returns event_trigger language plpgsql as $$
  begin
    raise notice 'the table was %', pg_event_trigger_table_rewrite_oid();
  end;
  $$;

  create function gc_cols() returns event_trigger language plpgsql as $$
  declare r record;
  begin
    for r in select * from pg_event_trigger_ddl_commands() loop
      raise notice 'tag=% type=% identity=% ext=%', r.command_tag, r.object_type,
        coalesce(r.object_identity, 'none'), r.in_extension;
    end loop;
  end;
  $$;

  create function gc_dropn() returns event_trigger language plpgsql as $$
  declare n int;
  declare o int;
  begin
    select count(*) into n from pg_event_trigger_dropped_objects();
    select count(*) into o from pg_event_trigger_dropped_objects() where original;
    raise notice '% dropped % objects, % of them named by the statement', tg_tag, n, o;
  end;
  $$;
  GC1
  psql -w -q -f gc1.sql
  psql -w -q -c "create table gc_t1 (id int primary key, name text)"
  psql -w -q -c "insert into gc_t1 select g, 'n' || g from generate_series(1, 5) g"
  echo "the body, and the table it is about:" > reasons.txt
  sed -n '1,7p' gc1.sql >> reasons.txt
  psql -w -q -c "create event trigger gc_r1 on table_rewrite execute function gc_rw()"
  psql -w -tA -F '|' -c "select evtname, evtevent, evtenabled from pg_event_trigger where evtname = 'gc_r1'" >> reasons.txt
  psql -w -tA -c "select count(*) as rows_in_the_table from gc_t1" >> reasons.txt
  echo "a column type:" >> reasons.txt
  psql -w -c "alter table gc_t1 alter column name type varchar(50)" >> reasons.txt 2>&1
  echo "a volatile default:" >> reasons.txt
  psql -w -c "alter table gc_t1 add column r double precision default random()" >> reasons.txt 2>&1
  echo "and where the table is written, both ways:" >> reasons.txt
  psql -w -c "alter table gc_t1 set unlogged" >> reasons.txt 2>&1
  psql -w -c "alter table gc_t1 set logged" >> reasons.txt 2>&1
  echo "a constant default:" > silent.txt
  psql -w -c "alter table gc_t1 add column k int default 7" >> silent.txt 2>&1
  echo "and the two commands that rewrite a table without being a schema change:" >> silent.txt
  psql -w -c "vacuum full gc_t1" >> silent.txt 2>&1
  psql -w -c "cluster gc_t1 using gc_t1_pkey" >> silent.txt 2>&1
  echo "the fourth reason, which this machine cannot show:" >> silent.txt
  psql -w -tA -F '|' -c "select amname, count(*) over () as table_access_methods from pg_am where amtype = 't' order by 1" >> silent.txt
  echo "and the same function in the wrong event:" >> silent.txt
  psql -w -q -c "drop event trigger gc_r1"
  psql -w -q -c "create event trigger gc_r2 on ddl_command_end execute function gc_rwwrong()"
  psql -w -c "alter table gc_t1 add column j int" >> silent.txt 2>&1; echo "exit $?" >> silent.txt
  psql -w -q -c "drop event trigger gc_r2"
  echo "what the end event says about an extension:" > extension.txt
  psql -w -q -c "create event trigger gc_x1 on ddl_command_end execute function gc_cols()"
  psql -w -c "create extension unaccent" >> extension.txt 2>&1
  psql -w -tA -c "select count(*) as objects_the_extension_owns from pg_depend d join pg_extension e on e.oid = d.refobjid where d.refclassid = 'pg_extension'::regclass and d.deptype = 'e' and e.extname = 'unaccent'" >> extension.txt
  echo "and what the drop event says:" >> extension.txt
  psql -w -q -c "drop event trigger gc_x1"
  psql -w -q -c "create event trigger gc_x2 on sql_drop execute function gc_dropn()"
  psql -w -c "drop extension unaccent" >> extension.txt 2>&1
  psql -w -q -c "drop event trigger gc_x2"
  psql -w -tA -c "select count(*) as event_triggers_at_the_end from pg_event_trigger" >> extension.txt
  echo "what MySQL keeps:" > other.txt
  mysql learner -e "select @@log_bin as log_bin, @@binlog_format as fmt" >> other.txt 2>&1
  mysql learner -e "create table gc_t9 (id int primary key, name text)" >> other.txt 2>&1
  mysql learner -e "select count(*) as columns_before from information_schema.columns where table_schema = 'learner' and table_name = 'gc_t9'" >> other.txt 2>&1
  mysql learner -e "alter table gc_t9 add column note text" >> other.txt 2>&1
  mysql learner -e "select count(*) as columns_after from information_schema.columns where table_schema = 'learner' and table_name = 'gc_t9'" >> other.txt 2>&1
  mysql learner -e "show create table gc_t9" >> other.txt 2>&1
  mysql learner -e "select count(*) as ddl_triggers from information_schema.triggers where event_manipulation not in ('INSERT', 'UPDATE', 'DELETE')" >> other.txt 2>&1
  mysql learner -e "drop table gc_t9" >> other.txt 2>&1
  echo "and what SQLite keeps:" >> other.txt
  rm -f gc.db
  sqlite3 gc.db "create table gc_t (id integer primary key, name text)" 2>&1
  sqlite3 gc.db "pragma schema_version" >> other.txt 2>&1
  sqlite3 gc.db "alter table gc_t add column note text" 2>&1
  sqlite3 -table gc.db "select sql from sqlite_schema where name = 'gc_t'" >> other.txt 2>&1
  sqlite3 gc.db "pragma schema_version" >> other.txt 2>&1
  psql -w -q -c "drop table if exists gc_t1 cascade" 2>/dev/null
  psql -w -q -c "drop function if exists gc_rw(), gc_rwwrong(), gc_cols(), gc_dropn() cascade" 2>/dev/null
checks:
  - name: "the table and the three reasons"
    run: cd /home/learner/lab/ef-rewrite && test -s reasons.txt && cat reasons.txt
    expect: |
      the body, and the table it is about:
      create function gc_rw() returns event_trigger language plpgsql as $$
      begin
        raise notice 'a rewrite of % because %',
          pg_event_trigger_table_rewrite_oid()::regclass,
          pg_event_trigger_table_rewrite_reason();
      end;
      $$;
      gc_r1|table_rewrite|O
      5
      a column type:
      NOTICE:  a rewrite of gc_t1 because 4
      ALTER TABLE
      a volatile default:
      NOTICE:  a rewrite of gc_t1 because 2
      ALTER TABLE
      and where the table is written, both ways:
      NOTICE:  a rewrite of gc_t1 because 1
      ALTER TABLE
      NOTICE:  a rewrite of gc_t1 because 1
      ALTER TABLE
  - name: "what rewrites a table and says nothing"
    run: cd /home/learner/lab/ef-rewrite && test -s silent.txt && cat silent.txt
    expect: |
      a constant default:
      ALTER TABLE
      and the two commands that rewrite a table without being a schema change:
      VACUUM
      CLUSTER
      the fourth reason, which this machine cannot show:
      heap|1
      and the same function in the wrong event:
      ERROR:  pg_event_trigger_table_rewrite_oid() can only be called in a table_rewrite event trigger function
      CONTEXT:  PL/pgSQL function gc_rwwrong() line 3 at RAISE
      exit 1
  - name: "the extension at both events"
    run: cd /home/learner/lab/ef-rewrite && test -s extension.txt && cat extension.txt
    expect: |
      what the end event says about an extension:
      NOTICE:  tag=CREATE EXTENSION type=extension identity=unaccent ext=f
      CREATE EXTENSION
      6
      and what the drop event says:
      NOTICE:  DROP EXTENSION dropped 7 objects, 1 of them named by the statement
      DROP EXTENSION
      0
  - name: "the same job in MySQL and in SQLite"
    run: cd /home/learner/lab/ef-rewrite && test -s other.txt && cat other.txt
    expect: |
      what MySQL keeps:
      log_bin	fmt
      1	ROW
      columns_before
      2
      columns_after
      3
      Table	Create Table
      gc_t9	CREATE TABLE `gc_t9` (\n  `id` int NOT NULL,\n  `name` text,\n  `note` text,\n  PRIMARY KEY (`id`)\n) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci
      ddl_triggers
      0
      and what SQLite keeps:
      1
      +------------------------------------------------------------------+
      |                               sql                                |
      +------------------------------------------------------------------+
      | CREATE TABLE gc_t (id integer primary key, name text, note text) |
      +------------------------------------------------------------------+
      2
```
