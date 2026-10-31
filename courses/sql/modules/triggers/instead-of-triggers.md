---
id: instead-of-triggers
title: "INSTEAD OF triggers"
summary: "Make a view writable by giving it a trigger that runs in place of the write, and test all three paths."
minutes: 45
objectives:
  - "Read which views the server can already write to by rewriting, and the six reasons a view cannot be"
  - "Attach an INSTEAD OF trigger and read the one bit in the catalogue that makes it one"
  - "Route an insert, an update and a delete to the right base tables from one function"
  - "Explain what RETURNING gives back, and what returning null does to the command tag"
  - "Name the seven places an INSTEAD OF trigger is refused, and what to use instead of a check option"
---

A view is a query with a name, which the module on [[views]] took apart from the
reading side. Reading one is obvious: the server puts the query where the name
was and runs it. Writing to one is not obvious at all, because the view has no
rows of its own, so a write to a view has to become a write to something that
does.

Postgres does that by itself when the arithmetic is easy. When it is not easy,
it refuses, and the refusal tells you the one thing that will fix it: a trigger
that runs **instead of** the write. That is the whole subject of this lesson, and
it is a narrow subject with an unusually sharp edge, because an INSTEAD OF
trigger is the only kind of trigger that does not add to a statement but
replaces it. Nothing happens except what the function does. If the function does
nothing, the write silently did nothing, and the command tag is the only place
that says so.

The lab is the course database with two small tables, a handful of views over
them built to be unwritable in six different ways, and every trigger function
body in a file under the home directory so it can be read before it is created.
The course MySQL server and a SQLite file are here for the two comparisons, and
they land on opposite sides: MySQL has no INSTEAD OF trigger at all and writable
views instead, SQLite has no writable views at all and INSTEAD OF triggers
instead.

## What a view can already do

Start with the two numbers that say how rare this is. The server ships a hundred
and forty five views in its own two schemas, and the standard view that describes
them has a column saying whether each one can be written to.

```console runnable
$ psql -w -c "select count(*) as views_in_the_two_system_schemas from information_schema.views where table_schema in ('pg_catalog', 'information_schema')"
 views_in_the_two_system_schemas 
---------------------------------
                             145
(1 row)
```

```console runnable
$ psql -w -c "select is_updatable, is_insertable_into, count(*) from information_schema.views where table_schema in ('pg_catalog', 'information_schema') group by 1, 2 order by 3 desc"
 is_updatable | is_insertable_into | count 
--------------+--------------------+-------
 NO           | NO                 |   143
 YES          | YES                |     2
(2 rows)
```

Two of a hundred and forty five. Everything else in the server's own catalogue is
read only, which is not a surprise once you see which two they are.

```console runnable
$ psql -w -c "select table_schema, table_name from information_schema.views where table_schema in ('pg_catalog', 'information_schema') and is_updatable = 'YES' order by 1, 2"
 table_schema |         table_name         
--------------+----------------------------
 pg_catalog   | pg_group
 pg_catalog   | pg_stat_database_conflicts
(2 rows)
```

Both of them select from a single table and do nothing else to it, which is the
condition. The rest join, aggregate, or call a function, and the server will not
guess how to undo that.

The standard view has ten columns, and five of them are about writing.

```console runnable
$ psql -w -c "select column_name from information_schema.columns where table_schema = 'information_schema' and table_name = 'views' order by ordinal_position"
        column_name         
----------------------------
 table_catalog
 table_schema
 table_name
 view_definition
 check_option
 is_updatable
 is_insertable_into
 is_trigger_updatable
 is_trigger_deletable
 is_trigger_insertable_into
(10 rows)
```

Read those five names carefully, because the lesson is mostly about the
difference between the two groups. The pair that starts with **is_** asks whether
the server can rewrite a write to this view by itself. The three that start with
**is_trigger_** ask whether this view has a trigger for that event. They are
different questions with different answers, and a view can say no to the first
and yes to the second, which is exactly what this lesson builds.

Here is a view that says yes to the first group.

```console runnable
$ psql -w -c "select pg_get_viewdef('io_flat'::regclass, true) as the_definition"
  the_definition  
------------------
  SELECT id,     +
     name,       +
     bin_id      +
    FROM io_part;
(1 row)
```

```console runnable
$ psql -w -c "select table_name, is_updatable, is_insertable_into, is_trigger_updatable, is_trigger_insertable_into, is_trigger_deletable from information_schema.views where table_name = 'io_flat'"
 table_name | is_updatable | is_insertable_into | is_trigger_updatable | is_trigger_insertable_into | is_trigger_deletable 
------------+--------------+--------------------+----------------------+----------------------------+----------------------
 io_flat    | YES          | YES                | NO                   | NO                         | NO
(1 row)
```

One table, no join, no grouping, every output column a plain column reference.
The server can take a write to this view and rewrite it into a write to
`io_part`, so it does.

```console runnable
$ psql -w -c "insert into io_flat values (3, 'peg', 1)"
INSERT 0 1
```

```console runnable
$ psql -w -c "select * from io_part order by id"
 id | name | bin_id 
----+------+--------
  1 | shim |      1
  2 | clip |      2
  3 | peg  |      1
(3 rows)
```

```console runnable
$ psql -w -c "delete from io_flat where id = 3"
DELETE 1
```

Nothing was declared to make that work. There is a second way to ask the same
question, a function that returns a small bit field rather than three words, and
it is the one to reach for because it answers for base tables too.

```console runnable
$ psql -w -c "select pg_relation_is_updatable('io_part'::regclass, true) as base_table, pg_relation_is_updatable('io_flat'::regclass, true) as plain_view, pg_relation_is_updatable('io_joined'::regclass, true) as join_view"
 base_table | plain_view | join_view 
------------+------------+-----------
         28 |         28 |         0
(1 row)
```

Twenty eight for a table, twenty eight for the plain view, and zero for the join
view. Keep that zero in mind; it is the number the rest of the lesson changes.

## The six reasons a view is not writable

The lab has six views that each break the rule in a different way. The standard
view calls all six unwritable and says nothing about why.

```console runnable
$ psql -w -c "select table_name, is_updatable, is_insertable_into from information_schema.views where table_name like 'io#_%' escape '#' order by 1"
 table_name  | is_updatable | is_insertable_into 
-------------+--------------+--------------------
 io_counted  | NO           | NO
 io_distinct | NO           | NO
 io_flat     | YES          | YES
 io_joined   | NO           | NO
 io_ranked   | NO           | NO
 io_series   | NO           | NO
 io_unioned  | NO           | NO
(7 rows)
```

The refusal does say why, one reason per view, and the six DETAIL lines are worth
reading as a list because they are the complete list.

```console runnable
$ psql -w -c "insert into io_joined values (9, 'cog', 'green')"; echo "exit $?"
ERROR:  cannot insert into view "io_joined"
DETAIL:  Views that do not select from a single table or view are not automatically updatable.
HINT:  To enable inserting into the view, provide an INSTEAD OF INSERT trigger or an unconditional ON INSERT DO INSTEAD rule.
exit 1
```

```console runnable
$ psql -w -c "insert into io_counted values (1, 9)"; echo "exit $?"
ERROR:  cannot insert into view "io_counted"
DETAIL:  Views containing GROUP BY are not automatically updatable.
HINT:  To enable inserting into the view, provide an INSTEAD OF INSERT trigger or an unconditional ON INSERT DO INSTEAD rule.
exit 1
```

```console runnable
$ psql -w -c "insert into io_distinct values (9)"; echo "exit $?"
ERROR:  cannot insert into view "io_distinct"
DETAIL:  Views containing DISTINCT are not automatically updatable.
HINT:  To enable inserting into the view, provide an INSTEAD OF INSERT trigger or an unconditional ON INSERT DO INSTEAD rule.
exit 1
```

```console runnable
$ psql -w -c "insert into io_unioned values (9)"; echo "exit $?"
ERROR:  cannot insert into view "io_unioned"
DETAIL:  Views containing UNION, INTERSECT, or EXCEPT are not automatically updatable.
HINT:  To enable inserting into the view, provide an INSTEAD OF INSERT trigger or an unconditional ON INSERT DO INSTEAD rule.
exit 1
```

```console runnable
$ psql -w -c "insert into io_ranked values (9, 'cog', 1)"; echo "exit $?"
ERROR:  cannot insert into view "io_ranked"
DETAIL:  Views that return window functions are not automatically updatable.
HINT:  To enable inserting into the view, provide an INSTEAD OF INSERT trigger or an unconditional ON INSERT DO INSTEAD rule.
exit 1
```

```console runnable
$ psql -w -c "insert into io_series values (9)"; echo "exit $?"
ERROR:  cannot insert into view "io_series"
DETAIL:  Views that do not select from a single table or view are not automatically updatable.
HINT:  To enable inserting into the view, provide an INSTEAD OF INSERT trigger or an unconditional ON INSERT DO INSTEAD rule.
exit 1
```

A join, a GROUP BY, a DISTINCT, a set operation, a window function, and a
function call in the FROM clause. The first and the last share a wording, since
selecting from a function is not selecting from a single table either. Every one
of them ends in the same HINT, and the HINT is the answer to the lesson's
question: provide an INSTEAD OF trigger for that event. The other half of the
hint names a rule, which is the older mechanism for the same job and the subject
of the module on [[event-triggers-and-rules]].

The other two events refuse with their own wording and their own hint.

```console runnable
$ psql -w -c "update io_joined set label = 'green' where id = 1"; echo "exit $?"
ERROR:  cannot update view "io_joined"
DETAIL:  Views that do not select from a single table or view are not automatically updatable.
HINT:  To enable updating the view, provide an INSTEAD OF UPDATE trigger or an unconditional ON UPDATE DO INSTEAD rule.
exit 1
```

```console runnable
$ psql -w -c "delete from io_joined where id = 1"; echo "exit $?"
ERROR:  cannot delete from view "io_joined"
DETAIL:  Views that do not select from a single table or view are not automatically updatable.
HINT:  To enable deleting from the view, provide an INSTEAD OF DELETE trigger or an unconditional ON DELETE DO INSTEAD rule.
exit 1
```

So each event is refused separately and fixed separately. A view with an INSTEAD
OF INSERT trigger and nothing else is a view you can insert into and not update,
and the server will tell you so in exactly these words. That is the first thing
to expect and the last thing most people expect.

## Writing one

The function is an ordinary trigger function of the kind the module on
[[functions-and-procedures]] built. It returns the trigger pseudo type, it takes
no arguments, and it reads `NEW` the way a row trigger does. What makes it an
INSTEAD OF function is nothing about the function; it is the trigger.

```console runnable
$ cat f1.sql
create function io_ins_only() returns trigger language plpgsql as $$
begin
  insert into io_bin values (new.id + 100, new.label) on conflict do nothing;
  insert into io_part values (new.id, new.name, new.id + 100);
  return new;
end;
$$;
```

```console runnable
$ psql -w -f f1.sql
CREATE FUNCTION
```

The body does the work the server would not guess at: a row for the bin, a row
for the part, pointing at each other. Now the trigger.

```console runnable
$ psql -w -c "create trigger io_t1 instead of insert on io_joined for each row execute function io_ins_only()"
CREATE TRIGGER
```

```console runnable
$ psql -w -c "select tgname, tgtype, tgtype & 1 as row_bit, tgtype & 2 as before_bit, tgtype & 4 as insert_bit, tgtype & 64 as instead_bit from pg_trigger where tgname = 'io_t1'"
 tgname | tgtype | row_bit | before_bit | insert_bit | instead_bit 
--------+--------+---------+------------+------------+-------------
 io_t1  |     69 |       1 |          0 |          4 |          64
(1 row)
```

The type column is sixty nine, which is the row bit and the insert bit and one
more bit worth sixty four. That sixty four is the whole feature. The before bit
is zero, because INSTEAD OF is a third timing rather than a variation on before,
and the row bit is one, because there is no other choice here, as the refusals
later will show.

```console runnable
$ psql -w -c "select pg_get_triggerdef(oid) as the_definition from pg_trigger where tgname = 'io_t1'"
                                             the_definition                                             
--------------------------------------------------------------------------------------------------------
 CREATE TRIGGER io_t1 INSTEAD OF INSERT ON public.io_joined FOR EACH ROW EXECUTE FUNCTION io_ins_only()
(1 row)
```

The server reconstructs the statement from those bits rather than storing the
text you typed, so the printed definition is the canonical spelling of what the
trigger actually is.

Now look at the standard view again.

```console runnable
$ psql -w -c "select table_name, is_updatable, is_insertable_into, is_trigger_updatable, is_trigger_insertable_into, is_trigger_deletable from information_schema.views where table_name = 'io_joined'"
 table_name | is_updatable | is_insertable_into | is_trigger_updatable | is_trigger_insertable_into | is_trigger_deletable 
------------+--------------+--------------------+----------------------+----------------------------+----------------------
 io_joined  | NO           | NO                 | NO                   | YES                        | NO
(1 row)
```

