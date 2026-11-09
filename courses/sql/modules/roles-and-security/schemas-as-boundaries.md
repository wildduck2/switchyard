---
id: schemas-as-boundaries
title: "Schemas as boundaries"
summary: "Separate tenants or components with schemas and search_path, and measure exactly what that isolates and what it leaves wide open."
minutes: 55
objectives:
  - "Read a database's schemas, their owners and their privileges out of pg_namespace, and say which of them every database starts with."
  - "Expand search_path by hand with current_schemas, and explain why a schema you cannot use disappears from it without an error."
  - "Predict which table an unqualified name finds, and which schema an unqualified CREATE TABLE lands in."
  - "Set search_path in all five places it can be set, and say which one wins."
  - "Prove that the boundary between two tenant schemas is USAGE and not search_path, and measure what the catalogs still leak across it."
  - "Pin a SECURITY DEFINER function's search_path, and say what it reads before you do."
---

A schema is a name that other names live inside. `tenant_a.orders` and `tenant_b.orders` are two tables, and the only thing keeping their names apart is the word in front of the dot.

That much is uncontroversial. What this lesson is about is the sentence people put next to it, which is that schemas separate tenants, or separate components, or isolate one application from another. They do separate names. Whether they separate anything else is a question with a precise answer, and the answer is not the one most schema-per-tenant designs assume.

There are two mechanisms in play and they are easy to confuse. One is name resolution, which decides what an unqualified name means, and is controlled by a session setting called `search_path`. The other is privilege, which decides what a role may touch, and was the subject of the previous two lessons in this module. The first is a convenience. The second is the boundary. Most of this lesson is spent proving that those are different things, because the failure that follows from mixing them up is the kind where everything looks right until somebody types a table name with a dot in it.

The lab is one cluster of its own on port 5998 with a database called `shop` in it. Inside that database there are three schemas that matter, two of them standing in for tenants and one of them shared, and five roles that can log in. Each tenant schema holds a table called `orders`, deliberately the same name in both, with different rows in each. The shared schema holds a small table of tax rates that both tenants are meant to read. Then the course MySQL server, where the word schema means something else entirely, and a pair of SQLite files, where it means a third thing.

## The lab

```console runnable
$ psql -w -c "\dn"
       List of schemas
   Name   |       Owner       
----------+-------------------
 common   | appown
 public   | pg_database_owner
 tenant_a | tenant_a
 tenant_b | tenant_b
(4 rows)
```

Four schemas, and `\dn` is already hiding things, which is the subject of the next section. The owners are the interesting column. Each tenant schema is owned by the role of the same name, which is the arrangement the previous lesson arrived at, and the shared schema is owned by an application role called `appown`.

The catalog has more to say, and it is one row per schema with the same access control list the previous lesson spent its length reading.

```console runnable
$ psql -w -tAc "select nspname, nspowner::regrole::text, coalesce(nspacl::text, 'null') from pg_namespace order by 1"
common|appown|{appown=UC/appown,tenant_a=U/appown,tenant_b=U/appown,reporter=U/appown}
information_schema|learner|{learner=UC/learner,=U/learner}
pg_catalog|learner|{learner=UC/learner,=U/learner}
pg_toast|learner|null
public|pg_database_owner|{pg_database_owner=UC/pg_database_owner,=U/pg_database_owner}
tenant_a|tenant_a|{tenant_a=UC/tenant_a,reporter=U/tenant_a}
tenant_b|tenant_b|{tenant_b=UC/tenant_b,reporter=U/tenant_b}
```

Seven rows where `\dn` printed four. The three extra ones are the system schemas and they are the next section.

The shared schema's list says that `appown` has usage and create on it because it owns it, and that three other roles have been granted usage. Each tenant schema says the owner has both and one role called `reporter` has usage. That `U` is the whole of the boundary this lesson is about, and it is worth looking at now so that you recognise it when it is taken away later.

The tables are three, one per schema.

```console runnable
$ psql -w -tAc "select schemaname, tablename, tableowner from pg_tables where schemaname in ('tenant_a', 'tenant_b', 'common') order by 1"
common|rates|appown
tenant_a|orders|tenant_a
tenant_b|orders|tenant_b
```

```console runnable
$ psql -w -tAc "select 'common.rates' as what, count(*) from common.rates union all select 'tenant_a.orders', count(*) from tenant_a.orders union all select 'tenant_b.orders', count(*) from tenant_b.orders order by 1"
common.rates|2
tenant_a.orders|3
tenant_b.orders|2
```

Different row counts per tenant, which is how every later measurement will tell you which `orders` it actually read.

The roles are five and all of them can log in.

```console runnable
$ psql -w -tAc "select rolname, rolcanlogin from pg_roles where rolname in ('appown', 'tenant_a', 'tenant_b', 'reporter', 'newcomer') order by 1"
appown|t
newcomer|t
reporter|t
tenant_a|t
tenant_b|t
```

Two of them own a tenant schema. One owns the shared schema. One, `reporter`, has been granted usage on everything and select on both tenant tables, and exists to show that a role can be given a legitimate view across tenants. The last, `newcomer`, has been granted nothing anywhere and exists to show what a role with nothing can still see.

The function from the previous lesson answers the usage question without connecting as anybody.

```console runnable
$ psql -w -c "select has_schema_privilege('reporter', 'tenant_a', 'usage') as rep_a, has_schema_privilege('reporter', 'tenant_b', 'usage') as rep_b, has_schema_privilege('newcomer', 'tenant_a', 'usage') as new_a"
 rep_a | rep_b | new_a 
-------+-------+-------
 t     | t     | f
(1 row)
```

So `reporter` may use both tenant schemas and `newcomer` may use neither. Hold on to that pair.

## The schemas a database starts with

A brand new database is not empty of schemas.

```console runnable
$ psql -w -d postgres -c "\dn"
      List of schemas
  Name  |       Owner       
--------+-------------------
 public | pg_database_owner
(1 row)
```

One, in `\dn`, which hides any schema whose name begins with `pg_` and also hides `information_schema`. The catalog does not hide them.

```console runnable
$ psql -w -tAc "select nspname from pg_namespace where nspname like 'pg\_%' or nspname = 'information_schema' order by 1"
information_schema
pg_catalog
pg_toast
```

Three. `pg_catalog` holds every built-in table, view, function, operator and type, which is why the earlier readings of `pg_namespace` and `pg_class` worked without anybody qualifying anything. `information_schema` holds the views the SQL standard defines over the same information, and it matters later in this lesson for a reason that has nothing to do with the standard. `pg_toast` holds the out-of-line storage for oversized values and nobody reads it by hand.

Their privileges are worth one reading because two of the four are unusual.

```console runnable
$ psql -w -tAc "select nspname, coalesce(nspacl::text, 'null') from pg_namespace where nspname in ('pg_catalog', 'pg_toast', 'information_schema', 'public') order by 1"
information_schema|{learner=UC/learner,=U/learner}
pg_catalog|{learner=UC/learner,=U/learner}
pg_toast|null
public|{pg_database_owner=UC/pg_database_owner,=U/pg_database_owner}
```

`pg_catalog` and `information_schema` both grant usage to the pseudo-role that means everybody, which is why every role in this lesson has been able to query the catalogs. `pg_toast` has a null list, meaning nothing was granted and the default applies, and the default for a schema grants nothing to anybody, so only its owner and a superuser may reach into it. `public` grants usage to everybody and create to the role that owns it, which is the arrangement that changed in PostgreSQL 15 and is a section of its own later on.

The prefix is reserved, and the server says so rather than letting you take a name a future version might want.

```console runnable
$ psql -w -c "create schema pg_mine"
ERROR:  unacceptable schema name "pg_mine"
DETAIL:  The prefix "pg_" is reserved for system schemas.
```

That refusal is the same shape as the one the first lesson in this module produced for a role named `pg_something`. Both exist so that a major version can add a system schema or a predefined role without colliding with yours.

One more thing about `public`, which is that its owner is not an ordinary role.

```console runnable
$ psql -w -tAc "select nspowner::regrole::text from pg_namespace where nspname = 'public'"
pg_database_owner
```

`pg_database_owner` is the predefined role from the first lesson in this module whose membership is implicit and resolves to whoever owns the current database. A schema owned by it belongs to whoever ends up owning the copy, which is how a template database can ship a `public` schema that each new database inherits correctly.

And the last thing to say about where a schema lives is that it lives inside one database and reaches no further.

```console runnable
$ psql -w -c "create database other"
CREATE DATABASE
```

```console runnable
$ psql -w -c "select count(*) from other.public.t"
ERROR:  cross-database references are not implemented: "other.public.t"
LINE 1: select count(*) from other.public.t
                             ^
```

Three parts in a name is accepted by the grammar and refused by the server. A schema is a namespace inside a database, not a way to reach across databases, and a query may only see the database its session connected to. Remember that refusal, because the MySQL section near the end of this lesson runs the same query and gets an answer.

