---
id: row-triggers
title: Row triggers
summary: A function the server calls once for every row a statement touches, what it may change, what it may cancel, and the five things it cannot be.
minutes: 55
objectives:
  - Read what the catalogue records about a trigger and decode the bit field that holds its timing and its events
  - Write a trigger function and explain why it cannot be called any other way
  - Use the return value of a BEFORE trigger to change a row and to cancel one
  - Tell OLD from NEW in each of the three events and name the one that is missing in each
  - Predict the order several triggers fire in and restrict one with a WHEN clause
  - Measure what recursion, disabling and the replication role do to a trigger
---

A trigger is a function the server calls for you. You never call it, nothing in
any query mentions it, and the only sign it exists is that the rows coming out
of a table are not quite the rows that went in. That is the whole appeal and the
whole danger, and it is why this lesson spends as much time on what a trigger
cannot do as on what it can.

The kind in this lesson is the row trigger, which runs once for every row the
statement touched. A statement that updates forty thousand rows runs it forty
thousand times. The other kind, which runs once for the whole statement however
many rows it moved, is the next lesson. Everything here is measured in the
course database, with every function body written into a file first so that it
can be read before it is created, and with the same job done afterwards in
MySQL and in SQLite.

## What the server already has

Before writing one, it is worth seeing what the server itself does with the
feature, because the answer is a surprise in both directions.

A trigger function is an ordinary function whose declared result type is
`trigger`. That is the only thing that marks it out, so the whole population can
be counted by looking for that return type. Narrowing to `pg_catalog` keeps the
count to the server's own and leaves out anything the lab creates later.

```console runnable
$ psql -tA -F '|' -c "select l.lanname, count(*) as trigger_returning_functions from pg_proc p join pg_language l on l.oid = p.prolang where p.prorettype = 'trigger'::regtype and p.pronamespace = 'pg_catalog'::regnamespace group by 1 order by 1"
internal|17
```

Seventeen, and every one of them written in C. Not one of the server's own
trigger functions is written in a procedural language, which is the first half
of the surprise. The second half is what they are for.

```console runnable
$ psql -tAc "select proname from pg_proc where prorettype = 'trigger'::regtype and pronamespace = 'pg_catalog'::regnamespace and proname not like 'RI#_%' escape '#' order by 1"
suppress_redundant_updates_trigger
trigger_in
tsvector_update_trigger
tsvector_update_trigger_column
unique_key_recheck
```

Five functions by name. The first is the one you would reach for to stop an
update that would not change anything from being written at all. The second is
not a trigger function at all but the input function of the `trigger`
pseudo-type, which is in the list because its declared result type is `trigger`
and which exists only to raise an error if anybody tries to use it. The two
after it maintain a text search column, and the last one belongs to deferred
unique constraints.

```console runnable
$ psql -tAc "select count(*) as the_referential_integrity_ones from pg_proc where prorettype = 'trigger'::regtype and pronamespace = 'pg_catalog'::regnamespace and proname like 'RI#_%' escape '#'"
12
```

And twelve more, all with names beginning `RI_FKey`. Those are foreign keys.
Every foreign key you have ever written is enforced by a pair of triggers the
server created for you, which is worth holding on to, because it means the
trigger machinery is not an extra bolted on to the side of the server but the
thing a core feature is built from. It also means the count of triggers on a
table is never the count of triggers somebody wrote.

The catalogue row itself is worth reading before anything is in it, because
every question later in the lesson is answered by one of these columns.

```console runnable
$ psql -tA -F '|' -c "select attname, format_type(atttypid, atttypmod) from pg_attribute where attrelid = 'pg_trigger'::regclass and attnum > 0 and not attisdropped order by attnum"
oid|oid
tgrelid|oid
tgparentid|oid
tgname|name
tgfoid|oid
tgtype|smallint
tgenabled|"char"
tgisinternal|boolean
tgconstrrelid|oid
tgconstrindid|oid
tgconstraint|oid
tgdeferrable|boolean
tginitdeferred|boolean
tgnargs|smallint
tgattr|int2vector
tgargs|bytea
tgqual|pg_node_tree
tgoldtable|name
tgnewtable|name
```

Twenty columns. The ones that matter here are `tgrelid`, which is the table;
`tgname`, which is the name and which decides the firing order; `tgfoid`, which
is the function; `tgtype`, which is a bit field holding the timing and the
events and the level all at once; `tgenabled`, which is one character and has
four possible values; `tgisinternal`, which is true for the foreign key ones;
`tgnargs` and `tgargs`, which hold the fixed arguments; `tgqual`, which holds a
`WHEN` clause as a parse tree; and `tgoldtable` and `tgnewtable`, which belong
to the next lesson.

## The contract a trigger function signs

A trigger function takes no arguments and returns `trigger`. Both halves of that
are strange, because it clearly does receive something and the thing it returns
is clearly a row, and the reason for both is the same.

```console runnable
$ cat f1.sql
create function tg_stamp() returns trigger language plpgsql as $$
begin
  new.name := upper(new.name);
  new.note := 'stamped by ' || tg_name;
  return new;
end;
$$;
```

```console runnable
$ psql -q -f f1.sql
```

The catalogue agrees that it takes nothing.

```console runnable
$ psql -tA -F '|' -c "select proname, prorettype::regtype::text as returns, prokind, pronargs from pg_proc where proname = 'tg_stamp'"
tg_stamp|trigger|f|0
```

An ordinary function, kind `f`, zero arguments, returning `trigger`. The
arguments it really gets arrive through named variables the procedural language
declares for it, which the next few sections read one at a time, and the row it
returns is typed as `trigger` because the row type depends on the table it is
attached to and cannot be known when the function is written.

That last point is why the function cannot be called any other way.

```console runnable
$ psql -c "select tg_stamp()"; echo "exit $?"
ERROR:  trigger functions can only be called as triggers
CONTEXT:  compilation of PL/pgSQL function "tg_stamp" near line 1
exit 1
```

The refusal is raised during compilation, before a single statement of the body
runs, because the compiler cannot even decide what `new` means without a table.
A trigger function is therefore the one kind of function in the language that
cannot be tested by calling it, which is the practical reason the rest of this
lesson is organised around tables rather than around functions.

Attaching it is a statement of its own.

```console runnable
$ psql -c "create trigger tg_a_stamp before insert on tg_items for each row execute function tg_stamp()"
CREATE TRIGGER
```

The statement names five things, and all five are in the catalogue row.

```console runnable
$ psql -tA -F '|' -c "select tgname, tgtype, tgenabled, tgisinternal, tgnargs from pg_trigger where tgrelid = 'tg_items'::regclass and not tgisinternal order by tgname"
tg_a_stamp|7|O|f|0
```

The name, then `7` for the type, then `O` for enabled, then false for internal,
then zero fixed arguments. The printed definition reads back exactly what was
typed.

```console runnable
$ psql -tAc "select pg_get_triggerdef(oid) from pg_trigger where tgname = 'tg_a_stamp'"
CREATE TRIGGER tg_a_stamp BEFORE INSERT ON public.tg_items FOR EACH ROW EXECUTE FUNCTION tg_stamp()
```

And the seven is seven bits, which is the only way to read the type column that
does not involve memorising a table.

```console runnable
$ psql -tA -F '|' -c "select tgname, (tgtype & 1) = 1 as for_each_row, (tgtype & 2) = 2 as before_the_event, (tgtype & 4) = 4 as on_insert, (tgtype & 8) = 8 as on_delete, (tgtype & 16) = 16 as on_update, (tgtype & 32) = 32 as on_truncate, (tgtype & 64) = 64 as instead_of from pg_trigger where tgname = 'tg_a_stamp'"
tg_a_stamp|t|t|t|f|f|f|f
```

For each row, before the event, on insert, and nothing else. The three event
bits can be set together, the timing is before or after or instead of, and the
level bit is set for a row trigger and clear for a statement trigger. The same
facts arrive through the standard view with words instead of bits.

```console runnable
$ psql -tA -F '|' -c "select trigger_name, event_manipulation, action_timing, action_orientation, action_statement from information_schema.triggers where event_object_table = 'tg_items' order by 1, 2"
tg_a_stamp|INSERT|BEFORE|ROW|EXECUTE FUNCTION tg_stamp()
```

That view is the portable way to ask and it is worth knowing, but it cannot
answer what the trigger is enabled to do, because `tgenabled` has no counterpart
in the standard.

Now the trigger does its work.

```console runnable
$ psql -c "insert into tg_items (id, name, qty) values (4, 'screw', 40)"
INSERT 0 1
```

```console runnable
$ psql -tA -F '|' -c "select id, name, qty, note from tg_items where id = 4"
4|SCREW|40|stamped by tg_a_stamp
```

The name was folded to upper case and a note appeared that nothing in the
statement mentioned. Both came from the assignments in the body, and both took
effect because of the last line of that body, which is the subject of the next
section.

## The return value, and the one that cancels

A BEFORE row trigger returns a row, and the row it returns is the row that gets
written. That is the entire mechanism. Returning `new` unchanged writes the row
as it arrived, returning a modified `new` writes the modification, and returning
anything else writes that instead.

Returning nothing at all is the interesting case.

```console runnable
$ cat f2.sql
create function tg_veto() returns trigger language plpgsql as $$
begin
  if new.qty < 0 then
    return null;
  end if;
  return new;
end;
$$;
```

```console runnable
$ psql -q -f f2.sql
```

```console runnable
$ psql -c "create trigger tg_b_veto before insert on tg_items for each row execute function tg_veto()"
CREATE TRIGGER
```

```console runnable
$ psql -c "insert into tg_items (id, name, qty) values (5, 'nail', -1)"; echo "exit $?"
INSERT 0 0
exit 0
```

The tag says zero rows. Not an error, not a warning, nothing on the error
stream, and an exit status of zero: the statement succeeded and wrote nothing.

```console runnable
$ psql -tAc "select count(*) as rows_with_that_key from tg_items where id = 5"
0
```

The row is not there. This is the one piece of trigger behaviour that bites
hardest in practice, because a `BEFORE` trigger that returns null is a silent
veto and the only evidence left behind is the row count in the command tag,
which almost no application looks at. If a trigger is meant to refuse a row, it
should raise an error rather than return null, so that the caller is told.

A row that passes the test goes in as usual, and goes in with the other
trigger's changes on it.

```console runnable
$ psql -c "insert into tg_items (id, name, qty) values (5, 'nail', 1)"
INSERT 0 1
```

```console runnable
$ psql -tA -F '|' -c "select id, name, qty, note from tg_items where id = 5"
5|NAIL|1|stamped by tg_a_stamp
```

