---
id: dependencies-and-cascade
title: "Dependencies and cascade"
summary: "PostgreSQL refuses to drop a column that something depends on, and offers CASCADE. The catalog knows about views, constraints, indexes and one kind of function, and knows nothing at all about the rest of your code, which is why CASCADE is a question and not an answer."
minutes: 50
objectives:
  - Read every object that depends on a table or a column out of pg_depend
  - Tell the four dependency types apart and know which ones die quietly
  - Read the DETAIL list of a refused drop, including the transitive lines
  - Use a transaction and a rollback to see what CASCADE would take
  - Find the objects CASCADE knows nothing about, and what they do afterwards
  - Know which function bodies record a dependency and which do not
  - Watch CASCADE on a parent table take the child's constraint and leave the rows
  - Save view definitions, change the column, and put the views back in one transaction
  - Use pg_describe_object and pg_identify_object to make a dependency list readable
  - Say what MySQL and SQLite do when a view or an index reads a dropped column
sources:
  - title: "PostgreSQL dependency tracking"
    url: https://www.postgresql.org/docs/18/ddl-depend.html
  - title: "PostgreSQL pg_depend"
    url: https://www.postgresql.org/docs/18/catalog-pg-depend.html
resources:
  - title: "PostgreSQL object information functions"
    url: https://www.postgresql.org/docs/18/functions-info.html
    kind: reference
  - title: "PostgreSQL DROP VIEW"
    url: https://www.postgresql.org/docs/18/sql-dropview.html
    kind: reference
  - title: "MySQL view restrictions"
    url: https://dev.mysql.com/doc/refman/8.4/en/view-restrictions.html
    kind: reference
  - title: "SQLite ALTER TABLE DROP COLUMN"
    url: https://www.sqlite.org/lang_altertable.html
    kind: reference
---

The previous lesson dealt with the code that reads a column, which the database cannot see. This
one deals with the objects that read it, which the database can. Every view, index, constraint,
default, generated column and one particular kind of function that mentions a column leaves a row
in a catalog table saying so, and that catalog is what makes a drop fail with a message instead of
leaving a broken database behind. [[the-catalogs]]

Two words decide what happens when something does depend on it. RESTRICT is the default and means
refuse, which is why you have seen the hint about CASCADE several times already in this module.
CASCADE means drop the dependent objects too, and it is the most dangerous word in DDL, not because
it does something unexpected but because it does exactly what it says to things you had forgotten
about. A materialized view dropped by CASCADE takes its stored rows with it. A view dropped by
CASCADE takes its grants. [[roles-and-security]]

So the useful skill is not knowing that CASCADE exists. It is being able to answer the question
CASCADE is asking: what depends on this, which of those things matter, and what else out there
depends on it that the catalog has never heard of. This lesson answers all three with the catalog,
a transaction that gets rolled back, and three functions that look the same and are not.

## A column with everything hanging off it

One table, one column, and as many dependents as will fit on it: two views, one of them reading the
other, a materialized view, an index, a check constraint, a child table pointing at the key, and
three functions.

```console runnable
$ psql -q -c "DROP SCHEMA public CASCADE" -c "CREATE SCHEMA public"
$ psql -q -c "CREATE TABLE dc_t (id int PRIMARY KEY, email text, note text DEFAULT 'n')"
$ psql -q -c "INSERT INTO dc_t SELECT g, 'user' || g || '@example.com', 'n' FROM generate_series(1,1000) g"
```
```console runnable
$ psql -c "CREATE VIEW dc_v AS SELECT id, email FROM dc_t"
CREATE VIEW
$ psql -c "CREATE VIEW dc_v2 AS SELECT id, upper(email) AS up FROM dc_v"
CREATE VIEW
$ psql -c "CREATE MATERIALIZED VIEW dc_m AS SELECT id, email FROM dc_t"
SELECT 1000
```

A materialized view reports what it stored, which is the first hint that it holds rows of its own
rather than a rule.

```console runnable
$ psql -c "CREATE INDEX dc_email ON dc_t (email)"
CREATE INDEX
$ psql -c "ALTER TABLE dc_t ADD CONSTRAINT dc_email_chk CHECK (email <> '')"
ALTER TABLE
$ psql -c "CREATE TABLE dc_c (id int PRIMARY KEY, pid int REFERENCES dc_t(id))"
CREATE TABLE
```

Now the three functions. Two of them have quoted bodies, one PL/pgSQL and one SQL, which means the
body is a string the server stores and parses later. Dollar quoting makes them easier to write to a
file than to type at a prompt.

```console runnable
$ printf 'CREATE FUNCTION dc_f() RETURNS bigint AS $fn$\nBEGIN\n  RETURN (SELECT count(*) FROM dc_t WHERE email IS NOT NULL);\nEND;\n$fn$ LANGUAGE plpgsql;\nCREATE FUNCTION dc_qf() RETURNS bigint AS $fn$\n  SELECT count(*) FROM dc_t WHERE email IS NOT NULL;\n$fn$ LANGUAGE sql;\n' > ~/lab/dc_fn.sql
$ cat ~/lab/dc_fn.sql
CREATE FUNCTION dc_f() RETURNS bigint AS $fn$
BEGIN
  RETURN (SELECT count(*) FROM dc_t WHERE email IS NOT NULL);
END;
$fn$ LANGUAGE plpgsql;
CREATE FUNCTION dc_qf() RETURNS bigint AS $fn$
  SELECT count(*) FROM dc_t WHERE email IS NOT NULL;
$fn$ LANGUAGE sql;
```
```console runnable
$ psql -q -f ~/lab/dc_fn.sql
```

The third is the same query written as a standard SQL function body with BEGIN ATOMIC, which
PostgreSQL parses at creation time and keeps as a parse tree. Remember that difference, because it
is the one that decides whether the catalog knows the function exists. [[functions-and-procedures]]

```console runnable
$ psql -c "CREATE FUNCTION dc_sf() RETURNS bigint LANGUAGE sql BEGIN ATOMIC SELECT count(*) FROM dc_t WHERE email IS NOT NULL; END"
CREATE FUNCTION
```