## The path itself

The setting is one string and the default is two entries.

```console runnable
$ psql -w -c "show search_path"
   search_path   
-----------------
 "$user", public
(1 row)
```

The second entry is an ordinary schema name. The first is not a schema name at all but a placeholder the server replaces with the name of the session's current role, and it is the mechanism the whole schema-per-tenant arrangement is built on.

There are three functions worth having in front of you, because the string and the list the server actually uses are not the same thing.

```console runnable
$ psql -w -U tenant_a -tAc "select current_schema(), current_schemas(false)::text, current_schemas(true)::text"
tenant_a|{tenant_a,public}|{pg_catalog,tenant_a,public}
```

Read as `tenant_a` connecting. `current_schema()` is the first usable entry, and is where an unqualified `CREATE TABLE` will land. `current_schemas(false)` is the string expanded, with `$user` replaced by `tenant_a` because a schema of that name exists and this role may use it. `current_schemas(true)` is the same list with the implicit entries included, and there is one at the front that nobody wrote down.

That leading `pg_catalog` has a section to itself later. For now, note that the path the server searches is longer than the path you set.

The same reading for a role whose name does not match any schema is different, and the difference is the important one.

```console runnable
$ psql -w -U reporter -tAc "select coalesce(current_schema()::text, 'null'), current_schemas(false)::text, current_schemas(true)::text"
public|{public}|{pg_catalog,public}
```

`reporter` has no schema named after it, so the `$user` entry expanded to nothing and vanished. Not an error, not a warning, not a placeholder in the list. The expanded path is one entry long and `current_schema()` is `public`.

Create a schema with that name and watch it reappear, but not immediately.

```console runnable
$ psql -w -c "create schema reporter authorization appown"
CREATE SCHEMA
```

```console runnable
$ psql -w -U reporter -tAc "select coalesce(current_schema()::text, 'null'), current_schemas(false)::text"
public|{public}
```

Still one entry. The schema exists now, and `reporter` still cannot see it, because it was created owned by somebody else and `reporter` was granted nothing on it. A schema you have no usage on is not merely unreadable; for the purposes of the path it does not exist.

```console runnable
$ psql -w -c "grant usage on schema reporter to reporter"
GRANT
```

```console runnable
$ psql -w -U reporter -tAc "select current_schema(), current_schemas(false)::text"
reporter|{reporter,public}
```

Two entries. One grant of usage and the `$user` placeholder started resolving.

That is the rule for every entry in the path, not just `$user`, and it is the single most useful thing to know about this setting. An entry is kept if the schema exists and the current role has usage on it, and dropped silently otherwise. Nothing anywhere reports a dropped entry.

```console runnable
$ psql -w -c "drop schema reporter"
DROP SCHEMA
```

## Which one an unqualified name finds

Both tenant schemas hold a table called `orders`. A role with usage on both and select on both asks for `orders` with nothing in front of it.

```console runnable
$ psql -w -U reporter -tAc "select count(*) from orders"
ERROR:  relation "orders" does not exist
LINE 1: select count(*) from orders
                             ^
```

Neither, because `reporter` has no schema of its own and the default path reaches only `public`, and `public` holds no such table. The message is `relation does not exist`, which is the message a missing table gives, and it is worth being clear that this is not a privilege error. The table exists, the role may read it, and the name did not resolve.

Put one tenant schema in the path.

```console runnable
$ psql -w -U reporter -c "set search_path = tenant_a" -tAc "select current_schema(), count(*) from orders"
SET
tenant_a|3
```

Put the other one in instead.

```console runnable
$ psql -w -U reporter -c "set search_path = tenant_b" -tAc "select current_schema(), count(*) from orders"
SET
tenant_b|2
```

Same query text, same role, same privileges, different answer. That is the mechanism in two readings, and it is the reason schema-per-tenant is attractive, because an application's SQL can be written once and pointed at a tenant by a connection setting.

With both in the path, the first one wins.

```console runnable
$ psql -w -U reporter -c "set search_path = tenant_b, tenant_a" -tAc "select count(*) from orders"
SET
2
```

Two rows, from `tenant_b`, because `tenant_b` is first. Not an ambiguity error and not a union. The first schema in the path that holds a matching object answers, and the rest are not consulted.

The path has no effect at all on a name that carries its own schema.

```console runnable
$ psql -w -U reporter -tAc "select (select count(*) from tenant_a.orders) as qual_a, (select count(*) from tenant_b.orders) as qual_b"
3|2
```

Both, in one query, from a role whose path contains neither. A qualified name is resolved against the catalog and the search path is not involved.

Now the measurement that makes the rule concrete. The same path, set by a role that may use only one of the two schemas in it.

```console runnable
$ psql -w -U tenant_a -c "set search_path = tenant_b, tenant_a" -tAc "select count(*) from orders"
SET
3
```

Three rows, from `tenant_a`, although `tenant_b` is written first. The expanded path says why.

```console runnable
$ psql -w -U tenant_a -c "set search_path = tenant_b, tenant_a" -tAc "select current_schemas(false)::text"
SET
{tenant_a}
```

One entry. `tenant_b` was dropped because this role has no usage on it.

```console runnable
$ psql -w -c "select has_schema_privilege('tenant_a', 'tenant_b', 'usage') as a_may_use_b"
 a_may_use_b 
-------------
 f
(1 row)
```

So an unusable schema in the path behaves exactly as if you had not typed it. There is no error to catch and no log line to find, and the query silently reads the next schema that matches. If two schemas in your path hold a table of the same name, which one a role reads depends on which of them that role may use, and the answer can differ per role for the same path string.

## Where an unqualified CREATE TABLE lands

Reading uses the whole path. Creating uses one schema, and the rule for picking it is nearly but not quite the same.

```console runnable
$ psql -w -U appown -c "set search_path = nosuch, common" -c "create table landed1 (a int)" -tAc "select relnamespace::regnamespace::text from pg_class where relname = 'landed1'"
SET
CREATE TABLE
common
```

The first entry names a schema that does not exist, so the table landed in the second. A non-existent entry is skipped, exactly as it is for reading.

```console runnable
$ psql -w -U appown -c "set search_path = tenant_a, common" -c "create table landed2 (a int)" -tAc "select relnamespace::regnamespace::text from pg_class where relname = 'landed2'"
SET
CREATE TABLE
common
```

The first entry names a schema that does exist, and the table still landed in the second, because `appown` has no usage on `tenant_a` and an unusable schema is invisible for creating as it is for reading.

So far the two rules look identical. Here is where they part.

```console runnable
$ psql -w -U appown -c "set search_path = public, common" -c "create table landed3 (a int)"
SET
ERROR:  permission denied for schema public
LINE 1: create table landed3 (a int)
                     ^
```

`appown` does have usage on `public`, because `public` grants usage to everybody. So `public` is visible, it is the first visible entry, it is chosen as the creation target, and then the statement fails because usage is not create. The server does not move on to the next entry and try there.

That is the rule worth carrying. For creating, the server picks the first schema in the path it can see, and then insists on create privilege in that one schema. A path of `public, myschema` on a modern cluster therefore cannot create anything, although `myschema` is right there and the role owns it.

And if nothing in the path is visible at all, there is a message for that.

```console runnable
$ psql -w -U appown -c "set search_path = nosuch" -c "create table landed4 (a int)"
SET
ERROR:  no schema has been selected to create in
LINE 1: create table landed4 (a int)
                     ^
```

Not `permission denied` and not `schema does not exist`, but a complaint that there is nowhere to put it. That is the message to recognise when a migration that works on your machine fails on a cluster where the role's path was set differently.

With create granted, the first visible entry is used as advertised.

```console runnable
$ psql -w -c "grant create on schema common to tenant_a"
GRANT
```

```console runnable
$ psql -w -U tenant_a -c "set search_path = common, tenant_a" -c "create table landed5 (a int)" -tAc "select relnamespace::regnamespace::text from pg_class where relname = 'landed5'"
SET
CREATE TABLE
common
```

## A schema per tenant, and the query that does not change

Everything so far has been one session at a time setting its own path. The arrangement an application uses sets it per role, once, and never mentions it again.

```console runnable
$ psql -w -c 'alter role tenant_a set search_path = "$user", common'
ALTER ROLE
```

```console runnable
$ psql -w -c 'alter role tenant_b set search_path = "$user", common'
ALTER ROLE
```

Two statements, and each tenant role now starts every session with its own schema first and the shared schema second. Nothing was granted and nothing was changed about any table.

```console runnable
$ psql -w -U tenant_a -tAc "select current_user, current_schema(), current_schemas(false)::text"
tenant_a|tenant_a|{tenant_a,common}
```

```console runnable
$ psql -w -U tenant_b -tAc "select current_user, current_schema(), current_schemas(false)::text"
tenant_b|tenant_b|{tenant_b,common}
```

