---
id: when-not-to-use-a-trigger
title: "When not to use a trigger"
summary: "Measure what a trigger costs a write, a migration and a debugging session, and read the declaration that replaces it."
minutes: 45
objectives:
  - "Measure the cost a row trigger adds to a write in time, in WAL and in function calls"
  - "Find the one place the server reports a trigger's cost in a plan"
  - "Replace a trigger with a generated column, a default, an exclusion constraint or a cascade"
  - "Read the three ways a trigger breaks a migration, including a restore that fires it"
  - "Name the three jobs that are still worth a trigger, and say why"
---

The five lessons before this one built every shape of trigger the server has.
This one is about the decision, which is a different skill, because a trigger is
the only feature in the language that runs code nobody wrote at the call site.
The statement says nothing about it. The application's test suite does not know
it is there. The migration script that drops a column does not know either, and
that is the part that costs money.

So this lesson measures. Every claim here is a reading rather than an opinion:
what the trigger adds to a write in time and in WAL, how many function calls it
makes, where the server admits that cost, what the statement stops telling you
once the trigger is attached, what it does to three kinds of schema change, and
what the declarative feature that would have done the same job looks like
instead. The honest closing section is the three jobs that are still worth a
trigger.

The lab is the course database with an audited table and an unaudited one of the
same shape, a table whose total is computed by a trigger and one whose total is a
generated column, a stamped pair, a booking table with an exclusion constraint, a
parent and child joined by a cascading foreign key, a sales table with a summary
view, three identical tables for the three migration readings, and a source table
for the dump. Every function body is in a file under the home directory so it can
be read before it is created. The course MySQL server and a SQLite file are here
for the two comparisons, which this time disagree with each other about the one
thing that matters.

## What it costs on every write

The cheapest trigger to reason about is the audit trigger from earlier in the
module, because what it does is exactly one insert per row.

```console runnable
$ cat audit.sql
create function wt_audit() returns trigger language plpgsql as $$
begin
  insert into wt_log (aud_id, note) values (new.id, 'row ' || new.id);
  return null;
end;
$$;
```

```console runnable
$ psql -c "create trigger wt_at after insert on wt_aud for each row execute function wt_audit()"
CREATE TRIGGER
```

Nothing in that body is wasteful. It is three lines and one statement. Now
measure two inserts of fifty thousand rows, one into the unaudited table and one
into the audited one, in the same block so that nothing else changes between
them.

```console runnable
$ cat cost.sql
do $$
declare
  s1 timestamptz; s2 timestamptz; s3 timestamptz;
  w1 pg_lsn; w2 pg_lsn; w3 pg_lsn;
begin
  s1 := clock_timestamp();
  w1 := pg_current_wal_lsn();
  insert into wt_plain select g, g from generate_series(1, 50000) g;
  s2 := clock_timestamp();
  w2 := pg_current_wal_lsn();
  insert into wt_aud select g, g from generate_series(1, 50000) g;
  s3 := clock_timestamp();
  w3 := pg_current_wal_lsn();
  raise notice 'the audited insert is slower: %', (s3 - s2) > (s2 - s1);
  raise notice 'and more than twice as slow: %', (s3 - s2) > 2 * (s2 - s1);
  raise notice 'and more than three times as slow: %', (s3 - s2) > 3 * (s2 - s1);
  raise notice 'it wrote more WAL: %', (w3 - w2) > (w2 - w1);
  raise notice 'and more than twice as much: %', (w3 - w2) > 2 * (w2 - w1);
end
$$;
```

The block reports comparisons rather than milliseconds, because a millisecond
count is a fact about this machine on this afternoon and a comparison is a fact
about the feature. Each of these five was checked over three runs before it was
written down.

```console runnable
$ psql -q -f cost.sql 2>&1 | sed -E 's/^psql:[^ ]+ //'
NOTICE:  the audited insert is slower: t
NOTICE:  and more than twice as slow: t
NOTICE:  and more than three times as slow: t
NOTICE:  it wrote more WAL: t
NOTICE:  and more than twice as much: t
```

```console runnable
$ psql -tA -F '|' -c "select (select count(*) from wt_plain) as plain_rows, (select count(*) from wt_aud) as audited_rows, (select count(*) from wt_log) as log_rows"
50000|50000|50000
```

More than three times as slow, and more than twice the WAL. The WAL number is the
one to carry away, because it is the one that follows you: every byte of it is a
byte the archiver copies, a byte the replica receives, and a byte the backup
holds, which is the subject of the module on [[monitoring]]. The audit trigger
did not make the write slower by being badly written. It made the write slower by
being a second write.

The second cost is the function call itself, and it is worth separating from the
work the function does, because the cheapest possible trigger still pays it.

```console runnable
$ cat total.sql
create function wt_total() returns trigger language plpgsql as $$
begin
  new.total := new.qty * new.price;
  return new;
end;
$$;
```

```console runnable
$ psql -c "create trigger wt_ot before insert on wt_order for each row execute function wt_total()"
CREATE TRIGGER
```

That trigger computes one column. The same table with the same column declared as
a generated column computes it too, without a trigger and without a function.

```console runnable
$ psql -q -c "select pg_stat_reset()" -c "set track_functions = 'all'" -c "insert into wt_order (id, qty, price) select g, g, g from generate_series(1, 1000) g" -c "insert into wt_order_g (id, qty, price) select g, g, g from generate_series(1, 1000) g" > /dev/null
```

```console runnable
$ psql -tA -F '|' -c "select funcname, calls from pg_stat_user_functions where schemaname = 'public' order by 1"
wt_total|1000
```

```console runnable
$ psql -tA -F '|' -c "select (select total from wt_order where id = 7) as by_trigger, (select total from wt_order_g where id = 7) as by_generation"
49|49
```

A thousand calls against none, and the same value in both tables. One function
call per row is the floor of this feature: a trigger that does nothing at all
still calls a function once for every row the statement touched, and a statement
that touches a hundred thousand rows makes a hundred thousand calls.

The server will tell you about that, in exactly one place.

```console runnable
$ psql -tA -c "explain (analyze, timing off, costs off, buffers off) insert into wt_order (id, qty, price) select g, g, g from generate_series(2001, 2100) g" 2>&1 | grep -v "Time:"
Insert on wt_order (actual rows=0.00 loops=1)
  ->  Function Scan on generate_series g (actual rows=100.00 loops=1)
Trigger wt_ot: calls=100
```

That Trigger line is the only report of a trigger's cost the planner produces,
and it only appears under ANALYZE, because the planner cannot know in advance how
many rows the trigger will see. Learning to look for it is the whole of trigger
performance work: a statement that is slower than its plan says is a statement
with a trigger line under the plan.

One more reading before leaving the cost, because it surprises people who load
data.

```console runnable
$ psql -q -c "truncate wt_aud, wt_log" 2>/dev/null
```

```console runnable
$ psql -c "\copy (select g, g from generate_series(1, 200) g) to 'c1.csv' with (format csv)"
COPY 200
```

```console runnable
$ psql -c "\copy wt_aud from 'c1.csv' with (format csv)"
COPY 200
```

```console runnable
$ psql -tA -F '|' -c "select (select count(*) from wt_aud) as rows_loaded, (select count(*) from wt_log) as log_rows"
200|200
```

A bulk load is an insert, so the trigger fires for every row of it. There is no
path into a table that a row trigger does not see except the four from the audit
lesson, and a loader that writes two hundred thousand rows writes two hundred
thousand audit rows and makes two hundred thousand function calls while it does.

## What it hides from the statement

The cost is measurable and therefore manageable. The second class of problem is
not measurable at all, because it is about what the statement stops saying.

```console runnable
$ cat guard.sql
create function wt_guard() returns trigger language plpgsql as $$
begin
  if new.qty > 100 then
    return null;
  end if;
  return new;
end;
$$;
```

```console runnable
$ psql -c "create trigger wt_gt before insert on wt_order for each row execute function wt_guard()"
CREATE TRIGGER
```

That is a guard, and it is the shape of trigger most often written by somebody
who has just learned the feature. Watch what the two inserts look like from
outside.

```console runnable
$ psql -c "insert into wt_order (id, qty, price) values (4001, 5, 2)"
INSERT 0 1
```

```console runnable
$ psql -c "insert into wt_order (id, qty, price) values (4002, 500, 2)"; echo "exit $?"
INSERT 0 0
exit 0
```

Both exit zero, and nothing is written to the error stream. The only difference
between a row that was stored and a row that was silently thrown away is the
count in the command tag, and the count in a command tag is the one piece of
information almost no application reads. A client library that returns the row
count will hand back zero; a client that does not will report success.

```console runnable
$ psql -tA -F '|' -c "select id, qty, total from wt_order where id in (4001, 4002) order by id"
4001|5|10
```

The second row is not there. The module's first lesson met this from the other
side, as a feature. Met from the application's side it is a bug report that says
the save button does nothing on Tuesdays.

The same silence applies to what was stored.

```console runnable
$ psql -c "insert into wt_order (id, qty, price, total) values (4003, 5, 2, 99) returning id, total"
  id  | total 
------+-------
 4003 |    10
(1 row)

INSERT 0 1
```

The client sent ninety nine and the database holds ten. That is the total trigger
doing its job, and it is correct, and it also means a test that writes a row and
asserts what it wrote will fail for a reason that is nowhere in the test. A
trigger that rewrites rows makes the statement a request rather than a
description.

When a trigger does raise, the message names something the client never called.

```console runnable
$ cat boom.sql
create function wt_boom() returns trigger language plpgsql as $$
begin
  if new.qty < 0 then
    raise exception 'a quantity of % makes no sense', new.qty;
  end if;
  return new;
end;
$$;
```

