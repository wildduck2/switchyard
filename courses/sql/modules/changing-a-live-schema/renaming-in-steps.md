---
id: renaming-in-steps
title: "Renaming in steps"
summary: "Renaming a column takes forty-five milliseconds and breaks every line of code that still asks for the old name. The work is not the rename, it is the two routes that let old code and new code read the same data at the same time while the deploy catches up."
minutes: 50
objectives:
  - Watch a rename finish in milliseconds and break every reader that was not redeployed
  - Keep the old name alive with a view over the renamed table, and write through it
  - Read is_insertable_into and a view definition out of the catalog
  - Carry the old name as a second column, backfilled and kept in step
  - Write the two triggers that make a write under either name land in both
  - See why one trigger for insert and update silently loses an update
  - Drop the old column in the right order, and read the error from the wrong one
  - Mirror a column with a stored or virtual generated column instead
  - Find what a rename leaves behind in index, constraint and sequence names
  - Say what MySQL and SQLite do to the objects that read a renamed column
sources:
  - title: "PostgreSQL ALTER TABLE"
    url: https://www.postgresql.org/docs/18/sql-altertable.html
  - title: "PostgreSQL CREATE TRIGGER"
    url: https://www.postgresql.org/docs/18/sql-createtrigger.html
resources:
  - title: "PostgreSQL CREATE VIEW"
    url: https://www.postgresql.org/docs/18/sql-createview.html
    kind: reference
  - title: "PostgreSQL generated columns"
    url: https://www.postgresql.org/docs/18/ddl-generated-columns.html
    kind: reference
  - title: "MySQL ALTER TABLE"
    url: https://dev.mysql.com/doc/refman/8.4/en/alter-table.html
    kind: reference
  - title: "SQLite ALTER TABLE RENAME COLUMN"
    url: https://www.sqlite.org/lang_altertable.html
    kind: reference
---

Every change in this module so far has been a question about the table. Will it be rewritten, how
long will the lock be held, what happens to the queue behind it. A rename asks none of those
questions. It writes one word in one catalog row, finishes in less time than it takes to read the
statement, holds its lock for a few milliseconds and rewrites nothing at all. By every measure
used in this module it is the safest change there is.

It is also the one most likely to take the application down, because the thing it breaks is not
the table, it is the code. A deployed application is a set of processes holding open connections
and sending SQL that was written weeks ago. That SQL names columns. The instant the catalog says
`email_address`, every statement still saying `email` is wrong, and no setting, lock mode or
deadline helps, because nothing is waiting and nothing failed to get a lock. The statements are
simply asking for something that is not there any more.

So a rename on a live database is not one change, it is a sequence. The database has to answer to
both names at once for as long as it takes to deploy the code, and then the old name goes away.
There are two ways to do that, and this lesson builds both of them out of pieces already covered:
a view that keeps the old name over a renamed table, and a second column kept in step by triggers.
Each one is safe at every step on its own, which is the whole point. [[views]] has the rest of
what a view can do, and [[triggers]] the rest of what a trigger can.

## The table and the code that reads it

A hundred thousand rows, a column called `email` that is about to be called something else, and a
reader that stands in for every line of deployed code that names it.

```console runnable
$ psql -q -c "DROP SCHEMA public CASCADE" -c "CREATE SCHEMA public"
$ psql -q -c "CREATE TABLE rn_t (id int PRIMARY KEY, email text, note text)"
$ psql -q -c "INSERT INTO rn_t SELECT g, 'user' || g || '@example.com', 'n' FROM generate_series(1,100000) g"
$ psql -tA -F '|' -c "select count(*), pg_size_pretty(pg_relation_size('rn_t')) from rn_t"
100000|5888 kB
```

This is what the application does all day. One row by primary key, two columns by name.

```console runnable
$ psql -tA -F '|' -c "select id, email from rn_t where id = 1"
1|user1@example.com
```

## The rename that breaks every reader

The rename itself is the cheapest statement in the module. It takes `AccessExclusiveLock`, writes
`attname` in one `pg_attribute` row, and returns.

```console runnable
$ S=$(date +%s%N); psql -q -c "ALTER TABLE rn_t RENAME COLUMN email TO email_address"; T=$(( ($(date +%s%N) - S) / 1000000 ))
$ echo "the rename took ${T}ms"
the rename took 45ms
```

Forty-five milliseconds on a hundred thousand rows, and it would be the same forty-five on a
hundred million, because the number of rows has nothing to do with it. Now run the reader again,
unchanged, the way a process that was started an hour ago would run it.

```console runnable
$ psql -c "SELECT id, email FROM rn_t WHERE id = 1" 2>&1 | head -5
ERROR:  column "email" does not exist
LINE 1: SELECT id, email FROM rn_t WHERE id = 1
                   ^
```

That is the whole problem in four lines. The error is not about locking or timing, it is about a
name. The caret under `email` is PostgreSQL pointing at the word it could not resolve, and there
is no retry that makes it resolve. Every statement in the deployed application that names that
column now fails the same way, including the ones inside functions, prepared statements and views
that were written against it, which is most of what [[from-application-code]] has to deal with.

The new name works, of course, which is exactly why this is so easy to get wrong. The person
running the migration tests the new name, sees it work, and the application is down.

```console runnable
$ psql -tA -F '|' -c "select id, email_address from rn_t where id = 1"
1|user1@example.com
```

Put it back, and build the sequence properly.

```console runnable
$ psql -q -c "ALTER TABLE rn_t RENAME COLUMN email_address TO email"
```

## Route one: a view that answers to the old name

The first route is the one that needs no application changes at all during the move. Rename the
table out of the way, rename the column on it, and then put a view in the old table's place whose
output columns carry the old names. Old code keeps naming `rn_t` and `email`; the data lives in
`rn_t_new` under `email_address`.

The order matters. Two relations cannot share a name in a schema, so the table has to move before
the view can be created.

```console runnable
$ psql -q -c "ALTER TABLE rn_t RENAME TO rn_t_new"
$ psql -q -c "ALTER TABLE rn_t_new RENAME COLUMN email TO email_address"
$ psql -c "CREATE VIEW rn_t AS SELECT id, email_address AS email, note FROM rn_t_new"
CREATE VIEW
```

Now the reader that was broken a moment ago works again, with no deploy, and the table underneath
answers to the new name.

```console runnable
$ psql -tA -F '|' -c "select id, email from rn_t where id = 1"
1|user1@example.com
$ psql -tA -F '|' -c "select id, email_address from rn_t_new where id = 1"
1|user1@example.com
```

