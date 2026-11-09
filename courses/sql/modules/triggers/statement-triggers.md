---
id: statement-triggers
title: "Statement triggers"
summary: "Fire once per statement instead of once per row, read every row the statement changed from a transition table, and measure what that saves."
minutes: 50
objectives:
  - "Read the level off the catalogue and say why a trigger with no level clause is a statement trigger"
  - "Show that a statement trigger fires for a statement that changed nothing"
  - "Explain why a statement trigger has no OLD and NEW and no usable WHEN condition"
  - "Declare a transition table and read every row one statement changed out of it"
  - "Name the five ways a transition table declaration is refused"
  - "Measure a per-row audit trigger against a per-statement one and say what the difference is"
  - "Put a statement trigger where a row trigger cannot go, and say when a view's statement triggers fire"
---

A row trigger runs once for every row. A statement trigger runs once for the
statement, whatever the statement did, and that one sentence is the whole
feature. Everything interesting follows from it: the trigger has no row to look
at, so it has no `OLD` and no `NEW`; it has no row to refuse, so its return
value does nothing; and it fires for a statement that changed nothing at all,
because the statement still ran.

That would make it a narrow feature, useful only for logging that something
happened, except for one addition. A statement trigger can ask the server to
keep every row the statement touched and hand them over as a table. That is a
transition table, and it turns the statement trigger from the weaker of the two
levels into the one to reach for, because a job that would be a hundred thousand
function calls becomes one call over a hundred thousand rows.

The lab is the course database with a small table and an audit table and a
summary table, a view over a second table, a table to truncate, a partitioned
table, and a table of two hundred thousand rows for the measurement. Every
function body is kept in a file under the home directory so it can be read
before it is created, and the course MySQL and a SQLite file are there for the
two comparisons.

## What the level is, and what the default is

The function first. It reports the five things a trigger knows about the
occasion it was called for, and it returns the row only where returning the row
matters, which is a before row trigger. Everywhere else it returns null, which
as the module's first lesson measured is harmless outside a before row trigger.

```console runnable
$ cat f1.sql
create function st_say() returns trigger language plpgsql as $$
begin
  raise notice '% % % % %', tg_name, tg_when, tg_level, tg_op,
    coalesce(new.id::text, old.id::text, 'no row');
  if tg_level = 'ROW' and tg_when = 'BEFORE' then
    if tg_op = 'DELETE' then
      return old;
    end if;
    return new;
  end if;
  return null;
end;
$$;
```

```console runnable
$ psql -q -f f1.sql
```

Now two triggers over that one function, differing in one clause. The first says
nothing about the level and the second says `FOR EACH ROW`.

```console runnable
$ psql -c "create trigger st_once after insert on st_items execute function st_say()"
CREATE TRIGGER
```

```console runnable
$ psql -c "create trigger st_each after insert on st_items for each row execute function st_say()"
CREATE TRIGGER
```

The level is the first bit of the type column, and the trigger that said nothing
has it clear.

```console runnable
$ psql -tA -F '|' -c "select tgname, tgtype, (tgtype & 1) as row_bit, (tgtype & 2) as before_bit, (tgtype & 4) as on_insert from pg_trigger where tgrelid = 'st_items'::regclass and not tgisinternal order by 1"
st_each|5|1|0|4
st_once|4|0|0|4
```

So `FOR EACH STATEMENT` is the default. That is the opposite of what most people
assume and the opposite of the only level MySQL has, which means a trigger
written from memory with the level left off is a statement trigger, and a body
written to read `NEW` will find nothing there. The server prints the level back
explicitly whichever way it was written, which is the clause to look for when
reading somebody else's schema.

```console runnable
$ psql -tAc "select pg_get_triggerdef(oid) from pg_trigger where tgname = 'st_once'"
CREATE TRIGGER st_once AFTER INSERT ON public.st_items FOR EACH STATEMENT EXECUTE FUNCTION st_say()
```

```console runnable
$ psql -tAc "select pg_get_triggerdef(oid) from pg_trigger where tgname = 'st_each'"
CREATE TRIGGER st_each AFTER INSERT ON public.st_items FOR EACH ROW EXECUTE FUNCTION st_say()
```

One insert of two rows, and the difference is visible at once. The row trigger
ran twice with a row each time; the statement trigger ran once with no row.

```console runnable
$ psql -q -c "insert into st_items values (10, 'pin', 2), (11, 'rod', 3)"
NOTICE:  st_each AFTER ROW INSERT 10
NOTICE:  st_each AFTER ROW INSERT 11
NOTICE:  st_once AFTER STATEMENT INSERT no row
```

## It fires when nothing happened

Drop the row trigger and add a statement trigger for the other two events, so
that all three are covered.

```console runnable
$ psql -q -c "drop trigger st_each on st_items"
```

```console runnable
$ psql -c "create trigger st_upd after update on st_items for each statement execute function st_say()"
CREATE TRIGGER
```

```console runnable
$ psql -c "create trigger st_del after delete on st_items for each statement execute function st_say()"
CREATE TRIGGER
```

Now three statements that change nothing: an insert whose select returns no rows,
an update whose condition matches nothing, and a delete whose condition matches
nothing.

```console runnable
$ psql -q -c "insert into st_items select 90, 'none', 1 where false"
NOTICE:  st_once AFTER STATEMENT INSERT no row
```

```console runnable
$ psql -q -c "update st_items set qty = 1 where id = 9999"
NOTICE:  st_upd AFTER STATEMENT UPDATE no row
```

```console runnable
$ psql -q -c "delete from st_items where id = 9999"
NOTICE:  st_del AFTER STATEMENT DELETE no row
```

All three fired. The table is untouched.

```console runnable
$ psql -tA -F '|' -c "select count(*) as rows_in_the_table from st_items"
5
```

This is the fact that makes a statement trigger the right place for an audit
record of an attempt and the wrong place for a count of changes, because the
trigger has no idea whether anything happened. A row trigger on a statement that
matched nothing does not run at all; a statement trigger always runs exactly
once.

Exactly once, whatever the row count. Three rows in one statement is still one
call.

```console runnable
$ psql -q -c "insert into st_items values (12, 'cam', 1), (13, 'hub', 2), (14, 'lug', 3)"
NOTICE:  st_once AFTER STATEMENT INSERT no row
```

## The two things it does not have

A statement trigger has no row, and reading `NEW` in one does not raise an error.
It gives null, which is worse, because a body written for a row trigger and
attached at the wrong level produces no complaint and no useful behaviour.

```console runnable
$ cat f2.sql
create function st_new() returns trigger language plpgsql as $$
begin
  raise notice 'level %, new is %, old is %', tg_level,
    coalesce(new.id::text, 'null'), coalesce(old.id::text, 'null');
  return null;
end;
$$;
```

```console runnable
$ psql -q -f f2.sql
```

```console runnable
$ psql -c "create trigger st_n1 after update on st_items for each statement execute function st_new()"
CREATE TRIGGER
```

```console runnable
$ psql -c "create trigger st_n2 after update on st_items for each row execute function st_new()"
CREATE TRIGGER
```

One update, one row, two triggers. The row-level one sees the row; the
statement-level one sees nulls.

```console runnable
$ psql -q -c "update st_items set qty = qty + 1 where id = 1"
NOTICE:  level ROW, new is 1, old is 1
NOTICE:  level STATEMENT, new is null, old is null
NOTICE:  st_upd AFTER STATEMENT UPDATE no row
```

```console runnable
$ psql -q -c "drop trigger st_n1 on st_items"
```

```console runnable
$ psql -q -c "drop trigger st_n2 on st_items"
```

The same gap closes the other obvious door. A `WHEN` condition that looks at a
column is refused at creation, which is the server being helpful, since there is
no row for such a condition to test.

```console runnable
$ psql -c "create trigger st_w1 after insert on st_items for each statement when (new.id > 1) execute function st_say()" 2>&1 | head -4
ERROR:  statement trigger's WHEN condition cannot reference column values
LINE 1: ...after insert on st_items for each statement when (new.id > 1...
                                                             ^
```

```console runnable
$ psql -c "create trigger st_w1 after insert on st_items for each statement when (new.id > 1) execute function st_say()" > /dev/null 2>&1; echo "exit $?"
exit 1
```

A `WHEN` condition that looks at something else is accepted, so the clause is not
forbidden on a statement trigger, only columns are.

```console runnable
$ psql -c "create trigger st_w2 after insert on st_items for each statement when (pg_trigger_depth() = 1) execute function st_say()"
CREATE TRIGGER
```

```console runnable
$ psql -q -c "drop trigger st_w2 on st_items"
```

## The return value is ignored

A before row trigger that returns null cancels the write for that row. A before
statement trigger that returns null does nothing of the kind.

```console runnable
$ cat f3.sql
create function st_veto() returns trigger language plpgsql as $$
begin
  raise notice 'the before statement trigger is returning null';
  return null;
end;
$$;
```

```console runnable
$ psql -q -f f3.sql
```

```console runnable
$ psql -c "create trigger st_b1 before insert on st_items for each statement execute function st_veto()"
CREATE TRIGGER
```

The insert succeeds. The tag and the notice are read with two separate
statements, because psql sends rows and messages down two different streams and
their order in a single capture is a matter of timing.

```console runnable
$ psql -c "insert into st_items values (20, 'nib', 4)" 2>/dev/null
INSERT 0 1
```

```console runnable
$ psql -q -c "insert into st_items values (21, 'tab', 5)"
NOTICE:  the before statement trigger is returning null
NOTICE:  st_once AFTER STATEMENT INSERT no row
```

Both rows are there.

```console runnable
$ psql -tA -F '|' -c "select count(*) as rows_that_were_written from st_items where id in (20, 21)"
2
```

So there is exactly one way for a statement trigger to stop a statement, which
is to raise.

```console runnable
$ cat f4.sql
create function st_refuse() returns trigger language plpgsql as $$
begin
  raise exception 'this statement is not allowed';
end;
$$;
```

```console runnable
$ psql -q -f f4.sql
```

```console runnable
$ psql -q -c "drop trigger st_b1 on st_items"
```

```console runnable
$ psql -c "create trigger st_b2 before insert on st_items for each statement execute function st_refuse()"
CREATE TRIGGER
```

```console runnable
$ psql -c "insert into st_items values (22, 'cap', 6)" 2>&1 | head -3
ERROR:  this statement is not allowed
CONTEXT:  PL/pgSQL function st_refuse() line 3 at RAISE
```

```console runnable
$ psql -c "insert into st_items values (22, 'cap', 6)" > /dev/null 2>&1; echo "exit $?"
exit 1
```

Nothing was written. A before statement trigger raising an error is the honest
way to write a rule that rejects whole statements rather than rows, and the error
reaches the client with the function and the line in the context.

```console runnable
$ psql -tA -F '|' -c "select count(*) as rows_that_were_written from st_items where id = 22"
0
```

```console runnable
$ psql -q -c "drop trigger st_b2 on st_items"
```

## The order they fire in

Four triggers over one table, one at each combination of timing and level.

```console runnable
$ psql -q -c "drop trigger st_once on st_items"
```

```console runnable
$ psql -q -c "drop trigger st_upd on st_items"
```

```console runnable
$ psql -q -c "drop trigger st_del on st_items"
```

```console runnable
$ psql -c "create trigger st_o1 before insert on st_items for each statement execute function st_say()"
CREATE TRIGGER
```