Both triggers ran, in name order, and the second one saw the row as the first
one left it. That is the other half of the mechanism: when several BEFORE row
triggers are attached to the same event, each one is handed what the previous
one returned, and if any of them returns null the row is dropped and the rest do
not run at all.

An AFTER trigger plays by different rules, because by the time it runs the row
has already been written.

```console runnable
$ cat f3.sql
create function tg_after_null() returns trigger language plpgsql as $$
begin
  return null;
end;
$$;
```

```console runnable
$ psql -q -f f3.sql
```

```console runnable
$ psql -c "create trigger tg_c_after after insert on tg_items for each row execute function tg_after_null()"
CREATE TRIGGER
```

```console runnable
$ psql -c "insert into tg_items (id, name, qty) values (6, 'pin', 2)"
INSERT 0 1
```

```console runnable
$ psql -tAc "select count(*) as rows_with_that_key from tg_items where id = 6"
1
```

The row is there. The function returned null, exactly as the vetoing one did,
and nothing happened, because the return value of an AFTER row trigger is
ignored. The convention is to return null from an AFTER trigger to make that
explicit, and the only reason it matters is that somebody reading the body
cannot tell from the body which kind it is attached as.

```console runnable
$ psql -q -c "drop trigger tg_a_stamp on tg_items" -c "drop trigger tg_b_veto on tg_items" -c "drop trigger tg_c_after on tg_items"
```

## OLD and NEW

The two variables a trigger function reads its row from are `old` and `new`, and
which of them holds anything depends on the operation. The rule is short: `new`
is the row as it will be, `old` is the row as it was, and an operation that has
no such row leaves the variable null.

```console runnable
$ cat f4.sql
create function tg_sides() returns trigger language plpgsql as $$
begin
  raise notice 'operation % : old is % and new is %', tg_op,
    coalesce(old.id::text, 'not there'), coalesce(new.id::text, 'not there');
  if tg_op = 'DELETE' then
    return old;
  end if;
  return new;
end;
$$;
```

```console runnable
$ psql -q -f f4.sql
```

```console runnable
$ psql -c "create trigger tg_sides_t before insert or update or delete on tg_items for each row execute function tg_sides()"
CREATE TRIGGER
```

One trigger, three events, written as one statement.

```console runnable
$ psql -q -c "insert into tg_items (id, name, qty) values (7, 'rivet', 3)" 2>&1
NOTICE:  operation INSERT : old is not there and new is 7
```

```console runnable
$ psql -q -c "update tg_items set qty = 99 where id = 7" 2>&1
NOTICE:  operation UPDATE : old is 7 and new is 7
```

```console runnable
$ psql -q -c "delete from tg_items where id = 7" 2>&1
NOTICE:  operation DELETE : old is 7 and new is not there
```

Insert has no previous row, delete has no next row, and update has both. A
function that handles all three therefore has to test `tg_op` before it touches
either variable, and the one line in the body that does so is the `if` deciding
what to return, because a BEFORE DELETE trigger that returned `new` would be
returning null and would cancel the delete.

The bit field says the same thing about the three events at once.

```console runnable
$ psql -tAc "select tgtype from pg_trigger where tgname = 'tg_sides_t'"
31
```

Thirty one is one plus two plus four plus eight plus sixteen: row level, before,
insert, delete and update. One row in the catalogue, three events.

```console runnable
$ psql -q -c "drop trigger tg_sides_t on tg_items"
```

## Everything a trigger knows about itself

Besides the two row variables, the procedural language declares a handful of
others, and they are the reason one function can serve several triggers.

```console runnable
$ cat f5.sql
create function tg_report() returns trigger language plpgsql as $$
begin
  raise notice 'name % when % level % op %', tg_name, tg_when, tg_level, tg_op;
  raise notice 'relation % table % schema %', tg_relid::regclass, tg_table_name, tg_table_schema;
  raise notice 'arguments % which are %', tg_nargs, tg_argv;
  return new;
end;
$$;
```

```console runnable
$ psql -q -f f5.sql
```

```console runnable
$ psql -c "create trigger tg_report_t after update of qty on tg_items for each row execute function tg_report('alpha', 'beta')"
CREATE TRIGGER
```

Two things in that statement are new. The `of qty` restricts the trigger to
updates that mention that column, and the two strings in the parentheses are
fixed arguments, which are not function arguments in any sense the catalogue
recognises but a list of strings handed to the body.

```console runnable
$ psql -q -c "update tg_items set qty = 11 where id = 1" 2>&1
NOTICE:  name tg_report_t when AFTER level ROW op UPDATE
NOTICE:  relation tg_items table tg_items schema public
NOTICE:  arguments 2 which are [0:1]={alpha,beta}
```

Seven values from three lines. `tg_name` is the trigger's own name, which is how
one function can tell which of several triggers it is running as. `tg_when` is
the word BEFORE or AFTER or INSTEAD OF. `tg_level` is ROW or STATEMENT, and a
function that has to work as either kind tests this. `tg_op` is the operation.
`tg_relid` is the table as an oid, which casts to its name. `tg_table_name` and
`tg_table_schema` are the same table in two parts, which saves the cast.
`tg_nargs` is the count of fixed arguments and `tg_argv` is the array holding
them, printed here with the index range the server uses for it, because that
array is numbered from zero and nothing else in the language is.

The definition reads back with both additions.

```console runnable
$ psql -tAc "select pg_get_triggerdef(oid) from pg_trigger where tgname = 'tg_report_t'"
CREATE TRIGGER tg_report_t AFTER UPDATE OF qty ON public.tg_items FOR EACH ROW EXECUTE FUNCTION tg_report('alpha', 'beta')
```

And the catalogue holds them in a form that explains what they actually are.

```console runnable
$ psql -tA -F '|' -c "select tgnargs, encode(tgargs, 'escape') as the_raw_arguments, tgattr from pg_trigger where tgname = 'tg_report_t'"
2|alpha\000beta\000|3
```

The arguments are a single `bytea` holding the strings one after another with a
null byte after each, which is why they are always text and why a trigger that
wants a number has to parse it. The column list is an `int2vector` of attribute
numbers, here the single number three, which is the position of `qty` in the
table.

That column list does real work.

```console runnable
$ psql -q -c "update tg_items set name = name where id = 1" 2>&1
```

Nothing. The statement was an update, the trigger is an update trigger, and it
did not fire, because the update did not mention `qty`. The rule is about the
columns the statement names rather than the values it changes, so an update
setting `qty` to the value it already had would have fired it. This is the
cheapest way to keep an expensive trigger off the statements it has nothing to
say about.

```console runnable
$ psql -q -c "drop trigger tg_report_t on tg_items"
```

## The order they fire in

Several triggers on the same table and the same event fire in alphabetical
order of their names. Not creation order, not oid order, and nothing you can
override: the name is the only lever.

```console runnable
$ cat f6.sql
create function tg_mark() returns trigger language plpgsql as $$
begin
  raise notice 'trigger % fired', tg_name;
  return new;
end;
$$;
```

```console runnable
$ psql -q -f f6.sql
```

```console runnable
$ psql -c "create trigger tg_m_charlie before insert on tg_order for each row execute function tg_mark()"
CREATE TRIGGER
```

```console runnable
$ psql -c "create trigger tg_m_alpha before insert on tg_order for each row execute function tg_mark()"
CREATE TRIGGER
```

```console runnable
$ psql -c "create trigger tg_m_bravo before insert on tg_order for each row execute function tg_mark()"
CREATE TRIGGER
```

Created charlie, alpha, bravo, in that order.

```console runnable
$ psql -q -c "insert into tg_order values (1)" 2>&1
NOTICE:  trigger tg_m_alpha fired
NOTICE:  trigger tg_m_bravo fired
NOTICE:  trigger tg_m_charlie fired
```

Fired alpha, bravo, charlie. The catalogue lists them the same way when asked
in name order, which is the listing to reach for when a trigger is doing
something at the wrong moment.

```console runnable
$ psql -tAc "select tgname from pg_trigger where tgrelid = 'tg_order'::regclass and not tgisinternal order by tgname"
tg_m_alpha
tg_m_bravo
tg_m_charlie
```

This is the reason production trigger names so often begin with a number. A
pair called `10_normalise` and `20_audit` will keep their order when somebody
adds `15_something` between them, and a pair called `normalise` and `audit` will
not.

A trigger can also decide not to run at all, without the function being entered.

```console runnable
$ psql -c "create trigger tg_m_when before insert on tg_order for each row when (new.id > 100) execute function tg_mark()"
CREATE TRIGGER
```

```console runnable
$ psql -q -c "insert into tg_order values (2)" 2>&1
NOTICE:  trigger tg_m_alpha fired
NOTICE:  trigger tg_m_bravo fired
NOTICE:  trigger tg_m_charlie fired
```

The new trigger did not fire and the other three did.

```console runnable
$ psql -q -c "insert into tg_order values (101)" 2>&1
NOTICE:  trigger tg_m_alpha fired
NOTICE:  trigger tg_m_bravo fired
NOTICE:  trigger tg_m_charlie fired
NOTICE:  trigger tg_m_when fired
```

Now it fired, because the condition held. The `WHEN` clause is evaluated by the
server before the function is called, so a trigger that is skipped this way
costs nothing beyond evaluating the expression, while a function that starts
with an `if` and returns immediately has already paid for a function call. The
clause is stored as a parse tree and prints back with the parentheses doubled.

```console runnable
$ psql -tAc "select pg_get_triggerdef(oid) from pg_trigger where tgname = 'tg_m_when'"
CREATE TRIGGER tg_m_when BEFORE INSERT ON public.tg_order FOR EACH ROW WHEN ((new.id > 100)) EXECUTE FUNCTION tg_mark()
```

There are two restrictions on what that expression may contain. It may not
contain a subquery, and in a BEFORE trigger it may not refer to the row through
a column the trigger itself is about to change, for the obvious reason that the
change has not happened yet. A `WHEN` clause on an INSERT trigger may not
mention `old`, and one on a DELETE trigger may not mention `new`, which follows
from the previous section.

```console runnable
$ psql -q -c "drop trigger tg_m_charlie on tg_order" -c "drop trigger tg_m_alpha on tg_order" -c "drop trigger tg_m_bravo on tg_order" -c "drop trigger tg_m_when on tg_order"
```

## The three things a row trigger cannot be

Three statements that look reasonable and are refused, each for a different
reason, and each worth meeting once so that the message is recognised later.

```console runnable
$ psql -c "create trigger tg_truncate_row after truncate on tg_items for each row execute function tg_mark()"; echo "exit $?"
ERROR:  TRUNCATE FOR EACH ROW triggers are not supported
exit 1
```

