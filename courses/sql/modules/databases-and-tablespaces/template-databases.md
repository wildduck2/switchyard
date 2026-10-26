---
id: template-databases
title: "Template databases"
summary: "Every database starts as a copy of another one, so whatever is in the parent at that moment is the new database's starting point. That makes template1 the place to put what every database should have, and template0 the place to go when you want none of it."
minutes: 40
objectives:
  - Separate what a cluster shares from what each database keeps to itself
  - Install an extension into template1 and find it in the next database created
  - Watch a table and a default privilege travel, and a per-database setting not travel
  - Prove the copy is a snapshot rather than a link
  - Hit the refusal that says the source database has a session in it
  - Read the encoding refusal that names template0 as the way out
  - Let a non-superuser copy a database, and see which copies it may make
  - Create a database with none of template1's additions
  - Take template1's template flag off and put it back, and know what the full repair is
  - Compare a mechanism MySQL does not have and SQLite does with cp
sources:
  - title: "PostgreSQL Template Databases"
    url: https://www.postgresql.org/docs/18/manage-ag-templatedbs.html
  - title: "PostgreSQL CREATE DATABASE"
    url: https://www.postgresql.org/docs/18/sql-createdatabase.html
resources:
  - title: "PostgreSQL CREATE EXTENSION"
    url: https://www.postgresql.org/docs/18/sql-createextension.html
    kind: reference
  - title: "PostgreSQL ALTER DEFAULT PRIVILEGES"
    url: https://www.postgresql.org/docs/18/sql-alterdefaultprivileges.html
    kind: reference
  - title: "PostgreSQL hstore"
    url: https://www.postgresql.org/docs/18/hstore.html
    kind: reference
---

The previous lesson established that `CREATE DATABASE` copies a database, and that without a
`TEMPLATE` clause the one it copies is `template1`. That single fact is the whole of this lesson,
followed to its conclusions: if every new database is a copy of `template1`, then anything you want
in every new database goes in `template1`, and anything in `template1` that you did not mean to put
there is now in every new database too.

Before touching it, be clear about what is even a candidate for copying. Some of what a session can
see belongs to the database it is connected to. Some of it belongs to the whole cluster and is the
same whichever database you are in. The catalog says which is which.

```console runnable
$ psql -tA -F '|' -c "select relname, relisshared from pg_class where relname in ('pg_database', 'pg_authid', 'pg_tablespace', 'pg_class', 'pg_extension', 'pg_shdescription') order by relname"
pg_authid|t
pg_class|f
pg_database|t
pg_extension|f
pg_shdescription|t
pg_tablespace|t
$ psql -d template1 -q -c "CREATE ROLE tp_shared"
$ psql -tA -F '|' -c "select rolname, rolcanlogin from pg_roles where rolname = 'tp_shared'"
tp_shared|f
```

`relisshared` is a column on `pg_class` describing the catalog tables themselves. `pg_database`,
`pg_authid` and `pg_tablespace` are shared: one copy for the cluster, visible identically from every
database, which is why `pg_database` can list databases you are not connected to. `pg_class` and
`pg_extension` are not shared: every database has its own, describing its own contents.
`pg_shdescription` is the shared one of the two comment tables, which is how a comment on a role or
a database survives being read from anywhere. The whole arrangement is laid out in
[[the-catalogs]].

That is why a role created while connected to `template1` is not a `template1` role. Roles live in a
shared catalog, so `tp_shared` exists for the cluster the moment it is created, and it would exist
even if `template1` were dropped. Roles, tablespaces and the list of databases are never copied by
`CREATE DATABASE`, because there is nothing to copy - there is only one of each.

What is left is everything inside the database: schemas, tables, views, functions, types,
extensions, default privileges, comments on all of those. That is what a template contributes. Look
at the two the server came with.

```console runnable
$ psql -tA -F '|' -c "select datname, datallowconn, datistemplate from pg_database order by datname"
learner|t|f
postgres|t|f
template0|f|t
template1|t|t
$ psql -tA -F '|' -c "select pg_database_size('template1') = pg_database_size('template0'), pg_size_pretty(pg_database_size('template0'))"
f|7678 kB
$ psql -c "DROP DATABASE template1" 2>&1 | head -2
ERROR:  cannot drop a template database
$ psql -c "DROP DATABASE template0" 2>&1 | head -2
ERROR:  cannot drop a template database
```

`template1` and `template0` have `datistemplate` set, which is what makes them copyable by a role
that does not own them and what makes `DROP DATABASE` refuse. Both refusals are the same message;
the protection is not special-cased for the two of them, it is the flag the previous lesson set on an
ordinary database by hand.

The two differ in exactly one column, `datallowconn`, and in one measurement: the sizes are not
equal. `template0` is a little over seven and a half megabytes - the exact figure drifts by a page or
two as autovacuum works through its catalogs, which it does even though nothing may connect - and
`template1` is already bigger, because `initdb` builds `template1` first, uses it to build
`template0` and `postgres`, and a few catalog rows have been touched since. The comparison is the
part to rely on; the gap will grow a lot in a moment.

Now put something in `template1`. An extension is the most common thing people want everywhere.