`is_insertable_into` still says no. `is_trigger_insertable_into` says yes. Both
are correct, and they are answering the two different questions from the start of
the lesson: the server still cannot rewrite a write to this view, and this view
now has a trigger for the insert event. The two update columns and the delete
column are still no, because one trigger was created and it covers one event.

The bit field answers the question you actually want answered.

```console runnable
$ psql -w -c "select pg_relation_is_updatable('io_joined'::regclass, false) as without_triggers, pg_relation_is_updatable('io_joined'::regclass, true) as with_triggers"
 without_triggers | with_triggers 
------------------+---------------
                0 |             8
(1 row)
```

Zero when you tell it to ignore triggers, eight when you tell it to count them.
Eight is the insert bit of that field. The number went from nothing to one event,
and the one event is the one the trigger was created for.

```console runnable
$ psql -w -c "insert into io_joined values (3, 'peg', 'green')"
INSERT 0 1
```

```console runnable
$ psql -w -c "select * from io_part order by id"
 id | name | bin_id 
----+------+--------
  1 | shim |      1
  2 | clip |      2
  3 | peg  |    103
(3 rows)
```

```console runnable
$ psql -w -c "select * from io_bin order by id"
 id  | label 
-----+-------
   1 | red
   2 | blue
 103 | green
(3 rows)
```

```console runnable
$ psql -w -c "select * from io_joined order by id"
 id | name | label 
----+------+-------
  1 | shim | red
  2 | clip | blue
  3 | peg  | green
(3 rows)
```

One statement against a view that the server called unwritable thirty lines ago,
and two rows in two different tables. Nothing about the statement says any of
this happened, which is the point and the price.

## What RETURNING gives you

A write to a table with RETURNING gives you the row as it was stored, which is
how the module on [[writing-data]] used it. A write to a view with an INSTEAD OF
trigger gives you the row the function returned, and those are two different
things that happen to be the same most of the time.

```console runnable
$ psql -w -c "insert into io_joined values (4, 'nut', 'gold') returning *"
 id | name | label 
----+------+-------
  4 | nut  | gold
(1 row)

INSERT 0 1
```

That looks like the stored row because the function returned `NEW` unchanged.
Here is a function that does not.

```console runnable
$ cat f4.sql
create function io_lie() returns trigger language plpgsql as $$
begin
  insert into io_bin values (new.id + 100, new.label) on conflict do nothing;
  insert into io_part values (new.id, upper(new.name), new.id + 100);
  new.name := 'something else entirely';
  new.label := 'and a label nobody stored';
  return new;
end;
$$;
```

```console runnable
$ psql -w -f f4.sql
CREATE FUNCTION
```

```console runnable
$ psql -w -c "drop trigger io_t1 on io_joined"
DROP TRIGGER
```

```console runnable
$ psql -w -c "create trigger io_t2 instead of insert on io_joined for each row execute function io_lie()"
CREATE TRIGGER
```

It stores the name in capitals, and then changes both fields of `NEW` to
something it never wrote anywhere, and returns that.

```console runnable
$ psql -w -c "insert into io_joined values (5, 'bolt', 'grey') returning id, name, label"
 id |          name           |           label           
----+-------------------------+---------------------------
  5 | something else entirely | and a label nobody stored
(1 row)

INSERT 0 1
```

```console runnable
$ psql -w -c "select * from io_part where id = 5"
 id | name | bin_id 
----+------+--------
  5 | BOLT |    105
(1 row)
```

```console runnable
$ psql -w -c "select * from io_joined where id = 5"
 id | name | label 
----+------+-------
  5 | BOLT | grey
(1 row)
```

The client was told the row contains two values that are in no table. The stored
row has the name in capitals and the label from the bin it was pointed at. There
is no mechanism anywhere that checks the returned row against what was written,
because for a view there is nothing to check it against: the server does not know
which rows of which tables this view's row came from. That is the whole reason
the trigger exists.

The rule to carry away is that RETURNING from a view is a claim by the trigger
function rather than a reading of the database, so a client that writes through a
view and trusts RETURNING is trusting the trigger author. Write the function so
the claim is true: return `NEW` for an insert or an update, return `OLD` for a
delete, and change a field only when you changed it in the table too.

## What returning null does

A before row trigger that returns null cancels the write for that row. An
INSTEAD OF trigger that returns null does something that sounds the same and is
worse, because for a view there was no write to cancel; the function was the
write.

```console runnable
$ cat f5.sql
create function io_null() returns trigger language plpgsql as $$
begin
  return null;
end;
$$;
```

```console runnable
$ psql -w -f f5.sql
CREATE FUNCTION
```

```console runnable
$ psql -w -c "drop trigger io_t2 on io_joined"
DROP TRIGGER
```

```console runnable
$ psql -w -c "create trigger io_t3 instead of insert or update or delete on io_joined for each row execute function io_null()"
CREATE TRIGGER
```

```console runnable
$ psql -w -c "insert into io_joined values (6, 'skip', 'red')"
INSERT 0 0
```

```console runnable
$ psql -w -c "insert into io_joined values (6, 'skip', 'red') returning *"
 id | name | label 
----+------+-------
(0 rows)

INSERT 0 0
```

```console runnable
$ psql -w -c "update io_joined set name = 'gone' where id = 1"
UPDATE 0
```

```console runnable
$ psql -w -c "delete from io_joined where id = 1"
DELETE 0
```

```console runnable
$ psql -w -c "select count(*) as rows_in_io_part from io_part"
 rows_in_io_part 
-----------------
               5
(1 row)
```

Zero, zero and zero, and the row count unchanged. No error, nothing on the error
stream, and an exit status of zero every time. The command tag is the only
evidence, and the count in a command tag is the one piece of information almost
no application reads.

This is the single most important failure mode in the lesson, because it is what
a half finished trigger looks like. A function with a branch for insert that
returns `NEW` and no branch for update returns null from a procedural language
function that fell off the end, so every update through that view is a silent no
operation. The fix is the same as the fix for the same mistake in a row trigger:
a function covering several events must test the operation and return something
for each of them.

## The three write paths

One function can carry all three events, and one trigger can name all three.

```console runnable
$ cat f2.sql
create function io_all() returns trigger language plpgsql as $$
begin
  if tg_op = 'INSERT' then
    insert into io_bin values (new.id + 100, new.label) on conflict do nothing;
    insert into io_part values (new.id, new.name, new.id + 100);
    return new;
  elsif tg_op = 'UPDATE' then
    update io_part set name = new.name where id = old.id;
    update io_bin set label = new.label where id = (select bin_id from io_part where id = old.id);
    return new;
  else
    delete from io_part where id = old.id;
    return old;
  end if;
end;
$$;
```

```console runnable
$ psql -w -f f2.sql
CREATE FUNCTION
```

```console runnable
$ psql -w -c "drop trigger io_t3 on io_joined"
DROP TRIGGER
```

```console runnable
$ psql -w -c "create trigger io_t4 instead of insert or update or delete on io_joined for each row execute function io_all()"
CREATE TRIGGER
```

```console runnable
$ psql -w -c "select tgname, tgtype, tgtype & 1 as row_bit, tgtype & 4 as insert_bit, tgtype & 8 as delete_bit, tgtype & 16 as update_bit, tgtype & 64 as instead_bit from pg_trigger where tgname = 'io_t4'"
 tgname | tgtype | row_bit | insert_bit | delete_bit | update_bit | instead_bit 
--------+--------+---------+------------+------------+------------+-------------
 io_t4  |     93 |       1 |          4 |          8 |         16 |          64
(1 row)
```

The type column is ninety three now, which is the row bit and all three event
bits and the sixty four. One catalogue row, three events.

```console runnable
$ psql -w -c "select pg_get_triggerdef(oid) as the_definition from pg_trigger where tgname = 'io_t4'"
                                                    the_definition                                                     
-----------------------------------------------------------------------------------------------------------------------
 CREATE TRIGGER io_t4 INSTEAD OF INSERT OR DELETE OR UPDATE ON public.io_joined FOR EACH ROW EXECUTE FUNCTION io_all()
(1 row)
```

The printed definition lists the events in the server's own order rather than the
order they were written in, which is a small thing worth knowing when you compare
a dump against a migration script.

```console runnable
$ psql -w -c "select table_name, is_trigger_insertable_into, is_trigger_updatable, is_trigger_deletable from information_schema.views where table_name = 'io_joined'"
 table_name | is_trigger_insertable_into | is_trigger_updatable | is_trigger_deletable 
------------+----------------------------+----------------------+----------------------
 io_joined  | YES                        | YES                  | YES
(1 row)
```

```console runnable
$ psql -w -c "select pg_relation_is_updatable('io_joined'::regclass, true) as with_triggers"
 with_triggers 
---------------
            28
(1 row)
```

All three trigger columns say yes and the bit field says twenty eight, which is
the same number the base table and the plain view gave at the start of the
lesson. As far as that function is concerned the join view is now as writable as
a table.

```console runnable
$ psql -w -c "insert into io_joined values (7, 'cog', 'green')"
INSERT 0 1
```

```console runnable
$ psql -w -c "update io_joined set name = 'COG', label = 'olive' where id = 7"
UPDATE 1
```

```console runnable
$ psql -w -c "select * from io_joined order by id"
 id | name | label 
----+------+-------
  1 | shim | red
  2 | clip | blue
  3 | peg  | green
  4 | nut  | gold
  5 | BOLT | grey
  7 | COG  | olive
(6 rows)
```

```console runnable
$ psql -w -c "select * from io_bin order by id"
 id  | label 
-----+-------
   1 | red
   2 | blue
 103 | green
 104 | gold
 105 | grey
 107 | olive
(6 rows)
```

```console runnable
$ psql -w -c "delete from io_joined where id = 7 returning *"
 id | name | label 
----+------+-------
  7 | COG  | olive
(1 row)

DELETE 1
```

```console runnable
$ psql -w -c "select count(*) as rows_in_io_part from io_part"
 rows_in_io_part 
-----------------
               5
(1 row)
```

Three statements, three branches of one function, and the update reached both
base tables because the function updated both. The delete returned the row it was
given, which is what a delete has to return, and the row count is back where it
started.

Two details in the output deserve a second look. The update changed a label in
`io_bin`, which is a row that other parts of the view share, so an update through
a join view can change rows the client never named. And the delete removed only
the part, not the bin, because the function decided that. Both of those are
decisions made inside a function body that nothing in the statement mentions.
That is the real cost of an INSTEAD OF trigger: the write now means whatever the
author of the function decided it means, and the only place that is written down
is the function.

## The seven refusals

The boundary of the feature is seven refusals, and they read as a list of
everything an INSTEAD OF trigger is not.

```console runnable
$ psql -w -c "create trigger io_x1 instead of insert on io_joined for each statement execute function io_all()"; echo "exit $?"
ERROR:  INSTEAD OF triggers must be FOR EACH ROW
exit 1
```

```console runnable
$ psql -w -c "create trigger io_x2 instead of insert on io_part for each row execute function io_all()"; echo "exit $?"
ERROR:  "io_part" is a table
DETAIL:  Tables cannot have INSTEAD OF triggers.
exit 1
```

```console runnable
$ psql -w -c "create trigger io_x3 instead of truncate on io_joined for each row execute function io_all()"; echo "exit $?"
ERROR:  "io_joined" is a view
DETAIL:  Views cannot have TRUNCATE triggers.
exit 1
```

```console runnable
$ psql -w -c "create trigger io_x4 instead of insert on io_joined for each row when (new.id > 1) execute function io_all()"; echo "exit $?"
ERROR:  INSTEAD OF triggers cannot have WHEN conditions
exit 1
```

```console runnable
$ psql -w -c "create trigger io_x5 instead of update of name on io_joined for each row execute function io_all()"; echo "exit $?"
ERROR:  INSTEAD OF triggers cannot have column lists
exit 1
```

```console runnable
$ psql -w -c "create trigger io_x6 instead of insert on io_joined referencing new table as added for each row execute function io_all()"; echo "exit $?"
ERROR:  "io_joined" is a view
DETAIL:  Triggers on views cannot have transition tables.
exit 1
```

```console runnable
$ psql -w -c "create trigger io_x7 before insert on io_joined for each row execute function io_all()"; echo "exit $?"
ERROR:  "io_joined" is a view
DETAIL:  Views cannot have row-level BEFORE or AFTER triggers.
exit 1
```

```console runnable
$ psql -w -c "create trigger io_x8 instead of insert on io_mat for each row execute function io_all()"; echo "exit $?"
ERROR:  relation "io_mat" cannot have triggers
DETAIL:  This operation is not supported for materialized views.
exit 1
```