Reading is the easy half. The half people forget is writing, and this is where a view earns its
place: PostgreSQL makes a view automatically updatable when it is simple enough, which means one
table in the FROM clause, no aggregates, no DISTINCT, no grouping, and columns that map straight
through. A renamed column behind an alias still maps straight through, so an INSERT naming the old
column works and lands in the new one.

```console runnable
$ psql -c "INSERT INTO rn_t (id, email, note) VALUES (100001, 'new@example.com', 'n')"
INSERT 0 1
$ psql -tA -F '|' -c "select id, email_address from rn_t_new where id = 100001"
100001|new@example.com
```

UPDATE and DELETE through the view work for the same reason.

```console runnable
$ psql -c "UPDATE rn_t SET email = 'changed@example.com' WHERE id = 100001"
UPDATE 1
$ psql -tA -F '|' -c "select id, email_address from rn_t_new where id = 100001"
100001|changed@example.com
```
```console runnable
$ psql -c "DELETE FROM rn_t WHERE id = 100001"
DELETE 1
```

The catalog says so out loud. `information_schema.tables` has a column for exactly this question,
and it answers YES for the view as well as for the table.

```console runnable
$ psql -tA -F '|' -c "select table_name, table_type, is_insertable_into from information_schema.tables where table_name in ('rn_t', 'rn_t_new') order by 1"
rn_t|VIEW|YES
rn_t_new|BASE TABLE|YES
```

The view definition shows the alias doing the work. PostgreSQL stores a view as a parsed query,
not as text, so what comes back out is its own rendering of the rule.

```console runnable
$ psql -tAc "select pg_get_viewdef('rn_t'::regclass, true)"
 SELECT id,
    email_address AS email,
    note
   FROM rn_t_new;
```

The dependency is recorded too. The view's columns depend on the table's columns, which is why the
table cannot be dropped out from under it and why the rename cannot be undone while the view
exists without touching the view as well.

```console runnable
$ psql -tA -F '|' -c "select count(*) from pg_depend where refobjid = 'rn_t_new'::regclass and deptype = 'n'"
3
```

Three normal dependencies: the view's rule needs the table and the two columns it reads. When the
deploy is done and no code names the old column any more, the contract step is to drop the view,
move the table back under its own name, and keep whichever column name the code now uses. Here we
put everything back the way it was, because the next route starts from the same place.

```console runnable
$ psql -q -c "DROP VIEW rn_t"
$ psql -q -c "ALTER TABLE rn_t_new RENAME TO rn_t" -c "ALTER TABLE rn_t RENAME COLUMN email_address TO email"
$ psql -tA -F '|' -c "select attname from pg_attribute where attrelid = 'rn_t'::regclass and attnum > 0 order by attnum"
id
email
note
```

What this route costs is one extra relation for the duration and a slightly slower write path,
because every write through the view goes through the rewriter. What it buys is that the old
application never knows anything happened. If the code reads through an ORM that selects columns
by name, this is usually the cheapest route there is.

## Route two: two columns and a backfill

The second route keeps both names as real columns on the same table. It is more work, and it is
the route to reach for when the view route will not do: when the write path is hot enough that the
extra rewrite matters, when the table is partitioned or inherited in a way that makes the swap
awkward, or when the plan is to keep both names for longer than a deploy.

It starts with the two cheap changes from earlier in this module. A nullable column costs one
catalog row, and the backfill is an ordinary UPDATE, which on a real table would be done in
batches behind the key the way [[migrations]] does it.

```console runnable
$ psql -c "ALTER TABLE rn_t ADD COLUMN email_address text"
ALTER TABLE
$ psql -c "UPDATE rn_t SET email_address = email WHERE email_address IS NULL"
UPDATE 100000
```

Note what the application sees at this point, if any of its code says SELECT star. One more
column, with the same value in it.

```console runnable
$ psql -tA -F '|' -c "select * from rn_t where id = 1"
1|user1@example.com|n|user1@example.com
```

Old code that names columns explicitly is unaffected. Old code that unpacks a row positionally,
or that builds an INSERT from a star select, sees the shape of the row change, which is one of the
reasons SELECT star in application code is a liability during a migration.

## One trigger is not enough

Both columns exist and both hold the right value, but nothing keeps them that way. The moment the
application writes to either one, the other is stale. The usual answer is a BEFORE row trigger,
and the usual first attempt is one trigger for both events with the obvious rule: whichever side
is null, fill it from the other.

The function body needs dollar quoting, so write it to a file rather than fighting the shell for
it. [[functions-and-procedures]] is where the language itself is covered.

```console runnable
$ printf 'CREATE FUNCTION rn_sync() RETURNS trigger AS $fn$\nBEGIN\n  IF NEW.email_address IS NULL THEN\n    NEW.email_address := NEW.email;\n  ELSE\n    NEW.email := NEW.email_address;\n  END IF;\n  RETURN NEW;\nEND;\n$fn$ LANGUAGE plpgsql;\n' > ~/lab/rn_sync.sql
$ cat ~/lab/rn_sync.sql
CREATE FUNCTION rn_sync() RETURNS trigger AS $fn$
BEGIN
  IF NEW.email_address IS NULL THEN
    NEW.email_address := NEW.email;
  ELSE
    NEW.email := NEW.email_address;
  END IF;
  RETURN NEW;
END;
$fn$ LANGUAGE plpgsql;
```

A function and a trigger that uses it.

```console runnable
$ psql -q -f ~/lab/rn_sync.sql
$ psql -c "CREATE TRIGGER rn_sync_t BEFORE INSERT OR UPDATE ON rn_t FOR EACH ROW EXECUTE FUNCTION rn_sync()"
CREATE TRIGGER
```

Inserts work exactly as advertised. Old code names the old column, new code names the new one, and
either way both columns end up holding the value.

```console runnable
$ psql -c "INSERT INTO rn_t (id, email, note) VALUES (100001, 'old-code@example.com', 'n')"
INSERT 0 1
$ psql -c "INSERT INTO rn_t (id, email_address, note) VALUES (100002, 'new-code@example.com', 'n')"
INSERT 0 1
$ psql -tA -F '|' -c "select id, email, email_address from rn_t where id in (100001, 100002) order by id"
100001|old-code@example.com|old-code@example.com
100002|new-code@example.com|new-code@example.com
```

Now the update that looks identical and is not.

```console runnable
$ psql -c "UPDATE rn_t SET email = 'moved@example.com' WHERE id = 100001"
UPDATE 1
$ psql -tA -F '|' -c "select id, email, email_address from rn_t where id = 100001"
100001|old-code@example.com|old-code@example.com
```

