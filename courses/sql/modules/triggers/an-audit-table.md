---
id: an-audit-table
title: "An audit table"
summary: "Record every change to a table with one generic trigger function, including who made it and when."
minutes: 50
objectives:
  - "Write one trigger function that audits any table, with no column names in its body"
  - "Record what changed, and tell an update that changed nothing from one that did"
  - "Pick the right clock and the right identity, and know what each of the three users means"
  - "Name the four writes an audit trigger does not see, and close the one that matters"
  - "Make the log append only, and measure what the audit costs per row"
---

An audit table is the first thing anybody builds with triggers and the thing
most people build wrong. The mechanism is easy: a row trigger writes a row into
a second table. Everything hard about it is in the details, and every one of
those details is a decision somebody has to make on purpose: which clock, which
of the three identities a session has, which name for the table, what to do
about the writes a trigger cannot see, and who is allowed to read or change the
log afterwards.

This lesson builds one audit table and one generic trigger function, attaches
it to two tables of different shapes, and then takes each decision in turn and
measures what the wrong choice looks like. The function has no column names in
it anywhere, which is the whole reason it is worth writing once rather than
writing four triggers per table the way the other two engines force you to.

The lab is the course database with two small tables of different shapes, a
separate schema for the log, a role that owns nothing, and every function body
in a file under the home directory so it can be read before it is created. The
course MySQL server and a SQLite file are here for the two comparisons, and
both of them do the same job with four times the code.

## Where the log goes, and what is in it

Put the log in its own schema. There is no technical requirement for that, but
it is a privilege boundary you will want in a moment, and it keeps the log out
of the way of everything that lists the tables an application knows about.

```console runnable
$ psql -tA -F '|' -c "select nspname, nspowner::regrole::text as owner from pg_namespace where nspname = 'audit'"
audit|learner
```

```console runnable
$ cat log.sql
create table audit.log (
  id            bigserial primary key,
  at            timestamptz not null default now(),
  wall          timestamptz not null default clock_timestamp(),
  txid          bigint      not null default pg_current_xact_id()::text::bigint,
  who           text        not null default current_user,
  who_connected text        not null default session_user,
  app_user      text,
  rel           regclass    not null,
  op            text        not null,
  old_row       jsonb,
  new_row       jsonb,
  changed       jsonb
);
```

Twelve columns, and each one is a decision the rest of the lesson takes apart.

```console runnable
$ psql -tA -F '|' -c "select ordinal_position, column_name, data_type from information_schema.columns where table_schema = 'audit' and table_name = 'log' order by 1"
1|id|bigint
2|at|timestamp with time zone
3|wall|timestamp with time zone
4|txid|bigint
5|who|text
6|who_connected|text
7|app_user|text
8|rel|regclass
9|op|text
10|old_row|jsonb
11|new_row|jsonb
12|changed|jsonb
```

Read them as four groups. The first is when, and there are two of those on
purpose. The second is who, and there are three of those, also on purpose. The
third is what, which is the table and the operation. The fourth is the rows
themselves, held as JSON of the kind the module on [[json-and-documents]] takes
apart, because a column per column of the audited table would mean a log table
per audited table and this log is for every table.

The two tables being audited have nothing in common except a key.

```console runnable
$ psql -tA -F '|' -c "select table_name, string_agg(column_name, ',' order by ordinal_position) as columns from information_schema.columns where table_schema = 'public' and table_name in ('au_bin', 'au_part') group by 1 order by 1"
au_bin|id,label,capacity
au_part|id,name,grams
```

Different column names, different types, different number of columns. One
function has to handle both.

## One function for any table

```console runnable
$ cat f1.sql
create function audit.record() returns trigger language plpgsql security definer as $$
declare
  o jsonb := case when tg_op = 'INSERT' then null else to_jsonb(old) end;
  n jsonb := case when tg_op = 'DELETE' then null else to_jsonb(new) end;
begin
  insert into audit.log (app_user, rel, op, old_row, new_row, changed)
  values (
    current_setting('audit.app_user', true),
    tg_relid::regclass,
    tg_op,
    o,
    n,
    case when tg_op = 'UPDATE' then
      (select jsonb_object_agg(k, jsonb_build_array(o -> k, n -> k))
         from jsonb_object_keys(n) k
        where o -> k is distinct from n -> k)
    end
  );
  return null;
end;
$$;
```

```console runnable
$ psql -f f1.sql
CREATE FUNCTION
```

Three things in that body do the work. The first is the pair of conversions of
the row variables into JSON, which is how a trigger function stops needing to
know the columns: a record converted to JSON gives a key per column whatever
the columns are. The second is the operation, which decides which of the two
row variables exists, since an insert has no old row and a delete has no new
one and reading the missing one of the pair is an error rather than a null. The
third is the table, read from the trigger's own relation identifier and cast to
the type that prints a name.

The function is a definer function of the kind the module on
[[functions-and-procedures]] measured, and that choice is the subject of a
section of its own below. It returns null because this is an after trigger and
the return value of an after row trigger is ignored.

```console runnable
$ psql -tA -F '|' -c "select proname, prosecdef as definer, prorettype::regtype::text as returns, pronargs as args from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'audit' order by 1"
record|t|trigger|0
```

One function, written once.

```console runnable
$ psql -c "create trigger au_log after insert or update or delete on au_part for each row execute function audit.record()"
CREATE TRIGGER
```

```console runnable
$ psql -c "create trigger au_log after insert or update or delete on au_bin for each row execute function audit.record()"
CREATE TRIGGER
```

```console runnable
$ psql -tA -F '|' -c "select tgname, tgrelid::regclass::text as on_table, tgfoid::regprocedure::text as calls, tgtype from pg_trigger where tgname = 'au_log' order by 2"
au_log|au_bin|audit.record()|29
au_log|au_part|audit.record()|29
```

Two triggers, one function, and the same type column of twenty nine for both,
which is the row bit and all three event bits. Nothing in either trigger says
which table it is on; the function reads that from itself at run time.

```console runnable
$ psql -c "insert into au_part values (3, 'peg', 1.25)"
INSERT 0 1
```

```console runnable
$ psql -c "update au_part set name = 'PEG', grams = 1.5 where id = 3"
UPDATE 1
```

```console runnable
$ psql -c "delete from au_part where id = 1"
DELETE 1
```

```console runnable
$ psql -c "insert into au_bin values (3, 'green', 30)"
INSERT 0 1
```

```console runnable
$ psql -tA -F '|' -c "select id, rel::text, op, old_row is null as no_old, new_row is null as no_new from audit.log order by id"
1|au_part|INSERT|t|f
2|au_part|UPDATE|f|f
3|au_part|DELETE|f|t
4|au_bin|INSERT|t|f
```

Four rows, three operations, two tables, and no column name anywhere in the
function. The insert has no old row and the delete has no new row, which is the
operation showing through in the data.

```console runnable
$ psql -tA -c "select jsonb_pretty(new_row) from audit.log where rel::text = 'au_bin'"
{
    "id": 3,
    "label": "green",
    "capacity": 30
}
```

```console runnable
$ psql -tA -c "select jsonb_pretty(old_row) from audit.log where op = 'DELETE'"
{
    "id": 1,
    "name": "shim",
    "grams": 2.5
}
```

The bin's three columns and the part's three columns, each with its own names,
each stored by the same line of the same function.

```console runnable
$ psql -tA -F '|' -c "select count(distinct rel) as tables, count(distinct op) as operations, count(*) as rows from audit.log"
2|3|4
```

That tally is what a generic audit function buys: one function, one log table,
and a query that can ask what happened to anything.

## What changed

The row before and the row after is more than anybody wants to read. The
question people actually ask of an audit log is which columns changed, and a
JSON pair of rows can answer it.

```console runnable
$ psql -tA -c "select jsonb_pretty(changed) from audit.log where op = 'UPDATE'"
{
    "name": [
        "peg",
        "PEG"
    ],
    "grams": [
        1.25,
        1.5
    ]
}
```

Two columns changed and the log says which two and what each went from and to.
That reading is a small piece of SQL in the function rather than anything the
server provides, and it is worth understanding exactly: it walks the keys of
the new row, keeps the ones whose value differs from the old row's value for
the same key, and builds an object of key to a two element array. The
comparison has to be the one that treats two nulls as equal, or a column that
was null before and is null now would be reported as a change.

Now the case that catches everybody.

```console runnable
$ psql -q -c "truncate audit.log"
```

```console runnable
$ psql -c "update au_part set grams = grams where id = 2"
UPDATE 1
```

```console runnable
$ psql -tA -F '|' -c "select op, changed is null as nothing_changed, old_row = new_row as the_rows_are_equal from audit.log"
UPDATE|t|t
```

The update changed nothing. The command tag says one row, because one row
matched the condition and was rewritten with the same values. The audit row
exists, the list of changed columns is null, and the two JSON rows are equal to
each other. An audit log built on a row trigger therefore records writes rather
than changes, and an application that runs an update of every field on every
save will fill the log with rows that say nothing happened.

There is a built in trigger function for exactly this, one of the five the
module's first lesson found in the catalogue.

```console runnable
$ psql -c "create trigger au_skip before update on au_part for each row execute function suppress_redundant_updates_trigger()"
CREATE TRIGGER
```

```console runnable
$ psql -q -c "truncate audit.log"
```

```console runnable
$ psql -c "update au_part set grams = grams where id = 2"
UPDATE 0
```

```console runnable
$ psql -tA -c "select count(*) as audit_rows from audit.log"
0
```

Zero rows in the tag and no audit row at all. The before trigger compared the
new row against the old one and returned null, which cancelled the write, so
the after trigger that does the auditing was never reached.

```console runnable
$ psql -c "update au_part set grams = 7 where id = 2"
UPDATE 1
```

```console runnable
$ psql -tA -c "select count(*) as audit_rows from audit.log"
1
```

A real change still goes through. This is the cheapest fix in the lesson: one
trigger, no code, and the audit log stops recording writes that changed
nothing. The cost is that the update's command tag now says zero, which an
application checking the row count will notice, and that is the reason the
suppressor is not the default.

## Which clock

There are two time columns in the log and the reason is that the server has
three clocks that disagree.

```console runnable
$ psql -c "drop trigger au_skip on au_part"
DROP TRIGGER
```

```console runnable
$ cat times.sql
begin;
select pg_sleep(0.05) \g /dev/null
select now() = transaction_timestamp()            as now_is_the_transaction_time,
       statement_timestamp() > now()              as the_statement_is_later,
       clock_timestamp() > statement_timestamp()  as the_wall_is_later;
commit;
```

```console runnable
$ psql -q -tA -F '|' -f times.sql
t|t|t
```

The first is the transaction's own start, which the ordinary current time
function returns and which does not move for the length of the transaction. The
second is the current statement's start. The third is the actual wall clock,
read fresh every time it is called. Inside a transaction that has run anything
at all, all three differ.

Which one belongs in an audit row depends on the question. Watch what each one
does over one transaction of three statements.

```console runnable
$ psql -q -c "truncate audit.log"
```

