---
id: schemas-in-practice
title: "Schemas in practice"
summary: "A schema is a namespace inside a database, and the statements that manage one are short enough to learn in a sitting: create, rename, change the owner, grant, move an object in or out, drop. What takes judgement is the layout - whether a tenant gets a schema or a row, and whether a release gets a schema or a migration - because both of those answers are cheap to adopt and expensive to reverse."
minutes: 45
objectives:
  - Read the four schemas a new database arrives with and who owns them
  - Explain what changed about the public schema and prove it with a privilege check
  - Create a schema plainly, for a role, and with its contents in one statement
  - Move a table between schemas and account for everything that moved with it
  - Move a function, a type and a sequence, and a table a view depends on
  - Read the refusal a non-empty schema gives and what CASCADE reports
  - Rename a schema and change its owner without touching what is inside
  - Grant USAGE and CREATE separately and read the two different refusals
  - Build twenty tenant schemas, migrate them all, and dump one
  - Publish two API versions as two schemas over one set of tables
  - Compare MySQL where a schema is a database and SQLite where there is no such thing
sources:
  - title: "PostgreSQL Schemas"
    url: https://www.postgresql.org/docs/18/ddl-schemas.html
  - title: "PostgreSQL CREATE SCHEMA"
    url: https://www.postgresql.org/docs/18/sql-createschema.html
resources:
  - title: "PostgreSQL ALTER SCHEMA"
    url: https://www.postgresql.org/docs/18/sql-alterschema.html
    kind: reference
  - title: "PostgreSQL DROP SCHEMA"
    url: https://www.postgresql.org/docs/18/sql-dropschema.html
    kind: reference
  - title: "PostgreSQL GRANT"
    url: https://www.postgresql.org/docs/18/sql-grant.html
    kind: reference
---

A database holds schemas and a schema holds tables, and that second level is the one people skip.
Everything works without it: put every table in `public` and the only cost is that the list gets
long. The reason to use schemas is that they give you a unit that is smaller than a database and
bigger than a table - something you can grant on, dump on its own, name a release after, or hand to
a tenant - and that unit costs almost nothing to create.

The previous lesson covered how an unqualified name finds its schema. This one is about the schemas
themselves. Start with what a database has before you add anything, which means looking at a
database nobody has touched.

```console runnable
$ psql -q -c "CREATE DATABASE sx"
$ psql -d sx -c "\dn"
      List of schemas
  Name  |       Owner
--------+-------------------
 public | pg_database_owner
(1 row)
$ psql -d sx -tA -F '|' -c "select nspname, (select rolname from pg_roles where oid = nspowner), nspacl from pg_namespace where nspname not like 'pg_temp%' and nspname not like 'pg_toast_temp%' order by nspname"
information_schema|postgres|{postgres=UC/postgres,=U/postgres}
pg_catalog|postgres|{postgres=UC/postgres,=U/postgres}
pg_toast|postgres|
public|pg_database_owner|{pg_database_owner=UC/pg_database_owner,=U/pg_database_owner}
```

Four schemas, and `\dn` shows one of them. The three it hides are system schemas: `pg_catalog` for
the catalog tables and the built-in functions, `information_schema` for the SQL-standard views over
the same information, and `pg_toast` for the out-of-line storage of oversized values. `\dn` filters
them out because they are never what you are looking for, and `\dnS` is the form that shows them.

The query behind it shows the owners and the privileges. `pg_catalog` and `information_schema` are
owned by `postgres`, the bootstrap superuser, and both carry `{postgres=UC/postgres,=U/postgres}` -
the owner has `USAGE` and `CREATE`, and the empty left-hand side means `PUBLIC`, everybody, has
`USAGE`. `pg_toast` has a null privilege list, which means nobody but the owner and superusers can
get at it.

The `where` clause is doing real work. Every session that creates a temporary object gets a numbered
schema of its own, `pg_temp_3` and a matching `pg_toast_temp_3`, and the entries stay in the catalog
after the session ends, ready to be reused. A busy database accumulates dozens of them, so a query
that wants to see the schemas somebody actually created has to filter them out.

Now `public`, which is the one schema a new database has that is yours to use.

```console runnable
$ psql -d sx -tA -F '|' -c "select has_schema_privilege('public', 'public', 'CREATE'), has_schema_privilege('public', 'public', 'USAGE')"
f|t
$ psql -d sx -tAc "select count(*) from information_schema.tables where table_schema = 'public'"
0
$ psql -q -c "DROP DATABASE sx"
```

`public` is owned by `pg_database_owner`, which is not a login role at all - it is a built-in role
whose membership is *whoever owns this database*, so the schema follows the database's owner without
anybody having to run `ALTER SCHEMA`. Its privilege list is
`{pg_database_owner=UC/pg_database_owner,=U/pg_database_owner}`: the owner has both privileges, and
`PUBLIC` has `USAGE` only.

That `USAGE` only is the part worth remembering. The two `has_schema_privilege` calls ask what the
`PUBLIC` pseudo-role may do in `public`, and the answer is `f` for `CREATE` and `t` for `USAGE`. In
PostgreSQL 14 and earlier the answer to the first was `t`, so any role that could connect could
create tables in `public`; version 15 took that grant away, and a role that needs to create objects
there now has to be granted `CREATE` explicitly. If an old script of yours stopped working on
upgrade with a permission error on `public`, that is the change. And the schema is empty - no tables
at all - so everything in a new database's `public` got there from a template or from you.
[[roles-and-security]] has the rest of what a schema grant can say.

## Creating one

```console runnable
$ psql -c "CREATE SCHEMA sales"
CREATE SCHEMA
$ psql -c "CREATE SCHEMA sales" 2>&1 | head -2
ERROR:  schema "sales" already exists
$ psql -c "CREATE SCHEMA IF NOT EXISTS sales" 2>&1 | head -2
NOTICE:  schema "sales" already exists, skipping
CREATE SCHEMA
```

`CREATE SCHEMA sales` and the namespace exists. Run it twice and the second one is an error naming
the schema; add `IF NOT EXISTS` and it becomes a notice and a successful command tag, which is what
makes the statement safe to leave in a setup script that may run again. Note what `IF NOT EXISTS`
does not do: it does not check that the existing schema looks like the one you asked for. If the
schema is there, the statement does nothing at all, including nothing about its contents or its
owner.