Everything in the schema, by kind.

```console runnable
$ psql -tA -F '|' -c "select relkind, relname from pg_class where relnamespace = 'public'::regnamespace and relkind in ('r', 'v', 'm', 'i') order by relkind, relname"
i|dc_c_pkey
i|dc_email
i|dc_t_pkey
m|dc_m
r|dc_c
r|dc_t
v|dc_v
v|dc_v2
```

## What the catalog records

`pg_depend` has one row per dependency. The referenced side is `refclassid`, `refobjid` and
`refobjsubid`, where the subid is the column number for a table, so a dependency on a column and a
dependency on the whole table are told apart by that one number. The dependent side is `classid`,
`objid` and `objsubid`, and `pg_describe_object` turns those three numbers into something readable.

```console runnable
$ psql -tA -F '|' -c "select d.deptype, pg_describe_object(d.classid, d.objid, d.objsubid) from pg_depend d where d.refclassid = 'pg_class'::regclass and d.refobjid = 'dc_t'::regclass and d.refobjsubid = (select attnum from pg_attribute where attrelid = 'dc_t'::regclass and attname = 'email') order by 1, 2"
a|constraint dc_email_chk on table dc_t
a|index dc_email
n|constraint dc_email_chk on table dc_t
n|function dc_sf()
n|rule _RETURN on materialized view dc_m
n|rule _RETURN on view dc_v
```

Six rows for one column. The index and the check constraint are `a`, for automatic, which means
they belong to the column and are dropped with it, silently, no questions asked. The views' rules
and the BEGIN ATOMIC function are `n`, for normal, which means they are separate objects that read
the column and the drop will be refused on their account.

The check constraint appears twice, once as `a` and once as `n`. That is not a duplicate: a
constraint is attached to the column, which is the automatic dependency, and its expression reads
the column, which is the normal one. For a single column check both rows point at the same place.

The other two functions are not in the list at all.

```console runnable
$ psql -tA -F '|' -c "select deptype, count(*) from pg_depend where refclassid = 'pg_class'::regclass and refobjid = 'dc_t'::regclass group by 1 order by 1"
a|5
i|2
n|7
```

The `i` rows are internal: the primary key constraint owns its index and the table owns its TOAST
table, and neither can be dropped on its own. Those five automatic rows and seven normal rows are
every dependency in the table, which is worth seeing in full with the column number next to each
one.

```console runnable
$ psql -tA -F '|' -c "select d.deptype, d.refobjsubid, pg_describe_object(d.classid, d.objid, d.objsubid) from pg_depend d where d.refclassid = 'pg_class'::regclass and d.refobjid = 'dc_t'::regclass and d.deptype <> 'i' order by 1, 2, 3"
a|1|constraint dc_t_id_not_null on table dc_t
a|1|constraint dc_t_pkey on table dc_t
a|2|constraint dc_email_chk on table dc_t
a|2|index dc_email
a|3|default value for column note of table dc_t
n|1|constraint dc_c_pid_fkey on table dc_c
n|1|rule _RETURN on materialized view dc_m
n|1|rule _RETURN on view dc_v
n|2|constraint dc_email_chk on table dc_t
n|2|function dc_sf()
n|2|rule _RETURN on materialized view dc_m
n|2|rule _RETURN on view dc_v
```

Read down the subid column and the whole picture is there. Column 1 is the key, so it carries the
not-null constraint and the primary key, the child table's foreign key, and the two rules that
select it. Column 2 is `email` with everything from the previous listing. Column 3 is `note`, whose
only dependent is its own default expression. The four types that appear in practice are `a`
automatic, `n` normal, `i` internal and `e`, which belongs to objects owned by an extension.

## RESTRICT is the default

Now try to drop the column with no CASCADE, which is the same as asking for RESTRICT.

```console runnable
$ psql -c "ALTER TABLE dc_t DROP COLUMN email" 2>&1 | head -8
ERROR:  cannot drop column email of table dc_t because other objects depend on it
DETAIL:  view dc_v depends on column email of table dc_t
view dc_v2 depends on view dc_v
materialized view dc_m depends on column email of table dc_t
function dc_sf() depends on column email of table dc_t
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
```

The DETAIL is the list to read carefully, and the second line is a different kind of statement from
the others. Three lines say an object depends on the column. The line about `dc_v2` says an object
depends on another object that depends on the column, which is PostgreSQL walking the graph for
you. The index and the check constraint are not mentioned at all, because they are automatic and
nobody needs to be warned about them.

## Looking before you leap

CASCADE prints what it dropped. DDL in PostgreSQL is transactional, so the way to read that list
before living with it is to do the whole thing inside a transaction and roll it back.

```console runnable
$ psql -q -c "BEGIN; ALTER TABLE dc_t DROP COLUMN email CASCADE; ROLLBACK" 2>&1
NOTICE:  drop cascades to 4 other objects
DETAIL:  drop cascades to view dc_v
drop cascades to view dc_v2
drop cascades to materialized view dc_m
drop cascades to function dc_sf()
```

Four objects, named, in dependency order. And because the transaction was rolled back, all four are
still there.

```console runnable
$ psql -tAc "select count(*) from pg_class where relname in ('dc_v', 'dc_v2', 'dc_m')"
3
```

This is the single most useful habit in this lesson. A migration that is about to use CASCADE can
be run against the real database, read, and abandoned, and the only cost is a few milliseconds of
`AccessExclusiveLock`.

## What CASCADE does not know about

Before the real drop, all three functions answer.

```console runnable
$ psql -tAc "select dc_f()"
1000
$ psql -tAc "select dc_qf()"
1000
$ psql -tAc "select dc_sf()"
1000
```

Now do it for real.

```console runnable
$ psql -q -c "ALTER TABLE dc_t DROP COLUMN email CASCADE" 2>&1
NOTICE:  drop cascades to 4 other objects
DETAIL:  drop cascades to view dc_v
drop cascades to view dc_v2
drop cascades to materialized view dc_m
drop cascades to function dc_sf()
```

The same four objects, and the schema afterwards is down to two tables and their keys. Both views
and the materialized view are gone, and so is the index and the check constraint, which were never
mentioned.