```console runnable
$ psql -q -c "begin; insert into au_part values (30, 'first', 1); insert into au_part values (31, 'second', 2); update au_part set grams = 9 where id in (30, 31); commit"
```

```console runnable
$ psql -tA -F '|' -c "select count(*) as rows, count(distinct at) as transaction_times, count(distinct wall) as wall_times, count(distinct txid) as transactions from audit.log"
4|1|4|1
```

Four rows, one transaction time, four wall times, one transaction. The
transaction time is the same for every row the transaction wrote, which is what
makes it the right thing to group by: all four of these changes became visible
to everybody else at the same moment, because that is what a commit is. The
wall time differs per row, which makes it the right thing to order by within
the transaction, and the only way to tell which of two changes to the same row
came first.

```console runnable
$ psql -tA -c "select bool_and(wall >= at) as the_wall_is_never_before_the_transaction_time from audit.log"
t
```

The wall clock is never earlier than the transaction's own start, which is the
one relationship between the two you can rely on.

```console runnable
$ psql -q -c "truncate audit.log"
```

```console runnable
$ psql -c "insert into au_part values (40, 'x', 1), (41, 'y', 2), (42, 'z', 3)"
INSERT 0 3
```

```console runnable
$ psql -tA -F '|' -c "select count(*) as rows, count(distinct at) as transaction_times, count(distinct wall) as wall_times from audit.log"
3|1|3
```

The same shape inside one statement: three rows, one transaction time, three
wall times. So the transaction time cannot order rows within a statement
either, and a log that records only it cannot answer which of two rows of one
insert was written first. Keeping both columns costs sixteen bytes a row and
answers both questions, which is why both are there.

## Which user

A session has three identities and an audit row wants all three, because each
one answers a different question and the one most people reach for is the one
that can be changed.

The log's defaults read two of them, and the function reads the third from a
per session setting. Start with what the writing role can see of the log at
all.

```console runnable
$ psql -tA -F '|' -c "select has_schema_privilege('au_writer', 'audit', 'usage') as schema_usage, has_table_privilege('au_writer', 'audit.log', 'select') as can_read, has_table_privilege('au_writer', 'audit.log', 'insert') as can_insert"
f|f|f
```

Nothing. The role that is about to write to the audited table has no privilege
on the schema that holds the log, which means it cannot read the log, cannot
write to it, and cannot even look up its name. That is the arrangement you
want, and it is the arrangement the definer function makes possible.

```console runnable
$ psql -q -c "truncate audit.log"
```

```console runnable
$ psql -c "set role au_writer; insert into au_part values (50, 'by the writer', 1); reset role"
SET
INSERT 0 1
RESET
```

```console runnable
$ psql -tA -F '|' -c "select who, who_connected, op, new_row ->> 'name' as name from audit.log"
learner|learner|INSERT|by the writer
```

The write worked and an audit row exists, written by a role that cannot touch
the log, because the function ran as its owner. But look at what the row says
about who did it: both identities say the owner, not the writer.

This is the trap in the definer clause, and it is worth being exact about why.
Inside a definer function the current user is the function's owner, which is
the point of the clause. The connected user is unchanged by the clause, but it
is also unchanged by the role statement, so when an application connects as one
role and switches role per request, it reports the connection's role rather
than the request's. Neither of the two identities in the log is the role that
ran the statement.

```console runnable
$ psql -c "set role au_writer; select count(*) from audit.log"; echo "exit $?"
SET
ERROR:  permission denied for schema audit
LINE 1: set role au_writer; select count(*) from audit.log
                                                 ^
exit 1
```

And the writer still cannot read what was written about it, which is the half
of the arrangement that works.

The other design is an invoker function, which records the right role and pays
for it.

```console runnable
$ cat f2.sql
create function audit.record_invoker() returns trigger language plpgsql as $$
begin
  insert into audit.log (rel, op, new_row)
  values (tg_relid::regclass, tg_op, to_jsonb(new));
  return null;
end;
$$;
```

```console runnable
$ psql -f f2.sql
CREATE FUNCTION
```

```console runnable
$ psql -q -c "drop trigger au_log on au_part"
```

```console runnable
$ psql -c "create trigger au_log after insert on au_part for each row execute function audit.record_invoker()"
CREATE TRIGGER
```

```console runnable
$ psql -q -c "truncate audit.log"
```

```console runnable
$ psql -c "set role au_writer; insert into au_part values (51, 'by the writer', 1); reset role"; echo "exit $?"
SET
ERROR:  permission denied for schema audit
LINE 1: insert into audit.log (rel, op, new_row)
                    ^
QUERY:  insert into audit.log (rel, op, new_row)
  values (tg_relid::regclass, tg_op, to_jsonb(new))
CONTEXT:  PL/pgSQL function audit.record_invoker() line 3 at SQL statement
exit 1
```

```console runnable
$ psql -tA -F '|' -c "select (select count(*) from audit.log) as audit_rows, (select count(*) from au_part where id = 51) as base_rows"
0|0
```

Read that carefully, because it is the single most important failure mode of an
audit trigger. The writer's own insert was refused, with the error naming the
log and a context line naming the audit function, and the row is not in the
audited table either. An audit trigger the writer cannot run is not a trigger
that fails to audit; it is a trigger that stops the write. The first time
anybody meets this is in production, on the one role nobody tested with.

```console runnable
$ psql -c "grant usage on schema audit to au_writer"
GRANT
```

```console runnable
$ psql -c "grant insert on audit.log to au_writer"
GRANT
```

```console runnable
$ psql -c "grant usage on sequence audit.log_id_seq to au_writer"
GRANT
```

```console runnable
$ psql -c "set role au_writer; insert into au_part values (52, 'by the writer', 1); reset role"
SET
INSERT 0 1
RESET
```

```console runnable
$ psql -tA -F '|' -c "select who, who_connected, op, new_row ->> 'name' as name from audit.log order by id"
au_writer|learner|INSERT|by the writer
```

Now the log records the writing role in the first identity and the connected
role in the second, which is exactly what you wanted. The price arrives
immediately.

```console runnable
$ psql -c "set role au_writer; insert into audit.log (rel, op) values ('au_part', 'A LIE'); reset role"
SET
INSERT 0 1
RESET
```

```console runnable
$ psql -c "set role au_writer; delete from audit.log; reset role"; echo "exit $?"
SET
ERROR:  permission denied for table log
exit 1
```

```console runnable
$ psql -c "set role au_writer; update audit.log set op = 'CHANGED'; reset role"; echo "exit $?"
SET
ERROR:  permission denied for table log
exit 1
```

```console runnable
$ psql -tA -F '|' -c "select op, count(*) from audit.log group by op order by 1"
A LIE|1
INSERT|1
```

The writer can write a row into the audit log that is not true. It cannot
change or remove the rows that are there, because only the insert privilege was
granted, so the log is append only for that role by privilege alone. But an
append only log that anybody may append to is a log with forged rows in it, and
nothing in the log says which rows the trigger wrote.

So the two designs trade off exactly against each other. A definer function
keeps the writer away from the log and records the wrong identity. An invoker
function records the right identity and hands the writer the log. The way out
is the third identity, which is neither of the two the server tracks.

```console runnable
$ psql -q -c "drop trigger au_log on au_part"
```

```console runnable
$ psql -q -c "create trigger au_log after insert or update or delete on au_part for each row execute function audit.record()"
```

```console runnable
$ psql -q -c "truncate audit.log"
```

```console runnable
$ psql -q -c "begin; set local audit.app_user = 'alice'; insert into au_part values (60, 'for alice', 1); update au_part set grams = 2 where id = 60; commit"
```

```console runnable
$ psql -tA -F '|' -c "select count(*) as rows, count(distinct app_user) as app_users, min(app_user) as the_app_user, count(distinct who) as whos, min(who) as the_role from audit.log"
2|1|alice|1|learner
```

```console runnable
$ psql -tA -c "select current_setting('audit.app_user', true) is null as unset_in_a_new_session"
t
```

The application sets a session setting and the definer function reads it, so
the log holds the end user the application was acting for, the owner as the
role, and no privilege on the log for anybody but the owner. A setting of that
shape is not a privilege and cannot be trusted against the application itself,
but it is not meant to be: it answers which human the application said it was
acting for, which is the question an audit log is usually asked.

The setting is scoped to the transaction by the word local, and a new session
has none of it, which is the right default because a missing value should read
as unknown rather than as somebody else's name.

## Which name

The log stores the table in a column whose type prints a name and stores an
object identifier, which is convenient and has one consequence worth knowing
before you choose it.

```console runnable
$ psql -q -c "truncate audit.log"
```

```console runnable
$ psql -q -c "insert into au_part values (70, 'named', 1)"
```

```console runnable
$ psql -tA -F '|' -c "select rel::text as the_name, rel::oid = 'au_part'::regclass::oid as the_oid_matches from audit.log"
au_part|t
```

The name is right and the identifier matches the table. Now rename the table.

```console runnable
$ psql -c "alter table au_part rename to au_piece"
ALTER TABLE
```

```console runnable
$ psql -tA -c "select rel::text as what_the_old_row_says_now from audit.log"
au_piece
```

The audit row written before the rename now says the new name. Nothing about
the row changed; the column holds an identifier and the printing follows the
catalogue, so the log always shows a table's current name rather than the name
it had when the write happened. Whether that is what you want is a real
question with two defensible answers, and the point is to decide rather than to
discover it during an incident.

```console runnable
$ psql -c "alter table au_piece rename to au_part"
ALTER TABLE
```

```console runnable
$ psql -tA -c "select rel::text as and_now from audit.log"
au_part
```

The other end of the same property is worse.

```console runnable
$ psql -q -c "create table au_gone (id int primary key)"
```

```console runnable
$ psql -q -c "create trigger au_log after insert on au_gone for each row execute function audit.record()"
```

```console runnable
$ psql -q -c "insert into au_gone values (1)"
```

```console runnable
$ psql -tA -c "select rel::text from audit.log order by id"
au_part
au_gone
```

```console runnable
$ psql -c "drop table au_gone"
DROP TABLE
```

```console runnable
$ psql -tA -F '|' -c "select row_number() over (order by id) as n, rel::text ~ '^[0-9]+\$' as the_name_is_now_a_number from audit.log"
1|f
2|t
```

Once the table is dropped there is no catalogue row to print a name from, so
the column prints the bare number. Every audit row about that table is now
unreadable, and no part of the database will warn you, because an identifier
column has no foreign key to the catalogue.

```console runnable
$ psql -c "delete from audit.log where rel::oid not in (select oid from pg_class)"
DELETE 1
```

```console runnable
$ psql -tA -c "select count(*) as rows_left from audit.log"
1
```

So a log keyed on identifiers needs its own cleanup, and the cleanup is a
deletion of audit rows, which is exactly the thing an audit log is supposed not
to allow. The alternative is to store the name as text, which the trigger
already knows.

```console runnable
$ cat f3.sql
create function audit.record_by_name() returns trigger language plpgsql security definer as $$
begin
  insert into audit.log (rel, op, new_row)
  values (tg_relid::regclass, tg_op,
          jsonb_build_object('schema', tg_table_schema, 'table', tg_table_name));
  return null;
end;
$$;
```