A schema can be created for somebody else, and it can take its name from them.

```console runnable
$ psql -q -c "CREATE ROLE acme" ; psql -c "CREATE SCHEMA AUTHORIZATION acme"
CREATE SCHEMA
$ psql -tA -F '|' -c "select nspname, (select rolname from pg_roles where oid = nspowner) from pg_namespace where nspname in ('sales', 'acme') order by 1"
acme|acme
sales|learner
```

`CREATE SCHEMA AUTHORIZATION acme` - no name given - creates a schema called `acme` owned by the
role `acme`. The long form, `CREATE SCHEMA name AUTHORIZATION role`, lets the two differ. This is
the statement behind the per-user schema pattern the default search path expects: one schema per
role, named after the role, owned by it.

The statement can also carry its contents.

```console runnable
$ psql -c "CREATE SCHEMA shipping CREATE TABLE crate (id int, label text) CREATE VIEW crate_v AS select label from crate"
CREATE SCHEMA
$ psql -tA -F '|' -c "select table_schema, table_name, table_type from information_schema.tables where table_schema = 'shipping' order by table_name"
shipping|crate|BASE TABLE
shipping|crate_v|VIEW
```

One `CREATE SCHEMA` created the schema, a table in it, and a view over that table, with no schema
qualification anywhere inside - the objects inside the statement go into the schema being created,
whatever the search path says. The clauses allowed inside are the simple creation statements:
`CREATE TABLE`, `CREATE VIEW`, `CREATE INDEX`, `CREATE SEQUENCE` and `CREATE TRIGGER`, in any
order, with no semicolons between them. Anything more than that is a separate statement afterwards.

Two ways to look at what you made.

```console runnable
$ psql -c "\dn+ sales"
                  List of schemas
 Name  |  Owner  | Access privileges | Description
-------+---------+-------------------+-------------
 sales | learner |                   |
(1 row)
$ psql -c "\dt shipping.*"
           List of tables
  Schema  | Name  | Type  |  Owner
----------+-------+-------+---------
 shipping | crate | table | learner
(1 row)
```

`\dn+ sales` is the schema list with privileges and the comment column, and the privilege column is
blank because nothing has been granted - a null `nspacl` means the built-in default, which for a
schema is the owner only. `\dt shipping.*` lists the tables in one schema, with the pattern before
the dot naming the schema and the one after it naming the table. The view does not appear, because
`\dt` is tables; `\dv` is views and `\d shipping.*` is everything. [[psql-in-depth]] has the whole
pattern language.

## Moving an object

A table and its schema are not welded together. First, what a table actually is in the catalog.

```console runnable
$ psql -q -c "CREATE TABLE sales.orders (id serial PRIMARY KEY, who text UNIQUE)" -c "CREATE INDEX orders_who_idx ON sales.orders (who)"
$ psql -tA -F '|' -c "select c.relname, c.relkind from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'sales' order by 1"
orders|r
orders_id_seq|S
orders_pkey|i
orders_who_idx|i
orders_who_key|i
```

One `CREATE TABLE` with a `serial` column, a primary key and a unique constraint, plus one explicit
index, and the schema contains five objects: the table, a sequence for the `serial`, and three
indexes - one for the primary key, one for the unique constraint, and the one that was asked for.
The `relkind` column says which is which: `r` for an ordinary table, `S` for a sequence, `i` for an
index.

Now move the table.

```console runnable
$ psql -c "ALTER TABLE sales.orders SET SCHEMA shipping"
ALTER TABLE
$ psql -tA -F '|' -c "select n.nspname, c.relname, c.relkind from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname in ('sales', 'shipping') order by 1, 2"
shipping|crate|r
shipping|crate_v|v
shipping|orders|r
shipping|orders_id_seq|S
shipping|orders_pkey|i
shipping|orders_who_idx|i
shipping|orders_who_key|i
```

`ALTER TABLE sales.orders SET SCHEMA shipping` moved five objects, not one. The sequence went, both
constraint indexes went, and the index created by hand went too. `sales` is left with nothing.
That is the behaviour you want and it is worth knowing explicitly: the things a table owns move with
it, so there is no state where a table is in one schema and its primary key index is in another.

The sequence is the interesting one, because something was pointing at it by name.

```console runnable
$ psql -tAc "select pg_get_serial_sequence('shipping.orders', 'id')"
shipping.orders_id_seq
$ psql -q -c "INSERT INTO shipping.orders (who) VALUES ('first')" ; psql -tA -F '|' -c "select id, who from shipping.orders"
1|first
$ psql -tAc "select pg_get_expr(d.adbin, d.adrelid) from pg_attrdef d join pg_class c on c.oid = d.adrelid where c.relname = 'orders'"
nextval('shipping.orders_id_seq'::regclass)
```

`pg_get_serial_sequence` reports `shipping.orders_id_seq`, an insert that relies on the default
works and returns `1`, and the stored default expression now reads
`nextval('shipping.orders_id_seq'::regclass)`. The expression was not rewritten by a text
substitution - it stores the sequence's oid, and `pg_get_expr` prints that oid as the name it has
*now*. Dependencies inside the database are by identity, not by name, which is why renames and moves
do not break them.

Other object kinds move with their own `ALTER`.

```console runnable
$ psql -q -c "CREATE FUNCTION shipping.f() RETURNS int LANGUAGE sql AS 'select 1'" -c "CREATE TYPE shipping.mood AS ENUM ('ok', 'bad')" -c "CREATE SEQUENCE shipping.counter"
$ psql -c "ALTER FUNCTION shipping.f() SET SCHEMA sales" -c "ALTER TYPE shipping.mood SET SCHEMA sales" -c "ALTER SEQUENCE shipping.counter SET SCHEMA sales"
ALTER FUNCTION
ALTER TYPE
ALTER SEQUENCE
$ psql -tA -F '|' -c "select (select nspname from pg_namespace where oid = pronamespace) from pg_proc where proname = 'f'" -c "select (select nspname from pg_namespace where oid = typnamespace) from pg_type where typname = 'mood'"
sales
sales
```