Each role's `$user` resolved to its own schema. The paths are different strings only because the role is different; the statement that set them was the same text for both, which is the point, since a new tenant is one `CREATE ROLE`, one `CREATE SCHEMA`, and one copy of that `ALTER ROLE`.

The payoff is a query with no schema in it that is correct for every tenant.

```console runnable
$ psql -w -U tenant_a -tAc "select count(*), sum(amount) from orders"
3|150.00
```

```console runnable
$ psql -w -U tenant_b -tAc "select count(*), sum(amount) from orders"
2|29.50
```

Three rows and one hundred and fifty for one, two rows and twenty-nine fifty for the other, from the same seventeen characters of SQL. An application connecting as the tenant role needs to know nothing about schemas at all.

The shared schema is second in the path and does the job the shared schema exists for.

```console runnable
$ psql -w -U tenant_a -tAc "select code, pct from rates order by 1"
red|0.05
std|0.20
```

`rates` resolved to `common.rates` for both tenants, because neither tenant schema holds a table of that name and the second entry in the path does. So one unqualified name reaches the tenant's own data and another reaches the shared data, and which is which is decided by where the table happens to be.

That composes, which is the pleasant part.

```console runnable
$ psql -w -U tenant_b -tAc "select item, amount * (select pct from rates where code = 'std') as tax from orders order by 1"
cable|1.5000
hub|4.4000
```

One query, one schema name nowhere in it, reading the tenant's own rows and the shared rate together.

It is also the trap in miniature. If somebody later creates a table called `rates` inside `tenant_b`, that query starts reading it instead, for that tenant only, silently, and the only evidence is the numbers being wrong. A shared table reached through a path is a shared table that any tenant can shadow.

## The five places the path can be set

The setting is an ordinary configuration parameter, so it can be set everywhere a parameter can be set, and the places overlap. They are, from least specific to most, the server's configuration file, the database, the role, the role in one database, and the session. The last one includes anything the client sends at connection time.

Set two of them at once, deliberately in conflict.

```console runnable
$ psql -w -c "alter role reporter set search_path = tenant_a, common"
ALTER ROLE
```

```console runnable
$ psql -w -c "alter database shop set search_path = common, public"
ALTER DATABASE
```

The role says one thing and the database says another.

```console runnable
$ psql -w -U reporter -tAc "select current_schema()"
tenant_a
```

The role wins. More specific beats less specific, and a role setting beats a database setting for every database.

A role with no setting of its own takes the database's.

```console runnable
$ psql -w -U newcomer -tAc "select current_schema(), current_schemas(false)::text"
public|{public}
```

The database says `common, public` and `newcomer` has no usage on `common`, so that entry was dropped and the expanded path is one entry long. The silent-drop rule applies to a value set by an administrator exactly as it applies to one typed into a session.

Both of those settings are rows in one catalog, which is the place to look when a role's path is not what the configuration file says.

```console runnable
$ psql -w -c "select coalesce(d.datname, 'all databases') as db, coalesce(r.rolname, 'all roles') as role, s.setconfig::text from pg_db_role_setting s left join pg_database d on d.oid = s.setdatabase left join pg_roles r on r.oid = s.setrole order by 1, 2"
      db       |   role    |             setconfig             
---------------+-----------+-----------------------------------
 all databases | reporter  | {"search_path=tenant_a, common"}
 all databases | tenant_a  | {"search_path=\"$user\", common"}
 all databases | tenant_b  | {"search_path=\"$user\", common"}
 shop          | all roles | {"search_path=common, public"}
(4 rows)
```

Four rows. A null database column means every database and prints here as `all databases`, and a null role column means every role. The tenant rows hold the `$user` placeholder stored verbatim, with the quotes escaped because the value is a string inside an array of strings, and the server expands it per session rather than at the time the statement ran.

The fourth combination is more specific than either.

```console runnable
$ psql -w -c "alter role reporter in database shop set search_path = tenant_b"
ALTER ROLE
```

```console runnable
$ psql -w -U reporter -tAc "select current_schema()"
tenant_b
```

Which is the right level for an application that is one role connecting to several databases with different layouts in each.

And the client can override all of them.

```console runnable
$ psql -w "dbname=shop user=reporter options=-csearch_path=tenant_a" -tAc "select current_schema()"
tenant_a
```

A parameter in the connection string, which the server applies after everything else. This is the form worth knowing about for a connection pool, because it means the path is a property of the connection rather than of the role, and two pooled connections as the same role can sit on different paths.

```console runnable
$ psql -w -c "alter role reporter in database shop reset search_path" -c "alter database shop reset search_path" -c "alter role reporter reset search_path"
ALTER ROLE
ALTER DATABASE
ALTER ROLE
```

The order to remember is that the session beats the role in a database, which beats the role, which beats the database, which beats the configuration file. And every one of those values is expanded with the silent-drop rule at session start, so a path that is correct on paper can be short in practice.

## What the path is not

Here is the section the lesson exists for.

`reporter` has usage on both tenant schemas and select on both tables. Set its path to one tenant and ask for the other by name.

```console runnable
$ psql -w -U reporter -c "set search_path = tenant_a" -tAc "select count(*) from tenant_b.orders"
SET
2
```

Two rows. The path said `tenant_a` and the query read `tenant_b` and nothing stopped it, because the path is a default for unqualified names and not a restriction on qualified ones. There is no setting of `search_path` that prevents a role from reading something it has privileges on. If your tenant separation is a path, it is not a separation; it is a convention about typing.

The boundary is the privilege, and there are two of them stacked. Take the first one away.

```console runnable
$ psql -w -U tenant_b -c "revoke usage on schema tenant_b from reporter"
REVOKE
```

```console runnable
$ psql -w -U reporter -tAc "select count(*) from tenant_b.orders"
ERROR:  permission denied for schema tenant_b
LINE 1: select count(*) from tenant_b.orders
                             ^
```

`permission denied for schema tenant_b`, which is the refusal the previous lesson measured, and is the one that actually keeps tenants apart.

With usage gone, that schema also disappears from the path, which is the silent-drop rule doing its job on purpose this time.

```console runnable
$ psql -w -U reporter -c "set search_path = tenant_b" -tAc "select coalesce(current_schema()::text, 'null'), current_schemas(false)::text"
SET
null|{}
```

A null `current_schema()` and an empty expanded path. A role whose entire path is unusable has no current schema at all, and an unqualified `CREATE TABLE` in that state gives the `no schema has been selected` message from earlier.

```console runnable
$ psql -w -U tenant_b -c "grant usage on schema tenant_b to reporter"
GRANT
```

Take the second privilege away instead and the refusal changes to name the table.

```console runnable
$ psql -w -U tenant_b -c "revoke select on tenant_b.orders from reporter"
REVOKE
```

```console runnable
$ psql -w -U reporter -tAc "select count(*) from tenant_b.orders"
ERROR:  permission denied for table orders
```

```console runnable
$ psql -w -U tenant_b -c "grant select on tenant_b.orders to reporter"
GRANT
```

Two privileges, two refusals, and the message tells you which of the two to grant. Usage on the schema is permission to resolve names inside it. Select on the table is permission to read it. A role needs both, and a tenant is separated from another tenant exactly to the extent that it holds neither.

## And what the catalogs leak anyway

So usage is the boundary for data. It is not the boundary for the names of things, and that is worth measuring carefully, because a schema-per-tenant design is often chosen in the belief that one tenant cannot learn anything about another.

`newcomer` has been granted nothing anywhere. It can log in, and that is all.

```console runnable
$ psql -w -U newcomer -tAc "select count(*) from pg_namespace"
7
```

Every schema in the database, counted by a role that may use none of them except the two that grant usage to everybody.

```console runnable
$ psql -w -U newcomer -tAc "select relnamespace::regnamespace::text, relname from pg_class where relname = 'orders' order by 1"
tenant_a|orders
tenant_b|orders
```

Both tenant tables, by name, with the schema they are in.

```console runnable
$ psql -w -U newcomer -tAc "select count(*) from pg_tables where schemaname like 'tenant%'"
2
```

The same answer through the convenience view.

And the columns, which is the part that surprises people.

```console runnable
$ psql -w -U newcomer -tAc "select a.attname, format_type(a.atttypid, a.atttypmod) from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'tenant_b' and c.relname = 'orders' and a.attnum > 0 order by a.attnum"
id|integer
item|text
amount|numeric(10,2)
```

Every column name and every type of a table this role cannot read, in a plain join of three catalogs. Nothing in that query is privileged.

psql's own listing, from the backslash commands the module on [[psql-in-depth]] is about, is built the same way and so it shows the same thing.

```console runnable
$ psql -w -U newcomer -c "\dt tenant_b.*"
            List of tables
  Schema  |  Name  | Type  |  Owner   
----------+--------+-------+----------
 tenant_b | orders | table | tenant_b
(1 row)
```

A table listed for a role that is refused the moment it asks for a row of it.

