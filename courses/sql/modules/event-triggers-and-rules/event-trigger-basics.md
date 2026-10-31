---
id: event-trigger-basics
title: "Event trigger basics"
summary: "Create an event trigger on ddl_command_end, read what the catalogue stores for it, and log every schema change a session makes."
minutes: 45
objectives:
  - "Create an event trigger and read the seven columns the catalogue keeps for it"
  - "Name the five events, and say which commands fire none of them"
  - "Explain the difference between the start event and the end event on a failing command"
  - "Filter a trigger by command tag, and name the three ways the filter is refused"
  - "Log every schema change a session makes, and name the one switch that turns the logging off"
---

The module on [[triggers]] attached code to a table. Every trigger in it fired
because a row was written, and every one of them could name the table it was on.
This module is about the other kind, which fires because a command was run and
has no table at all. The command is a schema change, so the thing you are
reacting to is not data but the shape of the database.

That makes an event trigger the only mechanism in the server that can see a
schema change happen. There is no other one. If you want to know who dropped a
table last Tuesday, or to stop a migration script from adding a column without
a default, or to keep a record of every statement that changed the database, an
event trigger is the whole answer, and this lesson is what it looks like.

The lab is the course database with a log table, a handful of throwaway tables,
a role that owns nothing, and every trigger function body in a file under the
home directory so it can be read before it is created. The course MySQL server
and a SQLite file are here for the two comparisons, and both land in the same
place: neither engine has this feature in any form.

## A trigger on a command

Start with how little the server ships.

```console runnable
$ psql -w -tA -c "select count(*) as event_triggers_the_server_ships from pg_event_trigger"
0
```

None. Unlike the five trigger functions the module on [[triggers]] found in the
catalogue, there is nothing here at all: every event trigger in a database was
created by somebody. The catalogue that holds them is small.

```console runnable
$ psql -w -tA -c "select column_name from information_schema.columns where table_name = 'pg_event_trigger' order by ordinal_position"
oid
evtname
evtevent
evtowner
evtfoid
evtenabled
evttags
```

Seven columns, and the six after the identifier are the whole feature: a name,
the event, the owner, the function, a one letter enabled flag, and a list of
command tags. Compare that with the thirty something columns the module on
[[triggers]] read for an ordinary trigger, and you have the shape of the
difference. An ordinary trigger has a table, a level, a timing, a condition, a
column list and a transition table. An event trigger has an event and a tag
filter, and that is all.

One column of the catalogue itself is worth a reading.

```console runnable
$ psql -w -tA -F '|' -c "select relname, relisshared from pg_class where relname in ('pg_event_trigger', 'pg_trigger') order by 1"
pg_event_trigger|f
pg_trigger|f
```

Neither catalogue is shared, which for `pg_event_trigger` has a consequence you
will meet the first time you use the feature in anger: **event triggers are per
database**. A trigger created in one database does not fire for a command in
another, and a cluster with twelve databases needs the trigger created twelve
times. The module on [[databases-and-tablespaces]] explains why that is, and the
practical effect is that an audit of schema changes is an audit of one database.

One more absence, read as a number.

```console runnable
$ psql -w -tA -F '|' -c "select (select count(*) from pg_event_trigger) as in_this_database, (select count(*) from pg_proc where proname = 'pg_get_triggerdef') as definition_functions_for_a_trigger, (select count(*) from pg_proc where proname = 'pg_get_eventtriggerdef') as definition_functions_for_an_event_trigger"
0|2|0
```

Two functions print a trigger back as a statement, and nothing prints an event
trigger back. That is a real gap: for an ordinary trigger the module on
[[triggers]] read the definition out of the catalogue with one call, and here
there is no such call, so the only ways to see what an event trigger is are the
catalogue columns and a dump. We will take both.

## The function

The function is an ordinary function of the kind the module on
[[functions-and-procedures]] built, with one difference in its result type.

```console runnable
$ cat ea1.sql
create function ea_say() returns event_trigger language plpgsql as $$
begin
  raise notice 'ea_say event=% tag=%', tg_event, tg_tag;
end;
$$;
```

```console runnable
$ psql -w -q -f ea1.sql
```

```console runnable
$ psql -w -tA -F '|' -c "select proname, pronargs, prorettype::regtype::text, prokind, provolatile from pg_proc where proname = 'ea_say'"
ea_say|0|event_trigger|f|v
```

It returns the `event_trigger` pseudo type, takes no arguments, is not a
procedure, and is volatile. The two variables in the body are the only two it
gets, and we will come back to them.

As with a trigger function, it cannot be called.

```console runnable
$ psql -w -c "select ea_say()" 2>&1; echo "exit $?"
ERROR:  trigger functions can only be called as triggers
CONTEXT:  compilation of PL/pgSQL function "ea_say" near line 1
exit 1
```

The message is the one the module on [[triggers]] met for an ordinary trigger
function, in exactly the same words, because it is the same check. Two more
refusals belong to the declaration rather than the call.

```console runnable
$ psql -w -c "create function ea_bad(text) returns event_trigger language plpgsql as 'begin end'" 2>&1; echo "exit $?"
ERROR:  event trigger functions cannot have declared arguments
CONTEXT:  compilation of PL/pgSQL function "ea_bad" near line 1
exit 1
```

```console runnable
$ psql -w -c "create function ea_bad() returns event_trigger language sql as 'select 1'" 2>&1; echo "exit $?"
ERROR:  SQL functions cannot return type event_trigger
exit 1
```

An event trigger function takes no arguments at all, not even the ones an
ordinary trigger can be given in the `CREATE TRIGGER` statement, and it cannot
be written in plain SQL. The second refusal is worth a second look: plain SQL
functions cannot return the pseudo type, so an event trigger function is always
written in a procedural language, which in a stock server means PL/pgSQL or one
of the languages in the module on [[other-procedural-languages]].

The catalogue has exactly one function of this result type, and it is not one
you would ever call.

```console runnable
$ psql -w -tA -F '|' -c "select proname, pronargs, prorettype::regtype::text from pg_proc where prorettype = 'event_trigger'::regtype and pronamespace = 'pg_catalog'::regnamespace"
event_trigger_in|1|event_trigger
```

That is the input function of the pseudo type, which exists because every type
in the system needs one. There is no built in event trigger function. Whatever
you want to happen, you write.

## The five events

The event is the only thing that decides when the function runs, and there are
five names. Here they are, each accepted inside a transaction that is then
rolled back, so that none of them is left behind.

```console runnable
$ for E in ddl_command_start ddl_command_end sql_drop table_rewrite login; do printf '%s ' "$E"; psql -w -q -c "begin" -c "create event trigger ea_probe on $E execute function ea_say()" -c "rollback"; echo accepted; done
ddl_command_start accepted
ddl_command_end accepted
sql_drop accepted
table_rewrite accepted
login accepted
```

Two of them are about a command as a whole, before it runs and after it has run.
One is about an object that was dropped, which the next lesson reads. One is
about a table that had to be rewritten, which the lesson on a DDL guard uses.
And one is about a session logging in, which arrived in a recent version and is
the one to be careful with, because a login trigger that raises an error locks
every user out of the database until somebody turns it off.

Anything else is refused by name.

```console runnable
$ psql -w -c "begin" -c "create event trigger ea_probe on nonsense execute function ea_say()" -c "rollback" 2>&1; echo "exit $?"
BEGIN
ERROR:  unrecognized event name "nonsense"
ROLLBACK
exit 0
```

Read the exit status there, because it is zero. The error came from the middle
statement of three, and the status belongs to the rollback that followed, which
succeeded. This is the trap the module on [[psql-in-depth]] warned about: a
status read after several statements is the status of the last one.

```console runnable
$ psql -w -tA -c "select count(*) as event_triggers_left_after_all_five from pg_event_trigger"
0
```

Nothing was left behind, because creating an event trigger is itself a
transactional operation. That is already a difference from most systems that
have a feature like this one.

## Creating one

```console runnable
$ psql -w -c "create event trigger ea_end on ddl_command_end execute function ea_say()"
CREATE EVENT TRIGGER
```

```console runnable
$ psql -w -tA -F '|' -c "select evtname, evtevent, evtowner::regrole::text, evtfoid::regprocedure::text, evtenabled, evttags is null as no_tag_filter from pg_event_trigger where evtname = 'ea_end'"
ea_end|ddl_command_end|learner|ea_say()|O|t
```

The name, the event, the owner, the function with its argument list, the enabled
letter, and no tag filter. The enabled letter is the same `O` the module on
[[triggers]] read for an ordinary trigger, and it has the same four values here.

psql prints the same row in words.

```console runnable
$ psql -w -c "\dy"
                     List of event triggers
  Name  |      Event      |  Owner  | Enabled | Function | Tags 
--------+-----------------+---------+---------+----------+------
 ea_end | ddl_command_end | learner | enabled | ea_say   | 
(1 row)
```

Now run three schema changes.

```console runnable
$ psql -w -c "create table ea_t1 (id int)" 2>&1
NOTICE:  ea_say event=ddl_command_end tag=CREATE TABLE
CREATE TABLE
```

```console runnable
$ psql -w -c "alter table ea_t1 add column name text" 2>&1
NOTICE:  ea_say event=ddl_command_end tag=ALTER TABLE
ALTER TABLE
```

```console runnable
$ psql -w -c "drop table ea_t1" 2>&1
NOTICE:  ea_say event=ddl_command_end tag=DROP TABLE
DROP TABLE
```