Row level only, views only, no truncate, no condition, no column list, no
transition table, nothing at the other two timings at row level, and nothing at
all on a materialized view. The first five are about the INSTEAD OF timing
itself: there is no set to look at, so there is no statement level form, and
there is no row to test, so there is no condition. The condition and column list
refusals are the ones worth remembering, because they are both ways of saying
that the cheap filter a row trigger can have is not available here, and a filter
in an INSTEAD OF trigger has to be an IF statement in the body.

The transition table refusal is the general rule for views rather than a rule
about this timing, as is the before row refusal, and both were met from the other
side in the module's earlier lessons. A view takes statement triggers at either
timing and row triggers only at the INSTEAD OF timing, and that is the whole of
it.

## A view over the view

Views are built on views, so the obvious question is what happens two levels up.

```console runnable
$ psql -w -c "create view io_outer as select id, name, label from io_joined"
CREATE VIEW
```

```console runnable
$ psql -w -c "select table_name, is_updatable, is_insertable_into, is_trigger_insertable_into from information_schema.views where table_name = 'io_outer'"
 table_name | is_updatable | is_insertable_into | is_trigger_insertable_into 
------------+--------------+--------------------+----------------------------
 io_outer   | NO           | NO                 | NO
(1 row)
```

All three columns say no, and that is the answer to a question nobody asked. The
outer view has no trigger of its own, and the server cannot rewrite a write to it
by itself either. Now ask the question you meant.

```console runnable
$ psql -w -c "select pg_relation_is_updatable('io_outer'::regclass, true) as with_triggers"
 with_triggers 
---------------
            28
(1 row)
```

```console runnable
$ psql -w -c "insert into io_outer values (8, 'through two views', 'pink')"; echo "exit $?"
INSERT 0 1
exit 0
```

```console runnable
$ psql -w -c "select * from io_part order by id"
 id |       name        | bin_id 
----+-------------------+--------
  1 | shim              |      1
  2 | clip              |      2
  3 | peg               |    103
  4 | nut               |    104
  5 | BOLT              |    105
  8 | through two views |    108
(6 rows)
```

Twenty eight, and the write landed in the base table. The outer view selects from
a single relation and nothing else, so the server rewrote the insert into an
insert on the inner view, and the inner view's trigger took it from there. The
chain works, and the standard view's three columns describe only the view in
front of you.

That is the practical reason to use the function rather than the standard view
when you want to know whether a write will work. The standard columns answer
what the SQL standard defines them to answer, which is about this view alone. The
function follows the chain.

## A view that was already writable

Nothing stops you from putting an INSTEAD OF trigger on a view the server could
have handled by itself. It is worth doing once, because the result answers a
question you will eventually have to answer about somebody else's schema.

```console runnable
$ cat f6.sql
create function io_take() returns trigger language plpgsql as $$
begin
  insert into io_part values (new.id, new.name || ' through the trigger', new.bin_id);
  return new;
end;
$$;
```

```console runnable
$ psql -w -f f6.sql
CREATE FUNCTION
```

```console runnable
$ psql -w -c "insert into io_flat values (10, 'by the rewriter', 1)"
INSERT 0 1
```

That insert went through the server's own rewrite, so the name was stored as it
was given. Now attach the trigger.

```console runnable
$ psql -w -c "create trigger io_t5 instead of insert on io_flat for each row execute function io_take()"
CREATE TRIGGER
```

```console runnable
$ psql -w -c "insert into io_flat values (11, 'by the trigger', 1)"
INSERT 0 1
```

```console runnable
$ psql -w -c "select id, name from io_part where id in (10, 11) order by id"
 id |                name                
----+------------------------------------
 10 | by the rewriter
 11 | by the trigger through the trigger
(2 rows)
```

Same statement, same view, different stored row. The trigger took the write. The
rewrite is not consulted when a trigger exists for that event; the trigger is the
write, which is what the word instead means.

```console runnable
$ psql -w -c "select table_name, is_updatable, is_insertable_into, is_trigger_insertable_into, is_trigger_updatable from information_schema.views where table_name = 'io_flat'"
 table_name | is_updatable | is_insertable_into | is_trigger_insertable_into | is_trigger_updatable 
------------+--------------+--------------------+----------------------------+----------------------
 io_flat    | YES          | YES                | YES                        | NO
(1 row)
```

Both groups say yes at once now, which is the one combination the first section
of the lesson did not show. The view is auto updatable and it has an insert
trigger, and the trigger wins for inserts.

```console runnable
$ psql -w -c "update io_flat set name = 'still the rewriter' where id = 10"
UPDATE 1
```

```console runnable
$ psql -w -c "select id, name from io_part where id = 10"
 id |        name        
----+--------------------
 10 | still the rewriter
(1 row)
```

The update went the other way, because there is no update trigger. So a trigger
takes over the event it names and no other event, and a view can be half rewritten
and half triggered with nothing in its definition saying which half is which. If
you ever meet a view where one kind of write behaves oddly and the others are
fine, this is the first thing to look for.

## A column default on a view

A view has no storage, so it is easy to assume it has no defaults. It can have
them, and they are applied before the trigger sees the row.

```console runnable
$ psql -w -c "alter view io_flat alter column name set default 'the default on the view'"
ALTER VIEW
```

```console runnable
$ psql -w -c "select a.attname, pg_get_expr(d.adbin, d.adrelid) as the_default from pg_attrdef d join pg_attribute a on a.attrelid = d.adrelid and a.attnum = d.adnum where d.adrelid = 'io_flat'::regclass"
 attname |           the_default           
---------+---------------------------------
 name    | 'the default on the view'::text
(1 row)
```

The default is recorded against the view in the ordinary place defaults are
recorded, which is the catalogue of column defaults, with the view as the
relation. Now insert without naming that column.

```console runnable
$ psql -w -c "insert into io_flat (id, bin_id) values (12, 2)"
INSERT 0 1
```

```console runnable
$ psql -w -c "select id, name from io_part where id = 12"
 id |                    name                     
----+---------------------------------------------
 12 | the default on the view through the trigger
(1 row)
```

The function received a `NEW` whose name was the view's default, not null, and
then added its own suffix. That ordering is the useful part: the default belongs
to the view, the trigger belongs to the write, and the default has already been
substituted by the time the body runs. It is the only way to give a column a
default on something that has no columns to put one in.

```console runnable
$ psql -w -c "alter view io_flat alter column name drop default"
ALTER VIEW
```

```console runnable
$ psql -w -c "select count(*) as defaults_left from pg_attrdef where adrelid = 'io_flat'::regclass"
 defaults_left 
---------------
             0
(1 row)
```

It comes off the same way it went on.

## Statement triggers beside it

A view can carry statement triggers at the ordinary two timings, and they fire
around the INSTEAD OF calls rather than instead of them.

```console runnable
$ cat f3.sql
create function io_trace() returns trigger language plpgsql as $$
begin
  raise notice '% at % level, depth %, old id %, new id %', tg_op, tg_level,
    pg_trigger_depth(), coalesce(old.id::text, 'none'), coalesce(new.id::text, 'none');
  if tg_op = 'INSERT' then
    insert into io_bin values (new.id + 100, new.label) on conflict do nothing;
    insert into io_part values (new.id, new.name, new.id + 100);
    return new;
  elsif tg_op = 'UPDATE' then
    update io_part set name = new.name where id = old.id;
    return new;
  else
    delete from io_part where id = old.id;
    return old;
  end if;
end;
$$;
```

```console runnable
$ psql -w -f f3.sql
CREATE FUNCTION
```

```console runnable
$ cat f7.sql
create function io_say() returns trigger language plpgsql as $$
begin
  raise notice '% % %', tg_name, tg_when, tg_level;
  return null;
end;
$$;
```

```console runnable
$ psql -w -f f7.sql
CREATE FUNCTION
```

```console runnable
$ psql -w -c "drop trigger io_t4 on io_joined"
DROP TRIGGER
```

```console runnable
$ psql -w -c "create trigger io_s1 before insert on io_joined for each statement execute function io_say()"
CREATE TRIGGER
```

```console runnable
$ psql -w -c "create trigger io_s3 after insert on io_joined for each statement execute function io_say()"
CREATE TRIGGER
```

```console runnable
$ psql -w -c "create trigger io_s2 instead of insert on io_joined for each row execute function io_trace()"
CREATE TRIGGER
```

```console runnable
$ psql -w -q -c "insert into io_joined values (30, 'one', 'pink'), (31, 'two', 'teal')"
NOTICE:  io_s1 BEFORE STATEMENT
NOTICE:  INSERT at ROW level, depth 1, old id none, new id 30
NOTICE:  INSERT at ROW level, depth 1, old id none, new id 31
NOTICE:  io_s3 AFTER STATEMENT
```

Before statement once, the INSTEAD OF call once per row, after statement once.
The depth reading says one inside the INSTEAD OF body, so an INSTEAD OF trigger
counts as a trigger for the depth function exactly as any other does, and the
`OLD` reading says none for an insert, as it would in a row trigger.

```console runnable
$ psql -w -c "select tgname, tgtype & 64 as instead_bit, tgtype & 1 as row_bit from pg_trigger where tgrelid = 'io_joined'::regclass and not tgisinternal order by tgname"
 tgname | instead_bit | row_bit 
--------+-------------+---------
 io_s1  |           0 |       0
 io_s2  |          64 |       1
 io_s3  |           0 |       0
(3 rows)
```

Three triggers on one view, told apart by two bits. The two statement triggers
have neither bit; the INSTEAD OF one has both.

```console runnable
$ psql -w -c "select count(*) as rows_in_io_part from io_part"
 rows_in_io_part 
-----------------
              11
(1 row)
```

This is the arrangement to use when a view needs both a per row write and a per
statement summary, and it is the arrangement to expect in somebody else's schema
when a single write through a view produces more log lines than there were rows.

## No check option, so guard in the body

A plain updatable view can be told to reject rows that would not be visible
through it afterwards. That clause is worth seeing first, because the next
reading is about not being able to use it.

```console runnable
$ psql -w -c "create view io_checked as select id, name, bin_id from io_part where bin_id = 1 with local check option"
CREATE VIEW
```

```console runnable
$ psql -w -c "select table_name, check_option, is_updatable from information_schema.views where table_name = 'io_checked'"
 table_name | check_option | is_updatable 
------------+--------------+--------------
 io_checked | LOCAL        | YES
(1 row)
```

```console runnable
$ psql -w -c "insert into io_checked values (20, 'in the red bin', 1)"
INSERT 0 1
```

```console runnable
$ psql -w -c "insert into io_checked values (21, 'in the blue bin', 2)"; echo "exit $?"
ERROR:  new row violates check option for view "io_checked"
DETAIL:  Failing row contains (21, in the blue bin, 2).
exit 1
```

A row in the red bin is accepted and a row in the blue bin is refused, with the
offending row in the DETAIL line, and the server did that from the view
definition with no code anywhere. Now try the same thing on the join view.

```console runnable
$ psql -w -c "create view io_bad as select p.id, p.name, b.label from io_part p join io_bin b on b.id = p.bin_id with local check option"; echo "exit $?"
ERROR:  WITH CHECK OPTION is supported only on automatically updatable views
HINT:  Views that do not select from a single table or view are not automatically updatable.
exit 1
```

Refused at creation, with a hint repeating the sentence the whole lesson started
from. So the two features do not combine: a view you had to write a trigger for
cannot have a check option, which means the validation a check option would have
done has to be in the body.

```console runnable
$ psql -w -c "create view io_guarded as select p.id, p.name, b.label from io_part p join io_bin b on b.id = p.bin_id"
CREATE VIEW
```

```console runnable
$ cat f8.sql
create function io_guard() returns trigger language plpgsql as $$
begin
  if new.label is distinct from 'red' then
    raise exception 'this view only accepts rows in the red bin, not %', new.label
      using errcode = 'check_violation';
  end if;
  insert into io_part values (new.id, new.name, 1);
  return new;
end;
$$;
```

```console runnable
$ psql -w -f f8.sql
CREATE FUNCTION
```

```console runnable
$ psql -w -c "create trigger io_t9 instead of insert on io_guarded for each row execute function io_guard()"
CREATE TRIGGER
```

```console runnable
$ psql -w -c "insert into io_guarded values (22, 'allowed', 'red')"
INSERT 0 1
```

```console runnable
$ psql -w -c "insert into io_guarded values (23, 'refused', 'blue')"; echo "exit $?"
ERROR:  this view only accepts rows in the red bin, not blue
CONTEXT:  PL/pgSQL function io_guard() line 4 at RAISE
exit 1
```

```console runnable
$ psql -w -c "select count(*) as rows_in_io_part from io_part"
 rows_in_io_part 
-----------------
              13
(1 row)
```

One row accepted, one refused with the message the function chose, and the row
count moved by one. That is the replacement for a check option, and it is better
in one way and worse in two. Better, because the message is yours and can say
which rule was broken. Worse, because the rule is now in a function body rather
than in the view definition where a reader would look for it, and because an
error raised in a function body cannot be checked against the rows already in the
view the way a check option can.