```console runnable
$ psql -w -U newcomer -c "select * from tenant_b.orders"
ERROR:  permission denied for schema tenant_b
LINE 1: select * from tenant_b.orders
                      ^
```

So the rule is that the Postgres catalogs are readable by every role that can connect, and they describe every object in the database. A role with no privileges can enumerate your schemas, your tables, your columns, your types, your constraints, your indexes and your function signatures. What it cannot do is read a single row.

The SQL standard views are different, and the difference is deliberate.

```console runnable
$ psql -w -U newcomer -tAc "select count(*) from information_schema.tables where table_name = 'orders'"
0
```

Zero, where `pg_class` gave two. The standard requires `information_schema` to show only what the current role has some privilege on, and the Postgres implementation does that with a filter in the view definition.

```console runnable
$ psql -w -U newcomer -tAc "select schema_name from information_schema.schemata order by 1"
information_schema
pg_catalog
public
```

Three schemas where the catalog gave seven.

So you have two interfaces onto the same information and they answer different questions. `pg_class` and its relatives answer what exists. `information_schema` answers what this role may touch. If you want to know whether a role can see a table, ask the standard views; if you want to know whether a table exists, ask the catalogs. And if you are relying on a tenant not learning another tenant's table names, neither of them is going to help you, because the first one tells them.

There is one small exception, and it is a type cast rather than a privilege check.

```console runnable
$ psql -w -U newcomer -tAc "select attname from pg_attribute where attrelid = 'tenant_b.orders'::regclass and attnum > 0"
ERROR:  permission denied for schema tenant_b
LINE 1: select attname from pg_attribute where attrelid = 'tenant_b....
                                                          ^
```

The `regclass` cast resolves a written name to an object and that resolution needs usage on the schema, so a query that mentions `tenant_b.orders` as text is refused where the same information reached by joining on object identifiers is not. It is a narrow distinction and not a protection, since the join form works.

The honest summary is that schema-per-tenant in Postgres separates data and does not separate metadata. If your tenants must not learn each other's table names, you need separate databases, and the price of separate databases is the refusal from the end of the lab section, which is that no query can join across them.

## pg_catalog is searched first whether you name it or not

The implicit entry at the front of `current_schemas(true)` is not decoration.

Create a function in a tenant schema with the same name as a built-in one.

```console runnable
$ psql -w -U tenant_a -c "create function tenant_a.now() returns text language sql as 'select 42::text'"
CREATE FUNCTION
```

```console runnable
$ psql -w -U tenant_a -c "set search_path = tenant_a, common" -tAc "select pg_typeof(now())::text"
SET
timestamp with time zone
```

The built-in won. `tenant_a` is first in the written path and the function it holds was not chosen.

```console runnable
$ psql -w -U tenant_a -c "set search_path = tenant_a, common" -tAc "select current_schemas(true)::text"
SET
{pg_catalog,tenant_a,common}
```

Because the real path has `pg_catalog` in front of it. Unless you name `pg_catalog` yourself, the server puts it first, which means no schema in your path can shadow a built-in function, operator, type or table.

Name it yourself and the implicit entry is gone.

```console runnable
$ psql -w -U tenant_a -c "set search_path = tenant_a, pg_catalog" -tAc "select now()"
SET
42
```

```console runnable
$ psql -w -U tenant_a -c "set search_path = tenant_a, pg_catalog" -tAc "select current_schemas(true)::text"
SET
{tenant_a,pg_catalog}
```

```console runnable
$ psql -w -U tenant_a -c "set search_path = tenant_a, pg_catalog" -tAc "select pg_typeof(now())::text"
SET
text
```

Now the user-defined function wins and the expression has a different type. That is the only way to shadow a built-in name, and the reason it is possible at all is that some extensions genuinely need to replace a built-in operator.

For everything else this is a safety property to be glad of rather than a feature to use. A path of `myschema, pg_catalog` is a path on which somebody with create privilege in `myschema` decides what `now()` means for every session that uses it.

## And so is the temporary schema

There is a second implicit entry and it appears only once a session has created a temporary object.

```console runnable
$ psql -w -U tenant_a -c "create temp table orders (z int)" -c "insert into orders values (9)" -tAc "select replace(current_schemas(true)::text, pg_my_temp_schema()::regnamespace::text, 'pg_temp_N')"
CREATE TABLE
INSERT 0 1
{pg_temp_N,pg_catalog,tenant_a,common}
```

`pg_temp_N` at the very front, ahead of `pg_catalog`, where the number is the backend's own and is different in every session. A temporary table is created in that schema, and because the schema is searched first, it shadows a permanent table of the same name.

```console runnable
$ psql -w -U tenant_a -c "create temp table orders (z int)" -c "insert into orders values (9)" -tAc "select count(*) from orders"
CREATE TABLE
INSERT 0 1
1
```

One row, from the temporary table, in a session whose path starts with a schema holding three.

```console runnable
$ psql -w -U tenant_a -c "create temp table orders (z int)" -c "insert into orders values (9)" -tAc "select count(*) from tenant_a.orders"
CREATE TABLE
INSERT 0 1
3
```

Three, by the qualified name, in the same session. The permanent table is untouched and perfectly reachable; only the unqualified name changed meaning.

The schema goes away with the session.

```console runnable
$ psql -w -U tenant_a -tAc "select count(*) from orders"
3
```

```console runnable
$ psql -w -U tenant_a -tAc "select pg_my_temp_schema() = 0 as no_temp_schema_yet"
t
```

```console runnable
$ psql -w -U tenant_a -c "create temp table t (a int)" -tAc "select nspname like 'pg\_temp%' as named_pg_temp from pg_namespace where oid = pg_my_temp_schema()"
CREATE TABLE
t
```

The convention that follows from all of this is the one you will see in function definitions, which is to write `pg_temp` as the last entry of any path you pin. Named explicitly it is searched in the position you put it in rather than first, which is what you want for anything that must not have its names answered by whatever the caller happened to create.

## The function that reads a different table for each caller

Put the two halves of the lesson together and you get the hazard that `search_path` is actually famous for.

A function body written with unqualified names is stored as text. The names in it are resolved when the function runs, in the calling session, against the calling session's path. A function is therefore not a fixed piece of behaviour; it is a template that the caller finishes.

```console runnable
$ psql -w -c "set search_path = tenant_a" -c "create function common.tot() returns bigint language sql security definer as 'select count(*) from orders'"
SET
CREATE FUNCTION
```

The body counts rows in a table called `orders` with no schema in front of it. The function is owned by a superuser and marked `SECURITY DEFINER`, which the lesson on [[functions-and-procedures]] covers properly and which here means the body runs with the owner's privileges rather than the caller's.

```console runnable
$ psql -w -c "grant execute on function common.tot() to tenant_a, tenant_b"
GRANT
```

```console runnable
$ psql -w -U tenant_a -c "set search_path = tenant_a" -tAc "select common.tot()"
SET
3
```

```console runnable
$ psql -w -U tenant_b -c "set search_path = tenant_b" -tAc "select common.tot()"
SET
2
```

```console runnable
$ psql -w -U tenant_b -c "set search_path = tenant_a" -tAc "select common.tot()"
SET
3
```

The same function, called three times, giving three answers determined entirely by the caller's `search_path`. The third reading is the one to stare at, because `tenant_b` called a function it was granted and read `tenant_a`'s data, with no privilege on `tenant_a` of its own, because the function runs as its owner and the owner is a superuser.

So a `SECURITY DEFINER` function with an unqualified name in it does not do one thing. It does whatever the caller's path points it at, with the owner's privileges. That is the whole of the problem and it is why every piece of advice about such functions begins with pinning the path.

The function has no path of its own at the moment.

```console runnable
$ psql -w -tAc "select proname, prosecdef, coalesce(proconfig::text, 'null') from pg_proc where proname = 'tot'"
tot|t|null
```

`prosecdef` is true, which is the definer marking, and `proconfig` is null, which is the dangerous part. Give it one.

```console runnable
$ psql -w -c "alter function common.tot() set search_path = tenant_a, pg_temp"
ALTER FUNCTION
```

```console runnable
$ psql -w -tAc "select coalesce(proconfig::text, 'null') from pg_proc where proname = 'tot'"
{"search_path=tenant_a, pg_temp"}
```

`proconfig` is an array of settings applied for the duration of a call and restored afterwards, and it can hold anything that can be set per session, although in practice it holds this.

```console runnable
$ psql -w -U tenant_b -c "set search_path = tenant_b" -tAc "select common.tot()"
SET
3
```

Three, called by `tenant_b` with a path of `tenant_b`. The caller's path is now irrelevant, which is the entire point.

The rule is that any function marked `SECURITY DEFINER` gets a pinned `search_path`, ending in `pg_temp` so that the caller's temporary objects cannot answer its names either, or else gets fully qualified names in its body and no path at all. There is no third option that is safe, and a definer function without one of those two is a function whose behaviour is chosen by whoever calls it.

## Dropping, renaming, and giving one away