One notice per command, with the event and the command tag. The tag is the
server's own name for the command, which is not the text you typed: it is the
canonical tag, so `CREATE TABLE` is `CREATE TABLE` however the statement was
spelled, and this is what the tag filter later matches on.

## Start and end

The other command event fires before the command rather than after it. Create
one of those as well and run a command with both in place.

```console runnable
$ psql -w -c "create event trigger ea_start on ddl_command_start execute function ea_say()"
CREATE EVENT TRIGGER
```

```console runnable
$ psql -w -c "create table ea_t1 (id int)" 2>&1
NOTICE:  ea_say event=ddl_command_start tag=CREATE TABLE
NOTICE:  ea_say event=ddl_command_end tag=CREATE TABLE
CREATE TABLE
```

Two notices, in the order you would expect. So far the two events look like the
two timings of an ordinary trigger. Here is where they stop looking alike.

```console runnable
$ psql -w -c "drop table ea_nosuch" 2>&1; echo "exit $?"
NOTICE:  ea_say event=ddl_command_start tag=DROP TABLE
ERROR:  table "ea_nosuch" does not exist
exit 1
```

```console runnable
$ psql -w -c "create table ea_t1 (id int)" 2>&1; echo "exit $?"
NOTICE:  ea_say event=ddl_command_start tag=CREATE TABLE
ERROR:  relation "ea_t1" already exists
exit 1
```

The start event fired and the end event did not, for both the command that named
a table that does not exist and the command that named one that already does.
That is the rule to carry away: **the start event fires for a command that is
about to be attempted, and the end event fires for a command that worked.** An
audit built on the end event records changes. An audit built on the start event
records attempts, including every failed one, which is either exactly what you
want or a log full of typing mistakes, depending on what the audit is for.

## What is caught, and what is not

The two command events fire for data definition, and the practical question is
what counts. Two commands most people do not expect are caught.

```console runnable
$ psql -w -c "comment on function ea_say() is 'the lesson function'" 2>&1
NOTICE:  ea_say event=ddl_command_start tag=COMMENT
NOTICE:  ea_say event=ddl_command_end tag=COMMENT
COMMENT
```

```console runnable
$ psql -w -c "grant select on ea_t1 to ea_r2" 2>&1
NOTICE:  ea_say event=ddl_command_start tag=GRANT
NOTICE:  ea_say event=ddl_command_end tag=GRANT
GRANT
```

A comment is data definition, and so is a grant, which means an event trigger on
the end event is also a privilege audit, and the module on [[roles-and-security]]
has the other half of that picture. Now four commands that are not caught.

```console runnable
$ psql -w -c "analyze ea_t1" 2>&1
ANALYZE
```

```console runnable
$ psql -w -c "vacuum ea_t1" 2>&1
VACUUM
```

```console runnable
$ psql -w -c "set search_path = public" 2>&1
SET
```

```console runnable
$ psql -w -c "create role ea_r1" 2>&1
CREATE ROLE
```

```console runnable
$ psql -w -c "alter role ea_r1 nologin" 2>&1
ALTER ROLE
```

```console runnable
$ psql -w -c "drop role ea_r1" 2>&1
DROP ROLE
```

No notice for any of them. The first two are maintenance rather than definition.
The third is a setting. The last three are the interesting ones, because creating
a role certainly changes the database: it is not caught because a role is a
**shared object**, belonging to the cluster rather than to any one database, and
an event trigger lives in a database. Roles, databases and tablespaces are all
in that group, which is the second half of the per database fact from the start
of the lesson. A cluster wide audit of role changes cannot be built this way at
all, and the server log is where to look instead, as the module on [[monitoring]]
shows.

And one more group, which is the sharpest edge in the lesson.

```console runnable
$ psql -w -c "create event trigger ea_spare on ddl_command_end execute function ea_say()" 2>&1
CREATE EVENT TRIGGER
```

```console runnable
$ psql -w -c "alter event trigger ea_spare disable" 2>&1
ALTER EVENT TRIGGER
```

```console runnable
$ psql -w -c "drop event trigger ea_spare" 2>&1
DROP EVENT TRIGGER
```

Not one notice. Commands on event triggers do not fire event triggers, in any
combination and at either event. That is deliberate and it is the reason the
feature is usable at all, since a guard that fired on the statement that removes
it would be a guard you could not remove. It also means an event trigger cannot
audit the creation or removal of another event trigger, so the one schema change
this mechanism cannot see is a change to itself.

## One command, one call

The next question is what happens when one command creates several objects,
which is most commands in practice.

```console runnable
$ psql -w -c "create table ea_t2 (id serial primary key, name text unique)" 2>&1
NOTICE:  ea_say event=ddl_command_start tag=CREATE TABLE
NOTICE:  ea_say event=ddl_command_end tag=CREATE TABLE
CREATE TABLE
```

One pair of notices. That statement created a table, a sequence, an index for
the primary key and an index for the unique constraint, and the trigger was
called once with the tag `CREATE TABLE`. The same holds for a schema created
with its contents in one statement.

```console runnable
$ psql -w -c "create schema ea_s1 create table ea_in (id int)" 2>&1
NOTICE:  ea_say event=ddl_command_start tag=CREATE SCHEMA
NOTICE:  ea_say event=ddl_command_end tag=CREATE SCHEMA
CREATE SCHEMA
```

One call, tagged for the outer command. The rule is that an event trigger fires
per **command**, not per object, and the objects a command created are what the
next lesson is about, because reading them needs a function this lesson has not
used.

Two commands have tags that catch people out.

```console runnable
$ psql -w -c "create table ea_t3 as select 1 as x" 2>&1
NOTICE:  ea_say event=ddl_command_start tag=CREATE TABLE AS
NOTICE:  ea_say event=ddl_command_end tag=CREATE TABLE AS
SELECT 1
```

```console runnable
$ psql -w -c "select 1 into ea_t4" 2>&1
NOTICE:  ea_say event=ddl_command_start tag=SELECT INTO
NOTICE:  ea_say event=ddl_command_end tag=SELECT INTO
SELECT 1
```

Both of them produce a table, and the tag the trigger sees is neither
`CREATE TABLE` nor the command tag the client was sent. A filter written for
`CREATE TABLE` misses both, which is a mistake worth making once in a lab rather
than once in production.

Finally, a command does not have to come from a client.

```console runnable
$ cat ea2.sql
do $$
begin
  execute 'create table ea_t5 (id int)';
end;
$$;
```

```console runnable
$ psql -w -f ea2.sql 2>&1
psql:ea2.sql:5: NOTICE:  ea_say event=ddl_command_start tag=CREATE TABLE
psql:ea2.sql:5: NOTICE:  ea_say event=ddl_command_end tag=CREATE TABLE
DO
```

The table was created by a string that a procedural language function assembled
and executed, and the trigger fired for it exactly as if it had been typed. That
is the whole point of the mechanism: it is attached to the command rather than to
the caller, so dynamic SQL, a migration tool and a careless superuser all look
the same from inside the function.

## The tag filter

Calling the function for every schema change is often more than you want, and
the one filter an event trigger has is on the command tag.

```console runnable
$ psql -w -q -c "drop event trigger ea_start" -c "drop event trigger ea_end"
```

```console runnable
$ psql -w -c "create event trigger ea_tag on ddl_command_end when tag in ('CREATE TABLE', 'DROP TABLE') execute function ea_say()"
CREATE EVENT TRIGGER
```

```console runnable
$ psql -w -tA -F '|' -c "select evtname, evtevent, evttags from pg_event_trigger where evtname = 'ea_tag'"
ea_tag|ddl_command_end|{"CREATE TABLE","DROP TABLE"}
```

The filter is stored as a text array, and the two tags are the only two this
trigger will fire for.

```console runnable
$ psql -w -c "create table ea_t6 (id int)" 2>&1
NOTICE:  ea_say event=ddl_command_end tag=CREATE TABLE
CREATE TABLE
```

```console runnable
$ psql -w -c "alter table ea_t6 add column b int" 2>&1
ALTER TABLE
```

```console runnable
$ psql -w -c "drop table ea_t6" 2>&1
NOTICE:  ea_say event=ddl_command_end tag=DROP TABLE
DROP TABLE
```

The middle command changed the database and the trigger said nothing, which is
the filter working. Note that the filter is a list of exact tags rather than a
pattern: there is no way to say every command that starts with a word, so a
filter that wants to cover `ALTER TABLE` and `ALTER INDEX` and `ALTER VIEW`
names all three.

The filter is refused in three ways, and all three are worth seeing.

```console runnable
$ psql -w -c "create event trigger ea_wrong on ddl_command_end when tag in ('CREATE WIDGET') execute function ea_say()" 2>&1; echo "exit $?"
ERROR:  filter value "CREATE WIDGET" not recognized for filter variable "tag"
exit 1
```

```console runnable
$ psql -w -c "create event trigger ea_wrong on ddl_command_end when nosuch in ('CREATE TABLE') execute function ea_say()" 2>&1; echo "exit $?"
ERROR:  unrecognized filter variable "nosuch"
exit 1
```

```console runnable
$ psql -w -c "create event trigger ea_wrong on ddl_command_start when tag in ('SELECT') execute function ea_say()" 2>&1; echo "exit $?"
ERROR:  event triggers are not supported for SELECT
exit 1
```