```console runnable
$ psql -c "create trigger st_o2 before insert on st_items for each row execute function st_say()"
CREATE TRIGGER
```

```console runnable
$ psql -c "create trigger st_o3 after insert on st_items for each row execute function st_say()"
CREATE TRIGGER
```

```console runnable
$ psql -c "create trigger st_o4 after insert on st_items for each statement execute function st_say()"
CREATE TRIGGER
```

One insert of two rows gives all six calls in the one order they will ever come
in: the before statement trigger once, then the before row trigger for each row,
then the after row trigger for each row, then the after statement trigger once.

```console runnable
$ psql -q -c "insert into st_items values (30, 'die', 1), (31, 'jig', 2)"
NOTICE:  st_o1 BEFORE STATEMENT INSERT no row
NOTICE:  st_o2 BEFORE ROW INSERT 30
NOTICE:  st_o2 BEFORE ROW INSERT 31
NOTICE:  st_o3 AFTER ROW INSERT 30
NOTICE:  st_o3 AFTER ROW INSERT 31
NOTICE:  st_o4 AFTER STATEMENT INSERT no row
```

That order is why a before statement trigger is the place to set something up
that the row triggers will use, and an after statement trigger the place to act
on what they left behind. Within a timing and a level, the order is still
alphabetical by trigger name, which the module's first lesson measured.

```console runnable
$ psql -q -c "drop trigger st_o1 on st_items"
```

```console runnable
$ psql -q -c "drop trigger st_o2 on st_items"
```

```console runnable
$ psql -q -c "drop trigger st_o3 on st_items"
```

```console runnable
$ psql -q -c "drop trigger st_o4 on st_items"
```

One statement is stranger than the rest. A `MERGE`, which the module on
[[writing-data]] covers as a statement, names up to three actions, and the
server fires the statement triggers for every action the command mentions
whether or not that action happened. Six triggers, one for each timing and each
event.

```console runnable
$ cat t6.sql
create trigger st_m1 before insert on st_items for each statement execute function st_say();
create trigger st_m2 before update on st_items for each statement execute function st_say();
create trigger st_m3 before delete on st_items for each statement execute function st_say();
create trigger st_m4 after insert on st_items for each statement execute function st_say();
create trigger st_m5 after update on st_items for each statement execute function st_say();
create trigger st_m6 after delete on st_items for each statement execute function st_say();
```

```console runnable
$ psql -q -f t6.sql
```

The merge below matches one row, so only its update branch runs. All six
triggers fire anyway.

```console runnable
$ psql -q -c "merge into st_items t using (values (1, 9)) as s(id, qty) on t.id = s.id when matched and s.qty > 100 then delete when matched then update set qty = s.qty when not matched then insert values (s.id, 'merged', s.qty)"
NOTICE:  st_m1 BEFORE STATEMENT INSERT no row
NOTICE:  st_m2 BEFORE STATEMENT UPDATE no row
NOTICE:  st_m3 BEFORE STATEMENT DELETE no row
NOTICE:  st_m6 AFTER STATEMENT DELETE no row
NOTICE:  st_m5 AFTER STATEMENT UPDATE no row
NOTICE:  st_m4 AFTER STATEMENT INSERT no row
```

Note the order: the before triggers come insert, update, delete, and the after
triggers come back the other way, delete, update, insert. A plain update of the
same table fires two of the six.

```console runnable
$ psql -q -c "update st_items set qty = 7 where id = 2"
NOTICE:  st_m2 BEFORE STATEMENT UPDATE no row
NOTICE:  st_m5 AFTER STATEMENT UPDATE no row
```

So a statement trigger on a table that anybody merges into will run for events
that did not occur, and a body that assumes `TG_OP` describes something that
happened is wrong on that table.

```console runnable
$ psql -q -f t6drop.sql
```

## A transition table

Now the addition that makes the level worth having. A trigger can name a table of
the rows the statement produced, and the body can query it like any other table.

```console runnable
$ cat f5.sql
create function st_count() returns trigger language plpgsql as $$
begin
  raise notice '% % saw % rows: %', tg_name, tg_level,
    (select count(*) from inserted),
    coalesce((select string_agg(name, ',' order by id) from inserted), 'none');
  return null;
end;
$$;
```

```console runnable
$ psql -q -f f5.sql
```

```console runnable
$ psql -c "create trigger st_ti after insert on st_items referencing new table as inserted for each statement execute function st_count()"
CREATE TRIGGER
```

Two rows in, two rows in the transition table, by the names they were given.

```console runnable
$ psql -q -c "insert into st_items values (40, 'shim', 1), (41, 'clip', 2)"
NOTICE:  st_ti STATEMENT saw 2 rows: shim,clip
```

And a statement that produced nothing gives a transition table with no rows in
it, rather than no call.

```console runnable
$ psql -q -c "insert into st_items select 91, 'none', 1 where false"
NOTICE:  st_ti STATEMENT saw 0 rows: none
```

The name is recorded in the catalogue in its own column, and it is not an
argument.

```console runnable
$ psql -tA -F '|' -c "select tgname, tgtype, tgoldtable, tgnewtable, tgnargs from pg_trigger where tgname = 'st_ti'"
st_ti|4||inserted|0
```

```console runnable
$ psql -tAc "select pg_get_triggerdef(oid) from pg_trigger where tgname = 'st_ti'"
CREATE TRIGGER st_ti AFTER INSERT ON public.st_items REFERENCING NEW TABLE AS inserted FOR EACH STATEMENT EXECUTE FUNCTION st_count()
```

## The five ways it is refused

The declaration is accepted in exactly one shape, and the refusals say why. A
transition table on a before trigger is refused because before the statement
there are no rows to collect.

```console runnable
$ psql -c "create trigger st_bad1 before insert on st_items referencing new table as inserted for each statement execute function st_count()" 2>&1 | head -2
ERROR:  transition table name can only be specified for an AFTER trigger
```

A trigger covering more than one event is refused because the one declaration
could not say which event's rows it meant.

```console runnable
$ psql -c "create trigger st_bad2 after insert or update on st_items referencing new table as inserted for each statement execute function st_count()" 2>&1 | head -2
ERROR:  transition tables cannot be specified for triggers with more than one event
```

A new table on a delete is refused, and the symmetrical case, an old table on an
insert, is refused in the same words with the other keyword.

```console runnable
$ psql -c "create trigger st_bad3 after delete on st_items referencing new table as inserted for each statement execute function st_count()" 2>&1 | head -2
ERROR:  NEW TABLE can only be specified for an INSERT or UPDATE trigger
```

A transition table on a truncate is refused outright, which is consistent with
the fact that a truncate does not touch rows.

```console runnable
$ psql -c "create trigger st_bad4 after truncate on st_items referencing new table as inserted for each statement execute function st_count()" 2>&1 | head -2
ERROR:  TRUNCATE triggers with transition tables are not supported
```

And the two names have to differ.

```console runnable
$ psql -c "create trigger st_bad5 after update on st_items referencing old table as same new table as same for each statement execute function st_count()" 2>&1 | head -2
ERROR:  OLD TABLE name and NEW TABLE name cannot be the same
```

One more refusal belongs here although it is not about transition tables, because
it is the other half of the level question. The `INSTEAD OF` timing exists only
at row level, which is the subject of the next lesson in this module.

```console runnable
$ psql -c "create trigger st_bad6 instead of insert on st_view for each statement execute function st_say()" 2>&1 | head -2
ERROR:  INSTEAD OF triggers must be FOR EACH ROW
```

## A row trigger with a transition table

A transition table on an `AFTER ... FOR EACH ROW` trigger is accepted, and what
it does is worth measuring once so it is never written by accident.

```console runnable
$ psql -c "create trigger st_tr after insert on st_items referencing new table as inserted for each row execute function st_count()"
CREATE TRIGGER
```

```console runnable
$ psql -q -c "insert into st_items values (42, 'peg', 1), (43, 'bar', 2)"
NOTICE:  st_tr ROW saw 2 rows: peg,bar
NOTICE:  st_tr ROW saw 2 rows: peg,bar
NOTICE:  st_ti STATEMENT saw 2 rows: peg,bar
```

The row trigger ran twice, and each time it saw both rows. That is almost never
what anybody wants: the work inside gets done once per row over the whole set,
so a body that writes one summary row writes one per row, and a body that
aggregates does the aggregate as many times as there are rows. A transition table
belongs on a statement trigger.

```console runnable
$ psql -q -c "drop trigger st_tr on st_items"
```

```console runnable
$ psql -q -c "drop trigger st_ti on st_items"
```

## Both tables on an update

An update has rows on both sides, and a trigger can name both. They are two
tables, not one table with two versions of each row, so the before and after
pictures are joined on the key like any other pair of tables.

```console runnable
$ cat f6.sql
create function st_both() returns trigger language plpgsql as $$
begin
  raise notice 'old table % rows, new table % rows',
    (select count(*) from deleted), (select count(*) from inserted);
  raise notice 'changed: %', (select string_agg(d.id || ': ' || d.qty || ' to ' || i.qty, ', ' order by d.id)
    from deleted d join inserted i on i.id = d.id);
  return null;
end;
$$;
```

```console runnable
$ psql -q -f f6.sql
```

```console runnable
$ psql -c "create trigger st_tu after update on st_items referencing old table as deleted new table as inserted for each statement execute function st_both()"
CREATE TRIGGER
```

```console runnable
$ psql -q -c "update st_items set qty = qty + 100 where id <= 2"
NOTICE:  old table 2 rows, new table 2 rows
NOTICE:  changed: 1: 9 to 109, 2: 7 to 107
```

That join is the shape of almost every useful transition table body: one
statement over the pair, producing one audit row per changed row or one summary
row for the lot, written by one call.

```console runnable
$ psql -q -c "drop trigger st_tu on st_items"
```

## What the name is, and where it is not

The transition table is a name in scope for the queries in the trigger
function's own body, and nowhere else. It cannot be written to.

```console runnable
$ cat f7.sql
create function st_touch() returns trigger language plpgsql as $$
begin
  insert into inserted values (99, 'x', 1);
  return null;
end;
$$;
create function st_helper() returns int language plpgsql as $$
begin
  return (select count(*) from inserted);
end;
$$;
create function st_viahelper() returns trigger language plpgsql as $$
begin
  raise notice 'the helper says %', st_helper();
  return null;
end;
$$;
```

```console runnable
$ psql -q -f f7.sql
```

```console runnable
$ psql -c "create trigger st_x1 after insert on st_items referencing new table as inserted for each statement execute function st_touch()"
CREATE TRIGGER
```

```console runnable
$ psql -c "insert into st_items values (50, 'cog', 1)" 2>&1 | head -4
ERROR:  relation "inserted" cannot be the target of a modifying statement
CONTEXT:  SQL statement "insert into inserted values (99, 'x', 1)"
PL/pgSQL function st_touch() line 3 at SQL statement
```

```console runnable
$ psql -q -c "drop trigger st_x1 on st_items"
```

It is not visible to a function the body calls, which is the limit that catches
people who try to factor the work out into a helper. The helper is compiled and
executed on its own, and the name means nothing there.

```console runnable
$ psql -c "create trigger st_x2 after insert on st_items referencing new table as inserted for each statement execute function st_viahelper()"
CREATE TRIGGER
```

```console runnable
$ psql -c "insert into st_items values (51, 'key', 1)" 2>&1 | head -6
ERROR:  relation "inserted" does not exist
LINE 1: (select count(*) from inserted)
                              ^
QUERY:  (select count(*) from inserted)
CONTEXT:  PL/pgSQL function st_helper() line 3 at RETURN
PL/pgSQL function st_viahelper() line 3 at RAISE
```