The row reports one row updated and the value did not change. The write was accepted, counted and
thrown away. On an insert, the column the writer did not name is null, so the rule works. On an
update, both columns already hold the old value, so `NEW.email_address` is not null, the ELSE
branch runs, and the stale value is copied back over the write that just arrived. This is the most
expensive kind of bug a migration can ship: no error, no log line, the statement says it worked,
and the data silently refuses to change.

The trigger is enabled and firing, which is the confusing part when it is diagnosed later.

```console runnable
$ psql -tA -F '|' -c "select tgname, tgenabled from pg_trigger where tgrelid = 'rn_t'::regclass and not tgisinternal"
rn_sync_t|O
```

The `O` is the enabled state, meaning it fires in the ordinary origin case.

## Two triggers, one for each event

The fix is to stop pretending insert and update are the same problem. On an insert there is no
previous row, so null is the only signal available. On an update there is a previous row, so the
question is not which side is null but which side the writer actually changed, and that is a
comparison against OLD.

```console runnable
$ psql -q -c "DROP TRIGGER rn_sync_t ON rn_t" -c "DROP FUNCTION rn_sync()"
```
```console runnable
$ printf 'CREATE FUNCTION rn_ins() RETURNS trigger AS $fn$\nBEGIN\n  IF NEW.email_address IS NULL THEN\n    NEW.email_address := NEW.email;\n  ELSE\n    NEW.email := NEW.email_address;\n  END IF;\n  RETURN NEW;\nEND;\n$fn$ LANGUAGE plpgsql;\nCREATE FUNCTION rn_upd() RETURNS trigger AS $fn$\nBEGIN\n  IF NEW.email IS DISTINCT FROM OLD.email THEN\n    NEW.email_address := NEW.email;\n  ELSIF NEW.email_address IS DISTINCT FROM OLD.email_address THEN\n    NEW.email := NEW.email_address;\n  END IF;\n  RETURN NEW;\nEND;\n$fn$ LANGUAGE plpgsql;\n' > ~/lab/rn_both.sql
$ cat ~/lab/rn_both.sql
CREATE FUNCTION rn_ins() RETURNS trigger AS $fn$
BEGIN
  IF NEW.email_address IS NULL THEN
    NEW.email_address := NEW.email;
  ELSE
    NEW.email := NEW.email_address;
  END IF;
  RETURN NEW;
END;
$fn$ LANGUAGE plpgsql;
CREATE FUNCTION rn_upd() RETURNS trigger AS $fn$
BEGIN
  IF NEW.email IS DISTINCT FROM OLD.email THEN
    NEW.email_address := NEW.email;
  ELSIF NEW.email_address IS DISTINCT FROM OLD.email_address THEN
    NEW.email := NEW.email_address;
  END IF;
  RETURN NEW;
END;
$fn$ LANGUAGE plpgsql;
```

`IS DISTINCT FROM` rather than a plain inequality, because either side can be null and a null
comparison would make the test unknown and skip the branch. Two functions, two triggers, one event
each.

```console runnable
$ psql -q -f ~/lab/rn_both.sql
$ psql -c "CREATE TRIGGER rn_ins_t BEFORE INSERT ON rn_t FOR EACH ROW EXECUTE FUNCTION rn_ins()"
CREATE TRIGGER
$ psql -c "CREATE TRIGGER rn_upd_t BEFORE UPDATE ON rn_t FOR EACH ROW EXECUTE FUNCTION rn_upd()"
CREATE TRIGGER
```

The catalog shows them with different `tgtype` bit masks: 7 is a row-level BEFORE INSERT trigger,
19 is a row-level BEFORE UPDATE one. [[the-catalogs]] has the rest of the mask.

```console runnable
$ psql -tA -F '|' -c "select tgname, tgtype from pg_trigger where tgrelid = 'rn_t'::regclass and not tgisinternal order by tgname"
rn_ins_t|7
rn_upd_t|19
```

Now the update that was silently lost before moves both columns, whichever name it names.

```console runnable
$ psql -c "UPDATE rn_t SET email = 'moved@example.com' WHERE id = 100001"
UPDATE 1
$ psql -tA -F '|' -c "select id, email, email_address from rn_t where id = 100001"
100001|moved@example.com|moved@example.com
```
```console runnable
$ psql -c "UPDATE rn_t SET email_address = 'moved-again@example.com' WHERE id = 100002"
UPDATE 1
$ psql -tA -F '|' -c "select id, email, email_address from rn_t where id = 100002"
100002|moved-again@example.com|moved-again@example.com
```

A writer that names both columns at once is a real case during a deploy, when new code writes the
new name and an ORM fills in every column it knows about. The first branch wins, so the old name
is the one that decides.

```console runnable
$ psql -q -c "UPDATE rn_t SET email = 'left@example.com', email_address = 'right@example.com' WHERE id = 100001"
$ psql -tA -F '|' -c "select id, email, email_address from rn_t where id = 100001"
100001|left@example.com|left@example.com
```

A write that touches neither column leaves both alone, which matters because the trigger fires on
every update to the table, not only the ones about this column.

```console runnable
$ psql -q -c "UPDATE rn_t SET note = 'touched' WHERE id = 100002"
$ psql -tA -F '|' -c "select id, email, email_address, note from rn_t where id = 100002"
100002|moved-again@example.com|moved-again@example.com|touched
```

An insert with no column list at all is the positional case. It names three values for the three
columns the table had when the code was written, the fourth is left to its default of null, and
the insert trigger fills it in.

```console runnable
$ psql -c "INSERT INTO rn_t VALUES (100003, 'positional@example.com', 'n')"
INSERT 0 1
$ psql -tA -F '|' -c "select id, email, email_address from rn_t where id = 100003"
100003|positional@example.com|positional@example.com
```

The invariant to assert while both columns exist is that they never disagree.

```console runnable
$ psql -tAc "select count(*) from rn_t where email is distinct from email_address"
0
```

## The contract step, in the wrong order and then the right one

When the deploy is finished and nothing names the old column, the old column goes. This is where
the second trap is, and it is a good one: a trigger function's body is not checked against the
table when the column is dropped, because PL/pgSQL only resolves names when it runs.

```console runnable
$ psql -c "ALTER TABLE rn_t DROP COLUMN email"
ALTER TABLE
```

The drop succeeds. The table is correct, the triggers still exist, and nothing has complained yet.
Then the next write arrives.

```console runnable
$ psql -c "INSERT INTO rn_t (id, email_address, note) VALUES (100004, 'late@example.com', 'n')" 2>&1 | head -4
ERROR:  record "new" has no field "email"
CONTEXT:  PL/pgSQL assignment "NEW.email := NEW.email_address"
PL/pgSQL function rn_ins() line 6 at assignment
```

The error names the record, the assignment and the line number inside the function. Writes to the
table are now failing in production because of a cleanup step that reported success. The triggers
go first, then the column.