```console runnable
$ psql -tA -F '|' -c "select name, default_version, comment from pg_available_extensions where name in ('hstore', 'pg_trgm') order by 1"
hstore|1.8|data type for storing sets of (key, value) pairs
pg_trgm|1.6|text similarity measurement and index searching based on trigrams
$ psql -d template1 -c "CREATE EXTENSION hstore"
CREATE EXTENSION
$ psql -d template1 -c "CREATE EXTENSION pg_trgm"
CREATE EXTENSION
$ psql -d template1 -tA -F '|' -c "select extname, extversion, (select nspname from pg_namespace where oid = extnamespace) from pg_extension order by 1"
hstore|1.8|public
pg_trgm|1.6|public
plpgsql|1.0|pg_catalog
$ psql -d template1 -tAc "select count(*) from pg_proc p join pg_depend d on d.objid = p.oid join pg_extension e on e.oid = d.refobjid where e.extname = 'hstore'"
60
$ psql -tA -F '|' -c "select pg_database_size('template1') > pg_database_size('template0')"
t
```

`pg_available_extensions` is the list of extensions whose control files are installed on the server,
with the version that would be installed and the one-line description from that file. Available is
not installed: `CREATE EXTENSION` is what runs the extension's SQL script in the current database,
and it has to be run once per database that wants it.

Two of them in `template1`, and the catalog in `template1` now lists three extensions. `plpgsql` was
already there - `initdb` installs it - and it lives in `pg_catalog`, while the two new ones put their
objects in `public`, because that is where `CREATE EXTENSION` puts things when you do not say
otherwise. `hstore` alone brought sixty functions, which the join through `pg_depend` counts: an
extension is a bundle of ordinary objects plus a row in `pg_extension` recording that they belong
together, which is the shape every extension has - see [[extensions]] for the rest of the machinery.
Those sixty functions are what makes `template1` bigger than `template0` now.

Add two more things, of two different kinds, to see what travels.

```console runnable
$ psql -d template1 -q -c "CREATE TABLE app_audit (id serial PRIMARY KEY, who text, at timestamptz DEFAULT now())"
$ psql -d template1 -c "ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT SELECT ON TABLES TO tp_shared"
ALTER DEFAULT PRIVILEGES
$ psql -d template1 -tA -F '|' -c "select (select nspname from pg_namespace where oid = defaclnamespace), defaclobjtype, defaclacl from pg_default_acl"
public|r|{tp_shared=r/learner}
```

A table, and a default privilege. `ALTER DEFAULT PRIVILEGES` does not grant anything now - it records
that future tables created in `public` should be readable by `tp_shared`, and that record is a row in
`pg_default_acl`, which is a per-database catalog like any other. The `defaclobjtype` of `r` means
relations, and the ACL entry reads as "tp_shared has r, granted by learner".

So `template1` now holds two extensions, a table and a default privilege. Create a database.

```console runnable
$ psql -c "CREATE DATABASE app1"
CREATE DATABASE
$ psql -d app1 -tA -F '|' -c "select extname, extversion from pg_extension order by 1"
hstore|1.8
pg_trgm|1.6
plpgsql|1.0
$ psql -d app1 -tA -F '|' -c "select 'a=>1, b=>2'::hstore -> 'b', similarity('postgres', 'postgre'), (select count(*) from app_audit)"
2|0.7|0
$ psql -d app1 -tA -F '|' -c "select count(*) from pg_default_acl"
1
```

Everything came across. The extensions are listed in the new database's own `pg_extension`, which
means the sixty functions, the `hstore` type and its operators are all really there -
`'a=>1, b=>2'::hstore -> 'b'` returns `2` and `similarity` returns `0.7` because `pg_trgm`'s
functions exist in `app1` and not merely in some shared place. `app_audit` is there with zero rows.
The default privilege is there as a row in `app1`'s own `pg_default_acl`.

And none of it is in the database this session has been connected to all along.

```console runnable
$ psql -tAc "select 'a=>1'::hstore" 2>&1 | head -2
ERROR:  type "hstore" does not exist
LINE 1: select 'a=>1'::hstore
$ psql -tA -F '|' -c "select count(*) from pg_extension where extname = 'hstore'"
0
```

`learner` was created before any of this, and nothing has been installed into it, so `hstore` is not
a type there and its `pg_extension` has no such row. Two databases in one cluster, one with an
extension and one without, both perfectly normal. An extension is per-database, which is the single
most common surprise in this area: installing `pg_trgm` once does not install it for the server.

The copy is also a snapshot and not a link, which is easy to say and worth proving.

```console runnable
$ psql -d template1 -q -c "INSERT INTO app_audit (who) VALUES ('after the copy')"
$ psql -tA -F '|' -c "select (select count(*) from app_audit)" -d template1
1
$ psql -d app1 -tAc "select count(*) from app_audit"
0
```

A row inserted into `template1`'s `app_audit` after `app1` was created leaves `app1` at zero. They
are two tables with two files on disk that happened to start out identical. Nothing propagates in
either direction, ever.

Now the exception that catches people. Everything *in* the database travels. Nothing *about* the
database does.