The first is a tag the server does not have, the second is a filter variable
other than the only one that exists, and the third is a command that is not data
definition. That third refusal is the one that tells you what the feature is
for: there is no event trigger on a `SELECT`, so this is not a mechanism for
auditing reads.

One thing the filter does accept is a tag in the wrong case.

```console runnable
$ psql -w -c "create event trigger ea_lower on ddl_command_end when tag in ('create index') execute function ea_say()" 2>&1
CREATE EVENT TRIGGER
```

```console runnable
$ psql -w -tA -F '|' -c "select evtname, evttags from pg_event_trigger where evtname = 'ea_lower'"
ea_lower|{"CREATE INDEX"}
```

Stored uppercased, because the tag is a tag rather than a string. And one thing
it accepts that it should probably refuse:

```console runnable
$ psql -w -c "create event trigger ea_never on sql_drop when tag in ('CREATE TABLE') execute function ea_say()" 2>&1
CREATE EVENT TRIGGER
```

```console runnable
$ psql -w -tA -F '|' -c "select evtname, evtevent, evttags from pg_event_trigger where evtname = 'ea_never'"
ea_never|sql_drop|{"CREATE TABLE"}
```

```console runnable
$ psql -w -q -c "drop event trigger ea_tag" -c "drop event trigger ea_lower"
```

```console runnable
$ psql -w -c "create table ea_t7 (id int)" 2>&1
CREATE TABLE
```

```console runnable
$ psql -w -c "drop table ea_t7" 2>&1
DROP TABLE
```

A `sql_drop` trigger filtered on `CREATE TABLE` is accepted, stored, and can
never fire, because the drop event never carries that tag. Neither statement
produced a notice. The server does not check the filter against the event, so a
trigger that does nothing at all is a legal trigger, and the only way to notice
is that nothing happens.

```console runnable
$ psql -w -q -c "drop event trigger ea_never"
```

## What the body may read

An ordinary trigger function has a dozen special variables, which the module on
[[triggers]] read one at a time. An event trigger function has two, and the way
to prove that is to ask for a third.

```console runnable
$ cat ea3.sql
create function ea_when() returns event_trigger language plpgsql as $$
begin
  raise notice 'when=%', tg_when;
end;
$$;

create function ea_relid() returns event_trigger language plpgsql as $$
begin
  raise notice 'relid=%', tg_relid;
end;
$$;

create function ea_count() returns event_trigger language plpgsql as $$
declare n int;
begin
  select count(*) into n from pg_class;
  raise notice 'the body saw % relations while running for a %', n > 0, tg_tag;
end;
$$;
```

```console runnable
$ psql -w -q -f ea3.sql
```

```console runnable
$ psql -w -q -c "create event trigger ea_e1 on ddl_command_end execute function ea_when()"
```

```console runnable
$ psql -w -c "create table ea_t7 (id int)" 2>&1; echo "exit $?"
ERROR:  column "tg_when" does not exist
LINE 1: tg_when
        ^
QUERY:  tg_when
CONTEXT:  PL/pgSQL function ea_when() line 3 at RAISE
exit 1
```

```console runnable
$ psql -w -q -c "drop event trigger ea_e1" -c "create event trigger ea_e1 on ddl_command_end execute function ea_relid()"
```

```console runnable
$ psql -w -c "create table ea_t7 (id int)" 2>&1; echo "exit $?"
ERROR:  column "tg_relid" does not exist
LINE 1: tg_relid
        ^
QUERY:  tg_relid
CONTEXT:  PL/pgSQL function ea_relid() line 3 at RAISE
exit 1
```

Neither the timing nor the table exists, and the error is not a special one: it
is the ordinary message for a name that is not in scope, because in an event
trigger function those names were never defined. The lesson is that `TG_EVENT`
and `TG_TAG` are the whole of it, and anything else you want to know has to be
queried.

Which the body may do.

```console runnable
$ psql -w -q -c "drop event trigger ea_e1" -c "create event trigger ea_e1 on ddl_command_end execute function ea_count()"
```

```console runnable
$ psql -w -c "create table ea_t7 (id int)" 2>&1
NOTICE:  the body saw t relations while running for a CREATE TABLE
CREATE TABLE
```

The body runs inside the command's own transaction and can read and write
anything the role may read and write, which is what makes the next section
possible.

```console runnable
$ psql -w -q -c "drop event trigger ea_e1" -c "drop table ea_t7"
```

## The log

Here is the thing the objective asked for: a record of every schema change.

```console runnable
$ cat ea4.sql
create table ea_log (
  id      bigserial primary key,
  at      timestamptz,
  pid     int,
  who     text,
  event   text,
  tag     text,
  txid    bigint
);

create function ea_rec() returns event_trigger language plpgsql as $$
begin
  insert into ea_log (at, pid, who, event, tag, txid)
  values (transaction_timestamp(), pg_backend_pid(), current_user,
          tg_event, tg_tag, pg_current_xact_id()::text::bigint);
end;
$$;
```

```console runnable
$ psql -w -q -f ea4.sql
```

```console runnable
$ psql -w -c "create event trigger ea_rl on ddl_command_end execute function ea_rec()"
CREATE EVENT TRIGGER
```

Seven columns and ten lines of body. Now one transaction that makes three
changes.

```console runnable
$ psql -w -q -c "begin" -c "create table ea_t7 (id int)" -c "alter table ea_t7 add column b int" -c "drop table ea_t7" -c "commit"
```

```console runnable
$ psql -w -tA -F '|' -c "select row_number() over (order by id) as n, who, event, tag from ea_log order by id"
1|learner|ddl_command_end|CREATE TABLE
2|learner|ddl_command_end|ALTER TABLE
3|learner|ddl_command_end|DROP TABLE
```

```console runnable
$ psql -w -tA -F '|' -c "select count(*) as log_rows, count(distinct txid) as transactions, count(distinct at) as transaction_timestamps from ea_log"
3|1|1
```

Three rows, one transaction, one timestamp. The timestamp is the transaction's
rather than the statement's, which the module on [[triggers]] took apart for an
audit table and which matters the same way here: one value for the whole
transaction is what you want when the question is what this migration did, and a
per statement clock is what you want when the question is how long it took.

The log row is written inside the command's transaction, which has a consequence
that is either a feature or a hole.

```console runnable
$ psql -w -q -c "truncate ea_log"
```

```console runnable
$ psql -w -q -c "begin" -c "create table ea_t7 (id int)" -c "rollback"
```

```console runnable
$ psql -w -tA -F '|' -c "select (select count(*) from ea_log) as log_rows, (select count(*) from pg_class where relname = 'ea_t7') as tables_named_ea_t7"
0|0
```

The table was not created and nothing was logged. For a record of what the
database looks like now, that is right. For a record of what somebody tried to
do, it is a hole, and the only way to fill it is the start event, which fires
before the command and is still inside the same transaction, so a rollback
discards that row too. **An event trigger cannot record an attempt that was
rolled back.** If you need that, the server log is the place, and the module on
[[monitoring]] has the settings.

One reading proves the other half of the first section.

```console runnable
$ psql -w -q -c "create table ea_t7 (id int)"
```

```console runnable
$ psql -w -q -c "drop table ea_t7"
```

```console runnable
$ psql -w -tA -F '|' -c "select count(*) as log_rows, count(distinct pid) as sessions from ea_log"
2|2
```

Two rows from two sessions. The trigger is attached to the database, not to the
session that created it, so every session's schema changes are logged, including
the ones made by a tool that knows nothing about the trigger. That is the
property the whole feature rests on.

## The refusals and the one switch

Four refusals and one setting finish the picture.

```console runnable
$ psql -w -c "create event trigger ea_row on ddl_command_end for each row execute function ea_say()" 2>&1; echo "exit $?"
ERROR:  syntax error at or near "for"
LINE 1: create event trigger ea_row on ddl_command_end for each row ...
                                                       ^
exit 1
```

There is no level clause, because there are no rows to be each of.

```console runnable
$ psql -w -c "set role ea_r2" -c "create event trigger ea_mine on ddl_command_end execute function ea_say()" 2>&1; echo "exit $?"
SET
ERROR:  permission denied to create event trigger "ea_mine"
HINT:  Must be superuser to create an event trigger.
exit 1
```

```console runnable
$ psql -w -c "alter event trigger ea_rl owner to ea_r2" 2>&1; echo "exit $?"
ERROR:  permission denied to change owner of event trigger "ea_rl"
HINT:  The owner of an event trigger must be a superuser.
exit 1
```

Only a superuser may create an event trigger, and only a superuser may own one,
with the hint saying so in both cases. That is not a configuration choice you
can relax: the feature runs arbitrary code on every schema change, so the server
treats creating one as a superuser action, and the module on
[[roles-and-security]] explains the general rule that produces it.

The enabled column has the same four values as an ordinary trigger's.

```console runnable
$ for S in disable "enable replica" "enable always" enable; do psql -w -q -c "alter event trigger ea_rl $S"; psql -w -tA -F '|' -c "select evtname, evtenabled from pg_event_trigger where evtname = 'ea_rl'"; done
ea_rl|D
ea_rl|R
ea_rl|A
ea_rl|O
```

Ordinary, disabled, replica and always, with the two middle ones depending on
the replication role, exactly as the module on [[triggers]] read them. And a
disabled event trigger is as invisible as a disabled trigger: nothing in the
schema says it is off.

Then the switch, which exists for the login trigger that locks you out and is
useful for every other kind too.