Truncate is not a row operation. It does not visit rows, it replaces the files
under the table, which is why it is fast and why it cannot tell a trigger which
rows went. A truncate trigger has to be a statement trigger, which the next
lesson writes.

```console runnable
$ psql -c "create trigger tg_view_row before insert on tg_view for each row execute function tg_mark()"; echo "exit $?"
ERROR:  "tg_view" is a view
DETAIL:  Views cannot have row-level BEFORE or AFTER triggers.
exit 1
```

A view has no rows of its own to be before or after, so a row trigger on one has
nothing to attach to. The thing a view can have is the third timing, which is
the subject of a later lesson in this module, and the message points at it.

```console runnable
$ psql -c "create trigger tg_instead instead of insert on tg_items for each row execute function tg_mark()"; echo "exit $?"
ERROR:  "tg_items" is a table
DETAIL:  Tables cannot have INSTEAD OF triggers.
exit 1
```

And the reverse is refused too. A table cannot have the view timing, because the
row operation on a table is not something a trigger is allowed to replace.

Those three errors are the whole shape of the restriction: a row trigger runs
before or after a real row operation on a real table, and nothing else.

The truncate case deserves one more reading, because the surprise is not the
refusal but what happens without one.

```console runnable
$ psql -c "truncate tg_order"; echo "exit $?"
TRUNCATE TABLE
exit 0
```

## An audit row, and what it costs

The commonest thing a row trigger is actually used for is writing a second row
somewhere else, and the shape is always the same.

```console runnable
$ cat f7.sql
create function tg_log() returns trigger language plpgsql as $$
begin
  insert into tg_audit (fired, op, when_part, level_part, old_id, new_id)
  values (tg_name, tg_op, tg_when, tg_level, old.id, new.id);
  if tg_op = 'DELETE' then
    return old;
  end if;
  return new;
end;
$$;
```

```console runnable
$ psql -q -f f7.sql
```

```console runnable
$ psql -c "create trigger tg_log_t after insert or update or delete on tg_items for each row execute function tg_log()"
CREATE TRIGGER
```

```console runnable
$ psql -q -c "insert into tg_items (id, name, qty) values (8, 'clip', 7)"
```

```console runnable
$ psql -q -c "update tg_items set qty = 8 where id = 8"
```

```console runnable
$ psql -q -c "delete from tg_items where id = 8"
```

```console runnable
$ psql -tA -F '|' -c "select seq, fired, op, when_part, level_part, coalesce(old_id::text, 'null') as old_id, coalesce(new_id::text, 'null') as new_id from tg_audit order by seq"
1|tg_log_t|INSERT|AFTER|ROW|null|8
2|tg_log_t|UPDATE|AFTER|ROW|8|8
3|tg_log_t|DELETE|AFTER|ROW|8|null
```

Three rows for three statements, each naming the trigger that wrote it, the
operation, the timing and the level, and the two keys with a null where the
operation has no such row. That is an audit table, and the three things to
notice about it are all structural.

It is written in the same transaction as the change, so a rollback takes the
audit row with it. That is usually what you want and occasionally exactly what
you do not, and there is no way to opt out from inside a trigger, because a
trigger body cannot commit, which is the rule the module on
[[functions-and-procedures]] measured from the other side.

It is written once per row, so a statement that updates a million rows writes a
million audit rows and runs a million function calls to do it. A row trigger is
the most expensive kind of thing you can attach to a bulk load.

And it does not see a truncate.

```console runnable
$ psql -c "truncate tg_items cascade"; echo "exit $?"
TRUNCATE TABLE
exit 0
```

```console runnable
$ psql -tAc "select count(*) as audit_rows_after_the_truncate from tg_audit"
3
```

Three rows before, three rows after, and the table is empty. Everything in it
went without a single trigger call, because truncate does not visit rows. An
audit table built on row triggers is therefore not a record of what happened to
the table: it is a record of what happened to the table one row at a time. The
fix is a statement trigger on truncate, which again is the next lesson.

```console runnable
$ psql -q -c "drop trigger tg_log_t on tg_items"
```

## Recursion, and the depth

A trigger that writes to the table it is attached to fires itself. Postgres
allows this, counts it, and stops only when the data stops.

```console runnable
$ cat f8.sql
create function tg_grow() returns trigger language plpgsql as $$
begin
  raise notice 'the trigger is running at depth %', pg_trigger_depth();
  if new.id < 4 then
    insert into tg_tree (id, parent) values (new.id + 1, new.id);
  end if;
  return new;
end;
$$;
```

```console runnable
$ psql -q -f f8.sql
```

```console runnable
$ psql -c "create trigger tg_grow_t after insert on tg_tree for each row execute function tg_grow()"
CREATE TRIGGER
```

```console runnable
$ psql -q -c "insert into tg_tree (id, parent) values (1, null)" 2>&1
NOTICE:  the trigger is running at depth 1
NOTICE:  the trigger is running at depth 2
NOTICE:  the trigger is running at depth 3
NOTICE:  the trigger is running at depth 4
```

Four calls from one insert. The function reports the depth it was called at, and
that function is the one to reach for when a trigger has to behave differently
on a nested call, which is the usual way of writing one that must not recurse.

```console runnable
$ psql -tA -F '|' -c "select id, coalesce(parent::text, 'null') as parent from tg_tree order by id"
1|null
2|1
3|2
4|3
```

The rows prove it went all the way down. There is no setting that turns this
off; the only brake is the body. A body that recurses without a condition that
eventually fails will keep going until the stack depth limit stops it with an
error, and the error will name the limit rather than the trigger, which makes it
a confusing thing to debug.

```console runnable
$ psql -tAc "select pg_trigger_depth() as depth_outside_any_trigger"
0
```

Outside any trigger the depth is zero, which is the value to compare against.

```console runnable
$ psql -q -c "drop trigger tg_grow_t on tg_tree"
```

## Turning one off

A trigger can be switched off without being dropped, and the character in
`tgenabled` says which of four states it is in.

```console runnable
$ psql -q -c "insert into tg_items (id, name, qty) values (1, 'bolt', 10), (2, 'nut', 25)"
```

```console runnable
$ psql -c "create trigger tg_a_stamp before insert on tg_items for each row execute function tg_stamp()"
CREATE TRIGGER
```

```console runnable
$ psql -tA -F '|' -c "select tgname, tgenabled from pg_trigger where tgrelid = 'tg_items'::regclass and not tgisinternal"
tg_a_stamp|O
```

`O` is the default and means it fires for the origin role, which is to say in
ordinary use.

```console runnable
$ psql -c "alter table tg_items disable trigger tg_a_stamp"
ALTER TABLE
```

```console runnable
$ psql -tA -F '|' -c "select tgname, tgenabled from pg_trigger where tgrelid = 'tg_items'::regclass and not tgisinternal"
tg_a_stamp|D
```

`D` is disabled.

```console runnable
$ psql -q -c "insert into tg_items (id, name, qty) values (9, 'shim', 1)"
```

```console runnable
$ psql -tA -F '|' -c "select id, name, coalesce(note, 'nothing was stamped') as note from tg_items where id = 9"
9|shim|nothing was stamped
```

The row went in untouched. Note that disabling is a property of the trigger in
the catalogue and not of the session, so it is off for everybody until somebody
turns it back on, and a migration that disables a trigger and fails before
re-enabling it leaves the table unguarded with nothing to show for it.

```console runnable
$ psql -c "alter table tg_items enable trigger tg_a_stamp"
ALTER TABLE
```

```console runnable
$ psql -q -c "insert into tg_items (id, name, qty) values (10, 'shim', 1)"
```

```console runnable
$ psql -tA -F '|' -c "select id, name, note from tg_items where id = 10"
10|SHIM|stamped by tg_a_stamp
```

Back to normal. The other two states exist for replication, and the setting that
reveals them is one a session can change for itself.

```console runnable
$ psql -q -X -c "set session_replication_role = replica" -c "insert into tg_items (id, name, qty) values (11, 'shim', 1)"
```

```console runnable
$ psql -tA -F '|' -c "select id, name, coalesce(note, 'nothing was stamped') as note from tg_items where id = 11"
11|shim|nothing was stamped
```

The trigger was enabled and did not fire. The session role was set to `replica`,
which is what a logical replication apply worker runs as, and in that role only
triggers marked `A` or `R` fire. This is how a replica avoids running the same
trigger twice: once on the publisher where the row was written and once on the
subscriber where it arrived. The module on [[replication]] is where that
matters.

```console runnable
$ psql -c "alter table tg_items enable always trigger tg_a_stamp"
ALTER TABLE
```

```console runnable
$ psql -tA -F '|' -c "select tgname, tgenabled from pg_trigger where tgrelid = 'tg_items'::regclass and not tgisinternal"
tg_a_stamp|A
```

`A` means always.

```console runnable
$ psql -q -X -c "set session_replication_role = replica" -c "insert into tg_items (id, name, qty) values (12, 'shim', 1)"
```

```console runnable
$ psql -tA -F '|' -c "select id, name, note from tg_items where id = 12"
12|SHIM|stamped by tg_a_stamp
```

And now it fires in both roles. The four values are therefore `O` for origin,
which is the default, `D` for disabled, `R` for replica only, and `A` for
always, and the only one you can reach without thinking about replication is
`D`.

## The same job in MySQL

MySQL has had row triggers since version 5.0 and has only row triggers. There is
no statement level trigger of any kind, which removes half of the previous
lesson's material and all of the next one's.

```console runnable
$ cat m1.sql
delimiter $$
create trigger tg_before_ins before insert on tg_items for each row
begin
  set new.name = upper(new.name);
  set new.note = concat('stamped by ', 'tg_before_ins');
end$$
create trigger tg_after_ins after insert on tg_items for each row
begin
  insert into tg_audit (fired, op, old_id, new_id) values ('tg_after_ins', 'INSERT', null, new.id);
end$$
delimiter ;
```

Two differences are visible in the text before anything runs. The body needs a
client directive changing the statement separator, because the semicolons inside
it would otherwise end the statement at the first one, and the assignments use
`set new.name` rather than an assignment operator, because `new` is a row of the
statement rather than a record variable.

```console runnable
$ mysql learner < m1.sql; echo "exit $?"
exit 0
```

```console runnable
$ mysql learner -NB -e "select trigger_name, event_manipulation, action_timing, action_orientation, action_order from information_schema.triggers where event_object_schema = 'learner' and event_object_table = 'tg_items' order by action_timing, action_order"
tg_before_ins	INSERT	BEFORE	ROW	1
tg_after_ins	INSERT	AFTER	ROW	1
```