```console runnable
$ psql -c "ALTER DATABASE template1 SET search_path = 'app, public'"
ALTER DATABASE
$ psql -tA -F '|' -c "select d.datname, s.setconfig from pg_db_role_setting s join pg_database d on d.oid = s.setdatabase"
template1|{"search_path=\"app, public\""}
$ psql -c "CREATE DATABASE app2"
CREATE DATABASE
$ psql -d app2 -tAc "show search_path"
"$user", public
$ psql -d app2 -tAc "select count(*) from pg_db_role_setting"
1
$ psql -c "ALTER DATABASE template1 RESET search_path"
ALTER DATABASE
$ psql -tAc "select count(*) from pg_db_role_setting"
0
```

`ALTER DATABASE template1 SET search_path` attaches a parameter to the database, and the row lands in
`pg_db_role_setting` keyed by `template1`'s oid - the one catalog in this lesson that is shared, not
copied, and that records the setting *for* a database rather than *inside* it. Create `app2` after
setting it and `app2`'s `search_path` is the server default, `"$user", public`. The count of one in
`app2` is the same single row, seen through `app2`'s session, still pointing at `template1`.

So per-database settings are not inherited, and neither is the owner, the ACL, the connection limit,
the `datallowconn` flag, the `datistemplate` flag or a comment on the database. A copy gets the
contents and none of the properties. This is why "make template1 do it" works for extensions and
schemas and does nothing at all for `search_path` - for that you need the setting on each database,
or on the role, which the last lesson in this module is about.

The `RESET` takes the row out again, and `pg_db_role_setting` is empty.

Copying has two conditions. The first is that nobody is in the source database.

```console runnable
$ (psql -d template1 -c "select pg_sleep(30)" > /dev/null 2>&1 &) ; sleep 1
$ psql -c "CREATE DATABASE app3" 2>&1 | head -3
ERROR:  source database "template1" is being accessed by other users
DETAIL:  There is 1 other session using the database.
$ psql -tAc "select pg_terminate_backend(pid) from pg_stat_activity where datname = 'template1'"
t
$ psql -c "CREATE DATABASE app3"
CREATE DATABASE
```

`ERROR: source database "template1" is being accessed by other users`, with the same `DETAIL` that
a refused `DROP DATABASE` gives, and for the same reason: the copy reads the source's files directly
and cannot do that safely while a session might be writing to them. The wait before it gives up is
the same five seconds as a drop.

This is the failure mode behind "`CREATE DATABASE` randomly fails in CI". Something in the pipeline
connects to `template1` - a health check, a migration tool asking for the server version, a monitoring
agent - and whichever job runs `CREATE DATABASE` at that moment loses. `pg_stat_activity` filtered to
the source database names the sessions, `pg_terminate_backend` ends them, and then the copy works
first time.

The second condition is about encodings, and the hint names the way out.

```console runnable
$ psql -c "CREATE DATABASE app4 TEMPLATE app1 ENCODING 'LATIN1' LC_COLLATE 'C' LC_CTYPE 'C'" 2>&1 | head -3
ERROR:  new encoding (LATIN1) is incompatible with the encoding of the template database (UTF8)
HINT:  Use the same encoding as in the template database, or use template0 as template.
```

`new encoding (LATIN1) is incompatible with the encoding of the template database (UTF8)`, and the
`HINT` says it plainly: use the template's encoding, or use `template0`. The previous lesson met the
other half of this pair - the error about the *locale* not matching the encoding - and this is the
one about the *template*. A copy of a UTF8 database cannot be reinterpreted as LATIN1 because its
bytes are already UTF8. `template0` is exempt because it is known to contain nothing but ASCII.
What the encoding and the collation then do to your data is [[localization]].

The template flag also decides who may copy what.

```console runnable
$ psql -q -c "CREATE ROLE tp_clerk LOGIN PASSWORD 'labpass' CREATEDB"
$ PGPASSWORD=labpass psql -h 127.0.0.1 -U tp_clerk -d postgres -c "CREATE DATABASE clerk_t1 TEMPLATE template1"
CREATE DATABASE
$ PGPASSWORD=labpass psql -h 127.0.0.1 -U tp_clerk -d postgres -c "CREATE DATABASE clerk_app1 TEMPLATE app1" 2>&1 | head -3
ERROR:  permission denied to copy database "app1"
$ psql -c "ALTER DATABASE app1 WITH IS_TEMPLATE true"
ALTER DATABASE
$ PGPASSWORD=labpass psql -h 127.0.0.1 -U tp_clerk -d postgres -c "CREATE DATABASE clerk_app1 TEMPLATE app1"
CREATE DATABASE
$ psql -tA -F '|' -c "select datname, (select rolname from pg_roles where oid = datdba) from pg_database where datname like 'clerk_%' order by 1"
clerk_app1|tp_clerk
clerk_t1|tp_clerk
```

`tp_clerk` is an ordinary login role with `CREATEDB` and nothing else. It may copy `template1`,
because `datistemplate` is true there, and it is refused `app1` with
`permission denied to copy database "app1"` - the rule is that a non-superuser may copy a database
only if it is marked as a template or if they own it. Setting `IS_TEMPLATE` on `app1` makes the
second copy work. Both new databases are owned by `tp_clerk`, because the role that runs the
statement owns the result, whoever owned the parent.

That is the mechanism behind a shared test template: build the database once, mark it a template, and
let every developer and every CI job make their own copy of it without any of them needing a dump,
a restore or a superuser. See [[testing-and-ci]].

Now the other direction. Everything above argues for putting things in `template1`. Sometimes you
want a database with none of it.