```console runnable
$ psql -q -f f3.sql
```

```console runnable
$ psql -q -c "drop trigger au_log on au_part"
```

```console runnable
$ psql -q -c "create trigger au_log after insert on au_part for each row execute function audit.record_by_name()"
```

```console runnable
$ psql -q -c "truncate audit.log"
```

```console runnable
$ psql -q -c "insert into au_part values (80, 'by name', 1)"
```

```console runnable
$ psql -tA -F '|' -c "select new_row ->> 'schema' as the_schema, new_row ->> 'table' as the_table, rel::text as the_regclass from audit.log"
public|au_part|au_part
```

The schema and the table as plain text, which survive a drop and do not follow
a rename. The practical answer is to store both, since the identifier is what
you join on while the table exists and the text is what you read after it is
gone, and the pair costs twelve bytes.

## One transaction, one group

The third column of the when group is the transaction, and it is the column
that makes a log queryable rather than merely complete.

```console runnable
$ psql -tA -F '|' -c "select pg_typeof(pg_current_xact_id())::text as the_type, pg_current_xact_id() = pg_current_xact_id() as the_same_within_one_statement"
xid8|t
```

The identifier is its own type and does not move inside a statement. It is
worth knowing that reading it assigns a real transaction identifier to the
transaction, which an otherwise read only transaction would not have had; for
an audited write that has one anyway, so it costs nothing here.

```console runnable
$ psql -q -c "drop trigger au_log on au_part"
```

```console runnable
$ psql -q -c "create trigger au_log after insert or update or delete on au_part for each row execute function audit.record()"
```

```console runnable
$ psql -q -c "truncate audit.log"
```

```console runnable
$ psql -q -c "begin; insert into au_part values (90, 'a', 1); insert into au_part values (91, 'b', 2); delete from au_part where id = 90; commit"
```

```console runnable
$ psql -tA -F '|' -c "select count(*) as rows, count(distinct txid) as transactions from audit.log"
3|1
```

Three changes to two tables in one transaction, all carrying the same
identifier. That is how you answer what one unit of work did, which is the
question an audit log is most often asked and the one a row per change cannot
answer without it.

The other half of being inside the transaction is less convenient.

```console runnable
$ psql -q -c "truncate audit.log"
```

```console runnable
$ psql -q -c "begin; insert into au_part values (92, 'rolled back', 1); rollback"
```

```console runnable
$ psql -tA -F '|' -c "select (select count(*) from audit.log) as audit_rows, (select count(*) from au_part where id = 92) as base_rows"
0|0
```

The audit row went with the transaction that wrote it, because it was written
by the same transaction and a rollback takes everything. For consistency that
is correct: there is no change to audit, so there should be no audit row. For
an audit trail that is supposed to record attempts it is wrong, and there is no
arrangement of triggers that fixes it, because a trigger runs inside the
transaction by definition. Recording attempts means writing somewhere that is
not this database, which the module on [[monitoring]] covers from the logging
side.

## The writes it does not see

Four kinds of write reach a table without an after row trigger recording them.
The first is not one of them, which is worth proving because people assume it
is.

```console runnable
$ psql -q -c "truncate audit.log"
```

```console runnable
$ psql -c "\copy au_part from rows.tsv"
COPY 2
```

```console runnable
$ psql -tA -F '|' -c "select count(*) as audit_rows, count(distinct txid) as transactions, string_agg(new_row ->> 'name', ',' order by id) as names from audit.log"
2|1|from a file,also from a file
```

A bulk load fires the row trigger once per row, in one transaction, and the log
holds both rows with their values. So the fast path into a table is audited
exactly like the slow one.

The second is the one that matters.

```console runnable
$ psql -q -c "truncate audit.log"
```

```console runnable
$ psql -c "truncate au_part"
TRUNCATE TABLE
```

```console runnable
$ psql -tA -F '|' -c "select count(*) as audit_rows from audit.log"
0
```

Every row gone, nothing in the log. A truncate does not touch rows so a row
trigger is not called, which means a table protected by an audit trigger is not
protected against the one statement that empties it. This is the same boundary
the module's first lesson met from the row side, and here it has a fix.

```console runnable
$ cat f4.sql
create function audit.record_truncate() returns trigger language plpgsql security definer as $$
begin
  insert into audit.log (rel, op) values (tg_relid::regclass, tg_op);
  return null;
end;
$$;
```

```console runnable
$ psql -q -f f4.sql
```

```console runnable
$ psql -c "create trigger au_log_truncate after truncate on au_part for each statement execute function audit.record_truncate()"
CREATE TRIGGER
```

```console runnable
$ psql -q -c "insert into au_part values (1, 'shim', 2.5), (2, 'clip', 4.0)"
```

```console runnable
$ psql -q -c "truncate audit.log"
```

```console runnable
$ psql -c "truncate au_part"
TRUNCATE TABLE
```

```console runnable
$ psql -tA -F '|' -c "select rel::text, op, old_row is null as no_old, new_row is null as no_new from audit.log"
au_part|TRUNCATE|t|t
```

A statement level trigger on the truncate event, with a body that writes a row
holding no rows at all because there are none to hold. The log now records that
the table was emptied, by whom and when, which is all an audit log can say
about a truncate and is far better than silence. Every audit design should have
this trigger and most do not.

The third is replication.

```console runnable
$ psql -q -c "insert into au_part values (1, 'shim', 2.5)"
```

```console runnable
$ psql -q -c "truncate audit.log"
```

```console runnable
$ psql -q -c "begin; set local session_replication_role = replica; insert into au_part values (100, 'as a replica', 1); commit"
```

```console runnable
$ psql -tA -F '|' -c "select (select count(*) from audit.log) as audit_rows, (select count(*) from au_part where id = 100) as base_rows"
0|1
```

The row was written and nothing was logged, because an ordinary trigger does
not fire for a session in the replica role, which is the role a logical
replication apply worker runs in as the module on [[replication]] describes.
The fix is the always setting the module's first lesson read, and the reason it
is not the default is that an audit trigger on a replica would record changes
the primary already recorded.

The fourth is the simplest and the one with no fix.

```console runnable
$ psql -c "alter table au_part disable trigger au_log"
ALTER TABLE
```

```console runnable
$ psql -q -c "insert into au_part values (101, 'with it off', 1)"
```

```console runnable
$ psql -tA -F '|' -c "select tgname, tgenabled from pg_trigger where tgrelid = 'au_part'::regclass and not tgisinternal order by 1"
au_log|D
au_log_truncate|O
```

```console runnable
$ psql -tA -c "select count(*) as audit_rows from audit.log"
0
```

```console runnable
$ psql -c "alter table au_part enable trigger au_log"
ALTER TABLE
```

One statement turns the audit off, the write leaves no trace, and the only
place that records the gap is the trigger's own enabled column, which nothing
looks at. Anybody who may alter the table may do this, and the table definition
says nothing about it. An audit log is therefore evidence about the people who
did not have the privilege to turn it off, which is most people, and no
evidence at all about the ones who did.

## Making the log append only

Privileges made the log append only for the writing role. They cannot do the
same for the owner, because the owner may grant itself anything. A trigger can.

```console runnable
$ cat f5.sql
create function audit.append_only() returns trigger language plpgsql as $$
begin
  raise exception 'the audit log is append only, a % was attempted', tg_op
    using errcode = 'insufficient_privilege';
end;
$$;
```

```console runnable
$ psql -q -f f5.sql
```

```console runnable
$ psql -c "create trigger au_append_only before update or delete or truncate on audit.log execute function audit.append_only()"
CREATE TRIGGER
```

```console runnable
$ psql -tA -F '|' -c "select tgname, tgtype, tgtype & 1 as row_bit, tgtype & 2 as before_bit, tgtype & 8 as delete_bit, tgtype & 16 as update_bit, tgtype & 32 as truncate_bit from pg_trigger where tgname = 'au_append_only'"
au_append_only|58|0|2|8|16|32
```

One statement level trigger covering three events, with a type column of fifty
eight, which is the before bit and the delete and update and truncate bits with
the row bit at zero. There is no row to look at and no need for one, since the
body refuses whatever it is called for.

```console runnable
$ psql -q -c "insert into au_part values (102, 'to be logged', 1)"
```

```console runnable
$ psql -c "delete from audit.log"; echo "exit $?"
ERROR:  the audit log is append only, a DELETE was attempted
CONTEXT:  PL/pgSQL function audit.append_only() line 3 at RAISE
exit 1
```

```console runnable
$ psql -c "update audit.log set op = 'CHANGED'"; echo "exit $?"
ERROR:  the audit log is append only, a UPDATE was attempted
CONTEXT:  PL/pgSQL function audit.append_only() line 3 at RAISE
exit 1
```

```console runnable
$ psql -c "truncate audit.log"; echo "exit $?"
ERROR:  the audit log is append only, a TRUNCATE was attempted
CONTEXT:  PL/pgSQL function audit.append_only() line 3 at RAISE
exit 1
```

```console runnable
$ psql -tA -F '|' -c "select count(*) > 0 as the_log_is_still_there, (select rolsuper from pg_roles where rolname = current_user) as and_the_owner_is_a_superuser from audit.log"
t|t
```

Three refusals and the log intact, and the role that was refused is a
superuser. A privilege check is something a superuser passes and a trigger is
something a superuser runs, which is the one way to put a rule in front of an
owner. It is also the reason a trigger is not a security boundary, because the
same role can take it off.

```console runnable
$ psql -c "alter table audit.log disable trigger au_append_only"
ALTER TABLE
```

```console runnable
$ psql -c "truncate audit.log"
TRUNCATE TABLE
```

```console runnable
$ psql -c "alter table audit.log enable trigger au_append_only"
ALTER TABLE
```

Two statements and the log is gone. So the trigger is a guard against mistakes
rather than against intent, which is a real and useful thing to be: it stops
the migration script that deletes from the wrong table, and it does not stop
anybody who means it. A log that has to survive its own owner has to be
somewhere the owner is not, which means a second database, a write only sink,
or the server log.

## What it costs

```console runnable
$ psql -q -c "alter table audit.log disable trigger au_append_only"
```

```console runnable
$ psql -q -c "select pg_stat_reset()" > /dev/null
```

```console runnable
$ psql -c "set track_functions = 'all'" -c "insert into au_part select g, 'row ' || g, g / 2.0 from generate_series(1000, 1999) g"
SET
INSERT 0 1000
```

```console runnable
$ psql -tA -F '|' -c "select p.proname, s.calls from pg_stat_user_functions s join pg_proc p on p.oid = s.funcid join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'audit' order by 1"
record|1000
```

One call per row, which is the number to carry around. An audit trigger is not
a feature with a fixed cost but a multiplier on every write.

```console runnable
$ psql -tA -F '|' -c "select (select count(*) from au_part) as base_rows, (select count(*) from audit.log) as audit_rows, pg_total_relation_size('audit.log') > pg_total_relation_size('au_part') as the_log_is_bigger"
1004|1000|t
```