```console runnable
$ psql -tA -F '|' -c "select relkind, relname from pg_class where relnamespace = 'public'::regnamespace and relkind in ('r', 'v', 'm', 'i') order by relkind, relname"
i|dc_c_pkey
i|dc_t_pkey
r|dc_c
r|dc_t
```

Two functions survived, because nothing recorded that they read the column.

```console runnable
$ psql -tA -F '|' -c "select proname from pg_proc where pronamespace = 'public'::regnamespace order by proname"
dc_f
dc_qf
```

They are not useful any more, though. Both fail the moment they run, and the error points into the
body, which is the only place the column name was ever written down.

```console runnable
$ psql -c "select dc_f()" 2>&1 | head -4
ERROR:  column "email" does not exist
LINE 1: (SELECT count(*) FROM dc_t WHERE email IS NOT NULL)
                                         ^
QUERY:  (SELECT count(*) FROM dc_t WHERE email IS NOT NULL)
```
```console runnable
$ psql -c "select dc_qf()" 2>&1 | head -3
ERROR:  column "email" does not exist
LINE 2:   SELECT count(*) FROM dc_t WHERE email IS NOT NULL;
                                          ^
```

That is the whole asymmetry of this lesson. A view that reads the column is an object, so the drop
is refused and CASCADE at least tells you what it took. A function body that reads the column is a
string, so nothing is refused, nothing is reported, and the failure arrives later, from whoever
calls it. Prepared statements in a connection pool, SQL in the application, a dashboard query and a
nightly report are all in the same category as those two functions. [[from-application-code]]

The automatic dependents went quietly, as promised.

```console runnable
$ psql -tA -F '|' -c "select conname, contype from pg_constraint where conrelid = 'dc_t'::regclass order by conname"
dc_t_id_not_null|n
dc_t_pkey|p
```

The foreign key is still there, because it depends on the key column and nothing happened to that.

```console runnable
$ psql -tA -F '|' -c "select conname, conrelid::regclass::text from pg_constraint where contype = 'f' order by conname"
dc_c_pid_fkey|dc_c
```

## Automatic dependencies die quietly

Worth seeing on its own, because it is the case where CASCADE is not needed and nothing is printed.
A column with nothing but an index on it.

```console runnable
$ psql -q -c "CREATE TABLE dc_q (id int PRIMARY KEY, v text)"
$ psql -q -c "CREATE INDEX dc_q_v ON dc_q (v)"
```
```console runnable
$ psql -c "ALTER TABLE dc_q DROP COLUMN v" 2>&1
ALTER TABLE
```

No error, no notice, no CASCADE, and the index is gone.

```console runnable
$ psql -tA -F '|' -c "select count(*) from pg_indexes where tablename = 'dc_q' and indexname = 'dc_q_v'"
0
```

An index belongs to its columns. A unique constraint, a primary key, a default expression and a
single-column check are the same: they are part of the column's definition rather than separate
objects that read it, so they are removed with it. This is also why dropping a column can quietly
remove the index that was holding a query together. [[indexes]]

## The chain keeps going

A view on a view is the common shape, and it is where the transitive line in the DETAIL comes from.

```console runnable
$ psql -q -c "CREATE TABLE dc_w (id int PRIMARY KEY, v text)"
$ psql -q -c "CREATE VIEW dc_w1 AS SELECT id, v FROM dc_w" -c "CREATE VIEW dc_w2 AS SELECT id FROM dc_w1"
```
```console runnable
$ psql -c "DROP VIEW dc_w1" 2>&1 | head -4
ERROR:  cannot drop view dc_w1 because other objects depend on it
DETAIL:  view dc_w2 depends on view dc_w1
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
```

The refusal is about the other view, not about the table. CASCADE walks as far as it has to.

```console runnable
$ psql -q -c "DROP VIEW dc_w1 CASCADE" 2>&1
NOTICE:  drop cascades to view dc_w2
```
```console runnable
$ psql -tAc "select count(*) from pg_class where relname in ('dc_w1', 'dc_w2')"
0
```

## A parent table and the child's constraint

Here is the surprise worth knowing before you ever type CASCADE on a table. A child table with a
foreign key to a parent does not depend on the parent as a table; its constraint does.

```console runnable
$ psql -q -c "CREATE TABLE dc_p (id int PRIMARY KEY)" -c "CREATE TABLE dc_k (id int PRIMARY KEY, pid int REFERENCES dc_p(id))"
$ psql -q -c "INSERT INTO dc_p SELECT g FROM generate_series(1,3) g" -c "INSERT INTO dc_k SELECT g, g FROM generate_series(1,3) g"
```
```console runnable
$ psql -c "DROP TABLE dc_p" 2>&1 | head -4
ERROR:  cannot drop table dc_p because other objects depend on it
DETAIL:  constraint dc_k_pid_fkey on table dc_k depends on table dc_p
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
```

The DETAIL says it plainly: the constraint depends on the table. So CASCADE drops the constraint.

```console runnable
$ psql -q -c "DROP TABLE dc_p CASCADE" 2>&1
NOTICE:  drop cascades to constraint dc_k_pid_fkey on table dc_k
```

The child table is still there, with all of its rows, and the column that used to point at the
parent still holds the values it held. What it no longer holds is any guarantee. [[constraints]]

```console runnable
$ psql -tA -F '|' -c "select count(*) from dc_k, (select count(*) as c from pg_constraint where conrelid = 'dc_k'::regclass and contype = 'f') s group by s.c"
3
```
```console runnable
$ psql -tA -F '|' -c "select count(*) from pg_constraint where conrelid = 'dc_k'::regclass and contype = 'f'"
0
```

Nothing was lost and nothing was reported as a problem, and the database is now one where that
column means less than it did yesterday. This is the kind of thing to look for in the CASCADE
notice before it is a surprise six months later.

## A generated column is a dependent too

A generated column reads another column of the same row, which is a normal dependency like any
other.