```console runnable
$ psql -w -tA -F '|' -c "select name, setting, context, vartype from pg_settings where name = 'event_triggers'"
event_triggers|on|superuser|bool
```

```console runnable
$ psql -w -q -c "truncate ea_log"
```

```console runnable
$ psql -w -c "set event_triggers = off" -c "create table ea_t7 (id int)" 2>&1
SET
CREATE TABLE
```

```console runnable
$ psql -w -tA -F '|' -c "select (select count(*) from ea_log) as log_rows, (select count(*) from pg_class where relname = 'ea_t7') as tables_named_ea_t7"
0|1
```

The command ran, the table was created, and nothing was logged. The setting is
superuser only, which keeps an ordinary role from turning your audit off, and it
is the thing to reach for when an event trigger has made the database unusable:
set it off, fix the trigger, set it back. Note what it does not do, which is
stop at a particular trigger. It is all of them or none, and the module on
[[configuration]] has the rest of the settings that work this way.

```console runnable
$ psql -w -q -c "drop table ea_t7"
```

## What a dump says

Since there is no function that prints an event trigger back, a dump is the
other way to read one.

```console runnable
$ pg_dump -s learner 2>/dev/null | grep -A 1 "CREATE EVENT TRIGGER"
CREATE EVENT TRIGGER ea_rl ON ddl_command_end
   EXECUTE FUNCTION public.ea_rec();
```

That is the statement, reconstructed from the six catalogue columns by the dump
program rather than by the server. The module on [[backup-and-restore]] has the
rest of what a schema only dump contains, and the thing to notice here is that
the function is qualified and the event trigger is not, because an event trigger
has no schema: it belongs to the database.

```console runnable
$ psql -w -q -c "drop event trigger ea_rl"
```

```console runnable
$ psql -w -tA -c "select count(*) as event_triggers_left from pg_event_trigger"
0
```

## The same job in MySQL

MySQL has no DDL trigger of any kind, and both spellings are syntax errors.

```console runnable
$ mysql learner -e "create trigger ea_d1 after create table on learner for each statement begin end" 2>&1; echo "exit $?"
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'create table on learner for each statement begin end' at line 1
exit 1
```

```console runnable
$ mysql learner -e "create event trigger ea_d1 on ddl_command_end execute function ea_say()" 2>&1; echo "exit $?"
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'trigger ea_d1 on ddl_command_end execute function ea_say()' at line 1
exit 1
```

The standard view agrees, in two readings.

```console runnable
$ mysql learner -e "select count(*) as n from information_schema.triggers where event_manipulation not in ('INSERT', 'UPDATE', 'DELETE')"
n
0
```

```console runnable
$ mysql learner -e "select distinct action_orientation from information_schema.triggers"
ACTION_ORIENTATION
ROW
```

Every trigger MySQL can have is on one of the three data manipulation events and
is at row level, which the module on [[triggers]] read from the other side. There
is no column in that view for a schema change because there is no such trigger.

What MySQL does have is a thing called an event, and it is worth seeing because
the word collides.

```console runnable
$ mysql learner -e "create event ea_ev on schedule every 1 hour do insert into ea_mt values (1, now())"; echo "exit $?"
exit 0
```

```console runnable
$ mysql learner -e "select event_name, event_type, interval_value, interval_field, status, event_body from information_schema.events where event_schema = 'learner'"
EVENT_NAME	EVENT_TYPE	INTERVAL_VALUE	INTERVAL_FIELD	STATUS	EVENT_BODY
ea_ev	RECURRING	1	HOUR	ENABLED	SQL
```

```console runnable
$ mysql learner -e "show variables like 'event_scheduler'"
Variable_name	Value
event_scheduler	ON
```

That is a scheduled job: a statement the server runs every hour whether or not
anything happened. It has a scheduler that can be on or off, it is nothing like
an event trigger, and the two are confused often enough that it is worth having
seen one. The nearest MySQL gets to auditing schema changes is the audit log
plugin, which is outside the server's SQL surface entirely.

```console runnable
$ mysql learner -e "drop event ea_ev"; echo "exit $?"
exit 0
```

## And in SQLite

SQLite is the same answer in fewer words.

```console runnable
$ sqlite3 ea.db "create trigger ea_dt after create table on ea_t begin select 1; end" 2>&1; echo "exit $?"
Error: in prepare, near "create": syntax error
  create trigger ea_dt after create table on ea_t begin select 1; end
               error here ---^
exit 1
```

```console runnable
$ sqlite3 ea.db "create event trigger ea_dt on ddl_command_end" 2>&1; echo "exit $?"
Error: in prepare, near "event": syntax error
  create event trigger ea_dt on ddl_command_end
         ^--- error here
exit 1
```

Both are parse errors, with the caret under the word that went wrong. SQLite does
have a mechanism for exactly this job, which is the authorizer callback: a C
function the embedding program registers, which the engine calls for every
operation a statement is about to perform and which may allow it, deny it or
ignore it. It is strictly more powerful than an event trigger, since it sees
reads as well as writes, and it is completely unreachable from SQL.

```console runnable
$ sqlite3 ea.db "select count(*) as authorizer_functions from pragma_function_list where name like '%author%'"
0
```

```console runnable
$ sqlite3 -table ea.db "select type, name from sqlite_master"
+-------+------+
| type  | name |
+-------+------+
| table | ea_t |
+-------+------+
```

No function in the engine names it, because it is not a function in the engine.
That is the recurring shape of the SQLite comparisons in this course: the feature
exists, and it lives in the application rather than in the database, because in
SQLite the application and the database are the same program.

## What to remember

An event trigger fires because a command was run rather than because a row was
written, and it is the only mechanism in the server that can see a schema change
happen.

The catalogue keeps seven columns for one: a name, an event, an owner, a
function, an enabled letter and a list of command tags. There is no function that
prints the statement back, so the catalogue and a dump are the only two ways to
read one.

Event triggers are per database, because the catalogue that holds them is not
shared, so a cluster with twelve databases needs the trigger created twelve
times.

There are five events. Two are about a command as a whole, one is about a dropped
object, one is about a table rewrite, and one is about a login, which is the one
that can lock everybody out.

The start event fires for a command that is about to be attempted and the end
event only for one that worked, so an audit on the end event records changes and
an audit on the start event records attempts.

A comment and a grant are data definition and are caught. A vacuum, an analyze
and a `SET` are not. Anything on a role, a database or a tablespace is not,
because those are shared objects.

Commands on event triggers never fire event triggers, which is what makes a
guard removable and also means this mechanism cannot audit itself.

An event trigger fires once per command rather than once per object, so a table
created with a serial column and a unique constraint produces one call.

The only filter is a list of exact command tags. A tag the server does not have,
a filter variable other than the tag, and a command that is not data definition
are each refused, and a tag that the event can never produce is accepted and
never fires.

The body gets `TG_EVENT` and `TG_TAG` and nothing else. Asking for the timing or
the table gives the ordinary message for a name that is not in scope.

The function runs inside the command's own transaction, so a rolled back command
leaves no log row, and an event trigger therefore cannot record an attempt that
was undone.

Only a superuser may create or own an event trigger, and the `event_triggers`
setting turns all of them off at once, which is the way out when one has made the
database unusable.

MySQL has no DDL trigger at all, and the thing it calls an event is a scheduled
job. SQLite has the authorizer callback, which does the same work and more from
inside the application rather than from SQL.

```quiz
id: eb-q1
question: How many event triggers does a stock Postgres database contain?
options:
  - text: None, because every event trigger in a database was created by somebody
    correct: true
    explain: The first reading of the lesson counts them and gets zero. That is unlike ordinary triggers, where the catalogue holds the foreign key machinery and five functions the server ships, so an empty count here means the mechanism is entirely opt in.
  - text: One for each of the five events, disabled by default
    why: The count is zero. There is nothing to enable.
  - text: Four, which are the internal triggers a foreign key leaves behind
    why: Those are ordinary triggers on tables, in a different catalogue. An event trigger has no table.
  - text: One, which is the input function of the pseudo type
    why: That is a function rather than a trigger, and it lives in pg_proc.
```

```quiz
id: eb-q2
question: Why does a cluster with twelve databases need an event trigger created twelve times?
options:
  - text: Because the catalogue that holds event triggers is not shared, so one belongs to the database it was created in
    correct: true
    explain: The reading of relisshared says f for pg_event_trigger, and a catalogue that is not shared has one copy per database. An audit of schema changes built this way is therefore an audit of one database, which is the first thing to know before relying on it.
  - text: Because an event trigger function cannot be called from another database
    why: The function is also per database, but the reason is the catalogue rather than the function.
  - text: Because each database has its own superuser list
    why: Roles are shared across the cluster, which is a different fact from this one.
  - text: Because the event trigger is attached to the session that created it
    why: The two session reading shows the opposite. Every session in the database fires it.
```

```quiz
id: eb-q3
question: A command names a table that does not exist. Which of the two command events fires?
options:
  - text: The start event fires and the end event does not
    correct: true
    explain: Both failing commands in the lesson produced one notice, from the start event, and then the error. The end event fires only for a command that worked, which is why an audit on the end event records changes and one on the start event records attempts.
  - text: Both fire, since the command was still attempted
    why: Only one notice appeared. The end event never ran.
  - text: Neither fires, since the command failed
    why: The start notice is in the output, before the error.
  - text: The end event fires with a flag saying the command failed
    why: There is no such flag, and the end event did not fire at all.
```