```console runnable
$ psql -c "create trigger wt_bt before insert on wt_order for each row execute function wt_boom()"
CREATE TRIGGER
```

```console runnable
$ psql -c "insert into wt_order (id, qty, price) values (4004, -1, 2)"; echo "exit $?"
ERROR:  a quantity of -1 makes no sense
CONTEXT:  PL/pgSQL function wt_boom() line 4 at RAISE
exit 1
```

The context line is the only clue, and it names a function the application has
never heard of. This is the right behaviour, and it is also why the first hour of
debugging goes to the application code: nothing in the statement, the client
library, or the application's own schema file mentions this function.

Which brings up the practical question of how you find out what is attached to a
table before you touch it.

```console runnable
$ psql -tA -F '|' -c "select tgname, tgenabled, tgtype from pg_trigger where tgrelid = 'wt_order'::regclass and not tgisinternal order by tgname"
wt_bt|O|7
wt_gt|O|7
wt_ot|O|7
```

```console runnable
$ psql -q -c "alter table wt_order disable trigger wt_gt"
```

```console runnable
$ psql -c "\d wt_order" | sed -n '/riggers/,$p'
Triggers:
    wt_bt BEFORE INSERT ON wt_order FOR EACH ROW EXECUTE FUNCTION wt_boom()
    wt_ot BEFORE INSERT ON wt_order FOR EACH ROW EXECUTE FUNCTION wt_total()
Disabled user triggers:
    wt_gt BEFORE INSERT ON wt_order FOR EACH ROW EXECUTE FUNCTION wt_guard()
```

```console runnable
$ psql -q -c "alter table wt_order enable trigger wt_gt"
```

Three triggers on one table, all of them BEFORE INSERT FOR EACH ROW, so they fire
in name order and the first one that returns null ends the row. Reading that list
is the first thing to do before changing anything about a table, and the table
description is the cheapest way to get it, because it has a second heading for
the ones that are turned off. A trigger that somebody disabled for a migration
last year appears under that heading and nowhere else.

## The alternative is usually a declaration

Most triggers in most schemas are doing a job the language has a declaration for.
The declaration is faster, it is visible in the table definition, it survives a
restore, and it cannot be disabled by accident. Here are four of them, measured
against the trigger they replace.

A computed column is a generated column.

```console runnable
$ psql -tA -F '|' -c "select attname, attgenerated, pg_get_expr(adbin, adrelid) as expr from pg_attribute a left join pg_attrdef d on d.adrelid = a.attrelid and d.adnum = a.attnum where attrelid = 'wt_order_g'::regclass and attnum > 0 order by attnum"
id||
qty||
price||
total|s|((qty)::numeric * price)
```

```console runnable
$ psql -c "insert into wt_order_g (id, qty, price, total) values (5001, 2, 3, 99)"; echo "exit $?"
ERROR:  cannot insert a non-DEFAULT value into column "total"
DETAIL:  Column "total" is a generated column.
exit 1
```

```console runnable
$ psql -c "update wt_order_g set total = 5 where id = 7"; echo "exit $?"
ERROR:  column "total" can only be updated to DEFAULT
DETAIL:  Column "total" is a generated column.
exit 1
```

The catalogue records it as a column with a mark in its own column and the
expression beside it, so it is part of the table definition rather than a
separate object. The two refusals are the difference that matters: the value
cannot be written at all, which means the column cannot disagree with the
expression. A trigger that computes a column can be disabled, can be dropped, and
can be beaten by a write that ran before it was created. A generated column
cannot.

A timestamp is a default.

```console runnable
$ cat stamp.sql
create function wt_stamper() returns trigger language plpgsql as $$
begin
  new.made_at := now();
  return new;
end;
$$;
```

```console runnable
$ psql -c "create trigger wt_st before insert on wt_stamp for each row execute function wt_stamper()"
CREATE TRIGGER
```

```console runnable
$ psql -q -c "insert into wt_stamp (id, note) values (1, 'by a trigger')" -c "insert into wt_stamp_d (id, note) values (1, 'by a default')" > /dev/null
```

```console runnable
$ psql -tA -F '|' -c "select (select made_at is not null from wt_stamp where id = 1) as stamped_by_the_trigger, (select made_at is not null from wt_stamp_d where id = 1) as stamped_by_the_default"
t|t
```

```console runnable
$ psql -tA -F '|' -c "select attname, pg_get_expr(adbin, adrelid) as default_expr from pg_attribute a join pg_attrdef d on d.adrelid = a.attrelid and d.adnum = a.attnum where attrelid = 'wt_stamp_d'::regclass"
made_at|now()
```

```console runnable
$ psql -tA -F '|' -c "select (select count(*) from pg_trigger where tgrelid = 'wt_stamp'::regclass and not tgisinternal) as on_the_trigger_table, (select count(*) from pg_trigger where tgrelid = 'wt_stamp_d'::regclass and not tgisinternal) as on_the_default_table"
1|0
```

Both rows are stamped, one table has a trigger and the other has a default. The
default is a line in the table definition, costs no function call, and appears in
the dump next to the column. The trigger is an object with a name, a function, a
permission story and an entry in the catalogue. For a column that should hold the
time the row was written, these are not close.

A rule about rows that must not overlap is an exclusion constraint.

```console runnable
$ psql -q -c "insert into wt_book values (1, int4range(10, 12))" > /dev/null
```

```console runnable
$ psql -c "insert into wt_book values (2, int4range(11, 13))"; echo "exit $?"
ERROR:  conflicting key value violates exclusion constraint "wt_book_during_excl"
DETAIL:  Key (during)=([11,13)) conflicts with existing key (during)=([10,12)).
exit 1
```

```console runnable
$ psql -c "insert into wt_book values (3, int4range(12, 14))"; echo "exit $?"
INSERT 0 1
exit 0
```

```console runnable
$ psql -tA -F '|' -c "select conname, contype from pg_constraint where conrelid = 'wt_book'::regclass order by 1"
wt_book_during_excl|x
wt_book_during_not_null|n
wt_book_id_not_null|n
wt_book_pkey|p
```

That is the rule the module on [[constraints]] built, and it is the one most
often written as a trigger, because the obvious way to check for an overlap is to
query the table and most people reach for a trigger to do the querying. The
constraint does it with an index, refuses the row at the statement rather than at
the commit, and names itself in the error. The letter in the catalogue is its
own.

A delete that should take rows with it is a cascade.

```console runnable
$ psql -c "delete from wt_parent where id = 1"
DELETE 1
```

```console runnable
$ psql -tA -F '|' -c "select (select count(*) from wt_parent) as parents, (select count(*) from wt_child) as children"
1|1
```

```console runnable
$ psql -tA -F '|' -c "select regexp_replace(tgname, '_[0-9]+$', '') as name, tgisinternal, tgrelid::regclass::text as on_table from pg_trigger where tgrelid in ('wt_parent'::regclass, 'wt_child'::regclass) order by 1, tgtype"
RI_ConstraintTrigger_a|t|wt_parent
RI_ConstraintTrigger_a|t|wt_parent
RI_ConstraintTrigger_c|t|wt_child
RI_ConstraintTrigger_c|t|wt_child
```

The parent is gone and its children with it, and the four triggers that did the
work are the server's own, which is what the module's first lesson found when it
counted the trigger functions in the catalogue. A foreign key is already a pair
of hidden triggers, so writing a trigger to cascade a delete is writing a second
copy of a feature the table definition can declare in three words.

A summary is a view.

```console runnable
$ psql -c "select region, sales, total from wt_sum order by region"
 region | sales | total 
--------+-------+-------
 north  |     2 |    35
 south  |     1 |     7
(2 rows)
```

```console runnable
$ psql -tA -c "select count(*) as triggers_on_the_table_behind_it from pg_trigger where tgrelid = 'wt_sale'::regclass and not tgisinternal"
0
```

No triggers at all behind that. A summary table maintained by a trigger is a
cache, and a cache has to be invalidated, which means every write path has to
know about it. A view computes the answer when asked. When the computation is too
slow to do on demand the answer is a materialized view with a refresh, which is
the subject of the module on [[views]], and that is still not a trigger.

The one job on this list that has no declarative answer is the audit trail, and
it is worth saying plainly why.

```console runnable
$ psql -q -c "truncate wt_aud, wt_log" 2>/dev/null
```

```console runnable
$ psql -q -c "insert into wt_aud select g, g from generate_series(1, 10) g" > /dev/null
```

```console runnable
$ psql -c "truncate wt_aud"
TRUNCATE TABLE
```

```console runnable
$ psql -tA -F '|' -c "select (select count(*) from wt_aud) as rows_left, (select count(*) from wt_log) as log_rows"
0|10
```

Ten rows written, ten rows logged, and then the table is emptied with nothing at
all in the log to say so. The log still claims ten rows that no longer exist. A
truncate does not touch rows, so a row trigger never fires for it, and the honest
conclusion is the one the audit lesson reached: a trigger based audit trail is a
record of writes by cooperating clients, not a security control. The thing that
does see every change, including the truncate, is the write ahead log, which the
module on [[logical-decoding]] reads directly.

## What it does to a migration

A migration changes a table. A trigger is attached to a table and reads its
columns. The question is therefore whether the server knows that the trigger
reads them, and the answer is that it knows about two of the three ways a trigger
can mention a column and not about the third.

The first way is the condition.

```console runnable
$ psql -q -c "create trigger wt_c1 after insert on wt_dep1 for each row when (new.going = 1) execute function wt_audit()"
```

```console runnable
$ psql -c "alter table wt_dep1 drop column going"; echo "exit $?"
ERROR:  cannot drop column going of table wt_dep1 because other objects depend on it
DETAIL:  trigger wt_c1 on table wt_dep1 depends on column going of table wt_dep1
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
exit 1
```