```console runnable
$ psql -q -c "CREATE TABLE dc_g (id int PRIMARY KEY, email text, up text GENERATED ALWAYS AS (upper(email)) STORED)"
$ psql -q -c "INSERT INTO dc_g (id, email) VALUES (1, 'a@example.com')"
```
```console runnable
$ psql -c "ALTER TABLE dc_g DROP COLUMN email" 2>&1 | head -4
ERROR:  cannot drop column email of table dc_g because other objects depend on it
DETAIL:  column up of table dc_g depends on column email of table dc_g
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
```

The dependent is a column rather than a separate relation, which is the one case where CASCADE
removes part of a table instead of a whole object.

```console runnable
$ psql -q -c "ALTER TABLE dc_g DROP COLUMN email CASCADE" 2>&1
NOTICE:  drop cascades to column up of table dc_g
```
```console runnable
$ psql -tA -F '|' -c "select attname from pg_attribute where attrelid = 'dc_g'::regclass and attnum > 0 and not attisdropped order by attnum"
id
```

## Save the definitions, then change the column

The practical shape of all of this is the recipe for changing a column that views read. A hundred
rows, a view over them and a second view aggregating the first.

```console runnable
$ psql -q -c "CREATE TABLE dc_r (id int PRIMARY KEY, amount numeric(10,2))"
$ psql -q -c "INSERT INTO dc_r SELECT g, g * 1.5 FROM generate_series(1,100) g"
$ psql -q -c "CREATE VIEW dc_rv AS SELECT id, amount FROM dc_r" -c "CREATE VIEW dc_rv2 AS SELECT count(*) AS n, sum(amount) AS total FROM dc_rv"
```

The type change is refused, with the same kind of message as a column drop.

```console runnable
$ psql -c "ALTER TABLE dc_r ALTER COLUMN amount TYPE numeric(12,4)" 2>&1 | head -3
ERROR:  cannot alter type of a column used by a view or rule
DETAIL:  rule _RETURN on view dc_rv depends on column "amount"
```

Finding the views by hand is the first job, and there are two ways. The catalog is exact.

```console runnable
$ psql -tA -F '|' -c "select d.deptype, (pg_identify_object(d.classid, d.objid, d.objsubid)).type, (pg_identify_object(d.classid, d.objid, d.objsubid)).identity from pg_depend d where d.refclassid = 'pg_class'::regclass and d.refobjid = 'dc_r'::regclass and d.deptype = 'n' order by 3"
n|rule|"_RETURN" on public.dc_rv
n|rule|"_RETURN" on public.dc_rv
```

Two rows for one view, one per column it reads, which is `pg_identify_object` giving the same
answer as `pg_describe_object` in three fields instead of one sentence. The second way is a text
search over the stored definitions, which is quicker to type and less trustworthy.

```console runnable
$ psql -tA -F '|' -c "select viewname from pg_views where schemaname = 'public' and definition ilike '%amount%' order by viewname"
dc_rv
dc_rv2
```

That found the second view as well, which is correct here and only by luck: the aggregate really
does read the column, through the first view. A text search also finds a column name in a string
literal, in a comment and in another table that happens to use the same word, and misses anything
built at runtime. Use it to look, use `pg_depend` to decide.

The change itself is a script that drops, alters and rebuilds, and the definitions for the rebuild
come out of the catalog rather than out of memory.

```console runnable
$ printf 'DROP VIEW dc_rv CASCADE;\nALTER TABLE dc_r ALTER COLUMN amount TYPE numeric(12,4);\n' > ~/lab/dc_fix.sql
$ psql -tAc "select 'CREATE VIEW ' || c.relname || ' AS ' || pg_get_viewdef(c.oid, true) from pg_class c where c.relname in ('dc_rv', 'dc_rv2') order by c.relname" >> ~/lab/dc_fix.sql
```

`pg_get_viewdef` renders the stored parse tree, so what comes back is the query as PostgreSQL
understands it rather than as it was typed, and CREATE VIEW with the name in front of it is a
statement that can be replayed. [[views]]

```console runnable
$ cat ~/lab/dc_fix.sql
DROP VIEW dc_rv CASCADE;
ALTER TABLE dc_r ALTER COLUMN amount TYPE numeric(12,4);
CREATE VIEW dc_rv AS  SELECT id,
    amount
   FROM dc_r;
CREATE VIEW dc_rv2 AS  SELECT count(*) AS n,
    sum(amount) AS total
   FROM dc_rv;
```

Run it as one transaction. The `-1` is what makes the whole file a single transaction, so nothing
ever sees a moment where the views do not exist, and if any statement fails the column keeps its
old type.

```console runnable
$ psql -q -1 -f ~/lab/dc_fix.sql 2>&1
psql:/home/learner/lab/dc_fix.sql:1: NOTICE:  drop cascades to view dc_rv2
```

The notice is prefixed with the file and the line it came from, which is `psql` being helpful about
scripts. The column has its new type and both views are back.

```console runnable
$ psql -tA -F '|' -c "select format_type(atttypid, atttypmod) from pg_attribute where attrelid = 'dc_r'::regclass and attname = 'amount'"
numeric(12,4)
```
```console runnable
$ psql -tA -F '|' -c "select relkind, relname from pg_class where relname in ('dc_rv', 'dc_rv2') order by relname"
v|dc_rv
v|dc_rv2
```
```console runnable
$ psql -tA -F '|' -c "select n, total from dc_rv2"
100|7575.0000
```

What this recipe does not carry over is anything the catalog does not put in `pg_get_viewdef`. The
grants on the old view are gone, because the new view is a new object with a default ACL, and so
are comments, row level security policies and the owner if the script is run by somebody else.
Those have to be collected and replayed too, which is what a migration tool does for you and what
you have to remember when you are doing it by hand. [[migrations]]

```console runnable
$ rm -f ~/lab/dc_fix.sql
$ psql -q -c "DROP VIEW dc_rv2" -c "DROP VIEW dc_rv" -c "DROP TABLE dc_r" -c "DROP TABLE dc_g"
```

## The other engines

MySQL records which tables a view reads, in `information_schema.view_table_usage`, and does nothing
with it.