```console runnable
$ psql -c "CREATE DATABASE app_bare TEMPLATE template0"
CREATE DATABASE
$ psql -d app_bare -tA -F '|' -c "select count(*) from pg_extension"
1
$ psql -d app_bare -tAc "select 'a=>1'::hstore" 2>&1 | head -2
ERROR:  type "hstore" does not exist
LINE 1: select 'a=>1'::hstore
$ psql -d app_bare -tAc "select count(*) from app_audit" 2>&1 | head -2
ERROR:  relation "app_audit" does not exist
LINE 1: select count(*) from app_audit
$ psql -d app_bare -tA -F '|' -c "select count(*) from pg_default_acl"
0
```

`TEMPLATE template0` gives a database with one extension - `plpgsql`, which `initdb` put in
`template1` before `template0` was cut from it - no `hstore`, no `app_audit`, and an empty
`pg_default_acl`. That is the right parent in four cases: when you are choosing an encoding or a
locale, as the previous lesson showed; when you are about to restore a dump that creates everything
itself and would collide with whatever is in `template1`; when you want to know exactly what is in a
database because you are about to compare it to something; and when `template1` has been customised
by somebody else and you do not want to inherit their decisions. `pg_dump` output, incidentally,
assumes nothing: `pg_restore` into a `template0`-based database is the documented pairing, and
restoring into a customised `template1` copy is how you get duplicate-object errors. See
[[backup-and-restore]].

Which leaves the question of what to do when `template1` is wrong - somebody installed something
nobody wants, or a table got left in it, and every database created since has it. The first step of
the repair is a flag.

```console runnable
$ psql -c "ALTER DATABASE template1 WITH IS_TEMPLATE false"
ALTER DATABASE
$ psql -tA -F '|' -c "select datname, datistemplate, datallowconn from pg_database where datname = 'template1'"
template1|f|t
$ psql -c "ALTER DATABASE template1 WITH IS_TEMPLATE true"
ALTER DATABASE
```

`IS_TEMPLATE false` makes `template1` droppable, and the full documented repair is four statements:
take the flag off, `DROP DATABASE template1`, `CREATE DATABASE template1 TEMPLATE template0`, and
put the flag back on. It is safe in the sense that `template0` is guaranteed to be pristine, and it
has two catches worth knowing before you run it. The new `template1` is owned by whoever ran the
statement, not by the bootstrap superuser, and its access privileges are the defaults rather than
the explicit grants `initdb` wrote - so `psql -c "\l"` afterwards shows a different owner and a blank
privileges column, and anything that relied on those has to be put back by hand. The flag goes back
on at the end, because without it a non-superuser can no longer create a database at all.

This lesson does not run those middle two statements, for exactly that reason. Undoing what it did
to `template1` is a matter of dropping what it added.

```console runnable
$ psql -d template1 -c "ALTER DEFAULT PRIVILEGES IN SCHEMA public REVOKE SELECT ON TABLES FROM tp_shared"
ALTER DEFAULT PRIVILEGES
$ psql -d template1 -q -c "DROP EXTENSION hstore" -c "DROP EXTENSION pg_trgm" -c "DROP TABLE app_audit"
$ psql -d template1 -tA -F '|' -c "select (select string_agg(extname, ',' order by extname) from pg_extension), (select count(*) from pg_default_acl), (select count(*) from information_schema.tables where table_schema = 'public')"
plpgsql|0|0
```

The default privilege revoked, the two extensions dropped, the table dropped, and `template1` is back
to one extension, no default ACLs and no tables in `public`. Dropping an extension drops the sixty
functions with it, because the `pg_depend` rows that made them a bundle also make them dependents.

Clear out the databases this lesson made, drop the roles, and look at `template1` one more time.

```console runnable
$ psql -q -c "ALTER DATABASE app1 WITH IS_TEMPLATE false" -c "DROP DATABASE app1" -c "DROP DATABASE app2" -c "DROP DATABASE app3" -c "DROP DATABASE app_bare" -c "DROP DATABASE clerk_t1" -c "DROP DATABASE clerk_app1"
$ psql -q -c "DROP ROLE tp_clerk" -c "DROP ROLE tp_shared"
$ psql -c "\l template1"
                                                 List of databases
   Name    |  Owner   | Encoding | Locale Provider | Collate |  Ctype  | Locale | ICU Rules |   Access privileges
-----------+----------+----------+-----------------+---------+---------+--------+-----------+-----------------------
 template1 | postgres | UTF8     | libc            | C.UTF-8 | C.UTF-8 |        |           | =c/postgres          +
           |          |          |                 |         |         |        |           | postgres=CTc/postgres
(1 row)
```

Owner `postgres`, the two explicit grants `initdb` wrote, nothing of ours left. Note the order of the
cleanup: `app1` had to have its template flag taken off before it could be dropped, and `tp_shared`
could not be dropped until the default privilege that mentioned it was revoked - a default ACL is a
dependency on the role like any other grant, which [[roles-and-security]] goes into.

The other engines have nothing quite like this.

```console runnable
$ mysql -e "drop database if exists m1; create database m1; select count(*) from information_schema.tables where table_schema = 'm1';" -B -N
0
$ mysql -e "drop database m1;"
```

