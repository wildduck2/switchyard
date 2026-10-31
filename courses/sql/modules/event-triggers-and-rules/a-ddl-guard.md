---
id: a-ddl-guard
title: "A DDL guard"
summary: "Refuse a command with an event trigger, name the object it was about to touch, and say what no event trigger sees."
minutes: 40
objectives:
  - "Refuse a command from an event trigger, and read the error the client gets"
  - "Name the object a drop was about to remove, and tell the named one from the rest"
  - "Say which commands no event trigger ever sees"
  - "Say who can get past a guard, and how"
  - "Say what a guard does to a restore, and what the other two engines offer instead"
---

The two lessons before this one read. This one refuses.

An event trigger body that raises an exception aborts the command that fired
it, because the body runs inside that command's own transaction. That is the
whole mechanism, and it is two lines long. Everything else in this lesson is
about the questions the two lines leave open: which commands the guard sees,
which object it is being asked about, who can get round it, and what happens
the next time somebody restores a dump into the database.

The lab is the course database with one table of five rows, a schema holding a
second table, and a login role that owns nothing. Every function body is
written into a file first so it can be read before it is created, and the file
is at `/home/learner/lab/et-guard/gd1.sql`. Beside them are the course MySQL
server and a SQLite file for the two comparisons, which land in the same place
this time, since neither engine has a trigger on a schema change and both
answer the question with something else entirely.

## Privileges first

Before writing a guard, it is worth being clear about what the privilege
system already refuses, because a rule that privileges can state belongs in
privileges. The role `gd_r1` exists, can log in, and owns nothing. Ask it to
drop the table.

```console runnable
$ psql -w -c "set role gd_r1" -c "drop table gd_t1" 2>&1; echo "exit $?"
SET
ERROR:  must be owner of table gd_t1
exit 1
```

The refusal does not come from a privilege at all. There is no DROP privilege
in the server to grant or revoke: the right to drop a table is ownership, so
the message says the role must be the owner. ALTER TABLE is the same.

```console runnable
$ psql -w -c "set role gd_r1" -c "alter table gd_t1 add column note text" 2>&1; echo "exit $?"
SET
ERROR:  must be owner of table gd_t1
exit 1
```

TRUNCATE is different, because truncating is a privilege that can be granted,
and `gd_r1` was granted SELECT and INSERT and not that one.

```console runnable
$ psql -w -c "set role gd_r1" -c "truncate gd_t1" 2>&1; echo "exit $?"
SET
ERROR:  permission denied for table gd_t1
exit 1
```

So the schema is already safe from everybody who is not its owner, and it has
been since the module on [[roles-and-security]]. What privileges cannot do is
stop the owner, and the owner is the account the migration runs as, the
account the console is logged in as at two in the morning, and the account
that has just typed the name of the wrong table. That is who a guard is for.

## A guard on the start event

The body is three lines. It raises an exception, it chooses the error code it
raises with, and it attaches a hint.

```console runnable
$ sed -n '1,7p' gd1.sql
create function gd_no_drop() returns event_trigger language plpgsql as $$
begin
  raise exception 'dropping a table is not allowed in this database'
    using errcode = 'insufficient_privilege',
          hint = 'set gd.allow to on for the transaction, or ask the owner';
end;
$$;
```

Two details are worth copying. The error code is the one the server uses for a
privilege refusal, so a client that already handles a refusal handles this one
without being taught anything new. The hint is a line the client prints below
the message, which is where an instruction belongs: a message says what
happened, a hint says what to do about it.

Create all nine of the lesson's functions in one go, and count them.

```console runnable
$ psql -w -q -f gd1.sql && psql -w -d learner -tAc "select count(*) as functions from pg_proc where proname like 'gd#_%' escape '#' and pronamespace = 'public'::regnamespace"
9
```

Now attach the first one. The event is the start of the command, and the filter
names the one command tag the guard is about.

```console runnable
$ psql -w -c "create event trigger gd_e1 on ddl_command_start when tag in ('DROP TABLE') execute function gd_no_drop()"
CREATE EVENT TRIGGER
```

The catalogue row has the event, the enabled state, and the tag array the
filter was stored as.

```console runnable
$ psql -w -d learner -tAc "select evtname, evtevent, evtenabled, evttags from pg_event_trigger"
gd_e1|ddl_command_start|O|{"DROP TABLE"}
```

That is the guard. Ask for the drop.

```console runnable
$ psql -w -c "drop table gd_t1" 2>&1; echo "exit $?"
ERROR:  dropping a table is not allowed in this database
HINT:  set gd.allow to on for the transaction, or ask the owner
CONTEXT:  PL/pgSQL function gd_no_drop() line 3 at RAISE
exit 1
```

Three lines reach the client: the message, the hint, and a context line naming
the function and the line of the body that raised. The exit status is one, so a
script that checks statuses stops here.

Read the same refusal as its error code alone, through psql's verbosity
setting.

```console runnable
$ psql -w --set=VERBOSITY=sqlstate -c "drop table gd_t1" 2>&1; echo "exit $?"
ERROR:  42501
exit 1
```

Code 42501 is the class a client library turns into its own permission error.
Nothing in the code says an event trigger was involved, which is the point: to
the client this is a refusal like any other.

The table is still there.

```console runnable
$ psql -w -d learner -tAc "select count(*) as gd_t1_left from pg_class where relname = 'gd_t1'"
1
```

The guard is also exactly as narrow as its filter. A CREATE TABLE is not a
DROP TABLE, so nothing fires.

```console runnable
$ psql -w -c "create table gd_t2 (id int)" 2>&1; echo "exit $?"
CREATE TABLE
exit 0
```

Neither does an ALTER TABLE, which is worth saying out loud, because an ALTER
TABLE that drops a column destroys as much data as a DROP TABLE does. A guard
whose filter names one tag protects against one tag.

```console runnable
$ psql -w -c "alter table gd_t1 add column note text" 2>&1; echo "exit $?"
ALTER TABLE
exit 0
```

## The same refusal at the end

The end event can refuse too. The body is one line this time.

```console runnable
$ sed -n '9,13p' gd1.sql
create function gd_end() returns event_trigger language plpgsql as $$
begin
  raise exception 'refused at the end of the command';
end;
$$;
```

Swap the trigger over.

```console runnable
$ psql -w -c "drop event trigger gd_e1" -c "create event trigger gd_e2 on ddl_command_end when tag in ('DROP TABLE') execute function gd_end()"
DROP EVENT TRIGGER
CREATE EVENT TRIGGER
```

Drop a table that does exist.

```console runnable
$ psql -w -c "drop table gd_t2" 2>&1; echo "exit $?"
ERROR:  refused at the end of the command
CONTEXT:  PL/pgSQL function gd_end() line 3 at RAISE
exit 1
```

```console runnable
$ psql -w -d learner -tAc "select count(*) as gd_t2_left from pg_class where relname = 'gd_t2'"
1
```

The table is still there, which surprises people the first time. The end event
fires after the server has done the work, so the row in the catalogue had
already been removed when the body ran. It was removed inside the command's
transaction, and raising rolled that transaction back along with everything
else the command had done.

So both events refuse, and the difference is not whether the refusal works. It
is how much the server did first. The start event refuses before any of the
work, which for a DROP TABLE is nothing much and for an ALTER TABLE that
rewrites a hundred gigabytes is an afternoon. Put a guard on the start event
and a log on the end one.

## Which object the command touched

Neither of the two triggers so far knew what it was refusing. The start event
sees only the tag, and so does the end event unless it calls the functions from
the lesson before this one. For a drop, the object list lives in the third
event, and this body reads it.

```console runnable
$ sed -n '15,25p' gd1.sql
create function gd_orig() returns event_trigger language plpgsql as $$
declare r record;
begin
  for r in select * from pg_event_trigger_dropped_objects() where original loop
    if r.schema_name = 'gd_s1' then
      raise exception 'the object % is protected', r.object_identity
        using errcode = 'insufficient_privilege';
    end if;
  end loop;
end;
$$;
```

The body loops over the dropped objects, keeps the ones the statement itself
named, and raises if one of them is in the protected schema. Attach it to the
drop event, which takes no filter.

```console runnable
$ psql -w -c "drop event trigger gd_e2" -c "create event trigger gd_e3 on sql_drop execute function gd_orig()"
DROP EVENT TRIGGER
CREATE EVENT TRIGGER
```

A direct drop of the protected table is refused.

```console runnable
$ psql -w -c "drop table gd_s1.gd_t3" 2>&1; echo "exit $?"
ERROR:  the object gd_s1.gd_t3 is protected
CONTEXT:  PL/pgSQL function gd_orig() line 6 at RAISE
exit 1
```

A table in another schema is not.

```console runnable
$ psql -w -c "drop table gd_t2" 2>&1; echo "exit $?"
DROP TABLE
exit 0
```

Now the hole. Drop the whole schema with CASCADE.

```console runnable
$ psql -w -c "drop schema gd_s1 cascade" 2>&1; echo "exit $?"
NOTICE:  drop cascades to table gd_s1.gd_t3
DROP SCHEMA
exit 0
```