```console runnable
$ mysql learner -e "drop view if exists dc_m_v; drop table if exists dc_m_c, dc_m_p;"
$ mysql learner -e "create table dc_m_p (id int primary key, email varchar(60));"
$ mysql learner -e "insert into dc_m_p values (1, 'a@example.com');"
$ mysql learner -e "create view dc_m_v as select id, email from dc_m_p;"
```
```console runnable
$ mysql learner -e "select view_name, table_name from information_schema.view_table_usage where view_schema = 'learner';"
VIEW_NAME	TABLE_NAME
dc_m_v	dc_m_p
```

The view works, as it should.

```console runnable
$ mysql learner -e "select id, email from dc_m_v;"
id	email
1	a@example.com
```

Now drop the column it reads.

```console runnable
$ mysql learner -e "alter table dc_m_p drop column email;"
```

Nothing was refused and nothing was reported. The view is not dropped, it is broken, and it says so
only when somebody selects from it.

```console runnable
$ mysql learner -e "select * from dc_m_v;" 2>&1 | head -2
ERROR 1356 (HY000) at line 1: View 'learner.dc_m_v' references invalid table(s) or column(s) or function(s) or definer/invoker of view lack rights to use them
```

MySQL has no RESTRICT or CASCADE for this, because it never refuses in the first place. Foreign
keys are the exception, and there it does refuse.

```console runnable
$ mysql learner -e "create table dc_m_c (id int primary key, pid int, constraint dc_m_fk foreign key (pid) references dc_m_p(id));"
$ mysql learner -e "alter table dc_m_c drop column pid;" 2>&1 | head -2
ERROR 1828 (HY000) at line 1: Cannot drop column 'pid': needed in a foreign key constraint 'dc_m_fk'
```
```console runnable
$ mysql learner -e "drop view if exists dc_m_v; drop table if exists dc_m_c, dc_m_p;"
```

SQLite is the strictest of the three. Its DROP COLUMN, added in 3.35, checks the whole schema and
refuses if the column is mentioned anywhere it cannot fix.

```console runnable
$ rm -f ~/lab/dc.db
$ sqlite3 ~/lab/dc.db "create table t (id integer primary key, email text, v text); insert into t (email, v) values ('a@example.com', 'x'); create index t_email on t (email); create view tv as select id, email from t; select id, email from tv;"
1|a@example.com
```
```console runnable
$ sqlite3 ~/lab/dc.db "alter table t drop column email;" 2>&1 | head -3
Error: stepping, error in index t_email after drop column: no such column: email
```

The index first. Drop the index and the view is next in line.

```console runnable
$ sqlite3 ~/lab/dc.db "drop index t_email; alter table t drop column email;" 2>&1 | head -3
Error: stepping, error in view tv after drop column: no such column: email
```

Both messages are the same shape: SQLite applied the change in memory, found that the rest of the
schema no longer parses, and gave up on the whole statement. The view it is complaining about is
untouched.

```console runnable
$ sqlite3 ~/lab/dc.db "select sql from sqlite_master where name = 'tv';"
CREATE VIEW tv as select id, email from t
```

A column that nothing mentions drops without any of this.

```console runnable
$ sqlite3 ~/lab/dc.db "alter table t drop column v; select name from pragma_table_info('t');"
id
email
```
```console runnable
$ sqlite3 ~/lab/dc.db "select id, email from tv;" 2>&1 | head -3
1|a@example.com
```

So all three engines take a different position. PostgreSQL knows what depends on the column and
asks you to say CASCADE. SQLite knows and refuses, leaving you to drop the index or the view
yourself. MySQL does not look. [[other-engines]]

## Putting it away

```console runnable
$ rm -f ~/lab/dc.db ~/lab/dc_fn.sql
$ psql -q -c "DROP SCHEMA public CASCADE" -c "CREATE SCHEMA public"
```

A dependency is a row in a catalog table, and everything in this lesson follows from which objects
write one. Views, indexes, constraints, defaults, generated columns and BEGIN ATOMIC functions do.
Quoted function bodies, prepared statements, the application and the reporting tool do not, and for
those a column drop is not refused, not reported and not noticed until something runs. So read the
DETAIL list, run the CASCADE inside a transaction and read the notice, and then go and look for the
things the list could never contain. That closes this module: what each kind of change locks, what
it rewrites, how to bound the wait, how to rename without breaking anybody, and how to find out
what you are about to break. The next module is about views in their own right, which have turned
up here twice already, once as a tool for compatibility and once as the thing most likely to stand
in the way of a change.