MySQL's `CREATE DATABASE` makes an empty namespace. There is no template, nothing to inherit, and
nothing that could be installed once for everything that follows - a new database in MySQL has zero
tables and the server's default character set, and anything else you want in it you put there
yourself or copy in with a dump. Functions and stored procedures are per-database, so the MySQL
equivalent of this lesson is a script you run after every `CREATE DATABASE`, which is exactly what
`template1` saves you. The same script, versioned and ordered, is what [[migrations]] is about, and
the comparison across all three engines is collected in [[other-engines]].

SQLite's answer is the one PostgreSQL is actually doing underneath.

```console runnable
$ rm -f /home/learner/lab/seed.db /home/learner/lab/copy.db
$ sqlite3 /home/learner/lab/seed.db "create table t (id int); insert into t values (1), (2), (3); select count(*) from t;"
3
$ cp /home/learner/lab/seed.db /home/learner/lab/copy.db
$ sqlite3 /home/learner/lab/copy.db "insert into t values (4); select count(*) from t;"
4
$ sqlite3 /home/learner/lab/seed.db "select count(*) from t;"
3
$ rm -f /home/learner/lab/seed.db /home/learner/lab/copy.db
```

A database is a file, so a template is a file you copy. `cp seed.db copy.db` and the copy has the
table and the three rows; insert into the copy and it has four while the original still has three.
That is `CREATE DATABASE ... TEMPLATE` with the server taken out of it - the same snapshot semantics,
the same independence afterwards, and the same requirement that nobody is writing to the source
while you copy.

So the rule, in one line each way. Whatever is inside `template1` is inside every database created
afterwards, which makes it the right place for an extension every application needs and the wrong
place for anything experimental. Whatever is *about* a database - its settings, its owner, its
privileges, its flags - is not copied at all. And `template0` is the escape hatch: untouched by
construction, which is what lets it answer both "I want a different encoding" and "I want none of
your additions".

```quiz
id: tp-default
question: "CREATE DATABASE is run with no TEMPLATE clause. Which database is copied, and what does that mean for a table somebody left in it?"
options:
  - text: template1, and the table is in the new database too
    correct: true
  - text: template0, and the table is not in the new database
    correct: false
  - text: template1, but only its catalog is copied, so user tables are left behind
    correct: false
  - text: The database the session is connected to
    correct: false
explain: "template1 is the default parent and the copy includes everything in it - schemas, tables, functions, extensions, default privileges. A stray table in template1 is a stray table in every database created from then on."
```
```quiz
id: tp-shared
question: "A role is created while the session is connected to template1. Where does that role exist?"
options:
  - text: In the whole cluster, because pg_authid is a shared catalog
    correct: true
  - text: In template1, and in every database copied from it afterwards
    correct: false
  - text: In template1 only, until it is granted on another database
    correct: false
  - text: In the session only, until the transaction commits
    correct: false
explain: "Roles, tablespaces and the list of databases live in shared catalogs - one copy for the cluster, identical from every database. There is nothing for CREATE DATABASE to copy, which is why which database you happened to be connected to makes no difference."
```
```quiz
id: tp-ext-scope
question: "pg_trgm is installed with CREATE EXTENSION in one database. Which databases can use its functions?"
options:
  - text: That one, and any database later copied from it
    correct: true
  - text: Every database in the cluster, since the extension files are installed on the server
    correct: false
  - text: Every database the installing role can connect to
    correct: false
  - text: That one only, since a copy does not include extensions
    correct: false
explain: "pg_extension is a per-database catalog and CREATE EXTENSION runs the extension's script in the current database. Being available on the server is not being installed, and a copy of a database with an extension in it has the extension."
```
```quiz
id: tp-settings
question: "ALTER DATABASE template1 SET search_path is run, then a new database is created. What is that database's search_path?"
options:
  - text: The server default, because a per-database setting is about the database and not inside it
    correct: true
  - text: The one set on template1, since everything in template1 is inherited
    correct: false
  - text: Empty, because the setting is copied but with no value
    correct: false
  - text: The one set on template1, but only for the role that created the database
    correct: false
explain: "The setting is a row in pg_db_role_setting keyed by the database's oid. Contents are copied; properties are not - and that is also true of the owner, the ACL, the connection limit, both flags and a comment on the database."
```
```quiz
id: tp-snapshot
question: "A database is created from template1, and then a row is inserted into a table in template1. What does the new database see?"
options:
  - text: Nothing - it has its own copy of that table, with the rows that existed when it was created
    correct: true
  - text: The new row, because the table is shared until one of them writes to it
    correct: false
  - text: The new row only after the next checkpoint
    correct: false
  - text: An error, because the two copies have diverged
    correct: false
explain: "The copy is a file copy made once. The two tables have two sets of files from the moment the statement finishes, and nothing propagates in either direction afterwards."
```
```quiz
id: tp-busy
question: "CREATE DATABASE fails with source database template1 is being accessed by other users. What is going on and what fixes it?"
options:
  - text: Some session is connected to template1; end it, or wait, and run the statement again
    correct: true
  - text: Another CREATE DATABASE is running; the statements have to be serialised by hand
    correct: false
  - text: The template flag is missing on template1 and has to be set
    correct: false
  - text: The role lacks CREATEDB and the message is misleading
    correct: false
explain: "The copy reads the source's files directly, so it refuses while any session might be writing to them - after waiting about five seconds for them to go away. Health checks and monitoring agents connecting to template1 are the usual cause in CI, and pg_stat_activity names them."
```
```quiz
id: tp-encoding
question: "CREATE DATABASE with ENCODING 'LATIN1' against a UTF8 template is refused, and the hint names two ways forward. What are they?"
options:
  - text: Use the template's own encoding, or use template0 as the template
    correct: true
  - text: Set client_encoding to LATIN1, or convert the template first
    correct: false
  - text: Use template0, or run the statement as a superuser
    correct: false
  - text: Use CREATE DATABASE without an encoding, then ALTER it
    correct: false
explain: "The bytes in a UTF8 database are already UTF8 and cannot be reinterpreted. template0 is exempt because its contents are known to be ASCII, which is the same reason it is the only acceptable parent when you choose a locale."
```
```quiz
id: tp-who
question: "A role with CREATEDB and no other privileges tries to copy a database it does not own. When does that work?"
options:
  - text: When the source database has datistemplate set
    correct: true
  - text: Never - copying another role's database needs superuser
    correct: false
  - text: When the role has CONNECT on the source database
    correct: false
  - text: When the role has SELECT on everything in the source database
    correct: false
explain: "A non-superuser may copy a database it owns, or any database marked as a template. That is the mechanism behind a shared test template - build it once, mark it, and let every job copy it with no dump, no restore and no superuser."
```
```quiz
id: tp-repair
question: "template1 has junk in it and has to be reset. What does the documented repair cost you?"
options:
  - text: The new template1 is owned by whoever ran the statements and has default privileges rather than the explicit grants initdb wrote
    correct: true
  - text: Nothing - the copy from template0 is identical in every respect
    correct: false
  - text: Every database created from the old template1 has to be recreated as well
    correct: false
  - text: The cluster has to be restarted before the new template1 can be copied
    correct: false
explain: "Take the template flag off, drop template1, create it again from template0, put the flag back. The contents are pristine, because template0 cannot be modified, but the database's own properties are not copied - so the owner and the ACL are new and have to be put back by hand if anything relied on them."
```