A row in the log for every row in the table, and the log is larger than the
table it audits, because each of its rows holds two copies of a row of the
table plus twelve columns of its own. A table with an audit trigger is at least
three times the storage of the same table without one, and the log grows
without bound while the table does not.

```console runnable
$ psql -q -c "create trigger au_log1 after insert on au_t1 for each row execute function audit.record()"
```

```console runnable
$ cat timing.sql
do $$
declare
  s timestamptz; a numeric; b numeric;
begin
  s := clock_timestamp();
  insert into au_t1 select g, 'row ' || g, g / 2.0 from generate_series(1, 50000) g;
  a := extract(epoch from clock_timestamp() - s);
  s := clock_timestamp();
  insert into au_t2 select g, 'row ' || g, g / 2.0 from generate_series(1, 50000) g;
  b := extract(epoch from clock_timestamp() - s);
  raise notice 'the audited insert is slower: %', a > b;
  raise notice 'it is more than twice as slow: %', a > 2 * b;
end;
$$;
```

```console runnable
$ psql -q -f timing.sql
psql:timing.sql:14: NOTICE:  the audited insert is slower: t
psql:timing.sql:14: NOTICE:  it is more than twice as slow: t
```

```console runnable
$ psql -tA -F '|' -c "select (select count(*) from au_t1) as audited_rows, (select count(*) from au_t2) as plain_rows"
50000|50000
```

Two comparisons rather than two numbers, because the numbers move: the audited
insert is slower, and it is more than twice as slow over fifty thousand rows.
That is the shape to expect from one procedural language call and one insert
per row, and it is why an audit trigger on a table that takes bulk loads is a
decision about the load rather than about the audit.

## The same job in MySQL

MySQL has row triggers and nothing generic to put in them. There is no whole
row variable, so every column of every audited table has to be named in the
body, and there is no procedural language function to share between tables, so
each table needs its own set.

```console runnable
$ cat m1.sql
delimiter $$
create trigger au_ins after insert on au_part for each row
begin
  insert into au_log (who, who_connected, rel, op, old_row, new_row)
  values (current_user(), user(), 'au_part', 'INSERT', null,
    json_object('id', new.id, 'name', new.name, 'grams', new.grams));
end$$
create trigger au_upd after update on au_part for each row
begin
  insert into au_log (who, who_connected, rel, op, old_row, new_row)
  values (current_user(), user(), 'au_part', 'UPDATE',
    json_object('id', old.id, 'name', old.name, 'grams', old.grams),
    json_object('id', new.id, 'name', new.name, 'grams', new.grams));
end$$
create trigger au_del after delete on au_part for each row
begin
  insert into au_log (who, who_connected, rel, op, old_row, new_row)
  values (current_user(), user(), 'au_part', 'DELETE',
    json_object('id', old.id, 'name', old.name, 'grams', old.grams), null);
end$$
delimiter ;
```

```console runnable
$ mysql learner < m1.sql; echo "exit $?"
exit 0
```

```console runnable
$ mysql learner -NB -e "select trigger_name, event_manipulation, action_orientation, action_timing, definer from information_schema.triggers where trigger_schema = 'learner' order by trigger_name"
au_del	DELETE	ROW	AFTER	learner@localhost
au_ins	INSERT	ROW	AFTER	learner@localhost
au_upd	UPDATE	ROW	AFTER	learner@localhost
```

Three triggers for one table, one per event, all at row level, each naming
every column twice. The definer column is the account the trigger runs as,
which is MySQL's version of the clause Postgres writes on the function, and
there is no invoker option for a trigger at all.

```console runnable
$ mysql learner -e "insert into au_part values (3, 'peg', 1.25)"; echo "exit $?"
exit 0
```

```console runnable
$ mysql learner -e "update au_part set name = 'PEG', grams = 1.5 where id = 3"; echo "exit $?"
exit 0
```

```console runnable
$ mysql learner -e "delete from au_part where id = 1"; echo "exit $?"
exit 0
```

```console runnable
$ mysql learner -NB -e "select id, rel, op, old_row is null as no_old, new_row is null as no_new from au_log order by id"
1	au_part	INSERT	1	0
2	au_part	UPDATE	0	0
3	au_part	DELETE	0	1
```

```console runnable
$ mysql learner -NB -e "select json_pretty(new_row) from au_log where op = 'INSERT'"
{\n  "id": 3,\n  "name": "peg",\n  "grams": 1.25\n}
```

The same three rows with the same shape, built by three times the code.

```console runnable
$ mysql learner -NB -e "select count(distinct who) as whos, count(distinct who_connected) as connecteds, min(who) = min(who_connected) as the_two_agree, min(who) as the_one_value from au_log"
1	1	1	learner@localhost
```

Both identities report the same account here because the trigger's definer is
the connecting account. The first of the two is the definer, exactly as in a
Postgres definer function, and the second is the connected account, so the
distinction exists and has the same consequence; it is only invisible when the
two are the same.

```console runnable
$ mysql learner -e "insert into au_log (who, who_connected, rel, op, new_row) values ('x', 'y', 'au_part', 'TEST', json_object('all', new))"; echo "exit $?"
ERROR 1054 (42S22) at line 1: Unknown column 'new' in 'field list'
exit 1
```

There is no way to write the generic version. A trigger body cannot refer to
the new row as a whole, which is the one line of the Postgres function that
made it generic, so every table gets its own three triggers and every column
added to a table means editing three bodies.

```console runnable
$ mysql learner -e "truncate au_log"
```

```console runnable
$ mysql learner -e "insert into au_part values (90, 'a', 1), (91, 'b', 2), (92, 'c', 3)"
```

```console runnable
$ mysql learner -NB -e "select count(*) as n, count(distinct at) as distinct_times from au_log"
3	1
```

One statement, three rows, one time, which is the same scoping Postgres gives
its transaction clock. There is no second clock to read, so a MySQL audit log
cannot order rows within a statement.

```console runnable
$ mysql learner -e "truncate au_log; truncate au_part"
```

```console runnable
$ mysql learner -NB -e "select count(*) as audit_rows_after_a_truncate from au_log"
0
```

```console runnable
$ mysql learner -e "create trigger au_tr after truncate on au_part for each statement set @x = 1"; echo "exit $?"
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'truncate on au_part for each statement set @x = 1' at line 1
exit 1
```

The same blind spot and no fix. A truncate empties the table and logs nothing,
and the truncate event does not exist in the trigger syntax, so the statement
that destroys the most data is the one statement that cannot be audited by a
trigger at all.

## The same job in SQLite

SQLite holds the statements in the trigger rather than in a function, so there
is nothing to create first and nothing to share.

```console runnable
$ cat s1.sql
create trigger au_ins after insert on au_part
begin
  insert into au_log (rel, op, old_row, new_row)
  values ('au_part', 'INSERT', null,
    json_object('id', new.id, 'name', new.name, 'grams', new.grams));
end;
create trigger au_upd after update on au_part
begin
  insert into au_log (rel, op, old_row, new_row)
  values ('au_part', 'UPDATE',
    json_object('id', old.id, 'name', old.name, 'grams', old.grams),
    json_object('id', new.id, 'name', new.name, 'grams', new.grams));
end;
create trigger au_del after delete on au_part
begin
  insert into au_log (rel, op, old_row, new_row)
  values ('au_part', 'DELETE',
    json_object('id', old.id, 'name', old.name, 'grams', old.grams), null);
end;
```

```console runnable
$ sqlite3 au.db < s1.sql; echo "exit $?"
exit 0
```

```console runnable
$ sqlite3 -table au.db "select name, tbl_name from sqlite_schema where type = 'trigger' order by name"
+--------+----------+
|  name  | tbl_name |
+--------+----------+
| au_del | au_part  |
| au_ins | au_part  |
| au_upd | au_part  |
+--------+----------+
```

Three triggers, every column named, and the JSON building function doing the
same job it does in the other two engines.

```console runnable
$ sqlite3 au.db "insert into au_part values (3, 'peg', 1.25); update au_part set name = 'PEG' where id = 3; delete from au_part where id = 1;"; echo "exit $?"
exit 0
```

```console runnable
$ sqlite3 -table au.db "select id, op, old_row is null as no_old, new_row is null as no_new from au_log order by id"
+----+--------+--------+--------+
| id |   op   | no_old | no_new |
+----+--------+--------+--------+
| 1  | INSERT | 1      | 0      |
| 2  | UPDATE | 0      | 0      |
| 3  | DELETE | 0      | 1      |
+----+--------+--------+--------+
```

```console runnable
$ sqlite3 au.db "select new_row from au_log where op = 'INSERT';"
{"id":3,"name":"peg","grams":1.25}
```

Identical readings from a file with no server in it.

```console runnable
$ sqlite3 au.db "insert into au_log (rel, op, new_row) values ('au_part', 'TEST', json_object('all', new));"; echo "exit $?"
Error: in prepare, no such column: new
  ow) values ('au_part', 'TEST', json_object('all', new));
                                      error here ---^
exit 1
```

The same refusal as MySQL for the same reason, so the generic form is a
Postgres feature rather than a SQL one.

```console runnable
$ sqlite3 -table au.db "select count(*) as functions_naming_a_user from pragma_function_list where name like '%user%'"
+-------------------------+
| functions_naming_a_user |
+-------------------------+
| 0                       |
+-------------------------+
```

That number is the shortest way to say what SQLite cannot audit. A database is
a file and the only access control is the operating system's permissions on it,
so there is no user to record and no function that names one. An audit log in a
SQLite file records what was done and not who did it, and the who has to come
from the application.

```console runnable
$ sqlite3 au.db "delete from au_log;"
```

```console runnable
$ sqlite3 au.db "insert into au_part values (90, 'a', 1), (91, 'b', 2), (92, 'c', 3);"
```

```console runnable
$ sqlite3 -table au.db "select count(*) as n, count(distinct at) as distinct_times from au_log"
+---+----------------+
| n | distinct_times |
+---+----------------+
| 3 | 1              |
+---+----------------+
```

One statement, three rows, one time, because the current time is evaluated once
per statement here too, at a resolution of a thousandth of a second that still
cannot tell the three apart.

```console runnable
$ sqlite3 -table au.db "select count(*) as rows_in_the_table from au_part"
+-------------------+
| rows_in_the_table |
+-------------------+
| 5                 |
+-------------------+
```

```console runnable
$ sqlite3 au.db "delete from au_log; delete from au_part;"
```

```console runnable
$ sqlite3 -table au.db "select count(*) as audit_rows_after_every_row_was_deleted from au_log"
+----------------------------------------+
| audit_rows_after_every_row_was_deleted |
+----------------------------------------+
| 5                                      |
+----------------------------------------+
```

```console runnable
$ sqlite3 au.db "create trigger au_tr after truncate on au_part begin select 1; end;"; echo "exit $?"
Error: in prepare, near "truncate": syntax error
  create trigger au_tr after truncate on au_part begin select 1; end;
               error here ---^
exit 1
```

And the blind spot the other two engines share is not a blind spot here,
because there is no truncate statement: deleting every row is a delete, every
row fires the row trigger, and the audit log holds all five. The one statement
that defeats an audit trigger in Postgres and in MySQL does not exist in the
engine with the fewest features, which is the kind of thing worth noticing
about features.