```console runnable
$ psql -c "DROP TRIGGER rn_ins_t ON rn_t" -c "DROP TRIGGER rn_upd_t ON rn_t"
DROP TRIGGER
DROP TRIGGER
$ psql -q -c "DROP FUNCTION rn_ins()" -c "DROP FUNCTION rn_upd()"
$ psql -c "INSERT INTO rn_t (id, email_address, note) VALUES (100004, 'late@example.com', 'n')"
INSERT 0 1
```

With the triggers gone the write goes through, and the table is left with the name the code now
uses.

```console runnable
$ psql -tA -F '|' -c "select attname from pg_attribute where attrelid = 'rn_t'::regclass and attnum > 0 and not attisdropped order by attnum"
id
note
email_address
$ psql -tA -F '|' -c "select id, email_address, note from rn_t where id = 100004"
100004|late@example.com|n
```

The whole sequence, from the top, is: add the new column, backfill it, add the two triggers, deploy
code that writes the new name, wait until no code writes the old one, drop the triggers, drop the
old column. Every step is safe on its own and any step can be left in place indefinitely, which is
what makes it deployable.

## A generated column instead of a trigger

There is a cheaper mirror than a trigger, with one large limitation. A generated column computes
its value from other columns of the same row, so it can mirror the old column exactly with no
trigger and no backfill.

```console runnable
$ psql -q -c "CREATE TABLE rn_g (id int PRIMARY KEY, email text)"
$ psql -q -c "INSERT INTO rn_g VALUES (1, 'a@example.com'), (2, 'b@example.com'), (3, 'c@example.com')"
$ psql -c "ALTER TABLE rn_g ADD COLUMN email_address text GENERATED ALWAYS AS (email) STORED"
ALTER TABLE
```

The mirror is there immediately, for every existing row.

```console runnable
$ psql -tA -F '|' -c "select id, email, email_address from rn_g order by id"
1|a@example.com|a@example.com
2|b@example.com|b@example.com
3|c@example.com|c@example.com
```

The limitation is the whole story: a generated column is read-only. Old code reading the new name
is fine; any code writing it is refused.

```console runnable
$ psql -c "INSERT INTO rn_g (id, email_address) VALUES (4, 'd@example.com')" 2>&1 | head -2
ERROR:  cannot insert a non-DEFAULT value into column "email_address"
DETAIL:  Column "email_address" is a generated column.
```

So this works for the direction where old code reads the new name, or new code reads the old name,
and not for the direction where both names are written. Writes to the source column do flow
through.

```console runnable
$ psql -q -c "UPDATE rn_g SET email = 'changed@example.com' WHERE id = 1"
$ psql -tA -F '|' -c "select id, email, email_address from rn_g where id = 1"
1|changed@example.com|changed@example.com
```

PostgreSQL 18 can store the mirror or compute it on read. STORED writes the value into the row,
which costs space and makes the ADD COLUMN a rewrite; VIRTUAL stores nothing and computes the
value when it is selected, which makes the ADD COLUMN catalog-only.

```console runnable
$ psql -c "ALTER TABLE rn_g ADD COLUMN e2 text GENERATED ALWAYS AS (email) VIRTUAL"
ALTER TABLE
$ psql -tA -F '|' -c "select attname, attgenerated from pg_attribute where attrelid = 'rn_g'::regclass and attgenerated <> '' order by attnum"
email_address|s
e2|v
```

The `attgenerated` column says which: `s` for stored, `v` for virtual. Both read the same.

```console runnable
$ psql -tA -F '|' -c "select id, email_address, e2 from rn_g where id = 1"
1|changed@example.com|changed@example.com
```

## What a rename leaves behind

A rename changes one name and only that name. Everything named after the old one keeps its name,
and the mismatch is cosmetic until somebody writes a script that depends on the convention.

```console runnable
$ psql -tA -F '|' -c "select indexname from pg_indexes where tablename = 'rn_t' order by indexname"
rn_t_pkey
$ psql -tA -F '|' -c "select conname, contype from pg_constraint where conrelid = 'rn_t'::regclass order by conname"
rn_t_id_not_null|n
rn_t_pkey|p
```

The table has been renamed twice in this lesson and its index and constraints are still named
after the original. A sequence is the clearest case: a serial column's sequence is named after the
table it was created on, and renaming the table does not follow.

```console runnable
$ psql -q -c "CREATE TABLE rn_s (id serial PRIMARY KEY, v text)"
$ psql -q -c "ALTER TABLE rn_s RENAME TO rn_s2"
$ psql -tAc "select pg_get_serial_sequence('rn_s2', 'id')"
public.rn_s_id_seq
```

The link is by object, not by name, so the sequence keeps working under the old name. Tidy it up
with the statements that rename those objects, which are catalog-only as well.

```console runnable
$ psql -c "ALTER SEQUENCE rn_s_id_seq RENAME TO rn_s2_id_seq"
ALTER SEQUENCE
$ psql -c "ALTER INDEX rn_s_pkey RENAME TO rn_s2_pkey"
ALTER INDEX
$ psql -tAc "select pg_get_serial_sequence('rn_s2', 'id')"
public.rn_s2_id_seq
```

What does follow a rename automatically is anything stored as a parsed expression rather than as
text. An index on the renamed column, and a check constraint over it, both point at the column by
number.

```console runnable
$ psql -q -c "CREATE TABLE rn_i (id int PRIMARY KEY, email text)"
$ psql -q -c "CREATE INDEX rn_i_email ON rn_i (email)"
$ psql -q -c "ALTER TABLE rn_i ADD CONSTRAINT rn_i_email_chk CHECK (email <> '')"
$ psql -q -c "ALTER TABLE rn_i RENAME COLUMN email TO email_address"
```
```console runnable
$ psql -tA -F '|' -c "select indexname, indexdef from pg_indexes where tablename = 'rn_i' and indexname = 'rn_i_email'"
rn_i_email|CREATE INDEX rn_i_email ON public.rn_i USING btree (email_address)
```

The definition now reads `email_address` and the index is still called `rn_i_email`. The constraint
is the same story.

```console runnable
$ psql -tAc "select pg_get_constraintdef(oid) from pg_constraint where conname = 'rn_i_email_chk'"
CHECK ((email_address <> ''::text))
```

## A view keeps the names it was created with

One more fact worth having before the other engines, because it decides whether a view protects
old code or not. A view's output column names are fixed when the view is created. Rename a column
in the table underneath and the view carries on answering to the name it was created with.