The listing is the same standard view Postgres has, with one extra column that
Postgres leaves empty. `action_order` is the firing order within a timing and an
event, and it is a number rather than a name, which is the first real difference
in behaviour.

```console runnable
$ mysql learner -e "insert into tg_items (id, name, qty) values (4, 'screw', 40); select id, name, qty, note from tg_items where id = 4;"
id	name	qty	note
4	SCREW	40	stamped by tg_before_ins
```

The BEFORE trigger changed the row exactly as the Postgres one did, with no
return value anywhere in the body, because a MySQL trigger returns nothing at
all. Assigning to `new` is the whole mechanism, and that is also why a MySQL
BEFORE trigger cannot cancel a row by returning null: there is nothing to return.

```console runnable
$ mysql learner -e "select seq, fired, op, new_id from tg_audit"
seq	fired	op	new_id
1	tg_after_ins	INSERT	4
```

The AFTER trigger wrote its audit row.

Cancelling a row is done by raising an error, which is the thing the Postgres
section recommended doing anyway.

```console runnable
$ cat m2.sql
delimiter $$
create trigger tg_check before update on tg_items for each row
begin
  if new.qty < 0 then
    signal sqlstate '45000' set message_text = 'the quantity may not go below zero';
  end if;
end$$
delimiter ;
```

```console runnable
$ mysql learner < m2.sql; echo "exit $?"
exit 0
```

```console runnable
$ mysql learner -e "update tg_items set qty = -1 where id = 4"; echo "exit $?"
ERROR 1644 (45000) at line 1: the quantity may not go below zero
exit 1
```

```console runnable
$ mysql learner -e "select id, qty from tg_items where id = 4"
id	qty
4	40
```

The row is unchanged and the client got an error with a state of its own. The
state `45000` is the one the standard reserves for a user defined exception,
`1644` is the MySQL error number every such signal gets, and the message is
whatever the body set. This is strictly better than the silent null return, and
it is the only mechanism MySQL offers.

The firing order is set rather than sorted.

```console runnable
$ cat m3.sql
delimiter $$
create trigger tg_second after insert on tg_items for each row follows tg_after_ins
begin
  insert into tg_audit (fired, op, old_id, new_id) values ('tg_second', 'INSERT', null, new.id);
end$$
delimiter ;
```

```console runnable
$ mysql learner < m3.sql; echo "exit $?"
exit 0
```

```console runnable
$ mysql learner -NB -e "select trigger_name, action_order from information_schema.triggers where event_object_schema = 'learner' and event_object_table = 'tg_items' and action_timing = 'AFTER' order by action_order"
tg_after_ins	1
tg_second	2
```

The clause `follows` places the new trigger after a named one, and there is a
`precedes` for the other direction. Before MySQL 5.7 there could only be one
trigger per timing and event per table, so the clause is recent and a great deal
of older MySQL code is written around the restriction.

```console runnable
$ mysql learner -e "insert into tg_items (id, name, qty) values (5, 'nail', 1); select fired, new_id from tg_audit order by seq;"
fired	new_id
tg_after_ins	4
tg_after_ins	5
tg_second	5
```

Both fired, in the order the clause set.

```console runnable
$ mysql learner -e "create trigger tg_stmt after insert on tg_items for each statement begin insert into tg_audit (fired) values ('x'); end"; echo "exit $?"
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'statement begin insert into tg_audit (fired) values ('x')' at line 1
exit 1
```

The statement level is refused at the parser, since there is no such thing to
parse.

```console runnable
$ mysql learner -NB -e "select count(*) as triggers_shipped_with_the_server from information_schema.triggers where trigger_schema in ('mysql', 'sys', 'performance_schema')"
2
```

And the server's own schemas hold two triggers, against the seventeen functions
and twelve foreign key pairs Postgres uses internally, because MySQL enforces
foreign keys inside the storage engine rather than with triggers.

## The same job in SQLite

SQLite has triggers, and they are closer to the Postgres ones than to the MySQL
ones in syntax and closer to neither in what the body may contain.

```console runnable
$ cat s1.sql
create table tg_items (id integer primary key, name text not null, qty integer not null default 0, note text);
insert into tg_items (id, name, qty) values (1, 'bolt', 10), (2, 'nut', 25), (3, 'washer', 5);
create table tg_audit (seq integer primary key autoincrement, fired text, op text, old_id integer, new_id integer);
create trigger tg_after_ins after insert on tg_items for each row
begin
  insert into tg_audit (fired, op, old_id, new_id) values ('tg_after_ins', 'INSERT', null, new.id);
end;
create trigger tg_guard before update of qty on tg_items for each row when new.qty < 0
begin
  select raise(abort, 'the quantity may not go below zero');
end;
```

```console runnable
$ sqlite3 tr.db < s1.sql; echo "exit $?"
exit 0
```

The body is a list of statements between `begin` and `end`, with no function
anywhere, because SQLite has no procedural language and nowhere to put one. The
trigger is the body. That is why the second one has to express its condition in
a `when` clause rather than in an `if`, and why it raises its error with a
function call inside a `select` rather than with a statement.

```console runnable
$ sqlite3 -table tr.db "select type, name, tbl_name from sqlite_master where type = 'trigger' order by name"
+---------+--------------+----------+
|  type   |     name     | tbl_name |
+---------+--------------+----------+
| trigger | tg_after_ins | tg_items |
| trigger | tg_guard     | tg_items |
+---------+--------------+----------+
```

Triggers live in the same table of definitions as everything else in the file,
which is the SQLite way of saying they are part of the schema rather than part
of the server.

```console runnable
$ sqlite3 tr.db "insert into tg_items (id, name, qty) values (4, 'screw', 40);"
```

```console runnable
$ sqlite3 -table tr.db "select seq, fired, op, new_id from tg_audit"
+-----+--------------+--------+--------+
| seq |    fired     |   op   | new_id |
+-----+--------------+--------+--------+
| 1   | tg_after_ins | INSERT | 4      |
+-----+--------------+--------+--------+
```

The AFTER trigger wrote its audit row, exactly as in the other two engines.

```console runnable
$ sqlite3 tr.db "update tg_items set qty = -1 where id = 4"; echo "exit $?"
Error: stepping, the quantity may not go below zero (19)
exit 19
```

```console runnable
$ sqlite3 -table tr.db "select id, qty from tg_items where id = 4"
+----+-----+
| id | qty |
+----+-----+
| 4  | 40  |
+----+-----+
```

And the BEFORE trigger refused the update. The abort form of `raise` rolls back
whatever the current statement did and reports the message, and the status
nineteen is the constraint violation code, which is the same one a failed check
constraint gives, so an application cannot tell the two apart from the status
alone.

```console runnable
$ sqlite3 tr.db "create trigger tg_stmt after insert on tg_items for each statement begin select 1; end"; echo "exit $?"
Error: in prepare, near "statement": syntax error
  trigger tg_stmt after insert on tg_items for each statement begin select 1; en
                                      error here ---^
exit 1
```

The statement level does not exist here either. SQLite accepts `for each row`
and refuses everything else, and the words are optional because there is nothing
else they could mean.

```console runnable
$ sqlite3 tr.db "pragma recursive_triggers"
0
```

Recursion is off by default, which is the opposite of the Postgres default and
the one place SQLite is the more cautious of the three. A trigger that writes to
its own table simply does not fire itself unless the pragma is turned on, and
turning it on is a per connection decision rather than a property of the file.

```console runnable
$ sqlite3 tr.db "select count(*) as functions_naming_a_trigger from pragma_function_list where name like '%trigger%'"
0
```

And there is no function in the build whose name mentions a trigger, because
there is nothing for one to inspect: a trigger here is a row in the schema table
and a body the parser reads, not an object with a catalogue of its own.

## What to remember

A trigger function takes no arguments, returns `trigger`, and cannot be called any other way, because the compiler cannot decide what its row variables mean without a table to attach it to.

The return value of a BEFORE row trigger is the row that gets written, so returning a modified row changes it and returning null cancels it silently, with no error and an exit status of zero and only the command tag's row count to say so. Raise an error instead when the point is to refuse.

The return value of an AFTER row trigger is ignored entirely, and the convention of returning null from one exists only to make that visible to a reader.

NEW is the row as it will be and OLD is the row as it was, so an insert has no OLD, a delete has no NEW, and a function handling all three has to test the operation before it touches either.

Several triggers on the same table and event fire in alphabetical order of their names, each BEFORE one receiving what the last one returned, and the first null ends the chain.

A WHEN clause is evaluated before the function is called, so it is cheaper than an early return inside the body, and an UPDATE OF column list tests the columns the statement named rather than the values it changed.

A row trigger cannot be attached to a truncate, cannot be attached to a view, and cannot use the INSTEAD OF timing on a table, which means an audit table built from row triggers has no record of a truncate at all.

An audit row written by a trigger belongs to the caller's transaction and goes away with it, and it costs one function call for every row the statement touched.

A trigger that writes to its own table fires itself, the depth is readable from inside the body, and nothing but the body stops it.

The character in tgenabled is O for origin, D for disabled, R for replica and A for always, and a trigger disabled for a migration stays disabled for everybody until somebody turns it back on.

MySQL has only row triggers, assigns to NEW instead of returning it, cancels a row by raising a signal, and orders several triggers with a FOLLOWS clause rather than by name.

SQLite puts the statements in the trigger instead of in a function, refuses an update with the abort form of raise, and has recursion switched off by default.

```quiz
id: tr-q1
question: A BEFORE INSERT row trigger returns null for a row it does not like. What does the client see?
options:
  - text: The statement succeeds with a row count of zero and nothing on the error stream
    correct: true
    explain: The reading shows the tag INSERT 0 0 with an exit status of zero and no message anywhere. The row is simply not there afterwards. That silence is the reason a trigger meant to refuse a row should raise an error instead, because the only evidence left is a row count almost no application reads.
  - text: An error naming the trigger, with a non zero exit status
    why: Nothing was raised. The statement reported success, which is exactly what makes this behaviour dangerous.
  - text: A warning on the error stream and the row written anyway
    why: There was no warning and the row was not written. The count afterwards is zero.
  - text: The row is written with its columns set to null
    why: Returning null from a BEFORE row trigger drops the row entirely rather than nulling it. The count of rows with that key is zero.
```