```console runnable
$ psql -tA -F '|' -c "select d.refobjsubid as column_number, a.attname from pg_depend d join pg_attribute a on a.attrelid = d.refobjid and a.attnum = d.refobjsubid where d.objid = (select oid from pg_trigger where tgname = 'wt_c1') and d.refobjsubid > 0"
3|going
```

Refused, with a detail line naming the trigger and the column, and the dependency
is a real row in the catalogue pointing at that column by number. The second way
is the column list.

```console runnable
$ psql -q -c "create trigger wt_c2 after update of going on wt_dep2 for each row execute function wt_audit()"
```

```console runnable
$ psql -tA -F '|' -c "select tgname, tgattr from pg_trigger where tgrelid = 'wt_dep2'::regclass and not tgisinternal"
wt_c2|3
```

```console runnable
$ psql -c "alter table wt_dep2 drop column going"; echo "exit $?"
ERROR:  cannot drop column going of table wt_dep2 because other objects depend on it
DETAIL:  trigger wt_c2 on table wt_dep2 depends on column going of table wt_dep2
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
exit 1
```

Refused in the same words, and the column list is stored in the trigger's own row
as a short array of attribute numbers. Both of these are good news: the migration
fails at migration time, in a transaction you can roll back, with a message that
says what to fix.

The third way is the body.

```console runnable
$ psql -c "create function wt_cascade() returns trigger language plpgsql as 'begin raise notice ''going is %'', new.going; return null; end'"
CREATE FUNCTION
```

```console runnable
$ psql -q -c "create trigger wt_c3 after insert on wt_dep3 for each row execute function wt_cascade()"
```

```console runnable
$ psql -c "alter table wt_dep3 drop column going"; echo "exit $?"
ALTER TABLE
exit 0
```

The drop succeeded. Nothing in the catalogue connects a procedural language body
to the columns it reads, because the body is stored as a string and compiled on
first use, which is the reading the module on [[functions-and-procedures]] took
apart. So the migration passes, the deploy goes green, and then:

```console runnable
$ psql -c "insert into wt_dep3 values (1, 1)"; echo "exit $?"
ERROR:  record "new" has no field "going"
CONTEXT:  PL/pgSQL expression "new.going"
PL/pgSQL function wt_cascade() line 1 at RAISE
exit 1
```

```console runnable
$ psql -tA -c "select count(*) as rows_in_the_table from wt_dep3"
0
```

Every write to that table now fails, and it fails in production rather than in
the migration. The row count is zero because the error arrives before the row is
stored. This is the single most expensive thing a trigger does to a schema
change, and the only defence is to read the triggers of a table before changing
its columns, which is what the table description in the previous section is for.

The other migration shaped surprise is the restore, and it has two halves. Start
with a table whose rows are audited.

```console runnable
$ psql -q -c "create trigger wt_srct after insert on wt_src for each row execute function wt_audit()"
```

```console runnable
$ psql -q -c "truncate wt_log" -c "insert into wt_src select g, g from generate_series(1, 50) g" > /dev/null
```

```console runnable
$ psql -tA -F '|' -c "select (select count(*) from wt_src) as table_rows, (select count(*) from wt_log) as log_rows"
50|50
```

Fifty rows, fifty log rows. Dump the data.

```console runnable
$ pg_dump -t wt_src --data-only -f d1.sql
```

```console runnable
$ grep -n "search_path" d1.sql
16:SELECT pg_catalog.set_config('search_path', '', false);
```

That line is the first half. A dump sets the search path to nothing, on purpose,
so that a restore cannot be hijacked by an object in a schema earlier on the
path. Now restore it.

```console runnable
$ psql -q -c "truncate wt_src, wt_log" 2>/dev/null
```

```console runnable
$ psql -f d1.sql > r1.txt 2>&1
```

```console runnable
$ grep -E "ERROR|CONTEXT" r1.txt
psql:d1.sql:77: ERROR:  relation "wt_log" does not exist
CONTEXT:  PL/pgSQL function public.wt_audit() line 3 at SQL statement
```

```console runnable
$ psql -tA -F '|' -c "select (select count(*) from wt_src) as table_rows, (select count(*) from wt_log) as log_rows"
0|0
```

The restore failed outright, and it failed inside the trigger function, because
the function body names its table without a schema and resolves that name against
the caller's path, which the dump emptied. Nothing was loaded. A backup that
cannot be restored is the kind of problem that is discovered on the worst day of
the year, and the cause is three words missing from a function body.

The fix is the same one the definer clause lesson recommended.

```console runnable
$ cat qualified.sql
create or replace function wt_audit() returns trigger language plpgsql as $$
begin
  insert into public.wt_log (aud_id, note) values (new.id, 'row ' || new.id);
  return null;
end;
$$;
```

```console runnable
$ psql -q -f qualified.sql
```

```console runnable
$ psql -q -c "truncate wt_src, wt_log" 2>/dev/null
```

```console runnable
$ psql -f d1.sql > r2.txt 2>&1
```

```console runnable
$ grep -c "ERROR" r2.txt
0
```

```console runnable
$ psql -tA -F '|' -c "select (select count(*) from wt_src) as table_rows, (select count(*) from wt_log) as log_rows"
50|50
```

No errors, fifty rows, fifty log rows. Which is the second half of the surprise:
the restore fired the trigger. Those fifty log rows are new ones, written while
the data was being loaded, and the log that was dumped alongside would have had
its own fifty. Restore the same dump again on top of itself to see it clearly.

```console runnable
$ psql -q -c "truncate wt_src" 2>/dev/null
```

```console runnable
$ psql -q -f d1.sql > /dev/null 2>&1
```

```console runnable
$ psql -tA -F '|' -c "select (select count(*) from wt_src) as table_rows, (select count(*) from wt_log) as log_rows"
50|100
```

A hundred log rows for fifty table rows. A restore is a write, every write fires
the trigger, and an audit log restored next to its table is therefore a log with
every row twice. The flag that handles it is on the dump rather than on the
restore.

```console runnable
$ pg_dump -t wt_src --data-only --disable-triggers -f d2.sql
```

```console runnable
$ grep "TRIGGER ALL" d2.sql
ALTER TABLE public.wt_src DISABLE TRIGGER ALL;
ALTER TABLE public.wt_src ENABLE TRIGGER ALL;
```

```console runnable
$ psql -q -c "truncate wt_src, wt_log" 2>/dev/null
```

```console runnable
$ psql -q -f d2.sql > /dev/null 2>&1
```

```console runnable
$ psql -tA -F '|' -c "select (select count(*) from wt_src) as table_rows, (select count(*) from wt_log) as log_rows"
50|0
```

Fifty rows and an empty log. The dump wraps the data in a statement that turns
every trigger on the table off and another that turns it back on, which is why
that flag needs the rights to do so. Reading those two lines is also the clearest
statement of what a restore is: a write path that deliberately does not run your
code.

## What it does to debugging

Two readings, both short, both about where the information is.

```console runnable
$ psql --set=VERBOSITY=verbose -c "insert into wt_order (id, qty, price) values (6001, -5, 2)" 2>&1 | grep -v LOCATION
ERROR:  P0001: a quantity of -5 makes no sense
CONTEXT:  PL/pgSQL function wt_boom() line 4 at RAISE
```

The verbose form adds the error code and keeps the context line, and that context
line is the whole trail: a function name and a line number inside it. There is no
statement in the application that mentions either. When a production error names
a function nobody can find in the codebase, it is a trigger.

The cost is in the same position: not in the statement's own numbers, but in the
function statistics.

```console runnable
$ psql -q -c "select pg_stat_reset()" -c "set track_functions = 'all'" -c "insert into wt_order (id, qty, price) select g, 5, 2 from generate_series(7001, 7010) g" > /dev/null
```

```console runnable
$ psql -tA -F '|' -c "select funcname, calls from pg_stat_user_functions where schemaname = 'public' order by 1"
wt_boom|10
wt_guard|10
wt_total|10
```

```console runnable
$ psql -tA -F '|' -c "select tgisinternal, count(*) as triggers from pg_trigger where tgrelid in (select oid from pg_class where relname like 'wt%') group by 1 order by 1"
f|9
t|4
```

One insert of ten rows, three functions, ten calls each. The statement mentions
none of them. The tally underneath says the lab now holds nine triggers of mine
and four of the server's own, and the four are one foreign key. That ratio is
worth remembering when a schema feels slow for no reason: the catalogue is the
only place the full list lives.

## The three jobs still worth a trigger

The lesson would be dishonest if it ended there, because the module spent five
lessons on a feature that is genuinely necessary three times.

The first is a rule that is about more than one row and has to hold at the end of
the transaction. A constraint trigger is the only thing in the language that can
state it, as the previous lesson measured, and the server uses the same mechanism
for every foreign key in every database.

The second is making a view writable. An INSTEAD OF trigger is the only way to
accept a write to a view the server cannot rewrite, and there is no declarative
alternative at all.

The third is an audit trail whose writers you control. Every alternative is
further away from the application: the write ahead log needs a replication slot
and a consumer, and the application's own logging needs every write path to
remember. A trigger is the only option that is attached to the table rather than
to the code, and the price is the four writes it does not see.

Everything else on the usual list is a declaration. A computed column, a
timestamp, an overlap rule, a cascade, a summary, a validation that only looks at
the row in front of it: each of those has a form the table definition can hold,
and each of those forms is faster, more visible and harder to break than the
trigger that would have done the same job.

## The same job in MySQL

MySQL has the declarative replacements and fewer of the triggers, so the balance
there tips further towards the declaration.

```console runnable
$ mysql learner -e "select column_name, extra, generation_expression from information_schema.columns where table_schema = 'learner' and table_name = 'wt_gen' order by ordinal_position"
COLUMN_NAME	EXTRA	GENERATION_EXPRESSION
id		
qty		
price		
total	STORED GENERATED	(`qty` * `price`)
```