A schema will not drop while it holds anything.

```console runnable
$ psql -w -c "create schema scratch"
CREATE SCHEMA
```

```console runnable
$ psql -w -c "create table scratch.one (a int)"
CREATE TABLE
```

```console runnable
$ psql -w -c "drop schema scratch"
ERROR:  cannot drop schema scratch because other objects depend on it
DETAIL:  table scratch.one depends on schema scratch
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
```

The detail names the objects one line each, which on a real schema is how you find out what was in it. The cascade form is the usual answer and it says what it took.

```console runnable
$ psql -w -c "drop schema scratch cascade"
NOTICE:  drop cascades to table scratch.one
DROP SCHEMA
```

That `NOTICE` is the only record. A `DROP SCHEMA ... CASCADE` on a tenant schema removes every table, view, sequence, function and type in it, and the notice is the receipt.

Renaming is one statement and it is not as harmless as it looks.

```console runnable
$ psql -w -c "alter schema common rename to shared"
ALTER SCHEMA
```

```console runnable
$ psql -w -U tenant_a -tAc "select count(*) from rates"
ERROR:  relation "rates" does not exist
LINE 1: select count(*) from rates
                             ^
```

`rates` stopped resolving for every tenant, instantly, because their paths name a schema that no longer exists under that name, and the silent-drop rule removed it.

```console runnable
$ psql -w -U tenant_a -tAc "select current_schemas(false)::text"
{tenant_a}
```

One entry where there were two, with nothing anywhere reporting a problem until a query asked for a name that used to be found. A schema rename is a change to every path that mentions it, and those paths are stored in a different catalog that the rename does not touch.

```console runnable
$ psql -w -c "alter schema shared rename to common"
ALTER SCHEMA
```

Ownership transfers the same way an object's does, with the same statement shape the previous lesson measured.

```console runnable
$ psql -w -c "alter schema tenant_b owner to appown" -tAc "select nspname, nspowner::regrole::text from pg_namespace where nspname = 'tenant_b'"
ALTER SCHEMA
tenant_b|appown
```

```console runnable
$ psql -w -c "alter schema tenant_b owner to tenant_b"
ALTER SCHEMA
```

Which is the statement to run when a tenant schema has to be handed to a different owning role, and is one of the two things that has to happen before the old role can be dropped at all.

## The same job in MySQL

MySQL has the word and not the concept. A schema in MySQL is a database, exactly and literally, and the two words are interchangeable in its grammar.

```console runnable
$ mysql -e "show databases"
Database
information_schema
learner
mysql
performance_schema
sb_t1
sb_t2
sys
```

Two schemas created by the lab, listed by the statement that lists databases, because `CREATE SCHEMA` and `CREATE DATABASE` are the same statement with two spellings.

```console runnable
$ mysql -e "select catalog_name, schema_name, default_character_set_name from information_schema.schemata where schema_name like 'sb\_%'"
CATALOG_NAME	SCHEMA_NAME	DEFAULT_CHARACTER_SET_NAME
def	sb_t1	utf8mb4
def	sb_t2	utf8mb4
```

The standard view has the standard name and the standard columns, with a catalog column that is always the same literal because MySQL has no level above a database.

And there is no level below one either.

```console runnable
$ mysql -e "create schema sb_t1.sub"
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near '.sub' at line 1
```

A syntax error, not a privilege error. There is no namespace inside a MySQL database, so a table name has exactly two parts and a schema-per-tenant arrangement is a database-per-tenant arrangement whether you call it that or not.

What stands in for `search_path` is one name rather than a list.

```console runnable
$ mysql sb_t1 -e "select database()"
database()
sb_t1
```

```console runnable
$ mysql sb_t1 -e "select count(*) from orders"
count(*)
3
```

The default database is a property of the connection, set by the client at connect time or by a `USE` statement, and it is a single name. There is no list, no ordering, no placeholder for the current account, and therefore none of the resolution questions the first half of this lesson was about. An unqualified name means a table in the default database or it means nothing.

The flip side is the one Postgres refused.

```console runnable
$ mysql sb_t1 -e "select count(*) from sb_t2.orders"
count(*)
2
```

```console runnable
$ mysql sb_t1 -e "select a.item as t1_item, b.item as t2_item from orders a join sb_t2.orders b on a.id = b.id"
t1_item	t2_item
desk	cable
lamp	hub
```

A join across two databases in one query, which the cross-database refusal from the lab section says Postgres cannot do at all. So the two engines trade exactly: Postgres has a namespace inside the database and no way out of the database, and MySQL has no namespace inside the database and no wall around it either.

That matters for the boundary, because what Postgres achieves with usage on a schema, MySQL achieves with a database-level grant, which is the second of the three grant tables from the previous lesson.

```console runnable
$ mysql -e "grant select on sb_t1.* to sbacct@localhost"
```

```console runnable
$ mysql -e "show grants for sbacct@localhost"
Grants for sbacct@localhost
GRANT USAGE ON *.* TO `sbacct`@`localhost`
GRANT SELECT ON `sb_t1`.* TO `sbacct`@`localhost`
```

One grant, on one database, with the wildcard meaning every table in it including every table added later, which is the arrangement the previous lesson showed has no snapshot form and no default-privileges machinery because it needs neither.

```console runnable
$ MYSQL_PWD=labpass mysql -h localhost -u sbacct sb_t1 -e "select database(), count(*) from orders"
database()	count(*)
sb_t1	3
```

```console runnable
$ MYSQL_PWD=labpass mysql -h localhost -u sbacct sb_t1 -e "select count(*) from sb_t2.orders"
ERROR 1142 (42000) at line 1: SELECT command denied to user 'sbacct'@'localhost' for table 'orders'
```

Three rows from the granted database and a refusal naming the table in the other, by an account that reached it with a two-part name in a single query. The privilege is what stopped it, exactly as usage is what stops a Postgres role, and the cross-database join from two readings ago works only for an account that holds a privilege on both sides.

And then the part where MySQL is better than Postgres, which is the metadata.

```console runnable
$ MYSQL_PWD=labpass mysql -h localhost -u sbacct -e "show databases"
Database
information_schema
performance_schema
sb_t1
```

Three databases listed where the administrator saw seven. MySQL filters this listing by privilege.

```console runnable
$ MYSQL_PWD=labpass mysql -h localhost -u sbacct sb_t1 -e "select table_schema, table_name from information_schema.tables where table_name = 'orders'"
TABLE_SCHEMA	TABLE_NAME
sb_t1	orders
```

```console runnable
$ MYSQL_PWD=labpass mysql -h localhost -u sbacct sb_t1 -e "select count(*) as leaked_columns from information_schema.columns where table_schema = 'sb_t2'"
leaked_columns
0
```

One row where a Postgres role with nothing granted saw every table in the database, and zero columns where the same role read every column name and type out of `pg_attribute`. MySQL's `information_schema` is privilege-filtered throughout, and there is no unfiltered catalog underneath it that an account can go to instead.

So on the question this lesson keeps returning to, which is whether a tenant can learn about another tenant, database-per-tenant in MySQL gives an answer that schema-per-tenant in Postgres does not. The Postgres equivalent is database-per-tenant too, and it costs the cross-database join. There is no arrangement in either engine that hides metadata and allows a join across the boundary, because those are the same wall seen from two sides.

## And in SQLite

SQLite has schemas, they have names, and each one is a separate file.

```console runnable
$ sqlite3 /home/learner/lab/sb/lite/main.db "pragma database_list;"
0|main|/home/learner/lab/sb/lite/main.db
```

One row for the file that was opened, under the name `main`. That name is fixed, and there are two other reserved ones, `temp` for the temporary schema and `sqlite_schema` relatives inside each.

A second file is attached by name at runtime.

```console runnable
$ sqlite3 /home/learner/lab/sb/lite/main.db "attach '/home/learner/lab/sb/lite/t2.db' as t2;" "pragma database_list;"
0|main|/home/learner/lab/sb/lite/main.db
2|t2|/home/learner/lab/sb/lite/t2.db
```

Two rows, and the sequence numbers skip one because the slot between them belongs to `temp`. The second file is now a schema in this connection and nothing was written to either file to record that.

Name resolution across them is the same idea as a search path, with the order fixed rather than configurable.

```console runnable
$ sqlite3 /home/learner/lab/sb/lite/main.db "attach '/home/learner/lab/sb/lite/t2.db' as t2;" "select count(*) from orders;" "select count(*) from t2.orders;" "select count(*) from extra;"
2
1
1
```

Three readings. The first is `main.orders`, found because `main` is searched before attached schemas. The second is the qualified name. The third is a table that exists only in the attached file, found unqualified, because an unqualified name that is not in `temp` or `main` is looked for in each attached schema in attach order.

So SQLite does search more than one schema for an unqualified name, and the order is temp, then main, then attached files in the order they were attached. What it does not have is a way to change that order.

A join across two files is one query.