A function, an enum type and a standalone sequence, each moved with the `ALTER` statement for its
own kind, and the catalog confirms both the function and the type are in `sales` afterwards. The
pattern is uniform: `ALTER <kind> <name> SET SCHEMA <schema>`, available for tables, views,
materialized views, sequences, functions, procedures, aggregates, operators, types, domains,
collations, text search objects, conversions, extensions and foreign tables. What has no schema -
roles, databases, tablespaces - has nothing to set.

A view whose table moves out from under it keeps working.

```console runnable
$ psql -q -c "ALTER TABLE shipping.crate SET SCHEMA sales" -c "INSERT INTO sales.crate VALUES (1, 'box')" ; psql -tA -F '|' -c "select * from shipping.crate_v"
box
$ psql -tAc "select pg_get_viewdef('shipping.crate_v'::regclass, true)"
 SELECT label
   FROM sales.crate;
```

`crate` moved to `sales` while the view stayed in `shipping`, and selecting from `shipping.crate_v`
still returns the row. The regenerated definition says `FROM sales.crate` - the same oid resolved to
a new name. The view is now a thing in one schema reading a table in another, which is legal and
sometimes exactly the design, and it means a schema is not a boundary that prevents references
across it. [[views]] goes through what a view stores and what it does not.

## Dropping one

```console runnable
$ psql -q -c "CREATE SCHEMA scratch" ; psql -c "DROP SCHEMA scratch"
DROP SCHEMA
$ psql -c "DROP SCHEMA shipping" 2>&1 | head -4
ERROR:  cannot drop schema shipping because other objects depend on it
DETAIL:  view shipping.crate_v depends on schema shipping
table shipping.orders depends on schema shipping
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
```

An empty schema drops without ceremony. A schema with objects in it refuses, and the refusal is
worth reading closely: the `DETAIL` lists what depends on the schema, one line per object, and the
`HINT` names the fix. Two objects, two lines; a schema with two hundred tables prints two hundred
lines, which is a nuisance and also the point - the server will not let you lose work by accident.

```console runnable
$ psql -c "DROP SCHEMA shipping CASCADE" 2>&1 | head -5
NOTICE:  drop cascades to 2 other objects
DETAIL:  drop cascades to view shipping.crate_v
drop cascades to table shipping.orders
DROP SCHEMA
$ psql -c "DROP SCHEMA IF EXISTS shipping" 2>&1 | head -2
NOTICE:  schema "shipping" does not exist, skipping
DROP SCHEMA
$ psql -tA -F '|' -c "select (select count(*) from pg_namespace where nspname = 'shipping'), (select count(*) from pg_class where relname = 'orders')"
0|0
```

`CASCADE` reports what it took: a count line, then a `DETAIL` naming each object. The notice is
information, not a warning - the statement succeeded, and `DROP SCHEMA` is the command tag. Then
`IF EXISTS` on a schema that is gone is a notice and a success, and the counts confirm both the
schema and the table that was in it are gone from the catalog.

A dropped schema takes its contents with it and there is no undo. In a transaction there is:
`DROP SCHEMA ... CASCADE` is transactional like nearly everything else in PostgreSQL, so wrapping it
in `BEGIN` and reading the notice before you `COMMIT` is a real safety net.

## Renaming and reassigning

```console runnable
$ psql -c "ALTER SCHEMA sales RENAME TO revenue"
ALTER SCHEMA
$ psql -tA -F '|' -c "select (select count(*) from pg_namespace where nspname = 'sales'), (select count(*) from information_schema.tables where table_schema = 'revenue')"
0|1
```

`ALTER SCHEMA sales RENAME TO revenue` and the old name is gone from the catalog while the table
inside is still there, now reached as `revenue.crate`. Nothing inside the schema was rewritten -
views, defaults and constraints that referred to objects in it still work, for the same reason the
moved sequence did.

What a rename does break is anything outside the database that spelled the old name: a connection
string with a `search_path` in it, a hardcoded qualified name in application code, a grant script.
[[changing-a-live-schema]] is about exactly that class of change.

```console runnable
$ psql -c "ALTER SCHEMA revenue OWNER TO acme"
ALTER SCHEMA
$ psql -tA -F '|' -c "select nspname, (select rolname from pg_roles where oid = nspowner) from pg_namespace where nspname = 'revenue'"
revenue|acme
```

`ALTER SCHEMA revenue OWNER TO acme` moves the ownership. The objects inside do not change owner -
they are still owned by whoever created them - so a schema owner who is not the table owner can
drop the schema with `CASCADE` but cannot `ALTER` the tables in it. `REASSIGN OWNED BY` is the
statement that moves everything a role owns in one go, and it is the one to reach for when a role is
leaving.

## Granting on a schema

A schema has exactly two privileges, and they do different jobs.

```console runnable
$ psql -q -c "CREATE ROLE sc_reader LOGIN PASSWORD 'labpass'"
$ PGPASSWORD=labpass psql -h 127.0.0.1 -U sc_reader -d learner -c "select count(*) from revenue.crate" 2>&1 | head -2
ERROR:  permission denied for schema revenue
LINE 1: select count(*) from revenue.crate
$ psql -c "GRANT USAGE ON SCHEMA revenue TO sc_reader"
GRANT
$ PGPASSWORD=labpass psql -h 127.0.0.1 -U sc_reader -d learner -c "select count(*) from revenue.crate" 2>&1 | head -2
ERROR:  permission denied for table crate
```

A fresh login role with nothing granted gets `permission denied for schema revenue` - it cannot even
look inside, so the table might as well not exist. Grant `USAGE` and the refusal changes to
`permission denied for table crate`: the schema is now transparent and the question has moved to the
table. That two-step is the whole model. `USAGE` on a schema is permission to *resolve names in it*,
nothing more, and every object inside still needs its own grant.

```console runnable
$ psql -q -c "GRANT SELECT ON revenue.crate TO sc_reader" ; PGPASSWORD=labpass psql -h 127.0.0.1 -U sc_reader -d learner -tAc "select count(*) from revenue.crate"
1
$ PGPASSWORD=labpass psql -h 127.0.0.1 -U sc_reader -d learner -c "CREATE TABLE revenue.mine (x int)" 2>&1 | head -2
ERROR:  permission denied for schema revenue
LINE 1: CREATE TABLE revenue.mine (x int)
$ psql -tAc "select nspacl from pg_namespace where nspname = 'revenue'"
{acme=UC/acme,sc_reader=U/acme}
```