## What to remember

An audit table is one trigger function, one log table, and six decisions. The
function is the easy part.

Convert the row variables to JSON and the function needs no column names, which
is what lets one function audit every table in the database. Read the table from
the trigger's own relation identifier.

A row trigger records writes rather than changes. An update that changed nothing
still leaves an audit row, and the built in suppressor is the one line fix, at
the cost of a command tag that now says zero rows.

Store two clocks. The transaction time is the same for every row of a
transaction and is the right thing to group by; the wall clock differs per row
and is the only thing that can order them.

Store three identities and understand each. A definer function records its
owner rather than the writer. An invoker function records the writer and needs
the writer to hold privileges on the log, which both lets it forge rows and,
without the grant, makes the audit trigger fail the write.

The identifier column follows a rename and prints a bare number once the table
is dropped, so store the schema and table as text beside it.

Four writes escape an after row trigger. A bulk load does not; a truncate, the
replica role, and a disabled trigger do. Add a statement level truncate trigger,
because the statement that empties the table is the one worth recording.

A trigger on the log can refuse an update, a delete and a truncate, and it stops
a superuser, which no privilege does. It does not stop the same superuser
turning it off, so it guards against mistakes rather than against intent.

The cost is one function call and one insert per row, and a log larger than the
table it audits.

MySQL and SQLite do the same job with three triggers per table and every column
named twice, because neither has a whole row variable. MySQL cannot audit a
truncate at all. SQLite has no user to record and no truncate to miss.

```quiz
id: au-q1
question: What makes one trigger function able to audit tables with different columns?
options:
  - text: Converting the row variables to JSON, which gives a key per column whatever the columns are
    correct: true
    explain: A record cast to JSON produces an object with one key per column of that record, so the body never names a column and the same function handles a three column table and a thirty column one.
  - text: Declaring the function with a variadic argument list so each trigger passes its own column names
    why: A trigger function takes no arguments in its declaration, and the arguments a trigger does pass arrive as text in a separate array rather than as a column list the body can use to read values.
  - text: Creating the function once per table with the column names filled in by the server
    why: There is one function in the catalogue and two triggers pointing at it, which the catalogue reading shows directly.
  - text: Reading the column names from the catalogue inside the body and building a statement from them
    why: Nothing in the body touches the catalogue; the conversion to JSON does the whole job in one expression.
```

```quiz
id: au-q2
question: An update sets every column to the value it already had. What does an audit trigger built on an after row trigger record?
options:
  - text: One row, with the list of changed columns null and the two JSON rows equal to each other
    correct: true
    explain: The command tag says one row because one row matched and was rewritten, so the after row trigger fired; the difference is empty, which is why an audit on a row trigger records writes rather than changes.
  - text: Nothing, because the server skips a row whose values do not change
    why: The server rewrites the row and reports one row in the tag; only the built in suppressor as a before trigger stops it.
  - text: One row, with both JSON rows null because there was nothing to record
    why: Both rows are present and equal; the operation decides which of the pair exists, and an update has both.
  - text: An error, because the comparison of a null column against itself is undefined
    why: The comparison in the body is the one that treats two nulls as equal, which is exactly why a column null before and after is not reported.
```

```quiz
id: au-q3
question: Why does the log carry both a transaction time and a wall clock time?
options:
  - text: The transaction time is identical for every row the transaction wrote and groups them; the wall clock differs per row and orders them
    correct: true
    explain: One transaction of three statements produced four rows with one transaction time and four wall times, so neither column answers both questions and keeping both costs sixteen bytes a row.
  - text: One is in the session time zone and the other is in UTC
    why: Both columns have the same type and the same zone handling; the difference is when the value is taken, not how it is stored.
  - text: The wall clock is a fallback in case the transaction has not started yet
    why: A trigger body is always inside a transaction, so the transaction time is always available.
  - text: The transaction time is cheap to read and the wall clock is only filled in for updates
    why: Both are defaults on the table and both are evaluated for every row of every operation.
```

```quiz
id: au-q4
question: An audit trigger function is declared SECURITY DEFINER. What does the current user column of the log then hold?
options:
  - text: The function's owner, for every write by every role
    correct: true
    explain: That is what the clause does, and it is also the trap, since the writer needs no privilege on the log and the log cannot say who wrote the row. The connected user is also unchanged by a role statement, so neither built in identity is the role that ran the statement.
  - text: The role that ran the statement, since the trigger fires in that role's session
    why: Inside a definer function the current user is the owner; only an invoker function reports the writing role.
  - text: Null, because a definer function has no current user
    why: It has one and reports it; the reading shows the owner's name in both identity columns.
  - text: The owner for an insert and the writer for an update, depending on the operation
    why: The clause has nothing to do with the operation; the identity is the same for all three.
```

```quiz
id: au-q5
question: The audit function is an invoker function and the writing role has no privilege on the log's schema. What happens to the writer's insert?
options:
  - text: It is refused, with the error naming the log and a context line naming the audit function, and nothing is written to the audited table either
    correct: true
    explain: The trigger runs inside the writer's transaction with the writer's privileges, so its failure aborts the whole statement. An audit trigger the writer cannot run is a trigger that stops the write.
  - text: It succeeds and simply writes no audit row
    why: A trigger function's error is the statement's error; there is no mode in which a failed trigger is skipped.
  - text: It succeeds and the audit row is written by the log's owner instead
    why: That is what the definer clause does, and this function does not have it.
  - text: It is refused but the base row is written, since the trigger fires after the insert
    why: The after trigger runs in the same transaction, so its error rolls back the insert; the base row count afterwards is zero.
```

```quiz
id: au-q6
question: The log stores the audited table in a column whose type prints a name. What happens to old audit rows when that table is renamed, and when it is dropped?
options:
  - text: They print the new name after a rename, and a bare number after a drop
    correct: true
    explain: The column holds an object identifier and the printing follows the catalogue, so a log always shows the current name; once there is no catalogue row the identifier itself is printed, and no foreign key exists to warn you.
  - text: They keep the old name in both cases, since the value was recorded at write time
    why: The reading shows the old audit row printing the new name immediately after the rename.
  - text: The rename is refused while audit rows reference the table
    why: There is no dependency between an identifier column and the catalogue, so the rename and the drop both succeed.
  - text: They print the new name after a rename and are deleted automatically on a drop
    why: The rows remain; cleaning them up is a deletion somebody has to write, which is itself a write an audit log should not allow.
```

```quiz
id: au-q7
question: Which of these writes does an after row audit trigger fail to record?
options:
  - text: A truncate, because it does not touch rows
    correct: true
    explain: Every row goes and the log stays empty, which is why a complete audit design adds a statement level trigger on the truncate event; that trigger records the table, the operation and the time, which is everything there is to say about a truncate.
  - text: A bulk load from a file
    why: A load fires the row trigger once per row in one transaction, and the log holds every row with its values.
  - text: An update that changes one column of one row
    why: That is the ordinary case and it is recorded with the column that changed.
  - text: A delete of every row one statement at a time
    why: A delete touches rows, so the trigger fires for each of them.
```

```quiz
id: au-q8
question: A trigger on the log refuses every update, delete and truncate. Who can still empty it?
options:
  - text: Anybody who may alter the log, by disabling the trigger first
    correct: true
    explain: The trigger stops a superuser, which no privilege does, but the same role can turn it off in one statement and truncate it in the next. It guards against mistakes rather than against intent, and a log that must survive its owner has to live somewhere the owner is not.
  - text: Nobody, which is what makes a trigger a security boundary
    why: The two statements that disable it and empty it are in the lesson's own reading.
  - text: Only a role holding the delete privilege on the log
    why: The trigger refuses the delete whatever privileges the role holds, which is the whole point of using one.
  - text: Only the role that created the trigger, by name
    why: The check is about who may alter the table, not about who created the trigger.
```

```quiz
id: au-q9
question: Why do MySQL and SQLite need three triggers per audited table where Postgres needs one function?
options:
  - text: Neither has a whole row variable, so every column has to be named in every body
    correct: true
    explain: An attempt to use the new row as a value is refused in both engines with a message saying there is no such column, which is the one line that makes the Postgres function generic; without it each table gets its own set and every column added means editing three bodies.
  - text: Neither supports a trigger covering more than one event
    why: That is true of both and is the smaller half of the reason; the blocking problem is that a body cannot refer to the row as a whole.
  - text: Neither has a JSON building function to store the row with
    why: Both have one and both use it in the lesson; what they lack is a way to hand it the whole row.
  - text: Both require a separate trigger per column being audited
    why: A trigger covers the table, not a column; the count of three is one per event.
```