```console runnable
$ sqlite3 /home/learner/lab/sb/lite/main.db "attach '/home/learner/lab/sb/lite/t2.db' as t2;" "select a.item, b.item from orders a join t2.orders b on a.id = b.id;"
desk|cable
```

Which is the MySQL answer rather than the Postgres one, and for the same reason, since both files are open in one connection and there is nothing to cross.

The temporary schema shadows, exactly as it does in Postgres.

```console runnable
$ sqlite3 /home/learner/lab/sb/lite/main.db "attach '/home/learner/lab/sb/lite/t2.db' as t2;" "create temp table orders (z int);" "insert into orders values (9);" "select count(*) from orders;" "select count(*) from main.orders;"
1
2
```

One row from the temporary table and two from `main.orders`, in one connection, from the same five characters.

The listing pragma shows everything in every attached schema.

```console runnable
$ sqlite3 /home/learner/lab/sb/lite/main.db "attach '/home/learner/lab/sb/lite/t2.db' as t2;" "select schema, name from pragma_table_list where name not like 'sqlite_%' order by schema, name;"
main|orders
t2|extra
t2|orders
```

Which is the Postgres catalog answer rather than the MySQL one, because there are no privileges here to filter by. There is no account, nothing is granted, and a connection that can open the files can read everything in them.

An attached file is not a read-only window either.

```console runnable
$ sqlite3 /home/learner/lab/sb/lite/main.db "attach '/home/learner/lab/sb/lite/t2.db' as t2;" "create table t2.added (a int);" "select count(*) from t2.added;" "drop table t2.added;"
0
```

A table created in the attached file by a connection that opened a different one.

```console runnable
$ sqlite3 /home/learner/lab/sb/lite/main.db "attach '/home/learner/lab/sb/lite/t2.db' as t2;" "detach t2;" "select count(*) from t2.orders;"
Error: in prepare, no such table: t2.orders
```

And detaching takes the name away, which is the whole lifetime of a SQLite schema. It exists for one connection, for as long as that connection wants it.

What all of that adds up to is that a SQLite schema is the one case in this lesson where the name and the boundary are the same thing, because the schema is a file and the privileges on a file are its mode.

```console runnable
$ stat -c '%a %U %n' /home/learner/lab/sb/lite/main.db /home/learner/lab/sb/lite/t2.db
644 learner /home/learner/lab/sb/lite/main.db
644 learner /home/learner/lab/sb/lite/t2.db
```

Two files, one mode each, which is the entire access control story from the first lesson in this module. A tenant that must not read another tenant's data gets its own file in a directory it can reach and the other cannot, and the enforcement is the operating system's rather than SQLite's. The cost is that a query spanning two tenants needs a process that can open both files, and the benefit is that there is no search path to get wrong, no usage to forget and no catalog to leak, because there is nothing in the process that knows the two files are related.

## What to remember

A schema is a namespace inside one database, and a name with three parts in it is refused rather than reaching another database.

`search_path` decides what an unqualified name means and decides nothing else; a qualified name ignores it completely, so a path is never a boundary.

An entry in the path is dropped silently if the schema does not exist or the current role has no usage on it, which means the same path string can resolve differently for two roles and nothing reports the difference.

The expanded path is longer than the string you set, because `pg_catalog` is prepended unless you name it yourself and a temporary schema is prepended ahead of that once the session creates one.

Reading consults every usable entry in order and the first match wins; creating picks the first visible entry and then insists on create privilege in that one schema, so a path beginning with `public` cannot create anything on a modern cluster.

The `$user` placeholder plus one schema per tenant is the whole schema-per-tenant mechanism, and it lets one unqualified query be correct for every tenant.

The boundary between tenants is usage on the schema and a privilege on the table, two refusals that name which of the two is missing.

Schema-per-tenant separates data and does not separate metadata, because every role that can connect can read every schema, table, column and type name out of the Postgres catalogs; `information_schema` filters by privilege and the catalogs underneath it do not.

A `SECURITY DEFINER` function with an unqualified name in its body reads whatever the caller's path points at, with the owner's privileges, until it is given a pinned `search_path` ending in `pg_temp`.

A schema rename silently empties every path that named it, because those paths live in a different catalog that the rename does not touch.

A path set on a role beats one set on the database, a path set on a role in one database beats both, and anything the client sends at connection time beats all of them.

In MySQL a schema is a database, there is no level below it and no search path, a two-part name crosses freely in one query, and the boundary is a database-level grant.

MySQL filters its `information_schema` by privilege and has no unfiltered catalog underneath, so database-per-tenant there hides metadata that schema-per-tenant in Postgres does not.

In SQLite a schema is an attached file, resolution order is temp then main then attach order and cannot be changed, a join across files is ordinary, and the only boundary is the mode of the file.

```quiz
id: sb-q1
question: A session's search_path names a schema that exists but the current role has no USAGE on it. What happens?
options:
  - text: The entry is dropped from the expanded path with no error, so unqualified names are looked for in the remaining entries
    correct: true
    explain: An entry survives expansion only if the schema exists and the current role may use it, and a dropped entry is reported nowhere, so the same path string can resolve differently for two roles.
  - text: The session fails to start and the client is told which schema is unusable
    why: Setting the path never checks anything; the value is stored as text and expanded per session.
  - text: The entry stays in the path and a query that resolves to it gives permission denied
    why: It does not stay; current_schemas shows a shorter list, and a name that would have matched there resolves to the next schema instead.
  - text: The entry is kept and USAGE is granted implicitly because it was named in the path
    why: Nothing about the path grants anything; privileges only change through GRANT.
```

```quiz
id: sb-q2
question: A role has USAGE and SELECT on two tenant schemas, and its search_path is set to the first one only. What stops it reading the second tenant's table?
options:
  - text: Nothing, because a qualified name ignores the search_path entirely
    correct: true
    explain: The path is a default for names with no schema in front of them, so a two-part name is resolved against the catalog directly and the privileges are the only thing in the way.
  - text: The path, because a name outside it cannot be resolved
    why: That is only true for unqualified names; writing the schema in front of the table bypasses the path in one step.
  - text: The path, as long as the setting was made by an administrator rather than by the session
    why: Where the value came from changes nothing about how it is used; a role setting and a session setting are the same parameter.
  - text: Nothing, but the read is recorded in the server log as a path violation
    why: There is no such thing as a path violation and nothing is logged, because nothing was violated.
```

```quiz
id: sb-q3
question: A role owns the schema `app` and its search_path is `public, app`. It runs CREATE TABLE with no schema in the name. What happens?
options:
  - text: The statement fails with permission denied for schema public, because public is the first visible entry and the role has only USAGE on it
    correct: true
    explain: For creating, the server picks the first entry in the path it can see and then requires CREATE in that one schema; it does not move on to the next entry when the privilege is missing.
  - text: The table is created in `app`, because that is the first schema the role may create in
    why: The search for a creation target stops at the first visible schema, not the first usable one.
  - text: The table is created in `public`, because PUBLIC holds CREATE on it by default
    why: Since PostgreSQL 15 the public schema grants only USAGE to everybody; CREATE belongs to the database owner.
  - text: The statement fails with no schema has been selected to create in
    why: That message appears only when no entry in the path is visible at all, and public is visible here.
```

```quiz
id: sb-q4
question: What does `current_schemas(true)` show that `current_schemas(false)` does not?
options:
  - text: The implicitly searched schemas, which are pg_catalog at the front and, once the session has created a temporary object, its temporary schema ahead of that
    correct: true
    explain: Both implicit entries are prepended by the server rather than written in the setting, which is why no schema in your path can shadow a built-in name and why a temporary table shadows a permanent one.
  - text: The schemas the current role has USAGE on but has not named in the path
    why: Expansion never adds a schema because of a privilege; both forms show only entries the path produced plus the implicit ones.
  - text: The entries that were dropped because the role cannot use them
    why: Dropped entries appear in neither form; nothing reports them.
  - text: The same list with the schemas written as fully qualified object identifiers
    why: Both return an array of schema names; the argument controls which schemas are listed, not how they are spelled.
```

```quiz
id: sb-q5
question: search_path is set in postgresql.conf, on the database, on the role, on the role in that database, and by the client in the connection string. Which value does the session get?
options:
  - text: The one from the connection string, because the session level is applied last and beats every stored setting
    correct: true
    explain: The order from weakest to strongest is the configuration file, the database, the role, the role in one database, and then anything set for the session, which includes a parameter sent at connect time.
  - text: The one on the role, because a setting attached to a role always wins
    why: A role setting beats the database and the file, and is itself beaten by a role-in-database setting and by the session.
  - text: The one on the database, because the database is the object the session connected to
    why: The database setting is the weakest of the stored ones; it applies only when nothing more specific exists.
  - text: The entries from all five are concatenated in that order
    why: These settings replace one another; only one value is in force, which is why two ALTER DEFAULT style accumulations do not happen here either.
```