With `SELECT` on the table as well, the count comes back. `CREATE` is separate: without it the same
role cannot create a table in the schema, and the refusal names the schema again rather than the
table, because there is no table yet to name. The privilege list afterwards reads
`{acme=UC/acme,sc_reader=U/acme}` - the owner with both, the reader with `USAGE`, and both grants
written by `acme` as grantor, which is why the owner change earlier rewrote them.

This is the mechanism behind a schema as a unit of access. One `GRANT USAGE` plus one
`GRANT SELECT ON ALL TABLES IN SCHEMA`, and a reader has the schema; add
`ALTER DEFAULT PRIVILEGES IN SCHEMA` and it keeps having it as tables are added.

## A schema per tenant

The first layout decision schemas invite is one schema per customer, with the same tables in each.
Twenty of them is enough to see the shape of it.

```console runnable
$ psql -q -tAc "select format('CREATE SCHEMA tenant_%s; CREATE TABLE tenant_%s.ledger (id int PRIMARY KEY, amount numeric);', lpad(i::text, 2, '0'), lpad(i::text, 2, '0')) from generate_series(1, 20) i" | psql -q -f -
$ psql -tA -F '|' -c "select (select count(*) from pg_namespace where nspname like 'tenant%'), (select count(*) from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname like 'tenant%')"
20|40
```

The statements were generated by a query and piped straight back into `psql` - a `format` call per
row, one line of SQL each, and `psql -f -` reading them from standard input. It is the standard way
to do anything per schema, and it is worth having in your hands before the next few commands.

Twenty schemas, forty relations: a `ledger` table and its primary key index in each. Already the
cost is visible - every per-tenant object is multiplied by the tenant count, in `pg_class`, in the
planner's cache, and in anything that lists relations.

A migration is now a loop.

```console runnable
$ psql -q -tAc "select format('ALTER TABLE %I.ledger ADD COLUMN note text;', nspname) from pg_namespace where nspname like 'tenant%' order by 1" | psql -q -f -
$ psql -tAc "select count(*) from information_schema.columns where table_schema like 'tenant%' and column_name = 'note'"
20
```

One `ADD COLUMN` per schema, generated the same way, and all twenty have the column. `%I` in the
`format` call is the identifier placeholder - it quotes the name if it needs quoting, which `%s`
does not - and using it is the difference between a generator that works and one that breaks on the
first schema with a capital letter in its name.

Twenty is fine. Two thousand is a migration that takes an hour, holds twenty thousand locks, and
cannot be run in one transaction without exhausting `max_locks_per_transaction`. That is the real
ceiling on this layout, and it arrives sooner than people expect. [[migrations]] is about running
one of these safely.

What you get in exchange is a clean unit of backup.

```console runnable
$ pg_dump --schema-only -n tenant_07 | grep -c "^CREATE "
2
$ pg_dump --schema-only -n 'tenant*' | grep -c "^CREATE "
40
$ psql -q -c "INSERT INTO tenant_07.ledger VALUES (1, 10)" ; psql -tA -F '|' -c "SET search_path = tenant_07; select count(*), current_schema from ledger"
SET
1|tenant_07
```

`pg_dump -n tenant_07` dumps one schema: two `CREATE` statements, the schema and its table. The same
flag with a pattern dumps all twenty, forty statements, and the pattern form means the set is
selected by name rather than listed. One tenant can be dumped, restored, moved to another cluster or
deleted without touching the others, and that is genuinely hard to do when the tenants are rows in a
shared table. [[backup-and-restore]] has the rest of what `-n` can do.

The last command is the dispatch. Set the search path to the tenant's schema and every unqualified
name in the application's SQL resolves to that tenant's tables, with no change to the queries at
all. That one line is the attraction of the whole layout: one connection per tenant, one `SET`, and
the application does not know.

The cost side, in one list: every migration runs N times, `pg_dump` of the whole database writes N
copies of the same DDL, the catalog grows with N, autovacuum has N times the tables to consider, and
a query that has to look at all tenants becomes a `UNION ALL` over N schemas or a loop in
application code. Below about a hundred tenants it is a good trade. Above about a thousand it is
usually the wrong one, and a tenant column with row-level security is what replaces it -
[[modelling]] weighs those against each other properly.

```console runnable
$ psql -q -tAc "select format('DROP SCHEMA %I CASCADE;', nspname) from pg_namespace where nspname like 'tenant%'" | psql -q -f - 2>&1 | grep -c NOTICE
20
$ psql -tAc "select count(*) from pg_namespace where nspname like 'tenant%'"
0
```

Twenty `DROP SCHEMA ... CASCADE` statements, twenty notices, nothing left. Generated the same way as
the creates, which is the point: in this layout, everything is generated the same way.

## A schema per release

The other common layout uses schemas as versions of an interface over one set of tables.

```console runnable
$ psql -q -c "CREATE SCHEMA core" -c "CREATE TABLE core.person (id int, full_name text, city text)" -c "INSERT INTO core.person VALUES (1, 'Ada Lovelace', 'London')"
$ psql -q -c "CREATE SCHEMA api_v1" -c "CREATE VIEW api_v1.person AS select id, full_name as name from core.person"
$ psql -q -c "CREATE SCHEMA api_v2" -c "CREATE VIEW api_v2.person AS select id, full_name, city from core.person"
```

One table in `core`, and two schemas each holding a view called `person` over it. `api_v1` publishes
two columns, one of them renamed; `api_v2` publishes three. The tables are not duplicated - there is
one row of data, and two shapes it can be read in.

```console runnable
$ psql -tA -F '|' -c "SET search_path = api_v1; select * from person"
SET
1|Ada Lovelace
$ psql -tA -F '|' -c "SET search_path = api_v2; select * from person"
SET
1|Ada Lovelace|London
$ psql -tA -F '|' -c "select table_schema, column_name from information_schema.columns where table_name = 'person' and table_schema like 'api%' order by 1, 2"
api_v1|id
api_v1|name
api_v2|city
api_v2|full_name
api_v2|id
```