```console runnable
$ psql -q -c "drop trigger st_x2 on st_items"
```

And of course it means nothing in an ordinary session.

```console runnable
$ psql -c "select count(*) from inserted" 2>&1 | head -2
ERROR:  relation "inserted" does not exist
LINE 1: select count(*) from inserted
```

So a transition table cannot be handed to a shared routine. If the work has to
live somewhere else, the body has to pass the rows as an argument, which means
materialising them, which is the cost the next section measures from the other
side.

## Where the rows are kept

A transition table is not a view over the table and not a second look at the
rows. It is a copy, held in the memory the server gives a query for sorting and
hashing, and written to a file when it does not fit. Two functions first, one
writing an audit row per row and one writing a summary row per statement, since
the same pair serves this section and the next.

```console runnable
$ cat f8.sql
create function st_perrow() returns trigger language plpgsql as $$
begin
  insert into st_log values (new.id);
  return null;
end;
$$;
create function st_summary() returns trigger language plpgsql as $$
begin
  insert into st_sum (rows_touched, lo, hi)
  select count(*), min(id), max(id) from inserted;
  return null;
end;
$$;
```

```console runnable
$ psql -q -f f8.sql
```

```console runnable
$ psql -c "create trigger st_r1 after insert on st_rowt for each row execute function st_perrow()"
CREATE TRIGGER
```

```console runnable
$ psql -c "create trigger st_s1 after insert on st_stmtt referencing new table as inserted for each statement execute function st_summary()"
CREATE TRIGGER
```

The counters are per database and cumulative, so reset them and read the
starting point.

```console runnable
$ psql -q -c "select pg_stat_reset()" > /dev/null
```

```console runnable
$ psql -tA -F '|' -c "select temp_files, temp_bytes from pg_stat_database where datname = current_database()"
0|0
```

Now the same insert of two hundred thousand rows with the memory limit set
small. The limit and the insert go in one call because the setting belongs to
the session.

```console runnable
$ psql -q -c "set work_mem = '64kB'" -c "insert into st_stmtt select id, qty from st_src"
```

```console runnable
$ psql -tA -F '|' -c "select temp_files, pg_size_pretty(temp_bytes) as temp_space from pg_stat_database where datname = current_database()"
1|3516 kB
```

One temporary file and about three and a half megabytes of it, which is the two
hundred thousand rows of two integers plus the row headers, written to disk and
read back so that one function call could count them. With room to work in,
nothing is written at all.

```console runnable
$ psql -q -c "truncate st_stmtt, st_sum"
```

```console runnable
$ psql -q -c "select pg_stat_reset()" > /dev/null
```

```console runnable
$ psql -q -c "set work_mem = '64MB'" -c "insert into st_stmtt select id, qty from st_src"
```

```console runnable
$ psql -tA -F '|' -c "select temp_files, pg_size_pretty(temp_bytes) as temp_space from pg_stat_database where datname = current_database()"
0|0 bytes
```

That is the one real cost of the feature and the thing to size before using it
on a big statement. The module on [[large-tables]] is where the statements that
touch millions of rows live, and a transition table on such a table is a copy of
every row those statements touched, which is why a batched update with a
transition table trigger wants its batches sized against the memory setting
rather than against anything else.

## What it buys

Now the measurement the lesson exists for. The same two hundred thousand rows
inserted twice, once into a table with a per-row audit trigger and once into a
table with a per-statement summary trigger, with function call tracking on.

```console runnable
$ psql -q -c "truncate st_stmtt, st_sum, st_log restart identity"
```

```console runnable
$ psql -q -c "select pg_stat_reset()" > /dev/null
```

```console runnable
$ psql -q -c "set track_functions = 'all'" -c "insert into st_rowt select id, qty from st_src"
```

```console runnable
$ psql -q -c "set track_functions = 'all'" -c "insert into st_stmtt select id, qty from st_src"
```

Two hundred thousand calls against one.

```console runnable
$ psql -tA -F '|' -c "select funcname, calls from pg_stat_user_functions where funcname in ('st_perrow', 'st_summary') order by 1"
st_perrow|200000
st_summary|1
```

And the rows those calls wrote: one per row against one per statement.

```console runnable
$ psql -tA -F '|' -c "select (select count(*) from st_log) as audit_rows, (select count(*) from st_sum) as summary_rows"
200000|1
```

The summary rows are the interesting part. One statement of two hundred thousand
rows, one statement of one row, and one statement of no rows at all, each leaving
exactly one row behind, the last with nulls where the aggregate had nothing to
work on.

```console runnable
$ psql -q -c "insert into st_stmtt values (1, 1)"
```

```console runnable
$ psql -q -c "insert into st_stmtt select id, qty from st_src where false"
```

```console runnable
$ psql -tA -F '|' -c "select seq, rows_touched, coalesce(lo::text, 'null') as lo, coalesce(hi::text, 'null') as hi from st_sum order by seq"
1|200000|1|200000
2|1|1|1
3|0|null|null
```

The time it takes is the other half. Three inserts of the same two hundred
thousand rows, one into a table with no trigger, one into the table with the
per-row trigger and one into the table with the per-statement trigger, each timed
and reported as a comparison rather than as a number, because a number measured
on a laptop is a number about that laptop.

```console runnable
$ cat time.sql
do $$
declare
  t0 timestamptz;
  a interval;
  b interval;
  c interval;
begin
  t0 := clock_timestamp();
  insert into st_plain select id, qty from st_src;
  a := clock_timestamp() - t0;
  t0 := clock_timestamp();
  insert into st_rowt select id, qty from st_src;
  b := clock_timestamp() - t0;
  t0 := clock_timestamp();
  insert into st_stmtt select id, qty from st_src;
  c := clock_timestamp() - t0;
  raise notice 'the row trigger is slower than the statement trigger: %', b > c;
  raise notice 'the row trigger takes more than three times no trigger at all: %',
    extract(epoch from b) > 3 * extract(epoch from a);
  raise notice 'the row trigger takes more than twice the statement trigger: %',
    extract(epoch from b) > 2 * extract(epoch from c);
  raise notice 'rows written: the table % and % audit rows and % summary rows',
    (select count(*) from st_plain), (select count(*) from st_log), (select count(*) from st_sum);
end;
$$;
```

```console runnable
$ psql -q -c "truncate st_plain, st_rowt, st_stmtt, st_log, st_sum"
```

```console runnable
$ psql -q -f time.sql
psql:time.sql:25: NOTICE:  the row trigger is slower than the statement trigger: t
psql:time.sql:25: NOTICE:  the row trigger takes more than three times no trigger at all: t
psql:time.sql:25: NOTICE:  the row trigger takes more than twice the statement trigger: t
psql:time.sql:25: NOTICE:  rows written: the table 200000 and 200000 audit rows and 1 summary rows
```

So the per-row audit trigger costs more than three times the whole insert, and
more than twice what the per-statement one costs, while writing two hundred
thousand audit rows instead of one summary row. The ratio is not the point; the
shape is. A per-row trigger adds a function call and a write per row to
everything that writes to the table for ever, and the statement trigger adds one
of each per statement.

That is also the honest case for not doing the work in the database at all. If
the audit has to be per row, a per-row trigger is what it is, and the price is
the price. If it can be per statement, the statement trigger is three times
cheaper and the body is one query rather than a loop, and the module on
[[functions-and-procedures]] has already shown how much a body that runs once
over a set beats the same body running once per row.

## The places a row trigger cannot go

Three of them, and the first is the one with consequences. A truncate can only
have a statement trigger, because it does not touch rows.

```console runnable
$ cat f9.sql
create function st_trunclog() returns trigger language plpgsql as $$
begin
  insert into st_tlog values (tg_op || ' at level ' || tg_level);
  return null;
end;
$$;
```

```console runnable
$ psql -q -f f9.sql
```

```console runnable
$ psql -c "create trigger st_t1 after truncate on st_trunc for each statement execute function st_trunclog()"
CREATE TRIGGER
```

```console runnable
$ psql -c "create trigger st_t2 after truncate on st_trunc for each row execute function st_trunclog()" 2>&1 | head -2
ERROR:  TRUNCATE FOR EACH ROW triggers are not supported
```

The trigger fires and reports the operation and the level, and the table is
empty afterwards.

```console runnable
$ psql -q -c "truncate st_trunc"
```

```console runnable
$ psql -tA -F '|' -c "select note from st_tlog"
TRUNCATE at level STATEMENT
```

```console runnable
$ psql -tA -F '|' -c "select count(*) as rows_left from st_trunc"
0
```

So a table whose audit trail is a per-row trigger has no record at all of the one
statement that emptied it, and a statement trigger on the truncate is the only
way to see it. That is a pair worth writing together: the row trigger for the
rows and a statement trigger for the truncate.

The second place is a view. Two statement triggers on a view, and an insert
through it.

```console runnable
$ psql -c "create trigger st_v1 before insert on st_view for each statement execute function st_say()"
CREATE TRIGGER
```

```console runnable
$ psql -c "create trigger st_v2 after insert on st_view for each statement execute function st_say()"
CREATE TRIGGER
```

```console runnable
$ psql -q -c "insert into st_view values (3, 'three')"
```

Neither fired, and the row reached the base table anyway.

```console runnable
$ psql -tA -F '|' -c "select count(*) as rows_in_the_base_table from st_vbase"
3
```

The reason is that this view is simple enough for the server to rewrite the
insert into an insert on the base table, and once it has done that the statement
was never on the view. A view's statement triggers fire only when the write is
handled on the view itself, which means when there is an `INSTEAD OF` trigger,
the subject of the next lesson in this module and of the module on [[views]].

```console runnable
$ cat f10.sql
create function st_vins() returns trigger language plpgsql as $$
begin
  raise notice 'the instead of trigger is writing row %', new.id;
  insert into st_vbase values (new.id, new.name);
  return new;
end;
$$;
```

```console runnable
$ psql -q -f f10.sql
```

```console runnable
$ psql -c "create trigger st_v3 instead of insert on st_view for each row execute function st_vins()"
CREATE TRIGGER
```

Now all three fire, in the order the earlier section established: the before
statement trigger, then the row-level handler that does the work, then the after
statement trigger.

```console runnable
$ psql -q -c "insert into st_view values (4, 'four')"
NOTICE:  st_v1 BEFORE STATEMENT INSERT no row
NOTICE:  the instead of trigger is writing row 4
NOTICE:  st_v2 AFTER STATEMENT INSERT no row
```

```console runnable
$ psql -tA -F '|' -c "select count(*) as rows_in_the_base_table from st_vbase"
4
```

```console runnable
$ psql -tA -F '|' -c "select tgname, tgtype, (tgtype & 1) as row_bit, (tgtype & 64) as instead_bit from pg_trigger where tgrelid = 'st_view'::regclass and not tgisinternal order by 1"
st_v1|6|0|0
st_v2|4|0|0
st_v3|69|1|64
```

The third place is a partitioned table, and the surprise there is about which
table the trigger is on. A statement trigger on the parent fires for a statement
against the parent.

```console runnable
$ psql -c "create trigger st_p1 after insert on st_part for each statement execute function st_say()"
CREATE TRIGGER
```

```console runnable
$ psql -q -c "insert into st_part values (1, 5), (2, 6)"
NOTICE:  st_p1 AFTER STATEMENT INSERT no row
```