```console runnable
$ psql -q -c "CREATE TABLE rn_pv (id int PRIMARY KEY, email text)"
$ psql -q -c "INSERT INTO rn_pv VALUES (1, 'a@example.com')"
$ psql -q -c "CREATE VIEW rn_pv_v AS SELECT id, email FROM rn_pv"
$ psql -q -c "ALTER TABLE rn_pv RENAME COLUMN email TO email_address"
```
```console runnable
$ psql -tA -F '|' -c "select id, email from rn_pv_v where id = 1"
1|a@example.com
```

The stored definition picks up the new name on the table side and keeps the old one as the output
name.

```console runnable
$ psql -tAc "select pg_get_viewdef('rn_pv_v'::regclass, true)"
 SELECT id,
    email_address AS email
   FROM rn_pv;
```
```console runnable
$ psql -tA -F '|' -c "select attname from pg_attribute where attrelid = 'rn_pv_v'::regclass and attnum > 0 order by attnum"
id
email
```
```console runnable
$ psql -q -c "DROP VIEW rn_pv_v" -c "DROP TABLE rn_pv"
```

That is what makes route one work at all, and it is not how every engine behaves.

## The other engines

MySQL has had `RENAME COLUMN` since 8.0 and it is instant, a data dictionary change with no table
copy. Its older spelling, `CHANGE COLUMN old new <type>`, does the same thing but makes you repeat
the full column definition, which is an easy way to drop a NOT NULL or a default by accident. [[other-engines]]

```console runnable
$ mysql learner -e "drop table if exists rn_m; drop view if exists rn_m_v;"
$ mysql learner -e "create table rn_m (id int primary key, email varchar(60));"
$ mysql learner -e "insert into rn_m values (1, 'a@example.com'), (2, 'b@example.com');"
$ mysql learner -e "alter table rn_m rename column email to email_address;"
```

Old readers break the same way, with MySQL's own wording.

```console runnable
$ mysql learner -e "select id, email from rn_m where id = 1;" 2>&1 | head -2
ERROR 1054 (42S22) at line 1: Unknown column 'email' in 'field list'
```

The view route works here too, and for the same reason.

```console runnable
$ mysql learner -e "create view rn_m_v as select id, email_address as email from rn_m;"
$ mysql learner -e "select id, email from rn_m_v where id = 1;"
id	email
1	a@example.com
```

MySQL generated columns come in the same two flavours, and the mirror route works as well.

```console runnable
$ mysql learner -e "alter table rn_m add column e2 varchar(60) generated always as (email_address) virtual;"
$ mysql learner -e "describe rn_m;"
Field	Type	Null	Key	Default	Extra
id	int	NO	PRI	NULL
email_address	varchar(60)	YES		NULL
e2	varchar(60)	YES		NULL	VIRTUAL GENERATED
```
```console runnable
$ mysql learner -e "drop view if exists rn_m_v; drop table if exists rn_m;"
```

SQLite is the interesting one. It has had `ALTER TABLE RENAME COLUMN` since 3.25, and it does
something no other engine here does: it edits the stored SQL of every view, trigger and foreign
key that mentions the column.

```console runnable
$ rm -f ~/lab/rn.db
$ sqlite3 ~/lab/rn.db "create table t (id integer primary key, email text); insert into t (email) values ('a@example.com'); create view v as select id, email from t; select id, email from v;"
1|a@example.com
```

Rename the column and read the view's definition back out of `sqlite_master`.

```console runnable
$ sqlite3 ~/lab/rn.db "alter table t rename column email to email_address; select sql from sqlite_master where name = 'v';"
CREATE VIEW v as select id, email_address from t
```

The view was rewritten. That sounds helpful, and it is for foreign keys and triggers, but look at
what it did to the view's interface: the output column is now called `email_address`, so the view
no longer answers to the old name.

```console runnable
$ sqlite3 ~/lab/rn.db "select id, email from v;"
Error: in prepare, no such column: email
  select id, email from v;
             ^--- error here
```

A SQLite view cannot be used as a compatibility shim for a rename the way a PostgreSQL view can,
unless it was written with an explicit alias in the first place, which the rewrite leaves alone.
The behaviour is controlled by one pragma, off by default since 3.25.

```console runnable
$ sqlite3 ~/lab/rn.db "pragma legacy_alter_table;"
0
```

With `legacy_alter_table` on, SQLite does the old thing instead and leaves the referencing objects
broken, which is worse. Leave it off.

## Putting it away

```console runnable
$ rm -f ~/lab/rn_sync.sql ~/lab/rn_both.sql
$ rm -f ~/lab/rn.db ~/lab/rn_sync.sql
$ psql -q -c "DROP SCHEMA public CASCADE" -c "CREATE SCHEMA public"
```

A rename is a one-word change that the database performs perfectly and the application cannot
survive. The two routes in this lesson both answer the same question, which is how to make the
database answer to two names at once while the code catches up: a view in front for the duration,
or a second column kept in step by a trigger for each event. The view route needs no application
change and costs a rewrite on every write; the column route needs a backfill and two triggers and
costs nothing afterwards. Both end the same way, with a contract step that has to be done in the
right order, and both are built out of changes this module has already measured. The next lesson
takes the other half of the problem: finding out what depends on a column before you change it,
and what CASCADE quietly takes with it when you do not.