```quiz
id: eb-q4
question: Why does CREATE ROLE fire no event trigger?
options:
  - text: Because a role is a shared object belonging to the cluster, and an event trigger lives in one database
    correct: true
    explain: The three role commands in the lesson produced no notice at all, and the same holds for a database and a tablespace. A cluster wide audit of role changes cannot be built this way, which leaves the server log as the place to look.
  - text: Because CREATE ROLE is not data definition
    why: It certainly changes the database. The reason is that the object is shared.
  - text: Because the trigger had a tag filter that excluded it
    why: The trigger in that section had no filter at all.
  - text: Because only a superuser may create a role
    why: The learner is a superuser in this lab, and the command succeeded. It just fired nothing.
```

```quiz
id: eb-q5
question: What happens when a command on an event trigger runs while an event trigger on the end event exists?
options:
  - text: Nothing fires, because commands on event triggers never fire event triggers
    correct: true
    explain: Creating, disabling and dropping an event trigger each produced only the command tag. That exclusion is what makes a guard removable, and it also means the one schema change this mechanism cannot see is a change to itself.
  - text: It fires once, with the tag CREATE EVENT TRIGGER
    why: No notice appeared for any of the three commands.
  - text: It is refused while another event trigger exists on the same event
    why: All three commands succeeded.
  - text: It fires only at the start event
    why: Both events were in place during that section and neither produced a notice.
```

```quiz
id: eb-q6
question: A table is created with a serial primary key and a unique text column. How many times is the end event trigger called?
options:
  - text: Once, because an event trigger fires per command rather than per object
    correct: true
    explain: That statement created a table, a sequence and two indexes, and the output holds one pair of notices tagged CREATE TABLE. Reading the objects a command created needs a separate function, which is the subject of the next lesson.
  - text: Four times, once per object created
    why: Only one notice per event appeared.
  - text: Twice, once for the table and once for the sequence
    why: The sequence is part of the same command and produced no call of its own.
  - text: Once for the table and once for each index, so three times
    why: The indexes are part of the command too. One command, one call.
```

```quiz
id: eb-q7
question: An event trigger is created on sql_drop with a tag filter naming CREATE TABLE. What does the server do?
options:
  - text: Accepts it and stores it, and the trigger can never fire
    correct: true
    explain: The create succeeded, the catalogue row shows the event and the tag, and neither creating nor dropping a table produced a notice. The filter is not checked against the event, so a trigger that does nothing at all is a legal trigger and nothing announces it.
  - text: Refuses it, because the drop event cannot carry that tag
    why: The statement printed CREATE EVENT TRIGGER. Nothing was refused.
  - text: Accepts it and fires it for every drop, ignoring the filter
    why: The drop in that section produced no notice. The filter was applied.
  - text: Accepts it and rewrites the event to ddl_command_end
    why: The catalogue row still says sql_drop.
```

```quiz
id: eb-q8
question: What does a body get when it reads TG_WHEN inside an event trigger function?
options:
  - text: The ordinary error for a name that is not in scope, since only TG_EVENT and TG_TAG exist
    correct: true
    explain: The message is that the column does not exist, with a QUERY line showing the bare name, which is what any undefined identifier in a PL/pgSQL expression produces. An event trigger function has two special variables and nothing else, so anything more has to be queried.
  - text: The word before or after, depending on the event
    why: The variable does not exist here. That one belongs to an ordinary trigger function.
  - text: Null, since the value is undefined for an event trigger
    why: It is not a null value but an unknown name, and the statement failed with an error.
  - text: A dedicated error saying the variable is not available for event triggers
    why: There is no special message. It is the plain one for a name that is not in scope.
```

```quiz
id: eb-q9
question: A migration opens a transaction, creates a table and rolls back. What does an end event log table hold afterwards?
options:
  - text: Nothing, because the function runs inside the command's own transaction
    correct: true
    explain: The reading shows zero log rows and no table. That is right for a record of what the database looks like now and a hole in a record of what somebody tried to do, and the start event does not fill it because that row is rolled back too.
  - text: One row, because the trigger wrote it in a transaction of its own
    why: There is no separate transaction. The count afterwards is zero.
  - text: One row marked as rolled back
    why: Nothing was written, so there is nothing to mark.
  - text: Nothing, because the start event is the only one that logs a rollback
    why: The start event row is discarded by the same rollback. Neither event survives it.
```

```task
id: p-eb-create
title: "A trigger on a command, and what it may not be"
folder: /home/learner/lab/eb-create
timeout: 300
setup: |
  mkdir -p /home/learner/lab/eb-create
  rm -f /home/learner/lab/eb-create/catalogue.txt /home/learner/lab/eb-create/events.txt /home/learner/lab/eb-create/firing.txt /home/learner/lab/eb-create/refused.txt
goal: |
  Create your first event trigger, read where the server records it, and meet
  the four refusals that say what such a trigger is not.

  1. `catalogue.txt` -- how many event triggers the server ships with, the
     column names of the catalogue that holds them, whether that catalogue and
     the ordinary trigger catalogue are shared between databases, the count of
     pg_catalog functions that return the event trigger type, and the catalogue
     row of your own function
  2. `events.txt` -- each of the five event names accepted in turn, a name that
     is not one of them refused, and the count of event triggers left behind
  3. `firing.txt` -- the catalogue row of a trigger on the end event, the
     notices a CREATE and an ALTER raise, both events on one DROP, the one
     notice a failing command raises, and one call per command for a table with
     a serial and a unique index and for a CREATE TABLE AS
  4. `refused.txt` -- four refusals with their statuses, and no event trigger
     left at the end
hints:
  - 'Create each of the five events inside a transaction and roll it back, so none of them is left attached to the database you share with every other lesson.'
  - 'The login event fires for every connection, so never leave one of those behind: create it only inside a transaction you roll back.'
  - 'The server has no function that prints an event trigger definition back, so read the catalogue row column by column instead.'
  - 'A row level clause, a declared argument, a plain SQL body and a direct call are each refused in their own words, so capture every status beside its message.'
solution: |
  cd /home/learner/lab/eb-create
  rm -f catalogue.txt events.txt firing.txt refused.txt
  psql -w -q -c "set event_triggers = off" -c "do \$do\$ declare r record; begin for r in select evtname from pg_event_trigger where evtname like 'fa#_%' escape '#' loop execute format('drop event trigger %I', r.evtname); end loop; end \$do\$" 2>/dev/null
  psql -w -q -c "drop table if exists fa_t1, fa_t2 cascade" 2>/dev/null
  psql -w -q -c "drop function if exists fa_say() cascade" 2>/dev/null
  cat > fa1.sql <<'FA1'
  create function fa_say() returns event_trigger language plpgsql as $$
  begin
    raise notice 'fa_say event=% tag=%', tg_event, tg_tag;
  end;
  $$;
  FA1
  psql -w -q -f fa1.sql
  echo "the catalogue of event triggers:" > catalogue.txt
  psql -w -tA -c "select count(*) as event_triggers_here from pg_event_trigger" >> catalogue.txt
  psql -w -tA -c "select column_name from information_schema.columns where table_name = 'pg_event_trigger' order by ordinal_position" >> catalogue.txt
  psql -w -tA -F '|' -c "select relname, relisshared from pg_class where relname in ('pg_event_trigger', 'pg_trigger') order by 1" >> catalogue.txt
  psql -w -tA -F '|' -c "select (select count(*) from pg_proc where proname = 'pg_get_triggerdef') as prints_a_trigger, (select count(*) from pg_proc where proname = 'pg_get_eventtriggerdef') as prints_an_event_trigger" >> catalogue.txt
  echo "the function:" >> catalogue.txt
  psql -w -tA -F '|' -c "select proname, pronargs, prorettype::regtype::text, prokind, provolatile from pg_proc where proname = 'fa_say'" >> catalogue.txt
  psql -w -tA -F '|' -c "select proname, pronargs from pg_proc where prorettype = 'event_trigger'::regtype and pronamespace = 'pg_catalog'::regnamespace" >> catalogue.txt
  echo "the five event names, none of them left behind:" > events.txt
  for E in ddl_command_start ddl_command_end sql_drop table_rewrite login; do printf '%s ' "$E" >> events.txt; psql -w -q -c "begin" -c "create event trigger fa_probe on $E execute function fa_say()" -c "rollback"; echo accepted >> events.txt; done
  echo "and one that is not a name:" >> events.txt
  psql -w -c "begin" -c "create event trigger fa_probe on nonsense execute function fa_say()" -c "rollback" >> events.txt 2>&1
  psql -w -tA -c "select count(*) as event_triggers_left from pg_event_trigger" >> events.txt
  echo "one on the end event:" > firing.txt
  psql -w -q -c "create event trigger fa_end on ddl_command_end execute function fa_say()"
  psql -w -tA -F '|' -c "select evtname, evtevent, evtowner::regrole::text, evtfoid::regprocedure::text, evtenabled, evttags is null as no_tag_filter from pg_event_trigger where evtname = 'fa_end'" >> firing.txt
  psql -w -c "create table fa_t1 (id int)" >> firing.txt 2>&1
  psql -w -c "alter table fa_t1 add column name text" >> firing.txt 2>&1
  echo "and the start event beside it:" >> firing.txt
  psql -w -q -c "create event trigger fa_start on ddl_command_start execute function fa_say()"
  psql -w -c "drop table fa_t1" >> firing.txt 2>&1
  echo "a command that does not work:" >> firing.txt
  psql -w -c "drop table fa_nosuch" >> firing.txt 2>&1; echo "exit $?" >> firing.txt
  echo "one command, one call:" >> firing.txt
  psql -w -c "create table fa_t2 (id serial primary key, name text unique)" >> firing.txt 2>&1
  psql -w -c "create table fa_t1 as select 1 as x" >> firing.txt 2>&1
  psql -w -q -c "drop event trigger fa_start" -c "drop event trigger fa_end"
  echo "four refusals:" > refused.txt
  psql -w -c "select fa_say()" >> refused.txt 2>&1; echo "exit $?" >> refused.txt
  psql -w -c "create function fa_bad(text) returns event_trigger language plpgsql as 'begin end'" >> refused.txt 2>&1; echo "exit $?" >> refused.txt
  psql -w -c "create function fa_bad() returns event_trigger language sql as 'select 1'" >> refused.txt 2>&1; echo "exit $?" >> refused.txt
  psql -w -c "create event trigger fa_row on ddl_command_end for each row execute function fa_say()" >> refused.txt 2>&1; echo "exit $?" >> refused.txt
  psql -w -q -c "drop table if exists fa_t1, fa_t2 cascade" 2>/dev/null
  psql -w -q -c "drop function if exists fa_say() cascade" 2>/dev/null
  psql -w -tA -c "select count(*) as event_triggers_at_the_end from pg_event_trigger" >> refused.txt
checks:
  - name: "the catalogue and the function"
    run: cd /home/learner/lab/eb-create && test -s catalogue.txt && cat catalogue.txt
    expect: |
      the catalogue of event triggers:
      0
      oid
      evtname
      evtevent
      evtowner
      evtfoid
      evtenabled
      evttags
      pg_event_trigger|f
      pg_trigger|f
      2|0
      the function:
      fa_say|0|event_trigger|f|v
      event_trigger_in|1
  - name: "the five event names and the one that is not"
    run: cd /home/learner/lab/eb-create && test -s events.txt && cat events.txt
    expect: |
      the five event names, none of them left behind:
      ddl_command_start accepted
      ddl_command_end accepted
      sql_drop accepted
      table_rewrite accepted
      login accepted
      and one that is not a name:
      BEGIN
      ERROR:  unrecognized event name "nonsense"
      ROLLBACK
      0
  - name: "the trigger firing for four commands"
    run: cd /home/learner/lab/eb-create && test -s firing.txt && cat firing.txt
    expect: |
      one on the end event:
      fa_end|ddl_command_end|learner|fa_say()|O|t
      NOTICE:  fa_say event=ddl_command_end tag=CREATE TABLE
      CREATE TABLE
      NOTICE:  fa_say event=ddl_command_end tag=ALTER TABLE
      ALTER TABLE
      and the start event beside it:
      NOTICE:  fa_say event=ddl_command_start tag=DROP TABLE
      NOTICE:  fa_say event=ddl_command_end tag=DROP TABLE
      DROP TABLE
      a command that does not work:
      NOTICE:  fa_say event=ddl_command_start tag=DROP TABLE
      ERROR:  table "fa_nosuch" does not exist
      exit 1
      one command, one call:
      NOTICE:  fa_say event=ddl_command_start tag=CREATE TABLE
      NOTICE:  fa_say event=ddl_command_end tag=CREATE TABLE
      CREATE TABLE
      NOTICE:  fa_say event=ddl_command_start tag=CREATE TABLE AS
      NOTICE:  fa_say event=ddl_command_end tag=CREATE TABLE AS
      SELECT 1
  - name: "the four refusals"
    run: cd /home/learner/lab/eb-create && test -s refused.txt && cat refused.txt
    expect: |
      four refusals:
      ERROR:  trigger functions can only be called as triggers
      CONTEXT:  compilation of PL/pgSQL function "fa_say" near line 1
      exit 1
      ERROR:  event trigger functions cannot have declared arguments
      CONTEXT:  compilation of PL/pgSQL function "fa_bad" near line 1
      exit 1
      ERROR:  SQL functions cannot return type event_trigger
      exit 1
      ERROR:  syntax error at or near "for"
      LINE 1: create event trigger fa_row on ddl_command_end for each row ...
                                                             ^
      exit 1
      0
```