A statement against a partition fires nothing.

```console runnable
$ psql -q -c "insert into st_part_a values (3, 7)"
```

There is one catalogue row and no clones on the partitions, which is the
difference from a row trigger, since a row trigger on a partitioned table is
copied to every partition and therefore fires however the row arrives.

```console runnable
$ psql -tA -F '|' -c "select tgname, tgrelid::regclass::text as on_table, tgisinternal from pg_trigger where tgname = 'st_p1' order by 2"
st_p1|st_part|f
```

So a statement trigger on a partitioned table is a statement trigger on a name,
not on the data, and anything that writes to partitions directly goes unseen.

## Turning one off

The enabled column has the four values the module's first lesson read, and they
mean the same thing at this level.

```console runnable
$ psql -tA -F '|' -c "select tgname, tgenabled from pg_trigger where tgrelid = 'st_part'::regclass and not tgisinternal"
st_p1|O
```

```console runnable
$ psql -q -c "alter table st_part disable trigger st_p1"
```

```console runnable
$ psql -tA -F '|' -c "select tgname, tgenabled from pg_trigger where tgrelid = 'st_part'::regclass and not tgisinternal"
st_p1|D
```

A statement with the trigger disabled fires nothing.

```console runnable
$ psql -q -c "insert into st_part values (4, 8)"
```

```console runnable
$ psql -q -c "alter table st_part enable trigger st_p1"
```

And a session in the replica role skips it exactly as it skips a row trigger, so
the setting that stops replication applying triggers twice stops these too, which
the module on [[replication]] is where it matters.

```console runnable
$ psql -q -c "set session_replication_role = replica" -c "insert into st_part values (5, 9)"
```

```console runnable
$ psql -q -c "insert into st_part values (6, 9)"
NOTICE:  st_p1 AFTER STATEMENT INSERT no row
```

## The same job in MySQL

MySQL has one level and it is the row. The body uses a client directive to change
the statement separator so that the semicolons inside it reach the server.

```console runnable
$ cat m1.sql
delimiter $$
create trigger st_count after insert on st_items for each row
begin
  set @n = ifnull(@n, 0) + 1;
  insert into st_audit (note) values (concat('row ', new.id));
end$$
delimiter ;
```

```console runnable
$ mysql learner < m1.sql; echo "exit $?"
exit 0
```

Asking for a statement trigger is a syntax error, not an unsupported feature:
the parser does not know the word in that position.

```console runnable
$ mysql learner < m2.sql 2>&1 | head -2
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'statement
  insert into st_audit (note) values ('one per statement')' at line 1
```

```console runnable
$ mysql learner < m2.sql > /dev/null 2>&1; echo "exit $?"
exit 1
```

And the level is not optional either, which is the mirror image of Postgres,
where leaving it out gives the other level entirely.

```console runnable
$ mysql learner < m3.sql 2>&1 | head -2
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'insert into st_audit (note) values ('no level given')' at line 2
```

So there is no transition table and nothing to put one on. The nearest thing the
engine has is a row trigger that accumulates into a user variable, which the
session can read after the statement, beside the row count the client already
knows.

```console runnable
$ mysql learner -NB -e "set @n = 0; insert into st_items values (1, 10), (2, 20), (3, 30); select @n as rows_the_trigger_saw, row_count() as row_count_after;"
3	3
```

```console runnable
$ mysql learner -NB -e "select count(*) as audit_rows from st_audit"
3
```

The standard view says what level every trigger is, and the answer for this
engine is always the same word.

```console runnable
$ mysql learner -NB -e "select trigger_name, action_orientation, action_timing, event_manipulation from information_schema.triggers where trigger_schema = 'learner'"
st_count	ROW	AFTER	INSERT
```

```console runnable
$ mysql learner -NB -e "select count(*) as statement_level_triggers from information_schema.triggers where action_orientation = 'STATEMENT'"
0
```

The practical consequence is that the whole second half of this lesson has no
counterpart in MySQL. A job that wants every row one statement changed has to be
a row trigger writing them somewhere, which is the per-row cost measured above
with no alternative, or has to be done by the application around the statement.

## The same job in SQLite

SQLite is in the same position with a different spelling. The level clause is a
parse error.

```console runnable
$ cat s1.sql
create trigger st_stmt after insert on st_items for each statement begin
  insert into st_audit (note) values ('one per statement');
end;
```

```console runnable
$ sqlite3 st.db < s1.sql 2>&1 | head -3
Parse error near line 1: near "statement": syntax error
  trigger st_stmt after insert on st_items for each statement begin   insert int
                                      error here ---^
```

```console runnable
$ sqlite3 st.db < s1.sql > /dev/null 2>&1; echo "exit $?"
exit 1
```

Without it the trigger is created, and the only level is the row.

```console runnable
$ cat s2.sql
create trigger st_count after insert on st_items begin
  insert into st_audit (note) values ('row ' || new.id || ', changes() says ' || changes());
end;
```

```console runnable
$ sqlite3 st.db < s2.sql; echo "exit $?"
exit 0
```

The engine's function for the row count is interesting here, because it is the
obvious thing to reach for inside a trigger body and it reports nothing useful
there. After the statement it says three.

```console runnable
$ sqlite3 st.db "insert into st_items values (1, 10), (2, 20), (3, 30); select changes() as changes_after_the_statement;"
3
```

Inside the body it said zero every time, because the count belongs to the
innermost statement that has finished and the trigger's own insert had not
changed anything yet when the expression was evaluated.

```console runnable
$ sqlite3 -noheader -list st.db "select note from st_audit order by seq"
row 1, changes() says 0
row 2, changes() says 0
row 3, changes() says 0
```

```console runnable
$ sqlite3 -noheader -list st.db "select count(*) from sqlite_master where type = 'trigger'"
1
```

So neither of the other two engines has a statement level, and in both of them
the work this lesson does with one call over a set is a loop over rows. That is
worth holding beside the measurement: the feature saving three quarters of the
cost of an audited insert exists in one of the three engines.

## What to remember

A trigger with no level clause is a statement trigger, which is the opposite of
the only level MySQL has, so a body written to read `NEW` and attached without a
level finds null and says nothing.

A statement trigger fires exactly once per statement, whatever the row count,
including zero, so it records that a statement ran and cannot by itself record
what it did.

There is no `OLD` and no `NEW`, reading them gives null rather than an error, and
a `WHEN` condition that mentions a column is refused at creation.

The return value is ignored, so the only way for a statement trigger to stop a
statement is to raise an error.

The order is the before statement trigger, then the before row trigger per row,
then the after row trigger per row, then the after statement trigger, and within
each of those the alphabetical order of the names.

A `MERGE` fires the statement triggers for every action its command names,
whether or not that action happened, before triggers in the order insert, update,
delete and after triggers in the reverse.

A transition table is declared on an after trigger for one event, is refused on a
before trigger and on a truncate and for a new table on a delete, and the two
names must differ.

A transition table is a copy of the rows held in the query working memory and
written to a temporary file when it does not fit, which for two hundred thousand
rows of two integers was one file of about three and a half megabytes.

The name is in scope only for queries in the trigger function's own body: it
cannot be written to, and a function the body calls cannot see it.

A per-row audit trigger over two hundred thousand rows was two hundred thousand
function calls and more than three times the cost of the plain insert, while the
per-statement one was one call writing one row.

A truncate can only have a statement trigger, so a table audited by row triggers
has no record of the statement that emptied it.

A view's statement triggers fire only when the write is handled on the view
itself, which means when it has an `INSTEAD OF` trigger, and not when the server
rewrites the write onto the base table.

A statement trigger on a partitioned table has no clones on the partitions, so a
write straight to a partition fires nothing.

MySQL and SQLite have no statement level at all: in MySQL the clause is a syntax
error and the level is mandatory, and in SQLite the clause is a parse error.

```quiz
id: st-q1
question: A trigger is created with no FOR EACH clause at all. What level is it?
options:
  - text: Statement, because that is the default
    correct: true
    explain: The catalogue reading shows the trigger created without the clause carrying a type column of 4, with the row bit clear, while its twin created with FOR EACH ROW carries 5. The server prints the level back explicitly in either case, so the definition read back says FOR EACH STATEMENT. This is the opposite of the assumption most people bring, and the opposite of MySQL where the clause is mandatory.
  - text: Row, because that is what a trigger is normally for
    why: The row bit is the first bit of the type column and it is clear on the trigger that said nothing. The default is the statement level.
  - text: It depends on whether the body reads NEW
    why: The level is decided entirely by the create statement. The server never inspects a trigger function body to decide anything.
  - text: Neither, because the clause is mandatory
    why: It is mandatory in MySQL. In Postgres the statement was accepted and the catalogue recorded a level.
```

```quiz
id: st-q2
question: An update statement matches no rows. What happens to an AFTER UPDATE statement trigger on that table?
options:
  - text: It fires exactly once
    correct: true
    explain: The reading runs an insert whose select returns nothing, an update whose condition matches nothing and a delete whose condition matches nothing, and all three statement triggers fire. A statement trigger records that a statement ran, not that something changed, which makes it the right place for an audit record of an attempt and the wrong place for a count.
  - text: It does not fire, because there is nothing to fire for
    why: That is the behaviour of a row trigger, which runs once per row and therefore not at all. A statement trigger runs once for the statement.
  - text: It fires once per row the condition examined
    why: The trigger fires once per statement whatever the row count, and the row count here is zero.
  - text: It fires only if the table has at least one row
    why: The table's contents have nothing to do with it. The statement ran, so the trigger ran.
```

```quiz
id: st-q3
question: A body written for a row trigger reads NEW and is attached as a statement trigger by mistake. What does it see?
options:
  - text: Null, with no error of any kind
    correct: true
    explain: The reading puts the same body at both levels on one update. The row-level call reports the row, and the statement-level call reports null for both NEW and OLD. Nothing complains, which is why the mistake survives review. The one door the server does close is a WHEN condition mentioning a column, which is refused at creation with a message saying a statement trigger's WHEN condition cannot reference column values.
  - text: An error saying the record is not assigned yet
    why: That is what a procedural body gets for an unassigned record variable elsewhere. In a statement trigger the row variables are null records and reading a field of one gives null.
  - text: The first row the statement touched
    why: There is no row. A statement trigger is not given one, which is the whole difference between the levels.
  - text: The create statement is refused, so the mistake cannot be made
    why: The create statement is accepted. Only a WHEN condition that mentions a column is refused.
```

```quiz
id: st-q4
question: A BEFORE INSERT statement trigger returns null. What does the insert do?
options:
  - text: It goes ahead and writes every row
    correct: true
    explain: The reading shows the tag INSERT 0 1 and the row present afterwards. A return value cancels a write only in a before row trigger, where there is a row to cancel. At statement level the value is ignored, so the only way for a statement trigger to stop a statement is to raise an error, which the next reading does with nothing written and the function and line in the context.
  - text: It is cancelled silently with a row count of zero
    why: That is the before row trigger behaviour from the module's first lesson. At statement level the return value does nothing.
  - text: It fails with an error naming the trigger
    why: Nothing is raised by returning null. The statement succeeded.
  - text: It writes the rows but rolls them back at the end of the statement
    why: There is no such mechanism. The rows were written and stayed written.
```