That exited zero. The NOTICE is the server saying it is going to drop the
table as well, and it did.

```console runnable
$ psql -w -d learner -tAc "select (select count(*) from pg_namespace where nspname = 'gd_s1') as schema_left, (select count(*) from pg_class where relname = 'gd_t3') as table_left"
0|0
```

Both counts are zero: the schema is gone and so is the table the guard was
written to protect. The reason is in the filter. In a cascade the object the
statement named is the schema, and the table was dropped because it depended
on the schema, so for the table the original flag is false and the loop skipped
it.

## The filter that let a cascade through

Put the schema and the table back.

```console runnable
$ psql -w -c "create schema gd_s1" -c "create table gd_s1.gd_t3 (id int, name text)"
CREATE SCHEMA
CREATE TABLE
```

The fix is to drop the filter and look at every object the drop removed, named
or not. The body also reports the flag it is no longer filtering on, so the
reading says which case it caught.

```console runnable
$ sed -n '27,38p' gd1.sql
create function gd_all() returns event_trigger language plpgsql as $$
declare r record;
begin
  for r in select * from pg_event_trigger_dropped_objects() loop
    if r.schema_name = 'gd_s1' and r.object_type in ('table', 'view') then
      raise exception 'the object % is protected', r.object_identity
        using errcode = 'insufficient_privilege',
              detail = format('named by the statement: %s', r.original);
    end if;
  end loop;
end;
$$;
```

```console runnable
$ psql -w -c "drop event trigger gd_e3" -c "create event trigger gd_e4 on sql_drop execute function gd_all()"
DROP EVENT TRIGGER
CREATE EVENT TRIGGER
```

```console runnable
$ psql -w -c "drop schema gd_s1 cascade" 2>&1; echo "exit $?"
NOTICE:  drop cascades to table gd_s1.gd_t3
ERROR:  the object gd_s1.gd_t3 is protected
DETAIL:  named by the statement: f
CONTEXT:  PL/pgSQL function gd_all() line 6 at RAISE
exit 1
```

Now the cascade is refused and the detail line says the object was not the one
the statement named. The schema and the table are both still there.

```console runnable
$ psql -w -d learner -tAc "select (select count(*) from pg_namespace where nspname = 'gd_s1') as schema_left, (select count(*) from pg_class where relname = 'gd_t3') as table_left"
1|1
```

The same guard refuses the direct drop, and the detail line says the opposite.

```console runnable
$ psql -w -c "drop table gd_s1.gd_t3" 2>&1; echo "exit $?"
ERROR:  the object gd_s1.gd_t3 is protected
DETAIL:  named by the statement: t
CONTEXT:  PL/pgSQL function gd_all() line 6 at RAISE
exit 1
```

This is the general lesson about the drop event, and it is easy to get wrong in
the direction that looks safe. A guard that filters on the original flag
protects an object against being named. It does not protect it against being
dropped, because most of the ways an object gets dropped do not name it: a
cascade from its schema, a cascade from a type it uses, the drop of an
extension that owns it. Protecting an object means looking at every row.

## A column that may not be dropped

The drop event sees more than tables. A dropped column is an object in its own
right, with a type of its own, and this body refuses every one of them.

```console runnable
$ sed -n '40,49p' gd1.sql
create function gd_col() returns event_trigger language plpgsql as $$
declare r record;
begin
  for r in select * from pg_event_trigger_dropped_objects()
           where object_type = 'table column' loop
    raise exception 'the column % may not be dropped', r.object_identity
      using errcode = 'insufficient_privilege';
  end loop;
end;
$$;
```

```console runnable
$ psql -w -c "drop event trigger gd_e4" -c "create event trigger gd_e5 on sql_drop execute function gd_col()"
DROP EVENT TRIGGER
CREATE EVENT TRIGGER
```

```console runnable
$ psql -w -c "alter table gd_t1 drop column note" 2>&1; echo "exit $?"
ERROR:  the column public.gd_t1.note may not be dropped
CONTEXT:  PL/pgSQL function gd_col() line 6 at RAISE
exit 1
```

The identity names the table and the column, which is the thing the end event
cannot tell you: as the lesson before this one measured, an ALTER TABLE that
drops a column reports the table in the end event and never the column. Only
the drop event has the column.

Adding a column is not dropping one, so it goes through.

```console runnable
$ psql -w -c "alter table gd_t1 add column note2 text" 2>&1; echo "exit $?"
ALTER TABLE
exit 0
```

```console runnable
$ psql -w -d learner -tAc "select attname from pg_attribute where attrelid = 'gd_t1'::regclass and attnum > 0 and not attisdropped order by attnum"
id
name
note
note2
```

## A way past your own guard

A guard that cannot be waived is a guard somebody will drop. This body reads a
setting before refusing, so the person who meant it can say so.

```console runnable
$ sed -n '51,59p' gd1.sql
create function gd_wave() returns event_trigger language plpgsql as $$
begin
  if coalesce(current_setting('gd.allow', true), 'off') = 'on' then
    raise notice 'the guard was waved through';
    return;
  end if;
  raise exception 'dropping a table is not allowed in this database';
end;
$$;
```

The function behind it takes two arguments, and the second one is why this
works: with true as the second argument, a setting that has never been set
returns null instead of raising an error, so the coalesce turns an unset
variable into the string off.

```console runnable
$ psql -w -c "drop event trigger gd_e5" -c "create event trigger gd_e6 on ddl_command_start when tag in ('DROP TABLE') execute function gd_wave()"
DROP EVENT TRIGGER
CREATE EVENT TRIGGER
```

```console runnable
$ psql -w -c "create table gd_t4 (id int)" 2>&1; echo "exit $?"
CREATE TABLE
exit 0
```

```console runnable
$ psql -w -c "drop table gd_t4" 2>&1; echo "exit $?"
ERROR:  dropping a table is not allowed in this database
CONTEXT:  PL/pgSQL function gd_wave() line 7 at RAISE
exit 1
```

Set the variable in the same session, and the drop goes through with a notice
saying so.

```console runnable
$ psql -w -c "set gd.allow = 'on'" -c "drop table gd_t4" 2>&1; echo "exit $?"
SET
NOTICE:  the guard was waved through
DROP TABLE
exit 0
```

```console runnable
$ psql -w -d learner -tAc "select count(*) as gd_t4_left from pg_class where relname = 'gd_t4'"
0
```

Be honest about what that is. A setting under a prefix of your own needs no
privilege at all: any session can set `gd.allow`, so the hatch is open to
everybody the guard applies to. It is a seatbelt against your own typing, not
a wall. A wall is a privilege, and the first section of this lesson is where
the walls are.

## Who typed the command

A guard can also exempt a role, and there are two names to choose between. This
body prints both and refuses on one of them.

```console runnable
$ sed -n '61,69p' gd1.sql
create function gd_who() returns event_trigger language plpgsql as $$
begin
  raise notice 'session user %, current user %, tag %',
    session_user, current_user, tg_tag;
  if session_user <> 'learner' then
    raise exception 'only the lab owner may change the schema';
  end if;
end;
$$;
```

```console runnable
$ psql -w -c "drop event trigger gd_e6" -c "create event trigger gd_e7 on ddl_command_start execute function gd_who()"
DROP EVENT TRIGGER
CREATE EVENT TRIGGER
```

As the owner, both names are the same.

```console runnable
$ psql -w -c "create table gd_t5 (id int)" 2>&1; echo "exit $?"
NOTICE:  session user learner, current user learner, tag CREATE TABLE
CREATE TABLE
exit 0
```

SET ROLE changes one of them and not the other.

```console runnable
$ psql -w -c "set role gd_r1" -c "create table gd_t6 (id int)" 2>&1; echo "exit $?"
SET
NOTICE:  session user learner, current user gd_r1, tag CREATE TABLE
CREATE TABLE
exit 0
```

The current user is now the role that was set, and the session user is still
the account that logged in. That is the choice a guard makes: write the test on
the session user and SET ROLE cannot get past it, write it on the current user
and SET ROLE is all it takes.

A real login as that role is refused, and the notice above the error shows both
names agreeing this time. The connection goes over the loopback with a
password, because the socket wants the operating system account to match the
role name, which is the module on [[client-authentication]].

```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -w -U gd_r1 -d learner -c "create table gd_t7 (id int)" 2>&1; echo "exit $?"
NOTICE:  session user gd_r1, current user gd_r1, tag CREATE TABLE
ERROR:  only the lab owner may change the schema
CONTEXT:  PL/pgSQL function gd_who() line 6 at RAISE
exit 1
```

```console runnable
$ psql -w -d learner -tAc "select count(*) as tables from pg_class where relname in ('gd_t5', 'gd_t6', 'gd_t7')"
2
```

Two of the three tables were created, and the third was the one the guard
refused.

```console runnable
$ psql -w -c "drop event trigger gd_e7"
DROP EVENT TRIGGER
```

## A guard against a rewrite

The fourth event fires when a statement is about to rewrite a whole table, and
it is the only place the server says so in advance. The body names the table
through the function from the lesson before this one.