```task
id: p-eb-filter
title: "What is caught, what is not, and the tag filter"
folder: /home/learner/lab/eb-filter
timeout: 300
setup: |
  mkdir -p /home/learner/lab/eb-filter
  rm -f /home/learner/lab/eb-filter/caught.txt /home/learner/lab/eb-filter/ignored.txt /home/learner/lab/eb-filter/filter.txt /home/learner/lab/eb-filter/scope.txt
goal: |
  Find the boundary of the feature by reading which commands fire a trigger and
  which do not, then narrow one with a tag filter and read what the body may see.

  1. `caught.txt` -- the notices a COMMENT, a GRANT, a CREATE SCHEMA, a CREATE
     TABLE AS and a SELECT INTO raise, and the one a command assembled inside a
     function body raises
  2. `ignored.txt` -- six commands that raise nothing at all, and the three
     commands on an event trigger that raise nothing either
  3. `filter.txt` -- the catalogue row of a trigger with a tag filter, the three
     commands it was offered of which one is silent, three refusals with their
     statuses, and the two stored tag arrays of a filter written in lower case
     and one the event can never carry
  4. `scope.txt` -- the two errors a body gets for asking after a variable that
     does not exist, the notice a body that queries the catalogue raises, and the
     count of such triggers in this database and in another one
hints:
  - 'Statements that are not schema changes, and every command on a role, a database or a tablespace, raise nothing, so capture the command tag alone to prove it.'
  - 'A tag filter stores a text array, so read evttags from the catalogue rather than trusting what you typed.'
  - 'Only two variables exist in an event trigger body, so provoke the errors for the ones that do not and keep the QUERY and CONTEXT lines.'
  - 'An event trigger belongs to the database it was created in, so count them in this database and again in another to prove it.'
solution: |
  cd /home/learner/lab/eb-filter
  rm -f caught.txt ignored.txt filter.txt scope.txt
  psql -w -q -c "set event_triggers = off" -c "do \$do\$ declare r record; begin for r in select evtname from pg_event_trigger where evtname like 'fb#_%' escape '#' loop execute format('drop event trigger %I', r.evtname); end loop; end \$do\$" 2>/dev/null
  psql -w -q -c "drop schema if exists fb_s1 cascade" 2>/dev/null
  psql -w -q -c "drop table if exists fb_t1, fb_t2, fb_t3, fb_t4, fb_t5 cascade" 2>/dev/null
  psql -w -q -c "drop function if exists fb_say() cascade" 2>/dev/null
  psql -w -q -c "drop function if exists fb_when() cascade" 2>/dev/null
  psql -w -q -c "drop function if exists fb_relid() cascade" 2>/dev/null
  psql -w -q -c "drop function if exists fb_count() cascade" 2>/dev/null
  psql -w -q -c "drop role if exists fb_r1" 2>/dev/null
  cat > fb1.sql <<'FB1'
  create function fb_say() returns event_trigger language plpgsql as $$
  begin
    raise notice 'fb_say event=% tag=%', tg_event, tg_tag;
  end;
  $$;

  create function fb_when() returns event_trigger language plpgsql as $$
  begin
    raise notice 'when=%', tg_when;
  end;
  $$;

  create function fb_relid() returns event_trigger language plpgsql as $$
  begin
    raise notice 'relid=%', tg_relid;
  end;
  $$;

  create function fb_count() returns event_trigger language plpgsql as $$
  declare n int;
  begin
    select count(*) into n from pg_class;
    raise notice 'the body saw % relations while running for a %', n > 0, tg_tag;
  end;
  $$;
  FB1
  cat > fb2.sql <<'FB2'
  do $$
  begin
    execute 'create table fb_t2 (id int)';
  end;
  $$;
  FB2
  psql -w -q -f fb1.sql
  psql -w -q -c "create event trigger fb_both on ddl_command_end execute function fb_say()"
  psql -w -q -c "create table fb_t1 (id int)" 2>/dev/null
  echo "what counts as a schema change:" > caught.txt
  psql -w -c "comment on table fb_t1 is 'a note'" >> caught.txt 2>&1
  psql -w -c "grant select on fb_t1 to public" >> caught.txt 2>&1
  psql -w -c "create schema fb_s1 create table fb_in (id int)" >> caught.txt 2>&1
  psql -w -c "create table fb_t3 as select 1 as x" >> caught.txt 2>&1
  psql -w -c "select 1 into fb_t2" >> caught.txt 2>&1
  psql -w -q -c "drop table fb_t2" 2>/dev/null
  echo "and a command assembled by a function:" >> caught.txt
  cat fb2.sql >> caught.txt
  psql -w -f fb2.sql >> caught.txt 2>&1
  echo "what does not fire it:" > ignored.txt
  psql -w -c "analyze fb_t1" >> ignored.txt 2>&1
  psql -w -c "vacuum fb_t1" >> ignored.txt 2>&1
  psql -w -c "set search_path = public" >> ignored.txt 2>&1
  psql -w -c "create role fb_r1" >> ignored.txt 2>&1
  psql -w -c "alter role fb_r1 nologin" >> ignored.txt 2>&1
  psql -w -c "drop role fb_r1" >> ignored.txt 2>&1
  echo "and a command on an event trigger:" >> ignored.txt
  psql -w -c "create event trigger fb_spare on ddl_command_end execute function fb_say()" >> ignored.txt 2>&1
  psql -w -c "alter event trigger fb_spare disable" >> ignored.txt 2>&1
  psql -w -c "drop event trigger fb_spare" >> ignored.txt 2>&1
  psql -w -q -c "drop event trigger fb_both"
  echo "a trigger with a tag filter:" > filter.txt
  psql -w -q -c "create event trigger fb_tag on ddl_command_end when tag in ('CREATE TABLE', 'DROP TABLE') execute function fb_say()"
  psql -w -tA -F '|' -c "select evtname, evtevent, evttags from pg_event_trigger where evtname = 'fb_tag'" >> filter.txt
  psql -w -c "create table fb_t4 (id int)" >> filter.txt 2>&1
  psql -w -c "alter table fb_t4 add column b int" >> filter.txt 2>&1
  psql -w -c "drop table fb_t4" >> filter.txt 2>&1
  echo "three refusals:" >> filter.txt
  psql -w -c "create event trigger fb_wrong on ddl_command_end when tag in ('CREATE WIDGET') execute function fb_say()" >> filter.txt 2>&1; echo "exit $?" >> filter.txt
  psql -w -c "create event trigger fb_wrong on ddl_command_end when nosuch in ('CREATE TABLE') execute function fb_say()" >> filter.txt 2>&1; echo "exit $?" >> filter.txt
  psql -w -c "create event trigger fb_wrong on ddl_command_start when tag in ('SELECT') execute function fb_say()" >> filter.txt 2>&1; echo "exit $?" >> filter.txt
  echo "a tag in the wrong case, and one the event can never carry:" >> filter.txt
  psql -w -q -c "create event trigger fb_lower on ddl_command_end when tag in ('create index') execute function fb_say()"
  psql -w -q -c "create event trigger fb_never on sql_drop when tag in ('CREATE TABLE') execute function fb_say()"
  psql -w -tA -F '|' -c "select evtname, evtevent, evttags from pg_event_trigger where evtname in ('fb_lower', 'fb_never') order by 1" >> filter.txt
  psql -w -q -c "drop event trigger fb_tag" -c "drop event trigger fb_lower"
  psql -w -c "create table fb_t4 (id int)" >> filter.txt 2>&1
  psql -w -c "drop table fb_t4" >> filter.txt 2>&1
  psql -w -q -c "drop event trigger fb_never"
  echo "what the body may read:" > scope.txt
  psql -w -q -c "create event trigger fb_e1 on ddl_command_end execute function fb_when()"
  psql -w -c "create table fb_t5 (id int)" >> scope.txt 2>&1; echo "exit $?" >> scope.txt
  psql -w -q -c "drop event trigger fb_e1" -c "create event trigger fb_e1 on ddl_command_end execute function fb_relid()"
  psql -w -c "create table fb_t5 (id int)" >> scope.txt 2>&1; echo "exit $?" >> scope.txt
  psql -w -q -c "drop event trigger fb_e1" -c "create event trigger fb_e1 on ddl_command_end execute function fb_count()"
  psql -w -c "create table fb_t5 (id int)" >> scope.txt 2>&1
  echo "and the one place it is visible:" >> scope.txt
  psql -w -tA -F '|' -c "select count(*) as in_this_database from pg_event_trigger" >> scope.txt
  psql -w -tA -d postgres -F '|' -c "select count(*) as in_the_postgres_database from pg_event_trigger" >> scope.txt
  psql -w -q -c "drop event trigger fb_e1"
  psql -w -q -c "drop schema if exists fb_s1 cascade" 2>/dev/null
  psql -w -q -c "drop table if exists fb_t1, fb_t5, fb_t3 cascade" 2>/dev/null
  psql -w -q -c "drop function if exists fb_say() cascade; drop function if exists fb_when() cascade; drop function if exists fb_relid() cascade; drop function if exists fb_count() cascade" 2>/dev/null
  psql -w -tA -c "select count(*) as event_triggers_at_the_end from pg_event_trigger" >> scope.txt
checks:
  - name: "the commands that are caught"
    run: cd /home/learner/lab/eb-filter && test -s caught.txt && cat caught.txt
    expect: |
      what counts as a schema change:
      NOTICE:  fb_say event=ddl_command_end tag=COMMENT
      COMMENT
      NOTICE:  fb_say event=ddl_command_end tag=GRANT
      GRANT
      NOTICE:  fb_say event=ddl_command_end tag=CREATE SCHEMA
      CREATE SCHEMA
      NOTICE:  fb_say event=ddl_command_end tag=CREATE TABLE AS
      SELECT 1
      NOTICE:  fb_say event=ddl_command_end tag=SELECT INTO
      SELECT 1
      and a command assembled by a function:
      do $$
      begin
        execute 'create table fb_t2 (id int)';
      end;
      $$;
      psql:fb2.sql:5: NOTICE:  fb_say event=ddl_command_end tag=CREATE TABLE
      DO
  - name: "the commands that are not"
    run: cd /home/learner/lab/eb-filter && test -s ignored.txt && cat ignored.txt
    expect: |
      what does not fire it:
      ANALYZE
      VACUUM
      SET
      CREATE ROLE
      ALTER ROLE
      DROP ROLE
      and a command on an event trigger:
      CREATE EVENT TRIGGER
      ALTER EVENT TRIGGER
      DROP EVENT TRIGGER
  - name: "the tag filter and its refusals"
    run: cd /home/learner/lab/eb-filter && test -s filter.txt && cat filter.txt
    expect: |
      a trigger with a tag filter:
      fb_tag|ddl_command_end|{"CREATE TABLE","DROP TABLE"}
      NOTICE:  fb_say event=ddl_command_end tag=CREATE TABLE
      CREATE TABLE
      ALTER TABLE
      NOTICE:  fb_say event=ddl_command_end tag=DROP TABLE
      DROP TABLE
      three refusals:
      ERROR:  filter value "CREATE WIDGET" not recognized for filter variable "tag"
      exit 1
      ERROR:  unrecognized filter variable "nosuch"
      exit 1
      ERROR:  event triggers are not supported for SELECT
      exit 1
      a tag in the wrong case, and one the event can never carry:
      fb_lower|ddl_command_end|{"CREATE INDEX"}
      fb_never|sql_drop|{"CREATE TABLE"}
      CREATE TABLE
      DROP TABLE
  - name: "what the body may read, and where the trigger lives"
    run: cd /home/learner/lab/eb-filter && test -s scope.txt && cat scope.txt
    expect: |
      what the body may read:
      ERROR:  column "tg_when" does not exist
      LINE 1: tg_when
              ^
      QUERY:  tg_when
      CONTEXT:  PL/pgSQL function fb_when() line 3 at RAISE
      exit 1
      ERROR:  column "tg_relid" does not exist
      LINE 1: tg_relid
              ^
      QUERY:  tg_relid
      CONTEXT:  PL/pgSQL function fb_relid() line 3 at RAISE
      exit 1
      NOTICE:  the body saw t relations while running for a CREATE TABLE
      CREATE TABLE
      and the one place it is visible:
      1
      0
      0
```