The error code is worth the one extra clause the body spends on it. Raising with
the check violation code means a client that looks at the code rather than the
text sees the same thing it would have seen from a real check option, which keeps
the error handling in the application the same whichever way the rule was
written.

## The same job in MySQL

MySQL has no INSTEAD OF trigger. What it has instead is a much more generous
notion of which views are writable, which means the question this lesson asks
comes up less often there and cannot be answered at all when it does.

```console runnable
$ mysql learner -NB -e "select table_name, is_updatable, check_option from information_schema.views where table_schema = 'learner' and table_name like 'mo#_%' escape '#' order by 1"
mo_checked	YES	CASCADED
mo_counted	NO	NONE
mo_flat	YES	NONE
mo_joined	YES	NONE
```

The join view says it is updatable, which Postgres would never say. So the first
reading is the one Postgres refuses.

```console runnable
$ mysql learner -e "insert into mo_joined values (9, 'cog', 'green')"; echo "exit $?"
ERROR 1394 (HY000) at line 1: Can not insert into join view 'learner.mo_joined' without fields list
exit 1
```

Not quite. The insert needs a column list, because MySQL will route an insert
through a join view only when every column named belongs to one base table. Give
it one.

```console runnable
$ mysql learner -e "insert into mo_joined (id, name) values (9, 'cog')"; echo "exit $?"
exit 0
```

```console runnable
$ mysql learner -NB -e "select id, name, coalesce(bin_id, 0) as bin_id from mo_part order by id"
1	shim	1
2	clip	2
9	cog	0
```

It worked, and it wrote the part and left the bin reference null, because the
field list named only columns of one table and nothing told it what to do about
the other. Postgres would have refused the statement; MySQL wrote half a row.
Which of those you prefer is a real question, and the answer in production is
usually the refusal.

```console runnable
$ mysql learner -e "update mo_joined set name = 'COG' where id = 1"; echo "exit $?"
exit 0
```

```console runnable
$ mysql learner -e "delete from mo_joined where id = 2"; echo "exit $?"
ERROR 1395 (HY000) at line 1: Can not delete from join view 'learner.mo_joined'
exit 1
```

```console runnable
$ mysql learner -NB -e "select id, name from mo_part order by id"
1	COG
2	clip
9	cog
```

So the three events are not equal there either. An update through a join view
works when it touches one table, and a delete through a join view is refused
outright with its own error number, because a delete has no column list to narrow
it with and the server will not guess which side to delete from.

```console runnable
$ mysql learner -e "insert into mo_counted values (1, 9)"; echo "exit $?"
ERROR 1471 (HY000) at line 1: The target table mo_counted of the INSERT is not insertable-into
exit 1
```

A view with a GROUP BY is not insertable there either, so the aggregate case is
the one thing the two engines agree about completely.

```console runnable
$ mysql learner -e "create trigger mo_t1 instead of insert on mo_joined for each row set @x = 1"; echo "exit $?"
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'instead of insert on mo_joined for each row set @x = 1' at line 1
exit 1
```

```console runnable
$ mysql learner -e "create trigger mo_t2 before insert on mo_joined for each row set @x = 1"; echo "exit $?"
ERROR 1347 (HY000) at line 1: 'learner.mo_joined' is not BASE TABLE
exit 1
```

Two refusals rather than one. The INSTEAD OF timing is not in the grammar, so it
is a syntax error, and the ordinary timings are refused because the object is not
a base table. There is no third thing to try.

```console runnable
$ mysql learner -NB -e "select count(*) as instead_of_triggers from information_schema.triggers where action_timing = 'INSTEAD OF'"
0
```

Zero in the whole server, which is the clean way to say the feature does not
exist.

What MySQL does have is the clause Postgres could not give the join view.

```console runnable
$ mysql learner -e "insert into mo_checked values (10, 'in the red bin', 1)"; echo "exit $?"
exit 0
```

```console runnable
$ mysql learner -e "insert into mo_checked values (11, 'in the blue bin', 2)"; echo "exit $?"
ERROR 1369 (HY000) at line 1: CHECK OPTION failed 'learner.mo_checked'
exit 1
```

```console runnable
$ mysql learner -NB -e "select id, name, bin_id from mo_part where id >= 10 order by id"
10	in the red bin	1
```

A check option on an updatable view, enforced, with the view's own name in the
error. So the two engines have swapped: Postgres gives you a trigger and no check
option on a complex view, MySQL gives you a check option and no trigger. If the
rule you need to enforce is a simple predicate over the view's own columns,
MySQL's answer is less code. If the write needs to go to two tables, MySQL has no
answer at all.

## The same job in SQLite

SQLite is the other extreme and ends up agreeing with Postgres. A view there is
read only, full stop, whatever its query looks like.

```console runnable
$ sqlite3 io.db ".schema sj"
CREATE VIEW sj as select a.id, a.name, b.label from sa a join sb b on b.id = a.bin_id
/* sj(id,name,label) */;
```

```console runnable
$ sqlite3 io.db "insert into sj values (9, 'cog', 'green');"; echo "exit $?"
Error: in prepare, cannot modify sj because it is a view
exit 1
```

```console runnable
$ sqlite3 io.db "update sj set name = 'x' where id = 1;"; echo "exit $?"
Error: in prepare, cannot modify sj because it is a view
exit 1
```

```console runnable
$ sqlite3 io.db "delete from sj where id = 1;"; echo "exit $?"
Error: in prepare, cannot modify sj because it is a view
exit 1
```

One wording for all three events, and the plain view from the first section of
this lesson would get the same refusal, because SQLite has no rewriting machinery
at all. There is no auto updatable view to lose, so the trigger is not a fallback
there; it is the only mechanism.

```console runnable
$ cat s1.sql
create trigger sj_ins instead of insert on sj begin
  insert into sb values (new.id + 100, new.label);
  insert into sa values (new.id, new.name, new.id + 100);
end;
```

```console runnable
$ sqlite3 io.db < s1.sql; echo "exit $?"
exit 0
```

```console runnable
$ sqlite3 io.db "insert into sj values (9, 'cog', 'green');"; echo "exit $?"
exit 0
```

```console runnable
$ sqlite3 -table io.db "select id, name, bin_id from sa order by id"
+----+------+--------+
| id | name | bin_id |
+----+------+--------+
| 1  | shim | 1      |
| 2  | clip | 2      |
| 9  | cog  | 109    |
+----+------+--------+
```

The body is a block of statements rather than a function call, since SQLite has
no way to store a function, and the result is the same: two tables written from
one statement against a view.

```console runnable
$ cat s2.sql
create trigger sj_upd instead of update on sj begin
  update sa set name = new.name where id = old.id;
end;
create trigger sj_del instead of delete on sj begin
  delete from sa where id = old.id;
end;
```

```console runnable
$ sqlite3 io.db < s2.sql; echo "exit $?"
exit 0
```

```console runnable
$ sqlite3 io.db "update sj set name = 'COG' where id = 9;"; echo "exit $?"
exit 0
```

```console runnable
$ sqlite3 -table io.db "select id, name from sa where id = 9"
+----+------+
| id | name |
+----+------+
| 9  | COG  |
+----+------+
```

```console runnable
$ sqlite3 io.db "delete from sj where id = 9;"; echo "exit $?"
exit 0
```

```console runnable
$ sqlite3 -table io.db "select count(*) as rows_in_sa from sa"
+------------+
| rows_in_sa |
+------------+
| 2          |
+------------+
```

All three events, the same shape as the Postgres function with one trigger per
event instead of one function with three branches. The refusals for an INSTEAD OF
trigger at row level and a condition do not exist here because the level and the
condition clauses are not part of the statement.

Two readings are different enough from Postgres to be worth the space. The first
is RETURNING.

```console runnable
$ sqlite3 io.db "insert into sj values (20, 'returned', 'teal') returning *;"; echo "exit $?"
20|returned|teal
exit 0
```

That is the row the statement supplied, not a row the trigger returned, because
the body has no return value and nothing to put one in. So SQLite's answer to the
RETURNING question is the honest one by accident: it hands back what you sent.

```console runnable
$ sqlite3 -table io.db "insert into sj values (21, 'counted', 'pink'); select changes() as changes_after_the_statement;"
+-----------------------------+
| changes_after_the_statement |
+-----------------------------+
| 0                           |
+-----------------------------+
```

And the function that says how many rows the last statement changed says zero,
because the writes the trigger did are the trigger's and not the statement's. A
client counting rows written through a view in SQLite gets nothing from that
function, which is the same lesson as the Postgres command tag from a different
direction.

```console runnable
$ sqlite3 io.db "create trigger sa_bad instead of insert on sa begin select 1; end;"; echo "exit $?"
Error: in prepare, cannot create INSTEAD OF trigger on table: sa
exit 1
```

```console runnable
$ sqlite3 io.db "create trigger sj_bad before insert on sj begin select 1; end;"; echo "exit $?"
Error: in prepare, cannot create BEFORE trigger on view: sj
exit 1
```

```console runnable
$ sqlite3 -table io.db "select name, tbl_name from sqlite_schema where type = 'trigger' order by name"
+--------+----------+
|  name  | tbl_name |
+--------+----------+
| sj_del | sj       |
| sj_ins | sj       |
| sj_upd | sj       |
+--------+----------+
```

Two refusals that mirror the Postgres pair exactly: the timing belongs to views
and the other timings do not, and the trigger is recorded against the view in the
same table as everything else in the schema.

## What to remember

A view is writable by itself only when it selects from one table, changes none of
its rows, and lists plain columns, which is why two of the hundred and forty five
views in the server's own schemas qualify and no more.

The refusal for every other view names the event and ends in a hint naming the
INSTEAD OF trigger for that event, so the error message is the instruction.

INSTEAD OF is a third timing rather than a variation on before, worth sixty four
in the trigger type column, and the three event bits sit beside it so one trigger
can cover all three.

The two groups of columns in the standard view answer two different questions,
and a trigger updatable view says no to the group about rewriting and yes to the
group about triggers.

To ask whether a write will actually work, use the function that returns a bit
field with triggers counted, because it follows a chain of views while the
standard columns describe only the view in front of you.

RETURNING from a view hands back whatever the function returned, which nothing
checks against what was stored, so returning the wrong row is a lie the client
cannot detect.

An INSTEAD OF trigger that returns null leaves a command tag with a count of zero
and no error at all, which is what a function with a missing branch for one event
looks like from the outside.

A trigger takes over the event it names and no other, so a view can be half
rewritten by the server and half handled by a trigger with nothing in its
definition saying which half is which.

A view may have column defaults, recorded in the ordinary catalogue of defaults,
and they are substituted before the trigger body sees the row.

An INSTEAD OF trigger must be at row level, on a view, for insert or update or
delete, with no condition, no column list and no transition table, and a
materialized view takes no triggers of any kind.

A check option cannot be combined with an INSTEAD OF trigger, so the validation
moves into the body, where raising with the check violation error code keeps the
client's error handling unchanged.

MySQL has no INSTEAD OF timing and calls join views updatable instead, with an
insert that needs a column list, an update that works and a delete that is
refused, plus the check option Postgres cannot offer here.

SQLite has no writable views at all and INSTEAD OF triggers as the only
mechanism, where RETURNING hands back the row the statement supplied and the
changed row count reports zero.

```quiz
id: io-q1
question: Of the 145 views in the two system schemas, how many can be written to without a trigger, and what do they have in common?
options:
  - text: Two, and both select from a single table without changing its rows
    correct: true
    explain: The tally says 143 rows of NO against 2 of YES, and naming them gives pg_group and pg_stat_database_conflicts. The condition for the server to rewrite a write by itself is one source relation, no grouping, no set operation, no window function and plain column references, and almost every system view breaks at least one of those.
  - text: None, because the catalogue is protected against writes
    why: The tally has a row of YES with a count of 2. Nothing in that protection story appears in the reading.
  - text: All 145, because a view is just a query and the server rewrites every one
    why: The rewrite needs the view to select from a single relation and list plain columns. The reading shows 143 views that do not qualify.
  - text: Two, because those two happen to have INSTEAD OF triggers already
    why: The YES was in the is_updatable column, which is about the server rewriting the write. The trigger columns are a separate group and they say NO.
```

```quiz
id: io-q2
question: A view reports is_insertable_into as NO and is_trigger_insertable_into as YES. What does that mean?
options:
  - text: The server cannot rewrite an insert to this view by itself, but the view has an INSTEAD OF INSERT trigger, so an insert will work
    correct: true
    explain: The two groups of columns answer two different questions. The pair beginning is_ asks whether the view is automatically updatable; the three beginning is_trigger_ ask whether this view carries a trigger for that event. The reading shows the join view with exactly this combination right after the trigger was created, and the insert that follows writes two rows.
  - text: The columns contradict each other, so the view is in an inconsistent state
    why: Both readings are correct about different things. Nothing is inconsistent.
  - text: The insert will be refused, because the first column is the one that decides
    why: The insert in the reading right after this combination appeared returned INSERT 0 1 and wrote rows to two tables.
  - text: The view has a trigger that will be ignored, because the view is not updatable
    why: The trigger is exactly what makes the write work. Instead of being ignored it replaces the write entirely.
```