```console runnable
$ mysql learner -e "insert into wt_gen (id, qty, price, total) values (2, 2, 3, 99)"; echo "exit $?"
ERROR 3105 (HY000) at line 1: The value specified for generated column 'total' in table 'wt_gen' is not allowed.
exit 1
```

```console runnable
$ mysql learner -e "insert into wt_gen (id, qty, price) values (2, 4, 5); select id, qty, price, total from wt_gen order by id"
id	qty	price	total
1	2	3.00	6.00
2	4	5.00	20.00
```

The generated column is the same feature with a different spelling, the catalogue
records it in the extra column rather than a column of its own, and writing to it
is refused with its own numbered error. The second insert stores the computed
value from the two it was given.

```console runnable
$ mysql learner -e "select count(*) as statement_level_triggers from information_schema.triggers where action_orientation <> 'ROW'"
statement_level_triggers
0
```

Zero statement level triggers in the whole server, because MySQL has no statement
level at all. That is worth one sentence of consequence rather than a shrug: a
job that Postgres can do once per statement has to be done once per row there, so
a MySQL schema pays the per row call for work that is not per row.

Where MySQL is worse is the migration.

```console runnable
$ mysql learner -e "create trigger wt_mt after insert on wt_dep for each row insert into wt_mlog (note) values (concat('going was ', new.going))"; echo "exit $?"
exit 0
```

```console runnable
$ mysql learner -e "insert into wt_dep values (1, 1, 7); select note from wt_mlog"
note
going was 7
```

```console runnable
$ mysql learner -e "alter table wt_dep drop column going"; echo "exit $?"
exit 0
```

```console runnable
$ mysql learner -e "insert into wt_dep values (2, 2)"; echo "exit $?"
ERROR 1054 (42S22) at line 1: Unknown column 'going' in 'NEW'
exit 1
```

```console runnable
$ mysql learner -e "select count(*) as n from wt_dep"
n
1
```

The drop succeeded and the next write fails with an unknown column error, with
the row not stored. That is the same failure Postgres gives for a procedural
language body, except that in MySQL it is the only behaviour a trigger body has,
because there is no condition clause and no column list to create the dependency
that would have caught it.

## The same job in SQLite

SQLite has the declarative replacement and, on this one point, the best answer of
the three.

```console runnable
$ cat sq.sql
create table wt_gen (
  id integer primary key,
  qty integer not null,
  price real not null,
  total real generated always as (qty * price) stored
);
insert into wt_gen (id, qty, price) values (1, 2, 3);
create table wt_dep (id integer primary key, kept integer, going integer);
create table wt_log (id integer primary key, note text);
create trigger wt_dt after insert on wt_dep
begin
  insert into wt_log (id, note) values (new.id, 'going was ' || new.going);
end;
```

```console runnable
$ sqlite3 -table wt.db "select * from wt_gen"
+----+-----+-------+-------+
| id | qty | price | total |
+----+-----+-------+-------+
| 1  | 2   | 3.0   | 6.0   |
+----+-----+-------+-------+
```

```console runnable
$ sqlite3 wt.db "insert into wt_gen (id, qty, price, total) values (2, 2, 3, 99)"; echo "exit $?"
Error: in prepare, cannot INSERT into generated column "total"
exit 1
```

```console runnable
$ sqlite3 wt.db "select name, type, hidden from pragma_table_xinfo('wt_gen')"
id|INTEGER|0
qty|INTEGER|0
price|REAL|0
total|REAL|3
```

A generated column declared the same way, refused on write in prepare rather than
at execution, and visible in the table information with a hidden column marking
it as stored. Then the migration reading.

```console runnable
$ sqlite3 wt.db "insert into wt_dep values (1, 1, 7); select note from wt_log"
going was 7
```

```console runnable
$ sqlite3 wt.db "alter table wt_dep drop column going"; echo "exit $?"
Error: stepping, error in trigger wt_dt after drop column: no such column: new.going
exit 1
```

```console runnable
$ sqlite3 wt.db "select count(*) as n from wt_dep"
1
```

The drop is refused, and the message names the trigger and the column. SQLite
checks every trigger body against the new shape of the table before allowing the
change, which neither Postgres nor MySQL does for a body, so the engine with the
fewest features is the only one of the three that turns this particular
production failure into a migration failure. The row count is unchanged and the
column is still there.

## What to remember

A row trigger is a second write. The audited insert in this lesson was more than
three times as slow as the unaudited one and wrote more than twice the WAL, and
that WAL goes to the archive, the replica and the backup.

Every trigger costs one function call per row, even one that does nothing. A
thousand row insert made a thousand calls where the generated column made none.

The only place the server reports that cost in a plan is the Trigger line under
EXPLAIN ANALYZE. It does not appear without ANALYZE.

A bulk load is an insert, so the trigger fires for every row of it.

A trigger that returns null cancels the row with an exit status of zero and
nothing on the error stream. The count in the command tag is the only evidence.

A trigger that rewrites a row makes the statement a request rather than a
description, so a test that asserts what it wrote can fail for a reason that is
not in the test.

An error raised in a trigger names a function the application never called. That
context line is the only trail.

Read the triggers of a table before changing it. The table description lists
them, and it has a second heading for the ones that are disabled.

A condition and a column list create a real dependency on the column, so the
migration is refused at migration time. A procedural language body does not, so
the migration passes and every later write fails.

A dump sets the search path to nothing, so a trigger function that names its
tables without a schema breaks the restore entirely.

A restore is a write, so it fires the trigger. An audit log restored beside its
table ends up with every row twice unless the dump was taken with the flag that
disables triggers.

Most triggers are doing a job a declaration does better. A computed column is a
generated column, a timestamp is a default, an overlap rule is an exclusion
constraint, a cascading delete is a foreign key, and a summary is a view.

Three jobs are still worth a trigger: a cross row rule at commit, making a view
writable, and an audit trail whose writers you control.

MySQL has generated columns and no statement level triggers, so more of the work
has to be per row, and it has no way to make a body depend on a column.

SQLite refuses to drop a column that a trigger body reads, which makes it the
only one of the three that catches this at migration time.