The same statement, `select * from person`, returns two columns under one path and three under the
other. The `information_schema` query shows the two interfaces side by side, which is also what a
client library's introspection would see.

A release is then a schema you add, and a deprecation is a schema you drop.

```console runnable
$ psql -c "DROP SCHEMA api_v1 CASCADE" 2>&1 | head -3
NOTICE:  drop cascades to view api_v1.person
DROP SCHEMA
$ psql -tA -F '|' -c "SET search_path = api_v2; select * from person"
SET
1|Ada Lovelace|London
```

`DROP SCHEMA api_v1 CASCADE` removes the old interface - one notice, one view - and `api_v2` is
untouched, because it never depended on `api_v1`. Nothing about the data moved, nothing was
migrated, and every client still pointing at `api_v1` gets a clean error rather than wrong columns.

The costs are smaller than the per-tenant layout's and they are real. Every view in every live
version has to keep working as the tables underneath change, which means a column rename in `core`
is a change to N views. And versions have to be retired or you end up maintaining five. The payoff
is that two versions of an interface can be live at once over one copy of the data, which is hard to
arrange any other way.

```console runnable
$ psql -q -c "DROP SCHEMA core CASCADE" -c "DROP SCHEMA api_v2 CASCADE" -c "DROP SCHEMA revenue CASCADE" -c "DROP SCHEMA acme"
NOTICE:  drop cascades to 2 other objects
DETAIL:  drop cascades to table core.person
drop cascades to view api_v2.person
NOTICE:  drop cascades to 4 other objects
DETAIL:  drop cascades to table revenue.crate
drop cascades to function revenue.f()
drop cascades to type revenue.mood
drop cascades to sequence revenue.counter
$ psql -q -c "DROP ROLE sc_reader" -c "DROP ROLE acme"
$ psql -tAc "select count(*) from pg_namespace where nspname in ('sales', 'revenue', 'shipping', 'core', 'acme', 'api_v1', 'api_v2')"
0
```

Four `DROP SCHEMA` statements and two `DROP ROLE` statements put the database back, and the count
confirms none of the seven schemas this lesson made is left.

## The same idea in MySQL and SQLite

MySQL has one level where PostgreSQL has two: `CREATE SCHEMA` and `CREATE DATABASE` are the same
statement, so a schema per tenant is a database per tenant.

```console runnable
$ mysql -e "drop schema if exists sc_a; drop schema if exists sc_b; create schema sc_a; create schema sc_b; create table sc_a.t (x int); insert into sc_a.t values (1);" 2>&1 | head -2
$ mysql -B -N -e "select table_schema, table_name from information_schema.tables where table_schema in ('sc_a', 'sc_b')"
sc_a	t
$ mysql -B -N -e "rename table sc_a.t to sc_b.t; select table_schema from information_schema.tables where table_name = 't' and table_schema in ('sc_a', 'sc_b');"
sc_b
```

Two schemas, a table in the first, and `RENAME TABLE sc_a.t TO sc_b.t` moves it to the second -
MySQL's equivalent of `SET SCHEMA`, spelled as a rename because the schema is part of the name.
The table arrives with its rows.

```console runnable
$ mysql -B -N -e "select count(*) from sc_b.t"
1
$ mysql -e "drop schema sc_a; drop schema sc_b;"
```

One row, as it was before the move. What MySQL does not have is the two-level arrangement: there is
no way to group schemas inside something larger, so the per-tenant layout and the per-database
layout are the same layout, and a query across tenants crosses database boundaries. That is allowed
there - qualified names reach other databases in the same connection - which is the one place
MySQL's flat namespace is easier to live with than PostgreSQL's.

SQLite has no schemas at all.

```console runnable
$ rm -f /home/learner/lab/sc.db
$ sqlite3 /home/learner/lab/sc.db "create table t (x int); select name from sqlite_schema where type = 'table';"
t
$ sqlite3 /home/learner/lab/sc.db "create schema s" 2>&1 | head -2
Error: in prepare, near "schema": syntax error
  create schema s
$ sqlite3 /home/learner/lab/sc.db "create table tenant_01_ledger (id int); create table tenant_02_ledger (id int); select name from sqlite_schema where type = 'table' order by name;"
t
tenant_01_ledger
tenant_02_ledger
$ rm -f /home/learner/lab/sc.db
```

`CREATE SCHEMA` is a syntax error, and the error points at the word. A file has one namespace of
tables, listed in `sqlite_schema`, and the two ways to get more are the ones from the previous
lesson - attach another file, which gives you a name per file - or a prefix convention, which is
what `tenant_01_ledger` is. The prefix is not a namespace: nothing enforces it, nothing grants on
it, and `DROP SCHEMA tenant_01` does not exist. [[other-engines]] has what that means for a design
that has to run on both.

So, the summary. A schema is a namespace with an owner, two privileges, and a one-line statement for
every operation on it. Moving an object takes its dependent objects with it and leaves references to
it working, because references are by oid. A non-empty schema will not drop without `CASCADE`, and
`CASCADE` tells you what it took. And the two layouts schemas invite - one per tenant, one per
release - are both cheap to start and bounded by N: the first by how many times you are willing to
run a migration, the second by how many interfaces you are willing to keep working.