```quiz
id: io-q3
question: An INSTEAD OF INSERT row trigger has a type column of 69. Which parts make that number up?
options:
  - text: The row bit worth 1, the insert bit worth 4, and a bit worth 64 that means INSTEAD OF
    correct: true
    explain: Reading the bits one at a time gives 1 for row, 0 for before, 4 for insert and 64 for the timing, and the trigger covering all three events reads 93, which is the same 1 and 64 plus 4 and 8 and 16. INSTEAD OF is a third timing with its own bit rather than a variation on before, which is why the before bit is clear.
  - text: The row bit, the insert bit, and the before bit, since INSTEAD OF happens before the write
    why: The before bit reads 0 in the reading. INSTEAD OF has a bit of its own worth 64.
  - text: Only the insert bit, with 69 being the trigger identifier rather than a bit field
    why: The reading masks the number with three different bits and gets three non zero answers, which only works for a bit field.
  - text: The row bit and a bit worth 68 covering the timing and the event together
    why: The timing and the event are separate bits, which the reading shows by masking them separately and getting 64 and 4.
```

```quiz
id: io-q4
question: An INSTEAD OF INSERT function stores a row and then changes two fields of NEW before returning it. What does a client that used RETURNING see?
options:
  - text: The values the function put in NEW, which are in no table at all
    correct: true
    explain: The reading stores the name in capitals and returns a NEW whose name and label were replaced with strings nothing wrote. RETURNING from a view hands back the row the function returned, and there is nothing for the server to check it against, because it does not know which rows of which tables the view row came from. A client writing through a view and trusting RETURNING is trusting the trigger author.
  - text: The stored row, because the server re reads the view after the trigger runs
    why: There is no such re read. The next reading selects from the view and gets different values from the ones RETURNING printed.
  - text: Nothing, because RETURNING is not supported on a view with a trigger
    why: The reading prints a row of three columns and then the command tag.
  - text: An error, because the returned row does not match what was stored
    why: Nothing compares the two. That is the point of the reading.
```

```quiz
id: io-q5
question: An INSTEAD OF trigger function returns null for an update. What does the client see?
options:
  - text: A command tag of UPDATE 0, no error, and an exit status of zero
    correct: true
    explain: The reading attaches a function whose whole body returns null to all three events and gets INSERT 0 0, UPDATE 0 and DELETE 0 with the row count unchanged and nothing on the error stream. This is what a function with a branch for insert and no branch for update looks like from outside, since a procedural language function that falls off the end returns null.
  - text: An error saying the trigger function returned null
    why: There is no error. The exit status is zero and the error stream is empty.
  - text: The update proceeds, because an INSTEAD OF return value is ignored
    why: The return value is ignored for an after trigger. For an INSTEAD OF trigger null means no row was processed.
  - text: A command tag of UPDATE 1, since the trigger was called once
    why: The count in the tag is the number of rows the trigger reported processing, and a null return reports none.
```

```quiz
id: io-q6
question: Which of these is accepted on a view?
options:
  - text: A BEFORE INSERT trigger at statement level
    correct: true
    explain: The reading creates statement triggers at both ordinary timings on the join view and they fire around the INSTEAD OF calls, once before and once after. What a view refuses is a row trigger at those timings, with a detail line saying views cannot have row level BEFORE or AFTER triggers, along with a transition table and a truncate trigger of any kind.
  - text: An INSTEAD OF trigger at statement level
    why: Refused in as many words, since there is no set of rows for such a trigger to work on.
  - text: An INSTEAD OF trigger with a WHEN condition
    why: Refused with a message saying INSTEAD OF triggers cannot have WHEN conditions. A filter has to be an IF statement in the body.
  - text: An INSTEAD OF trigger naming a column list
    why: Refused with a message saying INSTEAD OF triggers cannot have column lists.
```

```quiz
id: io-q7
question: A view selects from a second view that has an INSTEAD OF INSERT trigger. The outer view reports NO in all three insert columns. Can you insert into it?
options:
  - text: Yes, and the reading proves it by finding the row in the base table afterwards
    correct: true
    explain: The outer view selects from a single relation and lists plain columns, so the server rewrites the insert onto the inner view, whose trigger then runs. The standard columns say NO because they describe only the view in front of you, while the function that returns a bit field with triggers counted says 28 and follows the chain. That function is the one to ask when you want to know whether a write will work.
  - text: No, because all three standard columns say NO
    why: The insert in the reading returned INSERT 0 1 with an exit status of zero and the row appears in the base table.
  - text: Only with a trigger of its own on the outer view
    why: The outer view has no trigger in the reading and the insert still worked.
  - text: Yes, but the row goes nowhere, since the inner trigger does not see writes from a view
    why: The reading selects from the base table afterwards and the row is there.
```

```quiz
id: io-q8
question: An INSTEAD OF INSERT trigger is put on a view the server could already write to by rewriting. What happens to inserts and to updates?
options:
  - text: Inserts go through the trigger and updates still go through the rewrite
    correct: true
    explain: The reading inserts once before the trigger exists and once after, and only the second row carries the suffix the function adds. The update that follows writes the plain value, because there is no update trigger. A trigger takes over the event it names and no other, so a view can be half rewritten and half triggered with nothing in its definition saying which half is which.
  - text: Both go through the trigger, since a trigger on a view replaces every write to it
    why: The update in the reading stored the value as given, with none of the text the function adds.
  - text: Both go through the rewrite, since the view was already updatable
    why: The row inserted after the trigger was created carries the suffix the function added, so the trigger ran.
  - text: The create statement is refused, because the view does not need a trigger
    why: It was accepted, and afterwards the view reports YES in both the rewriting group and the insert trigger column.
```

```quiz
id: io-q9
question: A join view needs to reject rows that do not satisfy a predicate. Why can WITH CHECK OPTION not do it, and what does each engine offer?
options:
  - text: The clause is supported only on automatically updatable views, so the rule moves into the trigger body, where MySQL would use a check option and SQLite would use the trigger
    correct: true
    explain: Creating the join view with the clause is refused at creation with a hint repeating the auto updatability sentence, so a view that needed a trigger cannot have one. The replacement is an IF statement in the body raising with the check violation error code, which keeps a client's error handling unchanged. MySQL calls join views updatable and enforces a check option on them, and SQLite has no writable views and therefore nothing but the trigger.
  - text: The clause works but is not checked when a trigger is present, so it has to be repeated in the body
    why: It is refused at creation. There is no view to check anything against.
  - text: The clause is refused because the view has a trigger, so dropping the trigger first would allow it
    why: The refusal came before any trigger existed on that view, and the hint names auto updatability rather than triggers.
  - text: It can do it, since a check option applies to whatever the write finally touches
    why: The create statement in the reading failed with an exit status of one.
```