```quiz
id: st-q5
question: One insert of two rows runs against a table carrying a trigger at each timing and each level. In what order do the six calls happen?
options:
  - text: Before statement once, before row twice, after row twice, after statement once
    correct: true
    explain: The reading shows exactly that sequence of notices. It is the reason a before statement trigger is the place to set something up that the row triggers will use and an after statement trigger the place to act on what they left behind. Within one timing and one level the order is still alphabetical by trigger name.
  - text: Before statement, before row, after row, before statement again, and so on per row
    why: The statement triggers run once each for the whole statement. They do not repeat per row.
  - text: All four before triggers, then all four after triggers, in creation order
    why: The order within a timing and level is alphabetical by name rather than by creation, and the row triggers interleave as the rows are processed.
  - text: After statement first, so that it can prepare for the row triggers
    why: The after statement trigger is last. The before statement trigger is the one that runs before everything.
```

```quiz
id: st-q6
question: A MERGE statement naming an update branch, an insert branch and a delete branch matches one row and updates it. Which statement triggers fire?
options:
  - text: All six, one for each timing and each of the three events
    correct: true
    explain: The reading shows the before triggers firing insert, update, delete and the after triggers firing delete, update, insert, although only the update branch ran. The server fires the statement triggers for every action the command mentions. A body that assumes its operation describes something that happened is therefore wrong on any table people merge into.
  - text: Only the update pair, because that is the branch that ran
    why: The notices show all six. The firing is decided by the actions the command names, not by the actions it performed.
  - text: Only the insert pair, because a merge is an insert statement
    why: A merge is its own statement and fires triggers for every action in it.
  - text: None, because a merge is not one of the three events
    why: It is not a fourth event. It fires the triggers of the events its branches name.
```

```quiz
id: st-q7
question: Which of these transition table declarations is accepted?
options:
  - text: An AFTER INSERT statement trigger naming a new table
    correct: true
    explain: The one accepted shape is an after trigger for a single event. The four refusals read in the lesson are a transition table on a before trigger, a trigger covering more than one event, a new table on a delete, and a transition table on a truncate, and a fifth refusal comes from giving the old table and the new table the same name.
  - text: A BEFORE INSERT statement trigger naming a new table
    why: Refused with a message saying a transition table name can only be specified for an AFTER trigger. Before the statement there are no rows to collect.
  - text: An AFTER INSERT OR UPDATE statement trigger naming a new table
    why: Refused with a message saying transition tables cannot be specified for triggers with more than one event, since one declaration could not say which event's rows it meant.
  - text: An AFTER TRUNCATE statement trigger naming a new table
    why: Refused outright, which is consistent with a truncate not touching rows.
```

```quiz
id: st-q8
question: A trigger body factors its work into a helper function and the helper selects from the transition table. What happens?
options:
  - text: The call fails saying the relation does not exist
    correct: true
    explain: The transition table is a name in scope only for queries in the trigger function's own body. The helper is compiled and executed on its own and the name means nothing there, so the error names the relation and the context stack shows both functions. The same reading also shows that the transition table cannot be the target of a modifying statement, and that the name means nothing in an ordinary session.
  - text: The helper sees the rows, since it was called from the trigger
    why: Being called from the trigger is not enough. The name is attached to the queries in the trigger function's own body.
  - text: The helper sees an empty table rather than an error
    why: The error is a missing relation, not an empty one. There is no such relation in the helper.
  - text: The create statement for the helper is refused
    why: Both functions are created without complaint. The failure comes at the call.
```

```quiz
id: st-q9
question: Two hundred thousand rows are inserted into a table with a per-row audit trigger and into a table with a per-statement summary trigger. What do the function call counts say?
options:
  - text: Two hundred thousand calls against one
    correct: true
    explain: The reading shows the per-row function at 200000 calls and the per-statement one at 1, with 200000 audit rows against 1 summary row. The timing beside it shows the per-row trigger costing more than three times the plain insert and more than twice what the per-statement one costs. The statement trigger is also the only one that leaves a record of a statement that changed nothing.
  - text: Two hundred thousand against two hundred thousand, since both bodies run per row
    why: The per-statement trigger runs once for the statement. That is the measurement.
  - text: One against one, since the function is called once per statement either way
    why: The per-row trigger is called once per row, which over two hundred thousand rows is two hundred thousand calls.
  - text: The counts are not recorded, because trigger functions are not tracked
    why: They are tracked once function tracking is switched on, which is what the reading does before the two inserts.
```

```task
id: p-st-levels
title: "The level, the statements that changed nothing, and the order"
folder: /home/learner/lab/st-levels
timeout: 300
setup: |
  mkdir -p /home/learner/lab/st-levels
  rm -f /home/learner/lab/st-levels/level.txt /home/learner/lab/st-levels/nothing.txt /home/learner/lab/st-levels/ignored.txt /home/learner/lab/st-levels/order.txt
goal: |
  Create a table `sa_items` and a pair of triggers that differ only in
  their level, and find out what the level decides. Write four files.

  1. `level.txt` -- a label line, then the catalogue row of both triggers
     giving the type column and the row bit and the before bit and the
     insert bit, then the definition of each read back, then the notices one
     insert of two rows raises.
  2. `nothing.txt` -- a label line, the notices an insert and an update and
     a delete that each changed no row raise, the number of rows in the
     table, the notices an insert of three rows raises, then the notices a
     trigger reporting both row variables raises at each level, then the
     refusal a statement trigger with a condition mentioning a column meets
     with its status, and the status of the same condition written without
     one.
  3. `ignored.txt` -- a label line, the command tag of an insert whose
     before statement trigger returned null with the notices it raised and
     the number of rows written, then the refusal a before statement trigger
     that raises an error gives with its status and the number of rows
     written that time.
  4. `order.txt` -- a label line, the notices one insert of two rows raises
     with all four combinations of timing and level attached, then the
     notices a merge naming all three actions raises, then the notices a
     plain update raises for comparison.
hints:
  - 'The level is the default, so create one trigger with the clause written out and one with no level clause at all and compare the catalogue rows.'
  - 'Read the type column one bit at a time with the bitwise and operator, since it is a bit field rather than a number to look up.'
  - 'A trigger body that reports a row variable at statement level has to take the reading through a coalesce, or the missing value prints nothing at all.'
  - 'Several triggers of the same timing and event fire in name order, so name them for the order you want to read rather than creating them in it.'
solution: |
  cd /home/learner/lab/st-levels
  rm -f level.txt nothing.txt ignored.txt order.txt
  psql -tAc "select 'drop function if exists ' || p.oid::regprocedure || ' cascade;' from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname like 'sa\_%'" > drop.sql
  psql -q -f drop.sql 2>/dev/null
  psql -q -c "drop table if exists sa_items cascade" 2>/dev/null
  psql -q -c "create table sa_items (id int primary key, name text, qty int) with (autovacuum_enabled = off)"
  psql -q -c "insert into sa_items values (1, 'bolt', 10), (2, 'nut', 25)"
  cat > b1.sql <<'A1EOF'
  create function sa_say() returns trigger language plpgsql as $$
  begin
    raise notice '% % % % %', tg_name, tg_when, tg_level, tg_op,
      coalesce(new.id::text, old.id::text, 'no row');
    if tg_level = 'ROW' and tg_when = 'BEFORE' then
      if tg_op = 'DELETE' then
        return old;
      end if;
      return new;
    end if;
    return null;
  end;
  $$;
  create function sa_new() returns trigger language plpgsql as $$
  begin
    raise notice 'level %, new is %, old is %', tg_level,
      coalesce(new.id::text, 'null'), coalesce(old.id::text, 'null');
    return null;
  end;
  $$;
  create function sa_veto() returns trigger language plpgsql as $$
  begin
    raise notice 'returning null from a before statement trigger';
    return null;
  end;
  $$;
  create function sa_refuse() returns trigger language plpgsql as $$
  begin
    raise exception 'this statement is not allowed';
  end;
  $$;
  A1EOF
  psql -q -f b1.sql
  echo "the two levels in the catalogue:" > level.txt
  psql -q -c "create trigger sa_once after insert on sa_items execute function sa_say()"
  psql -q -c "create trigger sa_each after insert on sa_items for each row execute function sa_say()"
  psql -tA -F '|' -c "select tgname, tgtype, (tgtype & 1) as row_bit, (tgtype & 2) as before_bit, (tgtype & 4) as on_insert from pg_trigger where tgrelid = 'sa_items'::regclass and not tgisinternal order by 1" >> level.txt
  echo "the definitions read back:" >> level.txt
  psql -tAc "select pg_get_triggerdef(oid) from pg_trigger where tgrelid = 'sa_items'::regclass and not tgisinternal order by tgname" >> level.txt
  echo "one insert of two rows:" >> level.txt
  psql -q -c "insert into sa_items values (10, 'pin', 2), (11, 'rod', 3)" >> level.txt 2>&1
  echo "three statements that changed nothing:" > nothing.txt
  psql -q -c "drop trigger sa_each on sa_items"
  psql -q -c "create trigger sa_upd after update on sa_items for each statement execute function sa_say()"
  psql -q -c "create trigger sa_del after delete on sa_items for each statement execute function sa_say()"
  psql -q -c "insert into sa_items select 90, 'none', 1 where false" >> nothing.txt 2>&1
  psql -q -c "update sa_items set qty = 1 where id = 9999" >> nothing.txt 2>&1
  psql -q -c "delete from sa_items where id = 9999" >> nothing.txt 2>&1
  echo "rows in the table:" >> nothing.txt
  psql -tAc "select count(*) from sa_items" >> nothing.txt
  echo "one insert of three rows:" >> nothing.txt
  psql -q -c "insert into sa_items values (12, 'cam', 1), (13, 'hub', 2), (14, 'lug', 3)" >> nothing.txt 2>&1
  echo "the row variables at both levels:" >> nothing.txt
  psql -q -c "create trigger sa_n1 after update on sa_items for each statement execute function sa_new()"
  psql -q -c "create trigger sa_n2 after update on sa_items for each row execute function sa_new()"
  psql -q -c "update sa_items set qty = qty + 1 where id = 1" >> nothing.txt 2>&1
  psql -q -c "drop trigger sa_n1 on sa_items"
  psql -q -c "drop trigger sa_n2 on sa_items"
  echo "a WHEN condition that mentions a column:" >> nothing.txt
  psql -c "create trigger sa_w1 after insert on sa_items for each statement when (new.id > 1) execute function sa_say()" >> nothing.txt 2>&1
  echo "exit $?" >> nothing.txt
  echo "a WHEN condition that does not:" >> nothing.txt
  psql -c "create trigger sa_w2 after insert on sa_items for each statement when (pg_trigger_depth() = 1) execute function sa_say()" >> nothing.txt 2>&1
  psql -q -c "drop trigger sa_w2 on sa_items"
  echo "the tag of an insert whose before statement trigger returned null:" > ignored.txt
  psql -q -c "create trigger sa_b1 before insert on sa_items for each statement execute function sa_veto()"
  psql -c "insert into sa_items values (20, 'nib', 4)" >> ignored.txt 2>/dev/null
  echo "the notice it raised:" >> ignored.txt
  psql -q -c "insert into sa_items values (21, 'tab', 5)" >> ignored.txt 2>&1
  echo "rows written:" >> ignored.txt
  psql -tAc "select count(*) from sa_items where id in (20, 21)" >> ignored.txt
  echo "a before statement trigger that raises:" >> ignored.txt
  psql -q -c "drop trigger sa_b1 on sa_items"
  psql -q -c "create trigger sa_b2 before insert on sa_items for each statement execute function sa_refuse()"
  psql -c "insert into sa_items values (22, 'cap', 6)" >> ignored.txt 2>&1
  echo "exit $?" >> ignored.txt
  echo "rows written:" >> ignored.txt
  psql -tAc "select count(*) from sa_items where id = 22" >> ignored.txt
  psql -q -c "drop trigger sa_b2 on sa_items"
  psql -q -c "drop trigger sa_once on sa_items"
  psql -q -c "drop trigger sa_upd on sa_items"
  psql -q -c "drop trigger sa_del on sa_items"
  echo "one insert of two rows against all four combinations:" > order.txt
  psql -q -c "create trigger sa_o1 before insert on sa_items for each statement execute function sa_say()"
  psql -q -c "create trigger sa_o2 before insert on sa_items for each row execute function sa_say()"
  psql -q -c "create trigger sa_o3 after insert on sa_items for each row execute function sa_say()"
  psql -q -c "create trigger sa_o4 after insert on sa_items for each statement execute function sa_say()"
  psql -q -c "insert into sa_items values (30, 'die', 1), (31, 'jig', 2)" >> order.txt 2>&1
  psql -q -c "drop trigger sa_o1 on sa_items"
  psql -q -c "drop trigger sa_o2 on sa_items"
  psql -q -c "drop trigger sa_o3 on sa_items"
  psql -q -c "drop trigger sa_o4 on sa_items"
  cat > b2.sql <<'A2EOF'
  create trigger sa_m1 before insert on sa_items for each statement execute function sa_say();
  create trigger sa_m2 before update on sa_items for each statement execute function sa_say();
  create trigger sa_m3 before delete on sa_items for each statement execute function sa_say();
  create trigger sa_m4 after insert on sa_items for each statement execute function sa_say();
  create trigger sa_m5 after update on sa_items for each statement execute function sa_say();
  create trigger sa_m6 after delete on sa_items for each statement execute function sa_say();
  A2EOF
  psql -q -f b2.sql
  echo "a merge naming all three actions:" >> order.txt
  psql -q -c "merge into sa_items t using (values (1, 9)) as s(id, qty) on t.id = s.id when matched and s.qty > 100 then delete when matched then update set qty = s.qty when not matched then insert values (s.id, 'merged', s.qty)" >> order.txt 2>&1
  echo "a plain update for comparison:" >> order.txt
  psql -q -c "update sa_items set qty = 7 where id = 2" >> order.txt 2>&1
checks:
  - name: "What the level is, and what the default is"
    run: cd /home/learner/lab/st-levels && test -s level.txt && cat level.txt
    expect: |
      the two levels in the catalogue:
      sa_each|5|1|0|4
      sa_once|4|0|0|4
      the definitions read back:
      CREATE TRIGGER sa_each AFTER INSERT ON public.sa_items FOR EACH ROW EXECUTE FUNCTION sa_say()
      CREATE TRIGGER sa_once AFTER INSERT ON public.sa_items FOR EACH STATEMENT EXECUTE FUNCTION sa_say()
      one insert of two rows:
      NOTICE:  sa_each AFTER ROW INSERT 10
      NOTICE:  sa_each AFTER ROW INSERT 11
      NOTICE:  sa_once AFTER STATEMENT INSERT no row
  - name: "It fires when nothing happened"
    run: cd /home/learner/lab/st-levels && test -s nothing.txt && cat nothing.txt
    expect: |
      three statements that changed nothing:
      NOTICE:  sa_once AFTER STATEMENT INSERT no row
      NOTICE:  sa_upd AFTER STATEMENT UPDATE no row
      NOTICE:  sa_del AFTER STATEMENT DELETE no row
      rows in the table:
      4
      one insert of three rows:
      NOTICE:  sa_once AFTER STATEMENT INSERT no row
      the row variables at both levels:
      NOTICE:  level ROW, new is 1, old is 1
      NOTICE:  level STATEMENT, new is null, old is null
      NOTICE:  sa_upd AFTER STATEMENT UPDATE no row
      a WHEN condition that mentions a column:
      ERROR:  statement trigger's WHEN condition cannot reference column values
      LINE 1: ...after insert on sa_items for each statement when (new.id > 1...
                                                                   ^
      exit 1
      a WHEN condition that does not:
      CREATE TRIGGER
  - name: "The return value is ignored"
    run: cd /home/learner/lab/st-levels && test -s ignored.txt && cat ignored.txt
    expect: |
      the tag of an insert whose before statement trigger returned null:
      INSERT 0 1
      the notice it raised:
      NOTICE:  returning null from a before statement trigger
      NOTICE:  sa_once AFTER STATEMENT INSERT no row
      rows written:
      2
      a before statement trigger that raises:
      ERROR:  this statement is not allowed
      CONTEXT:  PL/pgSQL function sa_refuse() line 3 at RAISE
      exit 1
      rows written:
      0
  - name: "The order they fire in, and a merge"
    run: cd /home/learner/lab/st-levels && test -s order.txt && cat order.txt
    expect: |
      one insert of two rows against all four combinations:
      NOTICE:  sa_o1 BEFORE STATEMENT INSERT no row
      NOTICE:  sa_o2 BEFORE ROW INSERT 30
      NOTICE:  sa_o2 BEFORE ROW INSERT 31
      NOTICE:  sa_o3 AFTER ROW INSERT 30
      NOTICE:  sa_o3 AFTER ROW INSERT 31
      NOTICE:  sa_o4 AFTER STATEMENT INSERT no row
      a merge naming all three actions:
      NOTICE:  sa_m1 BEFORE STATEMENT INSERT no row
      NOTICE:  sa_m2 BEFORE STATEMENT UPDATE no row
      NOTICE:  sa_m3 BEFORE STATEMENT DELETE no row
      NOTICE:  sa_m6 AFTER STATEMENT DELETE no row
      NOTICE:  sa_m5 AFTER STATEMENT UPDATE no row
      NOTICE:  sa_m4 AFTER STATEMENT INSERT no row
      a plain update for comparison:
      NOTICE:  sa_m2 BEFORE STATEMENT UPDATE no row
      NOTICE:  sa_m5 AFTER STATEMENT UPDATE no row
```