```quiz
id: sc-public
question: "A role connects to a PostgreSQL 18 database and runs CREATE TABLE public.t (x int). It is refused. What is the most likely reason?"
options:
  - text: PUBLIC has only USAGE on the public schema since version 15, so CREATE has to be granted
    correct: true
  - text: The public schema is reserved for system objects and never accepts user tables
    correct: false
  - text: The role lacks CONNECT on the database, which also covers creating objects
    correct: false
  - text: public is owned by pg_database_owner, so only a superuser can create in it
    correct: false
explain: "Version 15 removed the CREATE grant that PUBLIC used to have on the public schema. The owner, pg_database_owner, still has both privileges, and anybody else now needs an explicit GRANT CREATE ON SCHEMA public. A script that worked on 14 and fails on 15 or later with a permission error on public has met exactly this."
```
```quiz
id: sc-ine
question: "CREATE SCHEMA IF NOT EXISTS reports is run against a database that already has a reports schema owned by somebody else and full of tables. What happens?"
options:
  - text: A notice, a success tag, and no change of any kind to the existing schema
    correct: true
  - text: The schema's owner is changed to the role running the statement
    correct: false
  - text: An error, because IF NOT EXISTS only suppresses the error when the schema is empty
    correct: false
  - text: The existing schema is dropped and recreated empty
    correct: false
explain: "IF NOT EXISTS checks for the name and nothing else. If the name is taken the statement does nothing at all - not the owner, not the contents, not the privileges. It makes a setup script re-runnable; it does not make it converge on a desired state."
```
```quiz
id: sc-auth
question: "What does CREATE SCHEMA AUTHORIZATION analyst create, with no schema name given?"
options:
  - text: A schema called analyst owned by the role analyst
    correct: true
  - text: A schema with a generated name owned by the role analyst
    correct: false
  - text: Nothing - a schema name is required and the statement is a syntax error
    correct: false
  - text: A schema called analyst owned by the role running the statement
    correct: false
explain: "With the name omitted the schema takes the role's name. The long form, CREATE SCHEMA name AUTHORIZATION role, lets them differ. The short form is the statement behind the per-user schema pattern the default search path is written for."
```
```quiz
id: sc-move
question: "ALTER TABLE a.orders SET SCHEMA b is run. The table has a serial column, a primary key and one index created by hand. What is left in schema a?"
options:
  - text: Nothing - the sequence and all three indexes moved with the table
    correct: true
  - text: The sequence, which has to be moved with ALTER SEQUENCE SET SCHEMA
    correct: false
  - text: The index created by hand, since only constraint indexes follow the table
    correct: false
  - text: The sequence and the hand-made index, since only the primary key index is owned by the table
    correct: false
explain: "Everything the table owns moves with it: the sequence behind a serial, the index behind the primary key, the index behind a unique constraint, and any index created separately on it. There is no reachable state where a table and its own primary key index live in different schemas."
```
```quiz
id: sc-seq
question: "A column default reads nextval of a sequence, and the sequence is then moved to another schema. What happens to the default?"
options:
  - text: Nothing breaks - the default stores the sequence's oid and prints the name it has now
    correct: true
  - text: It breaks, because the stored text still names the old schema
    correct: false
  - text: It breaks unless the default is recreated after the move
    correct: false
  - text: It keeps working, but only because the old schema name remains as an alias
    correct: false
explain: "Dependencies inside a database are recorded by identity, not by the text you typed. pg_get_expr reconstructs the expression from the oid, so it prints the sequence's current schema and name. The same reasoning covers views over renamed tables and constraints on moved ones."
```
```quiz
id: sc-drop
question: "DROP SCHEMA staging is run on a schema holding three tables. What does the server do?"
options:
  - text: Refuses, lists the three dependent objects in the DETAIL, and names CASCADE in the HINT
    correct: true
  - text: Drops the schema and leaves the three tables without a schema
    correct: false
  - text: Drops the schema and the tables, printing a notice for each
    correct: false
  - text: Refuses, naming only the first dependent object it finds
    correct: false
explain: "A plain DROP SCHEMA is RESTRICT, so the schema must be empty. The refusal enumerates everything that depends on it, one DETAIL line per object, and the HINT names the clause that would do it anyway. CASCADE then succeeds and reports the same list as a notice."
```
```quiz
id: sc-usage
question: "A role is granted USAGE on a schema and nothing else. It runs select count(*) on a table in that schema. What does it get?"
options:
  - text: permission denied for table, because USAGE only allows names in the schema to be resolved
    correct: true
  - text: The count, because USAGE on a schema carries read access to its contents
    correct: false
  - text: permission denied for schema, because reading a table needs more than USAGE
    correct: false
  - text: An error saying the relation does not exist, since the role cannot see it
    correct: false
explain: "The two refusals are the whole model. Without USAGE the schema is opaque and the message names the schema. With USAGE the names resolve and every object still needs its own grant, so the message moves to the table. CREATE is the separate second schema privilege, and without it the role cannot add objects."
```
```quiz
id: sc-tenant
question: "An application puts each customer in a schema of its own with identical tables. Which cost grows fastest as customers are added?"
options:
  - text: Every schema change has to be applied once per schema, with its own locks
    correct: true
  - text: The disk the data occupies, which a shared table would not use
    correct: false
  - text: The time to connect, since the server reads every schema at connection time
    correct: false
  - text: The size of the search path, which has to name every tenant schema
    correct: false
explain: "The data is the same size either way and the search path names one tenant at a time. What multiplies is DDL: one ALTER TABLE per schema, plus the catalog rows, the relations autovacuum has to consider, and the lock count if you try to do it in one transaction. That is what puts a practical ceiling of a few hundred tenants on the layout."
```
```quiz
id: sc-release
question: "Two schemas, api_v1 and api_v2, each hold views over one set of tables in a core schema. A column in core is renamed. What has to change?"
options:
  - text: Nothing in the views, since they reference the column by identity - but their output column names come from their own definitions
    correct: true
  - text: Both schemas have to be dropped and recreated, since a view cannot survive a renamed column
    correct: false
  - text: Only the newer schema, since older views are detached from the table once created
    correct: false
  - text: The core table has to keep the old column as well, or both versions break
    correct: false
explain: "A view stores a parsed reference to the column, so a rename underneath leaves it working and the view's own output name unchanged - that is what makes an interface schema an interface. What does cost N is a change the views have to reflect, such as a column that is split in two or given a different meaning."
```
```mistakes
- mistake: "Creating every table in public because it is there"
  fix: "It works until the list is long and until two parts of the system want the same table name. A schema costs one statement, gives you a unit to grant on and to dump, and can be renamed later without touching what is inside it."
- mistake: "Granting SELECT on tables and forgetting USAGE on the schema"
  fix: "The role gets permission denied for schema and the table grant never comes into play. USAGE on the schema plus a grant on the object is always two statements, and ALTER DEFAULT PRIVILEGES IN SCHEMA is what keeps the second one true for tables added later."
- mistake: "Expecting CREATE SCHEMA IF NOT EXISTS to fix an existing schema"
  fix: "If the name is taken the statement does nothing - not the owner, not the privileges, not the contents. A setup script that has to converge on a desired state needs the ALTER statements as well."
- mistake: "Moving a table and then trying to move its sequence or its indexes"
  fix: "They already moved. ALTER SEQUENCE SET SCHEMA on a sequence owned by a serial column is refused, because the sequence is not independently movable while the table owns it."
- mistake: "Assuming a rename or a move breaks views and defaults"
  fix: "References inside the database are by oid, so they keep working and print the new name. What breaks is everything outside the database that spelled the old name - connection strings, application SQL, grant scripts, dashboards."
- mistake: "Running DROP SCHEMA CASCADE to find out what is in it"
  fix: "It tells you what it took after it has taken it. Run the plain DROP SCHEMA first and read the DETAIL list, or wrap the CASCADE in a transaction and read the notice before committing."
- mistake: "Changing a schema's owner and expecting the tables to follow"
  fix: "ALTER SCHEMA OWNER TO changes one catalog row. The objects inside keep their own owners, which can leave a schema owner who cannot alter the tables in it. REASSIGN OWNED BY is the statement that moves everything a role owns."
- mistake: "Choosing a schema per tenant for thousands of tenants"
  fix: "Every migration becomes N statements and N sets of locks, and the catalog grows with N. Up to a few hundred it is a good trade for the isolation and the per-tenant dump; past that a tenant column with row-level security is the layout that scales."
- mistake: "Generating per-schema DDL with %s instead of %I"
  fix: "%s interpolates the text as it is, so a schema name needing quotes produces a syntax error, and a hostile one produces worse. %I quotes the identifier when it has to and is the only correct placeholder for a name."
- mistake: "Keeping every interface schema alive forever"
  fix: "Each live version is a set of views that has to keep working as the tables change, so the cost of a change to the tables is multiplied by the number of versions. Publishing a new schema is cheap only if retiring the old one is part of the plan."
```