```task
id: p-io-views
title: "What a view can already do, the six reasons it cannot, and the first trigger"
folder: /home/learner/lab/io-views
timeout: 300
setup: |
  mkdir -p /home/learner/lab/io-views
  rm -f /home/learner/lab/io-views/already.txt /home/learner/lab/io-views/reasons.txt /home/learner/lab/io-views/first.txt /home/learner/lab/io-views/returned.txt
goal: |
  Build two small tables and seven views over them, each unwritable in a
  different way, and find out which writes the server will do by itself.
  Write four files.

  1. `already.txt` -- a label line, the tally of the views in the two
     system schemas by whether the server can write to them with the count
     of each, the schema and name of the ones that qualify, the ten column
     names of the standard view that describes a view, then a label line and
     the row that view gives for a plain single table view with its five
     writing columns, then a label line and the command tag of an insert
     through it with the rows it left and the tag of a delete, and last a
     label line and the bit field the server's own function returns for the
     base table and both views.
  2. `reasons.txt` -- a label line, the standard view's two automatic
     columns for all seven views, then a label line and six refusals with
     their exit statuses, one for each view that cannot be written to, and
     then a label line and the refusals the other two events give for the
     join view with their statuses.
  3. `first.txt` -- a label line, the catalogue row of an INSTEAD OF
     INSERT trigger giving its type column and the row bit and the before
     bit and the insert bit and the bit worth sixty four, then a label line
     and the definition read back, then a label line and the standard view's
     five writing columns for that view and the bit field with triggers
     ignored and counted, and last a label line and the command tag of the
     insert that now works with the rows in both base tables.
  4. `returned.txt` -- a label line, the row a RETURNING clause gives back
     when the function returns the row it was handed with the command tag,
     then a label line and the row it gives back when the function changes
     both fields first with the tag, and then a label line and what was
     actually stored in the two tables.
hints:
  - 'The standard view that describes views has one column for whether the server can rewrite a write and three more for whether a trigger exists, so read all five rather than only the first.'
  - 'The function that returns a small bit field takes a second argument deciding whether triggers count, so call it both ways on the same view.'
  - 'Build one view per reason a view cannot be written to and insert into each on its own line, recording the exit status after each, or the first refusal stops the rest.'
  - 'Give one of the functions a body that changes both fields of the new row before returning it, and read the tables afterwards to see that nothing checked it.'
solution: |
  cd /home/learner/lab/io-views
  rm -f already.txt reasons.txt first.txt returned.txt
  psql -tAc "select 'drop function if exists ' || p.oid::regprocedure || ' cascade;' from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname like 'ia\_%'" > drop.sql
  psql -q -f drop.sql 2>/dev/null
  psql -q -c "drop view if exists ia_joined, ia_counted, ia_distinct, ia_unioned, ia_ranked, ia_series, ia_flat cascade" 2>/dev/null
  psql -q -c "drop table if exists ia_part, ia_bin cascade" 2>/dev/null
  psql -q -c "create table ia_bin (id int primary key, label text)"
  psql -q -c "create table ia_part (id int primary key, name text, bin_id int references ia_bin(id))"
  psql -q -c "insert into ia_bin values (1, 'red'), (2, 'blue')"
  psql -q -c "insert into ia_part values (1, 'shim', 1), (2, 'clip', 2)"
  psql -q -c "create view ia_joined as select p.id, p.name, b.label from ia_part p join ia_bin b on b.id = p.bin_id"
  psql -q -c "create view ia_counted as select bin_id, count(*) as n from ia_part group by bin_id"
  psql -q -c "create view ia_distinct as select distinct bin_id from ia_part"
  psql -q -c "create view ia_unioned as select id from ia_part union all select id from ia_bin"
  psql -q -c "create view ia_ranked as select id, name, row_number() over (order by id) as rn from ia_part"
  psql -q -c "create view ia_series as select g as id from generate_series(1, 3) g"
  psql -q -c "create view ia_flat as select id, name, bin_id from ia_part"
  cat > a1.sql <<'A1EOF'
  create function ia_ins() returns trigger language plpgsql as $$
  begin
    insert into ia_bin values (new.id + 100, new.label) on conflict do nothing;
    insert into ia_part values (new.id, new.name, new.id + 100);
    return new;
  end;
  $$;
  create function ia_lie() returns trigger language plpgsql as $$
  begin
    insert into ia_bin values (new.id + 100, new.label) on conflict do nothing;
    insert into ia_part values (new.id, upper(new.name), new.id + 100);
    new.name := 'something else entirely';
    new.label := 'and a label nobody stored';
    return new;
  end;
  $$;
  A1EOF
  psql -q -f a1.sql
  echo "the tally in the two system schemas:" > already.txt
  psql -tA -F '|' -c "select is_updatable, is_insertable_into, count(*) from information_schema.views where table_schema in ('pg_catalog', 'information_schema') group by 1, 2 order by 3 desc" >> already.txt
  echo "the ones that qualify:" >> already.txt
  psql -tA -F '|' -c "select table_schema, table_name from information_schema.views where table_schema in ('pg_catalog', 'information_schema') and is_updatable = 'YES' order by 1, 2" >> already.txt
  echo "the ten columns of the standard view:" >> already.txt
  psql -tA -c "select column_name from information_schema.columns where table_schema = 'information_schema' and table_name = 'views' order by ordinal_position" >> already.txt
  echo "a plain view:" >> already.txt
  psql -tA -F '|' -c "select table_name, is_updatable, is_insertable_into, is_trigger_updatable, is_trigger_insertable_into, is_trigger_deletable from information_schema.views where table_name = 'ia_flat'" >> already.txt
  echo "writing through it with no trigger anywhere:" >> already.txt
  psql -tA -c "insert into ia_flat values (3, 'peg', 1)" >> already.txt
  psql -tA -F '|' -c "select id, name, bin_id from ia_part order by id" >> already.txt
  psql -tA -c "delete from ia_flat where id = 3" >> already.txt
  echo "the bit field for a table and both views:" >> already.txt
  psql -tA -F '|' -c "select pg_relation_is_updatable('ia_part'::regclass, true) as base_table, pg_relation_is_updatable('ia_flat'::regclass, true) as plain_view, pg_relation_is_updatable('ia_joined'::regclass, true) as join_view" >> already.txt
  echo "the seven views:" > reasons.txt
  psql -tA -F '|' -c "select table_name, is_updatable, is_insertable_into from information_schema.views where table_name like 'ia#_%' escape '#' order by 1" >> reasons.txt
  echo "six refusals:" >> reasons.txt
  psql -c "insert into ia_joined values (9, 'cog', 'green')" >> reasons.txt 2>&1
  echo "exit $?" >> reasons.txt
  psql -c "insert into ia_counted values (1, 9)" >> reasons.txt 2>&1
  echo "exit $?" >> reasons.txt
  psql -c "insert into ia_distinct values (9)" >> reasons.txt 2>&1
  echo "exit $?" >> reasons.txt
  psql -c "insert into ia_unioned values (9)" >> reasons.txt 2>&1
  echo "exit $?" >> reasons.txt
  psql -c "insert into ia_ranked values (9, 'cog', 1)" >> reasons.txt 2>&1
  echo "exit $?" >> reasons.txt
  psql -c "insert into ia_series values (9)" >> reasons.txt 2>&1
  echo "exit $?" >> reasons.txt
  echo "the other two events:" >> reasons.txt
  psql -c "update ia_joined set label = 'green' where id = 1" >> reasons.txt 2>&1
  echo "exit $?" >> reasons.txt
  psql -c "delete from ia_joined where id = 1" >> reasons.txt 2>&1
  echo "exit $?" >> reasons.txt
  echo "the catalogue row of the trigger:" > first.txt
  psql -q -c "create trigger ia_t1 instead of insert on ia_joined for each row execute function ia_ins()"
  psql -tA -F '|' -c "select tgname, tgtype, tgtype & 1 as row_bit, tgtype & 2 as before_bit, tgtype & 4 as insert_bit, tgtype & 64 as instead_bit from pg_trigger where tgname = 'ia_t1'" >> first.txt
  echo "the definition read back:" >> first.txt
  psql -tA -c "select pg_get_triggerdef(oid) from pg_trigger where tgname = 'ia_t1'" >> first.txt
  echo "the standard view and the bit field:" >> first.txt
  psql -tA -F '|' -c "select table_name, is_updatable, is_insertable_into, is_trigger_updatable, is_trigger_insertable_into, is_trigger_deletable from information_schema.views where table_name = 'ia_joined'" >> first.txt
  psql -tA -F '|' -c "select pg_relation_is_updatable('ia_joined'::regclass, false) as without_triggers, pg_relation_is_updatable('ia_joined'::regclass, true) as with_triggers" >> first.txt
  echo "the insert now works:" >> first.txt
  psql -tA -c "insert into ia_joined values (3, 'peg', 'green')" >> first.txt
  psql -tA -F '|' -c "select id, name, bin_id from ia_part order by id" >> first.txt
  psql -tA -F '|' -c "select id, label from ia_bin order by id" >> first.txt
  echo "returning with a function that tells the truth:" > returned.txt
  psql -tA -F '|' -c "insert into ia_joined values (4, 'nut', 'gold') returning id, name, label" >> returned.txt
  echo "and with one that does not:" >> returned.txt
  psql -q -c "drop trigger ia_t1 on ia_joined"
  psql -q -c "create trigger ia_t2 instead of insert on ia_joined for each row execute function ia_lie()"
  psql -tA -F '|' -c "insert into ia_joined values (5, 'bolt', 'grey') returning id, name, label" >> returned.txt
  echo "what was actually stored:" >> returned.txt
  psql -tA -F '|' -c "select id, name, bin_id from ia_part where id = 5" >> returned.txt
  psql -tA -F '|' -c "select id, name, label from ia_joined where id = 5" >> returned.txt
checks:
  - name: "What a view can already do"
    run: cd /home/learner/lab/io-views && test -s already.txt && cat already.txt
    expect: |
      the tally in the two system schemas:
      NO|NO|143
      YES|YES|2
      the ones that qualify:
      pg_catalog|pg_group
      pg_catalog|pg_stat_database_conflicts
      the ten columns of the standard view:
      table_catalog
      table_schema
      table_name
      view_definition
      check_option
      is_updatable
      is_insertable_into
      is_trigger_updatable
      is_trigger_deletable
      is_trigger_insertable_into
      a plain view:
      ia_flat|YES|YES|NO|NO|NO
      writing through it with no trigger anywhere:
      INSERT 0 1
      1|shim|1
      2|clip|2
      3|peg|1
      DELETE 1
      the bit field for a table and both views:
      28|28|0
  - name: "The six reasons, and the other two events"
    run: cd /home/learner/lab/io-views && test -s reasons.txt && cat reasons.txt
    expect: |
      the seven views:
      ia_counted|NO|NO
      ia_distinct|NO|NO
      ia_flat|YES|YES
      ia_joined|NO|NO
      ia_ranked|NO|NO
      ia_series|NO|NO
      ia_unioned|NO|NO
      six refusals:
      ERROR:  cannot insert into view "ia_joined"
      DETAIL:  Views that do not select from a single table or view are not automatically updatable.
      HINT:  To enable inserting into the view, provide an INSTEAD OF INSERT trigger or an unconditional ON INSERT DO INSTEAD rule.
      exit 1
      ERROR:  cannot insert into view "ia_counted"
      DETAIL:  Views containing GROUP BY are not automatically updatable.
      HINT:  To enable inserting into the view, provide an INSTEAD OF INSERT trigger or an unconditional ON INSERT DO INSTEAD rule.
      exit 1
      ERROR:  cannot insert into view "ia_distinct"
      DETAIL:  Views containing DISTINCT are not automatically updatable.
      HINT:  To enable inserting into the view, provide an INSTEAD OF INSERT trigger or an unconditional ON INSERT DO INSTEAD rule.
      exit 1
      ERROR:  cannot insert into view "ia_unioned"
      DETAIL:  Views containing UNION, INTERSECT, or EXCEPT are not automatically updatable.
      HINT:  To enable inserting into the view, provide an INSTEAD OF INSERT trigger or an unconditional ON INSERT DO INSTEAD rule.
      exit 1
      ERROR:  cannot insert into view "ia_ranked"
      DETAIL:  Views that return window functions are not automatically updatable.
      HINT:  To enable inserting into the view, provide an INSTEAD OF INSERT trigger or an unconditional ON INSERT DO INSTEAD rule.
      exit 1
      ERROR:  cannot insert into view "ia_series"
      DETAIL:  Views that do not select from a single table or view are not automatically updatable.
      HINT:  To enable inserting into the view, provide an INSTEAD OF INSERT trigger or an unconditional ON INSERT DO INSTEAD rule.
      exit 1
      the other two events:
      ERROR:  cannot update view "ia_joined"
      DETAIL:  Views that do not select from a single table or view are not automatically updatable.
      HINT:  To enable updating the view, provide an INSTEAD OF UPDATE trigger or an unconditional ON UPDATE DO INSTEAD rule.
      exit 1
      ERROR:  cannot delete from view "ia_joined"
      DETAIL:  Views that do not select from a single table or view are not automatically updatable.
      HINT:  To enable deleting from the view, provide an INSTEAD OF DELETE trigger or an unconditional ON DELETE DO INSTEAD rule.
      exit 1
  - name: "The first trigger and the bit that makes it one"
    run: cd /home/learner/lab/io-views && test -s first.txt && cat first.txt
    expect: |
      the catalogue row of the trigger:
      ia_t1|69|1|0|4|64
      the definition read back:
      CREATE TRIGGER ia_t1 INSTEAD OF INSERT ON public.ia_joined FOR EACH ROW EXECUTE FUNCTION ia_ins()
      the standard view and the bit field:
      ia_joined|NO|NO|NO|YES|NO
      0|8
      the insert now works:
      INSERT 0 1
      1|shim|1
      2|clip|2
      3|peg|103
      1|red
      2|blue
      103|green
  - name: "What RETURNING gives you"
    run: cd /home/learner/lab/io-views && test -s returned.txt && cat returned.txt
    expect: |
      returning with a function that tells the truth:
      4|nut|gold
      INSERT 0 1
      and with one that does not:
      5|something else entirely|and a label nobody stored
      INSERT 0 1
      what was actually stored:
      5|BOLT|105
      5|BOLT|grey
```