```quiz
id: tr-q2
question: Why can a trigger function not be called with a plain select?
options:
  - text: The refusal comes from the compiler, which cannot decide what the row variables mean without a table
    correct: true
    explain: The message says trigger functions can only be called as triggers and the context line says it was raised during compilation of the function, before any statement of the body ran. The declared result type is trigger precisely because the real row type depends on the table it is attached to and is not known when the function is written.
  - text: Because it takes no arguments, and a call with no arguments is ambiguous
    why: The catalogue row shows zero arguments and that is not the problem. Plenty of ordinary functions take none.
  - text: Because the server revokes execute on it from everybody when it is created
    why: The refusal is not a permission error. It names the compilation of the function.
  - text: Because only the trigger manager holds the privilege to call it
    why: There is no such privilege. The restriction is in the language, not in the access list.
```

```quiz
id: tr-q3
question: Three row triggers are attached to the same table and event, named tg_m_charlie, tg_m_alpha and tg_m_bravo, created in that order. In what order do they fire?
options:
  - text: alpha, then bravo, then charlie, because the firing order is alphabetical by trigger name
    correct: true
    explain: The notices come back in name order regardless of when each one was created. This is why production trigger names so often begin with a number, since a pair called 10_normalise and 20_audit keeps its order when somebody adds 15_something between them and a pair named after what they do does not.
  - text: charlie, then alpha, then bravo, in creation order
    why: Creation order has no effect. The reading created charlie first and it fired last.
  - text: In oid order, which usually matches creation order
    why: The oid is not consulted. The name is.
  - text: In an order the server chooses, which is not defined
    why: It is defined and it is the name. The same insert gives the same order every time.
```

```quiz
id: tr-q4
question: An AFTER UPDATE OF qty trigger is attached to a table, and a statement runs that sets name to its own value. What happens?
options:
  - text: Nothing, because the trigger fires only for statements that name that column
    correct: true
    explain: The reading shows no notice at all from that update. The test is about the columns the statement names, not the values it changes, so an update setting qty to the value it already had would have fired it. This is the cheapest way of keeping an expensive trigger off the statements it has nothing to say about.
  - text: It fires, because the row was rewritten even though no value changed
    why: The column list is checked before the trigger is considered, and that statement did not mention the column.
  - text: It fires, because an UPDATE OF list only restricts BEFORE triggers
    why: The restriction applies to either timing. The trigger in the reading is an AFTER one and it did not fire.
  - text: The statement is refused, because the column list did not match
    why: Nothing is refused. The update succeeded and the trigger simply did not run.
```

```quiz
id: tr-q5
question: Which of these three statements is accepted?
options:
  - text: None of them, since a row trigger cannot be attached to a truncate, cannot be attached to a view, and cannot use the INSTEAD OF timing on a table
    correct: true
    explain: All three are refused, each with a message of its own. Truncate does not visit rows at all, a view has no rows of its own for a row trigger to attach to, and a table cannot have its row operations replaced. Together they are the whole shape of the restriction.
  - text: The truncate one, because truncate is a statement that touches every row
    why: It is refused in as many words. Truncate replaces the files under the table rather than visiting rows.
  - text: The view one, because a view presents rows like a table does
    why: It is refused with a detail line saying views cannot have row level BEFORE or AFTER triggers.
  - text: The INSTEAD OF one, because a table is the normal place for a trigger
    why: It is refused with a detail line saying tables cannot have INSTEAD OF triggers.
```

```quiz
id: tr-q6
question: An audit table is maintained by an AFTER row trigger. A truncate then empties the audited table. What is in the audit table afterwards?
options:
  - text: Exactly what was in it before, because truncate fires no row triggers at all
    correct: true
    explain: The reading shows three audit rows before the truncate and three after it, with the audited table empty. Everything went without a single trigger call. An audit table built from row triggers is therefore a record of what happened to the table one row at a time and not a record of what happened to the table.
  - text: One extra row recording the truncate
    why: No trigger ran, so nothing was written. The count is unchanged.
  - text: One extra row for every row the truncate removed
    why: Truncate does not visit rows, which is why it is fast. There is nothing for a row trigger to be called with.
  - text: Nothing, because the audit table is truncated with it
    why: Only the named table was truncated. The audit rows are still there.
```

```quiz
id: tr-q7
question: An AFTER INSERT trigger on a table inserts another row into the same table when a condition holds. What does one insert produce?
options:
  - text: The trigger fires itself, reporting an increasing depth, until the condition stops holding
    correct: true
    explain: The reading shows four notices at depths one to four from a single insert, and four rows in the table afterwards. Nothing turns this off, and the function that reports the depth is the usual way to write a body that must behave differently on a nested call. A body that recurses with no condition that eventually fails ends in a stack depth error naming the limit rather than the trigger.
  - text: One call, because a trigger is not re entered while it is running
    why: It is re entered. The depth reading counts four separate calls.
  - text: One call, because recursion is off by default and has to be turned on
    why: That is the SQLite default rather than the Postgres one. Here it is on and there is no setting for it.
  - text: An error, because a trigger may not write to its own table
    why: It may, and it did. The table holds four rows afterwards.
```

```quiz
id: tr-q8
question: A session sets session_replication_role to replica and inserts a row. A trigger on that table is enabled and does not fire. Why?
options:
  - text: Its tgenabled is O, which means it fires only for the origin role
    correct: true
    explain: The four values are O for origin, which is the default, D for disabled, R for replica only and A for always. In the replica role only A and R fire, which is how a subscriber avoids running the same trigger twice, once where the row was written and once where it arrived. Enabling the trigger always changes the character to A and it then fires in both roles.
  - text: Because the replica role disables every trigger on every table
    why: Not every one. A trigger enabled always still fires, as the last reading shows.
  - text: Because the role may only be set by the replication worker
    why: Any session that may set it gets the same behaviour. The reading set it from an ordinary client.
  - text: Because the trigger was disabled by the earlier ALTER TABLE and never re enabled
    why: The catalogue reading just before it shows the character O rather than D. It was enabled.
```

```quiz
id: tr-q9
question: How does a MySQL BEFORE trigger refuse a row, and how does a SQLite one?
options:
  - text: MySQL raises a signal with a state of its own and SQLite calls raise with the abort form, since neither has a return value to withhold
    correct: true
    explain: The MySQL body signals SQLSTATE 45000 and the client gets error 1644 with the body's own message. The SQLite body calls raise abort inside a select and the client gets status nineteen, which is the constraint violation code a failed check constraint also gives. Neither engine has the Postgres mechanism of returning the row, so neither can cancel one silently.
  - text: Both return null from the trigger body, exactly as Postgres does
    why: Neither has a return value in a trigger at all. MySQL assigns to new and SQLite has no function to return from.
  - text: MySQL returns false and SQLite returns zero
    why: There is nothing to return in either. Both raise an error instead.
  - text: Both refuse the row by leaving new unassigned
    why: Leaving new alone writes the row as it arrived. The refusal in both engines is an error raised by the body.
```