```quiz
id: wn-q1
question: The audited insert of fifty thousand rows was more than three times as slow as the unaudited one. What made it slow?
options:
  - text: The trigger performs a second write for every row, so the statement wrote twice as many rows as it was asked to
    correct: true
    explain: The body is three lines and one insert, so there is nothing to optimise inside it; the cost is the insert itself, which is why the WAL comparison moved in the same direction.
  - text: The function call overhead, which dominates the cost of a trigger that writes one row
    why: The call is a real cost and the lesson measures it separately against a generated column, but one call per row is far cheaper than one insert per row.
  - text: The audit table had no index, so each insert had to scan it for a duplicate key
    why: The log has a primary key on a sequence column and an insert never scans for a duplicate of a fresh sequence value.
  - text: The deferred queue, which holds one event per row until the transaction commits
    why: That is the cost of a deferred constraint trigger from the previous lesson; this trigger is a plain AFTER row trigger and runs as each row is written.
```
```quiz
id: wn-q2
question: The same reading said the audited insert wrote more than twice the WAL. Why is that the number to carry away?
options:
  - text: Because every WAL byte is also a byte the archive stores, the replica receives and the backup holds
    correct: true
    explain: A time comparison is about one machine on one afternoon; the WAL volume follows the write everywhere the cluster is copied, which is why it is the number that shows up in somebody else's bill.
  - text: Because WAL volume is the only cost a trigger adds that can be measured without a stopwatch
    why: The function call count is also exact and needs no clock, and the lesson reads it from the function statistics.
  - text: Because the WAL has to be replayed on every start, so a larger log makes the server slower to boot
    why: Only the WAL since the last checkpoint is replayed at start, and the volume one statement adds has nothing to do with that window.
  - text: Because a trigger writes its own WAL record describing the call, in addition to the rows it writes
    why: There is no WAL record for a trigger call; the extra volume is the rows the body inserted.
```
```quiz
id: wn-q3
question: Where does the server report what a trigger cost a statement?
options:
  - text: On a Trigger line under the plan, and only when the plan was run with ANALYZE
    correct: true
    explain: The planner cannot know in advance how many rows a trigger will see, so the line is a measurement rather than an estimate, which is exactly why it appears only after the statement has actually run.
  - text: In the cost estimate of the modifying node, which includes the trigger's declared cost
    why: A trigger function's cost setting is not added to the plan of the statement that fires it; the plan with costs turned off still shows the trigger line.
  - text: In the command tag, which counts the rows the trigger wrote separately
    why: The command tag counts only the rows the statement itself affected, and a trigger's own writes are not in it.
  - text: Nowhere; the only way to see it is to compare two statements with and without the trigger
    why: The comparison is useful but unnecessary, since the plan names the trigger and counts its calls.
```
```quiz
id: wn-q4
question: A BEFORE row trigger returned null for one of two inserts. What did the client see?
options:
  - text: An exit status of zero, nothing on the error stream, and a command tag counting zero rows
    correct: true
    explain: The count in the command tag is the only evidence anywhere, and it is the one piece of information most client libraries discard, which is what makes this the quietest failure in the module.
  - text: An error naming the trigger, with the transaction left open
    why: Returning null is not an error; a trigger that means to refuse a row has to raise one.
  - text: A warning on the error stream and an exit status of zero
    why: Nothing at all is written to the error stream, which the reading shows by capturing both streams.
  - text: An exit status of zero and a command tag counting one row, since the statement succeeded
    why: The statement did succeed, but the tag counts rows actually written and that count was zero.
```
```quiz
id: wn-q5
question: A trigger can mention a column in its condition, in its column list, or in its function body. Which of those does the server not record as a dependency?
options:
  - text: The body, because a procedural language body is stored as a string and compiled on first use
    correct: true
    explain: The condition and the column list are both parsed when the trigger is created, so dropping the column is refused at migration time; the body is not, so the drop succeeds and every later write fails instead.
  - text: The column list, because it is stored as plain attribute numbers rather than names
    why: The numbers are exactly what the dependency is recorded against, and the drop of that column is refused by name.
  - text: The condition, because it is evaluated at event time rather than at creation
    why: When it is evaluated has nothing to do with when it is parsed, and the catalogue holds a dependency row pointing at the column it reads.
  - text: None of them; all three are recorded and all three refuse the drop
    why: Two of the three refuse it, and the third reading in the lesson shows the drop succeeding and the next insert failing.
```
```quiz
id: wn-q6
question: A data-only dump of an audited table failed to restore with a message saying the log table does not exist. Why?
options:
  - text: The dump sets the search path to nothing, and the trigger function named its table without a schema
    correct: true
    explain: The empty path is deliberate, so that a restore cannot be hijacked by an object in a schema earlier on the path, and the cost of that safety is that every function a restore calls has to qualify its names.
  - text: A data-only dump does not include the log table, so the restore had nothing to write into
    why: The log table was never dropped and still existed; the failure was in resolving its name, not in finding the table.
  - text: The restore runs as a different role that has no privilege on the log table
    why: The message is about resolving a relation name, and a privilege failure says permission denied instead.
  - text: The trigger fired before the table was created, because a data-only dump has no ordering guarantees
    why: The table already existed, which is what a data-only dump requires, and the trigger fired while rows were being loaded into it.
```
```quiz
id: wn-q7
question: The same dump was then restored twice over a table of fifty rows, and the log held a hundred. What does that show?
options:
  - text: A restore is an ordinary write path, so every row loaded fires the trigger again
    correct: true
    explain: It is the reason an audit log dumped beside its table comes back with every row twice, and the reason the flag that disables triggers lives on the dump rather than on the restore.
  - text: The log table was dumped as well, so its own rows were loaded a second time
    why: Only the one table was dumped, and the hundred rows were written by the trigger during the two loads.
  - text: The restore ran the trigger once per statement rather than once per row, and there were two statements
    why: The trigger is a row trigger and fired fifty times per restore, which is what the two counts of fifty add up to.
  - text: The sequence on the log table was not reset, so the count includes gaps
    why: The reading is a count of rows rather than the highest identifier, and gaps would not change it.
```
```quiz
id: wn-q8
question: What does a generated column give you that a BEFORE trigger computing the same value does not?
options:
  - text: The value cannot be written or updated at all, so the column can never disagree with its expression
    correct: true
    explain: Both refusals are part of the feature rather than a privilege arrangement, which is the difference that matters, since a trigger can be disabled, dropped, or beaten by a write that ran before it existed, and a generated column cannot.
  - text: It is computed when the column is read rather than when the row is written, so writes stay cheap
    why: The stored form in the reading computes the value at write time; it is the cost of the function call it avoids, not the computation.
  - text: It can reference other rows of the table, which a trigger cannot
    why: Neither can look at other rows; a generated expression is restricted to the row being written.
  - text: It appears in the function statistics, so the cost is easier to find
    why: The point of the reading is the opposite, since the generated column made no function call at all and therefore appears nowhere in those statistics.
```
```quiz
id: wn-q9
question: Of the three engines, which refuses to drop a column that a trigger body reads?
options:
  - text: SQLite, which checks every trigger body against the new shape of the table and names the trigger in the refusal
    correct: true
    explain: It is the one place in the module where the engine with the fewest features gives the better answer, because it turns a production failure into a migration failure.
  - text: MySQL, because a trigger body there is parsed when the trigger is created
    why: The reading shows the MySQL drop succeeding and the next insert failing with an unknown column error.
  - text: Postgres, because the catalogue records what every trigger reads
    why: It records the condition and the column list but not the body, so the drop succeeds and the next write fails.
  - text: All three, since a trigger body that cannot compile is a reason to refuse any schema change
    why: Only one of the three does it, which is the whole point of the comparison.
```

```task
id: p-wn-cost
title: "What a trigger costs on every write"
folder: /home/learner/lab/wn-cost
timeout: 300
setup: |
  mkdir -p /home/learner/lab/wn-cost
  rm -f /home/learner/lab/wn-cost/cost.txt /home/learner/lab/wn-cost/calls.txt /home/learner/lab/wn-cost/plan.txt /home/learner/lab/wn-cost/load.txt
goal: |
  Measure what an audit trigger costs on every write, and read the one place
  the server reports it.

  1. `cost.txt` -- five comparisons between an audited insert of fifty thousand
     rows and an unaudited one, stated as booleans rather than as milliseconds,
     and the row counts of the three tables
  2. `calls.txt` -- the call count of a trigger function that keeps a total,
     beside a generated column doing the same job with no call at all, both
     totals, and what the catalogue records for the generated column
  3. `plan.txt` -- the EXPLAIN ANALYZE line that names the trigger and its call
     count, and the same plan once the trigger is disabled
  4. `load.txt` -- a bulk load audited row by row, and a truncate that is not
hints:
  - 'Reset the function statistics in a separate psql invocation and set track_functions to all in the same session as the insert, because the counter is flushed asynchronously.'
  - 'Never print a duration. Compare two timings in SQL and print the boolean, so the reading is the same on every machine.'
  - 'Ask for a plan with timing, costs and buffers all off, and filter the two Time lines out, and the rest of the plan is stable.'
  - 'A COPY is an insert as far as a row trigger is concerned, and a TRUNCATE touches no rows at all.'
solution: |
  cd /home/learner/lab/wn-cost
  rm -f cost.txt calls.txt plan.txt load.txt
  psql -q -c "drop table if exists da_plain, da_aud, da_log, da_order, da_order_g cascade" 2>/dev/null
  psql -q -c "drop function if exists da_audit(), da_total() cascade" 2>/dev/null
  psql -q -c "create table da_plain (id int primary key, qty int not null)"
  psql -q -c "create table da_aud (id int primary key, qty int not null)"
  psql -q -c "create table da_log (id bigserial primary key, aud_id int)"
  psql -q -c "create table da_order (id int primary key, qty int not null, price numeric not null, total numeric)"
  psql -q -c "create table da_order_g (id int primary key, qty int not null, price numeric not null, total numeric generated always as (qty * price) stored)"
  cat > f1.sql <<'C1EOF'
  create function da_audit() returns trigger language plpgsql as $$
  begin
    insert into public.da_log (aud_id) values (new.id);
    return null;
  end;
  $$;
  create function da_total() returns trigger language plpgsql as $$
  begin
    new.total := new.qty * new.price;
    return new;
  end;
  $$;
  C1EOF
  psql -q -f f1.sql
  psql -q -c "create trigger da_at after insert on da_aud for each row execute function da_audit()"
  psql -q -c "create trigger da_ot before insert on da_order for each row execute function da_total()"
  cat > c1.sql <<'C2EOF'
  do $$
  declare
    s1 timestamptz; s2 timestamptz; s3 timestamptz;
    w1 pg_lsn; w2 pg_lsn; w3 pg_lsn;
  begin
    s1 := clock_timestamp();
    w1 := pg_current_wal_lsn();
    insert into da_plain select g, g from generate_series(1, 50000) g;
    s2 := clock_timestamp();
    w2 := pg_current_wal_lsn();
    insert into da_aud select g, g from generate_series(1, 50000) g;
    s3 := clock_timestamp();
    w3 := pg_current_wal_lsn();
    raise notice 'the audited insert is slower: %', (s3 - s2) > (s2 - s1);
    raise notice 'and more than twice as slow: %', (s3 - s2) > 2 * (s2 - s1);
    raise notice 'and more than three times as slow: %', (s3 - s2) > 3 * (s2 - s1);
    raise notice 'it wrote more WAL: %', (w3 - w2) > (w2 - w1);
    raise notice 'and more than twice as much: %', (w3 - w2) > 2 * (w2 - w1);
  end
  $$;
  C2EOF
  echo "the five comparisons:" > cost.txt
  psql -q -f c1.sql 2>&1 | sed -E 's/^psql:[^ ]+ //' >> cost.txt
  psql -tA -F '|' -c "select (select count(*) from da_plain) as plain_rows, (select count(*) from da_aud) as audited_rows, (select count(*) from da_log) as log_rows" >> cost.txt
  echo "one call per row, and none at all:" > calls.txt
  psql -q -c "select pg_stat_reset()" -c "set track_functions = 'all'" -c "insert into da_order (id, qty, price) select g, g, g from generate_series(1, 1000) g" -c "insert into da_order_g (id, qty, price) select g, g, g from generate_series(1, 1000) g" > /dev/null
  psql -tA -F '|' -c "select funcname, calls from pg_stat_user_functions where schemaname = 'public' and funcname like 'da\_%' order by 1" >> calls.txt
  psql -tA -F '|' -c "select (select total from da_order where id = 7) as by_trigger, (select total from da_order_g where id = 7) as by_generation" >> calls.txt
  psql -tA -F '|' -c "select attname, attgenerated from pg_attribute where attrelid = 'da_order_g'::regclass and attnum > 0 order by attnum" >> calls.txt
  echo "where the server admits it:" > plan.txt
  psql -tA -c "explain (analyze, timing off, costs off, buffers off) insert into da_order (id, qty, price) select g, g, g from generate_series(2001, 2100) g" 2>&1 | grep -v "Time:" >> plan.txt
  echo "and with the trigger disabled:" >> plan.txt
  psql -q -c "alter table da_order disable trigger da_ot"
  psql -tA -c "explain (analyze, timing off, costs off, buffers off) insert into da_order (id, qty, price) select g, g, g from generate_series(3001, 3100) g" 2>&1 | grep -v "Time:" >> plan.txt
  psql -q -c "alter table da_order enable trigger da_ot"
  echo "a bulk load is an insert:" > load.txt
  psql -q -c "truncate da_aud, da_log" 2>/dev/null
  psql -c "\copy (select g, g from generate_series(1, 200) g) to 'l1.csv' with (format csv)" >> load.txt 2>&1
  psql -c "\copy da_aud from 'l1.csv' with (format csv)" >> load.txt 2>&1
  psql -tA -F '|' -c "select (select count(*) from da_aud) as rows_loaded, (select count(*) from da_log) as log_rows" >> load.txt
  echo "and a truncate is not:" >> load.txt
  psql -c "truncate da_aud" >> load.txt 2>&1
  psql -tA -F '|' -c "select (select count(*) from da_aud) as rows_left, (select count(*) from da_log) as log_rows" >> load.txt
checks:
  - name: "the five comparisons and the three row counts"
    run: cd /home/learner/lab/wn-cost && test -s cost.txt && cat cost.txt
    expect: |
      the five comparisons:
      NOTICE:  the audited insert is slower: t
      NOTICE:  and more than twice as slow: t
      NOTICE:  and more than three times as slow: t
      NOTICE:  it wrote more WAL: t
      NOTICE:  and more than twice as much: t
      50000|50000|50000
  - name: "the call counts and the generated column"
    run: cd /home/learner/lab/wn-cost && test -s calls.txt && cat calls.txt
    expect: |
      one call per row, and none at all:
      da_total|1000
      49|49
      id|
      qty|
      price|
      total|s
  - name: "the plan with the trigger and without it"
    run: cd /home/learner/lab/wn-cost && test -s plan.txt && cat plan.txt
    expect: |
      where the server admits it:
      Insert on da_order (actual rows=0.00 loops=1)
        ->  Function Scan on generate_series g (actual rows=100.00 loops=1)
      Trigger da_ot: calls=100
      and with the trigger disabled:
      Insert on da_order (actual rows=0.00 loops=1)
        ->  Function Scan on generate_series g (actual rows=100.00 loops=1)
  - name: "the bulk load and the truncate"
    run: cd /home/learner/lab/wn-cost && test -s load.txt && cat load.txt
    expect: |
      a bulk load is an insert:
      COPY 200
      COPY 200
      200|200
      and a truncate is not:
      TRUNCATE TABLE
      0|200
```