```task
id: p-io-paths
title: "Three events in one function, the silent nothing, the refusals, and a chain"
folder: /home/learner/lab/io-paths
timeout: 300
setup: |
  mkdir -p /home/learner/lab/io-paths
  rm -f /home/learner/lab/io-paths/paths.txt /home/learner/lab/io-paths/nothing.txt /home/learner/lab/io-paths/refused.txt /home/learner/lab/io-paths/chain.txt
goal: |
  Give one join view a single trigger covering all three events, then
  find out what a body that returns nothing does and where such a trigger
  cannot go. Write four files.

  1. `paths.txt` -- a label line, the catalogue row of one trigger covering
     three events giving its type column and the row bit and all three event
     bits and the bit worth sixty four, then a label line and the definition
     read back, then a label line and the standard view's four writing
     columns with the bit field, and last a label line and the command tags
     of an insert and an update with the rows in both base tables, the row a
     delete with a RETURNING clause gives back, and the number of rows left.
  2. `nothing.txt` -- a label line, the command tags of the same three
     statements against a body that returns null, including what a RETURNING
     clause gives back, then a label line and the number of rows in the
     table with their keys and names, so that nothing changed.
  3. `refused.txt` -- a label line and eight refusals with their exit
     statuses, which are the statement level, a table, the truncate event, a
     condition, a column list, a transition table, the before timing at row
     level, and a materialized view.
  4. `chain.txt` -- a label line, the standard view's three writing columns
     for a view over the trigger updatable view with the bit field and the
     command tag of an insert through it and the row it left in the base
     table, then a label line and the notices an insert of two rows raises
     with a statement trigger at either timing beside the INSTEAD OF one,
     then a label line and the catalogue rows of all three triggers told
     apart by two bits, and the number of rows at the end.
hints:
  - 'One function can carry all three events if it tests the operation, and one trigger can name all three, which gives a single catalogue row to read.'
  - 'A body that returns null produces a command tag with a count of zero and no error at all, so read the tag and the row count rather than the exit status.'
  - 'Write each refused create statement on its own line and record the exit status after it, since several of the eight are refused for reasons that have nothing to do with the timing.'
  - 'A statement trigger at either timing may be attached to a view, so the three triggers on one view can be told apart by the bit worth sixty four and the row bit.'
solution: |
  cd /home/learner/lab/io-paths
  rm -f paths.txt nothing.txt refused.txt chain.txt
  psql -tAc "select 'drop function if exists ' || p.oid::regprocedure || ' cascade;' from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname like 'ib\_%'" > drop.sql
  psql -q -f drop.sql 2>/dev/null
  psql -q -c "drop view if exists ib_outer, ib_joined cascade" 2>/dev/null
  psql -q -c "drop materialized view if exists ib_mat cascade" 2>/dev/null
  psql -q -c "drop table if exists ib_part, ib_bin cascade" 2>/dev/null
  psql -q -c "create table ib_bin (id int primary key, label text)"
  psql -q -c "create table ib_part (id int primary key, name text, bin_id int references ib_bin(id))"
  psql -q -c "insert into ib_bin values (1, 'red'), (2, 'blue')"
  psql -q -c "insert into ib_part values (1, 'shim', 1), (2, 'clip', 2)"
  psql -q -c "create view ib_joined as select p.id, p.name, b.label from ib_part p join ib_bin b on b.id = p.bin_id"
  psql -q -c "create materialized view ib_mat as select id, name from ib_part"
  cat > b1.sql <<'B1EOF'
  create function ib_all() returns trigger language plpgsql as $$
  begin
    if tg_op = 'INSERT' then
      insert into ib_bin values (new.id + 100, new.label) on conflict do nothing;
      insert into ib_part values (new.id, new.name, new.id + 100);
      return new;
    elsif tg_op = 'UPDATE' then
      update ib_part set name = new.name where id = old.id;
      update ib_bin set label = new.label where id = (select bin_id from ib_part where id = old.id);
      return new;
    else
      delete from ib_part where id = old.id;
      return old;
    end if;
  end;
  $$;
  B1EOF
  cat > b2.sql <<'B2EOF'
  create function ib_null() returns trigger language plpgsql as $$
  begin
    return null;
  end;
  $$;
  B2EOF
  cat > b3.sql <<'B3EOF'
  create function ib_trace() returns trigger language plpgsql as $$
  begin
    raise notice '% at % level, depth %, old id %, new id %', tg_op, tg_level,
      pg_trigger_depth(), coalesce(old.id::text, 'none'), coalesce(new.id::text, 'none');
    insert into ib_bin values (new.id + 100, new.label) on conflict do nothing;
    insert into ib_part values (new.id, new.name, new.id + 100);
    return new;
  end;
  $$;
  create function ib_say() returns trigger language plpgsql as $$
  begin
    raise notice '% % %', tg_name, tg_when, tg_level;
    return null;
  end;
  $$;
  B3EOF
  psql -q -f b1.sql
  psql -q -f b2.sql
  psql -q -f b3.sql
  psql -q -c "create trigger ib_t1 instead of insert or update or delete on ib_joined for each row execute function ib_all()"
  echo "the catalogue row of one trigger for three events:" > paths.txt
  psql -tA -F '|' -c "select tgname, tgtype, tgtype & 1 as row_bit, tgtype & 4 as insert_bit, tgtype & 8 as delete_bit, tgtype & 16 as update_bit, tgtype & 64 as instead_bit from pg_trigger where tgname = 'ib_t1'" >> paths.txt
  echo "the definition read back:" >> paths.txt
  psql -tA -c "select pg_get_triggerdef(oid) from pg_trigger where tgname = 'ib_t1'" >> paths.txt
  echo "the standard view and the bit field:" >> paths.txt
  psql -tA -F '|' -c "select table_name, is_updatable, is_trigger_insertable_into, is_trigger_updatable, is_trigger_deletable from information_schema.views where table_name = 'ib_joined'" >> paths.txt
  psql -tA -c "select pg_relation_is_updatable('ib_joined'::regclass, true)" >> paths.txt
  echo "the three write paths:" >> paths.txt
  psql -tA -c "insert into ib_joined values (7, 'cog', 'green')" >> paths.txt
  psql -tA -c "update ib_joined set name = 'COG', label = 'olive' where id = 7" >> paths.txt
  psql -tA -F '|' -c "select id, name, label from ib_joined order by id" >> paths.txt
  psql -tA -F '|' -c "select id, label from ib_bin order by id" >> paths.txt
  psql -tA -F '|' -c "delete from ib_joined where id = 7 returning id, name, label" >> paths.txt
  psql -tA -c "select count(*) from ib_part" >> paths.txt
  echo "the same three statements with a body that returns null:" > nothing.txt
  psql -q -c "drop trigger ib_t1 on ib_joined"
  psql -q -c "create trigger ib_t2 instead of insert or update or delete on ib_joined for each row execute function ib_null()"
  psql -tA -c "insert into ib_joined values (6, 'skip', 'red')" >> nothing.txt
  psql -tA -F '|' -c "insert into ib_joined values (6, 'skip', 'red') returning id, name, label" >> nothing.txt
  psql -tA -c "update ib_joined set name = 'gone' where id = 1" >> nothing.txt
  psql -tA -c "delete from ib_joined where id = 1" >> nothing.txt
  echo "the rows afterwards:" >> nothing.txt
  psql -tA -c "select count(*) from ib_part" >> nothing.txt
  psql -tA -F '|' -c "select id, name from ib_part order by id" >> nothing.txt
  echo "eight refusals:" > refused.txt
  psql -c "create trigger ib_x1 instead of insert on ib_joined for each statement execute function ib_all()" >> refused.txt 2>&1
  echo "exit $?" >> refused.txt
  psql -c "create trigger ib_x2 instead of insert on ib_part for each row execute function ib_all()" >> refused.txt 2>&1
  echo "exit $?" >> refused.txt
  psql -c "create trigger ib_x3 instead of truncate on ib_joined for each row execute function ib_all()" >> refused.txt 2>&1
  echo "exit $?" >> refused.txt
  psql -c "create trigger ib_x4 instead of insert on ib_joined for each row when (new.id > 1) execute function ib_all()" >> refused.txt 2>&1
  echo "exit $?" >> refused.txt
  psql -c "create trigger ib_x5 instead of update of name on ib_joined for each row execute function ib_all()" >> refused.txt 2>&1
  echo "exit $?" >> refused.txt
  psql -c "create trigger ib_x6 instead of insert on ib_joined referencing new table as added for each row execute function ib_all()" >> refused.txt 2>&1
  echo "exit $?" >> refused.txt
  psql -c "create trigger ib_x7 before insert on ib_joined for each row execute function ib_all()" >> refused.txt 2>&1
  echo "exit $?" >> refused.txt
  psql -c "create trigger ib_x8 instead of insert on ib_mat for each row execute function ib_all()" >> refused.txt 2>&1
  echo "exit $?" >> refused.txt
  echo "a view over the view:" > chain.txt
  psql -q -c "drop trigger ib_t2 on ib_joined"
  psql -q -c "create trigger ib_t3 instead of insert or update or delete on ib_joined for each row execute function ib_all()"
  psql -q -c "create view ib_outer as select id, name, label from ib_joined"
  psql -tA -F '|' -c "select table_name, is_updatable, is_insertable_into, is_trigger_insertable_into from information_schema.views where table_name = 'ib_outer'" >> chain.txt
  psql -tA -c "select pg_relation_is_updatable('ib_outer'::regclass, true)" >> chain.txt
  psql -tA -c "insert into ib_outer values (8, 'through two views', 'pink')" >> chain.txt
  psql -tA -F '|' -c "select id, name from ib_part where id = 8" >> chain.txt
  echo "statement triggers beside the instead of one:" >> chain.txt
  psql -q -c "drop trigger ib_t3 on ib_joined"
  psql -q -c "create trigger ib_s1 before insert on ib_joined for each statement execute function ib_say()"
  psql -q -c "create trigger ib_s3 after insert on ib_joined for each statement execute function ib_say()"
  psql -q -c "create trigger ib_s2 instead of insert on ib_joined for each row execute function ib_trace()"
  psql -q -c "insert into ib_joined values (30, 'one', 'pink'), (31, 'two', 'teal')" >> chain.txt 2>&1
  echo "the three triggers told apart by two bits:" >> chain.txt
  psql -tA -F '|' -c "select tgname, tgtype & 64 as instead_bit, tgtype & 1 as row_bit from pg_trigger where tgrelid = 'ib_joined'::regclass and not tgisinternal order by tgname" >> chain.txt
  psql -tA -c "select count(*) from ib_part" >> chain.txt
checks:
  - name: "The three write paths"
    run: cd /home/learner/lab/io-paths && test -s paths.txt && cat paths.txt
    expect: |
      the catalogue row of one trigger for three events:
      ib_t1|93|1|4|8|16|64
      the definition read back:
      CREATE TRIGGER ib_t1 INSTEAD OF INSERT OR DELETE OR UPDATE ON public.ib_joined FOR EACH ROW EXECUTE FUNCTION ib_all()
      the standard view and the bit field:
      ib_joined|NO|YES|YES|YES
      28
      the three write paths:
      INSERT 0 1
      UPDATE 1
      1|shim|red
      2|clip|blue
      7|COG|olive
      1|red
      2|blue
      107|olive
      7|COG|olive
      DELETE 1
      2
  - name: "What returning null does"
    run: cd /home/learner/lab/io-paths && test -s nothing.txt && cat nothing.txt
    expect: |
      the same three statements with a body that returns null:
      INSERT 0 0
      INSERT 0 0
      UPDATE 0
      DELETE 0
      the rows afterwards:
      2
      1|shim
      2|clip
  - name: "The eight refusals"
    run: cd /home/learner/lab/io-paths && test -s refused.txt && cat refused.txt
    expect: |
      eight refusals:
      ERROR:  INSTEAD OF triggers must be FOR EACH ROW
      exit 1
      ERROR:  "ib_part" is a table
      DETAIL:  Tables cannot have INSTEAD OF triggers.
      exit 1
      ERROR:  "ib_joined" is a view
      DETAIL:  Views cannot have TRUNCATE triggers.
      exit 1
      ERROR:  INSTEAD OF triggers cannot have WHEN conditions
      exit 1
      ERROR:  INSTEAD OF triggers cannot have column lists
      exit 1
      ERROR:  "ib_joined" is a view
      DETAIL:  Triggers on views cannot have transition tables.
      exit 1
      ERROR:  "ib_joined" is a view
      DETAIL:  Views cannot have row-level BEFORE or AFTER triggers.
      exit 1
      ERROR:  relation "ib_mat" cannot have triggers
      DETAIL:  This operation is not supported for materialized views.
      exit 1
  - name: "A view over the view, and statement triggers beside it"
    run: cd /home/learner/lab/io-paths && test -s chain.txt && cat chain.txt
    expect: |
      a view over the view:
      ib_outer|NO|NO|NO
      28
      INSERT 0 1
      8|through two views
      statement triggers beside the instead of one:
      NOTICE:  ib_s1 BEFORE STATEMENT
      NOTICE:  INSERT at ROW level, depth 1, old id none, new id 30
      NOTICE:  INSERT at ROW level, depth 1, old id none, new id 31
      NOTICE:  ib_s3 AFTER STATEMENT
      the three triggers told apart by two bits:
      ib_s1|0|0
      ib_s2|64|1
      ib_s3|0|0
      5
```