```console runnable
$ sed -n '71,78p' gd1.sql
create function gd_rw() returns event_trigger language plpgsql as $$
begin
  raise exception 'a rewrite of % is not allowed now',
    pg_event_trigger_table_rewrite_oid()::regclass
    using errcode = 'object_not_in_prerequisite_state',
          hint = 'add the column without a volatile default, or wait for the window';
end;
$$;
```

```console runnable
$ psql -w -c "create event trigger gd_e8 on table_rewrite execute function gd_rw()"
CREATE EVENT TRIGGER
```

Changing a column's type rewrites every row, so it is refused.

```console runnable
$ psql -w -c "alter table gd_t1 alter column id type bigint" 2>&1; echo "exit $?"
ERROR:  a rewrite of gd_t1 is not allowed now
HINT:  add the column without a volatile default, or wait for the window
CONTEXT:  PL/pgSQL function gd_rw() line 3 at RAISE
exit 1
```

Adding a column with a constant default does not rewrite anything, so the same
statement shape goes through.

```console runnable
$ psql -w -c "alter table gd_t1 add column tag text default 'x'" 2>&1; echo "exit $?"
ALTER TABLE
exit 0
```

Adding a column with a volatile default does rewrite, because every existing
row has to be given its own value, and the guard catches it.

```console runnable
$ psql -w -c "alter table gd_t1 add column seen timestamptz default clock_timestamp()" 2>&1; echo "exit $?"
ERROR:  a rewrite of gd_t1 is not allowed now
HINT:  add the column without a volatile default, or wait for the window
CONTEXT:  PL/pgSQL function gd_rw() line 3 at RAISE
exit 1
```

```console runnable
$ psql -w -d learner -tAc "select attname, atttypid::regtype as type from pg_attribute where attrelid = 'gd_t1'::regclass and attnum > 0 and not attisdropped order by attnum"
id|integer
name|text
note|text
note2|text
tag|text
```

This is the one guard that cannot be written any other way. The difference
between the two ALTER TABLE statements above is one word in a default, nothing
in the catalogue records which of them rewrites, and the module on
[[large-tables]] is where that difference costs an afternoon.

## What no event trigger sees

The last body refuses everything, with no filter at all, which makes it a
convenient probe for the question of what fires.

```console runnable
$ sed -n '80,84p' gd1.sql
create function gd_stop() returns event_trigger language plpgsql as $$
begin
  raise exception 'no schema changes right now';
end;
$$;
```

```console runnable
$ psql -w -c "drop event trigger gd_e8" -c "create event trigger gd_e9 on ddl_command_start execute function gd_stop()"
DROP EVENT TRIGGER
CREATE EVENT TRIGGER
```

Four statements go through untouched.

```console runnable
$ psql -w -c "truncate gd_t1" -c "analyze gd_t1" -c "vacuum gd_t1" -c "set work_mem = '8MB'" 2>&1; echo "exit $?"
TRUNCATE TABLE
ANALYZE
VACUUM
SET
exit 0
```

TRUNCATE is the one to look at twice. It emptied the table, the guard never
ran, and no event trigger of any kind can see it. A guard written to stop data
loss has a hole in it the size of the fastest way to lose data in the server.
ANALYZE and VACUUM are maintenance rather than schema changes, and SET is a
session setting.

The three commands on a role go through too.

```console runnable
$ psql -w -c "create role gd_r2" -c "alter role gd_r2 nologin" -c "drop role gd_r2" 2>&1; echo "exit $?"
CREATE ROLE
ALTER ROLE
DROP ROLE
exit 0
```

A role is not a schema object as far as this feature is concerned, and neither
is a database or a tablespace: all three are cluster wide, and an event trigger
belongs to one database. So a guard cannot stop a role being created, and the
module on [[roles-and-security]] is the only place that rule can be written.

Data changes are not schema changes either.

```console runnable
$ psql -w -c "insert into gd_t1 (id, name) values (6, 'n6')" -c "delete from gd_t1 where id = 6" 2>&1; echo "exit $?"
INSERT 0 1
DELETE 1
exit 0
```

What does fire is anything the server counts as a data definition command, and
the list is wider than it looks. REINDEX fires.

```console runnable
$ psql -w -c "reindex table gd_t1" 2>&1; echo "exit $?"
ERROR:  no schema changes right now
CONTEXT:  PL/pgSQL function gd_stop() line 3 at RAISE
exit 1
```

So does CREATE INDEX.

```console runnable
$ psql -w -c "create index gd_i1 on gd_t1 (name)" 2>&1; echo "exit $?"
ERROR:  no schema changes right now
CONTEXT:  PL/pgSQL function gd_stop() line 3 at RAISE
exit 1
```

And a command assembled inside a function body fires, because the event is the
command the server executes rather than the text the client sent.

```console runnable
$ cat gd2.sql
do $do$
begin
  execute 'create table gd_t4 (id int)';
end
$do$;
```

```console runnable
$ psql -w -f gd2.sql > gd2.out 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ sed -E 's|^psql:[^ ]+ ||' gd2.out
ERROR:  no schema changes right now
CONTEXT:  PL/pgSQL function gd_stop() line 3 at RAISE
SQL statement "create table gd_t4 (id int)"
PL/pgSQL function inline_code_block line 3 at EXECUTE
```

The error arrives with four lines of context: the function that raised, the
statement the block executed, and the line of the block that executed it. The
table was not created.

```console runnable
$ psql -w -d learner -tAc "select count(*) as gd_t4_made from pg_class where relname = 'gd_t4'"
0
```

The exit status of the script itself was zero, although the statement inside it
failed, which is the first appearance of the problem the last section of this
lesson is about.

## What a guard cannot stop

The guard currently attached refuses every schema change in the database, which
is also the state people reach by accident. There are two ways out, and both of
them are the owner's.

The first is to turn the trigger off, run the command, and turn it back on.

```console runnable
$ psql -w -c "alter event trigger gd_e9 disable" -c "create table gd_t8 (id int)" -c "alter event trigger gd_e9 enable" 2>&1; echo "exit $?"
ALTER EVENT TRIGGER
CREATE TABLE
ALTER EVENT TRIGGER
exit 0
```

The second is the setting that disables every event trigger in the session.

```console runnable
$ psql -w -c "set event_triggers = off" -c "create table gd_ta (id int)" 2>&1; echo "exit $?"
SET
CREATE TABLE
exit 0
```

```console runnable
$ psql -w -d learner -tAc "select count(*) as tables_made from pg_class where relname in ('gd_t8', 'gd_ta')"
2
```

Both worked, which is the honest summary of the feature: the owner of an event
trigger is never locked out by it. That is deliberate. Commands on event
triggers do not fire event triggers, so a trigger that refuses everything can
still be disabled and dropped, and a database cannot be bricked by one.

For everybody else the four doors are all closed. The setting is marked
superuser.

```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -w -U gd_r1 -d learner -c "set event_triggers = off" 2>&1; echo "exit $?"
ERROR:  permission denied to set parameter "event_triggers"
exit 1
```

Disabling the trigger needs ownership of it.

```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -w -U gd_r1 -d learner -c "alter event trigger gd_e9 disable" 2>&1; echo "exit $?"
ERROR:  must be owner of event trigger gd_e9
exit 1
```

So does dropping it.

```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -w -U gd_r1 -d learner -c "drop event trigger gd_e9" 2>&1; echo "exit $?"
ERROR:  must be owner of event trigger gd_e9
exit 1
```

And the command itself is refused as before.

```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -w -U gd_r1 -d learner -c "create table gd_tb (id int)" 2>&1; echo "exit $?"
ERROR:  no schema changes right now
CONTEXT:  PL/pgSQL function gd_stop() line 3 at RAISE
exit 1
```

```console runnable
$ psql -w -c "drop event trigger gd_e9"
DROP EVENT TRIGGER
```

## What a restore does to a guard

Put five rows back and dump the table.

```console runnable
$ psql -w -q -c "insert into gd_t1 select g, 'n' || g from generate_series(1, 5) g"
```

```console runnable
$ pg_dump -w -t gd_t1 learner > gd3.sql; echo "exit $?"
exit 0
```

```console runnable
$ grep -n "^CREATE TABLE\|^ALTER TABLE\|^COPY\|^SELECT pg_catalog" gd3.sql
16:SELECT pg_catalog.set_config('search_path', '', false);
30:CREATE TABLE public.gd_t1 (
39:ALTER TABLE public.gd_t1 OWNER TO learner;
45:COPY public.gd_t1 (id, name, note, note2, tag) FROM stdin;
58:ALTER TABLE ONLY public.gd_t1
```

A dump is a script of data definition commands: a CREATE TABLE, an ALTER TABLE
setting the owner, a COPY with the rows, and an ALTER TABLE adding the primary
key. The line above them sets an empty search path, which is the detail the
module on [[backup-and-restore]] spends a section on.

Drop the table and attach a guard that refuses CREATE TABLE and ALTER TABLE.

```console runnable
$ psql -w -q -c "drop table gd_t1"
```