```quiz
id: rn-cost
question: "Renaming a column on a table of a hundred thousand rows takes forty-five milliseconds. What does that number tell you about running the same statement on a live database?"
options:
  - text: Nothing about the risk - the damage is to deployed code that still names the old column
    correct: true
  - text: That it would take proportionally longer on a larger table, so the window grows with the row count
    correct: false
  - text: That the change is safe, because a statement that short cannot block anything
    correct: false
  - text: That all hundred thousand rows were visited quickly
    correct: false
explain: "A rename writes one word in one pg_attribute row, so the row count has nothing to do with the cost and a hundred million rows would be the same forty-five milliseconds. The risk lives entirely outside the database, in every statement that was written against the old name and is now wrong."
```
```quiz
id: rn-order
question: "The view route renames the table before creating the view. Why not create the view first and rename afterwards?"
options:
  - text: A schema cannot hold two relations with the same name, so the old name has to be freed first
    correct: true
  - text: A view cannot be created over a table that already holds rows
    correct: false
  - text: The view has to be created in the same transaction as the rename
    correct: false
  - text: Creating the view first would copy the rows out of the table
    correct: false
explain: "Tables, views, sequences and indexes share one namespace per schema. The view wants to be called rn_t, so the table has to stop being called rn_t first. Both statements are catalog-only, and doing them in one transaction means no reader ever sees the name missing."
```
```quiz
id: rn-write
question: "An INSERT that names the old column arrives at the compatibility view. Why does the row reach the table?"
options:
  - text: The view is simple enough to be automatically updatable, and the alias maps the column straight through
    correct: true
  - text: Views accept writes and discard them unless a rule says otherwise
    correct: false
  - text: An INSTEAD OF trigger is created along with every view
    correct: false
  - text: PostgreSQL retries the statement against the table named in the view definition
    correct: false
explain: "A view with one table in its FROM clause, no aggregate, no DISTINCT, no grouping and no set operation is automatically updatable, and a column behind an alias still maps to one column of one table. information_schema.tables answers the question directly in is_insertable_into."
```
```quiz
id: rn-colnames
question: "A view was created as SELECT id, email FROM t. The column email is then renamed to email_address. What does SELECT email FROM that view do?"
options:
  - text: It still works, because a view's output column names are fixed when the view is created
    correct: true
  - text: It fails, because the view is stored as text and no longer parses
    correct: false
  - text: It returns null for every row
    correct: false
  - text: It works, but the column comes back under the new name
    correct: false
explain: "A view is stored as a parsed query with its own column list. The reference to the table column follows the rename, so the definition now reads email_address AS email, while the name the view answers to does not change. That fixed interface is what makes a view usable as a compatibility layer."
```
```quiz
id: rn-lost
question: "One BEFORE INSERT OR UPDATE trigger fills whichever of the two columns is null from the other. An update sets the old column to a new value, reports one row updated, and the row does not change. Why?"
options:
  - text: On an update neither column is null, so the branch that copies the new column back over the write runs
    correct: true
  - text: The trigger was disabled, so the update was never seen
    correct: false
  - text: A BEFORE trigger can only reject a row, not change it
    correct: false
  - text: The update was counted and then rolled back by the trigger
    correct: false
explain: "On an insert, the column the writer did not name is null, so null is a usable signal. On an update both columns already hold the previous value, so the ELSE branch runs and assigns the stale value over the one that just arrived. The statement succeeds, the count says one, and the write is gone."
```
```quiz
id: rn-distinct
question: "Why does the update trigger compare NEW and OLD with IS DISTINCT FROM rather than with the inequality operator?"
options:
  - text: Either side can be null, and an inequality involving null is unknown, so the branch would be skipped
    correct: true
  - text: IS DISTINCT FROM is faster on text columns
    correct: false
  - text: The inequality operator cannot be used on record fields in PL/pgSQL
    correct: false
  - text: IS DISTINCT FROM also looks at the columns the statement did not name
    correct: false
explain: "A column being set from null to a value, or to null from a value, is exactly the case a sync trigger must catch, and that is the case where the inequality operator returns unknown instead of true. IS DISTINCT FROM treats two nulls as equal and a null against a value as different, which is the comparison this rule needs."
```
```quiz
id: rn-dropcol
question: "The old column is dropped while the trigger function that assigns it still exists. What happens?"
options:
  - text: The drop succeeds, and the next write to the table fails because the record has no such field
    correct: true
  - text: The drop is refused, because the trigger function depends on the column
    correct: false
  - text: The drop succeeds and the trigger is dropped with it
    correct: false
  - text: The drop succeeds and the assignment is silently skipped from then on
    correct: false
explain: "PL/pgSQL resolves names when the function runs, not when it is created, so there is no dependency for the drop to notice. The cleanup step reports success and the table starts refusing writes on the next insert. Drop the triggers first, then the column."
```
```quiz
id: rn-generated
question: "A stored generated column mirrors the old column onto the new name. What will that column not do?"
options:
  - text: Accept a write under the new name, because a generated column is read-only
    correct: true
  - text: Keep up with updates to the source column
    correct: false
  - text: Appear in a SELECT star
    correct: false
  - text: Survive a restart, because the value is recomputed on every read
    correct: false
explain: "A write naming a generated column is refused with a message about a non-DEFAULT value, which rules the mirror out whenever both names have to be writable. It does track the source column on every update, it is an ordinary column in a star select, and STORED keeps the value on disk while VIRTUAL computes it on read."
```
```quiz
id: rn-sqlite
question: "SQLite renames a column that a view reads. What does it do to the view?"
options:
  - text: It rewrites the view's stored SQL, so the view's own output column takes the new name
    correct: true
  - text: It leaves the view alone, so the view keeps answering under the old name
    correct: false
  - text: It drops the view, since the view can no longer be parsed
    correct: false
  - text: It refuses the rename while a view reads the column
    correct: false
explain: "Since 3.25 SQLite edits the stored SQL of every view, trigger and foreign key that mentions a renamed column. That keeps the referencing objects working, which is the point, but it also renames the view's output column, so a SQLite view cannot stand in for the old name unless it was written with an explicit alias."
```
```mistakes
- mistake: "Renaming the column and deploying the new code as one change"
  fix: "Between the two there is a window in which the running code is wrong, and that window is as long as the slowest process takes to restart. Make the database answer to both names first, deploy, and only then take the old name away."
- mistake: "Testing the new name after the rename and calling the migration verified"
  fix: "The new name always works - that is what the statement did. The thing to test is the statement the deployed code sends, which is the one with the old name in it. If that fails, the migration is not done, it is live."
- mistake: "Creating the compatibility view before moving the table out of the way"
  fix: "The name is taken, so the CREATE VIEW fails and the rename is left half done. Rename the table, rename the column, create the view, all in one transaction, so nothing ever sees a gap."
- mistake: "Assuming the compatibility view is read-only"
  fix: "A simple view over one table is automatically updatable, so inserts, updates and deletes naming the old column all reach the table. Checking is_insertable_into takes one query and saves writing an INSTEAD OF trigger that is not needed."
- mistake: "Building the compatibility view over a join or with DISTINCT in it"
  fix: "That makes it not automatically updatable, so reads keep working and every write through it fails. A compatibility view should be the dullest possible select from exactly one table."
- mistake: "Keeping both columns in step with one trigger for insert and update"
  fix: "The rule that works for an insert - fill whichever side is null - copies the old value back over an update. Write two triggers, one for each event, and compare NEW against OLD in the update one."
- mistake: "Comparing NEW and OLD with the inequality operator in the sync trigger"
  fix: "Setting a column to or from null is the case the trigger exists for, and that is the case where an inequality is unknown rather than true, so the branch is skipped and the write is lost. IS DISTINCT FROM is the comparison that handles nulls."
- mistake: "Dropping the old column while the triggers that name it still exist"
  fix: "The drop succeeds, because a PL/pgSQL body is not resolved until it runs, and then every write to the table fails. The contract step is triggers first, then the column, then the functions."
- mistake: "Reaching for a generated column when both names have to be writable"
  fix: "A generated column refuses writes, so old code that writes the new name gets an error instead of a row. Use it only for the read direction, and use the two triggers when either name can be written."
- mistake: "Expecting a SQLite view to shield old code from a rename"
  fix: "SQLite rewrites the view's stored SQL, which renames the view's own output column along with the table's. Unless the view was written with an explicit alias, the shim disappears at the moment it is needed."
```