```task
id: p-eb-log
title: "A log of every schema change, and the one switch that stops it"
folder: /home/learner/lab/eb-log
timeout: 300
setup: |
  mkdir -p /home/learner/lab/eb-log
  rm -f /home/learner/lab/eb-log/log.txt /home/learner/lab/eb-log/rollback.txt /home/learner/lab/eb-log/limits.txt /home/learner/lab/eb-log/other.txt
goal: |
  Build the thing most people create an event trigger for, a table that records
  every schema change, then read the three things that defeat it.

  1. `log.txt` -- the log table and the function that fills it, the catalogue row
     of the trigger, the rows one transaction of three schema changes leaves with
     the count of transactions and of transaction timestamps behind them, and the
     rows and sessions two separate commands leave
  2. `rollback.txt` -- the rows a rolled back command leaves and whether its
     table exists, the catalogue entry of the switch that turns every event
     trigger off, and the rows and the table a command run with it off leaves
  3. `limits.txt` -- which of two roles is a superuser, the two refusals a
     non-superuser meets creating one and owning one, the four states of the
     enabled column, the two lines a schema dump prints for it, and no event
     trigger left at the end
  4. `other.txt` -- what MySQL refuses and what it calls an event instead, and
     the two statements SQLite refuses with the count of authorizer functions it
     lists
hints:
  - 'Store the transaction timestamp rather than the wall clock, so the rows of one transaction can be grouped by a value that is the same for all of them.'
  - 'The transaction identifier is what groups the rows of one transaction, so print the count of distinct identifiers rather than the identifiers themselves.'
  - 'The switch is a superuser setting, so read its row in pg_settings and then set it in the same session as the command it has to stop.'
  - 'MySQL has no trigger on a schema change at all, and what it calls an event is a scheduled job, so read the events view rather than the triggers view.'
solution: |
  cd /home/learner/lab/eb-log
  rm -f log.txt rollback.txt limits.txt other.txt
  psql -w -q -c "set event_triggers = off" -c "do \$do\$ declare r record; begin for r in select evtname from pg_event_trigger where evtname like 'fc#_%' escape '#' loop execute format('drop event trigger %I', r.evtname); end loop; end \$do\$" 2>/dev/null
  psql -w -q -c "drop table if exists fc_log, fc_t1 cascade" 2>/dev/null
  psql -w -q -c "drop function if exists fc_rec() cascade" 2>/dev/null
  psql -w -q -c "drop function if exists fc_say() cascade" 2>/dev/null
  psql -w -q -c "drop owned by fc_r1 cascade" 2>/dev/null
  psql -w -q -c "drop role if exists fc_r1" 2>/dev/null
  psql -w -q -c "create role fc_r1"
  cat > fc1.sql <<'FC1'
  create table fc_log (
    id     bigserial primary key,
    at     timestamptz,
    pid    int,
    who    text,
    event  text,
    tag    text,
    txid   bigint
  );

  create function fc_rec() returns event_trigger language plpgsql as $$
  begin
    insert into fc_log (at, pid, who, event, tag, txid)
    values (transaction_timestamp(), pg_backend_pid(), current_user,
            tg_event, tg_tag, pg_current_xact_id()::text::bigint);
  end;
  $$;

  create function fc_say() returns event_trigger language plpgsql as $$
  begin
    raise notice 'fc_say ran for a %', tg_tag;
  end;
  $$;
  FC1
  psql -w -q -f fc1.sql
  echo "the log and the trigger that fills it:" > log.txt
  cat fc1.sql >> log.txt
  psql -w -c "create event trigger fc_rl on ddl_command_end execute function fc_rec()" >> log.txt 2>&1
  psql -w -tA -F '|' -c "select evtname, evtevent, evtfoid::regprocedure::text, evtenabled from pg_event_trigger where evtname = 'fc_rl'" >> log.txt
  echo "one transaction of three schema changes:" >> log.txt
  psql -w -q -c "begin" -c "create table fc_t1 (id int)" -c "alter table fc_t1 add column b int" -c "drop table fc_t1" -c "commit"
  psql -w -tA -F '|' -c "select row_number() over (order by id) as n, who, event, tag from fc_log order by id" >> log.txt
  psql -w -tA -F '|' -c "select count(*) as log_rows, count(distinct txid) as transactions, count(distinct at) as transaction_timestamps from fc_log" >> log.txt
  echo "and two sessions:" >> log.txt
  psql -w -q -c "truncate fc_log"
  psql -w -q -c "create table fc_t1 (id int)"
  psql -w -q -c "drop table fc_t1"
  psql -w -tA -F '|' -c "select count(*) as log_rows, count(distinct pid) as sessions from fc_log" >> log.txt
  echo "a command that was rolled back:" > rollback.txt
  psql -w -q -c "truncate fc_log"
  psql -w -q -c "begin" -c "create table fc_t1 (id int)" -c "rollback"
  psql -w -tA -F '|' -c "select (select count(*) from fc_log) as log_rows, (select count(*) from pg_class where relname = 'fc_t1') as tables_named_fc_t1" >> rollback.txt
  echo "and one made with the switch off:" >> rollback.txt
  psql -w -tA -F '|' -c "select name, setting, context, vartype from pg_settings where name = 'event_triggers'" >> rollback.txt
  psql -w -c "set event_triggers = off" -c "create table fc_t1 (id int)" >> rollback.txt 2>&1
  psql -w -tA -F '|' -c "select (select count(*) from fc_log) as log_rows, (select count(*) from pg_class where relname = 'fc_t1') as tables_named_fc_t1" >> rollback.txt
  psql -w -q -c "drop table fc_t1" 2>/dev/null
  echo "who may create one, and who may own one:" > limits.txt
  psql -w -tA -F '|' -c "select rolname, rolsuper from pg_roles where rolname in ('learner', 'fc_r1') order by 1" >> limits.txt
  psql -w -c "set role fc_r1" -c "create event trigger fc_mine on ddl_command_end execute function fc_say()" >> limits.txt 2>&1; echo "exit $?" >> limits.txt
  psql -w -c "alter event trigger fc_rl owner to fc_r1" >> limits.txt 2>&1; echo "exit $?" >> limits.txt
  echo "the four states of the enabled column:" >> limits.txt
  for S in disable "enable replica" "enable always" enable; do psql -w -q -c "alter event trigger fc_rl $S"; psql -w -tA -F '|' -c "select evtname, evtenabled from pg_event_trigger where evtname = 'fc_rl'" >> limits.txt; done
  echo "and the only way to print one back:" >> limits.txt
  pg_dump -s learner 2>/dev/null | grep -A 1 "CREATE EVENT TRIGGER" >> limits.txt
  psql -w -q -c "drop event trigger fc_rl"
  psql -w -tA -c "select count(*) as event_triggers_at_the_end from pg_event_trigger" >> limits.txt
  echo "what MySQL has:" > other.txt
  mysql learner -e "create trigger fc_d1 after create table on learner for each statement begin end" >> other.txt 2>&1; echo "exit $?" >> other.txt
  mysql learner -e "select count(*) as n from information_schema.triggers where event_manipulation not in ('INSERT', 'UPDATE', 'DELETE')" >> other.txt 2>&1
  mysql learner -e "select distinct action_orientation from information_schema.triggers" >> other.txt 2>&1
  echo "and what it calls an event:" >> other.txt
  mysql learner -e "drop event if exists fc_ev; create event fc_ev on schedule every 1 hour do select 1" >> other.txt 2>&1; echo "exit $?" >> other.txt
  mysql learner -e "select event_name, event_type, interval_value, interval_field, status from information_schema.events where event_schema = 'learner'" >> other.txt 2>&1
  mysql learner -e "drop event fc_ev" >> other.txt 2>&1
  echo "what SQLite has:" >> other.txt
  rm -f fc.db
  sqlite3 fc.db "create table fc_t (id int)" 2>/dev/null
  sqlite3 fc.db "create trigger fc_dt after create table on fc_t begin select 1; end" >> other.txt 2>&1; echo "exit $?" >> other.txt
  sqlite3 fc.db "create event trigger fc_dt on ddl_command_end" >> other.txt 2>&1; echo "exit $?" >> other.txt
  sqlite3 fc.db "select count(*) as authorizer_functions from pragma_function_list where name like '%author%'" >> other.txt 2>&1
  psql -w -q -c "drop table if exists fc_log, fc_t1 cascade" 2>/dev/null
  psql -w -q -c "drop function if exists fc_rec() cascade; drop function if exists fc_say() cascade" 2>/dev/null
  psql -w -q -c "drop owned by fc_r1 cascade" 2>/dev/null
  psql -w -q -c "drop role if exists fc_r1" 2>/dev/null
checks:
  - name: "the log of three schema changes"
    run: cd /home/learner/lab/eb-log && test -s log.txt && cat log.txt
    expect: |
      the log and the trigger that fills it:
      create table fc_log (
        id     bigserial primary key,
        at     timestamptz,
        pid    int,
        who    text,
        event  text,
        tag    text,
        txid   bigint
      );

      create function fc_rec() returns event_trigger language plpgsql as $$
      begin
        insert into fc_log (at, pid, who, event, tag, txid)
        values (transaction_timestamp(), pg_backend_pid(), current_user,
                tg_event, tg_tag, pg_current_xact_id()::text::bigint);
      end;
      $$;

      create function fc_say() returns event_trigger language plpgsql as $$
      begin
        raise notice 'fc_say ran for a %', tg_tag;
      end;
      $$;
      CREATE EVENT TRIGGER
      fc_rl|ddl_command_end|fc_rec()|O
      one transaction of three schema changes:
      1|learner|ddl_command_end|CREATE TABLE
      2|learner|ddl_command_end|ALTER TABLE
      3|learner|ddl_command_end|DROP TABLE
      3|1|1
      and two sessions:
      2|2
  - name: "the rollback and the switch"
    run: cd /home/learner/lab/eb-log && test -s rollback.txt && cat rollback.txt
    expect: |
      a command that was rolled back:
      0|0
      and one made with the switch off:
      event_triggers|on|superuser|bool
      SET
      CREATE TABLE
      0|1
  - name: "who may create one, and the four states"
    run: cd /home/learner/lab/eb-log && test -s limits.txt && cat limits.txt
    expect: |
      who may create one, and who may own one:
      fc_r1|f
      learner|t
      SET
      ERROR:  permission denied to create event trigger "fc_mine"
      HINT:  Must be superuser to create an event trigger.
      exit 1
      ERROR:  permission denied to change owner of event trigger "fc_rl"
      HINT:  The owner of an event trigger must be a superuser.
      exit 1
      the four states of the enabled column:
      fc_rl|D
      fc_rl|R
      fc_rl|A
      fc_rl|O
      and the only way to print one back:
      CREATE EVENT TRIGGER fc_rl ON ddl_command_end
         EXECUTE FUNCTION public.fc_rec();
      0
  - name: "the same job in MySQL and in SQLite"
    run: cd /home/learner/lab/eb-log && test -s other.txt && cat other.txt
    expect: |
      what MySQL has:
      ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'create table on learner for each statement begin end' at line 1
      exit 1
      n
      0
      ACTION_ORIENTATION
      ROW
      and what it calls an event:
      exit 0
      EVENT_NAME	EVENT_TYPE	INTERVAL_VALUE	INTERVAL_FIELD	STATUS
      fc_ev	RECURRING	1	HOUR	ENABLED
      what SQLite has:
      Error: in prepare, near "create": syntax error
        create trigger fc_dt after create table on fc_t begin select 1; end
                     error here ---^
      exit 1
      Error: in prepare, near "event": syntax error
        create event trigger fc_dt on ddl_command_end
               ^--- error here
      exit 1
      0
```