```quiz
id: dc-types
question: "A column has an index and a check constraint on it, and a view that reads it. Which of the three is mentioned when the column is dropped?"
options:
  - text: The view only - the index and the constraint are automatic dependents and go silently
    correct: true
  - text: All three, in the DETAIL of the error
    correct: false
  - text: The index only, because it holds data of its own
    correct: false
  - text: None of them, because a column drop never checks dependencies
    correct: false
explain: "An index, a default, a single-column check and a primary key have an automatic dependency on the column: they are part of its definition, so they are removed with it, without a warning and without needing CASCADE. A view has a normal dependency, so it is what the refusal is about."
```
```quiz
id: dc-detail
question: "The DETAIL of a refused column drop contains the line about one view depending on another view. What is that line telling you?"
options:
  - text: That the dependency is transitive, and CASCADE would walk past the first view to the second
    correct: true
  - text: That the second view has to be dropped before the first one can be
    correct: false
  - text: That the two views are the same object under two names
    correct: false
  - text: That the second view does not depend on the column and can be ignored
    correct: false
explain: "PostgreSQL walks the dependency graph and prints every edge it found, so a line can be about an object depending on another object rather than on the column. That is the warning that CASCADE reaches further than the list of direct dependents."
```
```quiz
id: dc-rollback
question: "You want to know what CASCADE would drop before you commit to it. What is the cheapest way to find out exactly?"
options:
  - text: Run the drop with CASCADE inside a transaction, read the notice, and roll back
    correct: true
  - text: Read pg_depend and work out the closure by hand
    correct: false
  - text: Run it on a copy of the database restored from last night's backup
    correct: false
  - text: There is no way - CASCADE reports only after it has committed
    correct: false
explain: "DDL in PostgreSQL is transactional, so BEGIN, the CASCADE, and ROLLBACK gives you the full notice with the objects named in dependency order and leaves the database exactly as it was. The only cost is the moment of AccessExclusiveLock while it runs."
```
```quiz
id: dc-functions
question: "Three functions read the same column: one PL/pgSQL with a quoted body, one SQL with a quoted body, one SQL written with BEGIN ATOMIC. Which of them does the catalog know about?"
options:
  - text: The BEGIN ATOMIC one, because its body is parsed at creation time and stored as a parse tree
    correct: true
  - text: Both SQL ones, because SQL function bodies are always parsed
    correct: false
  - text: All three, since a function body is always checked against the schema
    correct: false
  - text: None, because functions never depend on tables
    correct: false
explain: "A quoted body is a string that is parsed when the function runs, so there is nothing to record a dependency against. A standard SQL body written with BEGIN ATOMIC is parsed when the function is created, which records dependencies on everything it reads and makes the function a dependent object like a view."
```
```quiz
id: dc-after
question: "A column is dropped with CASCADE. What happens to a PL/pgSQL function whose body reads that column?"
options:
  - text: It survives untouched and fails the next time it is called
    correct: true
  - text: It is dropped along with the views
    correct: false
  - text: The drop is refused because of it
    correct: false
  - text: It keeps working, returning null for the missing column
    correct: false
explain: "Nothing recorded that the function read the column, so nothing refused the drop and nothing reported it. The function is still there and still valid as far as the catalog is concerned, and the error arrives from whoever calls it, pointing at a line inside the body."
```
```quiz
id: dc-parent
question: "A child table has a foreign key to a parent. DROP TABLE parent CASCADE is run. What happens to the child?"
options:
  - text: The child keeps its rows and loses the constraint, so the column no longer guarantees anything
    correct: true
  - text: The child is dropped too, because it depends on the parent
    correct: false
  - text: The child's rows are deleted but the table stays
    correct: false
  - text: The child's column is set to null in every row
    correct: false
explain: "The dependent object is the constraint, not the table, so that is what CASCADE drops. The notice says so in as many words, and afterwards the child table holds the same rows pointing at a parent that no longer exists."
```
```quiz
id: dc-generated
question: "A table has a stored generated column computed from another column. The source column is dropped. What happens?"
options:
  - text: The drop is refused, and CASCADE removes the generated column as well
    correct: true
  - text: The drop succeeds and the generated column keeps its last computed value
    correct: false
  - text: The drop succeeds and the generated column becomes null
    correct: false
  - text: The drop is refused and there is no way to proceed without recreating the table
    correct: false
explain: "A generated column has a normal dependency on the columns its expression reads, so it behaves like a view: the plain drop is refused, and CASCADE drops the generated column. It is the one case where CASCADE removes part of a table rather than a whole object."
```
```quiz
id: dc-replay
question: "A column that two views read has to change type. What does the drop and recreate recipe not carry over by itself?"
options:
  - text: The grants, comments and policies on the old views, because the recreated ones are new objects
    correct: true
  - text: The view definitions, which have to be remembered from somewhere else
    correct: false
  - text: The rows, which are lost when the views are dropped
    correct: false
  - text: The dependency rows, which have to be inserted into pg_depend by hand
    correct: false
explain: "pg_get_viewdef gives you the definition back exactly, so the queries are safe. What a new object does not inherit is the ACL, the comments, the row level security policies or the owner, which is why the collect and replay step has to cover more than the definition."
```
```quiz
id: dc-engines
question: "What happens in MySQL when a column is dropped out from under a view that reads it?"
options:
  - text: The drop succeeds with no error, and the view fails the next time it is selected from
    correct: true
  - text: The drop is refused, as in PostgreSQL
    correct: false
  - text: The view is dropped along with the column
    correct: false
  - text: The view is rewritten to leave the column out
    correct: false
explain: "MySQL records which tables a view reads in information_schema.view_table_usage and does not act on it, so there is nothing to say RESTRICT or CASCADE to. The view becomes invalid and reports it only when it is used. SQLite is the opposite extreme and refuses the drop while anything in the schema mentions the column."
```
```mistakes
- mistake: "Typing CASCADE to make the error go away"
  fix: "The error is the only list you will get of what is about to be dropped. Read the DETAIL, then run the CASCADE inside a transaction and read the notice, and only then decide. The statement that worked first time is the one nobody looked at."
- mistake: "Treating the dependency list as the list of things that will break"
  fix: "It is the list of things the catalog knows about. Application SQL, prepared statements in a pool, quoted function bodies, dashboards and reports are not in it, and for those the drop is a success followed by an outage."
- mistake: "Dropping a materialized view with CASCADE and planning to recreate it after"
  fix: "A materialized view holds rows, and the definition that comes back from the catalog does not bring them. Recreating it means running the query again, which on a large one is the expensive part of the migration rather than an afterthought."
- mistake: "Reading only the first DETAIL line"
  fix: "The list is as long as the graph. The lines that name one object depending on another object are the transitive ones, and they are the reason CASCADE takes more than you were looking at."
- mistake: "Changing a column that views read without saving the definitions first"
  fix: "pg_get_viewdef gives you the exact query while the view still exists, and nothing gives it to you afterwards. Collect the definitions, then drop, then alter, then replay, all from one script."
- mistake: "Doing the drop, the change and the recreate as separate statements outside a transaction"
  fix: "Between them the views do not exist, so anything that reads them fails, and a failure halfway leaves the schema in a state nobody designed. Run the whole script as one transaction with psql -1 or an explicit BEGIN."
- mistake: "Assuming grants come back with the view"
  fix: "A recreated view is a new object with a default ACL, so every GRANT on the old one is gone and the application loses access at the moment the migration reports success. Collect the grants, the comments and the policies along with the definition."
- mistake: "Running DROP TABLE parent CASCADE to clean up"
  fix: "That drops the children's foreign key constraints and leaves their rows pointing at nothing. The notice tells you which constraints went; recreate them against the new parent or the orphan rows are now the normal state."
- mistake: "Proving nothing depends on a column with a text search over pg_views"
  fix: "A text search finds the name in string literals, in comments and in unrelated tables, and misses anything built at runtime or hidden behind another view. Use it to find candidates and pg_depend to decide."
- mistake: "Assuming the other engines behave the same way"
  fix: "MySQL does not look, so the drop succeeds and the view breaks silently. SQLite looks and refuses while an index, view, trigger or constraint still mentions the column, so the fix there is to drop the index or the view yourself first."
```