```quiz
id: sb-q6
question: A role can log in to a database and has been granted nothing anywhere in it. What can it learn about a tenant schema it has no USAGE on?
options:
  - text: Every schema, table, column and type name, out of the Postgres catalogs, and not one row of data
    correct: true
    explain: pg_namespace, pg_class and pg_attribute are readable by every role that can connect and describe every object in the database, so schema-per-tenant separates data and does not separate metadata.
  - text: Nothing, because the catalogs show only objects the current role has a privilege on
    why: That is true of information_schema, which filters by privilege, and false of the catalogs it is built over.
  - text: Only the names of the schemas, since table and column names live in per-schema catalogs
    why: There are no per-schema catalogs; pg_class and pg_attribute hold every relation and every column in the database in one table each.
  - text: Everything including the rows, because catalog access implies data access
    why: Reading a row needs USAGE on the schema and a privilege on the table; the catalogs describe the table without giving access to it.
```

```quiz
id: sb-q7
question: A SECURITY DEFINER function owned by a superuser counts rows in a table named with no schema in front of it, and has no proconfig. What does it count?
options:
  - text: Whatever table the calling session's search_path resolves that name to, read with the owner's privileges
    correct: true
    explain: The body is stored as text and its names are resolved in the calling session, so the caller chooses the table and the owner supplies the privileges, which is why such a function needs a pinned search_path ending in pg_temp or fully qualified names.
  - text: The table that the path resolved to when the function was created, because the body is resolved once
    why: Creation only parses the body to check it; resolution happens per session at execution time.
  - text: The table in the owner's own schema, because a definer function runs with the owner's search_path as well as its privileges
    why: SECURITY DEFINER changes the privileges in force and nothing else; the path is the caller's unless the function pins one.
  - text: Nothing, because an unqualified name in a function body is rejected at creation
    why: It is accepted whenever it resolves at creation time, and a function created that way is the shape of the problem.
```

```quiz
id: sb-q8
question: A schema is renamed, and several roles have search_path settings that name it by its old name. What happens to those roles?
options:
  - text: The entry is silently dropped from their expanded paths, so unqualified names that used to resolve there stop resolving with no warning anywhere
    correct: true
    explain: Those settings are rows in pg_db_role_setting holding text, and a rename does not touch them, so the next session expands a path with one fewer entry and a query fails with relation does not exist.
  - text: The settings are rewritten to the new name, because the server tracks the dependency
    why: There is no dependency between a stored parameter value and the object it names; the value is text.
  - text: Those roles cannot start a session until the setting is corrected
    why: An unusable or missing entry never prevents a session from starting; it is dropped during expansion.
  - text: Nothing, because a path entry is matched by object identifier rather than by name
    why: Entries are names, which is also why a placeholder like the current role's name can appear in one.
```

```quiz
id: sb-q9
question: What is a schema in MySQL?
options:
  - text: A database, exactly; CREATE SCHEMA and CREATE DATABASE are the same statement, there is no namespace below it, and a two-part name reaches another one in the same query
    correct: true
    explain: MySQL has two name levels rather than three, so database-per-tenant is the only arrangement available, the boundary is a database-level grant, and a join across two of them is ordinary SQL where Postgres refuses a three-part name outright.
  - text: A namespace inside a database, as in Postgres, with USE taking the place of search_path
    why: There is no level between the server and the database; a name like database.schema.table is a syntax error.
  - text: A view over the information_schema tables for one application
    why: information_schema is itself one of the databases listed by SHOW DATABASES; it describes schemas rather than defining them.
  - text: A database, but one that cannot be reached from a query running in another database
    why: A qualified two-part name crosses freely, subject only to privileges, which is the trade against Postgres having no way out of a database at all.
```

```task
id: sb-path
title: One query, two tenants
folder: /home/learner/lab/sb-path
timeout: 300
setup: |
  d=/home/learner/lab/sb-path
  mkdir -p "$d"
  rm -f "$d"/*.txt
goal: |
  Build a cluster on port 6016 with a shared schema and two tenant schemas, each tenant schema owned by a role of the same name and holding a table called `orders` with a different number of rows, and give each tenant role a search_path of the current-role placeholder followed by the shared schema. Write four files:

  1. `paths.txt` -- one line per tenant role with its name, its current schema and its expanded path, separated by pipes
  2. `counts.txt` -- one line per tenant role with the row count an unqualified SELECT from `orders` returns
  3. `dropped.txt` -- the expanded path and the unqualified row count for the first tenant in a session whose path names the second tenant first, separated by a pipe
  4. `created.txt` -- the schema an unqualified CREATE TABLE lands in for a session whose path is a non-existent schema followed by the shared one
hints:
  - 'The placeholder for the current role has to survive the shell, so put the whole statement in single quotes.'
  - 'A schema is created owned by somebody else with an authorization clause, and the role named has to exist first.'
  - 'A path entry naming a schema the role cannot use is dropped during expansion, which is what the third file measures.'
  - 'The creating session needs CREATE on the shared schema, and the first entry of its path has to be a name that does not exist at all.'
solution: |
  cd /home/learner/lab/sb-path
  rm -f paths.txt counts.txt dropped.txt created.txt p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "port = 6016" "unix_socket_directories = '/home/learner/lab/sb-path'" >> p/postgresql.conf
  pg_ctl -D p -l p.log start
  export PGHOST=/home/learner/lab/sb-path
  export PGPORT=6016
  export PGDATABASE=postgres
  timeout 90 sh -c 'until psql -w -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -q -c "create role appown login"
  psql -w -q -c "create role tenant_a login"
  psql -w -q -c "create role tenant_b login"
  psql -w -q -c "create schema common authorization appown"
  psql -w -q -c "create schema tenant_a authorization tenant_a"
  psql -w -q -c "create schema tenant_b authorization tenant_b"
  psql -w -q -c "grant usage, create on schema common to tenant_a, tenant_b"
  psql -w -q -U tenant_a -c "create table tenant_a.orders (id int primary key, item text)"
  psql -w -q -U tenant_a -c "insert into tenant_a.orders values (1, 'desk'), (2, 'lamp'), (3, 'chair')"
  psql -w -q -U tenant_b -c "create table tenant_b.orders (id int primary key, item text)"
  psql -w -q -U tenant_b -c "insert into tenant_b.orders values (1, 'cable'), (2, 'hub')"
  psql -w -q -c 'alter role tenant_a set search_path = "$user", common'
  psql -w -q -c 'alter role tenant_b set search_path = "$user", common'
  psql -w -q -A -t -U tenant_a -c "select current_user, current_schema(), current_schemas(false)::text" > paths.txt
  psql -w -q -A -t -U tenant_b -c "select current_user, current_schema(), current_schemas(false)::text" >> paths.txt
  psql -w -q -A -t -U tenant_a -c "select count(*) from orders" > counts.txt
  psql -w -q -A -t -U tenant_b -c "select count(*) from orders" >> counts.txt
  psql -w -q -A -t -U tenant_a -c "set search_path = tenant_b, tenant_a" -c "select current_schemas(false)::text, count(*) from orders" > dropped.txt
  psql -w -q -A -t -U tenant_a -c "set search_path = nosuch, common" -c "create table landed (a int)" -c "select relnamespace::regnamespace::text from pg_class where relname = 'landed'" > created.txt
  pg_ctl -D p -m fast stop
checks:
  - name: "a path each, and a placeholder resolved"
    run: cd /home/learner/lab/sb-path && test -s paths.txt && cat paths.txt
    expect: |
      tenant_a|tenant_a|{tenant_a,common}
      tenant_b|tenant_b|{tenant_b,common}
  - name: "the same query, two answers"
    run: cd /home/learner/lab/sb-path && test -s counts.txt && cat counts.txt
    expect: |
      3
      2
  - name: "the entry that was not there"
    run: cd /home/learner/lab/sb-path && test -s dropped.txt && cat dropped.txt
    expect: |
      {tenant_a}|3
  - name: "where it landed"
    run: cd /home/learner/lab/sb-path && test -s created.txt && cat created.txt
    expect: |
      common
```