## Practice

```task
id: xc-move
title: "Everything that moves with a table"
goal: |
  Work in `/home/learner/lab/databases/move`. Create two schemas, `src` and `dest`. In `src`, create
  a table `kit` with a `serial` primary key called `id` and a `label` column, and one index on
  `label` called `kit_label_idx`.

  Report what is in `src` before the move. Then move the table to `dest` with one statement and
  report what is left behind, what arrived, and which sequence the `serial` column now uses.

  Drop both schemas when you are done.

  Write four files:

  1. `before.txt`: one line, the relation names in `src`, comma separated and alphabetical.
  2. `after.txt`: one line, the number of relations left in `src`.
  3. `moved.txt`: one line, the relation names in `dest`, comma separated and alphabetical.
  4. `seq.txt`: one line, the sequence the `id` column of the moved table uses, schema and all.
folder: /home/learner/lab/databases/move
setup: |
  mkdir -p /home/learner/lab/databases/move
  rm -f /home/learner/lab/databases/move/*.txt
  psql -q -c "DROP SCHEMA IF EXISTS src CASCADE" -c "DROP SCHEMA IF EXISTS dest CASCADE" 2>/dev/null
hints:
  - "pg_class joined to pg_namespace lists the relations in one schema; string_agg with an order by puts them on one line."
  - "ALTER TABLE src.kit SET SCHEMA dest is the whole move - there is nothing else to run."
  - "pg_get_serial_sequence takes the table name and the column name and returns a qualified sequence name."
checks:
  - name: A serial table is four relations, not one
    run: cd /home/learner/lab/databases/move && test -s before.txt && cat before.txt
    expect: "kit,kit_id_seq,kit_label_idx,kit_pkey"
  - name: And the move leaves nothing behind
    run: cd /home/learner/lab/databases/move && test -s after.txt && cat after.txt
    expect: "0"
  - name: All four arrived together
    run: cd /home/learner/lab/databases/move && test -s moved.txt && cat moved.txt
    expect: "kit,kit_id_seq,kit_label_idx,kit_pkey"
  - name: The serial column points at the sequence in its new schema
    run: cd /home/learner/lab/databases/move && test -s seq.txt && cat seq.txt
    expect: "dest.kit_id_seq"
solution: |
  cd /home/learner/lab/databases/move
  psql -q -c "CREATE SCHEMA src" -c "CREATE SCHEMA dest"
  psql -q -c "CREATE TABLE src.kit (id serial PRIMARY KEY, label text)" -c "CREATE INDEX kit_label_idx ON src.kit (label)"
  psql -q -tAc "select string_agg(c.relname, ',' order by c.relname) from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'src'" > before.txt
  psql -q -c "ALTER TABLE src.kit SET SCHEMA dest"
  psql -q -tAc "select count(*) from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'src'" > after.txt
  psql -q -tAc "select string_agg(c.relname, ',' order by c.relname) from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'dest'" > moved.txt
  psql -q -tAc "select pg_get_serial_sequence('dest.kit', 'id')" > seq.txt
  psql -q -c "DROP SCHEMA dest CASCADE" -c "DROP SCHEMA src CASCADE"
  cat before.txt after.txt moved.txt seq.txt
```
```task
id: xc-grant
title: "The two refusals a schema gives"
goal: |
  Work in `/home/learner/lab/databases/grant`. Create a schema `vault` with a table `secret` in it
  holding one row, and a login role `xc_reader` with the password `labpass`.

  Collect the three stages of access. With nothing granted, have the role select from the table over
  TCP and keep the refusal. Grant `USAGE` on the schema, run the same select, and keep the second
  refusal - it is a different one. Grant `SELECT` on the table, run it again, and keep the count.
  Finally read the schema's privilege list out of the catalog.

  Take the error prefix off both refusals, and drop the schema and the role when you are done.

  Write four files:

  1. `noschema.txt`: one line, the refusal with nothing granted, prefix removed.
  2. `notable.txt`: one line, the refusal with USAGE granted, prefix removed.
  3. `ok.txt`: one line, the count once SELECT is granted too.
  4. `acl.txt`: one line, the schema's privilege list from pg_namespace.
folder: /home/learner/lab/databases/grant
setup: |
  mkdir -p /home/learner/lab/databases/grant
  rm -f /home/learner/lab/databases/grant/*.txt
  psql -q -c "DROP SCHEMA IF EXISTS vault CASCADE" 2>/dev/null
  psql -q -c "DROP ROLE IF EXISTS xc_reader" 2>/dev/null
hints:
  - "PGPASSWORD=labpass psql -h 127.0.0.1 -U xc_reader -d learner connects as the other role."
  - "grep for the line starting with ERROR, then sed the prefix off."
  - "The privilege list is the nspacl column of pg_namespace."
checks:
  - name: Without USAGE the schema is opaque
    run: cd /home/learner/lab/databases/grant && test -s noschema.txt && cat noschema.txt
    expect: "permission denied for schema vault"
  - name: With USAGE the refusal moves to the table
    run: cd /home/learner/lab/databases/grant && test -s notable.txt && cat notable.txt
    expect: "permission denied for table secret"
  - name: And a table grant finishes the job
    run: cd /home/learner/lab/databases/grant && test -s ok.txt && cat ok.txt
    expect: "1"
  - name: The catalog shows both grants
    run: cd /home/learner/lab/databases/grant && test -s acl.txt && cat acl.txt
    expect: "{learner=UC/learner,xc_reader=U/learner}"
solution: |
  cd /home/learner/lab/databases/grant
  psql -q -c "CREATE SCHEMA vault" -c "CREATE TABLE vault.secret (id int)" -c "INSERT INTO vault.secret VALUES (1)"
  psql -q -c "CREATE ROLE xc_reader LOGIN PASSWORD 'labpass'"
  PGPASSWORD=labpass psql -h 127.0.0.1 -U xc_reader -d learner -c "select count(*) from vault.secret" 2>&1 | grep '^ERROR' | sed -e 's/^ERROR:  //' > noschema.txt
  psql -q -c "GRANT USAGE ON SCHEMA vault TO xc_reader"
  PGPASSWORD=labpass psql -h 127.0.0.1 -U xc_reader -d learner -c "select count(*) from vault.secret" 2>&1 | grep '^ERROR' | sed -e 's/^ERROR:  //' > notable.txt
  psql -q -c "GRANT SELECT ON vault.secret TO xc_reader"
  PGPASSWORD=labpass psql -h 127.0.0.1 -U xc_reader -d learner -tAc "select count(*) from vault.secret" > ok.txt
  psql -q -tAc "select nspacl from pg_namespace where nspname = 'vault'" > acl.txt
  psql -q -c "DROP SCHEMA vault CASCADE"
  psql -q -c "DROP ROLE xc_reader"
  cat noschema.txt notable.txt ok.txt acl.txt
```
```task
id: xc-tenants
title: "Twelve tenants and one migration"
goal: |
  Work in `/home/learner/lab/databases/tenants`. Build twelve schemas called `cust_01` through
  `cust_12`, each holding one table `ledger` with an `id` integer primary key and an `amount`
  numeric column. Generate the statements with a query rather than typing them twelve times.

  Then apply one migration to every schema - add a `note` text column - and count how many schemas
  ended up with it. Dump one tenant on its own with the schema-only form of `pg_dump` and count the
  CREATE statements in it. Finally drop all twelve and show none is left.

  Write four files:

  1. `made.txt`: one line, the number of `cust` schemas and the number of relations in them,
     separated by a pipe.
  2. `migrated.txt`: one line, how many of those schemas have a `note` column.
  3. `dump.txt`: one line, the number of lines starting with CREATE in a schema-only dump of
     `cust_07`.
  4. `gone.txt`: one line, the number of `cust` schemas left at the end.
folder: /home/learner/lab/databases/tenants
setup: |
  mkdir -p /home/learner/lab/databases/tenants
  rm -f /home/learner/lab/databases/tenants/*.txt
  psql -q -tAc "select format('DROP SCHEMA %I CASCADE;', nspname) from pg_namespace where nspname like 'cust%'" 2>/dev/null | psql -q -f - 2>/dev/null
hints:
  - "format with %I and lpad over generate_series(1, 12) gives you one line of SQL per tenant; pipe it into psql -f - to run it."
  - "A table with a primary key is two relations, the table and the index."
  - "pg_dump --schema-only -n cust_07 writes the dump to standard output, and grep -c counts matching lines."
checks:
  - name: Twelve schemas, two relations each
    run: cd /home/learner/lab/databases/tenants && test -s made.txt && cat made.txt
    expect: "12|24"
  - name: The migration reached every one of them
    run: cd /home/learner/lab/databases/tenants && test -s migrated.txt && cat migrated.txt
    expect: "12"
  - name: One tenant dumps on its own
    run: cd /home/learner/lab/databases/tenants && test -s dump.txt && cat dump.txt
    expect: "2"
  - name: And all twelve are gone at the end
    run: cd /home/learner/lab/databases/tenants && test -s gone.txt && cat gone.txt
    expect: "0"
solution: |
  cd /home/learner/lab/databases/tenants
  psql -q -tAc "select format('CREATE SCHEMA %I; CREATE TABLE %I.ledger (id int PRIMARY KEY, amount numeric);', 'cust_' || lpad(i::text, 2, '0'), 'cust_' || lpad(i::text, 2, '0')) from generate_series(1, 12) i" | psql -q -f -
  psql -q -tA -F '|' -c "select (select count(*) from pg_namespace where nspname like 'cust%'), (select count(*) from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname like 'cust%')" > made.txt
  psql -q -tAc "select format('ALTER TABLE %I.ledger ADD COLUMN note text;', nspname) from pg_namespace where nspname like 'cust%'" | psql -q -f -
  psql -q -tAc "select count(*) from information_schema.columns where table_schema like 'cust%' and column_name = 'note'" > migrated.txt
  pg_dump --schema-only -n cust_07 | grep -c '^CREATE ' > dump.txt
  psql -q -tAc "select format('DROP SCHEMA %I CASCADE;', nspname) from pg_namespace where nspname like 'cust%'" | psql -q -f - > /dev/null 2>&1
  psql -q -tAc "select count(*) from pg_namespace where nspname like 'cust%'" > gone.txt
  cat made.txt migrated.txt dump.txt gone.txt
```