```task
id: p-au-generic
title: "One function for any table"
folder: /home/learner/lab/au-generic
timeout: 300
setup: |
  mkdir -p /home/learner/lab/au-generic
  cd /home/learner/lab/au-generic
  rm -f log.txt rows.txt changed.txt clocks.txt
goal: |
  Build a schema for the log and one trigger function that works on any table, and read what it records.

  1. `log.txt` -- the columns of the log table, the two audited tables and their columns, the catalogue row of the function, and the two triggers with their type column
  2. `rows.txt` -- the command tags of four writes, the audit rows they left, both pretty JSON shapes, and the tally of tables and operations and rows
  3. `changed.txt` -- the two column diff of an update, an update that changed nothing, and the same update with the redundant update suppressor in front of it
  4. `clocks.txt` -- the three clocks compared, one transaction of three statements, and one statement of three rows
hints:
  - 'to_jsonb(new) turns any row into a jsonb document, so one function fits every table'
  - 'tg_relid::regclass is the table the trigger fired on, and tg_op is the operation'
  - 'an update that changed nothing is still an update, and suppress_redundant_updates_trigger() is the before trigger that stops it'
  - 'now() is the transaction clock, statement_timestamp() the statement clock and clock_timestamp() the wall clock'
solution: |
  cd /home/learner/lab/au-generic
  rm -f log.txt rows.txt changed.txt clocks.txt
  psql -q -c "drop schema if exists aa_audit cascade" 2>/dev/null
  psql -q -c "drop table if exists aa_part, aa_bin cascade" 2>/dev/null
  psql -q -c "create schema aa_audit"
  psql -q -c "create table aa_bin (id int primary key, label text, capacity int)"
  psql -q -c "create table aa_part (id int primary key, name text, grams numeric)"
  psql -q -c "insert into aa_bin values (1, 'red', 10), (2, 'blue', 20)"
  psql -q -c "insert into aa_part values (1, 'shim', 2.5), (2, 'clip', 4.0)"
  cat > log.sql <<'A1EOF'
  create table aa_audit.log (
    id      bigserial primary key,
    at      timestamptz not null default now(),
    wall    timestamptz not null default clock_timestamp(),
    txid    bigint      not null default pg_current_xact_id()::text::bigint,
    who     text        not null default current_user,
    rel     regclass    not null,
    op      text        not null,
    old_row jsonb,
    new_row jsonb,
    changed jsonb
  );
  A1EOF
  psql -q -f log.sql
  cat > f1.sql <<'A2EOF'
  create function aa_audit.record() returns trigger language plpgsql security definer as $$
  declare
    o jsonb := case when tg_op = 'INSERT' then null else to_jsonb(old) end;
    n jsonb := case when tg_op = 'DELETE' then null else to_jsonb(new) end;
  begin
    insert into aa_audit.log (rel, op, old_row, new_row, changed)
    values (tg_relid::regclass, tg_op, o, n,
      case when tg_op = 'UPDATE' then
        (select jsonb_object_agg(k, jsonb_build_array(o -> k, n -> k))
           from jsonb_object_keys(n) k
          where o -> k is distinct from n -> k)
      end);
    return null;
  end;
  $$;
  A2EOF
  psql -q -f f1.sql
  psql -q -c "create trigger aa_log after insert or update or delete on aa_part for each row execute function aa_audit.record()"
  psql -q -c "create trigger aa_log after insert or update or delete on aa_bin for each row execute function aa_audit.record()"
  echo "the columns of the log:" > log.txt
  psql -tA -F '|' -c "select ordinal_position, column_name, data_type from information_schema.columns where table_schema = 'aa_audit' and table_name = 'log' order by 1" >> log.txt
  echo "the two tables being audited:" >> log.txt
  psql -tA -F '|' -c "select table_name, string_agg(column_name, ',' order by ordinal_position) as columns from information_schema.columns where table_schema = 'public' and table_name in ('aa_bin', 'aa_part') group by 1 order by 1" >> log.txt
  echo "the function and the two triggers:" >> log.txt
  psql -tA -F '|' -c "select proname, prosecdef as definer, prorettype::regtype::text as returns, pronargs as args from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'aa_audit'" >> log.txt
  psql -tA -F '|' -c "select tgname, tgrelid::regclass::text as on_table, tgfoid::regprocedure::text as calls, tgtype from pg_trigger where tgname = 'aa_log' order by 2" >> log.txt
  echo "three writes on one table and one on the other:" > rows.txt
  psql -tA -c "insert into aa_part values (3, 'peg', 1.25)" >> rows.txt
  psql -tA -c "update aa_part set name = 'PEG', grams = 1.5 where id = 3" >> rows.txt
  psql -tA -c "delete from aa_part where id = 1" >> rows.txt
  psql -tA -c "insert into aa_bin values (3, 'green', 30)" >> rows.txt
  psql -tA -F '|' -c "select id, rel::text, op, old_row is null as no_old, new_row is null as no_new from aa_audit.log order by id" >> rows.txt
  echo "the two shapes stored by one function:" >> rows.txt
  psql -tA -c "select jsonb_pretty(new_row) from aa_audit.log where rel::text = 'aa_bin'" >> rows.txt
  psql -tA -c "select jsonb_pretty(old_row) from aa_audit.log where op = 'DELETE'" >> rows.txt
  psql -tA -F '|' -c "select count(distinct rel) as tables, count(distinct op) as operations, count(*) as rows from aa_audit.log" >> rows.txt
  echo "what changed:" > changed.txt
  psql -tA -c "select jsonb_pretty(changed) from aa_audit.log where op = 'UPDATE'" >> changed.txt
  echo "an update that changed nothing:" >> changed.txt
  psql -q -c "truncate aa_audit.log"
  psql -tA -c "update aa_part set grams = grams where id = 2" >> changed.txt
  psql -tA -F '|' -c "select op, changed is null as nothing_changed, old_row = new_row as the_rows_are_equal from aa_audit.log" >> changed.txt
  echo "the same update with the suppressor in front:" >> changed.txt
  psql -q -c "create trigger aa_skip before update on aa_part for each row execute function suppress_redundant_updates_trigger()"
  psql -q -c "truncate aa_audit.log"
  psql -tA -c "update aa_part set grams = grams where id = 2" >> changed.txt
  psql -tA -c "select count(*) as audit_rows from aa_audit.log" >> changed.txt
  psql -tA -c "update aa_part set grams = 7 where id = 2" >> changed.txt
  psql -tA -c "select count(*) as audit_rows from aa_audit.log" >> changed.txt
  psql -q -c "drop trigger aa_skip on aa_part"
  cat > times.sql <<'A3EOF'
  begin;
  select pg_sleep(0.05) \g /dev/null
  select now() = transaction_timestamp()            as now_is_the_transaction_time,
         statement_timestamp() > now()              as the_statement_is_later,
         clock_timestamp() > statement_timestamp()  as the_wall_is_later;
  commit;
  A3EOF
  echo "the three clocks inside one transaction:" > clocks.txt
  psql -q -tA -F '|' -f times.sql >> clocks.txt
  echo "one transaction of three statements:" >> clocks.txt
  psql -q -c "truncate aa_audit.log"
  psql -q -c "begin; insert into aa_part values (30, 'first', 1); insert into aa_part values (31, 'second', 2); update aa_part set grams = 9 where id in (30, 31); commit"
  psql -tA -F '|' -c "select count(*) as rows, count(distinct at) as transaction_times, count(distinct wall) as wall_times, count(distinct txid) as transactions from aa_audit.log" >> clocks.txt
  psql -tA -c "select bool_and(wall >= at) as the_wall_is_never_before_the_transaction_time from aa_audit.log" >> clocks.txt
  echo "one statement of three rows:" >> clocks.txt
  psql -q -c "truncate aa_audit.log"
  psql -tA -c "insert into aa_part values (40, 'x', 1), (41, 'y', 2), (42, 'z', 3)" >> clocks.txt
  psql -tA -F '|' -c "select count(*) as rows, count(distinct at) as transaction_times, count(distinct wall) as wall_times from aa_audit.log" >> clocks.txt
checks:
  - name: "log.txt"
    run: cd /home/learner/lab/au-generic && test -s log.txt && cat log.txt
    expect: |
      the columns of the log:
      1|id|bigint
      2|at|timestamp with time zone
      3|wall|timestamp with time zone
      4|txid|bigint
      5|who|text
      6|rel|regclass
      7|op|text
      8|old_row|jsonb
      9|new_row|jsonb
      10|changed|jsonb
      the two tables being audited:
      aa_bin|id,label,capacity
      aa_part|id,name,grams
      the function and the two triggers:
      record|t|trigger|0
      aa_log|aa_bin|aa_audit.record()|29
      aa_log|aa_part|aa_audit.record()|29
  - name: "rows.txt"
    run: cd /home/learner/lab/au-generic && test -s rows.txt && cat rows.txt
    expect: |
      three writes on one table and one on the other:
      INSERT 0 1
      UPDATE 1
      DELETE 1
      INSERT 0 1
      1|aa_part|INSERT|t|f
      2|aa_part|UPDATE|f|f
      3|aa_part|DELETE|f|t
      4|aa_bin|INSERT|t|f
      the two shapes stored by one function:
      {
          "id": 3,
          "label": "green",
          "capacity": 30
      }
      {
          "id": 1,
          "name": "shim",
          "grams": 2.5
      }
      2|3|4
  - name: "changed.txt"
    run: cd /home/learner/lab/au-generic && test -s changed.txt && cat changed.txt
    expect: |
      what changed:
      {
          "name": [
              "peg",
              "PEG"
          ],
          "grams": [
              1.25,
              1.5
          ]
      }
      an update that changed nothing:
      UPDATE 1
      UPDATE|t|t
      the same update with the suppressor in front:
      UPDATE 0
      0
      UPDATE 1
      1
  - name: "clocks.txt"
    run: cd /home/learner/lab/au-generic && test -s clocks.txt && cat clocks.txt
    expect: |
      the three clocks inside one transaction:
      t|t|t
      one transaction of three statements:
      4|1|4|1
      t
      one statement of three rows:
      INSERT 0 3
      3|1|3
```
```task
id: p-au-who
title: "Which user, and which name"
folder: /home/learner/lab/au-who
timeout: 300
setup: |
  mkdir -p /home/learner/lab/au-who
  cd /home/learner/lab/au-who
  rm -f definer.txt invoker.txt app.txt name.txt
goal: |
  Audit a table a second role writes to, and find out whose name ends up in the log and what the table is called there.

  1. `definer.txt` -- what the writer may do to the log, the identities a definer function records, and the refusal the writer meets reading the log
  2. `invoker.txt` -- the refusal the writer's own write meets with an invoker function, the grants that fix it, and what the writer can then do to the log
  3. `app.txt` -- the application's own user carried through a per transaction setting
  4. `name.txt` -- the name the log stores through a rename and a drop, and the text form instead
hints:
  - 'a security definer function runs as its owner, so the writer needs no privilege on the log at all'
  - 'current_user is the role whose privileges are in use and session_user is the role that connected'
  - 'current_setting(name, true) returns null rather than an error when the setting was never set'
  - 'a regclass column is an oid that prints as a name, so it follows a rename and outlives nothing'
solution: |
  cd /home/learner/lab/au-who
  rm -f definer.txt invoker.txt app.txt name.txt
  psql -q -c "drop schema if exists ab_audit cascade" 2>/dev/null
  psql -q -c "drop table if exists ab_part, ab_gone cascade" 2>/dev/null
  psql -q -c "drop owned by ab_writer" 2>/dev/null
  psql -q -c "drop role if exists ab_writer" 2>/dev/null
  psql -q -c "create role ab_writer"
  psql -q -c "create schema ab_audit"
  psql -q -c "create table ab_part (id int primary key, name text, grams numeric)"
  psql -q -c "insert into ab_part values (1, 'shim', 2.5), (2, 'clip', 4.0)"
  psql -q -c "grant usage on schema public to ab_writer"
  psql -q -c "grant select, insert, update, delete on ab_part to ab_writer"
  psql -q -c "create table ab_audit.log (id bigserial primary key, who text not null default current_user, who_connected text not null default session_user, app_user text, rel regclass not null, op text not null, new_row jsonb)"
  cat > f1.sql <<'B1EOF'
  create function ab_audit.definer_record() returns trigger language plpgsql security definer as $$
  begin
    insert into ab_audit.log (app_user, rel, op, new_row)
    values (current_setting('ab.app_user', true), tg_relid::regclass, tg_op, to_jsonb(new));
    return null;
  end;
  $$;
  create function ab_audit.invoker_record() returns trigger language plpgsql as $$
  begin
    insert into ab_audit.log (rel, op, new_row)
    values (tg_relid::regclass, tg_op, to_jsonb(new));
    return null;
  end;
  $$;
  create function ab_audit.by_name() returns trigger language plpgsql security definer as $$
  begin
    insert into ab_audit.log (rel, op, new_row)
    values (tg_relid::regclass, tg_op,
            jsonb_build_object('schema', tg_table_schema, 'table', tg_table_name));
    return null;
  end;
  $$;
  B1EOF
  psql -q -f f1.sql
  echo "what the writer may do to the log:" > definer.txt
  psql -tA -F '|' -c "select has_schema_privilege('ab_writer', 'ab_audit', 'usage') as schema_usage, has_table_privilege('ab_writer', 'ab_audit.log', 'select') as can_read, has_table_privilege('ab_writer', 'ab_audit.log', 'insert') as can_insert" >> definer.txt
  echo "a write through a definer function:" >> definer.txt
  psql -q -c "create trigger ab_log after insert on ab_part for each row execute function ab_audit.definer_record()"
  psql -c "set role ab_writer; insert into ab_part values (50, 'by the writer', 1); reset role" >> definer.txt 2>&1
  psql -tA -F '|' -c "select who, who_connected, op, new_row ->> 'name' as name from ab_audit.log" >> definer.txt
  echo "and what the writer sees of the log:" >> definer.txt
  psql -c "set role ab_writer; select count(*) from ab_audit.log" >> definer.txt 2>&1
  echo "exit $?" >> definer.txt
  echo "the same write through an invoker function:" > invoker.txt
  psql -q -c "drop trigger ab_log on ab_part"
  psql -q -c "create trigger ab_log after insert on ab_part for each row execute function ab_audit.invoker_record()"
  psql -q -c "truncate ab_audit.log"
  psql -c "set role ab_writer; insert into ab_part values (51, 'by the writer', 1); reset role" >> invoker.txt 2>&1
  echo "exit $?" >> invoker.txt
  psql -tA -F '|' -c "select (select count(*) from ab_audit.log) as audit_rows, (select count(*) from ab_part where id = 51) as base_rows" >> invoker.txt
  echo "with the grants the writer needs:" >> invoker.txt
  psql -q -c "grant usage on schema ab_audit to ab_writer"
  psql -q -c "grant insert on ab_audit.log to ab_writer"
  psql -q -c "grant usage on sequence ab_audit.log_id_seq to ab_writer"
  psql -c "set role ab_writer; insert into ab_part values (52, 'by the writer', 1); reset role" >> invoker.txt 2>&1
  psql -tA -F '|' -c "select who, who_connected, op, new_row ->> 'name' as name from ab_audit.log order by id" >> invoker.txt
  echo "and what the writer can then do to the log:" >> invoker.txt
  psql -c "set role ab_writer; insert into ab_audit.log (rel, op) values ('ab_part', 'A LIE'); reset role" >> invoker.txt 2>&1
  psql -c "set role ab_writer; delete from ab_audit.log; reset role" >> invoker.txt 2>&1
  echo "exit $?" >> invoker.txt
  psql -c "set role ab_writer; update ab_audit.log set op = 'CHANGED'; reset role" >> invoker.txt 2>&1
  echo "exit $?" >> invoker.txt
  psql -tA -F '|' -c "select op, count(*) from ab_audit.log group by op order by 1" >> invoker.txt
  echo "the application's own user:" > app.txt
  psql -q -c "drop trigger ab_log on ab_part"
  psql -q -c "create trigger ab_log after insert or update on ab_part for each row execute function ab_audit.definer_record()"
  psql -q -c "truncate ab_audit.log"
  psql -q -c "begin; set local ab.app_user = 'alice'; insert into ab_part values (60, 'for alice', 1); update ab_part set grams = 2 where id = 60; commit"
  psql -tA -F '|' -c "select count(*) as rows, count(distinct app_user) as app_users, min(app_user) as the_app_user, count(distinct who) as whos, min(who) as the_role from ab_audit.log" >> app.txt
  psql -tA -c "select current_setting('ab.app_user', true) is null as unset_in_a_new_session" >> app.txt
  echo "the name the log stores:" > name.txt
  psql -q -c "truncate ab_audit.log"
  psql -q -c "insert into ab_part values (70, 'named', 1)"
  psql -tA -F '|' -c "select rel::text as the_name, rel::oid = 'ab_part'::regclass::oid as the_oid_matches from ab_audit.log" >> name.txt
  echo "after a rename:" >> name.txt
  psql -q -c "alter table ab_part rename to ab_piece"
  psql -tA -c "select rel::text as what_the_old_row_says_now from ab_audit.log" >> name.txt
  psql -q -c "alter table ab_piece rename to ab_part"
  psql -tA -c "select rel::text as and_now from ab_audit.log" >> name.txt
  echo "after a drop:" >> name.txt
  psql -q -c "create table ab_gone (id int primary key)"
  psql -q -c "create trigger ab_log after insert on ab_gone for each row execute function ab_audit.definer_record()"
  psql -q -c "insert into ab_gone values (1)"
  psql -tA -c "select rel::text from ab_audit.log order by id" >> name.txt
  psql -q -c "drop table ab_gone"
  psql -tA -F '|' -c "select row_number() over (order by id) as n, rel::text ~ '^[0-9]+$' as the_name_is_now_a_number from ab_audit.log" >> name.txt
  psql -tA -c "select count(*) as rows_left from ab_audit.log" >> name.txt
  echo "the text form instead:" >> name.txt
  psql -q -c "drop trigger ab_log on ab_part"
  psql -q -c "create trigger ab_log after insert on ab_part for each row execute function ab_audit.by_name()"
  psql -q -c "truncate ab_audit.log"
  psql -q -c "insert into ab_part values (80, 'by name', 1)"
  psql -tA -F '|' -c "select new_row ->> 'schema' as the_schema, new_row ->> 'table' as the_table, rel::text as the_regclass from ab_audit.log" >> name.txt
checks:
  - name: "definer.txt"
    run: cd /home/learner/lab/au-who && test -s definer.txt && cat definer.txt
    expect: |
      what the writer may do to the log:
      f|f|f
      a write through a definer function:
      SET
      INSERT 0 1
      RESET
      learner|learner|INSERT|by the writer
      and what the writer sees of the log:
      SET
      ERROR:  permission denied for schema ab_audit
      LINE 1: set role ab_writer; select count(*) from ab_audit.log
                                                       ^
      exit 1
  - name: "invoker.txt"
    run: cd /home/learner/lab/au-who && test -s invoker.txt && cat invoker.txt
    expect: |
      the same write through an invoker function:
      SET
      ERROR:  permission denied for schema ab_audit
      LINE 1: insert into ab_audit.log (rel, op, new_row)
                          ^
      QUERY:  insert into ab_audit.log (rel, op, new_row)
        values (tg_relid::regclass, tg_op, to_jsonb(new))
      CONTEXT:  PL/pgSQL function ab_audit.invoker_record() line 3 at SQL statement
      exit 1
      0|0
      with the grants the writer needs:
      SET
      INSERT 0 1
      RESET
      ab_writer|learner|INSERT|by the writer
      and what the writer can then do to the log:
      SET
      INSERT 0 1
      RESET
      SET
      ERROR:  permission denied for table log
      exit 1
      SET
      ERROR:  permission denied for table log
      exit 1
      A LIE|1
      INSERT|1
  - name: "app.txt"
    run: cd /home/learner/lab/au-who && test -s app.txt && cat app.txt
    expect: |
      the application's own user:
      2|1|alice|1|learner
      t
  - name: "name.txt"
    run: cd /home/learner/lab/au-who && test -s name.txt && cat name.txt
    expect: |
      the name the log stores:
      ab_part|t
      after a rename:
      ab_piece
      ab_part
      after a drop:
      ab_part
      ab_gone
      1|f
      2|t
      2
      the text form instead:
      public|ab_part|ab_part
```
```task
id: p-au-gaps
title: "The gaps, and what it costs"
folder: /home/learner/lab/au-gaps
timeout: 300
setup: |
  mkdir -p /home/learner/lab/au-gaps
  cd /home/learner/lab/au-gaps
  rm -f gaps.txt append.txt cost.txt engines.txt ac.db
goal: |
  Find the writes an audit trigger does not see, make the log append only, measure what the trigger costs, and do the same job in the other two engines.

  1. `gaps.txt` -- a truncate that leaves no audit row, the statement trigger that does see it, the replica role and a disabled trigger
  2. `append.txt` -- the append only trigger with its type column, its three refusals, and the one statement that still empties the log
  3. `cost.txt` -- one function call per row, the rows and size the log carries, and two timing comparisons
  4. `engines.txt` -- the same three triggers in MySQL and in SQLite, and what each one does about a truncate
hints:
  - 'a row trigger never fires for a truncate, because a truncate does not touch rows'
  - 'session_replication_role set to replica skips an ordinary trigger, and so does disabling it'
  - 'a before statement trigger that raises an exception refuses the statement, and tgtype 58 is its three events'
  - 'neither MySQL nor SQLite has an instead of statement trigger, and SQLite has no truncate at all'
solution: |
  cd /home/learner/lab/au-gaps
  rm -f gaps.txt append.txt cost.txt engines.txt ac.db
  psql -q -c "drop schema if exists ac_audit cascade" 2>/dev/null
  psql -q -c "drop table if exists ac_part, ac_plain, ac_audited cascade" 2>/dev/null
  psql -q -c "create schema ac_audit"
  psql -q -c "create table ac_part (id int primary key, name text, grams numeric)"
  psql -q -c "create table ac_plain (id int primary key, name text)"
  psql -q -c "create table ac_audited (id int primary key, name text)"
  psql -q -c "create table ac_audit.log (id bigserial primary key, at timestamptz not null default now(), who text not null default current_user, rel regclass not null, op text not null, new_row jsonb)"
  cat > f1.sql <<'C1EOF'
  create function ac_audit.record() returns trigger language plpgsql as $$
  begin
    insert into ac_audit.log (rel, op, new_row)
    values (tg_relid::regclass, tg_op, to_jsonb(new));
    return null;
  end;
  $$;
  create function ac_audit.record_truncate() returns trigger language plpgsql as $$
  begin
    insert into ac_audit.log (rel, op) values (tg_relid::regclass, tg_op);
    return null;
  end;
  $$;
  create function ac_audit.append_only() returns trigger language plpgsql as $$
  begin
    raise exception 'the audit log takes inserts only, not %', tg_op
      using errcode = 'restrict_violation';
  end;
  $$;
  C1EOF
  psql -q -f f1.sql
  psql -q -c "create trigger ac_log after insert or update or delete on ac_part for each row execute function ac_audit.record()"
  psql -q -c "create trigger ac_log after insert on ac_audited for each row execute function ac_audit.record()"
  echo "a truncate leaves no audit row:" > gaps.txt
  psql -q -c "insert into ac_part values (10, 'a', 1), (11, 'b', 2)"
  psql -q -c "truncate ac_audit.log"
  psql -c "truncate ac_part" >> gaps.txt 2>&1
  psql -tA -F '|' -c "select (select count(*) from ac_audit.log) as audit_rows, (select count(*) from ac_part) as base_rows" >> gaps.txt
  echo "the statement level trigger that does see it:" >> gaps.txt
  psql -q -c "create trigger ac_log_truncate after truncate on ac_part for each statement execute function ac_audit.record_truncate()"
  psql -q -c "insert into ac_part values (12, 'c', 3)"
  psql -q -c "truncate ac_audit.log"
  psql -q -c "truncate ac_part"
  psql -tA -F '|' -c "select rel::text, op, who = current_user as who_is_me, new_row is null as no_row from ac_audit.log" >> gaps.txt
  echo "the replica role:" >> gaps.txt
  psql -q -c "truncate ac_audit.log"
  psql -c "set session_replication_role = replica; insert into ac_part values (13, 'd', 4); reset session_replication_role" >> gaps.txt 2>&1
  psql -tA -F '|' -c "select (select count(*) from ac_audit.log) as audit_rows, (select count(*) from ac_part) as base_rows" >> gaps.txt
  echo "a disabled trigger:" >> gaps.txt
  psql -q -c "alter table ac_part disable trigger ac_log"
  psql -tA -F '|' -c "select tgname, tgenabled from pg_trigger where tgrelid = 'ac_part'::regclass and not tgisinternal order by tgname" >> gaps.txt
  psql -q -c "insert into ac_part values (14, 'e', 5)"
  psql -tA -c "select count(*) as audit_rows from ac_audit.log" >> gaps.txt
  psql -q -c "alter table ac_part enable trigger ac_log"
  psql -q -c "insert into ac_part values (15, 'f', 6)"
  psql -tA -c "select count(*) as audit_rows from ac_audit.log" >> gaps.txt
  echo "the append only trigger:" > append.txt
  psql -q -c "create trigger ac_append_only before delete or update or truncate on ac_audit.log for each statement execute function ac_audit.append_only()"
  psql -tA -F '|' -c "select tgname, tgtype, tgtype & 1 as row_bit, tgtype & 2 as before_bit, tgtype & 8 as delete_bit, tgtype & 16 as update_bit, tgtype & 32 as truncate_bit from pg_trigger where tgname = 'ac_append_only'" >> append.txt
  psql -c "delete from ac_audit.log" >> append.txt 2>&1
  echo "exit $?" >> append.txt
  psql -c "update ac_audit.log set op = 'CHANGED'" >> append.txt 2>&1
  echo "exit $?" >> append.txt
  psql -c "truncate ac_audit.log" >> append.txt 2>&1
  echo "exit $?" >> append.txt
  psql -tA -F '|' -c "select count(*) > 0 as the_log_is_intact, (select rolsuper from pg_roles where rolname = current_user) as and_the_owner_is_a_superuser from ac_audit.log" >> append.txt
  echo "and the escape:" >> append.txt
  psql -q -c "alter table ac_audit.log disable trigger ac_append_only"
  psql -c "truncate table ac_audit.log" >> append.txt 2>&1
  psql -tA -c "select count(*) as rows_left from ac_audit.log" >> append.txt
  psql -q -c "alter table ac_audit.log enable trigger ac_append_only"
  echo "one call per row:" > cost.txt
  psql -q -c "select pg_stat_reset()" > /dev/null
  psql -q -c "set track_functions = 'all'" -c "insert into ac_audited select i, 'row ' || i from generate_series(1, 1000) i" > /dev/null
  psql -tA -F '|' -c "select funcname, calls from pg_stat_user_functions where schemaname = 'ac_audit' and funcname = 'record'" >> cost.txt
  psql -tA -F '|' -c "select count(*) as log_rows, pg_total_relation_size('ac_audit.log') > pg_total_relation_size('ac_audited') as the_log_is_bigger from ac_audit.log" >> cost.txt
  echo "and what it costs:" >> cost.txt
  cat > timing.sql <<'C2EOF'
  do $$
  declare
    t0 timestamptz;
    plain interval;
    audited interval;
  begin
    t0 := clock_timestamp();
    insert into ac_plain select i, 'row ' || i from generate_series(1, 20000) i;
    plain := clock_timestamp() - t0;
    t0 := clock_timestamp();
    insert into ac_audited select i, 'row ' || i from generate_series(100000, 119999) i;
    audited := clock_timestamp() - t0;
    raise notice 'the audited insert is slower: %', audited > plain;
    raise notice 'and more than twice as slow: %', audited > 2 * plain;
  end;
  $$;
  C2EOF
  psql -q -f timing.sql >> cost.txt 2>&1
  echo "the same job in MySQL:" > engines.txt
  mysql learner -e "drop trigger if exists ac_ins; drop trigger if exists ac_upd; drop trigger if exists ac_del; drop table if exists ac_log; drop table if exists ac_part"
  mysql learner -e "create table ac_part (id int primary key, name varchar(32), grams decimal(6,2)); create table ac_log (id bigint auto_increment primary key, at timestamp(3) not null default current_timestamp(3), who varchar(128) not null, rel varchar(64) not null, op varchar(16) not null, new_row json)"
  cat > m1.sql <<'C3EOF'
  delimiter $$
  create trigger ac_ins after insert on ac_part for each row
  begin
    insert into ac_log (who, rel, op, new_row)
    values (current_user(), 'ac_part', 'INSERT', json_object('id', new.id, 'name', new.name));
  end$$
  create trigger ac_upd after update on ac_part for each row
  begin
    insert into ac_log (who, rel, op, new_row)
    values (current_user(), 'ac_part', 'UPDATE', json_object('id', new.id, 'name', new.name));
  end$$
  create trigger ac_del after delete on ac_part for each row
  begin
    insert into ac_log (who, rel, op, new_row)
    values (current_user(), 'ac_part', 'DELETE', json_object('id', old.id, 'name', old.name));
  end$$
  delimiter ;
  C3EOF
  mysql learner < m1.sql
  echo "exit $?" >> engines.txt
  mysql learner -e "select trigger_name, event_manipulation, action_orientation, action_timing from information_schema.triggers where trigger_schema = 'learner' and event_object_table = 'ac_part' order by trigger_name" >> engines.txt
  mysql learner -e "insert into ac_part values (1, 'shim', 2.5); update ac_part set name = 'SHIM' where id = 1; delete from ac_part where id = 1"
  mysql learner -e "select rel, op, json_unquote(json_extract(new_row, '$.name')) as name from ac_log order by id" >> engines.txt
  mysql learner -e "select count(*) as n, count(distinct who) as whos, min(who) as the_user from ac_log" >> engines.txt
  echo "and a truncate:" >> engines.txt
  mysql learner -e "insert into ac_part values (2, 'clip', 1); truncate table ac_log; truncate table ac_part"
  mysql learner -e "select count(*) as n from ac_log" >> engines.txt
  mysql learner -e "create trigger ac_tr after truncate on ac_part for each row begin insert into ac_log (who, rel, op) values (current_user(), 'ac_part', 'TRUNCATE'); end" >> engines.txt 2>&1
  echo "exit $?" >> engines.txt
  echo "the same job in SQLite:" >> engines.txt
  cat > s1.sql <<'C4EOF'
  create table ac_part (id integer primary key, name text, grams real);
  create table ac_log (id integer primary key, at text not null default (datetime('now')), rel text not null, op text not null, new_row text);
  create trigger ac_ins after insert on ac_part begin
    insert into ac_log (rel, op, new_row)
    values ('ac_part', 'INSERT', json_object('id', new.id, 'name', new.name));
  end;
  create trigger ac_upd after update on ac_part begin
    insert into ac_log (rel, op, new_row)
    values ('ac_part', 'UPDATE', json_object('id', new.id, 'name', new.name));
  end;
  create trigger ac_del after delete on ac_part begin
    insert into ac_log (rel, op, new_row)
    values ('ac_part', 'DELETE', json_object('id', old.id, 'name', old.name));
  end;
  insert into ac_part values (1, 'shim', 2.5);
  update ac_part set name = 'SHIM' where id = 1;
  delete from ac_part where id = 1;
  C4EOF
  sqlite3 ac.db < s1.sql
  echo "exit $?" >> engines.txt
  sqlite3 -table ac.db "select rel, op, new_row from ac_log order by id" >> engines.txt
  echo "and there is no truncate:" >> engines.txt
  sqlite3 ac.db "create trigger ac_tr after truncate on ac_part begin select 1; end" >> engines.txt 2>&1
  echo "exit $?" >> engines.txt
  sqlite3 ac.db "delete from ac_log" > /dev/null
  sqlite3 ac.db "insert into ac_part values (3, 'peg', 1), (4, 'bar', 2)" > /dev/null
  sqlite3 ac.db "delete from ac_part" > /dev/null
  sqlite3 -table ac.db "select op, count(*) as n from ac_log group by op order by 1" >> engines.txt
checks:
  - name: "gaps.txt"
    run: cd /home/learner/lab/au-gaps && test -s gaps.txt && cat gaps.txt
    expect: |
      a truncate leaves no audit row:
      TRUNCATE TABLE
      0|0
      the statement level trigger that does see it:
      ac_part|TRUNCATE|t|t
      the replica role:
      SET
      INSERT 0 1
      RESET
      0|1
      a disabled trigger:
      ac_log|D
      ac_log_truncate|O
      0
      1
  - name: "append.txt"
    run: cd /home/learner/lab/au-gaps && test -s append.txt && cat append.txt
    expect: |
      the append only trigger:
      ac_append_only|58|0|2|8|16|32
      ERROR:  the audit log takes inserts only, not DELETE
      CONTEXT:  PL/pgSQL function ac_audit.append_only() line 3 at RAISE
      exit 1
      ERROR:  the audit log takes inserts only, not UPDATE
      CONTEXT:  PL/pgSQL function ac_audit.append_only() line 3 at RAISE
      exit 1
      ERROR:  the audit log takes inserts only, not TRUNCATE
      CONTEXT:  PL/pgSQL function ac_audit.append_only() line 3 at RAISE
      exit 1
      t|t
      and the escape:
      TRUNCATE TABLE
      0
  - name: "cost.txt"
    run: cd /home/learner/lab/au-gaps && test -s cost.txt && cat cost.txt
    expect: |
      one call per row:
      record|1000
      1000|t
      and what it costs:
      psql:timing.sql:16: NOTICE:  the audited insert is slower: t
      psql:timing.sql:16: NOTICE:  and more than twice as slow: t
  - name: "engines.txt"
    run: cd /home/learner/lab/au-gaps && test -s engines.txt && cat engines.txt
    expect: |
      the same job in MySQL:
      exit 0
      TRIGGER_NAME	EVENT_MANIPULATION	ACTION_ORIENTATION	ACTION_TIMING
      ac_del	DELETE	ROW	AFTER
      ac_ins	INSERT	ROW	AFTER
      ac_upd	UPDATE	ROW	AFTER
      rel	op	name
      ac_part	INSERT	shim
      ac_part	UPDATE	SHIM
      ac_part	DELETE	SHIM
      n	whos	the_user
      3	1	learner@localhost
      and a truncate:
      n
      0
      ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'truncate on ac_part for each row begin insert into ac_log (who, rel, op) values ' at line 1
      exit 1
      the same job in SQLite:
      exit 0
      +---------+--------+------------------------+
      |   rel   |   op   |        new_row         |
      +---------+--------+------------------------+
      | ac_part | INSERT | {"id":1,"name":"shim"} |
      | ac_part | UPDATE | {"id":1,"name":"SHIM"} |
      | ac_part | DELETE | {"id":1,"name":"SHIM"} |
      +---------+--------+------------------------+
      and there is no truncate:
      Error: in prepare, near "truncate": syntax error
        create trigger ac_tr after truncate on ac_part begin select 1; end
                     error here ---^
      exit 1
      +--------+---+
      |   op   | n |
      +--------+---+
      | DELETE | 2 |
      | INSERT | 2 |
      +--------+---+
```