```task
id: p-st-transition
title: "A transition table, and the five ways it is refused"
folder: /home/learner/lab/st-transition
timeout: 300
setup: |
  mkdir -p /home/learner/lab/st-transition
  rm -f /home/learner/lab/st-transition/see.txt /home/learner/lab/st-transition/refuse.txt /home/learner/lab/st-transition/both.txt /home/learner/lab/st-transition/scope.txt
goal: |
  Create a table `sb_items` and give a statement trigger the rows the
  statement touched. Write four files.

  1. `see.txt` -- a label line, the notice one insert of two rows raises
     with the rows the trigger could see, the notice a statement that
     produced nothing raises, the catalogue row of the trigger giving its
     type column and both transition table names and its argument count,
     the definition read back, and then the notices the same declaration on
     a row level trigger raises for an insert of two rows.
  2. `refuse.txt` -- a label line and six refusals with their exit
     statuses, which are a transition table on a before trigger, one on a
     trigger covering two events, a new table on a delete trigger, one on a
     truncate trigger, the same name used for both tables, and an instead
     of trigger declared at statement level.
  3. `both.txt` -- a label line, the notices an update raises reporting the
     number of rows in each table and then the old and new value of every
     row that changed, and the catalogue row giving both names.
  4. `scope.txt` -- a label line, the refusal a body that writes to the
     transition table meets with its status, the refusal a helper function
     that reads it meets with its status, the refusal an ordinary session
     gets for the same read with its status, and the number of rows in the
     table at the end.
hints:
  - 'A transition table is declared on the trigger rather than in the function, so the same body can be attached with and without one.'
  - 'Join the two tables by key to report what changed, since a transition table is an ordinary relation for the length of the call.'
  - 'Write each refused create statement on its own and record the exit status after it, or a later one will not run at all.'
  - 'The name a transition table is given is visible only inside the function the trigger names, so prove the scope with a helper function the body calls.'
solution: |
  cd /home/learner/lab/st-transition
  rm -f see.txt refuse.txt both.txt scope.txt
  psql -tAc "select 'drop function if exists ' || p.oid::regprocedure || ' cascade;' from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname like 'sb\_%'" > drop.sql
  psql -q -f drop.sql 2>/dev/null
  psql -q -c "drop view if exists sb_view cascade" 2>/dev/null
  psql -q -c "drop table if exists sb_items cascade" 2>/dev/null
  psql -q -c "create table sb_items (id int primary key, name text, qty int) with (autovacuum_enabled = off)"
  psql -q -c "insert into sb_items values (1, 'bolt', 10), (2, 'nut', 25)"
  psql -q -c "create view sb_view as select id, name from sb_items"
  cat > c1.sql <<'B1EOF'
  create function sb_count() returns trigger language plpgsql as $$
  begin
    raise notice '% % saw % rows: %', tg_name, tg_level,
      (select count(*) from inserted),
      coalesce((select string_agg(name, ',' order by id) from inserted), 'none');
    return null;
  end;
  $$;
  create function sb_both() returns trigger language plpgsql as $$
  begin
    raise notice 'old table % rows, new table % rows',
      (select count(*) from deleted), (select count(*) from inserted);
    raise notice 'changed: %', (select string_agg(d.id || ': ' || d.qty || ' to ' || i.qty, ', ' order by d.id)
      from deleted d join inserted i on i.id = d.id);
    return null;
  end;
  $$;
  create function sb_touch() returns trigger language plpgsql as $$
  begin
    insert into inserted values (99, 'x', 1);
    return null;
  end;
  $$;
  create function sb_helper() returns int language plpgsql as $$
  begin
    return (select count(*) from inserted);
  end;
  $$;
  create function sb_viahelper() returns trigger language plpgsql as $$
  begin
    raise notice 'the helper says %', sb_helper();
    return null;
  end;
  $$;
  B1EOF
  psql -q -f c1.sql
  echo "two rows in one statement:" > see.txt
  psql -q -c "create trigger sb_ti after insert on sb_items referencing new table as inserted for each statement execute function sb_count()"
  psql -q -c "insert into sb_items values (10, 'shim', 1), (11, 'clip', 2)" >> see.txt 2>&1
  echo "a statement that produced nothing:" >> see.txt
  psql -q -c "insert into sb_items select 90, 'none', 1 where false" >> see.txt 2>&1
  echo "the catalogue row:" >> see.txt
  psql -tA -F '|' -c "select tgname, tgtype, coalesce(tgoldtable, 'null') as old_table, coalesce(tgnewtable, 'null') as new_table, tgnargs from pg_trigger where tgname = 'sb_ti'" >> see.txt
  echo "the definition read back:" >> see.txt
  psql -tAc "select pg_get_triggerdef(oid) from pg_trigger where tgname = 'sb_ti'" >> see.txt
  echo "a row level trigger with a transition table:" >> see.txt
  psql -q -c "create trigger sb_tr after insert on sb_items referencing new table as inserted for each row execute function sb_count()"
  psql -q -c "insert into sb_items values (12, 'peg', 1), (13, 'bar', 2)" >> see.txt 2>&1
  psql -q -c "drop trigger sb_tr on sb_items"
  echo "five refusals and one more:" > refuse.txt
  psql -c "create trigger sb_bad1 before insert on sb_items referencing new table as inserted for each statement execute function sb_count()" >> refuse.txt 2>&1
  echo "exit $?" >> refuse.txt
  psql -c "create trigger sb_bad2 after insert or update on sb_items referencing new table as inserted for each statement execute function sb_count()" >> refuse.txt 2>&1
  echo "exit $?" >> refuse.txt
  psql -c "create trigger sb_bad3 after delete on sb_items referencing new table as inserted for each statement execute function sb_count()" >> refuse.txt 2>&1
  echo "exit $?" >> refuse.txt
  psql -c "create trigger sb_bad4 after truncate on sb_items referencing new table as inserted for each statement execute function sb_count()" >> refuse.txt 2>&1
  echo "exit $?" >> refuse.txt
  psql -c "create trigger sb_bad5 after update on sb_items referencing old table as same new table as same for each statement execute function sb_count()" >> refuse.txt 2>&1
  echo "exit $?" >> refuse.txt
  psql -c "create trigger sb_bad6 instead of insert on sb_view for each statement execute function sb_count()" >> refuse.txt 2>&1
  echo "exit $?" >> refuse.txt
  echo "both tables on one update:" > both.txt
  psql -q -c "create trigger sb_tu after update on sb_items referencing old table as deleted new table as inserted for each statement execute function sb_both()"
  psql -q -c "update sb_items set qty = qty + 100 where id <= 2" >> both.txt 2>&1
  echo "the catalogue row:" >> both.txt
  psql -tA -F '|' -c "select tgname, tgoldtable, tgnewtable from pg_trigger where tgname = 'sb_tu'" >> both.txt
  psql -q -c "drop trigger sb_tu on sb_items"
  echo "writing to the transition table:" > scope.txt
  psql -q -c "create trigger sb_x1 after insert on sb_items referencing new table as inserted for each statement execute function sb_touch()"
  psql -c "insert into sb_items values (20, 'cog', 1)" >> scope.txt 2>&1
  echo "exit $?" >> scope.txt
  psql -q -c "drop trigger sb_x1 on sb_items"
  echo "reading it from a helper function:" >> scope.txt
  psql -q -c "create trigger sb_x2 after insert on sb_items referencing new table as inserted for each statement execute function sb_viahelper()"
  psql -c "insert into sb_items values (21, 'key', 1)" >> scope.txt 2>&1
  echo "exit $?" >> scope.txt
  psql -q -c "drop trigger sb_x2 on sb_items"
  echo "reading it from an ordinary session:" >> scope.txt
  psql -c "select count(*) from inserted" >> scope.txt 2>&1
  echo "exit $?" >> scope.txt
  echo "rows in the table at the end:" >> scope.txt
  psql -tAc "select count(*) from sb_items" >> scope.txt
checks:
  - name: "What a transition table gives the body"
    run: cd /home/learner/lab/st-transition && test -s see.txt && cat see.txt
    expect: |
      two rows in one statement:
      NOTICE:  sb_ti STATEMENT saw 2 rows: shim,clip
      a statement that produced nothing:
      NOTICE:  sb_ti STATEMENT saw 0 rows: none
      the catalogue row:
      sb_ti|4|null|inserted|0
      the definition read back:
      CREATE TRIGGER sb_ti AFTER INSERT ON public.sb_items REFERENCING NEW TABLE AS inserted FOR EACH STATEMENT EXECUTE FUNCTION sb_count()
      a row level trigger with a transition table:
      NOTICE:  sb_tr ROW saw 2 rows: peg,bar
      NOTICE:  sb_tr ROW saw 2 rows: peg,bar
      NOTICE:  sb_ti STATEMENT saw 2 rows: peg,bar
  - name: "The five ways it is refused"
    run: cd /home/learner/lab/st-transition && test -s refuse.txt && cat refuse.txt
    expect: |
      five refusals and one more:
      ERROR:  transition table name can only be specified for an AFTER trigger
      exit 1
      ERROR:  transition tables cannot be specified for triggers with more than one event
      exit 1
      ERROR:  NEW TABLE can only be specified for an INSERT or UPDATE trigger
      exit 1
      ERROR:  TRUNCATE triggers with transition tables are not supported
      exit 1
      ERROR:  OLD TABLE name and NEW TABLE name cannot be the same
      exit 1
      ERROR:  INSTEAD OF triggers must be FOR EACH ROW
      exit 1
  - name: "Both tables on an update"
    run: cd /home/learner/lab/st-transition && test -s both.txt && cat both.txt
    expect: |
      both tables on one update:
      NOTICE:  old table 2 rows, new table 2 rows
      NOTICE:  changed: 1: 10 to 110, 2: 25 to 125
      the catalogue row:
      sb_tu|deleted|inserted
  - name: "Where the name is, and where it is not"
    run: cd /home/learner/lab/st-transition && test -s scope.txt && cat scope.txt
    expect: |
      writing to the transition table:
      NOTICE:  sb_ti STATEMENT saw 1 rows: cog
      ERROR:  relation "inserted" cannot be the target of a modifying statement
      CONTEXT:  SQL statement "insert into inserted values (99, 'x', 1)"
      PL/pgSQL function sb_touch() line 3 at SQL statement
      exit 1
      reading it from a helper function:
      NOTICE:  sb_ti STATEMENT saw 1 rows: key
      ERROR:  relation "inserted" does not exist
      LINE 1: (select count(*) from inserted)
                                    ^
      QUERY:  (select count(*) from inserted)
      CONTEXT:  PL/pgSQL function sb_helper() line 3 at RETURN
      PL/pgSQL function sb_viahelper() line 3 at RAISE
      exit 1
      reading it from an ordinary session:
      ERROR:  relation "inserted" does not exist
      LINE 1: select count(*) from inserted
                                   ^
      exit 1
      rows in the table at the end:
      6
```