```task
id: p-tr-catalogue
title: "What a trigger is, and what the catalogue records"
folder: /home/learner/lab/tr-catalogue
timeout: 300
setup: |
  mkdir -p /home/learner/lab/tr-catalogue
  rm -f /home/learner/lab/tr-catalogue/server.txt /home/learner/lab/tr-catalogue/attach.txt /home/learner/lab/tr-catalogue/refuse.txt /home/learner/lab/tr-catalogue/order.txt
goal: |
  Build a table `ta_items` of two rows and a view `ta_view` over it, keep
  every function body in a file so it can be read before it is created, name
  everything with a `ta_` prefix, and drop anything left from an earlier run.
  Write four files.

  1. `server.txt` -- a label line, then the tally of the server's own trigger
     returning functions by language within `pg_catalog`, then a label line and
     the names of the ones that do not belong to foreign keys, then a label line
     and the count of the ones that do, then a label line and the name and type
     of every column of `pg_trigger`.
  2. `attach.txt` -- a label line and the catalogue row of your trigger function
     giving its name and result type and kind and argument count, then a label
     line and the refusal a direct call gives with its exit status, then a label
     line and the catalogue row of the trigger giving its name and type and
     enabled character and internal flag and argument count, then a label line
     and the seven bits of that type column read one at a time, then a label line
     and the definition read back, then a label line and the same facts through
     the standard view.
  3. `refuse.txt` -- a label line and three refusals with their exit statuses,
     which are a row trigger on a truncate and a row trigger on a view and the
     INSTEAD OF timing on a table.
  4. `order.txt` -- a label line and the notices three row triggers raise for one
     insert when they were created in an order that is not their name order, then
     a label line and the catalogue listing in name order, then a label line and
     the notices a fourth trigger with a condition produces for a row that does
     not meet it, then a label line and the same for a row that does, then a
     label line and that trigger's definition read back.
hints:
  - 'Name the three ordering triggers so that their names and their creation order disagree, or the reading proves nothing.'
  - 'A block that only raises notices is cleanest captured with psql -q, which drops the command tag and leaves the notice.'
  - 'Notices arrive on the error stream, so the redirection has to open the file first and then point the error stream at it.'
  - 'Decode the type column with a bitwise and against one, two, four, eight, sixteen, thirty two and sixty four rather than by memorising a table.'
solution: |
  cd /home/learner/lab/tr-catalogue
  rm -f server.txt attach.txt refuse.txt order.txt
  psql -tAc "select 'drop function if exists ' || p.oid::regprocedure || ' cascade;' from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname like 'ta#_%' escape '#'" > tadrop.sql
  psql -q -f tadrop.sql 2>/dev/null
  psql -q -c "drop view if exists ta_view cascade" 2>/dev/null
  psql -q -c "drop table if exists ta_items cascade" 2>/dev/null
  psql -q -c "create table ta_items (id int primary key, name text not null, qty int not null default 0, note text)"
  psql -q -c "insert into ta_items (id, name, qty) values (1, 'bolt', 10), (2, 'nut', 25)"
  psql -q -c "create view ta_view as select id, name from ta_items"
  echo "trigger returning functions in the catalogue, by language:" > server.txt
  psql -tA -F '|' -c "select l.lanname, count(*) from pg_proc p join pg_language l on l.oid = p.prolang where p.prorettype = 'trigger'::regtype and p.pronamespace = 'pg_catalog'::regnamespace group by 1 order by 1" >> server.txt
  echo "the ones not belonging to foreign keys:" >> server.txt
  psql -tAc "select proname from pg_proc where prorettype = 'trigger'::regtype and pronamespace = 'pg_catalog'::regnamespace and proname not like 'RI#_%' escape '#' order by 1" >> server.txt
  echo "and the ones that do:" >> server.txt
  psql -tAc "select count(*) from pg_proc where prorettype = 'trigger'::regtype and pronamespace = 'pg_catalog'::regnamespace and proname like 'RI#_%' escape '#'" >> server.txt
  echo "the columns of the catalogue table:" >> server.txt
  psql -tA -F '|' -c "select attname, format_type(atttypid, atttypmod) from pg_attribute where attrelid = 'pg_trigger'::regclass and attnum > 0 and not attisdropped order by attnum" >> server.txt
  cat > a1.sql <<'A1EOF'
  create function ta_stamp() returns trigger language plpgsql as $$
  begin
    new.name := upper(new.name);
    new.note := 'stamped by ' || tg_name;
    return new;
  end;
  $$;
  A1EOF
  psql -q -f a1.sql
  echo "the catalogue row of the function:" > attach.txt
  psql -tA -F '|' -c "select proname, prorettype::regtype::text, prokind, pronargs from pg_proc where proname = 'ta_stamp'" >> attach.txt
  echo "calling it directly:" >> attach.txt
  psql -c "select ta_stamp()" >> attach.txt 2>&1
  echo "exit $?" >> attach.txt
  psql -q -c "create trigger ta_a_stamp before insert on ta_items for each row execute function ta_stamp()"
  echo "the catalogue row of the trigger:" >> attach.txt
  psql -tA -F '|' -c "select tgname, tgtype, tgenabled, tgisinternal, tgnargs from pg_trigger where tgrelid = 'ta_items'::regclass and not tgisinternal order by tgname" >> attach.txt
  echo "the type column read one bit at a time:" >> attach.txt
  psql -tA -F '|' -c "select (tgtype & 1) = 1 as for_each_row, (tgtype & 2) = 2 as before_the_event, (tgtype & 4) = 4 as on_insert, (tgtype & 8) = 8 as on_delete, (tgtype & 16) = 16 as on_update, (tgtype & 32) = 32 as on_truncate, (tgtype & 64) = 64 as instead_of from pg_trigger where tgname = 'ta_a_stamp'" >> attach.txt
  echo "the definition read back:" >> attach.txt
  psql -tAc "select pg_get_triggerdef(oid) from pg_trigger where tgname = 'ta_a_stamp'" >> attach.txt
  echo "the same facts through the standard view:" >> attach.txt
  psql -tA -F '|' -c "select trigger_name, event_manipulation, action_timing, action_orientation, action_statement from information_schema.triggers where event_object_table = 'ta_items' order by 1, 2" >> attach.txt
  echo "a row trigger on a truncate:" > refuse.txt
  psql -c "create trigger ta_tr after truncate on ta_items for each row execute function ta_stamp()" >> refuse.txt 2>&1
  echo "exit $?" >> refuse.txt
  echo "a row trigger on a view:" >> refuse.txt
  psql -c "create trigger ta_vt before insert on ta_view for each row execute function ta_stamp()" >> refuse.txt 2>&1
  echo "exit $?" >> refuse.txt
  echo "the instead of timing on a table:" >> refuse.txt
  psql -c "create trigger ta_io instead of insert on ta_items for each row execute function ta_stamp()" >> refuse.txt 2>&1
  echo "exit $?" >> refuse.txt
  psql -q -c "drop trigger ta_a_stamp on ta_items"
  cat > a2.sql <<'A2EOF'
  create function ta_mark() returns trigger language plpgsql as $$
  begin
    raise notice 'trigger % fired', tg_name;
    return new;
  end;
  $$;
  A2EOF
  psql -q -f a2.sql
  psql -q -c "create trigger ta_m_charlie before insert on ta_items for each row execute function ta_mark()"
  psql -q -c "create trigger ta_m_alpha before insert on ta_items for each row execute function ta_mark()"
  psql -q -c "create trigger ta_m_bravo before insert on ta_items for each row execute function ta_mark()"
  echo "three triggers created charlie then alpha then bravo, firing for one insert:" > order.txt
  psql -q -c "insert into ta_items (id, name, qty) values (3, 'washer', 5)" >> order.txt 2>&1
  echo "the catalogue listing in name order:" >> order.txt
  psql -tAc "select tgname from pg_trigger where tgrelid = 'ta_items'::regclass and not tgisinternal order by tgname" >> order.txt
  psql -q -c "create trigger ta_m_when before insert on ta_items for each row when (new.id > 100) execute function ta_mark()"
  echo "a fourth one with a condition, for a row that does not meet it:" >> order.txt
  psql -q -c "insert into ta_items (id, name, qty) values (4, 'screw', 40)" >> order.txt 2>&1
  echo "and for a row that does:" >> order.txt
  psql -q -c "insert into ta_items (id, name, qty) values (101, 'pin', 2)" >> order.txt 2>&1
  echo "the condition as it is stored:" >> order.txt
  psql -tAc "select pg_get_triggerdef(oid) from pg_trigger where tgname = 'ta_m_when'" >> order.txt
checks:
  - name: "What the server already has"
    run: cd /home/learner/lab/tr-catalogue && test -s server.txt && cat server.txt
    expect: |
      trigger returning functions in the catalogue, by language:
      internal|17
      the ones not belonging to foreign keys:
      suppress_redundant_updates_trigger
      trigger_in
      tsvector_update_trigger
      tsvector_update_trigger_column
      unique_key_recheck
      and the ones that do:
      12
      the columns of the catalogue table:
      oid|oid
      tgrelid|oid
      tgparentid|oid
      tgname|name
      tgfoid|oid
      tgtype|smallint
      tgenabled|"char"
      tgisinternal|boolean
      tgconstrrelid|oid
      tgconstrindid|oid
      tgconstraint|oid
      tgdeferrable|boolean
      tginitdeferred|boolean
      tgnargs|smallint
      tgattr|int2vector
      tgargs|bytea
      tgqual|pg_node_tree
      tgoldtable|name
      tgnewtable|name
  - name: "Attaching one, and what is recorded"
    run: cd /home/learner/lab/tr-catalogue && test -s attach.txt && cat attach.txt
    expect: |
      the catalogue row of the function:
      ta_stamp|trigger|f|0
      calling it directly:
      ERROR:  trigger functions can only be called as triggers
      CONTEXT:  compilation of PL/pgSQL function "ta_stamp" near line 1
      exit 1
      the catalogue row of the trigger:
      ta_a_stamp|7|O|f|0
      the type column read one bit at a time:
      t|t|t|f|f|f|f
      the definition read back:
      CREATE TRIGGER ta_a_stamp BEFORE INSERT ON public.ta_items FOR EACH ROW EXECUTE FUNCTION ta_stamp()
      the same facts through the standard view:
      ta_a_stamp|INSERT|BEFORE|ROW|EXECUTE FUNCTION ta_stamp()
  - name: "The three things a row trigger cannot be"
    run: cd /home/learner/lab/tr-catalogue && test -s refuse.txt && cat refuse.txt
    expect: |
      a row trigger on a truncate:
      ERROR:  TRUNCATE FOR EACH ROW triggers are not supported
      exit 1
      a row trigger on a view:
      ERROR:  "ta_view" is a view
      DETAIL:  Views cannot have row-level BEFORE or AFTER triggers.
      exit 1
      the instead of timing on a table:
      ERROR:  "ta_items" is a table
      DETAIL:  Tables cannot have INSTEAD OF triggers.
      exit 1
  - name: "The order they fire in, and the condition"
    run: cd /home/learner/lab/tr-catalogue && test -s order.txt && cat order.txt
    expect: |
      three triggers created charlie then alpha then bravo, firing for one insert:
      NOTICE:  trigger ta_m_alpha fired
      NOTICE:  trigger ta_m_bravo fired
      NOTICE:  trigger ta_m_charlie fired
      the catalogue listing in name order:
      ta_m_alpha
      ta_m_bravo
      ta_m_charlie
      a fourth one with a condition, for a row that does not meet it:
      NOTICE:  trigger ta_m_alpha fired
      NOTICE:  trigger ta_m_bravo fired
      NOTICE:  trigger ta_m_charlie fired
      and for a row that does:
      NOTICE:  trigger ta_m_alpha fired
      NOTICE:  trigger ta_m_bravo fired
      NOTICE:  trigger ta_m_charlie fired
      NOTICE:  trigger ta_m_when fired
      the condition as it is stored:
      CREATE TRIGGER ta_m_when BEFORE INSERT ON public.ta_items FOR EACH ROW WHEN ((new.id > 100)) EXECUTE FUNCTION ta_mark()
```