```console runnable
$ psql -w -c "create event trigger gd_ea on ddl_command_start when tag in ('CREATE TABLE', 'ALTER TABLE') execute function gd_stop()"
CREATE EVENT TRIGGER
```

Restore the dump the way most people restore a dump.

```console runnable
$ psql -w -f gd3.sql > gd3.out 2>&1; echo "exit $?"
exit 0
```

Zero. That is the whole problem in one number. The errors are in the output.

```console runnable
$ grep -c "ERROR:" gd3.out
5
```

```console runnable
$ sed -E 's|^psql:[^ ]+ ||' gd3.out | grep "ERROR:"
ERROR:  no schema changes right now
ERROR:  no schema changes right now
ERROR:  relation "public.gd_t1" does not exist
ERROR:  no schema changes right now
ERROR:  relation "public.gd_t1" does not exist
```

Five errors: three from the guard, and two from the commands that came after
the CREATE TABLE and found no table to work on. The restore reported success,
the database has no table, and nothing in the exit status says so.

The flag that fixes it is a psql variable, and it stops at the first error.

```console runnable
$ psql -w -v ON_ERROR_STOP=1 -f gd3.sql > gd4.out 2>&1; echo "exit $?"
exit 3
```

```console runnable
$ grep -c "ERROR:" gd4.out
1
```

Exit status three is psql's status for a script that stopped on an error, and
there is one error rather than five because it stopped at the first.

```console runnable
$ psql -w -d learner -tAc "select count(*) as gd_t1_left from pg_class where relname = 'gd_t1'"
0
```

Drop the guard and the same file restores with nothing to say.

```console runnable
$ psql -w -c "drop event trigger gd_ea"
DROP EVENT TRIGGER
```

```console runnable
$ psql -w -q -f gd3.sql > /dev/null; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -d learner -tAc "select count(*) as rows_restored from gd_t1"
5
```

So a guard is something the restore procedure has to know about. A restore is
not a user doing something dangerous, it is a user doing exactly the thing the
guard was written to refuse, and the guard cannot tell them apart. Either the
restore turns event triggers off for the session, or the dump is loaded with
the stopping flag so that the failure is loud, or the guard is dropped first
and recreated afterwards. The module on [[migrations]] has the same shape of
problem for the same reason.

## The same job in MySQL

MySQL has no trigger on a schema change at all. The statement does not parse.

```console runnable
$ mysql learner -e "create table gd_t9 (id int primary key, name varchar(20)); create user gd_u1@localhost identified by 'labpass'; grant select, insert on learner.gd_t9 to gd_u1@localhost"; echo "exit $?"
exit 0
```

```console runnable
$ mysql learner -e "show grants for gd_u1@localhost"
Grants for gd_u1@localhost
GRANT USAGE ON *.* TO `gd_u1`@`localhost`
GRANT SELECT, INSERT ON `learner`.`gd_t9` TO `gd_u1`@`localhost`
```

```console runnable
$ mysql -u gd_u1 -plabpass learner -e "drop table gd_t9" 2>&1; echo "exit $?"
mysql: [Warning] Using a password on the command line interface can be insecure.
ERROR 1142 (42000) at line 1: DROP command denied to user 'gd_u1'@'localhost' for table 'gd_t9'
exit 1
```

The syntax error is at the event name, because the only events a MySQL trigger
has are the three data events on one table. So the only guard MySQL offers is
the privilege system, and the role here has SELECT and INSERT on one table and
nothing else.

```console runnable
$ mysql -u gd_u1 -plabpass learner -e "alter table gd_t9 add column note varchar(10)" 2>&1; echo "exit $?"
mysql: [Warning] Using a password on the command line interface can be insecure.
ERROR 1142 (42000) at line 1: ALTER command denied to user 'gd_u1'@'localhost' for table 'gd_t9'
exit 1
```

```console runnable
$ mysql learner -e "create trigger gd_tr before create table on learner.gd_t9 for each row begin end" 2>&1; echo "exit $?"
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'create table on learner.gd_t9 for each row begin end' at line 1
exit 1
```

```console runnable
$ mysql learner -e "select count(*) as n from information_schema.tables where table_schema = 'learner' and table_name = 'gd_t9'"
n
1
```

```console runnable
$ mysql learner -e "drop table gd_t9; drop user gd_u1@localhost"; echo "exit $?"
exit 0
```

Both refusals name the command, the account and the table, and the error number
is the same for both because it is the server's one message for a command the
account may not run. The table is untouched. That is a wall rather than a
seatbelt, and like every wall it does not apply to the owner.

## And in SQLite

SQLite has no trigger on a schema change either, and no privilege system to
fall back on, because a database is a file and the guard is the file.

```console runnable
$ sqlite3 gd.db "create table gd_t (id integer primary key, name text)" "insert into gd_t values (1, 'a')" ".tables"
gd_t
```

Open the same file read only through a URI and the drop is refused by the
engine.

```console runnable
$ sqlite3 "file:gd.db?mode=ro" "drop table gd_t" 2>&1; echo "exit $?"
Error: stepping, attempt to write a readonly database (8)
exit 8
```

The same refusal is available without changing how the file is opened, through
a pragma that makes the connection read only.

```console runnable
$ sqlite3 gd.db "pragma query_only = 1; drop table gd_t" 2>&1; echo "exit $?"
Error: stepping, attempt to write a readonly database (8)
exit 8
```

Both give the same message and the same exit status, which says the pragma and
the read only URI end up in the same place inside the engine. The pragma is a
property of the connection rather than of the file, so a fresh connection reads
it as off.

```console runnable
$ sqlite3 gd.db "pragma query_only"
0
```

```console runnable
$ sqlite3 -table gd.db "select count(*) as n from sqlite_master where name = 'gd_t'"
+---+
| n |
+---+
| 1 |
+---+
```

The thing SQLite actually has for this job is the authorizer callback, which
the module on [[other-engines]] places: it is a function the application
registers, the engine calls it for every operation a statement is about to
perform, and the application answers allow, deny, or ignore. It is the closest
thing in any of the three engines to a start event guard, and it lives in the
application rather than in the database, because there is no server to put it
in.

Nothing of this lesson is left attached to the database.

```console runnable
$ psql -w -q -c "drop table gd_t1, gd_t5, gd_t6, gd_t8, gd_ta cascade" -c "drop schema gd_s1 cascade" 2>/dev/null; psql -w -d learner -tAc "select count(*) as event_triggers from pg_event_trigger"
0
```

## What to remember

An event trigger body that raises an exception aborts the command that fired
it, because the body runs inside that command's transaction. That is the whole
guard mechanism, and the rest is deciding where to put it.

Put a guard on the start event and a log on the end one. Both refuse equally
well, and the start event refuses before the server has done the work.

Raise with an error code the client already understands, and put the
instruction in a hint rather than in the message.

Only the drop event knows which objects a command was about to remove, and it
is the only event that sees a dropped column by name.

A guard that filters the drop event on the original flag protects an object
against being named and not against being dropped, because a cascade does not
name what it takes with it.

A setting read through the two argument form of the settings function makes a
usable escape hatch, and a setting under your own prefix needs no privilege, so
the hatch is open to everybody. It is a seatbelt, not a wall.

A guard written on the session user cannot be stepped round with SET ROLE. One
written on the current user can.

The rewrite event is the only place the server says in advance that a statement
is about to rewrite a table, which is the only way to tell a constant default
from a volatile one before it costs an afternoon.

No event trigger sees TRUNCATE, or ANALYZE, or VACUUM, or any command about a
role, a database or a tablespace. REINDEX, CREATE INDEX and a command assembled
inside a function body all fire.

The owner is never locked out: commands on event triggers fire nothing, and a
superuser can turn every event trigger in the session off. Everybody else meets
four closed doors.

A restore is a stream of exactly the commands a guard refuses, and psql exits
zero after a script full of errors, so a guarded database can be restored into
silently and still be empty. Load dumps with the stopping flag.

MySQL has no schema change trigger and offers privileges instead. SQLite has
none either and offers a read only file, a read only connection, and an
authorizer callback inside the application.

```quiz
id: gd-q1
question: A role that is not the owner of a table is refused a DROP TABLE on it. What does the server say?
options:
  - text: That the role must be the owner of the table
    correct: true
    explain: There is no DROP privilege in the server to grant or revoke. The right to drop a table is ownership, so the refusal names ownership rather than a privilege. TRUNCATE is the opposite case, because truncating is a grantable privilege and its refusal says permission denied.
  - text: That permission is denied for the table
    why: That is the wording for a refused privilege, which is what TRUNCATE gets. Dropping is about ownership and gets the ownership message.
  - text: That the table does not exist
    why: The server does not hide a table from a role that may read it. It names the table in the refusal.
  - text: Nothing, because DROP is granted with SELECT and INSERT
    why: There is no such privilege to grant. Dropping requires being the owner.
```