```task
id: p-wn-quiet
title: "What a trigger hides from the statement"
folder: /home/learner/lab/wn-quiet
timeout: 300
setup: |
  mkdir -p /home/learner/lab/wn-quiet
  rm -f /home/learner/lab/wn-quiet/silent.txt /home/learner/lab/wn-quiet/rewritten.txt /home/learner/lab/wn-quiet/listed.txt /home/learner/lab/wn-quiet/declared.txt
goal: |
  Read what a trigger hides from the client that wrote the row, and what a
  declaration would have said out loud instead.

  1. `silent.txt` -- a row kept, a row thrown away by a trigger that returns
     null, the rows left behind, and the same refusal raised as an error with
     its code
  2. `rewritten.txt` -- what a client sent in a column, what RETURNING told it,
     and what was actually stored
  3. `listed.txt` -- the three triggers in the catalogue, the two headings the
     table description prints once one of them is turned off, and the row the
     disabled one let through
  4. `declared.txt` -- a generated column with its two refusals, a default
     beside a trigger that does the same job, an exclusion constraint, a
     cascading delete, and a view over a table with no trigger on it
hints:
  - 'A trigger that returns null leaves nothing but a count of zero in the command tag, so capture the tag and the exit status together.'
  - 'Ask for the stored row by key as well as through RETURNING, since for a table those two agree and the point is to see that they do.'
  - 'The table description prints a Disabled user triggers heading of its own, so capture the whole section both before and after disabling one.'
  - 'A declaration is visible in the catalogue without reading any function body, so print the generated mark, the default expression and the constraint letters.'
solution: |
  cd /home/learner/lab/wn-quiet
  rm -f silent.txt rewritten.txt listed.txt declared.txt
  psql -q -c "drop view if exists db_sum cascade" 2>/dev/null
  psql -q -c "drop table if exists db_order, db_order_g, db_stamp, db_stamp_d, db_book, db_child, db_parent, db_sale cascade" 2>/dev/null
  psql -q -c "drop function if exists db_guard(), db_total(), db_boom(), db_stamper() cascade" 2>/dev/null
  psql -q -c "create table db_order (id int primary key, qty int not null, price numeric not null, total numeric)"
  psql -q -c "create table db_order_g (id int primary key, qty int not null, price numeric not null, total numeric generated always as (qty * price) stored)"
  psql -q -c "create table db_stamp (id int primary key, note text, made_at timestamptz)"
  psql -q -c "create table db_stamp_d (id int primary key, note text, made_at timestamptz not null default now())"
  psql -q -c "create table db_book (id int primary key, during int4range not null, exclude using gist (during with &&))"
  psql -q -c "create table db_parent (id int primary key, name text not null)"
  psql -q -c "create table db_child (id int primary key, parent_id int not null references db_parent(id) on delete cascade, name text not null)"
  psql -q -c "insert into db_parent values (1, 'north'), (2, 'south')"
  psql -q -c "insert into db_child values (1, 1, 'ana'), (2, 1, 'bo'), (3, 2, 'cy')"
  psql -q -c "create table db_sale (id int primary key, region text not null, amount numeric not null)"
  psql -q -c "insert into db_sale values (1, 'north', 10), (2, 'north', 25), (3, 'south', 7)"
  psql -q -c "create view db_sum as select region, count(*) as sales, sum(amount) as total from db_sale group by region"
  cat > f2.sql <<'C3EOF'
  create function db_guard() returns trigger language plpgsql as $$
  begin
    if new.qty > 100 then
      return null;
    end if;
    return new;
  end;
  $$;
  create function db_total() returns trigger language plpgsql as $$
  begin
    new.total := new.qty * new.price;
    return new;
  end;
  $$;
  create function db_boom() returns trigger language plpgsql as $$
  begin
    if new.qty < 0 then
      raise exception 'a quantity of % makes no sense', new.qty;
    end if;
    return new;
  end;
  $$;
  create function db_stamper() returns trigger language plpgsql as $$
  begin
    new.made_at := now();
    return new;
  end;
  $$;
  C3EOF
  psql -q -f f2.sql
  psql -q -c "create trigger db_gt before insert on db_order for each row execute function db_guard()"
  psql -q -c "create trigger db_ot before insert on db_order for each row execute function db_total()"
  psql -q -c "create trigger db_bt before insert on db_order for each row execute function db_boom()"
  echo "a row that is kept:" > silent.txt
  psql -c "insert into db_order (id, qty, price) values (1, 5, 2)" >> silent.txt 2>&1
  echo "exit $?" >> silent.txt
  echo "a row that is thrown away:" >> silent.txt
  psql -c "insert into db_order (id, qty, price) values (2, 500, 2)" >> silent.txt 2>&1
  echo "exit $?" >> silent.txt
  psql -tA -F '|' -c "select id, qty, total from db_order order by id" >> silent.txt
  echo "and a row that is refused:" >> silent.txt
  psql -c "insert into db_order (id, qty, price) values (3, -1, 2)" >> silent.txt 2>&1
  echo "exit $?" >> silent.txt
  psql --set=VERBOSITY=verbose -c "insert into db_order (id, qty, price) values (3, -1, 2)" 2>&1 | grep -v LOCATION >> silent.txt
  psql -tA -c "select count(*) as rows_in_the_table from db_order" >> silent.txt
  echo "what the client sent and what was stored:" > rewritten.txt
  psql -c "insert into db_order (id, qty, price, total) values (4, 5, 2, 99) returning id, total" >> rewritten.txt 2>&1
  psql -tA -F '|' -c "select id, qty, price, total from db_order where id = 4" >> rewritten.txt
  echo "and the same row read back by key:" >> rewritten.txt
  psql -tA -c "select total = qty * price as total_matches_the_expression from db_order where id = 4" >> rewritten.txt
  echo "what is attached to the table:" > listed.txt
  psql -tA -F '|' -c "select tgname, tgenabled, tgtype from pg_trigger where tgrelid = 'db_order'::regclass and not tgisinternal order by tgname" >> listed.txt
  echo "the table description:" >> listed.txt
  psql -c "\d db_order" 2>&1 | sed -n '/riggers/,$p' >> listed.txt
  echo "with one of them turned off:" >> listed.txt
  psql -q -c "alter table db_order disable trigger db_gt"
  psql -tA -F '|' -c "select tgname, tgenabled from pg_trigger where tgrelid = 'db_order'::regclass and not tgisinternal order by tgname" >> listed.txt
  psql -c "\d db_order" 2>&1 | sed -n '/riggers/,$p' >> listed.txt
  echo "and the row the guard would have stopped:" >> listed.txt
  psql -c "insert into db_order (id, qty, price) values (5, 500, 2)" >> listed.txt 2>&1
  psql -tA -F '|' -c "select id, qty, total from db_order where id = 5" >> listed.txt
  psql -q -c "alter table db_order enable trigger db_gt"
  echo "a computed column:" > declared.txt
  psql -tA -F '|' -c "select attname, attgenerated, pg_get_expr(adbin, adrelid) as expr from pg_attribute a left join pg_attrdef d on d.adrelid = a.attrelid and d.adnum = a.attnum where attrelid = 'db_order_g'::regclass and attnum > 0 order by attnum" >> declared.txt
  psql -q -c "insert into db_order_g (id, qty, price) values (1, 5, 2)" > /dev/null
  psql -c "insert into db_order_g (id, qty, price, total) values (2, 2, 3, 99)" >> declared.txt 2>&1
  echo "exit $?" >> declared.txt
  psql -c "update db_order_g set total = 5 where id = 1" >> declared.txt 2>&1
  echo "exit $?" >> declared.txt
  echo "a timestamp:" >> declared.txt
  psql -q -c "create trigger db_st before insert on db_stamp for each row execute function db_stamper()"
  psql -q -c "insert into db_stamp (id, note) values (1, 'by a trigger')" -c "insert into db_stamp_d (id, note) values (1, 'by a default')" > /dev/null
  psql -tA -F '|' -c "select (select made_at is not null from db_stamp where id = 1) as stamped_by_the_trigger, (select made_at is not null from db_stamp_d where id = 1) as stamped_by_the_default" >> declared.txt
  psql -tA -F '|' -c "select attname, pg_get_expr(adbin, adrelid) as default_expr from pg_attribute a join pg_attrdef d on d.adrelid = a.attrelid and d.adnum = a.attnum where attrelid = 'db_stamp_d'::regclass" >> declared.txt
  psql -tA -F '|' -c "select (select count(*) from pg_trigger where tgrelid = 'db_stamp'::regclass and not tgisinternal) as on_the_trigger_table, (select count(*) from pg_trigger where tgrelid = 'db_stamp_d'::regclass and not tgisinternal) as on_the_default_table" >> declared.txt
  echo "an overlap rule:" >> declared.txt
  psql -q -c "insert into db_book values (1, int4range(10, 12))" > /dev/null
  psql -c "insert into db_book values (2, int4range(11, 13))" >> declared.txt 2>&1
  echo "exit $?" >> declared.txt
  psql -c "insert into db_book values (3, int4range(12, 14))" >> declared.txt 2>&1
  echo "exit $?" >> declared.txt
  psql -tA -F '|' -c "select conname, contype from pg_constraint where conrelid = 'db_book'::regclass order by 1" >> declared.txt
  echo "a cascading delete:" >> declared.txt
  psql -c "delete from db_parent where id = 1" >> declared.txt 2>&1
  psql -tA -F '|' -c "select (select count(*) from db_parent) as parents, (select count(*) from db_child) as children" >> declared.txt
  psql -tA -F '|' -c "select regexp_replace(tgname, '_[0-9]+$', '') as name, tgisinternal, tgrelid::regclass::text as on_table from pg_trigger where tgrelid in ('db_parent'::regclass, 'db_child'::regclass) order by 1, tgtype" >> declared.txt
  echo "and a summary:" >> declared.txt
  psql -tA -F '|' -c "select region, sales, total from db_sum order by region" >> declared.txt
  psql -tA -c "select count(*) as triggers_on_the_table_behind_it from pg_trigger where tgrelid = 'db_sale'::regclass and not tgisinternal" >> declared.txt
checks:
  - name: "the row kept, the row dropped and the row refused"
    run: cd /home/learner/lab/wn-quiet && test -s silent.txt && cat silent.txt
    expect: |
      a row that is kept:
      INSERT 0 1
      exit 0
      a row that is thrown away:
      INSERT 0 0
      exit 0
      1|5|10
      and a row that is refused:
      ERROR:  a quantity of -1 makes no sense
      CONTEXT:  PL/pgSQL function db_boom() line 4 at RAISE
      exit 1
      ERROR:  P0001: a quantity of -1 makes no sense
      CONTEXT:  PL/pgSQL function db_boom() line 4 at RAISE
      1
  - name: "what the client was told and what was stored"
    run: cd /home/learner/lab/wn-quiet && test -s rewritten.txt && cat rewritten.txt
    expect: |
      what the client sent and what was stored:
       id | total 
      ----+-------
        4 |    10
      (1 row)

      INSERT 0 1
      4|5|2|10
      and the same row read back by key:
      t
  - name: "the three triggers and the disabled one"
    run: cd /home/learner/lab/wn-quiet && test -s listed.txt && cat listed.txt
    expect: |
      what is attached to the table:
      db_bt|O|7
      db_gt|O|7
      db_ot|O|7
      the table description:
      Triggers:
          db_bt BEFORE INSERT ON db_order FOR EACH ROW EXECUTE FUNCTION db_boom()
          db_gt BEFORE INSERT ON db_order FOR EACH ROW EXECUTE FUNCTION db_guard()
          db_ot BEFORE INSERT ON db_order FOR EACH ROW EXECUTE FUNCTION db_total()

      with one of them turned off:
      db_bt|O
      db_gt|D
      db_ot|O
      Triggers:
          db_bt BEFORE INSERT ON db_order FOR EACH ROW EXECUTE FUNCTION db_boom()
          db_ot BEFORE INSERT ON db_order FOR EACH ROW EXECUTE FUNCTION db_total()
      Disabled user triggers:
          db_gt BEFORE INSERT ON db_order FOR EACH ROW EXECUTE FUNCTION db_guard()

      and the row the guard would have stopped:
      INSERT 0 1
      5|500|1000
  - name: "the four declarations that need no trigger"
    run: cd /home/learner/lab/wn-quiet && test -s declared.txt && cat declared.txt
    expect: |
      a computed column:
      id||
      qty||
      price||
      total|s|((qty)::numeric * price)
      ERROR:  cannot insert a non-DEFAULT value into column "total"
      DETAIL:  Column "total" is a generated column.
      exit 1
      ERROR:  column "total" can only be updated to DEFAULT
      DETAIL:  Column "total" is a generated column.
      exit 1
      a timestamp:
      t|t
      made_at|now()
      1|0
      an overlap rule:
      ERROR:  conflicting key value violates exclusion constraint "db_book_during_excl"
      DETAIL:  Key (during)=([11,13)) conflicts with existing key (during)=([10,12)).
      exit 1
      INSERT 0 1
      exit 0
      db_book_during_excl|x
      db_book_during_not_null|n
      db_book_id_not_null|n
      db_book_pkey|p
      a cascading delete:
      DELETE 1
      1|1
      RI_ConstraintTrigger_a|t|db_parent
      RI_ConstraintTrigger_a|t|db_parent
      RI_ConstraintTrigger_c|t|db_child
      RI_ConstraintTrigger_c|t|db_child
      and a summary:
      north|2|35
      south|1|7
      0
```