```task
id: p-tr-rows
title: "The return value, the two row variables and recursion"
folder: /home/learner/lab/tr-rows
timeout: 300
setup: |
  mkdir -p /home/learner/lab/tr-rows
  rm -f /home/learner/lab/tr-rows/change.txt /home/learner/lab/tr-rows/veto.txt /home/learner/lab/tr-rows/sides.txt /home/learner/lab/tr-rows/depth.txt
goal: |
  Build a table `tb_items` of two rows and a table `tb_tree` for the
  recursion, keep every function body in a file, name everything with a `tb_`
  prefix, and drop anything left from an earlier run. Write four files.

  1. `change.txt` -- a label line, then the command tag of an insert that a
     BEFORE trigger rewrote, then the row as it was actually stored.
  2. `veto.txt` -- a label line and the tag and exit status of an insert a second
     BEFORE trigger returned null for, with the count of rows holding that key,
     then a label line and the tag and the stored row for the same key with a
     value that trigger accepts, then a label line and the tag of an insert whose
     AFTER trigger returns null with the count of rows holding that key.
  3. `sides.txt` -- a label line and the three notices one trigger raises for an
     insert and an update and a delete, reporting the operation and what each of
     the two row variables held, then a label line and the single type column
     value behind all three events.
  4. `depth.txt` -- a label line and the notices one insert produces from an
     AFTER trigger that writes to its own table, each reporting the depth it ran
     at, then a label line and the rows it left behind, then a label line and the
     depth outside any trigger.
hints:
  - 'The second BEFORE trigger has to sort after the first by name, or it will see the row before the first one has touched it.'
  - 'A trigger that handles all three operations has to test the operation before it returns, since returning the wrong variable for a delete cancels it.'
  - 'Report the row variables through a coalesce to a word rather than letting the notice print nothing, so that the missing one is visible.'
  - 'The recursion stops when the condition in the body stops holding, so give the body a test against the key it is about to write.'
solution: |
  cd /home/learner/lab/tr-rows
  rm -f change.txt veto.txt sides.txt depth.txt
  psql -tAc "select 'drop function if exists ' || p.oid::regprocedure || ' cascade;' from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname like 'tb#_%' escape '#'" > tbdrop.sql
  psql -q -f tbdrop.sql 2>/dev/null
  psql -q -c "drop table if exists tb_items cascade" 2>/dev/null
  psql -q -c "drop table if exists tb_tree cascade" 2>/dev/null
  psql -q -c "create table tb_items (id int primary key, name text not null, qty int not null default 0, note text)"
  psql -q -c "insert into tb_items (id, name, qty) values (1, 'bolt', 10), (2, 'nut', 25)"
  psql -q -c "create table tb_tree (id int primary key, parent int)"
  cat > b1.sql <<'B1EOF'
  create function tb_stamp() returns trigger language plpgsql as $$
  begin
    new.name := upper(new.name);
    new.note := 'stamped by ' || tg_name;
    return new;
  end;
  $$;
  create function tb_veto() returns trigger language plpgsql as $$
  begin
    if new.qty < 0 then
      return null;
    end if;
    return new;
  end;
  $$;
  create function tb_after_null() returns trigger language plpgsql as $$
  begin
    return null;
  end;
  $$;
  B1EOF
  psql -q -f b1.sql
  psql -q -c "create trigger tb_a_stamp before insert on tb_items for each row execute function tb_stamp()"
  echo "the row a before trigger changed on its way in:" > change.txt
  psql -c "insert into tb_items (id, name, qty) values (3, 'washer', 5)" >> change.txt
  psql -tA -F '|' -c "select id, name, qty, note from tb_items where id = 3" >> change.txt
  psql -q -c "create trigger tb_b_veto before insert on tb_items for each row execute function tb_veto()"
  echo "a row the second trigger returned null for:" > veto.txt
  psql -c "insert into tb_items (id, name, qty) values (4, 'screw', -1)" >> veto.txt 2>&1
  echo "exit $?" >> veto.txt
  psql -tAc "select count(*) as rows_with_that_key from tb_items where id = 4" >> veto.txt
  echo "and the same key with a quantity it accepts:" >> veto.txt
  psql -c "insert into tb_items (id, name, qty) values (4, 'screw', 40)" >> veto.txt
  psql -tA -F '|' -c "select id, name, qty, note from tb_items where id = 4" >> veto.txt
  psql -q -c "create trigger tb_c_after after insert on tb_items for each row execute function tb_after_null()"
  echo "an after trigger returning null, which is ignored:" >> veto.txt
  psql -c "insert into tb_items (id, name, qty) values (5, 'nail', 1)" >> veto.txt
  psql -tAc "select count(*) as rows_with_that_key from tb_items where id = 5" >> veto.txt
  psql -q -c "drop trigger tb_a_stamp on tb_items" -c "drop trigger tb_b_veto on tb_items" -c "drop trigger tb_c_after on tb_items"
  cat > b2.sql <<'B2EOF'
  create function tb_sides() returns trigger language plpgsql as $$
  begin
    raise notice 'operation % : old is % and new is %', tg_op,
      coalesce(old.id::text, 'not there'), coalesce(new.id::text, 'not there');
    if tg_op = 'DELETE' then
      return old;
    end if;
    return new;
  end;
  $$;
  B2EOF
  psql -q -f b2.sql
  psql -q -c "create trigger tb_sides_t before insert or update or delete on tb_items for each row execute function tb_sides()"
  echo "what the two row variables hold for each of the three events:" > sides.txt
  psql -q -c "insert into tb_items (id, name, qty) values (6, 'pin', 2)" >> sides.txt 2>&1
  psql -q -c "update tb_items set qty = 99 where id = 6" >> sides.txt 2>&1
  psql -q -c "delete from tb_items where id = 6" >> sides.txt 2>&1
  echo "the one catalogue row behind all three:" >> sides.txt
  psql -tAc "select tgtype from pg_trigger where tgname = 'tb_sides_t'" >> sides.txt
  psql -q -c "drop trigger tb_sides_t on tb_items"
  cat > b3.sql <<'B3EOF'
  create function tb_grow() returns trigger language plpgsql as $$
  begin
    raise notice 'the trigger is running at depth %', pg_trigger_depth();
    if new.id < 4 then
      insert into tb_tree (id, parent) values (new.id + 1, new.id);
    end if;
    return new;
  end;
  $$;
  B3EOF
  psql -q -f b3.sql
  psql -q -c "create trigger tb_grow_t after insert on tb_tree for each row execute function tb_grow()"
  echo "one insert, and the trigger firing itself:" > depth.txt
  psql -q -c "insert into tb_tree (id, parent) values (1, null)" >> depth.txt 2>&1
  echo "the rows it left behind:" >> depth.txt
  psql -tA -F '|' -c "select id, coalesce(parent::text, 'null') as parent from tb_tree order by id" >> depth.txt
  echo "and the depth outside any trigger:" >> depth.txt
  psql -tAc "select pg_trigger_depth()" >> depth.txt
checks:
  - name: "A row the trigger rewrote"
    run: cd /home/learner/lab/tr-rows && test -s change.txt && cat change.txt
    expect: |
      the row a before trigger changed on its way in:
      INSERT 0 1
      3|WASHER|5|stamped by tb_a_stamp
  - name: "The return value that cancels, and the one that is ignored"
    run: cd /home/learner/lab/tr-rows && test -s veto.txt && cat veto.txt
    expect: |
      a row the second trigger returned null for:
      INSERT 0 0
      exit 0
      0
      and the same key with a quantity it accepts:
      INSERT 0 1
      4|SCREW|40|stamped by tb_a_stamp
      an after trigger returning null, which is ignored:
      INSERT 0 1
      1
  - name: "What OLD and NEW hold in each event"
    run: cd /home/learner/lab/tr-rows && test -s sides.txt && cat sides.txt
    expect: |
      what the two row variables hold for each of the three events:
      NOTICE:  operation INSERT : old is not there and new is 6
      NOTICE:  operation UPDATE : old is 6 and new is 6
      NOTICE:  operation DELETE : old is 6 and new is not there
      the one catalogue row behind all three:
      31
  - name: "A trigger that fires itself"
    run: cd /home/learner/lab/tr-rows && test -s depth.txt && cat depth.txt
    expect: |
      one insert, and the trigger firing itself:
      NOTICE:  the trigger is running at depth 1
      NOTICE:  the trigger is running at depth 2
      NOTICE:  the trigger is running at depth 3
      NOTICE:  the trigger is running at depth 4
      the rows it left behind:
      1|null
      2|1
      3|2
      4|3
      and the depth outside any trigger:
      0
```