```quiz
id: gd-q2
question: A guard on the start event raises an exception with the privilege error code. What reaches the client?
options:
  - text: The message, a hint, a context line naming the function and its line, and exit status one
    correct: true
    explain: The context line is the server saying where the refusal came from, which is the only hint the client gets that an event trigger was involved. Read with the verbosity setting turned down to the code alone, the refusal is 42501, the same code a client library already turns into its own permission error.
  - text: Only the message, because a hint needs a separate raise
    why: The using clause of one raise carries the message, the error code and the hint together.
  - text: A warning, because an event trigger cannot abort a command
    why: It can. The body runs inside the command's transaction, so raising an exception rolls the command back.
  - text: Exit status zero, because the trigger ran successfully
    why: The command failed, so psql exits one.
```

```quiz
id: gd-q3
question: The same refusing body is attached to the end event instead of the start event, and a DROP TABLE is run. What is left?
options:
  - text: The table, because the command and the trigger are one transaction
    correct: true
    explain: The end event fires after the server has removed the catalogue row, but inside the command's own transaction, so raising rolls that removal back with everything else. Both events refuse equally well. The difference is how much work the server did before the refusal, which is nothing for a DROP TABLE and an afternoon for a rewrite.
  - text: Nothing, because the end event fires too late to stop the drop
    why: Too late to avoid the work, not too late to undo it. The transaction had not committed.
  - text: The table, because the end event does not fire for a DROP TABLE
    why: It does fire. The lesson before this one read both events on one drop.
  - text: The table, and the error arrives at the next commit
    why: The command was a single statement in its own transaction, so the error arrives at the statement.
```

```quiz
id: gd-q4
question: A guard on the drop event loops over the dropped objects, keeps the rows whose original flag is true, and refuses anything in a protected schema. What does DROP SCHEMA with CASCADE do?
options:
  - text: It succeeds, and takes the protected table with it
    correct: true
    explain: In a cascade the object the statement named is the schema, and the table is dropped because it depended on the schema, so its original flag is false and the filter skipped it. A guard that filters on that flag protects an object against being named, not against being dropped. The fix is to look at every row the function returns.
  - text: It is refused, because the table is one of the dropped objects
    why: It is one of the rows, but the filter on the original flag threw that row away before the test on the schema ran.
  - text: It is refused, because dropping a schema is not allowed by default
    why: The owner may drop a schema. Nothing but the guard was in the way.
  - text: It succeeds and leaves the table behind in no schema
    why: A table cannot exist without a schema. The cascade dropped it.
```

```quiz
id: gd-q5
question: Which event can refuse the drop of one column by name?
options:
  - text: The drop event, which reports the column as an object with its own type
    correct: true
    explain: A dropped column arrives in the drop event as a row whose type says table column and whose identity names the table and the column. The end event reports the table for the same statement and never the column, so a guard about columns has only one event to live in.
  - text: The end event, from the ddl commands function
    why: For an ALTER TABLE that drops a column, that function reports the table. The column is not in its output.
  - text: The start event, from the command tag
    why: The tag is ALTER TABLE and says nothing about which column or even which table.
  - text: The rewrite event, because dropping a column rewrites the table
    why: Dropping a column does not rewrite the table, and that event reports only the table and a reason code.
```

```quiz
id: gd-q6
question: A guard reads a custom setting with the two argument form of the settings function and lets the command through when it is on. Who can use that escape hatch?
options:
  - text: Anybody who can run the command, since setting a custom variable needs no privilege
    correct: true
    explain: A setting under a prefix of your own is not a server parameter with an owner, so any session can set it. That makes the hatch a seatbelt against your own typing rather than a boundary. The second argument is what makes the read safe, because with it an unset variable returns null instead of raising, and the coalesce turns that into off.
  - text: Only a superuser, because changing a setting that affects a trigger is restricted
    why: A custom setting under its own prefix is not restricted at all. The restricted one is the parameter that disables event triggers.
  - text: Only the owner of the event trigger
    why: Ownership decides who may alter or drop the trigger, not who may set an unrelated session variable.
  - text: Nobody, because the body cannot read a setting that was never defined
    why: With the second argument the function returns null for an unset name rather than raising, which is why the body is written that way.
```

```quiz
id: gd-q7
question: A guard refuses unless the session user is the lab owner. A session connected as the owner runs SET ROLE to another role and then a CREATE TABLE. What happens?
options:
  - text: It goes through, because SET ROLE changes the current user and not the session user
    correct: true
    explain: The session user is the account that logged in and SET ROLE does not change it. The current user is what SET ROLE changes. So a guard written on the session user cannot be stepped round that way, and one written on the current user can be stepped round by anybody who may set a role.
  - text: It is refused, because SET ROLE changes who the session user is
    why: It changes the current user only. The notice in the lesson prints both names and shows one of them unchanged.
  - text: It is refused, because the guard cannot read either name
    why: Both names are ordinary functions and a body may call them.
  - text: It goes through, because a guard body never fires for a session that has set a role
    why: The trigger fires for every matching command regardless of the role in effect.
```

```quiz
id: gd-q8
question: A guard refuses every schema change in the database. Which of these does it not stop?
options:
  - text: A TRUNCATE, which no event trigger of any kind sees
    correct: true
    explain: TRUNCATE empties the table and fires nothing, which is a hole the size of the fastest way to lose data in the server. ANALYZE, VACUUM, SET and the three commands on a role fire nothing either. REINDEX and CREATE INDEX do fire, and so does a command assembled inside a function body, because the event is the command the server runs rather than the text the client sent.
  - text: A CREATE INDEX, because an index is not a schema object
    why: An index is a schema object and the command fires the event.
  - text: A REINDEX, because it changes nothing
    why: It fires too. The lesson reads the refusal it gets.
  - text: A CREATE TABLE run with EXECUTE inside a DO block
    why: That fires, with the statement and the line of the block in the context lines.
```

```quiz
id: gd-q9
question: A dump of one table is restored with plain psql into a database whose guard refuses CREATE TABLE. What does the restore report?
options:
  - text: Exit status zero, with five errors in its output and no table created
    correct: true
    explain: psql keeps going after an error unless it is told not to, so a guarded database can be restored into silently and still be empty. Three errors come from the guard and two from the commands that came after the CREATE TABLE and found no table. Loading the same file with the stopping variable set gives exit status three and one error.
  - text: Exit status one at the first refusal
    why: psql returns one for a failing single command. For a script it keeps going and still exits zero.
  - text: Exit status three, because the guard aborted the restore
    why: That is the status with the stopping variable set. Without it the restore runs to the end.
  - text: Nothing, because a restore runs as the owner and the owner is exempt
    why: Ownership of the table has nothing to do with it. The guard refuses the command whoever runs it, unless the body says otherwise.
```