```mistakes
- mistake: "Installing an extension into template1 and expecting the existing databases to have it"
  fix: "A template only affects databases created after the change. The ones that already exist need CREATE EXTENSION run in each of them, which is a loop over the output of a query against pg_database."
- mistake: "Putting a per-database setting on template1"
  fix: "Settings live in pg_db_role_setting keyed by the database oid and are not copied. Set the parameter on each database that needs it, or on the role, or in postgresql.conf - the last lesson of this module is the whole of that picture."
- mistake: "Trying an extension out in template1"
  fix: "Every database created while it is in there has it, including the ones created by somebody else's test run. Try it in a scratch database, and only install into template1 what you have decided everything should have."
- mistake: "Restoring a dump into a copy of a customised template1"
  fix: "The dump creates its own schemas, extensions and tables and collides with whatever template1 contributed. createdb -T template0 is the pairing the documentation assumes, and it is what a restore script should do."
- mistake: "Not expecting CREATE DATABASE to fail because the source is in use"
  fix: "A monitoring agent or a health check connected to template1 is enough. Build the retry into the script, or terminate the sessions on the source first with pg_terminate_backend after reading pg_stat_activity."
- mistake: "Treating a template copy as something that stays in sync"
  fix: "It is a file copy made once and the two databases are independent afterwards. If a change has to reach the copies, it is a migration, not a template."
- mistake: "Marking a production database as a template and forgetting"
  fix: "It cannot be dropped while the flag is on, and anybody with CREATEDB can now copy the whole thing including its data. Set the flag when you are making a template, and take it off when the database is not one."
- mistake: "Creating a role while connected to a database and thinking it is scoped to it"
  fix: "Roles are cluster-wide. The connected database decides nothing about them, and a role you forgot about can authenticate against every database in the cluster that has not revoked CONNECT."
- mistake: "Dropping template1 without putting its flag and privileges back"
  fix: "The drop needs IS_TEMPLATE false first, and the replacement comes out owned by you with default privileges. Put the flag back or non-superusers can no longer create databases, and check the owner and the ACL against another cluster if anything grants on template1."
- mistake: "Using a template copy as a backup"
  fix: "The copy sits in the same data directory on the same disk, and it needs the source idle to be taken. It is a fast clone for testing, not a backup - a backup leaves the machine."
```

## Practice