```task
id: p-wn-schema
title: "What a trigger does to a migration"
folder: /home/learner/lab/wn-schema
timeout: 300
setup: |
  mkdir -p /home/learner/lab/wn-schema
  rm -f /home/learner/lab/wn-schema/migration.txt /home/learner/lab/wn-schema/restore.txt /home/learner/lab/wn-schema/mysql.txt /home/learner/lab/wn-schema/sqlite.txt
goal: |
  Read what a trigger does to a schema change and to a restore, and what the
  other two engines do with the same two jobs.

  1. `migration.txt` -- which of three ways of mentioning a column creates a
     dependency, the two column drops that are refused, the one that is allowed,
     and the write that fails afterwards
  2. `restore.txt` -- the line a data-only dump sets before it loads anything,
     the restore that fails because of it, the same restore once the body names
     its table in full, the second restore that doubles the log, and the flag
     that stops the trigger firing at all
  3. `mysql.txt` -- what MySQL records for a computed column, the refusal it
     gives for a value in one, and the column drop that succeeds and fails at
     the next write
  4. `sqlite.txt` -- the same computed column and refusal in SQLite, and the
     column drop SQLite will not perform at all
hints:
  - 'A condition and a column list are recorded against the column, and a reference inside the function body is not, so query the dependency catalogue for all three.'
  - 'A data-only dump sets an empty search path, so an unqualified table name in a trigger body cannot be resolved while the dump is loading.'
  - 'Restore the same file twice without emptying the log and the audit rows double, which is the reason the flag that turns triggers off exists.'
  - 'MySQL permits the drop and fails at the next write, and SQLite refuses the drop itself, so capture the exit status of each.'
solution: |
  cd /home/learner/lab/wn-schema
  rm -f migration.txt restore.txt mysql.txt sqlite.txt
  psql -q -c "drop table if exists dc_c1, dc_c2, dc_c3, dc_src, dc_log cascade" 2>/dev/null
  psql -q -c "drop function if exists dc_quiet(), dc_reads(), dc_audit() cascade" 2>/dev/null
  psql -q -c "create table dc_c1 (id int primary key, going int, staying text)"
  psql -q -c "create table dc_c2 (id int primary key, going int, staying text)"
  psql -q -c "create table dc_c3 (id int primary key, going int, staying text)"
  psql -q -c "create table dc_src (id int primary key, note text)"
  psql -q -c "create table dc_log (id int generated always as identity, src_id int, note text)"
  cat > f3.sql <<'D3EOF'
  create function dc_quiet() returns trigger language plpgsql as $$
  begin
    raise notice 'the trigger ran';
    return new;
  end;
  $$;
  create function dc_reads() returns trigger language plpgsql as $$
  begin
    raise notice 'going was %', new.going;
    return new;
  end;
  $$;
  create function dc_audit() returns trigger language plpgsql as $$
  begin
    insert into dc_log (src_id, note) values (new.id, new.note);
    return new;
  end;
  $$;
  D3EOF
  psql -q -f f3.sql
  psql -q -c "create trigger dc_t1 after insert on dc_c1 for each row when (new.going > 0) execute function dc_quiet()"
  psql -q -c "create trigger dc_t2 after update of going on dc_c2 for each row execute function dc_quiet()"
  psql -q -c "create trigger dc_t3 before insert on dc_c3 for each row execute function dc_reads()"
  echo "which triggers depend on the column:" > migration.txt
  psql -tA -F '|' -c "select c.relname, t.tgname, a.attname from pg_depend d join pg_trigger t on t.oid = d.objid join pg_class c on c.oid = t.tgrelid join pg_attribute a on a.attrelid = d.refobjid and a.attnum = d.refobjsubid where d.classid = 'pg_trigger'::regclass and d.refclassid = 'pg_class'::regclass and d.refobjsubid > 0 and c.relname in ('dc_c1', 'dc_c2', 'dc_c3') order by 1" >> migration.txt
  echo "dropping the column the condition names:" >> migration.txt
  psql -c "alter table dc_c1 drop column going" >> migration.txt 2>&1
  echo "exit $?" >> migration.txt
  echo "dropping the column the column list names:" >> migration.txt
  psql -c "alter table dc_c2 drop column going" >> migration.txt 2>&1
  echo "exit $?" >> migration.txt
  echo "dropping the column only the body reads:" >> migration.txt
  psql -c "alter table dc_c3 drop column going" >> migration.txt 2>&1
  echo "exit $?" >> migration.txt
  echo "and the write that follows:" >> migration.txt
  psql -c "insert into dc_c3 (id, staying) values (1, 'a')" >> migration.txt 2>&1
  echo "exit $?" >> migration.txt
  psql -tA -c "select count(*) as rows_in_the_table from dc_c3" >> migration.txt
  psql -q -c "create trigger dc_st after insert on dc_src for each row execute function dc_audit()"
  psql -q -c "insert into dc_src select g, 'note ' || g from generate_series(1, 50) g" > /dev/null
  pg_dump -a -t dc_src > dc_dump.sql
  echo "what the dump sets before it loads anything:" > restore.txt
  grep -n search_path dc_dump.sql >> restore.txt
  psql -q -c "truncate dc_src, dc_log" > /dev/null
  echo "restoring it:" >> restore.txt
  psql -f dc_dump.sql > dc_out.txt 2>&1
  grep -m 1 "ERROR:" dc_out.txt | sed -E 's|^psql:[^ ]+ ||' >> restore.txt
  grep -m 1 "^CONTEXT" dc_out.txt >> restore.txt
  psql -tA -F '|' -c "select (select count(*) from dc_src) as source_rows, (select count(*) from dc_log) as log_rows" >> restore.txt
  echo "with the table name written out in full:" >> restore.txt
  psql -q -c "create or replace function dc_audit() returns trigger language plpgsql as 'begin insert into public.dc_log (src_id, note) values (new.id, new.note); return new; end'"
  psql -f dc_dump.sql > dc_out.txt 2>&1
  grep -c "ERROR:" dc_out.txt >> restore.txt
  psql -tA -F '|' -c "select (select count(*) from dc_src) as source_rows, (select count(*) from dc_log) as log_rows" >> restore.txt
  echo "restoring the same file a second time:" >> restore.txt
  psql -q -c "truncate dc_src" > /dev/null
  psql -f dc_dump.sql > dc_out.txt 2>&1
  grep -c "ERROR:" dc_out.txt >> restore.txt
  psql -tA -F '|' -c "select (select count(*) from dc_src) as source_rows, (select count(*) from dc_log) as log_rows" >> restore.txt
  echo "and the flag that stops it:" >> restore.txt
  pg_dump -a --disable-triggers -t dc_src > dc_dump2.sql
  grep "TRIGGER ALL" dc_dump2.sql >> restore.txt
  psql -q -c "truncate dc_src, dc_log" > /dev/null
  psql -f dc_dump2.sql > dc_out.txt 2>&1
  grep -c "ERROR:" dc_out.txt >> restore.txt
  psql -tA -F '|' -c "select (select count(*) from dc_src) as source_rows, (select count(*) from dc_log) as log_rows" >> restore.txt
  mysql learner -e "drop table if exists dc_gen; drop table if exists dc_dep" 2>/dev/null
  mysql learner -e "create table dc_gen (id int primary key, qty int not null, price decimal(10,2) not null, total decimal(12,2) generated always as (qty * price) stored)"
  mysql learner -e "create table dc_dep (id int primary key, going int, staying int)"
  mysql learner -e "create trigger dc_mt before insert on dc_dep for each row set new.staying = new.going * 2"
  echo "what MySQL records for a computed column:" > mysql.txt
  mysql learner -e "select column_name, extra, generation_expression from information_schema.columns where table_schema = 'learner' and table_name = 'dc_gen' order by ordinal_position" >> mysql.txt 2>&1
  mysql learner -e "insert into dc_gen (id, qty, price, total) values (1, 2, 3.00, 99.00)" >> mysql.txt 2>&1
  echo "exit $?" >> mysql.txt
  echo "and the column a trigger body reads:" >> mysql.txt
  mysql learner -e "insert into dc_dep (id, going) values (1, 7); select id, going, staying from dc_dep" >> mysql.txt 2>&1
  mysql learner -e "alter table dc_dep drop column going" >> mysql.txt 2>&1
  echo "exit $?" >> mysql.txt
  mysql learner -e "insert into dc_dep (id) values (2)" >> mysql.txt 2>&1
  echo "exit $?" >> mysql.txt
  mysql learner -e "select count(*) as n from dc_dep" >> mysql.txt 2>&1
  rm -f dcq.db
  cat > s3.sql <<'D4EOF'
  create table dc_gen (id integer primary key, qty int, price real, total real generated always as (qty * price) stored);
  create table dc_dep (id integer primary key, going int, staying int);
  create table dc_log (v int);
  create trigger dc_dt after insert on dc_dep begin insert into dc_log values (new.going); end;
  insert into dc_gen (id, qty, price) values (1, 2, 3.0);
  insert into dc_dep (id, going) values (1, 7);
  D4EOF
  sqlite3 dcq.db < s3.sql
  echo "what SQLite stores for a computed column:" > sqlite.txt
  sqlite3 -table dcq.db "select id, qty, price, total from dc_gen" >> sqlite.txt 2>&1
  sqlite3 dcq.db "insert into dc_gen (id, qty, price, total) values (2, 4, 5.0, 99.0)" >> sqlite.txt 2>&1
  echo "exit $?" >> sqlite.txt
  echo "and the column a trigger body reads:" >> sqlite.txt
  sqlite3 dcq.db "select v from dc_log" >> sqlite.txt 2>&1
  sqlite3 dcq.db "alter table dc_dep drop column going" >> sqlite.txt 2>&1
  echo "exit $?" >> sqlite.txt
  echo "rows left in the table:" >> sqlite.txt
  sqlite3 dcq.db "select count(*) from dc_dep" >> sqlite.txt 2>&1
checks:
  - name: "the three dependencies and the three drops"
    run: cd /home/learner/lab/wn-schema && test -s migration.txt && cat migration.txt
    expect: |
      which triggers depend on the column:
      dc_c1|dc_t1|going
      dc_c2|dc_t2|going
      dropping the column the condition names:
      ERROR:  cannot drop column going of table dc_c1 because other objects depend on it
      DETAIL:  trigger dc_t1 on table dc_c1 depends on column going of table dc_c1
      HINT:  Use DROP ... CASCADE to drop the dependent objects too.
      exit 1
      dropping the column the column list names:
      ERROR:  cannot drop column going of table dc_c2 because other objects depend on it
      DETAIL:  trigger dc_t2 on table dc_c2 depends on column going of table dc_c2
      HINT:  Use DROP ... CASCADE to drop the dependent objects too.
      exit 1
      dropping the column only the body reads:
      ALTER TABLE
      exit 0
      and the write that follows:
      ERROR:  record "new" has no field "going"
      CONTEXT:  PL/pgSQL expression "new.going"
      PL/pgSQL function dc_reads() line 3 at RAISE
      exit 1
      0
  - name: "the dump, the failed restore and the flag"
    run: cd /home/learner/lab/wn-schema && test -s restore.txt && cat restore.txt
    expect: |
      what the dump sets before it loads anything:
      16:SELECT pg_catalog.set_config('search_path', '', false);
      restoring it:
      ERROR:  relation "dc_log" does not exist
      CONTEXT:  PL/pgSQL function public.dc_audit() line 3 at SQL statement
      0|0
      with the table name written out in full:
      0
      50|50
      restoring the same file a second time:
      0
      50|100
      and the flag that stops it:
      ALTER TABLE public.dc_src DISABLE TRIGGER ALL;
      ALTER TABLE public.dc_src ENABLE TRIGGER ALL;
      0
      50|0
  - name: "what MySQL does with both jobs"
    run: cd /home/learner/lab/wn-schema && test -s mysql.txt && cat mysql.txt
    expect: |
      what MySQL records for a computed column:
      COLUMN_NAME	EXTRA	GENERATION_EXPRESSION
      id		
      qty		
      price		
      total	STORED GENERATED	(`qty` * `price`)
      ERROR 3105 (HY000) at line 1: The value specified for generated column 'total' in table 'dc_gen' is not allowed.
      exit 1
      and the column a trigger body reads:
      id	going	staying
      1	7	14
      exit 0
      ERROR 1054 (42S22) at line 1: Unknown column 'going' in 'NEW'
      exit 1
      n
      1
  - name: "what SQLite does with both jobs"
    run: cd /home/learner/lab/wn-schema && test -s sqlite.txt && cat sqlite.txt
    expect: |
      what SQLite stores for a computed column:
      +----+-----+-------+-------+
      | id | qty | price | total |
      +----+-----+-------+-------+
      | 1  | 2   | 3.0   | 6.0   |
      +----+-----+-------+-------+
      Error: in prepare, cannot INSERT into generated column "total"
      exit 1
      and the column a trigger body reads:
      7
      Error: stepping, error in trigger dc_dt after drop column: no such column: new.going
      exit 1
      rows left in the table:
      1
```