## Practice

```task
id: xr-view
title: "The old name, kept by a view"
goal: |
  Work in `/home/learner/lab/schema/rename/view`. The table
  `xr_t (id int PRIMARY KEY, email text, note text)` holds three rows.

  Move the table to `xr_t_new`, rename its `email` column to `email_address`, and put a view back
  in the old table's place so that code naming `xr_t` and `email` keeps working. Prove that reads
  and writes both go through it, and read the catalog's own answer about whether they can.

  Write four files:

  1. `read.txt`: one line, `id|email` for row 1 as it comes out of the view.
  2. `wrote.txt`: one line, `id|email_address` for a row with id 4 that was inserted through the
     view naming the old column, read back from the table under its new name.
  3. `kinds.txt`: two lines, `table_name|table_type|is_insertable_into` from
     `information_schema.tables` for the two relations, ordered by name.
  4. `cols.txt`: the column names the view answers to, one per line, in order.
folder: /home/learner/lab/schema/rename/view
setup: |
  mkdir -p /home/learner/lab/schema/rename/view
  rm -f /home/learner/lab/schema/rename/view/*.txt
  psql -q -c "DROP VIEW IF EXISTS xr_t CASCADE" 2>/dev/null
  psql -q -c "DROP TABLE IF EXISTS xr_t, xr_t_new CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xr_t (id int PRIMARY KEY, email text, note text)" 2>/dev/null
  psql -q -c "INSERT INTO xr_t SELECT g, 'user' || g || '@example.com', 'n' FROM generate_series(1,3) g" 2>/dev/null
hints:
  - "Two relations cannot share a name in one schema, so the table has to move before the view can take its name."
  - "An alias in the view is what makes the old column name reappear, and it is still a straight mapping to one column of one table."
  - "information_schema.tables has a column called is_insertable_into, which answers the writability question without trying a write."
checks:
  - name: The old reader works again
    run: cd /home/learner/lab/schema/rename/view && test -s read.txt && cat read.txt
    expect: "1|user1@example.com"
  - name: A write through the view reached the table
    run: cd /home/learner/lab/schema/rename/view && test -s wrote.txt && cat wrote.txt
    expect: "4|new@example.com"
  - name: The catalog says both can be written
    run: cd /home/learner/lab/schema/rename/view && test -s kinds.txt && cat kinds.txt
    expect: |
      xr_t|VIEW|YES
      xr_t_new|BASE TABLE|YES
  - name: The view carries the old column names
    run: cd /home/learner/lab/schema/rename/view && test -s cols.txt && cat cols.txt
    expect: |
      id
      email
      note
solution: |
  cd /home/learner/lab/schema/rename/view
  psql -q -c "ALTER TABLE xr_t RENAME TO xr_t_new"
  psql -q -c "ALTER TABLE xr_t_new RENAME COLUMN email TO email_address"
  psql -q -c "CREATE VIEW xr_t AS SELECT id, email_address AS email, note FROM xr_t_new"
  psql -q -tA -F '|' -c "select id, email from xr_t where id = 1" > read.txt
  psql -q -c "INSERT INTO xr_t (id, email, note) VALUES (4, 'new@example.com', 'n')"
  psql -q -tA -F '|' -c "select id, email_address from xr_t_new where id = 4" > wrote.txt
  psql -q -tA -F '|' -c "select table_name, table_type, is_insertable_into from information_schema.tables where table_name in ('xr_t', 'xr_t_new') order by 1" > kinds.txt
  psql -q -tA -c "select attname from pg_attribute where attrelid = 'xr_t'::regclass and attnum > 0 order by attnum" > cols.txt
  cat read.txt wrote.txt kinds.txt cols.txt
```
```task
id: xr-sync
title: "Two names, one value"
goal: |
  Work in `/home/learner/lab/schema/rename/sync`. The table `xr_s (id int PRIMARY KEY, email text)`
  holds three rows.

  Add a second column `email_address`, fill it from the first, and keep the two in step with two
  row-level BEFORE triggers, one for INSERT and one for UPDATE, so that a write naming either
  column lands in both. Then write under both names and show that nothing disagrees.

  Insert id 4 naming only `email` with `old@example.com`, insert id 5 naming only
  `email_address` with `new@example.com`, update row 1 through `email` to `one@example.com`, and
  update row 2 through `email_address` to `two@example.com`.

  Write four files:

  1. `inserted.txt`: two lines, `id|email|email_address` for rows 4 and 5, ordered by id.
  2. `updated.txt`: two lines, `id|email|email_address` for rows 1 and 2, ordered by id.
  3. `disagree.txt`: one line, the number of rows where the two columns do not hold the same value.
  4. `kinds.txt`: the `tgtype` of each of your own triggers on the table, one per line, ascending.
folder: /home/learner/lab/schema/rename/sync
setup: |
  mkdir -p /home/learner/lab/schema/rename/sync
  rm -f /home/learner/lab/schema/rename/sync/*.txt
  psql -q -c "DROP TABLE IF EXISTS xr_s CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xr_s (id int PRIMARY KEY, email text)" 2>/dev/null
  psql -q -c "INSERT INTO xr_s SELECT g, 'user' || g || '@example.com' FROM generate_series(1,3) g" 2>/dev/null
hints:
  - "A function body needs dollar quoting, which is easier to write to a file with printf and run with psql -f than to type at a shell prompt."
  - "On an insert the column the writer left out is null; on an update both columns hold the previous value, so the question there is which one changed."
  - "IS DISTINCT FROM is the comparison that treats a null and a value as different, which a plain inequality does not."
  - "tgtype is a bit mask, and the two you want come out as 7 and 19."
checks:
  - name: An insert under either name fills both columns
    run: cd /home/learner/lab/schema/rename/sync && test -s inserted.txt && cat inserted.txt
    expect: |
      4|old@example.com|old@example.com
      5|new@example.com|new@example.com
  - name: An update under either name moves both columns
    run: cd /home/learner/lab/schema/rename/sync && test -s updated.txt && cat updated.txt
    expect: |
      1|one@example.com|one@example.com
      2|two@example.com|two@example.com
  - name: No row disagrees with itself
    run: cd /home/learner/lab/schema/rename/sync && test -s disagree.txt && cat disagree.txt
    expect: "0"
  - name: One trigger for each event
    run: cd /home/learner/lab/schema/rename/sync && test -s kinds.txt && cat kinds.txt
    expect: |
      7
      19
solution: |
  cd /home/learner/lab/schema/rename/sync
  psql -q -c "ALTER TABLE xr_s ADD COLUMN email_address text"
  psql -q -c "UPDATE xr_s SET email_address = email WHERE email_address IS NULL"
  printf 'CREATE OR REPLACE FUNCTION xr_ins() RETURNS trigger AS $fn$\nBEGIN\n  IF NEW.email_address IS NULL THEN\n    NEW.email_address := NEW.email;\n  ELSE\n    NEW.email := NEW.email_address;\n  END IF;\n  RETURN NEW;\nEND;\n$fn$ LANGUAGE plpgsql;\n' > ins.sql
  printf 'CREATE OR REPLACE FUNCTION xr_upd() RETURNS trigger AS $fn$\nBEGIN\n  IF NEW.email IS DISTINCT FROM OLD.email THEN\n    NEW.email_address := NEW.email;\n  ELSIF NEW.email_address IS DISTINCT FROM OLD.email_address THEN\n    NEW.email := NEW.email_address;\n  END IF;\n  RETURN NEW;\nEND;\n$fn$ LANGUAGE plpgsql;\n' > upd.sql
  psql -q -f ins.sql
  psql -q -f upd.sql
  psql -q -c "CREATE TRIGGER xr_ins_t BEFORE INSERT ON xr_s FOR EACH ROW EXECUTE FUNCTION xr_ins()"
  psql -q -c "CREATE TRIGGER xr_upd_t BEFORE UPDATE ON xr_s FOR EACH ROW EXECUTE FUNCTION xr_upd()"
  psql -q -c "INSERT INTO xr_s (id, email) VALUES (4, 'old@example.com')"
  psql -q -c "INSERT INTO xr_s (id, email_address) VALUES (5, 'new@example.com')"
  psql -q -c "UPDATE xr_s SET email = 'one@example.com' WHERE id = 1"
  psql -q -c "UPDATE xr_s SET email_address = 'two@example.com' WHERE id = 2"
  psql -q -tA -F '|' -c "select id, email, email_address from xr_s where id in (4, 5) order by id" > inserted.txt
  psql -q -tA -F '|' -c "select id, email, email_address from xr_s where id in (1, 2) order by id" > updated.txt
  psql -q -tAc "select count(*) from xr_s where email is distinct from email_address" > disagree.txt
  psql -q -tAc "select tgtype from pg_trigger where tgrelid = 'xr_s'::regclass and not tgisinternal order by tgtype" > kinds.txt
  cat inserted.txt updated.txt disagree.txt kinds.txt
```
```task
id: xr-leftovers
title: "What the rename left behind"
goal: |
  Work in `/home/learner/lab/schema/rename/leftovers`. The table
  `xr_l (id serial PRIMARY KEY, email text)` has an index `xr_l_email` on its email column and a
  check constraint `xr_l_email_chk` over it.

  Rename the column to `email_address` and the table to `xr_l2`, then find out what followed the
  renames and what did not. Afterwards, bring the three names that were left behind into line with
  the new table name.

  Write four files:

  1. `idx.txt`: one line, `indexname|indexdef` for the index from `pg_indexes` after both renames.
  2. `con.txt`: one line, the definition of the check constraint from `pg_get_constraintdef`.
  3. `seq.txt`: one line, the sequence behind the id column from `pg_get_serial_sequence`.
  4. `tidy.txt`: three lines after renaming the sequence and both indexes to match the table - the
     sequence from `pg_get_serial_sequence`, then the index names from `pg_indexes` in order.
folder: /home/learner/lab/schema/rename/leftovers
setup: |
  mkdir -p /home/learner/lab/schema/rename/leftovers
  rm -f /home/learner/lab/schema/rename/leftovers/*.txt
  psql -q -c "DROP TABLE IF EXISTS xr_l, xr_l2 CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xr_l (id serial PRIMARY KEY, email text)" 2>/dev/null
  psql -q -c "CREATE INDEX xr_l_email ON xr_l (email)" 2>/dev/null
  psql -q -c "ALTER TABLE xr_l ADD CONSTRAINT xr_l_email_chk CHECK (email <> '')" 2>/dev/null
  psql -q -c "INSERT INTO xr_l (email) VALUES ('a@example.com')" 2>/dev/null
hints:
  - "An index and a check constraint are stored as parsed expressions, so their definitions follow a rename while their own names do not."
  - "pg_get_serial_sequence takes the table and the column and gives the sequence that feeds it, schema and all."
  - "ALTER SEQUENCE and ALTER INDEX both take RENAME TO, and both are catalog-only."
checks:
  - name: The index definition followed, its name did not
    run: cd /home/learner/lab/schema/rename/leftovers && test -s idx.txt && cat idx.txt
    expect: "xr_l_email|CREATE INDEX xr_l_email ON public.xr_l2 USING btree (email_address)"
  - name: The constraint reads the new column name
    run: cd /home/learner/lab/schema/rename/leftovers && test -s con.txt && cat con.txt
    expect: "CHECK ((email_address <> ''::text))"
  - name: The sequence kept the old table's name
    run: cd /home/learner/lab/schema/rename/leftovers && test -s seq.txt && cat seq.txt
    expect: "public.xr_l_id_seq"
  - name: The leftovers were brought into line
    run: cd /home/learner/lab/schema/rename/leftovers && test -s tidy.txt && cat tidy.txt
    expect: |
      public.xr_l2_id_seq
      xr_l2_email
      xr_l2_pkey
solution: |
  cd /home/learner/lab/schema/rename/leftovers
  psql -q -c "ALTER TABLE xr_l RENAME COLUMN email TO email_address"
  psql -q -c "ALTER TABLE xr_l RENAME TO xr_l2"
  psql -q -tA -F '|' -c "select indexname, indexdef from pg_indexes where tablename = 'xr_l2' and indexname = 'xr_l_email'" > idx.txt
  psql -q -tAc "select pg_get_constraintdef(oid) from pg_constraint where conname = 'xr_l_email_chk'" > con.txt
  psql -q -tAc "select pg_get_serial_sequence('xr_l2', 'id')" > seq.txt
  psql -q -c "ALTER SEQUENCE xr_l_id_seq RENAME TO xr_l2_id_seq"
  psql -q -c "ALTER INDEX xr_l_email RENAME TO xr_l2_email"
  psql -q -c "ALTER INDEX xr_l_pkey RENAME TO xr_l2_pkey"
  psql -q -tAc "select pg_get_serial_sequence('xr_l2', 'id')" > tidy.txt
  psql -q -tAc "select indexname from pg_indexes where tablename = 'xr_l2' order by indexname" >> tidy.txt
  cat idx.txt con.txt seq.txt tidy.txt
```