```task
id: p-gd-refuse
title: "A guard that refuses, and how narrow it is"
folder: /home/learner/lab/gd-refuse
timeout: 300
setup: |
  mkdir -p /home/learner/lab/gd-refuse
  rm -f /home/learner/lab/gd-refuse/refusal.txt /home/learner/lab/gd-refuse/code.txt /home/learner/lab/gd-refuse/end.txt /home/learner/lab/gd-refuse/narrow.txt
goal: |
  Refuse a command from an event trigger, read what the client is told, and
  find out how much the filter covers.

  1. `refusal.txt` -- the body of a guard that raises with an error code and a
     hint, the catalogue row of the trigger, and the three lines and the exit
     status a refused DROP TABLE gives
  2. `code.txt` -- the same refusal as its error code alone, with its status and
     the count of tables left
  3. `end.txt` -- the same job on the end event, its refusal and status, and the
     table that is still there afterwards
  4. `narrow.txt` -- a CREATE TABLE and an ALTER TABLE the filter does not name,
     a TRUNCATE that fires nothing at all, and no event trigger left behind
hints:
  - 'Put the error code and the hint in the using clause of the one raise, rather than writing a second statement for them.'
  - 'Reading the code alone is a job for psql verbosity, which can be set for one invocation with a command line switch.'
  - 'The end event fires after the server has removed the row, and the body still runs inside the command transaction, so look at the table rather than at the error.'
  - 'A filter naming one command tag protects against one command tag, so try the commands next to it before deciding the table is safe.'
solution: |
  cd /home/learner/lab/gd-refuse
  rm -f refusal.txt code.txt end.txt narrow.txt
  psql -w -q -c "set event_triggers = off" -c "do \$do\$ declare r record; begin for r in select evtname from pg_event_trigger where evtname like 'ha#_%' escape '#' loop execute format('drop event trigger %I', r.evtname); end loop; end \$do\$" 2>/dev/null
  psql -w -q -c "drop table if exists ha_t1, ha_t2 cascade" 2>/dev/null
  psql -w -q -c "drop function if exists ha_no_drop(), ha_end() cascade" 2>/dev/null
  cat > ha1.sql <<'HAQ'
  create function ha_no_drop() returns event_trigger language plpgsql as $$
  begin
    raise exception 'dropping a table is not allowed in this database'
      using errcode = 'insufficient_privilege',
            hint = 'ask the owner, or drop the guard first';
  end;
  $$;

  create function ha_end() returns event_trigger language plpgsql as $$
  begin
    raise exception 'refused at the end of the command';
  end;
  $$;
  HAQ
  psql -w -q -f ha1.sql
  psql -w -q -c "create table ha_t1 (id int primary key, name text)"
  echo "the body:" > refusal.txt
  sed -n '1,7p' ha1.sql >> refusal.txt
  psql -w -q -c "create event trigger ha_e1 on ddl_command_start when tag in ('DROP TABLE') execute function ha_no_drop()"
  echo "the catalogue row:" >> refusal.txt
  psql -w -d learner -tA -F '|' -c "select evtname, evtevent, evtenabled, evttags from pg_event_trigger where evtname = 'ha_e1'" >> refusal.txt
  echo "the refusal:" >> refusal.txt
  psql -w -c "drop table ha_t1" >> refusal.txt 2>&1
  echo "exit $?" >> refusal.txt
  echo "the code alone:" > code.txt
  psql -w --set=VERBOSITY=sqlstate -c "drop table ha_t1" >> code.txt 2>&1
  echo "exit $?" >> code.txt
  echo "tables left:" >> code.txt
  psql -w -d learner -tAc "select count(*) from pg_class where relname = 'ha_t1'" >> code.txt
  echo "the same body on the end event:" > end.txt
  psql -w -c "drop event trigger ha_e1" -c "create event trigger ha_e2 on ddl_command_end when tag in ('DROP TABLE') execute function ha_end()" >> end.txt 2>&1
  echo "the refusal:" >> end.txt
  psql -w -c "drop table ha_t1" >> end.txt 2>&1
  echo "exit $?" >> end.txt
  echo "the table left:" >> end.txt
  psql -w -d learner -tAc "select count(*) from pg_class where relname = 'ha_t1'" >> end.txt
  echo "a create and an alter the filter does not name:" > narrow.txt
  psql -w -c "create table ha_t2 (id int)" -c "alter table ha_t1 add column note text" >> narrow.txt 2>&1
  echo "exit $?" >> narrow.txt
  echo "a truncate, which fires nothing at all:" >> narrow.txt
  psql -w -c "truncate ha_t1" >> narrow.txt 2>&1
  echo "exit $?" >> narrow.txt
  psql -w -q -c "drop event trigger ha_e2"
  psql -w -q -c "drop table ha_t1, ha_t2 cascade"
  psql -w -q -c "drop function ha_no_drop(), ha_end()"
  echo "event triggers left:" >> narrow.txt
  psql -w -d learner -tAc "select count(*) from pg_event_trigger" >> narrow.txt
checks:
  - name: "what the client is told"
    run: cd /home/learner/lab/gd-refuse && test -s refusal.txt && cat refusal.txt
    expect: |
      the body:
      create function ha_no_drop() returns event_trigger language plpgsql as $$
      begin
        raise exception 'dropping a table is not allowed in this database'
          using errcode = 'insufficient_privilege',
                hint = 'ask the owner, or drop the guard first';
      end;
      $$;
      the catalogue row:
      ha_e1|ddl_command_start|O|{"DROP TABLE"}
      the refusal:
      ERROR:  dropping a table is not allowed in this database
      HINT:  ask the owner, or drop the guard first
      CONTEXT:  PL/pgSQL function ha_no_drop() line 3 at RAISE
      exit 1
  - name: "the code alone, and what is left"
    run: cd /home/learner/lab/gd-refuse && test -s code.txt && cat code.txt
    expect: |
      the code alone:
      ERROR:  42501
      exit 1
      tables left:
      1
  - name: "the same refusal at the end of the command"
    run: cd /home/learner/lab/gd-refuse && test -s end.txt && cat end.txt
    expect: |
      the same body on the end event:
      DROP EVENT TRIGGER
      CREATE EVENT TRIGGER
      the refusal:
      ERROR:  refused at the end of the command
      CONTEXT:  PL/pgSQL function ha_end() line 3 at RAISE
      exit 1
      the table left:
      1
  - name: "what the filter does not cover"
    run: cd /home/learner/lab/gd-refuse && test -s narrow.txt && cat narrow.txt
    expect: |
      a create and an alter the filter does not name:
      CREATE TABLE
      ALTER TABLE
      exit 0
      a truncate, which fires nothing at all:
      TRUNCATE TABLE
      exit 0
      event triggers left:
      0
```
```task
id: p-gd-object
title: "A guard that names the object"
folder: /home/learner/lab/gd-object
timeout: 300
setup: |
  mkdir -p /home/learner/lab/gd-object
  rm -f /home/learner/lab/gd-object/named.txt /home/learner/lab/gd-object/cascade.txt /home/learner/lab/gd-object/fixed.txt /home/learner/lab/gd-object/column.txt
goal: |
  Protect one schema with a guard on the drop event, find the hole in the
  obvious version of it, and then protect a column.

  1. `named.txt` -- the body that keeps only the objects the statement named, the
     catalogue row of the trigger, the refusal a direct drop gives with the flag
     in its detail line, and the table in another schema that goes through
  2. `cascade.txt` -- what the same guard does about a DROP SCHEMA with CASCADE,
     with the exit status and the schema and table left afterwards
  3. `fixed.txt` -- the same body with the filter removed, the cascade it refuses
     with the flag in its detail line, what is left, and the direct drop beside it
  4. `column.txt` -- a guard that refuses a dropped column by name, the ALTER
     TABLE that adds one going through, the columns at the end, and no event
     trigger left behind
hints:
  - 'The drop event takes no tag filter at all, so the catalogue row has nothing in its tag column.'
  - 'Report the original flag in the detail line of the raise, and the reading says which case the guard caught.'
  - 'A cascade names the schema and not the table inside it, so a loop that keeps only the named objects never sees the table.'
  - 'A dropped column arrives as an object whose type is the two words table column, and its identity names the table and the column.'
solution: |
  cd /home/learner/lab/gd-object
  rm -f named.txt cascade.txt fixed.txt column.txt
  psql -w -q -c "set event_triggers = off" -c "do \$do\$ declare r record; begin for r in select evtname from pg_event_trigger where evtname like 'hb#_%' escape '#' loop execute format('drop event trigger %I', r.evtname); end loop; end \$do\$" 2>/dev/null
  psql -w -q -c "drop schema if exists hb_s1 cascade" 2>/dev/null
  psql -w -q -c "drop table if exists hb_t1 cascade" 2>/dev/null
  psql -w -q -c "drop function if exists hb_orig(), hb_all(), hb_col() cascade" 2>/dev/null
  cat > hb1.sql <<'HBQ'
  create function hb_orig() returns event_trigger language plpgsql as $$
  declare r record;
  begin
    for r in select * from pg_event_trigger_dropped_objects() where original loop
      if r.schema_name = 'hb_s1' then
        raise exception 'the object % is protected', r.object_identity
          using errcode = 'insufficient_privilege',
                detail = format('named by the statement: %s', r.original);
      end if;
    end loop;
  end;
  $$;

  create function hb_all() returns event_trigger language plpgsql as $$
  declare r record;
  begin
    for r in select * from pg_event_trigger_dropped_objects() loop
      if r.schema_name = 'hb_s1' and r.object_type = 'table' then
        raise exception 'the object % is protected', r.object_identity
          using errcode = 'insufficient_privilege',
                detail = format('named by the statement: %s', r.original);
      end if;
    end loop;
  end;
  $$;

  create function hb_col() returns event_trigger language plpgsql as $$
  declare r record;
  begin
    for r in select * from pg_event_trigger_dropped_objects()
             where object_type = 'table column' loop
      raise exception 'the column % may not be dropped', r.object_identity
        using errcode = 'insufficient_privilege';
    end loop;
  end;
  $$;
  HBQ
  psql -w -q -f hb1.sql
  psql -w -q -c "create schema hb_s1" -c "create table hb_s1.hb_t3 (id int, name text)" -c "create table hb_t1 (id int, name text)"
  echo "the filtered body:" > named.txt
  sed -n '1,12p' hb1.sql >> named.txt
  psql -w -q -c "create event trigger hb_e1 on sql_drop execute function hb_orig()"
  echo "the catalogue row:" >> named.txt
  psql -w -d learner -tA -F '|' -c "select evtname, evtevent, evtenabled, evttags is null as no_filter from pg_event_trigger where evtname = 'hb_e1'" >> named.txt
  echo "a direct drop of the protected table:" >> named.txt
  psql -w -c "drop table hb_s1.hb_t3" >> named.txt 2>&1
  echo "exit $?" >> named.txt
  echo "and a table in another schema:" >> named.txt
  psql -w -c "drop table hb_t1" >> named.txt 2>&1
  echo "exit $?" >> named.txt
  echo "the same guard against a cascade:" > cascade.txt
  psql -w -c "drop schema hb_s1 cascade" >> cascade.txt 2>&1
  echo "exit $?" >> cascade.txt
  echo "what is left:" >> cascade.txt
  psql -w -d learner -tA -F '|' -c "select (select count(*) from pg_namespace where nspname = 'hb_s1') as schema_left, (select count(*) from pg_class where relname = 'hb_t3') as table_left" >> cascade.txt
  psql -w -q -c "create schema hb_s1" -c "create table hb_s1.hb_t3 (id int, name text)"
  echo "the body with no filter:" > fixed.txt
  sed -n '14,25p' hb1.sql >> fixed.txt
  psql -w -q -c "drop event trigger hb_e1" -c "create event trigger hb_e2 on sql_drop execute function hb_all()"
  echo "the same cascade:" >> fixed.txt
  psql -w -c "drop schema hb_s1 cascade" >> fixed.txt 2>&1
  echo "exit $?" >> fixed.txt
  echo "what is left:" >> fixed.txt
  psql -w -d learner -tA -F '|' -c "select (select count(*) from pg_namespace where nspname = 'hb_s1') as schema_left, (select count(*) from pg_class where relname = 'hb_t3') as table_left" >> fixed.txt
  echo "and the direct drop:" >> fixed.txt
  psql -w -c "drop table hb_s1.hb_t3" >> fixed.txt 2>&1
  echo "exit $?" >> fixed.txt
  psql -w -q -c "create table hb_t1 (id int, name text)"
  echo "a guard on columns:" > column.txt
  sed -n '27,36p' hb1.sql >> column.txt
  psql -w -q -c "drop event trigger hb_e2" -c "create event trigger hb_e3 on sql_drop execute function hb_col()"
  echo "dropping one:" >> column.txt
  psql -w -c "alter table hb_t1 drop column name" >> column.txt 2>&1
  echo "exit $?" >> column.txt
  echo "adding one:" >> column.txt
  psql -w -c "alter table hb_t1 add column note text" >> column.txt 2>&1
  echo "exit $?" >> column.txt
  echo "the columns:" >> column.txt
  psql -w -d learner -tAc "select attname from pg_attribute where attrelid = 'hb_t1'::regclass and attnum > 0 and not attisdropped order by attnum" >> column.txt
  psql -w -q -c "drop event trigger hb_e3"
  psql -w -q -c "drop schema hb_s1 cascade" -c "drop table hb_t1 cascade" -c "drop function hb_orig(), hb_all(), hb_col()" 2>/dev/null
  echo "event triggers left:" >> column.txt
  psql -w -d learner -tAc "select count(*) from pg_event_trigger" >> column.txt
checks:
  - name: "the object the statement named"
    run: cd /home/learner/lab/gd-object && test -s named.txt && cat named.txt
    expect: |
      the filtered body:
      create function hb_orig() returns event_trigger language plpgsql as $$
      declare r record;
      begin
        for r in select * from pg_event_trigger_dropped_objects() where original loop
          if r.schema_name = 'hb_s1' then
            raise exception 'the object % is protected', r.object_identity
              using errcode = 'insufficient_privilege',
                    detail = format('named by the statement: %s', r.original);
          end if;
        end loop;
      end;
      $$;
      the catalogue row:
      hb_e1|sql_drop|O|t
      a direct drop of the protected table:
      ERROR:  the object hb_s1.hb_t3 is protected
      DETAIL:  named by the statement: t
      CONTEXT:  PL/pgSQL function hb_orig() line 6 at RAISE
      exit 1
      and a table in another schema:
      DROP TABLE
      exit 0
  - name: "the cascade that got past it"
    run: cd /home/learner/lab/gd-object && test -s cascade.txt && cat cascade.txt
    expect: |
      the same guard against a cascade:
      NOTICE:  drop cascades to table hb_s1.hb_t3
      DROP SCHEMA
      exit 0
      what is left:
      0|0
  - name: "the same cascade refused"
    run: cd /home/learner/lab/gd-object && test -s fixed.txt && cat fixed.txt
    expect: |
      the body with no filter:
      create function hb_all() returns event_trigger language plpgsql as $$
      declare r record;
      begin
        for r in select * from pg_event_trigger_dropped_objects() loop
          if r.schema_name = 'hb_s1' and r.object_type = 'table' then
            raise exception 'the object % is protected', r.object_identity
              using errcode = 'insufficient_privilege',
                    detail = format('named by the statement: %s', r.original);
          end if;
        end loop;
      end;
      $$;
      the same cascade:
      NOTICE:  drop cascades to table hb_s1.hb_t3
      ERROR:  the object hb_s1.hb_t3 is protected
      DETAIL:  named by the statement: f
      CONTEXT:  PL/pgSQL function hb_all() line 6 at RAISE
      exit 1
      what is left:
      1|1
      and the direct drop:
      ERROR:  the object hb_s1.hb_t3 is protected
      DETAIL:  named by the statement: t
      CONTEXT:  PL/pgSQL function hb_all() line 6 at RAISE
      exit 1
  - name: "a column that may not be dropped"
    run: cd /home/learner/lab/gd-object && test -s column.txt && cat column.txt
    expect: |
      a guard on columns:
      create function hb_col() returns event_trigger language plpgsql as $$
      declare r record;
      begin
        for r in select * from pg_event_trigger_dropped_objects()
                 where object_type = 'table column' loop
          raise exception 'the column % may not be dropped', r.object_identity
            using errcode = 'insufficient_privilege';
        end loop;
      end;
      $$;
      dropping one:
      ERROR:  the column public.hb_t1.name may not be dropped
      CONTEXT:  PL/pgSQL function hb_col() line 6 at RAISE
      exit 1
      adding one:
      ALTER TABLE
      exit 0
      the columns:
      id
      name
      note
      event triggers left:
      0
```
```task
id: p-gd-limits
title: "What a guard misses, and who gets past it"
folder: /home/learner/lab/gd-limits
timeout: 300
setup: |
  mkdir -p /home/learner/lab/gd-limits
  rm -f /home/learner/lab/gd-limits/unseen.txt /home/learner/lab/gd-limits/doors.txt /home/learner/lab/gd-limits/restore.txt /home/learner/lab/gd-limits/others.txt
goal: |
  Attach a guard that refuses every schema change, then find the commands it
  never sees, the people it cannot stop, and what it does to a restore.

  1. `unseen.txt` -- the catalogue row of a guard with no filter, four commands
     that fire nothing, the three commands on a role, a data change, and the two
     commands that do fire
  2. `doors.txt` -- the two ways the owner gets past it with the tables they
     created, and the four refusals another role meets
  3. `restore.txt` -- the commands in a dump of one table, the exit status and
     error count of a plain restore and of the same file with the stopping
     variable set, the table that was not created, and the rows once the guard is
     gone
  4. `others.txt` -- what MySQL says about a trigger on a schema change and what
     it offers instead, what SQLite says about a read only file and a read only
     connection, and no event trigger left behind
hints:
  - 'TRUNCATE is the one worth looking at twice, because it empties the table and no event trigger of any kind sees it.'
  - 'A role is not a schema object as far as this feature is concerned, and neither is a database or a tablespace.'
  - 'The other role has to reach the server over the loopback with a password, since the socket wants the operating system account to match the role name.'
  - 'psql keeps going after an error in a script unless a variable tells it not to, so read the exit status and the error count together.'
solution: |
  cd /home/learner/lab/gd-limits
  rm -f unseen.txt doors.txt restore.txt others.txt
  psql -w -q -c "set event_triggers = off" -c "do \$do\$ declare r record; begin for r in select evtname from pg_event_trigger where evtname like 'hc#_%' escape '#' loop execute format('drop event trigger %I', r.evtname); end loop; end \$do\$" 2>/dev/null
  psql -w -q -c "drop table if exists hc_t1, hc_t2, hc_t3 cascade" 2>/dev/null
  psql -w -q -c "drop owned by hc_r1 cascade" 2>/dev/null
  psql -w -q -c "drop role if exists hc_r1" 2>/dev/null
  psql -w -q -c "drop function if exists hc_stop() cascade" 2>/dev/null
  mysql learner -e "drop table if exists hc_t9" 2>/dev/null
  mysql learner -e "drop user if exists hc_u1@localhost" 2>/dev/null
  rm -f hc.db hc1.out hc2.out
  cat > hc1.sql <<'HCQ'
  create function hc_stop() returns event_trigger language plpgsql as $$
  begin
    raise exception 'no schema changes right now';
  end;
  $$;
  HCQ
  psql -w -q -f hc1.sql
  psql -w -q -c "create role hc_r1 login password 'labpass'"
  psql -w -q -c "grant create, usage on schema public to hc_r1"
  psql -w -q -c "create table hc_t1 (id int primary key, name text)"
  psql -w -q -c "insert into hc_t1 select g, 'n' || g from generate_series(1, 5) g"
  psql -w -q -c "create event trigger hc_e1 on ddl_command_start execute function hc_stop()"
  echo "the guard:" > unseen.txt
  psql -w -d learner -tA -F '|' -c "select evtname, evtevent, evttags is null as no_filter from pg_event_trigger where evtname = 'hc_e1'" >> unseen.txt
  echo "four commands that fire nothing:" >> unseen.txt
  psql -w -c "truncate hc_t1" -c "analyze hc_t1" -c "vacuum hc_t1" -c "set work_mem = '8MB'" >> unseen.txt 2>&1
  echo "exit $?" >> unseen.txt
  echo "three commands on a role:" >> unseen.txt
  psql -w -c "create role hc_r2" -c "alter role hc_r2 nologin" -c "drop role hc_r2" >> unseen.txt 2>&1
  echo "exit $?" >> unseen.txt
  echo "a data change:" >> unseen.txt
  psql -w -c "insert into hc_t1 (id, name) values (1, 'a')" -c "delete from hc_t1 where id = 1" >> unseen.txt 2>&1
  echo "exit $?" >> unseen.txt
  echo "and two that do fire:" >> unseen.txt
  psql -w -c "reindex table hc_t1" >> unseen.txt 2>&1
  psql -w -c "create index hc_i1 on hc_t1 (name)" >> unseen.txt 2>&1
  echo "exit $?" >> unseen.txt
  echo "the owner disables it, runs the command, enables it again:" > doors.txt
  psql -w -c "alter event trigger hc_e1 disable" -c "create table hc_t2 (id int)" -c "alter event trigger hc_e1 enable" >> doors.txt 2>&1
  echo "exit $?" >> doors.txt
  echo "or turns every event trigger in the session off:" >> doors.txt
  psql -w -c "set event_triggers = off" -c "create table hc_t3 (id int)" >> doors.txt 2>&1
  echo "exit $?" >> doors.txt
  echo "tables made:" >> doors.txt
  psql -w -d learner -tAc "select count(*) from pg_class where relname in ('hc_t2', 'hc_t3')" >> doors.txt
  echo "what another role may do about it:" >> doors.txt
  PGPASSWORD=labpass psql -h 127.0.0.1 -w -U hc_r1 -d learner -c "set event_triggers = off" >> doors.txt 2>&1
  echo "exit $?" >> doors.txt
  PGPASSWORD=labpass psql -h 127.0.0.1 -w -U hc_r1 -d learner -c "alter event trigger hc_e1 disable" >> doors.txt 2>&1
  echo "exit $?" >> doors.txt
  PGPASSWORD=labpass psql -h 127.0.0.1 -w -U hc_r1 -d learner -c "drop event trigger hc_e1" >> doors.txt 2>&1
  echo "exit $?" >> doors.txt
  PGPASSWORD=labpass psql -h 127.0.0.1 -w -U hc_r1 -d learner -c "create table hc_t4 (id int)" >> doors.txt 2>&1
  echo "exit $?" >> doors.txt
  psql -w -q -c "drop event trigger hc_e1"
  psql -w -q -c "insert into hc_t1 select g, 'n' || g from generate_series(1, 5) g"
  pg_dump -w -t hc_t1 learner > hc1.dump
  echo "the commands in the dump:" > restore.txt
  grep -c ";" hc1.dump >> restore.txt
  grep "^CREATE TABLE\|^COPY" hc1.dump >> restore.txt
  psql -w -q -c "drop table hc_t1"
  psql -w -q -c "create event trigger hc_e2 on ddl_command_start when tag in ('CREATE TABLE', 'ALTER TABLE') execute function hc_stop()"
  echo "a plain restore:" >> restore.txt
  psql -w -f hc1.dump > hc1.out 2>&1
  echo "exit $?" >> restore.txt
  echo "errors in its output:" >> restore.txt
  grep -c "ERROR:" hc1.out >> restore.txt
  echo "the same file with the stopping variable set:" >> restore.txt
  psql -w -v ON_ERROR_STOP=1 -f hc1.dump > hc2.out 2>&1
  echo "exit $?" >> restore.txt
  echo "errors in its output:" >> restore.txt
  grep -c "ERROR:" hc2.out >> restore.txt
  echo "the table:" >> restore.txt
  psql -w -d learner -tAc "select count(*) from pg_class where relname = 'hc_t1'" >> restore.txt
  psql -w -q -c "drop event trigger hc_e2"
  psql -w -q -f hc1.dump > /dev/null
  echo "and once the guard is gone:" >> restore.txt
  psql -w -d learner -tAc "select count(*) from hc_t1" >> restore.txt
  echo "a schema change trigger in MySQL:" > others.txt
  mysql learner -e "create table hc_t9 (id int primary key, name varchar(20)); create user hc_u1@localhost identified by 'labpass'; grant select, insert on learner.hc_t9 to hc_u1@localhost"
  mysql learner -e "create trigger hc_tr before create table on learner.hc_t9 for each row begin end" >> others.txt 2>&1
  echo "exit $?" >> others.txt
  echo "what it has instead:" >> others.txt
  mysql -u hc_u1 -plabpass learner -e "drop table hc_t9" >> others.txt 2>&1
  echo "exit $?" >> others.txt
  mysql -u hc_u1 -plabpass learner -e "alter table hc_t9 add column note varchar(10)" >> others.txt 2>&1
  echo "exit $?" >> others.txt
  echo "the table is untouched:" >> others.txt
  mysql learner -e "select count(*) as n from information_schema.columns where table_schema = 'learner' and table_name = 'hc_t9'" >> others.txt
  echo "and in SQLite:" >> others.txt
  sqlite3 hc.db "create table hc_t (id integer primary key)" "insert into hc_t values (1)"
  sqlite3 "file:hc.db?mode=ro" "drop table hc_t" >> others.txt 2>&1
  echo "exit $?" >> others.txt
  sqlite3 hc.db "pragma query_only = 1; drop table hc_t" >> others.txt 2>&1
  echo "exit $?" >> others.txt
  echo "the pragma in a fresh connection:" >> others.txt
  sqlite3 hc.db "pragma query_only" >> others.txt
  mysql learner -e "drop table hc_t9; drop user hc_u1@localhost"
  psql -w -q -c "drop table hc_t1, hc_t2, hc_t3 cascade" -c "drop function hc_stop()" 2>/dev/null
  psql -w -q -c "drop owned by hc_r1 cascade" 2>/dev/null
  psql -w -q -c "drop role hc_r1"
  echo "event triggers left:" >> others.txt
  psql -w -d learner -tAc "select count(*) from pg_event_trigger" >> others.txt
checks:
  - name: "the commands it never sees"
    run: cd /home/learner/lab/gd-limits && test -s unseen.txt && cat unseen.txt
    expect: |
      the guard:
      hc_e1|ddl_command_start|t
      four commands that fire nothing:
      TRUNCATE TABLE
      ANALYZE
      VACUUM
      SET
      exit 0
      three commands on a role:
      CREATE ROLE
      ALTER ROLE
      DROP ROLE
      exit 0
      a data change:
      INSERT 0 1
      DELETE 1
      exit 0
      and two that do fire:
      ERROR:  no schema changes right now
      CONTEXT:  PL/pgSQL function hc_stop() line 3 at RAISE
      ERROR:  no schema changes right now
      CONTEXT:  PL/pgSQL function hc_stop() line 3 at RAISE
      exit 1
  - name: "the doors that are open and the ones that are not"
    run: cd /home/learner/lab/gd-limits && test -s doors.txt && cat doors.txt
    expect: |
      the owner disables it, runs the command, enables it again:
      ALTER EVENT TRIGGER
      CREATE TABLE
      ALTER EVENT TRIGGER
      exit 0
      or turns every event trigger in the session off:
      SET
      CREATE TABLE
      exit 0
      tables made:
      2
      what another role may do about it:
      ERROR:  permission denied to set parameter "event_triggers"
      exit 1
      ERROR:  must be owner of event trigger hc_e1
      exit 1
      ERROR:  must be owner of event trigger hc_e1
      exit 1
      ERROR:  no schema changes right now
      CONTEXT:  PL/pgSQL function hc_stop() line 3 at RAISE
      exit 1
  - name: "what it does to a restore"
    run: cd /home/learner/lab/gd-limits && test -s restore.txt && cat restore.txt
    expect: |
      the commands in the dump:
      20
      CREATE TABLE public.hc_t1 (
      COPY public.hc_t1 (id, name) FROM stdin;
      a plain restore:
      exit 0
      errors in its output:
      4
      the same file with the stopping variable set:
      exit 3
      errors in its output:
      1
      the table:
      0
      and once the guard is gone:
      5
  - name: "the same job in the other two engines"
    run: cd /home/learner/lab/gd-limits && test -s others.txt && cat others.txt
    expect: |
      a schema change trigger in MySQL:
      ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'create table on learner.hc_t9 for each row begin end' at line 1
      exit 1
      what it has instead:
      mysql: [Warning] Using a password on the command line interface can be insecure.
      ERROR 1142 (42000) at line 1: DROP command denied to user 'hc_u1'@'localhost' for table 'hc_t9'
      exit 1
      mysql: [Warning] Using a password on the command line interface can be insecure.
      ERROR 1142 (42000) at line 1: ALTER command denied to user 'hc_u1'@'localhost' for table 'hc_t9'
      exit 1
      the table is untouched:
      n
      2
      and in SQLite:
      Error: stepping, attempt to write a readonly database (8)
      exit 8
      Error: stepping, attempt to write a readonly database (8)
      exit 8
      the pragma in a fresh connection:
      0
      event triggers left:
      0
```