```task
id: p-tr-engines
title: "An audit table, disabling and the other two engines"
folder: /home/learner/lab/tr-engines
timeout: 300
setup: |
  mkdir -p /home/learner/lab/tr-engines
  rm -f /home/learner/lab/tr-engines/audit.txt /home/learner/lab/tr-engines/enable.txt /home/learner/lab/tr-engines/mysql.txt /home/learner/lab/tr-engines/sqlite.txt
goal: |
  Build a table `tc_items` and an audit table `tc_audit` in the course
  database, the same pair in MySQL, and the same pair again in a SQLite file
  `tc.db`, naming everything with a `tc_` prefix and dropping anything left from
  an earlier run. Write four files.

  1. `audit.txt` -- a label line and one audit row for each of an insert and an
     update and a delete, giving the sequence and the trigger name and the
     operation and the timing and the level and the two keys with a word where
     one of them is missing, then a label line and the tag and exit status of a
     truncate of the audited table, then the row counts of both tables
     afterwards.
  2. `enable.txt` -- a label line and the enabled character of a new trigger,
     then a label line and the character after disabling it with the row a later
     insert left, then a label line and the row an insert leaves once it is
     enabled again, then a label line and the row an insert leaves in the replica
     role, then a label line and the character after enabling it always with the
     row an insert then leaves in that same role.
  3. `mysql.txt` -- a label line and the exit status of creating four triggers
     from one file, then a label line and what the standard view says about them
     including the column Postgres leaves empty, then a label line and the row
     the BEFORE trigger changed with the audit rows the two AFTER ones wrote,
     then a label line and the error and exit status of an update the BEFORE
     trigger refuses with the unchanged row, then a label line and the error and
     exit status of a statement level trigger.
  4. `sqlite.txt` -- a label line and the exit status of creating two triggers
     from one file, then a label line and where they are kept, then a label line
     and the audit row an insert left, then a label line and the error and exit
     status of an update the BEFORE trigger refuses with the unchanged row, then
     a label line and the error and exit status of a statement level trigger,
     then a label line and whether a trigger may fire itself.
hints:
  - 'The MySQL bodies need a client directive changing the statement separator, or the first semicolon inside one ends the statement.'
  - 'MySQL orders several triggers of the same timing and event with a clause naming another trigger rather than by name.'
  - 'SQLite has no function to refuse a row from, so the refusal has to be the abort form of raise inside a select in the body.'
  - 'The replica role readings need the setting and the insert in the same client call, since the setting belongs to the session.'
solution: |
  cd /home/learner/lab/tr-engines
  rm -f audit.txt enable.txt mysql.txt sqlite.txt
  psql -tAc "select 'drop function if exists ' || p.oid::regprocedure || ' cascade;' from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname like 'tc#_%' escape '#'" > tcdrop.sql
  psql -q -f tcdrop.sql 2>/dev/null
  psql -q -c "drop table if exists tc_audit cascade" 2>/dev/null
  psql -q -c "drop table if exists tc_items cascade" 2>/dev/null
  psql -q -c "create table tc_items (id int primary key, name text not null, qty int not null default 0, note text)"
  psql -q -c "insert into tc_items (id, name, qty) values (1, 'bolt', 10), (2, 'nut', 25)"
  psql -q -c "create table tc_audit (seq serial primary key, fired text, op text, when_part text, level_part text, old_id int, new_id int)"
  cat > c1.sql <<'C1EOF'
  create function tc_log() returns trigger language plpgsql as $$
  begin
    insert into tc_audit (fired, op, when_part, level_part, old_id, new_id)
    values (tg_name, tg_op, tg_when, tg_level, old.id, new.id);
    if tg_op = 'DELETE' then
      return old;
    end if;
    return new;
  end;
  $$;
  create function tc_stamp() returns trigger language plpgsql as $$
  begin
    new.name := upper(new.name);
    new.note := 'stamped by ' || tg_name;
    return new;
  end;
  $$;
  C1EOF
  psql -q -f c1.sql
  psql -q -c "create trigger tc_log_t after insert or update or delete on tc_items for each row execute function tc_log()"
  psql -q -c "insert into tc_items (id, name, qty) values (3, 'clip', 7)"
  psql -q -c "update tc_items set qty = 8 where id = 3"
  psql -q -c "delete from tc_items where id = 3"
  echo "one row in the audit table for each of the three operations:" > audit.txt
  psql -tA -F '|' -c "select seq, fired, op, when_part, level_part, coalesce(old_id::text, 'null') as old_id, coalesce(new_id::text, 'null') as new_id from tc_audit order by seq" >> audit.txt
  echo "what a truncate of the audited table does to it:" >> audit.txt
  psql -c "truncate tc_items cascade" >> audit.txt 2>&1
  echo "exit $?" >> audit.txt
  psql -tA -F '|' -c "select (select count(*) from tc_items) as rows_in_the_table, (select count(*) from tc_audit) as rows_in_the_audit" >> audit.txt
  psql -q -c "drop trigger tc_log_t on tc_items"
  psql -q -c "insert into tc_items (id, name, qty) values (1, 'bolt', 10), (2, 'nut', 25)"
  psql -q -c "create trigger tc_a_stamp before insert on tc_items for each row execute function tc_stamp()"
  echo "the state a new trigger is in:" > enable.txt
  psql -tA -F '|' -c "select tgname, tgenabled from pg_trigger where tgrelid = 'tc_items'::regclass and not tgisinternal" >> enable.txt
  psql -q -c "alter table tc_items disable trigger tc_a_stamp"
  echo "after disabling it, with the row a later insert left:" >> enable.txt
  psql -tA -F '|' -c "select tgname, tgenabled from pg_trigger where tgrelid = 'tc_items'::regclass and not tgisinternal" >> enable.txt
  psql -q -c "insert into tc_items (id, name, qty) values (4, 'shim', 1)"
  psql -tA -F '|' -c "select id, name, coalesce(note, 'nothing was stamped') as note from tc_items where id = 4" >> enable.txt
  psql -q -c "alter table tc_items enable trigger tc_a_stamp"
  echo "after enabling it again:" >> enable.txt
  psql -q -c "insert into tc_items (id, name, qty) values (5, 'shim', 1)"
  psql -tA -F '|' -c "select id, name, note from tc_items where id = 5" >> enable.txt
  echo "the same insert in the replica role:" >> enable.txt
  psql -q -X -c "set session_replication_role = replica" -c "insert into tc_items (id, name, qty) values (6, 'shim', 1)"
  psql -tA -F '|' -c "select id, name, coalesce(note, 'nothing was stamped') as note from tc_items where id = 6" >> enable.txt
  psql -q -c "alter table tc_items enable always trigger tc_a_stamp"
  echo "and the same thing once the trigger is enabled always:" >> enable.txt
  psql -tA -F '|' -c "select tgname, tgenabled from pg_trigger where tgrelid = 'tc_items'::regclass and not tgisinternal" >> enable.txt
  psql -q -X -c "set session_replication_role = replica" -c "insert into tc_items (id, name, qty) values (7, 'shim', 1)"
  psql -tA -F '|' -c "select id, name, note from tc_items where id = 7" >> enable.txt
  mysql learner -e "drop trigger if exists tc_before_ins; drop trigger if exists tc_after_ins; drop trigger if exists tc_second; drop trigger if exists tc_check; drop table if exists tc_items; drop table if exists tc_audit;" 2>/dev/null
  mysql learner -e "create table tc_items (id int primary key, name varchar(40) not null, qty int not null default 0, note varchar(60)); insert into tc_items (id, name, qty) values (1, 'bolt', 10), (2, 'nut', 25); create table tc_audit (seq int auto_increment primary key, fired varchar(40), op varchar(10), new_id int);"
  cat > my1.sql <<'MY1EOF'
  delimiter $$
  create trigger tc_before_ins before insert on tc_items for each row
  begin
    set new.name = upper(new.name);
    set new.note = concat('stamped by ', 'tc_before_ins');
  end$$
  create trigger tc_after_ins after insert on tc_items for each row
  begin
    insert into tc_audit (fired, op, new_id) values ('tc_after_ins', 'INSERT', new.id);
  end$$
  create trigger tc_check before update on tc_items for each row
  begin
    if new.qty < 0 then
      signal sqlstate '45000' set message_text = 'the quantity may not go below zero';
    end if;
  end$$
  create trigger tc_second after insert on tc_items for each row follows tc_after_ins
  begin
    insert into tc_audit (fired, op, new_id) values ('tc_second', 'INSERT', new.id);
  end$$
  delimiter ;
  MY1EOF
  echo "four triggers created in one file:" > mysql.txt
  mysql learner < my1.sql >> mysql.txt 2>&1
  echo "exit $?" >> mysql.txt
  echo "what the standard view says about them:" >> mysql.txt
  mysql learner -NB -e "select trigger_name, event_manipulation, action_timing, action_orientation, action_order from information_schema.triggers where event_object_schema = 'learner' and event_object_table = 'tc_items' order by action_timing, action_order" >> mysql.txt
  echo "the row the before trigger changed, and the audit rows the two after ones wrote:" >> mysql.txt
  mysql learner -e "insert into tc_items (id, name, qty) values (3, 'washer', 5); select id, name, qty, note from tc_items where id = 3;" >> mysql.txt
  mysql learner -e "select seq, fired, op, new_id from tc_audit order by seq" >> mysql.txt
  echo "an update the before trigger refuses:" >> mysql.txt
  mysql learner -e "update tc_items set qty = -1 where id = 3" >> mysql.txt 2>&1
  echo "exit $?" >> mysql.txt
  mysql learner -e "select id, qty from tc_items where id = 3" >> mysql.txt
  echo "a statement level trigger:" >> mysql.txt
  mysql learner -e "create trigger tc_stmt after insert on tc_items for each statement begin insert into tc_audit (fired) values ('x'); end" >> mysql.txt 2>&1
  echo "exit $?" >> mysql.txt
  rm -f tc.db
  cat > sq1.sql <<'SQ1EOF'
  create table tc_items (id integer primary key, name text not null, qty integer not null default 0, note text);
  insert into tc_items (id, name, qty) values (1, 'bolt', 10), (2, 'nut', 25);
  create table tc_audit (seq integer primary key autoincrement, fired text, op text, new_id integer);
  create trigger tc_after_ins after insert on tc_items for each row
  begin
    insert into tc_audit (fired, op, new_id) values ('tc_after_ins', 'INSERT', new.id);
  end;
  create trigger tc_guard before update of qty on tc_items for each row when new.qty < 0
  begin
    select raise(abort, 'the quantity may not go below zero');
  end;
  SQ1EOF
  echo "two triggers created in one file:" > sqlite.txt
  sqlite3 tc.db < sq1.sql >> sqlite.txt 2>&1
  echo "exit $?" >> sqlite.txt
  echo "where they are kept:" >> sqlite.txt
  sqlite3 -table tc.db "select type, name, tbl_name from sqlite_master where type = 'trigger' order by name" >> sqlite.txt
  echo "the audit row an insert left:" >> sqlite.txt
  sqlite3 tc.db "insert into tc_items (id, name, qty) values (3, 'washer', 5);"
  sqlite3 -table tc.db "select seq, fired, op, new_id from tc_audit" >> sqlite.txt
  echo "an update the before trigger refuses:" >> sqlite.txt
  sqlite3 tc.db "update tc_items set qty = -1 where id = 3" >> sqlite.txt 2>&1
  echo "exit $?" >> sqlite.txt
  sqlite3 -table tc.db "select id, qty from tc_items where id = 3" >> sqlite.txt
  echo "a statement level trigger:" >> sqlite.txt
  sqlite3 tc.db "create trigger tc_stmt after insert on tc_items for each statement begin select 1; end" >> sqlite.txt 2>&1
  echo "exit $?" >> sqlite.txt
  echo "and whether a trigger may fire itself:" >> sqlite.txt
  sqlite3 tc.db "pragma recursive_triggers" >> sqlite.txt
checks:
  - name: "One audit row per row, and none for a truncate"
    run: cd /home/learner/lab/tr-engines && test -s audit.txt && cat audit.txt
    expect: |
      one row in the audit table for each of the three operations:
      1|tc_log_t|INSERT|AFTER|ROW|null|3
      2|tc_log_t|UPDATE|AFTER|ROW|3|3
      3|tc_log_t|DELETE|AFTER|ROW|3|null
      what a truncate of the audited table does to it:
      TRUNCATE TABLE
      exit 0
      0|3
  - name: "The four states a trigger can be in"
    run: cd /home/learner/lab/tr-engines && test -s enable.txt && cat enable.txt
    expect: |
      the state a new trigger is in:
      tc_a_stamp|O
      after disabling it, with the row a later insert left:
      tc_a_stamp|D
      4|shim|nothing was stamped
      after enabling it again:
      5|SHIM|stamped by tc_a_stamp
      the same insert in the replica role:
      6|shim|nothing was stamped
      and the same thing once the trigger is enabled always:
      tc_a_stamp|A
      7|SHIM|stamped by tc_a_stamp
  - name: "The same job in MySQL"
    run: cd /home/learner/lab/tr-engines && test -s mysql.txt && cat mysql.txt
    expect: |
      four triggers created in one file:
      exit 0
      what the standard view says about them:
      tc_before_ins	INSERT	BEFORE	ROW	1
      tc_check	UPDATE	BEFORE	ROW	1
      tc_after_ins	INSERT	AFTER	ROW	1
      tc_second	INSERT	AFTER	ROW	2
      the row the before trigger changed, and the audit rows the two after ones wrote:
      id	name	qty	note
      3	WASHER	5	stamped by tc_before_ins
      seq	fired	op	new_id
      1	tc_after_ins	INSERT	3
      2	tc_second	INSERT	3
      an update the before trigger refuses:
      ERROR 1644 (45000) at line 1: the quantity may not go below zero
      exit 1
      id	qty
      3	5
      a statement level trigger:
      ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'statement begin insert into tc_audit (fired) values ('x')' at line 1
      exit 1
  - name: "The same job in SQLite"
    run: cd /home/learner/lab/tr-engines && test -s sqlite.txt && cat sqlite.txt
    expect: |
      two triggers created in one file:
      exit 0
      where they are kept:
      +---------+--------------+----------+
      |  type   |     name     | tbl_name |
      +---------+--------------+----------+
      | trigger | tc_after_ins | tc_items |
      | trigger | tc_guard     | tc_items |
      +---------+--------------+----------+
      the audit row an insert left:
      +-----+--------------+--------+--------+
      | seq |    fired     |   op   | new_id |
      +-----+--------------+--------+--------+
      | 1   | tc_after_ins | INSERT | 3      |
      +-----+--------------+--------+--------+
      an update the before trigger refuses:
      Error: stepping, the quantity may not go below zero (19)
      exit 19
      +----+-----+
      | id | qty |
      +----+-----+
      | 3  | 5   |
      +----+-----+
      a statement level trigger:
      Error: in prepare, near "statement": syntax error
        trigger tc_stmt after insert on tc_items for each statement begin select 1; en
                                            error here ---^
      exit 1
      and whether a trigger may fire itself:
      0
```