```task
id: xt-template1
title: "An extension every database gets"
goal: |
  Work in `/home/learner/lab/databases/templates`. Nothing has been changed in `template1`.

  Install the `citext` extension into `template1`, then create a database called `xt_app` and show
  that it arrived with it - list the extensions there, and prove the type works by comparing two
  strings that differ only in case.

  Then show the other side of the same fact - that the database you are connected to, `learner`, was
  created before any of this and does not have it. Finally put `template1` back the way you found it
  and list its extensions again.

  Write four files:

  1. `ext.txt`: one line, the extension names in `xt_app`, comma separated and alphabetical.
  2. `ci.txt`: one line, the result of comparing two strings that differ only in case, as citext.
  3. `absent.txt`: one line, the error `learner` gives for the same comparison, with the ERROR prefix
     taken off and the double quotes around the type name removed.
  4. `after.txt`: one line, the extension names left in `template1` once you have cleaned up.
folder: /home/learner/lab/databases/templates
setup: |
  mkdir -p /home/learner/lab/databases/templates
  rm -f /home/learner/lab/databases/templates/*.txt
  psql -q -c "DROP DATABASE IF EXISTS xt_app" 2>/dev/null
  psql -q -d template1 -c "DROP EXTENSION IF EXISTS citext" 2>/dev/null
hints:
  - "CREATE EXTENSION runs in the database you are connected to, so psql -d template1 is the whole trick."
  - "string_agg over pg_extension, ordered by extname, puts the list on one line."
  - "head -1 keeps the first line of an error, sed takes a prefix off and tr -d removes a character."
checks:
  - name: The new database arrived with the extension
    run: cd /home/learner/lab/databases/templates && test -s ext.txt && cat ext.txt
    expect: "citext,plpgsql"
  - name: And its type really works there
    run: cd /home/learner/lab/databases/templates && test -s ci.txt && cat ci.txt
    expect: "t"
  - name: The database created earlier has no such type
    run: cd /home/learner/lab/databases/templates && test -s absent.txt && cat absent.txt
    expect: "type citext does not exist"
  - name: And template1 is back as it was
    run: cd /home/learner/lab/databases/templates && test -s after.txt && cat after.txt
    expect: "plpgsql"
solution: |
  cd /home/learner/lab/databases/templates
  psql -q -d template1 -c "CREATE EXTENSION citext"
  psql -q -c "CREATE DATABASE xt_app"
  psql -q -d xt_app -tAc "select string_agg(extname, ',' order by extname) from pg_extension" > ext.txt
  psql -q -d xt_app -tAc "select 'ABC'::citext = 'abc'" > ci.txt
  psql -tAc "select 'ABC'::citext = 'abc'" 2>&1 | head -1 | sed -e 's/^ERROR:  //' | tr -d '"' > absent.txt
  psql -q -d template1 -c "DROP EXTENSION citext"
  psql -q -d template1 -tAc "select string_agg(extname, ',' order by extname) from pg_extension" > after.txt
  psql -q -c "DROP DATABASE xt_app"
  cat ext.txt ci.txt absent.txt after.txt
```

```task
id: xt-travel
title: "What travels and what does not"
goal: |
  Work in `/home/learner/lab/databases/travel`. Nothing has been changed in `template1`.

  Put two different kinds of thing on `template1`. A table called `xt_seed (id int)` with two rows in
  it, which is content. And `statement_timeout` set to `7s` with `ALTER DATABASE`, which is a
  property of the database rather than something in it.

  Create a database called `xt_kid` and find out which of the two came along. Then insert a third row
  into `template1`'s table and count both sides, to show what kind of copy you got. Clean `template1`
  up afterwards and prove it is clean.

  Write four files:

  1. `rows.txt`: one line, the number of rows `xt_kid` inherited.
  2. `timeout.txt`: one line, `xt_kid`'s statement_timeout.
  3. `snapshot.txt`: one line, the row count in `xt_kid` and then in `template1` after the third
     insert, pipe separated.
  4. `clean.txt`: one line, the number of tables left in `template1`'s public schema and the number of
     rows left in pg_db_role_setting, pipe separated.
folder: /home/learner/lab/databases/travel
setup: |
  mkdir -p /home/learner/lab/databases/travel
  rm -f /home/learner/lab/databases/travel/*.txt
  psql -q -c "DROP DATABASE IF EXISTS xt_kid" 2>/dev/null
  psql -q -c "ALTER DATABASE template1 RESET statement_timeout" 2>/dev/null
  psql -q -d template1 -c "DROP TABLE IF EXISTS xt_seed" 2>/dev/null
hints:
  - "SHOW statement_timeout answers for the session you are in, so run it in the new database."
  - "A parameter attached to a database lands in pg_db_role_setting, and ALTER DATABASE ... RESET takes it out."
  - "Two psql calls in one echo, with a pipe between them, write one line with both counts."
checks:
  - name: The table came along
    run: cd /home/learner/lab/databases/travel && test -s rows.txt && cat rows.txt
    expect: "2"
  - name: The setting did not
    run: cd /home/learner/lab/databases/travel && test -s timeout.txt && cat timeout.txt
    expect: "0"
  - name: The copy is a snapshot, not a link
    run: cd /home/learner/lab/databases/travel && test -s snapshot.txt && cat snapshot.txt
    expect: "2|3"
  - name: And template1 is clean again
    run: cd /home/learner/lab/databases/travel && test -s clean.txt && cat clean.txt
    expect: "0|0"
solution: |
  cd /home/learner/lab/databases/travel
  psql -q -d template1 -c "CREATE TABLE xt_seed (id int)"
  psql -q -d template1 -c "INSERT INTO xt_seed VALUES (1), (2)"
  psql -q -c "ALTER DATABASE template1 SET statement_timeout = '7s'"
  psql -q -c "CREATE DATABASE xt_kid"
  psql -q -d xt_kid -tAc "select count(*) from xt_seed" > rows.txt
  psql -q -d xt_kid -tAc "show statement_timeout" > timeout.txt
  psql -q -d template1 -c "INSERT INTO xt_seed VALUES (3)"
  echo "$(psql -q -d xt_kid -tAc 'select count(*) from xt_seed')|$(psql -q -d template1 -tAc 'select count(*) from xt_seed')" > snapshot.txt
  psql -q -c "ALTER DATABASE template1 RESET statement_timeout"
  psql -q -d template1 -c "DROP TABLE xt_seed"
  echo "$(psql -q -d template1 -tAc "select count(*) from information_schema.tables where table_schema = 'public'")|$(psql -q -tAc 'select count(*) from pg_db_role_setting')" > clean.txt
  psql -q -c "DROP DATABASE xt_kid"
  cat rows.txt timeout.txt snapshot.txt clean.txt
```