## Practice

```task
id: xd-list
title: "Everything that depends on one column"
goal: |
  Work in `/home/learner/lab/schema/deps/list`. The table `xd_t (id int PRIMARY KEY, email text)`
  holds a hundred rows and has nothing else on it.

  Give the email column three dependents of your own - a view called `xd_v` selecting `id` and
  `email`, an index called `xd_email`, and a check constraint called `xd_email_chk` that refuses
  the empty string. Read what the catalog recorded, try to drop the column, then drop it with
  CASCADE and show what went with it.

  Write four files:

  1. `deps.txt`: `deptype|description` for every dependency on the email column, using
     `pg_describe_object`, ordered by both fields.
  2. `err.txt`: three lines, everything the plain drop printed.
  3. `cascade.txt`: one line, what the drop with CASCADE printed.
  4. `objects.txt`: one line, how many relations named `xd_v` or `xd_email` are left.
folder: /home/learner/lab/schema/deps/list
setup: |
  mkdir -p /home/learner/lab/schema/deps/list
  rm -f /home/learner/lab/schema/deps/list/*.txt
  psql -q -c "DROP TABLE IF EXISTS xd_t CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xd_t (id int PRIMARY KEY, email text)" 2>/dev/null
  psql -q -c "INSERT INTO xd_t SELECT g, 'user' || g || '@example.com' FROM generate_series(1,100) g" 2>/dev/null
hints:
  - "The referenced column is refobjsubid in pg_depend, and attnum in pg_attribute is the number to match it against."
  - "pg_describe_object takes the three fields of the dependent side, classid, objid and objsubid, in that order."
  - "A failed statement prints to standard error, so the redirection has to catch both streams."
checks:
  - name: The catalog recorded four dependencies
    run: cd /home/learner/lab/schema/deps/list && test -s deps.txt && cat deps.txt
    expect: |
      a|constraint xd_email_chk on table xd_t
      a|index xd_email
      n|constraint xd_email_chk on table xd_t
      n|rule _RETURN on view xd_v
  - name: The plain drop was refused on the view's account
    run: cd /home/learner/lab/schema/deps/list && test -s err.txt && cat err.txt
    expect: |
      ERROR:  cannot drop column email of table xd_t because other objects depend on it
      DETAIL:  view xd_v depends on column email of table xd_t
      HINT:  Use DROP ... CASCADE to drop the dependent objects too.
  - name: CASCADE named the view and nothing else
    run: cd /home/learner/lab/schema/deps/list && test -s cascade.txt && cat cascade.txt
    expect: "NOTICE:  drop cascades to view xd_v"
  - name: The view and the index are both gone
    run: cd /home/learner/lab/schema/deps/list && test -s objects.txt && cat objects.txt
    expect: "0"
solution: |
  cd /home/learner/lab/schema/deps/list
  psql -q -c "CREATE VIEW xd_v AS SELECT id, email FROM xd_t"
  psql -q -c "CREATE INDEX xd_email ON xd_t (email)"
  psql -q -c "ALTER TABLE xd_t ADD CONSTRAINT xd_email_chk CHECK (email <> '')"
  psql -q -tA -F '|' -c "select d.deptype, pg_describe_object(d.classid, d.objid, d.objsubid) from pg_depend d where d.refclassid = 'pg_class'::regclass and d.refobjid = 'xd_t'::regclass and d.refobjsubid = (select attnum from pg_attribute where attrelid = 'xd_t'::regclass and attname = 'email') order by 1, 2" > deps.txt
  psql -c "ALTER TABLE xd_t DROP COLUMN email" > err.txt 2>&1
  psql -q -c "ALTER TABLE xd_t DROP COLUMN email CASCADE" > cascade.txt 2>&1
  psql -q -tAc "select count(*) from pg_class where relname in ('xd_v', 'xd_email')" > objects.txt
  cat deps.txt err.txt cascade.txt objects.txt
```
```task
id: xd-cascade
title: "What the cascade leaves behind"
goal: |
  Work in `/home/learner/lab/schema/deps/cascade`. The table `xd_c (id int PRIMARY KEY, email text)`
  has a view `xd_cv` reading it and a PL/pgSQL function `xd_count()` whose body counts rows where
  email is not null.

  Find out what dropping the email column with CASCADE would take, without taking it. Then take it,
  and find out what happened to the function.

  Write four files:

  1. `notice.txt`: one line, what the CASCADE printed while it was inside a transaction that was
     then rolled back.
  2. `rolled.txt`: one line, how many relations named `xd_cv` exist after the rollback.
  3. `after.txt`: one line, how many exist after the drop is done for real.
  4. `fnerr.txt`: two lines, how many functions named `xd_count` are left, then the first line of
     what calling it prints.
folder: /home/learner/lab/schema/deps/cascade
setup: |
  mkdir -p /home/learner/lab/schema/deps/cascade
  rm -f /home/learner/lab/schema/deps/cascade/*.txt
  psql -q -c "DROP TABLE IF EXISTS xd_c CASCADE" 2>/dev/null
  psql -q -c "DROP FUNCTION IF EXISTS xd_count()" 2>/dev/null
  psql -q -c "CREATE TABLE xd_c (id int PRIMARY KEY, email text)" 2>/dev/null
  psql -q -c "INSERT INTO xd_c SELECT g, 'user' || g || '@example.com' FROM generate_series(1,100) g" 2>/dev/null
  psql -q -c "CREATE VIEW xd_cv AS SELECT id, email FROM xd_c" 2>/dev/null
  printf 'CREATE FUNCTION xd_count() RETURNS bigint AS $fn$\nBEGIN\n  RETURN (SELECT count(*) FROM xd_c WHERE email IS NOT NULL);\nEND;\n$fn$ LANGUAGE plpgsql;\n' > /home/learner/lab/schema/deps/cascade/fn.sql
  psql -q -f /home/learner/lab/schema/deps/cascade/fn.sql 2>/dev/null
hints:
  - "DDL is transactional, so BEGIN, the CASCADE and ROLLBACK can all go in one psql invocation."
  - "With -q there is nothing on standard output, so a notice is the only thing the redirection catches."
  - "A function body is a string until it runs, so the catalog has nothing to say about it either way."
checks:
  - name: The cascade named the view
    run: cd /home/learner/lab/schema/deps/cascade && test -s notice.txt && cat notice.txt
    expect: "NOTICE:  drop cascades to view xd_cv"
  - name: The rollback put it back
    run: cd /home/learner/lab/schema/deps/cascade && test -s rolled.txt && cat rolled.txt
    expect: "1"
  - name: The real drop took it
    run: cd /home/learner/lab/schema/deps/cascade && test -s after.txt && cat after.txt
    expect: "0"
  - name: The function survived and is broken
    run: cd /home/learner/lab/schema/deps/cascade && test -s fnerr.txt && cat fnerr.txt
    expect: |
      1
      ERROR:  column "email" does not exist
solution: |
  cd /home/learner/lab/schema/deps/cascade
  psql -q -c "BEGIN; ALTER TABLE xd_c DROP COLUMN email CASCADE; ROLLBACK" > notice.txt 2>&1
  psql -q -tAc "select count(*) from pg_class where relname = 'xd_cv'" > rolled.txt
  psql -q -c "ALTER TABLE xd_c DROP COLUMN email CASCADE" > /dev/null 2>&1
  psql -q -tAc "select count(*) from pg_class where relname = 'xd_cv'" > after.txt
  psql -q -tAc "select count(*) from pg_proc where proname = 'xd_count'" > fnerr.txt
  psql -c "select xd_count()" 2>&1 | head -1 >> fnerr.txt
  cat notice.txt rolled.txt after.txt fnerr.txt
```
```task
id: xd-replay
title: "Change the column, put the views back"
goal: |
  Work in `/home/learner/lab/schema/deps/replay`. The table `xd_r (id int PRIMARY KEY, amount
  numeric(10,2))` holds a hundred rows, the view `xd_rv` reads both columns, and the view `xd_rv2`
  reads `xd_rv` and returns a count called `n` and a sum called `total`.

  The amount column has to become `numeric(12,4)`, and the views are in the way. Keep what the
  refusal said. Then build a script called `fix.sql` in the folder that drops the first view with
  CASCADE, changes the type, and recreates both views from the definitions the catalog has, and run
  it as a single transaction from inside the folder.

  Write four files:

  1. `err.txt`: two lines, what the plain type change printed.
  2. `notice.txt`: one line, what running the script printed.
  3. `type.txt`: one line, the type of the column afterwards from `format_type`.
  4. `answer.txt`: one line, `n|total` from the second view afterwards.
folder: /home/learner/lab/schema/deps/replay
setup: |
  mkdir -p /home/learner/lab/schema/deps/replay
  rm -f /home/learner/lab/schema/deps/replay/*.txt /home/learner/lab/schema/deps/replay/fix.sql
  psql -q -c "DROP TABLE IF EXISTS xd_r CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xd_r (id int PRIMARY KEY, amount numeric(10,2))" 2>/dev/null
  psql -q -c "INSERT INTO xd_r SELECT g, g * 1.5 FROM generate_series(1,100) g" 2>/dev/null
  psql -q -c "CREATE VIEW xd_rv AS SELECT id, amount FROM xd_r" 2>/dev/null
  psql -q -c "CREATE VIEW xd_rv2 AS SELECT count(*) AS n, sum(amount) AS total FROM xd_rv" 2>/dev/null
hints:
  - "pg_get_viewdef with the pretty flag gives the definition back, and a CREATE VIEW name AS in front of it makes a statement."
  - "Order the two definitions by name so the view that the other one reads is created first."
  - "psql -1 wraps the whole file in one transaction, and the notice it prints names the file and the line."
checks:
  - name: The type change was refused by the view
    run: cd /home/learner/lab/schema/deps/replay && test -s err.txt && cat err.txt
    expect: |
      ERROR:  cannot alter type of a column used by a view or rule
      DETAIL:  rule _RETURN on view xd_rv depends on column "amount"
  - name: The script dropped the second view on the way through
    run: cd /home/learner/lab/schema/deps/replay && test -s notice.txt && cat notice.txt
    expect: "psql:fix.sql:1: NOTICE:  drop cascades to view xd_rv2"
  - name: The column has its new type
    run: cd /home/learner/lab/schema/deps/replay && test -s type.txt && cat type.txt
    expect: "numeric(12,4)"
  - name: Both views are back and answering
    run: cd /home/learner/lab/schema/deps/replay && test -s answer.txt && cat answer.txt
    expect: "100|7575.0000"
solution: |
  cd /home/learner/lab/schema/deps/replay
  psql -c "ALTER TABLE xd_r ALTER COLUMN amount TYPE numeric(12,4)" > err.txt 2>&1
  printf 'DROP VIEW xd_rv CASCADE;\nALTER TABLE xd_r ALTER COLUMN amount TYPE numeric(12,4);\n' > fix.sql
  psql -q -tAc "select 'CREATE VIEW ' || c.relname || ' AS ' || pg_get_viewdef(c.oid, true) from pg_class c where c.relname in ('xd_rv', 'xd_rv2') order by c.relname" >> fix.sql
  psql -q -1 -f fix.sql > notice.txt 2>&1
  psql -q -tAc "select format_type(atttypid, atttypmod) from pg_attribute where attrelid = 'xd_r'::regclass and attname = 'amount'" > type.txt
  psql -q -tA -F '|' -c "select n, total from xd_rv2" > answer.txt
  cat err.txt notice.txt type.txt answer.txt
```