```task
id: p-st-cost
title: "What it buys, the places it cannot go, and the other two engines"
folder: /home/learner/lab/st-cost
timeout: 300
setup: |
  mkdir -p /home/learner/lab/st-cost
  rm -f /home/learner/lab/st-cost/calls.txt /home/learner/lab/st-cost/spill.txt /home/learner/lab/st-cost/places.txt /home/learner/lab/st-cost/engines.txt
goal: |
  Build a table `sc_src` of two hundred thousand rows and measure what
  the level costs, then find the places a statement trigger will not go and
  do the same job in the other two engines. Write four files.

  1. `calls.txt` -- a label line, the number of times each of two trigger
     functions was called for the same insert of two hundred thousand rows,
     the number of rows each of them wrote, then the summary rows left by
     one statement of many rows and one of a single row and one of none,
     then the three notices a timing block raises comparing a row trigger
     against a statement trigger against no trigger at all.
  2. `spill.txt` -- a label line, the temporary file counters before
     anything ran, then the counters after the same insert with the working
     memory set very small, then the counters after it with room to work in.
  3. `places.txt` -- a label line, the refusal a truncate trigger declared
     at row level meets with its status, what a truncate left in the log
     table and the rows it left in the table, then the rows in the base
     table after a write through a view with no instead of trigger, then
     the notices and the rows after the same write once one exists, then
     the notices a write to a partitioned parent and a write to the
     partition itself raise with the catalogue row of that trigger.
  4. `engines.txt` -- a label line and the status of creating a MySQL row
     trigger, then two refusals with their statuses which are a MySQL
     trigger declared at statement level and one with no level at all, then
     what a MySQL row trigger counted beside the statement row count, the
     level MySQL records for it and its count of statement level triggers,
     then the SQLite refusal with its status and the status of the same
     trigger without the level, then the row count after the statement and
     the three things the body saw while it ran.
hints:
  - 'Read the function call counts from a fresh client invocation, since the statistics are flushed when a session ends rather than as the calls happen.'
  - 'Report a comparison rather than a duration, since a measurement in milliseconds is different every run and a boolean is not.'
  - 'The statement triggers on an auto updatable view do not fire at all, so create the instead of trigger and take the reading again.'
  - 'Each MySQL body with more than one statement needs a client directive changing the statement separator, or the first semicolon inside it ends the create statement.'
solution: |
  cd /home/learner/lab/st-cost
  rm -f calls.txt spill.txt places.txt engines.txt
  psql -tAc "select 'drop function if exists ' || p.oid::regprocedure || ' cascade;' from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname like 'sc\_%'" > drop.sql
  psql -q -f drop.sql 2>/dev/null
  psql -q -c "drop view if exists sc_view cascade" 2>/dev/null
  psql -q -c "drop table if exists sc_vbase cascade" 2>/dev/null
  psql -q -c "drop table if exists sc_part cascade" 2>/dev/null
  psql -q -c "drop table if exists sc_trunc cascade" 2>/dev/null
  psql -q -c "drop table if exists sc_tlog cascade" 2>/dev/null
  psql -q -c "drop table if exists sc_src cascade" 2>/dev/null
  psql -q -c "drop table if exists sc_rowt cascade" 2>/dev/null
  psql -q -c "drop table if exists sc_stmtt cascade" 2>/dev/null
  psql -q -c "drop table if exists sc_plain cascade" 2>/dev/null
  psql -q -c "drop table if exists sc_log cascade" 2>/dev/null
  psql -q -c "drop table if exists sc_sum cascade" 2>/dev/null
  psql -q -c "create table sc_src (id int primary key, qty int) with (autovacuum_enabled = off)"
  psql -q -c "insert into sc_src select g, g % 100 from generate_series(1, 200000) g"
  psql -q -c "create table sc_rowt (id int, qty int) with (autovacuum_enabled = off)"
  psql -q -c "create table sc_stmtt (id int, qty int) with (autovacuum_enabled = off)"
  psql -q -c "create table sc_plain (id int, qty int) with (autovacuum_enabled = off)"
  psql -q -c "create table sc_log (id int) with (autovacuum_enabled = off)"
  psql -q -c "create table sc_sum (seq serial primary key, rows_touched int, lo int, hi int)"
  psql -q -c "create table sc_trunc (id int primary key, name text) with (autovacuum_enabled = off)"
  psql -q -c "insert into sc_trunc values (1, 'a'), (2, 'b'), (3, 'c')"
  psql -q -c "create table sc_tlog (note text)"
  psql -q -c "create table sc_vbase (id int primary key, name text) with (autovacuum_enabled = off)"
  psql -q -c "insert into sc_vbase values (1, 'one'), (2, 'two')"
  psql -q -c "create view sc_view as select id, name from sc_vbase"
  psql -q -c "create table sc_part (id int, k int) partition by range (k)"
  psql -q -c "create table sc_part_a partition of sc_part for values from (0) to (10)"
  cat > d1.sql <<'C1EOF'
  create function sc_perrow() returns trigger language plpgsql as $$
  begin
    insert into sc_log values (new.id);
    return null;
  end;
  $$;
  create function sc_summary() returns trigger language plpgsql as $$
  begin
    insert into sc_sum (rows_touched, lo, hi)
    select count(*), min(id), max(id) from inserted;
    return null;
  end;
  $$;
  create function sc_say() returns trigger language plpgsql as $$
  begin
    raise notice '% % % %', tg_name, tg_when, tg_level, tg_op;
    return null;
  end;
  $$;
  create function sc_trunclog() returns trigger language plpgsql as $$
  begin
    insert into sc_tlog values (tg_op || ' at level ' || tg_level);
    return null;
  end;
  $$;
  create function sc_vins() returns trigger language plpgsql as $$
  begin
    raise notice 'the instead of trigger is writing row %', new.id;
    insert into sc_vbase values (new.id, new.name);
    return new;
  end;
  $$;
  C1EOF
  psql -q -f d1.sql
  cat > d2.sql <<'C2EOF'
  do $$
  declare
    t0 timestamptz;
    a interval;
    b interval;
    c interval;
  begin
    t0 := clock_timestamp();
    insert into sc_plain select id, qty from sc_src;
    a := clock_timestamp() - t0;
    t0 := clock_timestamp();
    insert into sc_rowt select id, qty from sc_src;
    b := clock_timestamp() - t0;
    t0 := clock_timestamp();
    insert into sc_stmtt select id, qty from sc_src;
    c := clock_timestamp() - t0;
    raise notice 'the row trigger is slower than the statement trigger: %', b > c;
    raise notice 'the row trigger takes more than three times no trigger at all: %',
      extract(epoch from b) > 3 * extract(epoch from a);
    raise notice 'the row trigger takes more than twice the statement trigger: %',
      extract(epoch from b) > 2 * extract(epoch from c);
  end;
  $$;
  C2EOF
  psql -q -c "create trigger sc_r1 after insert on sc_rowt for each row execute function sc_perrow()"
  psql -q -c "create trigger sc_s1 after insert on sc_stmtt referencing new table as inserted for each statement execute function sc_summary()"
  echo "the call counts:" > calls.txt
  psql -q -c "select pg_stat_reset()" > /dev/null
  psql -q -c "set track_functions = 'all'" -c "insert into sc_rowt select id, qty from sc_src"
  psql -q -c "set track_functions = 'all'" -c "insert into sc_stmtt select id, qty from sc_src"
  psql -tA -F '|' -c "select funcname, calls from pg_stat_user_functions where funcname in ('sc_perrow', 'sc_summary') order by 1" >> calls.txt
  echo "the rows they wrote:" >> calls.txt
  psql -tA -F '|' -c "select (select count(*) from sc_log) as audit_rows, (select count(*) from sc_sum) as summary_rows" >> calls.txt
  echo "one more statement of one row and one of none:" >> calls.txt
  psql -q -c "insert into sc_stmtt values (1, 1)"
  psql -q -c "insert into sc_stmtt select id, qty from sc_src where false"
  psql -tA -F '|' -c "select seq, rows_touched, coalesce(lo::text, 'null') as lo, coalesce(hi::text, 'null') as hi from sc_sum order by seq" >> calls.txt
  echo "the time each one takes:" >> calls.txt
  psql -q -c "truncate sc_plain, sc_rowt, sc_stmtt, sc_log, sc_sum restart identity"
  psql -q -f d2.sql >> calls.txt 2>&1
  echo "the counters before:" > spill.txt
  psql -q -c "truncate sc_stmtt, sc_log, sc_sum restart identity"
  psql -q -c "select pg_stat_reset()" > /dev/null
  psql -tA -F '|' -c "select temp_files, temp_bytes from pg_stat_database where datname = current_database()" >> spill.txt
  echo "after the same insert with a small working memory:" >> spill.txt
  psql -q -c "set work_mem = '64kB'" -c "insert into sc_stmtt select id, qty from sc_src"
  psql -tA -F '|' -c "select temp_files, pg_size_pretty(temp_bytes) as temp_space from pg_stat_database where datname = current_database()" >> spill.txt
  echo "and with room to work in:" >> spill.txt
  psql -q -c "truncate sc_stmtt, sc_sum restart identity"
  psql -q -c "select pg_stat_reset()" > /dev/null
  psql -q -c "set work_mem = '64MB'" -c "insert into sc_stmtt select id, qty from sc_src"
  psql -tA -F '|' -c "select temp_files, pg_size_pretty(temp_bytes) as temp_space from pg_stat_database where datname = current_database()" >> spill.txt
  echo "a truncate trigger at row level:" > places.txt
  psql -q -c "create trigger sc_t1 after truncate on sc_trunc for each statement execute function sc_trunclog()"
  psql -c "create trigger sc_t2 after truncate on sc_trunc for each row execute function sc_trunclog()" >> places.txt 2>&1
  echo "exit $?" >> places.txt
  echo "what the truncate left behind:" >> places.txt
  psql -q -c "truncate sc_trunc"
  psql -tA -F '|' -c "select note from sc_tlog" >> places.txt
  psql -tA -F '|' -c "select count(*) as rows_left from sc_trunc" >> places.txt
  echo "a view with no instead of trigger:" >> places.txt
  psql -q -c "create trigger sc_v1 before insert on sc_view for each statement execute function sc_say()"
  psql -q -c "create trigger sc_v2 after insert on sc_view for each statement execute function sc_say()"
  psql -q -c "insert into sc_view values (3, 'three')" >> places.txt 2>&1
  psql -tA -F '|' -c "select count(*) as rows_in_the_base_table from sc_vbase" >> places.txt
  echo "and with one:" >> places.txt
  psql -q -c "create trigger sc_v3 instead of insert on sc_view for each row execute function sc_vins()"
  psql -q -c "insert into sc_view values (4, 'four')" >> places.txt 2>&1
  psql -tA -F '|' -c "select count(*) as rows_in_the_base_table from sc_vbase" >> places.txt
  echo "a partitioned table, into the parent then into the partition:" >> places.txt
  psql -q -c "create trigger sc_p1 after insert on sc_part for each statement execute function sc_say()"
  psql -q -c "insert into sc_part values (1, 5), (2, 6)" >> places.txt 2>&1
  psql -q -c "insert into sc_part_a values (3, 7)" >> places.txt 2>&1
  psql -tA -F '|' -c "select tgname, tgrelid::regclass::text as on_table, tgisinternal from pg_trigger where tgname = 'sc_p1' order by 2" >> places.txt
  cat > e1.sql <<'MY1EOF'
  delimiter $$
  create trigger sc_count after insert on sc_items for each row
  begin
    set @n = ifnull(@n, 0) + 1;
    insert into sc_audit (note) values (concat('row ', new.id));
  end$$
  delimiter ;
  MY1EOF
  cat > e2.sql <<'MY2EOF'
  create trigger sc_stmt after insert on sc_items for each statement
    insert into sc_audit (note) values ('one per statement');
  MY2EOF
  cat > e3.sql <<'MY3EOF'
  create trigger sc_norow after update on sc_items
    insert into sc_audit (note) values ('no level given');
  MY3EOF
  cat > e4.sql <<'SL1EOF'
  create trigger sc_stmt after insert on sc_items for each statement begin
    insert into sc_audit (note) values ('one per statement');
  end;
  SL1EOF
  cat > e5.sql <<'SL2EOF'
  create trigger sc_count after insert on sc_items begin
    insert into sc_audit (note) values ('row ' || new.id || ', changes() says ' || changes());
  end;
  SL2EOF
  mysql learner -e "drop table if exists sc_audit; drop table if exists sc_items; create table sc_items (id int primary key, qty int); create table sc_audit (seq int auto_increment primary key, note varchar(60));"
  echo "a MySQL row trigger:" > engines.txt
  mysql learner < e1.sql >> engines.txt 2>&1
  echo "exit $?" >> engines.txt
  echo "a MySQL statement trigger:" >> engines.txt
  mysql learner < e2.sql >> engines.txt 2>&1
  echo "exit $?" >> engines.txt
  echo "a MySQL trigger with no level at all:" >> engines.txt
  mysql learner < e3.sql >> engines.txt 2>&1
  echo "exit $?" >> engines.txt
  echo "what a MySQL row trigger can count:" >> engines.txt
  mysql learner -NB -e "set @n = 0; insert into sc_items values (1, 10), (2, 20), (3, 30); select @n as rows_the_trigger_saw, row_count() as row_count_after;" >> engines.txt
  echo "the level MySQL records and its count of statement level triggers:" >> engines.txt
  mysql learner -NB -e "select trigger_name, action_orientation, action_timing from information_schema.triggers where trigger_schema = 'learner' and trigger_name like 'sc%'" >> engines.txt
  mysql learner -NB -e "select count(*) as statement_level_triggers from information_schema.triggers where action_orientation = 'STATEMENT'" >> engines.txt
  rm -f sc.db
  sqlite3 sc.db "create table sc_items (id integer primary key, qty int); create table sc_audit (seq integer primary key, note text);"
  echo "a SQLite statement trigger:" >> engines.txt
  sqlite3 sc.db < e4.sql >> engines.txt 2>&1
  echo "exit $?" >> engines.txt
  echo "the same one without the level:" >> engines.txt
  sqlite3 sc.db < e5.sql >> engines.txt 2>&1
  echo "exit $?" >> engines.txt
  echo "the row count after the statement:" >> engines.txt
  sqlite3 -noheader -list sc.db "insert into sc_items values (1, 10), (2, 20), (3, 30); select changes();" >> engines.txt
  echo "and what the body saw:" >> engines.txt
  sqlite3 -noheader -list sc.db "select note from sc_audit order by seq" >> engines.txt
checks:
  - name: "What the level costs"
    run: cd /home/learner/lab/st-cost && test -s calls.txt && cat calls.txt
    expect: |
      the call counts:
      sc_perrow|200000
      sc_summary|1
      the rows they wrote:
      200000|1
      one more statement of one row and one of none:
      1|200000|1|200000
      2|1|1|1
      3|0|null|null
      the time each one takes:
      psql:d2.sql:23: NOTICE:  the row trigger is slower than the statement trigger: t
      psql:d2.sql:23: NOTICE:  the row trigger takes more than three times no trigger at all: t
      psql:d2.sql:23: NOTICE:  the row trigger takes more than twice the statement trigger: t
  - name: "Where the rows are kept"
    run: cd /home/learner/lab/st-cost && test -s spill.txt && cat spill.txt
    expect: |
      the counters before:
      0|0
      after the same insert with a small working memory:
      1|3516 kB
      and with room to work in:
      0|0 bytes
  - name: "The places a statement trigger cannot go"
    run: cd /home/learner/lab/st-cost && test -s places.txt && cat places.txt
    expect: |
      a truncate trigger at row level:
      ERROR:  TRUNCATE FOR EACH ROW triggers are not supported
      exit 1
      what the truncate left behind:
      TRUNCATE at level STATEMENT
      0
      a view with no instead of trigger:
      3
      and with one:
      NOTICE:  sc_v1 BEFORE STATEMENT INSERT
      NOTICE:  the instead of trigger is writing row 4
      NOTICE:  sc_v2 AFTER STATEMENT INSERT
      4
      a partitioned table, into the parent then into the partition:
      NOTICE:  sc_p1 AFTER STATEMENT INSERT
      sc_p1|sc_part|f
  - name: "The same job in MySQL and SQLite"
    run: cd /home/learner/lab/st-cost && test -s engines.txt && cat engines.txt
    expect: |
      a MySQL row trigger:
      exit 0
      a MySQL statement trigger:
      ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'statement
        insert into sc_audit (note) values ('one per statement')' at line 1
      exit 1
      a MySQL trigger with no level at all:
      ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'insert into sc_audit (note) values ('no level given')' at line 2
      exit 1
      what a MySQL row trigger can count:
      3	3
      the level MySQL records and its count of statement level triggers:
      sc_count	ROW	AFTER
      0
      a SQLite statement trigger:
      Parse error near line 1: near "statement": syntax error
        trigger sc_stmt after insert on sc_items for each statement begin   insert int
                                            error here ---^
      exit 1
      the same one without the level:
      exit 0
      the row count after the statement:
      3
      and what the body saw:
      row 1, changes() says 0
      row 2, changes() says 0
      row 3, changes() says 0
```