```task
id: sb-not-a-boundary
title: What the path does not stop
folder: /home/learner/lab/sb-nb
timeout: 300
setup: |
  d=/home/learner/lab/sb-nb
  mkdir -p "$d"
  rm -f "$d"/*.txt
goal: |
  Build a cluster on port 6017 with two tenant schemas each holding a table called `orders`, a reporting role granted USAGE on both schemas and SELECT on both tables, and a role granted nothing at all. Write four files:

  1. `qualified.txt` -- both row counts read by the reporting role in one query, in a session whose path names only the first tenant, separated by a pipe
  2. `refused.txt` -- the part of the refusal the same role gets for the second tenant's table once USAGE on that schema is revoked
  3. `leak.txt` -- one line per table called `orders` with its schema and its name, read by the role that was granted nothing
  4. `filtered.txt` -- the number of tables called `orders` the same role finds through the SQL standard view
hints:
  - 'Two scalar subqueries in one SELECT give both counts on one line.'
  - 'The refusal names the schema rather than the table, and the message is on standard error.'
  - 'The catalog of relations is readable by every role that can connect, and the schema is a column of it that casts to a name.'
  - 'The standard view filters by privilege, which is the whole point of the fourth file.'
solution: |
  cd /home/learner/lab/sb-nb
  rm -f qualified.txt refused.txt leak.txt filtered.txt p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "port = 6017" "unix_socket_directories = '/home/learner/lab/sb-nb'" >> p/postgresql.conf
  pg_ctl -D p -l p.log start
  export PGHOST=/home/learner/lab/sb-nb
  export PGPORT=6017
  export PGDATABASE=postgres
  timeout 90 sh -c 'until psql -w -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -q -c "create role tenant_a login"
  psql -w -q -c "create role tenant_b login"
  psql -w -q -c "create role reporter login"
  psql -w -q -c "create role newcomer login"
  psql -w -q -c "create schema tenant_a authorization tenant_a"
  psql -w -q -c "create schema tenant_b authorization tenant_b"
  psql -w -q -U tenant_a -c "create table tenant_a.orders (id int primary key, item text)"
  psql -w -q -U tenant_a -c "insert into tenant_a.orders values (1, 'desk'), (2, 'lamp'), (3, 'chair')"
  psql -w -q -U tenant_b -c "create table tenant_b.orders (id int primary key, item text)"
  psql -w -q -U tenant_b -c "insert into tenant_b.orders values (1, 'cable'), (2, 'hub')"
  psql -w -q -U tenant_a -c "grant usage on schema tenant_a to reporter"
  psql -w -q -U tenant_a -c "grant select on tenant_a.orders to reporter"
  psql -w -q -U tenant_b -c "grant usage on schema tenant_b to reporter"
  psql -w -q -U tenant_b -c "grant select on tenant_b.orders to reporter"
  psql -w -q -A -t -U reporter -c "set search_path = tenant_a" -c "select (select count(*) from tenant_a.orders), (select count(*) from tenant_b.orders)" > qualified.txt
  psql -w -q -U tenant_b -c "revoke usage on schema tenant_b from reporter"
  psql -w -A -t -U reporter -c "select count(*) from tenant_b.orders" 2>&1 | grep -o 'permission denied for schema tenant_b' > refused.txt
  psql -w -q -A -t -U newcomer -c "select relnamespace::regnamespace::text, relname from pg_class where relname = 'orders' order by 1" > leak.txt
  psql -w -q -A -t -U newcomer -c "select count(*) from information_schema.tables where table_name = 'orders'" > filtered.txt
  pg_ctl -D p -m fast stop
checks:
  - name: "both tenants, from a path naming one"
    run: cd /home/learner/lab/sb-nb && test -s qualified.txt && cat qualified.txt
    expect: |
      3|2
  - name: "the privilege that is the boundary"
    run: cd /home/learner/lab/sb-nb && test -s refused.txt && cat refused.txt
    expect: |
      permission denied for schema tenant_b
  - name: "what a role with nothing still reads"
    run: cd /home/learner/lab/sb-nb && test -s leak.txt && cat leak.txt
    expect: |
      tenant_a|orders
      tenant_b|orders
  - name: "and what the standard view says instead"
    run: cd /home/learner/lab/sb-nb && test -s filtered.txt && cat filtered.txt
    expect: |
      0
```

```task
id: sb-definer
title: A function the caller finishes
folder: /home/learner/lab/sb-def
timeout: 300
setup: |
  d=/home/learner/lab/sb-def
  mkdir -p "$d"
  rm -f "$d"/*.txt
  mysql -e "drop database if exists sbd_t1"
  mysql -e "drop database if exists sbd_t2"
  mysql -e "drop user if exists sbdacct@localhost"
  mysql -e "create schema sbd_t1"
  mysql -e "create schema sbd_t2"
  mysql sbd_t1 -e "create table orders (id int primary key, item varchar(20))"
  mysql sbd_t1 -e "insert into orders values (1, 'desk'), (2, 'lamp'), (3, 'chair')"
  mysql sbd_t2 -e "create table orders (id int primary key, item varchar(20))"
  mysql sbd_t2 -e "insert into orders values (1, 'cable'), (2, 'hub')"
  mysql -e "create user sbdacct@localhost identified by 'labpass'"
  mysql -e "grant select on sbd_t1.* to sbdacct@localhost"
goal: |
  Build a cluster on port 6018 with two tenant schemas each holding a table called `orders`, and a SECURITY DEFINER function in a shared schema whose body counts rows in a table named with no schema in front of it. Then pin the function's search_path. The MySQL databases `sbd_t1` and `sbd_t2` and the account `sbdacct@localhost`, which has been granted SELECT on the first of them only, are already set up. Write four files:

  1. `before.txt` -- one line per tenant role with what the same function returns when that role calls it with its own schema in the path
  2. `config.txt` -- the function's name, whether it is a definer function and its stored settings, separated by pipes, after the path has been pinned to the first tenant schema followed by the temporary schema
  3. `after.txt` -- what the function returns for the second tenant role, with its own schema in the path, once the path is pinned
  4. `mysql.txt` -- the row count the MySQL account reads in the database it was granted, then the part of the refusal it gets for the table in the other one
hints:
  - 'A function body with an unqualified name has to resolve when the function is created, so set the path in the same psql invocation that creates it.'
  - 'Create the function as the superuser so that a caller with no privileges on the table still reads it.'
  - 'The stored settings live in a column of the function catalog that is null until something is pinned.'
  - 'The MySQL refusal names the table rather than the database, and the client writes it to standard error.'
solution: |
  cd /home/learner/lab/sb-def
  rm -f before.txt config.txt after.txt mysql.txt p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "port = 6018" "unix_socket_directories = '/home/learner/lab/sb-def'" >> p/postgresql.conf
  pg_ctl -D p -l p.log start
  export PGHOST=/home/learner/lab/sb-def
  export PGPORT=6018
  export PGDATABASE=postgres
  timeout 90 sh -c 'until psql -w -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -q -c "create role tenant_a login"
  psql -w -q -c "create role tenant_b login"
  psql -w -q -c "create schema tenant_a authorization tenant_a"
  psql -w -q -c "create schema tenant_b authorization tenant_b"
  psql -w -q -c "create schema common"
  psql -w -q -c "grant usage on schema common to tenant_a, tenant_b"
  psql -w -q -U tenant_a -c "create table tenant_a.orders (id int primary key, item text)"
  psql -w -q -U tenant_a -c "insert into tenant_a.orders values (1, 'desk'), (2, 'lamp'), (3, 'chair')"
  psql -w -q -U tenant_b -c "create table tenant_b.orders (id int primary key, item text)"
  psql -w -q -U tenant_b -c "insert into tenant_b.orders values (1, 'cable'), (2, 'hub')"
  psql -w -q -c "set search_path = tenant_a" -c "create function common.tot() returns bigint language sql security definer as 'select count(*) from orders'"
  psql -w -q -c "grant execute on function common.tot() to tenant_a, tenant_b"
  psql -w -q -A -t -U tenant_a -c "set search_path = tenant_a" -c "select common.tot()" > before.txt
  psql -w -q -A -t -U tenant_b -c "set search_path = tenant_b" -c "select common.tot()" >> before.txt
  psql -w -q -c "alter function common.tot() set search_path = tenant_a, pg_temp"
  psql -w -q -A -t -c "select proname, prosecdef, proconfig::text from pg_proc where proname = 'tot'" > config.txt
  psql -w -q -A -t -U tenant_b -c "set search_path = tenant_b" -c "select common.tot()" > after.txt
  MYSQL_PWD=labpass mysql -N -B -h localhost -u sbdacct sbd_t1 -e "select count(*) from orders" > mysql.txt
  MYSQL_PWD=labpass mysql -N -B -h localhost -u sbdacct sbd_t1 -e "select count(*) from sbd_t2.orders" 2>&1 | grep -o "SELECT command denied to user 'sbdacct'@'localhost' for table 'orders'" >> mysql.txt
  pg_ctl -D p -m fast stop
checks:
  - name: "one function, two answers"
    run: cd /home/learner/lab/sb-def && test -s before.txt && cat before.txt
    expect: |
      3
      2
  - name: "what was pinned"
    run: cd /home/learner/lab/sb-def && test -s config.txt && cat config.txt
    expect: |
      tot|t|{"search_path=tenant_a, pg_temp"}
  - name: "the caller stops choosing"
    run: cd /home/learner/lab/sb-def && test -s after.txt && cat after.txt
    expect: |
      3
  - name: "the boundary MySQL uses instead"
    run: cd /home/learner/lab/sb-def && test -s mysql.txt && cat mysql.txt
    expect: |
      3
      SELECT command denied to user 'sbdacct'@'localhost' for table 'orders'
```