```task
id: p-io-engines
title: "Taking over one event, the guard that replaces a check option, and the other two engines"
folder: /home/learner/lab/io-engines
timeout: 300
setup: |
  mkdir -p /home/learner/lab/io-engines
  rm -f /home/learner/lab/io-engines/taken.txt /home/learner/lab/io-engines/guard.txt /home/learner/lab/io-engines/mysql.txt /home/learner/lab/io-engines/sqlite.txt
goal: |
  Attach a trigger to a view the server could already write to, then
  replace a check option with a guard in the body, and do the same job in the
  other two engines. Write four files.

  1. `taken.txt` -- a label line, the standard view's four writing columns
     for an automatically updatable view that now has an INSTEAD OF INSERT
     trigger, the command tag of an insert and the row it left proving which
     path it took, then a label line and the command tag of an update with
     the row afterwards, then a label line and the catalogue row of a column
     default declared on the view, the tag of an insert that leaves the
     column out with the row it left, and the number of default rows after
     the default is dropped.
  2. `guard.txt` -- a label line, the check option the standard view
     records for a view declared with one, the command tag of a row that
     conforms and the refusal a row that does not meets with its status,
     then a label line and the refusal the same clause meets on the join
     view with its status, then a label line and the command tag and status
     of a row a guard in the trigger body allows, the refusal the guard
     raises for another with its status, and the rows in the table at the
     end.
  3. `mysql.txt` -- a label line, what MySQL calls updatable for three
     views of its own with their check option column, then a label line and
     the refusal an insert into a join view without a field list meets with
     its status and the status of the same insert with one, the rows left,
     the refusal a delete meets and the refusal an insert into a grouped
     view meets with their statuses, then a label line and the refusals the
     INSTEAD OF timing and the before timing on a view meet with their
     statuses and the number of INSTEAD OF triggers in the server, then a
     label line and the status of a row that satisfies a check option and
     the refusal the one that does not meets with its status.
  4. `sqlite.txt` -- a label line and three refusals with their statuses,
     which are an insert and an update and a delete against a view with no
     trigger, then a label line and the statuses of creating three INSTEAD
     OF triggers and of the same three writes afterwards with the rows left,
     then a label line and the row a RETURNING clause gives back with what
     the function that reports the number of changed rows says after such a
     statement, and last a label line and the two refusals with their
     statuses and the three triggers listed from the schema table.
hints:
  - 'A trigger takes over only the event it names, so attach one for the insert and then run an update through the same view to see which path each one took.'
  - 'A column default on a view is declared with an alter statement and recorded against the view rather than the table, and it is substituted before the body sees the new row.'
  - 'The check option is only accepted on a view the server can already write to, so the replacement for one on a join view is a raise in the body with the check violation error code.'
  - 'MySQL has writable views and no INSTEAD OF timing while SQLite has the timing and no writable views, so the same four readings come out opposite ways in the two engines.'
solution: |
  cd /home/learner/lab/io-engines
  rm -f taken.txt guard.txt mysql.txt sqlite.txt ic.db
  psql -tAc "select 'drop function if exists ' || p.oid::regprocedure || ' cascade;' from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname like 'ic\_%'" > drop.sql
  psql -q -f drop.sql 2>/dev/null
  psql -q -c "drop view if exists ic_flat, ic_checked, ic_joined cascade" 2>/dev/null
  psql -q -c "drop table if exists ic_part, ic_bin cascade" 2>/dev/null
  psql -q -c "create table ic_bin (id int primary key, label text)"
  psql -q -c "create table ic_part (id int primary key, name text, bin_id int references ic_bin(id))"
  psql -q -c "insert into ic_bin values (1, 'red'), (2, 'blue')"
  psql -q -c "insert into ic_part values (1, 'shim', 1), (2, 'clip', 2)"
  psql -q -c "create view ic_flat as select id, name, bin_id from ic_part"
  psql -q -c "create view ic_joined as select p.id, p.name, b.label from ic_part p join ic_bin b on b.id = p.bin_id"
  psql -q -c "create view ic_checked as select id, name, bin_id from ic_part where bin_id = 1 with local check option"
  cat > c1.sql <<'C1EOF'
  create function ic_take() returns trigger language plpgsql as $$
  begin
    insert into ic_part values (new.id, new.name || ' (through the trigger)', new.bin_id);
    return new;
  end;
  $$;
  create function ic_guard() returns trigger language plpgsql as $$
  begin
    if new.label <> 'red' then
      raise exception 'this view only writes rows for the red bin, not the % one', new.label
        using errcode = 'check_violation';
    end if;
    insert into ic_part values (new.id, new.name, 1);
    return new;
  end;
  $$;
  C1EOF
  psql -q -f c1.sql
  echo "one event taken over on an already writable view:" > taken.txt
  psql -q -c "create trigger ic_t1 instead of insert on ic_flat for each row execute function ic_take()"
  psql -tA -F '|' -c "select table_name, is_insertable_into, is_updatable, is_trigger_insertable_into, is_trigger_updatable from information_schema.views where table_name = 'ic_flat'" >> taken.txt
  psql -tA -c "insert into ic_flat values (5, 'cog', 1)" >> taken.txt
  psql -tA -F '|' -c "select id, name from ic_part where id = 5" >> taken.txt
  echo "the update still goes through the rewrite:" >> taken.txt
  psql -tA -c "update ic_flat set name = 'COG' where id = 5" >> taken.txt
  psql -tA -F '|' -c "select id, name from ic_part where id = 5" >> taken.txt
  echo "a column default on the view:" >> taken.txt
  psql -q -c "alter view ic_flat alter column bin_id set default 2"
  psql -tA -F '|' -c "select c.relname, a.attname, pg_get_expr(d.adbin, d.adrelid) as the_default from pg_attrdef d join pg_class c on c.oid = d.adrelid join pg_attribute a on a.attrelid = d.adrelid and a.attnum = d.adnum where c.relname = 'ic_flat'" >> taken.txt
  psql -tA -c "insert into ic_flat (id, name) values (6, 'peg')" >> taken.txt
  psql -tA -F '|' -c "select id, name, bin_id from ic_part where id = 6" >> taken.txt
  psql -q -c "alter view ic_flat alter column bin_id drop default"
  psql -tA -c "select count(*) from pg_attrdef d join pg_class c on c.oid = d.adrelid where c.relname = 'ic_flat'" >> taken.txt
  echo "the check option on an automatically updatable view:" > guard.txt
  psql -tA -F '|' -c "select table_name, check_option from information_schema.views where table_name = 'ic_checked'" >> guard.txt
  psql -tA -c "insert into ic_checked values (8, 'belongs here', 1)" >> guard.txt
  psql -c "insert into ic_checked values (9, 'belongs elsewhere', 2)" >> guard.txt 2>&1
  echo "exit $?" >> guard.txt
  echo "the same clause on the join view:" >> guard.txt
  psql -c "create view ic_bad as select p.id, p.name from ic_part p join ic_bin b on b.id = p.bin_id with check option" >> guard.txt 2>&1
  echo "exit $?" >> guard.txt
  echo "a guard in the body instead:" >> guard.txt
  psql -q -c "create trigger ic_t2 instead of insert on ic_joined for each row execute function ic_guard()"
  psql -tA -c "insert into ic_joined values (10, 'allowed', 'red')" >> guard.txt 2>&1
  echo "exit $?" >> guard.txt
  psql -c "insert into ic_joined values (11, 'refused', 'blue')" >> guard.txt 2>&1
  echo "exit $?" >> guard.txt
  psql -tA -F '|' -c "select id, name from ic_part where id >= 8 order by id" >> guard.txt
  mysql learner -e "drop view if exists ic_checked, ic_counted, ic_joined" 2>/dev/null
  mysql learner -e "drop table if exists ic_part, ic_bin" 2>/dev/null
  mysql learner -e "create table ic_bin (id int primary key, label varchar(20)); create table ic_part (id int primary key, name varchar(40), bin_id int, foreign key (bin_id) references ic_bin(id))"
  mysql learner -e "insert into ic_bin values (1, 'red'), (2, 'blue'); insert into ic_part values (1, 'shim', 1), (2, 'clip', 2)"
  mysql learner -e "create view ic_joined as select p.id, p.name, b.label from ic_part p join ic_bin b on b.id = p.bin_id"
  mysql learner -e "create view ic_counted as select bin_id, count(*) as n from ic_part group by bin_id"
  mysql learner -e "create view ic_checked as select id, name, bin_id from ic_part where bin_id = 1 with check option"
  echo "what MySQL calls updatable:" > mysql.txt
  mysql learner -NB -e "select table_name, is_updatable, check_option from information_schema.views where table_schema = 'learner' and table_name like 'ic#_%' escape '#' order by 1" >> mysql.txt
  echo "a write to the join view with and without a field list:" >> mysql.txt
  mysql learner -e "insert into ic_joined values (9, 'cog', 'green')" >> mysql.txt 2>&1
  echo "exit $?" >> mysql.txt
  mysql learner -e "insert into ic_joined (id, name) values (9, 'cog')" >> mysql.txt 2>&1
  echo "exit $?" >> mysql.txt
  mysql learner -NB -e "select id, name, coalesce(bin_id, 0) as bin_id from ic_part order by id" >> mysql.txt
  mysql learner -e "delete from ic_joined where id = 2" >> mysql.txt 2>&1
  echo "exit $?" >> mysql.txt
  mysql learner -e "insert into ic_counted values (1, 9)" >> mysql.txt 2>&1
  echo "exit $?" >> mysql.txt
  echo "the timing and the level:" >> mysql.txt
  mysql learner -e "create trigger ic_t1 instead of insert on ic_joined for each row set @x = 1" >> mysql.txt 2>&1
  echo "exit $?" >> mysql.txt
  mysql learner -e "create trigger ic_t2 before insert on ic_joined for each row set @x = 1" >> mysql.txt 2>&1
  echo "exit $?" >> mysql.txt
  mysql learner -NB -e "select count(*) as instead_of_triggers from information_schema.triggers where action_timing = 'INSTEAD OF'" >> mysql.txt
  echo "the check option enforced:" >> mysql.txt
  mysql learner -e "insert into ic_checked values (10, 'in the red bin', 1)" >> mysql.txt 2>&1
  echo "exit $?" >> mysql.txt
  mysql learner -e "insert into ic_checked values (11, 'in the blue bin', 2)" >> mysql.txt 2>&1
  echo "exit $?" >> mysql.txt
  sqlite3 ic.db "create table sb (id integer primary key, label text); create table sa (id integer primary key, name text, bin_id int references sb(id)); insert into sb values (1, 'red'), (2, 'blue'); insert into sa values (1, 'shim', 1), (2, 'clip', 2); create view sj as select a.id, a.name, b.label from sa a join sb b on b.id = a.bin_id;"
  cat > s1.sql <<'S1EOF'
  create trigger sj_ins instead of insert on sj
  begin
    insert into sb values (new.id + 100, new.label) on conflict do nothing;
    insert into sa values (new.id, new.name, new.id + 100);
  end;
  create trigger sj_upd instead of update on sj
  begin
    update sa set name = new.name where id = old.id;
  end;
  create trigger sj_del instead of delete on sj
  begin
    delete from sa where id = old.id;
  end;
  S1EOF
  echo "every write to a view refused:" > sqlite.txt
  sqlite3 ic.db "insert into sj values (9, 'cog', 'green');" >> sqlite.txt 2>&1
  echo "exit $?" >> sqlite.txt
  sqlite3 ic.db "update sj set name = 'x' where id = 1;" >> sqlite.txt 2>&1
  echo "exit $?" >> sqlite.txt
  sqlite3 ic.db "delete from sj where id = 1;" >> sqlite.txt 2>&1
  echo "exit $?" >> sqlite.txt
  echo "the three triggers:" >> sqlite.txt
  sqlite3 ic.db < s1.sql >> sqlite.txt 2>&1
  echo "exit $?" >> sqlite.txt
  sqlite3 ic.db "insert into sj values (9, 'cog', 'green');" >> sqlite.txt 2>&1
  echo "exit $?" >> sqlite.txt
  sqlite3 ic.db "update sj set name = 'COG' where id = 9;" >> sqlite.txt 2>&1
  echo "exit $?" >> sqlite.txt
  sqlite3 ic.db "delete from sj where id = 1;" >> sqlite.txt 2>&1
  echo "exit $?" >> sqlite.txt
  sqlite3 -table ic.db "select id, name from sa order by id" >> sqlite.txt
  echo "what the statement gets back and what it counted:" >> sqlite.txt
  sqlite3 ic.db "insert into sj values (20, 'returned', 'teal') returning *;" >> sqlite.txt 2>&1
  sqlite3 -table ic.db "insert into sj values (21, 'counted', 'pink'); select changes() as changes_after_the_statement;" >> sqlite.txt
  echo "the two refusals:" >> sqlite.txt
  sqlite3 ic.db "create trigger sa_bad instead of insert on sa begin select 1; end;" >> sqlite.txt 2>&1
  echo "exit $?" >> sqlite.txt
  sqlite3 ic.db "create trigger sj_bad before insert on sj begin select 1; end;" >> sqlite.txt 2>&1
  echo "exit $?" >> sqlite.txt
  sqlite3 -table ic.db "select name, tbl_name from sqlite_schema where type = 'trigger' order by name" >> sqlite.txt
checks:
  - name: "One event taken over, and a default on a view"
    run: cd /home/learner/lab/io-engines && test -s taken.txt && cat taken.txt
    expect: |
      one event taken over on an already writable view:
      ic_flat|YES|YES|YES|NO
      INSERT 0 1
      5|cog (through the trigger)
      the update still goes through the rewrite:
      UPDATE 1
      5|COG
      a column default on the view:
      ic_flat|bin_id|2
      INSERT 0 1
      6|peg (through the trigger)|2
      0
  - name: "The check option, and the guard that replaces it"
    run: cd /home/learner/lab/io-engines && test -s guard.txt && cat guard.txt
    expect: |
      the check option on an automatically updatable view:
      ic_checked|LOCAL
      INSERT 0 1
      ERROR:  new row violates check option for view "ic_checked"
      DETAIL:  Failing row contains (9, belongs elsewhere, 2).
      exit 1
      the same clause on the join view:
      ERROR:  WITH CHECK OPTION is supported only on automatically updatable views
      HINT:  Views that do not select from a single table or view are not automatically updatable.
      exit 1
      a guard in the body instead:
      INSERT 0 1
      exit 0
      ERROR:  this view only writes rows for the red bin, not the blue one
      CONTEXT:  PL/pgSQL function ic_guard() line 4 at RAISE
      exit 1
      8|belongs here
      10|allowed
  - name: "The same job in MySQL"
    run: cd /home/learner/lab/io-engines && test -s mysql.txt && cat mysql.txt
    expect: |
      what MySQL calls updatable:
      ic_checked	YES	CASCADED
      ic_counted	NO	NONE
      ic_joined	YES	NONE
      a write to the join view with and without a field list:
      ERROR 1394 (HY000) at line 1: Can not insert into join view 'learner.ic_joined' without fields list
      exit 1
      exit 0
      1	shim	1
      2	clip	2
      9	cog	0
      ERROR 1395 (HY000) at line 1: Can not delete from join view 'learner.ic_joined'
      exit 1
      ERROR 1471 (HY000) at line 1: The target table ic_counted of the INSERT is not insertable-into
      exit 1
      the timing and the level:
      ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'instead of insert on ic_joined for each row set @x = 1' at line 1
      exit 1
      ERROR 1347 (HY000) at line 1: 'learner.ic_joined' is not BASE TABLE
      exit 1
      0
      the check option enforced:
      exit 0
      ERROR 1369 (HY000) at line 1: CHECK OPTION failed 'learner.ic_checked'
      exit 1
  - name: "The same job in SQLite"
    run: cd /home/learner/lab/io-engines && test -s sqlite.txt && cat sqlite.txt
    expect: |
      every write to a view refused:
      Error: in prepare, cannot modify sj because it is a view
      exit 1
      Error: in prepare, cannot modify sj because it is a view
      exit 1
      Error: in prepare, cannot modify sj because it is a view
      exit 1
      the three triggers:
      exit 0
      exit 0
      exit 0
      exit 0
      +----+------+
      | id | name |
      +----+------+
      | 2  | clip |
      | 9  | COG  |
      +----+------+
      what the statement gets back and what it counted:
      20|returned|teal
      +-----------------------------+
      | changes_after_the_statement |
      +-----------------------------+
      | 0                           |
      +-----------------------------+
      the two refusals:
      Error: in prepare, cannot create INSTEAD OF trigger on table: sa
      exit 1
      Error: in prepare, cannot create BEFORE trigger on view: sj
      exit 1
      +--------+----------+
      |  name  | tbl_name |
      +--------+----------+
      | sj_del | sj       |
      | sj_ins | sj       |
      | sj_upd | sj       |
      +--------+----------+
```