```task
id: xt-copy
title: "The two conditions for copying a database"
goal: |
  Work in `/home/learner/lab/databases/copy`. Nothing exists yet.

  Build a source database `xt_src` with a table `t` holding five rows. Then meet both conditions
  `CREATE DATABASE ... TEMPLATE` imposes.

  First, open a background session in `xt_src`, wait until it appears in `pg_stat_activity`, and try
  to copy the database. Keep the refusal, end the session, and make the copy properly.

  Second, create a login role `xt_user` with the password `labpass` and `CREATEDB`, and have it try to
  copy `xt_src` over TCP. Keep that refusal too, then mark `xt_src` as a template and let the role
  copy it, and read back who owns the result.

  Write four files:

  1. `busy.txt`: one line, the part of the first refusal that says what is wrong with the source.
  2. `copied.txt`: one line, the number of rows in your copy.
  3. `denied.txt`: one line, the part of the role's refusal that names what it may not do.
  4. `owner.txt`: one line, the name of the database the role created and its owner, pipe separated.
folder: /home/learner/lab/databases/copy
setup: |
  mkdir -p /home/learner/lab/databases/copy
  rm -f /home/learner/lab/databases/copy/*.txt
  psql -q -c "DROP DATABASE IF EXISTS xt_dst WITH (FORCE)" 2>/dev/null
  psql -q -c "DROP DATABASE IF EXISTS xt_user_copy WITH (FORCE)" 2>/dev/null
  psql -q -c "ALTER DATABASE xt_src WITH IS_TEMPLATE false" 2>/dev/null
  psql -q -c "DROP DATABASE IF EXISTS xt_src WITH (FORCE)" 2>/dev/null
  psql -q -c "DROP ROLE IF EXISTS xt_user" 2>/dev/null
hints:
  - "Put a psql running pg_sleep in the background with a subshell, then poll pg_stat_activity in a bounded loop until the count is one."
  - "A role needs CREATEDB to create any database at all, and the source needs IS_TEMPLATE for a role that does not own it."
  - "PGPASSWORD in front of psql, with -h 127.0.0.1 and -U, connects as the other role; give it -d postgres to connect somewhere neutral."
checks:
  - name: A busy source refuses to be copied
    run: cd /home/learner/lab/databases/copy && test -s busy.txt && cat busy.txt
    expect: "is being accessed by other users"
  - name: And copies once it is quiet
    run: cd /home/learner/lab/databases/copy && test -s copied.txt && cat copied.txt
    expect: "5"
  - name: A role may not copy a database it does not own
    run: cd /home/learner/lab/databases/copy && test -s denied.txt && cat denied.txt
    expect: "permission denied to copy database"
  - name: Unless it is a template, and then the copy is the role's own
    run: cd /home/learner/lab/databases/copy && test -s owner.txt && cat owner.txt
    expect: "xt_user_copy|xt_user"
solution: |
  cd /home/learner/lab/databases/copy
  psql -q -c "CREATE DATABASE xt_src"
  psql -q -d xt_src -c "CREATE TABLE t (id int)"
  psql -q -d xt_src -c "INSERT INTO t SELECT g FROM generate_series(1,5) g"
  (psql -q -d xt_src -c "select pg_sleep(30)" > /dev/null 2>&1 &)
  for i in 1 2 3 4 5 6 7 8 9 10; do N=$(psql -q -tAc "select count(*) from pg_stat_activity where datname = 'xt_src'"); [ "$N" = 1 ] && break; sleep 1; done
  psql -c "CREATE DATABASE xt_dst TEMPLATE xt_src" 2>&1 | grep -o "is being accessed by other users" > busy.txt
  psql -q -tAc "select pg_terminate_backend(pid) from pg_stat_activity where datname = 'xt_src'"
  psql -q -c "CREATE DATABASE xt_dst TEMPLATE xt_src"
  psql -q -d xt_dst -tAc "select count(*) from t" > copied.txt
  psql -q -c "CREATE ROLE xt_user LOGIN PASSWORD 'labpass' CREATEDB"
  PGPASSWORD=labpass psql -h 127.0.0.1 -U xt_user -d postgres -c "CREATE DATABASE xt_user_copy TEMPLATE xt_src" 2>&1 | grep -o "permission denied to copy database" > denied.txt
  psql -q -c "ALTER DATABASE xt_src WITH IS_TEMPLATE true"
  PGPASSWORD=labpass psql -h 127.0.0.1 -U xt_user -d postgres -q -c "CREATE DATABASE xt_user_copy TEMPLATE xt_src"
  psql -q -tA -F '|' -c "select datname, (select rolname from pg_roles where oid = datdba) from pg_database where datname = 'xt_user_copy'" > owner.txt
  cat busy.txt copied.txt denied.txt owner.txt
```
