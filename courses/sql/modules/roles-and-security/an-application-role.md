---
id: an-application-role
title: An application role
summary: Build the role an application connects as by adding only what a refusal asks for, then prove what it still cannot do.
minutes: 60
objectives:
  - Separate the role that owns objects from the role an application connects as, and say why one is not the other
  - Add privileges one at a time, driven by the refusal each missing one produces
  - Name what an application role must never hold, and read the catalog that proves it holds none of it
  - Keep a role working across a migration with default privileges, and know which role the default is attached to
  - Read a whole-schema privilege matrix for one role without connecting as it
  - Set read-only, timeout and connection-limit properties on a role, and say which of them is a boundary
---

The previous six lessons of this module each took one mechanism apart. This one puts them together, because an application role is not a feature with a statement of its own, it is an arrangement built out of all of them: a role that can log in, a database it may connect to, a schema it may resolve names in, a set of privileges on the tables its queries name, and nothing else.

The method here is the one worth keeping. Start with a role that has been granted nothing, run the application's statements, and let each refusal tell you what to add. Nothing gets granted because it seems reasonable, and nothing gets granted because somebody once copied a line out of a tutorial. By the end there is a list of statements, every one of which exists because a measurement demanded it, and a second list of things that were never granted, which is the half of the arrangement that actually keeps the application inside its boundary.

The other thing this lesson is about is the split between two roles. An application has a role that creates and alters tables, which runs during a deploy and is the subject of the module on [[migrations]], and a role that runs queries, which is connected continuously. Those are different jobs with different risks and they want different privileges. Collapsing them into one role, which is what a connection string copied from a migration tool does, hands every statement the application will ever run the right to drop the table it is reading.

## The lab

One cluster on port 5988, a database called `shop`, and a schema called `app` inside it owned by a role that is not a superuser. Four roles can log in, none of them with anything granted yet.

```console runnable
$ psql -c "select rolname, rolcanlogin, rolsuper, rolcreatedb, rolcreaterole, rolconnlimit from pg_roles where rolname in ('mig', 'app', 'rep', 'other') order by rolname"
 rolname | rolcanlogin | rolsuper | rolcreatedb | rolcreaterole | rolconnlimit 
---------+-------------+----------+-------------+---------------+--------------
 app     | t           | f        | f           | f             |           -1
 mig     | t           | f        | f           | f             |           -1
 other   | t           | f        | f           | f             |           -1
 rep     | t           | f        | f           | f             |           -1
(4 rows)
```

Four ordinary roles. None of them is a superuser, none may create a database or a role, and the connection limit of minus one is the default, meaning no limit. The attributes are the cluster-wide powers from the first lesson of this module, and an application role wants none of them.

The schema is the interesting part, because it already belongs to somebody.

```console runnable
$ psql -c "select nspname as schema, nspowner::regrole as owner, nspacl from pg_namespace where nspname = 'app'"
 schema | owner |    nspacl    
--------+-------+--------------
 app    | mig   | {mig=UC/mig}
(1 row)
```

The schema is owned by `mig`, which is the migration role, and the access control list says that `mig` has usage and create on it and nobody else has anything. That list was written by the `authorization` clause on the create statement, not by a grant, and it is the whole of the arrangement so far.

```console runnable
$ psql -c "select relname, relkind, relowner::regrole as owner, relacl from pg_class where relnamespace = 'app'::regnamespace and relkind in ('r', 'S', 'v') order by relname"
    relname    | relkind | owner | relacl 
---------------+---------+-------+--------
 item_list     | v       | mig   | 
 items         | r       | mig   | 
 items_id_seq  | S       | mig   | 
 orders        | r       | mig   | 
 orders_id_seq | S       | mig   | 
(5 rows)
```

Five objects, all owned by `mig`: two tables, two sequences and a view. Every access control list is empty, which as the second lesson of this module established means null, which means nothing has been granted and the owner has everything.

The two sequences are worth noticing now because they behave differently later. One belongs to a column declared `serial` and one belongs to a column declared as an identity column, and the application role will need a privilege on the first and none at all on the second.

```console runnable
$ psql -tAc "select count(*) from pg_class where relowner = 'app'::regrole or relowner = 'rep'::regrole"
0
```

Zero. Neither of the two roles that are going to be given access owns anything, and that is the property to keep. An application role that owns nothing cannot alter or drop anything, whatever privileges it holds, because those statements are checked against ownership rather than against a privilege, which is the subject of the third lesson of this module.

```console runnable
$ psql -tAc "select count(*) from pg_auth_members where member = 'app'::regrole"
0
```

And it is a member of nothing, so there is no second place its privileges could be coming from. Everything it can do from here will be something written on an object, which means the catalogs in this lesson are the complete answer rather than half of it.

## The role with nothing

```console runnable
$ psql -U app -tAc "select current_user, current_database()"
app|shop
```

It connects. Nothing was granted to it and it reached the database anyway, which is the first thing about a fresh cluster worth knowing and is a default rather than a decision.

```console runnable
$ psql -U app -c "select count(*) from app.items" 2>&1
ERROR:  permission denied for schema app
LINE 1: select count(*) from app.items
                             ^
```

And that is as far as it gets. The refusal names the schema, not the table, which is the two-privilege rule from the second lesson of this module: reaching a table inside a schema needs usage on the schema and a privilege on the table, and the message tells you which of the two is missing.

```console runnable
$ psql -tAc "select has_schema_privilege('app', 'app', 'usage') as usage, has_database_privilege('app', 'shop', 'connect') as connect"
f|t
```

False and true. No usage on the schema, and connect on the database that nobody granted. Those two functions answer for any role without connecting as it, and they are the pair to reach for when somebody reports that an application cannot see a table.

## Who may connect at all

The default that let the application role in is the one to remove first, because it applies to every role in the cluster including the ones somebody will create next year.

```console runnable
$ psql -c "revoke connect on database shop from public"
REVOKE
```

```console runnable
$ psql -tAc "select datacl from pg_database where datname = 'shop'"
{=T/learner,learner=CTc/learner}
```

The list exists now because the server had to write one out in order to record the absence. The entry with nothing before the equals sign is the grant to everybody, and it holds `T` for temporary tables and has lost its `c`.

```console runnable
$ psql -U other -tAc "select 1" 2>&1
psql: error: connection to server on socket "/home/learner/lab/ar8/.s.PGSQL.5988" failed: FATAL:  permission denied for database "shop"
DETAIL:  User does not have CONNECT privilege.
```

That is the fourth role, which was never meant to reach this database, being told so. The refusal has a detail line naming the privilege, which the server is willing to spell out here because a connection refused for want of connect tells an attacker only that the database exists, and they had to know that in order to name it.

```console runnable
$ psql -c "grant connect on database shop to mig, app, rep"
GRANT
```

```console runnable
$ psql -tAc "select datacl from pg_database where datname = 'shop'"
{=T/learner,learner=CTc/learner,mig=c/learner,app=c/learner,rep=c/learner}
```

Three roles now hold connect explicitly, each recorded with the grantor, and everybody else holds nothing.

```console runnable
$ psql -U app -tAc "select current_user"
app
```

The application role is back. That is the first statement of the arrangement: revoke connect from everybody, grant it to the roles that are supposed to be there. It is one line and it is the difference between a database any role in the cluster may open a connection to and a database with a list.

## Adding only what a refusal asks for

From here the method is mechanical. Run the statement the application runs, read the refusal, grant exactly what it named, run it again.

```console runnable
$ psql -c "grant usage on schema app to app"
GRANT
```

```console runnable
$ psql -U app -c "select count(*) from app.items" 2>&1
ERROR:  permission denied for table items
```

The message changed from naming the schema to naming the table, which means the first privilege landed. Usage on a schema is permission to resolve names inside it and nothing more.

```console runnable
$ psql -c "grant select on app.items to app"
GRANT
```

```console runnable
$ psql -U app -tAc "select count(*) from app.items"
3
```

Three rows. That is the application's first query working, and the arrangement so far is two grants.

```console runnable
$ psql -U app -c "insert into app.items (sku, price) values ('d-4', 7.00)" 2>&1
ERROR:  permission denied for table items
```

Insert is a separate privilege from select and was not granted, so the refusal names the table again. Nothing about holding select implies anything about writing.

```console runnable
$ psql -c "grant insert on app.items to app"
GRANT
```

```console runnable
$ psql -U app -c "insert into app.items (sku, price) values ('d-4', 7.00)" 2>&1
ERROR:  permission denied for sequence items_id_seq
```

And this is the one that surprises people. Insert was granted, the statement was run again, and the refusal now names a sequence. The table's key column is declared `serial`, which means a separate sequence object exists and the default for the column is a call into it, so an insert touches two objects and needs a privilege on both.

```console runnable
$ psql -c "grant usage on sequence app.items_id_seq to app"
GRANT
```

```console runnable
$ psql -U app -c "insert into app.items (sku, price) values ('d-4', 7.00)"
INSERT 0 1
```

One row. The privilege on a sequence is usage, which is what the next-value function needs, and a role that may insert into a table with a generated key needs it on every sequence that table draws from.

```console runnable
$ psql -c "grant select, insert on app.orders to app"
GRANT
```

```console runnable
$ psql -U app -c "insert into app.orders (item_id, qty) values (3, 2)"
INSERT 0 1
```

The second table took one grant and no sequence privilege at all, and its key filled in correctly.

```console runnable
$ psql -tAc "select count(*) from information_schema.usage_privileges where grantee = 'app' and object_name = 'orders_id_seq'"
0
```

Zero usage privileges on that table's sequence, and the insert worked anyway. The difference is the declaration: a `serial` column owns a sequence the role has to be granted usage on, and an identity column owns a sequence the server reaches through the column definition, which is not a privilege-checked path. Which means a schema written with identity columns needs no sequence grants and a schema written with `serial` needs one per table, and the two look identical in a column listing.

```console runnable
$ psql -c "grant update, delete on app.items, app.orders to app"
GRANT
```

```console runnable
$ psql -U app -c "update app.items set price = 8.00 where sku = 'd-4'"
UPDATE 1
```

```console runnable
$ psql -U app -c "delete from app.orders where qty = 2"
DELETE 1
```

The other two writing privileges, granted together, and the two statements that use them. That is the whole of what this application does to its tables, and it took six grants to get here.

## A view and a function are not the same thing

Both are objects in the schema, both wrap a query over a table, and the privileges they need are not alike at all. This is worth measuring because the difference decides whether a view can be used to give an application a narrowed look at a table it may not read.

```console runnable
$ psql -U app -c "select count(*) from app.item_list" 2>&1
ERROR:  permission denied for view item_list
```

A view has its own privileges and the refusal names the view. So far it behaves like a table.

```console runnable
$ psql -c "grant select on app.item_list to app"
GRANT
```

```console runnable
$ psql -U app -tAc "select count(*) from app.item_list"
4
```

Four rows through the view. Now take the privilege on the table underneath it away and ask again.

```console runnable
$ psql -c "revoke select on app.items from app"
REVOKE
```

```console runnable
$ psql -U app -tAc "select count(*) from app.item_list"
4
```

Still four. The view works for a role that holds nothing on the table it reads, because a Postgres view's base tables are checked against the view's owner rather than against the caller. That is the mechanism the previous lessons kept pointing at from the MySQL side, and in Postgres it is the default rather than an option: a view is a way to hand out a subset of a table without granting the table.

```console runnable
$ psql -U app -c "select count(*) from app.items" 2>&1
ERROR:  permission denied for table items
```

And the table itself is still refused, which is the point. The application can see the two columns the view selects and cannot see the price column at all.

Now the function, which reads the same table.

```console runnable
$ psql -tAc "select proacl is null as default_acl from pg_proc where pronamespace = 'app'::regnamespace"
t
```

Its access control list is null, which as the third lesson of this module established means the default applies, and the default for a function is execute to everybody. So the application role may call it without anything being granted.

```console runnable
$ psql -U app -c "select app.stock_value()" 2>&1
ERROR:  permission denied for table items
CONTEXT:  SQL function "stock_value" statement 1
```

But calling it is not the same as it working. The refusal names the table, with a context line saying which function's statement produced it. A SQL function is not a view: its body runs with the caller's privileges, so a role that may execute it still needs every privilege the body uses.

```console runnable
$ psql -c "grant select on app.items to app"
GRANT
```

```console runnable
$ psql -U app -c "select app.stock_value()"
 stock_value 
-------------
       55.50
(1 row)
```

With select back on the table the function returns its number. The rule to carry is that a view carries its owner's privileges into its body and a plain function does not, so narrowing access with a view needs one grant and narrowing access with a function needs the function to be marked security definer, which is the hazard the fourth lesson of this module measured at length.

## What it must not have

Everything so far was granted because a refusal asked for it. This section is the other list, and it is the one worth checking on a real cluster, because each of these is a statement the application will never run deliberately and could run by accident.

```console runnable
$ psql -U app -c "create table app.scratch (id int)" 2>&1
ERROR:  permission denied for schema app
LINE 1: create table app.scratch (id int)
                     ^
```

It cannot create a table in the schema. Usage was granted and create was not, and those are two separate privileges on a schema.

```console runnable
$ psql -U app -c "truncate app.orders" 2>&1
ERROR:  permission denied for table orders
```

It cannot empty the table. Truncate is its own privilege, deliberately not included in the four that were granted, and it is the one that matters most because a truncate takes every row and a policy or a filter cannot stop it.

```console runnable
$ psql -U app -c "alter table app.items add column note text" 2>&1
ERROR:  must be owner of table items
```

```console runnable
$ psql -U app -c "drop table app.orders" 2>&1
ERROR:  must be owner of table orders
```

It cannot alter or drop the table, and these two refusals have a different shape from the others. They do not say permission denied, they say ownership, because alter and drop are checked against ownership rather than against a privilege and there is no privilege that grants them. This is why the arrangement starts by having a different role own the tables: an application role that owns nothing cannot reach these statements at all, whatever is granted to it.

```console runnable
$ psql -tAc "select nspacl from pg_namespace where nspname = 'public'"
{pg_database_owner=UC/pg_database_owner,=U/pg_database_owner}
```

```console runnable
$ psql -U app -c "create table public.scratch (id int)" 2>&1
ERROR:  permission denied for schema public
LINE 1: create table public.scratch (id int)
                     ^
```

The public schema grants usage to everybody and create only to its owner, which has been the behaviour since version 15, so the application role cannot create a table there either. On a cluster older than that, or one where somebody restored the old grant, it could, and the table it created would be owned by the application role.

```console runnable
$ psql -U app -c "create database other_db" 2>&1
ERROR:  permission denied to create database
```

And it cannot create a database, which is one of the cluster-wide attributes from the first lesson of this module and was false in the very first reading of this lesson.

## The one grant that undoes all of it

There is a single statement that takes the arrangement apart, and it is the statement somebody reaches for when a migration fails with a permission error.

```console runnable
$ psql -c "grant all on schema app to app"
GRANT
```

```console runnable
$ psql -tAc "select nspacl from pg_namespace where nspname = 'app'"
{mig=UC/mig,app=UC/mig}
```

The word for all of them expanded into usage and create, which is what `all` means on a schema. Two letters where there was one.

```console runnable
$ psql -U app -c "create table app.scratch (id int)"
CREATE TABLE
```

```console runnable
$ psql -c "select relname, relowner::regrole as owner from pg_class where relowner = 'app'::regrole"
 relname | owner 
---------+-------
 scratch | app
(1 row)
```

The application role created a table and owns it. Which means it can now alter that table, drop it, truncate it, change who may read it, and do all of that without holding a single privilege, because those statements are checked against ownership.

```console runnable
$ psql -U app -c "drop table app.scratch"
DROP TABLE
```

```console runnable
$ psql -c "revoke create on schema app from app"
REVOKE
```

```console runnable
$ psql -tAc "select nspacl from pg_namespace where nspname = 'app'"
{mig=UC/mig,app=U/mig}
```

Back to usage alone. The reading to take from this is that `grant all on schema` is two privileges and only one of them is wanted, and that the moment an application role owns an object the third lesson of this module applies to it: ownership is not a privilege, there is no statement that revokes it, and the only way back is to change the owner.

## The table that arrives next Tuesday

The arrangement works and will keep working until the next deploy adds a table.

```console runnable
$ psql -U mig -c "create table app.items2 (id int)"
CREATE TABLE
```

```console runnable
$ psql -U app -c "select count(*) from app.items2" 2>&1
ERROR:  permission denied for table items2
```

The migration role created a table and the application role cannot read it. Nothing was broken and nothing was revoked: the grants that exist were made on the tables that existed, and this one did not. For a schema that gets a table every release this is the single most common cause of an application that worked yesterday.

```console runnable
$ psql -c "alter default privileges for role mig in schema app grant select, insert, update, delete on tables to app"
ALTER DEFAULT PRIVILEGES
```

```console runnable
$ psql -c "alter default privileges for role mig in schema app grant usage, select on sequences to app"
ALTER DEFAULT PRIVILEGES
```

```console runnable
$ psql -c "select defaclrole::regrole as creator, defaclnamespace::regnamespace as schema, defaclobjtype::text as kind, defaclacl from pg_default_acl order by 3"
 creator | schema | kind |   defaclacl    
---------+--------+------+----------------
 mig     | app    | S    | {app=rU/mig}
 mig     | app    | r    | {app=arwd/mig}
(2 rows)
```

Two rows, one for tables and one for sequences, and the column to stare at is the first one. The default is attached to the role that will create the object, not to the owner of the schema and not to the role that ran the statement. If the migrations run as `mig` then this row covers them, and a table somebody creates by hand as a different role arrives with nothing and no warning anywhere.

The sequence row is there because of the measurement earlier in the lesson: a `serial` column needs usage on its sequence, so a default that covers tables and not sequences produces an insert that fails on an object nobody granted anything on.

```console runnable
$ psql -U mig -c "create table app.items3 (id serial primary key, sku text)"
CREATE TABLE
```

```console runnable
$ psql -U app -tAc "select count(*) from app.items3"
0
```

```console runnable
$ psql -U app -c "insert into app.items3 (sku) values ('e-5')"
INSERT 0 1
```

A new table with a `serial` key, created by the migration role, readable and writable by the application role with nothing run in between. That is four statements for the whole arrangement: the two grants for what exists and the two defaults for what is coming.

## The audit

Three readings answer the question of what this role can do, and none of them needs a connection as the role.

```console runnable
$ psql -c "select table_name, privilege_type from information_schema.table_privileges where grantee = 'app' order by 1, 2"
 table_name | privilege_type 
------------+----------------
 item_list  | SELECT
 items      | DELETE
 items      | INSERT
 items      | SELECT
 items      | UPDATE
 items3     | DELETE
 items3     | INSERT
 items3     | SELECT
 items3     | UPDATE
 orders     | DELETE
 orders     | INSERT
 orders     | SELECT
 orders     | UPDATE
(13 rows)
```

The standard view, one row per table and privilege. Thirteen rows for four objects, and this is the reading to paste into a review, because it is the complete list of what was granted and it is in words rather than letters.

```console runnable
$ psql -c "select c.relname, has_table_privilege('app', c.oid, 'select') as sel, has_table_privilege('app', c.oid, 'insert') as ins, has_table_privilege('app', c.oid, 'update') as upd, has_table_privilege('app', c.oid, 'delete') as del, has_table_privilege('app', c.oid, 'truncate') as trunc from pg_class c where c.relnamespace = 'app'::regnamespace and c.relkind in ('r', 'v') order by 1"
  relname  | sel | ins | upd | del | trunc 
-----------+-----+-----+-----+-----+-------
 item_list | t   | f   | f   | f   | f
 items     | t   | t   | t   | t   | f
 items2    | f   | f   | f   | f   | f
 items3    | t   | t   | t   | t   | f
 orders    | t   | t   | t   | t   | f
(5 rows)
```

The same question as a matrix, one row per object and one column per privilege, which is easier to scan and has the property that it answers for objects nothing was granted on. The row for the table the migration created before the defaults existed is all false, and the truncate column is false everywhere, which is the thing to check.

```console runnable
$ psql -tAc "select count(*) as owns, (select count(*) from pg_class where relnamespace = 'app'::regnamespace and relkind = 'r' and has_table_privilege('app', oid, 'truncate')) as may_truncate, has_schema_privilege('app', 'app', 'create') as may_create from pg_class where relowner = 'app'::regrole"
0|0|f
```

And the three negatives in one row: the role owns nothing, may truncate nothing, and may not create in the schema. Those three numbers are the arrangement's invariant, and a query of the kind the module on [[monitoring]] is about, asserting them, will notice the day somebody grants `all` on the schema.

## A read-only role, and a seatbelt

A reporting role is the same arrangement with one fewer grant.

```console runnable
$ psql -c "grant usage on schema app to rep"
GRANT
```

```console runnable
$ psql -c "grant select on all tables in schema app to rep"
GRANT
```

```console runnable
$ psql -U rep -tAc "select count(*) from app.items"
4
```

Usage on the schema and select on everything that exists, which as the second lesson of this module established is a snapshot rather than a rule, so a reporting role needs its own default privileges row too.

```console runnable
$ psql -U rep -c "insert into app.items (sku, price) values ('f-6', 1.00)" 2>&1
ERROR:  permission denied for table items
```

It cannot write, and the refusal is the ordinary one naming the table. Now add the setting that looks like it does the same job.

```console runnable
$ psql -c "alter role rep set default_transaction_read_only = on"
ALTER ROLE
```

```console runnable
$ psql -U rep -c "insert into app.items (sku, price) values ('f-6', 1.00)" 2>&1
ERROR:  cannot execute INSERT in a read-only transaction
```

A different message for the same statement. The transaction is read only before the privilege is checked, so the read-only setting reports first. For a role that holds no writing privileges this changes nothing, but it is worth seeing because it is the message you will get and it says nothing about privileges.

The question is whether that setting is a boundary. Set it on the role that does hold writing privileges.

```console runnable
$ psql -c "alter role app set default_transaction_read_only = on"
ALTER ROLE
```

```console runnable
$ psql -U app -c "insert into app.items (sku, price) values ('f-6', 1.00)" 2>&1
ERROR:  cannot execute INSERT in a read-only transaction
```

```console runnable
$ psql -U app -c "set default_transaction_read_only = off" -c "insert into app.items (sku, price) values ('f-6', 1.00)"
SET
INSERT 0 1
```

And there is the answer. The role set the parameter back and the insert went through. The setting is a per-session default, the session may change it, and any role that can run a statement can run that one. So it is a seatbelt against an accident, which is a real thing to want on a reporting role, and it is not a boundary and must not be used in place of one.

```console runnable
$ psql -c "alter role app reset default_transaction_read_only"
ALTER ROLE
```

## Two properties of the role itself

The last two statements of the arrangement are not privileges at all, they are limits on the role, and they are the ones that keep a misbehaving application from taking the cluster with it.

```console runnable
$ psql -c "alter role app set statement_timeout = '100ms'"
ALTER ROLE
```

```console runnable
$ psql -U app -c "select pg_sleep(1)" 2>&1
ERROR:  canceling statement due to statement timeout
```

A statement that ran for longer than the role is allowed, cancelled by the server. A timeout set on the role applies to every session it opens, which is the right level for it, because the alternative is every connection in the pool of the module on [[from-application-code]] having to remember to set it.

```console runnable
$ psql -c "select setrole::regrole as role, setconfig from pg_db_role_setting order by 1"
 role |             setconfig              
------+------------------------------------
 app  | {statement_timeout=100ms}
 rep  | {default_transaction_read_only=on}
(2 rows)
```

The setting lives in the same catalog the search path settings of the fourth lesson of this module did, as a row per role and database combination, and that catalog is the place to look when a session has a timeout nobody can find in the configuration file.

```console runnable
$ psql -c "alter role app connection limit 2"
ALTER ROLE
```

```console runnable
$ psql -tAc "select rolconnlimit from pg_roles where rolname = 'app'"
2
```

```console runnable
$ psql -U app -c "select pg_sleep(30)" > /dev/null 2>&1 < /dev/null &
```

```console runnable
$ psql -U app -c "select pg_sleep(30)" > /dev/null 2>&1 < /dev/null &
```

```console runnable
$ until [ "$(psql -tAc "select count(*) from pg_stat_activity where usename = 'app'")" = "2" ]; do sleep 1; done
```

```console runnable
$ psql -U app -tAc "select 1" 2>&1
psql: error: connection to server on socket "/home/learner/lab/ar8/.s.PGSQL.5988" failed: FATAL:  too many connections for role "app"
```

Two sessions held open, and the third refused by name. The limit is per role rather than per database and it is counted across the whole cluster, which makes it the one setting that stops an application with a runaway connection pool from using every slot the cluster has and locking the administrator out. Set it a little above the pool's maximum, and the administrative role keeps its reserved slots whatever the application does.

```console runnable
$ pkill -x psql
```

## The same job in MySQL

The arrangement is the same arrangement and three things about it are different: there is no schema level to grant usage on, there is no sequence object to grant usage on, and the account name carries the host it may connect from, which the first lesson of this module established.

```console runnable
$ mysql learner -e "create user armig@localhost identified by 'labpass'"
```

```console runnable
$ mysql learner -e "create user arapp@localhost identified by 'labpass'"
```

Two accounts, one for migrations and one for the application, each a user part and a host part together.

```console runnable
$ mysql learner -t -e "show grants for arapp@localhost"
+-------------------------------------------+
| Grants for arapp@localhost                |
+-------------------------------------------+
| GRANT USAGE ON *.* TO `arapp`@`localhost` |
+-------------------------------------------+
```

One line, and the privilege in it is not a privilege. Usage on everything is how MySQL writes down that an account exists and may connect and may do nothing else, which is the equivalent of the Postgres role that holds connect and nothing more.

```console runnable
$ MYSQL_PWD=labpass mysql -h localhost -u arapp learner -NB -e "select count(*) from ar_items" 2>&1
ERROR 1044 (42000): Access denied for user 'arapp'@'localhost' to database 'learner'
```

And that refusal is worth reading carefully, because it names the database rather than the table. Naming a database on the command line is a `use` statement, and an account with no privilege at any level on that database is refused before the query is parsed. The Postgres equivalent is the connect privilege, and the MySQL version is implicit: an account with no privilege on a database cannot select it as the default one.

```console runnable
$ mysql learner -e "grant select, insert, update, delete on learner.ar_items to arapp@localhost"
```

```console runnable
$ MYSQL_PWD=labpass mysql -h localhost -u arapp learner -NB -e "select count(*) from ar_items"
3
```

One grant and the query works. There was no schema-level step because there is no level between the database and the table, so the two Postgres grants of usage on the schema and select on the table are one grant here.

```console runnable
$ MYSQL_PWD=labpass mysql -h localhost -u arapp learner -NB -e "insert into ar_items (sku, price) values ('d-4', 7.00); select last_insert_id()"
4
```

The insert works and the generated key comes back, with nothing granted on anything resembling a sequence, because there is no sequence object. An auto-increment column is a property of the column and the privilege that covers writing to the table covers it. Which makes the MySQL side simpler than the Postgres `serial` case and identical to the Postgres identity case.

```console runnable
$ MYSQL_PWD=labpass mysql -h localhost -u arapp learner -e "truncate ar_items" 2>&1
ERROR 1142 (42000) at line 1: DROP command denied to user 'arapp'@'localhost' for table 'ar_items'
```

```console runnable
$ MYSQL_PWD=labpass mysql -h localhost -u arapp learner -e "alter table ar_items add column note varchar(10)" 2>&1
ERROR 1142 (42000) at line 1: ALTER command denied to user 'arapp'@'localhost' for table 'ar_items'
```

```console runnable
$ MYSQL_PWD=labpass mysql -h localhost -u arapp learner -e "drop table ar_items" 2>&1
ERROR 1142 (42000) at line 1: DROP command denied to user 'arapp'@'localhost' for table 'ar_items'
```

The three statements the application must never run, refused. And the detail worth having is that the first and third produce the same refusal, because in MySQL a truncate is checked against the drop privilege rather than against a privilege of its own. So there is no way to give an account the right to empty a table without also giving it the right to remove the table, which is a coarser boundary than the Postgres one and an argument for not granting drop at all.

```console runnable
$ MYSQL_PWD=labpass mysql -h localhost -u arapp learner -NB -e "select count(*) from ar_orders" 2>&1
ERROR 1142 (42000) at line 1: SELECT command denied to user 'arapp'@'localhost' for table 'ar_orders'
```

The other table in the same database, refused by name. The grant named one table, so the account reaches one table, which is the per-table grant doing exactly what the Postgres per-table grant does.

```console runnable
$ mysql learner -t -e "show grants for arapp@localhost"
+-------------------------------------------------------------------------------------+
| Grants for arapp@localhost                                                          |
+-------------------------------------------------------------------------------------+
| GRANT USAGE ON *.* TO `arapp`@`localhost`                                           |
| GRANT SELECT, INSERT, UPDATE, DELETE ON `learner`.`ar_items` TO `arapp`@`localhost` |
+-------------------------------------------------------------------------------------+
```

Two lines, which is the whole of what this account may do, and this is the reading to use for a review. It is shorter than the Postgres equivalent and it is also less complete, because a Postgres role's privileges can be read out of the catalog of each object while a MySQL account's have to be read from this statement or from the five grant tables the second lesson of this module went through.

```console runnable
$ mysql learner -e "alter user arapp@localhost with max_user_connections 2 max_queries_per_hour 100"
```

```console runnable
$ mysql learner -t -e "select user, host, max_user_connections, max_questions from mysql.user where user = 'arapp'"
+-------+-----------+----------------------+---------------+
| user  | host      | max_user_connections | max_questions |
+-------+-----------+----------------------+---------------+
| arapp | localhost |                    2 |           100 |
+-------+-----------+----------------------+---------------+
```

And the two limits, which are per account and read out of the account row. The connection limit is the equivalent of the Postgres one, and the query limit per hour has no Postgres equivalent at all. Both are zero by default, meaning no limit, and both are the kind of thing to set on an application account and not on an administrative one.

## And in SQLite

There is no account, so there is no application role. What there is instead is the one parameter that decides what a connection may do, which is the mode the file is opened with.

```console runnable
$ sqlite3 "file:/home/learner/lab/ar8/shop.db?mode=ro" "select count(*) from items"
2
```

```console runnable
$ sqlite3 "file:/home/learner/lab/ar8/shop.db?mode=ro" "insert into items (sku, price) values ('c-3', 1.0)" 2>&1
Error: stepping, attempt to write a readonly database (8)
```

The read-only mode is the whole of the arrangement: a reading program opens the file read only and cannot write to it whatever it tries. That is a real restriction and it is chosen by the program rather than imposed on it, which is the difference that matters, because the same program could pass a different string and open the same file writable.

```console runnable
$ stat -c '%a %U %n' /home/learner/lab/ar8/shop.db
600 learner /home/learner/lab/ar8/shop.db
```

So the boundary is the file's mode and its owner, as every SQLite section of this module has concluded. An application role in SQLite is an operating system account, the grant is a file mode, and the separation between the migration role and the application role is two processes running as two accounts with one of them unable to open the file for writing. Which is a working arrangement, and the reason it is not more often used is that it has no equivalent of the per-table grant: the file is the only unit there is.

## What to remember

An application role is not a feature, it is an arrangement: a role that can log in, connect on the database, usage on the schema, privileges on the tables its queries name, and nothing else.

Build it by running the application's statements against a role with nothing granted and adding exactly what each refusal names. Every grant then exists because a measurement demanded it.

Keep the role that owns tables separate from the role that queries them, because alter and drop and truncate-by-ownership are checked against ownership and a role that owns nothing cannot reach them whatever it is granted.

A refusal that names a schema means usage is missing, a refusal that names a table means a privilege on the table is missing, and a refusal that says ownership means no grant will fix it.

An insert into a table with a `serial` key needs usage on the sequence as well as insert on the table; an identity column needs nothing extra, and the two look the same in a column listing.

A Postgres view's base tables are checked against the view's owner, so granting a view is a way to hand out part of a table; a plain SQL function's body is checked against the caller, so granting execute on one is not.

Revoke connect on the database from everybody and grant it to the roles that belong there, because the default lets every role in the cluster open a connection.

Do not grant `all` on a schema. It is usage and create, and create lets the application role own objects, which puts it on the wrong side of every ownership check.

Grants cover the tables that exist; default privileges cover the ones a migration adds next, and they are attached to the role that will create the object rather than to the owner of the schema.

The three invariants worth asserting in a monitoring query are that the application role owns nothing, may truncate nothing, and has no create privilege on its schema.

A read-only setting on a role is a seatbelt and not a boundary, because the session can set it back; the boundary is the privilege that was never granted.

A statement timeout and a connection limit on the role are the two settings that keep one application from taking the cluster with it, and the limit is counted across the whole cluster.

In MySQL the schema level does not exist so one grant does the work of two, an auto-increment column needs no extra privilege, and truncate is checked against drop so the two cannot be separated.

In SQLite the arrangement is a file mode and two operating system accounts, with no unit smaller than the file.

```quiz
id: ar-q1
question: A role is refused with a message naming the schema rather than the table it asked for. What is missing?
options:
  - text: Usage on the schema, which is a separate privilege from anything on the table
    correct: true
    explain: Reaching a table inside a schema needs two privileges and the message names whichever of the two is missing, so a refusal naming the schema means the table grant may already be there.
  - text: Select on the table, which the server reports against the schema
    why: A missing table privilege produces a message naming the table.
  - text: The connect privilege on the database
    why: A missing connect privilege refuses the connection itself, before any statement runs.
  - text: Ownership of the schema
    why: Reading a table in a schema never requires owning the schema.
```

```quiz
id: ar-q2
question: An application may insert into one table and is refused on another, and the only difference between them is that one key column was declared serial and the other as an identity column. Which needs the extra grant?
options:
  - text: The serial one, because it owns a separate sequence object the role needs usage on
    correct: true
    explain: An identity column's sequence is reached through the column definition, which is not a privilege-checked path, so a schema written with identity columns needs no sequence grants at all.
  - text: The identity one, because identity columns are checked more strictly
    why: An identity column needs no privilege beyond insert on the table.
  - text: Both, since every generated key draws from a sequence
    why: Both draw from a sequence, but only one of the two paths is privilege-checked.
  - text: Neither, since insert on the table covers everything the statement touches
    why: An insert into a table with a serial key is refused on the sequence until usage is granted.
```

```quiz
id: ar-q3
question: A role holds select on a view and nothing on the table underneath it, and also execute on a plain SQL function reading that same table. Which of the two works?
options:
  - text: The view, because a view's base tables are checked against the view's owner
    correct: true
    explain: That is why granting a view is a way to hand out part of a table, and why granting execute on a plain function is not.
  - text: The function, because execute on it implies the privileges its body needs
    why: A plain function's body runs with the caller's privileges, so the caller needs every privilege the body uses.
  - text: Both, since in each case the object was granted
    why: Only one of the two carries its owner's privileges into its body.
  - text: Neither, since the base table was not granted
    why: The view works. Its base tables are checked against its owner.
```

```quiz
id: ar-q4
question: Why is granting all privileges on a schema to an application role the wrong statement?
options:
  - text: Because it is usage and create together, and create lets the role own the objects it makes
    correct: true
    explain: An owned object puts the role on the far side of every ownership check, so it can then alter, drop and truncate that object while holding no privilege at all.
  - text: Because it grants privileges on the tables in the schema as well
    why: A schema grant covers the schema only. Table privileges are granted separately.
  - text: Because it cannot be revoked afterwards
    why: Create can be revoked on its own, which puts the schema list back.
  - text: Because it makes the role the owner of the schema
    why: It grants privileges on the schema. Ownership does not change.
```

```quiz
id: ar-q5
question: An application role is refused an alter table with a message about ownership rather than permission. What grant fixes it?
options:
  - text: None, because alter is checked against ownership and no privilege grants it
    correct: true
    explain: That is exactly why the arrangement puts the tables in a different role's name, since a role that owns nothing cannot reach alter, drop or a change of owner however much it is granted.
  - text: All privileges on the table
    why: All privileges is eight privileges and none of them is the right to alter the table.
  - text: Create on the schema the table is in
    why: Create on the schema allows new objects, not changes to existing ones.
  - text: The maintain privilege, which covers table maintenance
    why: Maintain covers vacuum, analyze, reindex and similar, not alter.
```

```quiz
id: ar-q6
question: Default privileges have been set for the migration role in a schema, and a table created there by hand under a different role arrives with no grants on it. Why?
options:
  - text: Because the default is attached to the role that creates the object, and that role was not the one named
    correct: true
    explain: The first column of the default privileges row is the creating role, which is the column most configurations get wrong, and a cluster where four roles might create a table needs four rows.
  - text: Because default privileges only apply to tables created by a migration tool
    why: Nothing about the mechanism knows what a migration tool is.
  - text: Because default privileges are not applied until the schema is reloaded
    why: The list is stamped on at creation time with nothing to reload.
  - text: Because default privileges apply only to the schema's owner
    why: The owner of the schema is not what the row names.
```

```quiz
id: ar-q7
question: A role has been set to default to read-only transactions. Is that a boundary?
options:
  - text: No, because it is a session default and the session can set it back
    correct: true
    explain: It is a useful seatbelt against an accidental write on a reporting role, and the thing that actually stops a write is the privilege that was never granted.
  - text: Yes, because only a superuser can change it
    why: Any role can set the parameter in its own session.
  - text: Yes, because it is stored in a catalog rather than in the session
    why: Where it is stored does not stop a session from overriding it.
  - text: No, because it has no effect on writes at all
    why: It does refuse the write, with its own message, until the session turns it off.
```

```quiz
id: ar-q8
question: In MySQL, what is needed to let an account empty a table but not remove it?
options:
  - text: Nothing will do it, because a truncate is checked against the drop privilege
    correct: true
    explain: So the two cannot be separated in MySQL, which is a coarser boundary than the Postgres one where truncate is a privilege of its own.
  - text: The truncate privilege, granted on that one table
    why: There is no truncate privilege in MySQL.
  - text: Delete on the table, since a truncate is a delete of every row
    why: Delete allows a delete statement. A truncate is refused with a message about drop.
  - text: Alter on the table, since a truncate recreates it
    why: Alter is a separate privilege and the refusal names drop.
```

```quiz
id: ar-q9
question: On a fresh cluster, which roles may open a connection to a newly created database?
options:
  - text: Every role that can log in, because connect is granted to everybody by default
    correct: true
    explain: Which makes revoking connect from everybody and granting it to the roles that belong there the first statement of any arrangement meant to keep a database to itself.
  - text: Only the database owner and superusers
    why: That is the default for a schema, not for a database.
  - text: Only roles explicitly granted connect
    why: No grant is needed, because the default list includes everybody.
  - text: Every role in the cluster, including ones that cannot log in
    why: A role that cannot log in cannot open a connection whatever it holds.
```

```task
id: ar-build
title: Built from four refusals
folder: /home/learner/lab/ar-build
timeout: 300
setup: |
  mkdir -p /home/learner/lab/ar-build
  rm -f /home/learner/lab/ar-build/schema.txt /home/learner/lab/ar-build/table.txt /home/learner/lab/ar-build/seq.txt /home/learner/lab/ar-build/works.txt
goal: |
  Build a cluster on port 6028 whose log line prefix is empty and which trusts every role over its socket. Create a role mig and a role app, both able to log in. Create a database shop, and inside it a schema app owned by mig holding a table items with a serial key, a text sku column and two rows, created by mig. Grant the application role nothing.

  Then take the application role through the arrangement one refusal at a time and keep the refusals.

  Produce four files:

  1. `schema.txt` -- the refusal the role gets reading the table before anything is granted
  2. `table.txt` -- the refusal it gets after usage on the schema has been granted and nothing else
  3. `seq.txt` -- the refusal its insert gets after select and insert on the table have been granted and nothing else
  4. `works.txt` -- the row count it reads once every privilege a refusal asked for has been granted, which is one number

  Each refusal file holds the error line alone, with no statement echo and no position marker.
hints:
  - 'Create the schema with an authorization clause so it is owned by mig in one statement.'
  - 'Run the statements as the roles themselves with the user flag, since the socket record trusts everybody.'
  - 'Keep only the first line of each error, since psql echoes the statement under some of them.'
  - 'The third refusal names an object you never created directly.'
solution: |
  cd /home/learner/lab/ar-build
  rm -f schema.txt table.txt seq.txt works.txt p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "port = 6028" "unix_socket_directories = '/home/learner/lab/ar-build'" "listen_addresses = ''" >> p/postgresql.conf
  printf '%s\n' 'local   all   all   trust' > p/pg_hba.conf
  pg_ctl -D p -l p.log start > /dev/null
  export PGHOST=/home/learner/lab/ar-build
  export PGPORT=6028
  export PGDATABASE=postgres
  psql -w -q -c "create role mig login"
  psql -w -q -c "create role app login"
  psql -w -q -c "create database shop"
  export PGDATABASE=shop
  psql -w -q -c "create schema app authorization mig"
  psql -w -U mig -q -c "create table app.items (id serial primary key, sku text not null)" -c "insert into app.items (sku) values ('a-1'), ('b-2')"
  psql -w -U app -c "select count(*) from app.items" 2>&1 | head -1 > schema.txt
  psql -w -q -c "grant usage on schema app to app"
  psql -w -U app -c "select count(*) from app.items" 2>&1 | head -1 > table.txt
  psql -w -q -c "grant select, insert on app.items to app"
  psql -w -U app -c "insert into app.items (sku) values ('c-3')" 2>&1 | head -1 > seq.txt
  psql -w -q -c "grant usage on sequence app.items_id_seq to app"
  psql -w -U app -c "insert into app.items (sku) values ('c-3')" > /dev/null
  psql -w -U app -tAc "select count(*) from app.items" > works.txt
checks:
  - name: "the first refusal names the schema"
    run: cd /home/learner/lab/ar-build && test -s schema.txt && cat schema.txt
    expect: |
      ERROR:  permission denied for schema app
  - name: "the second names the table"
    run: cd /home/learner/lab/ar-build && test -s table.txt && cat table.txt
    expect: |
      ERROR:  permission denied for table items
  - name: "and the third names a sequence"
    run: cd /home/learner/lab/ar-build && test -s seq.txt && cat seq.txt
    expect: |
      ERROR:  permission denied for sequence items_id_seq
  - name: "what the role can do at the end"
    run: cd /home/learner/lab/ar-build && test -s works.txt && cat works.txt
    expect: |
      3
```

```task
id: ar-cannot
title: The half that was never granted
folder: /home/learner/lab/ar-cannot
timeout: 300
setup: |
  mkdir -p /home/learner/lab/ar-cannot
  rm -f /home/learner/lab/ar-cannot/ownership.txt /home/learner/lab/ar-cannot/privilege.txt /home/learner/lab/ar-cannot/invariants.txt /home/learner/lab/ar-cannot/view.txt
goal: |
  Build a cluster on port 6029 the same way, with a role mig owning a schema app that holds a table items of three rows and a view item_list selecting one column of it. Create a role app, grant it usage on the schema and the four ordinary writing and reading privileges on the table and select on the view, and nothing else.

  Produce four files:

  1. `ownership.txt` -- two lines, the refusal for an alter table and the refusal for a drop table, in that order, error lines only
  2. `privilege.txt` -- two lines, the refusal for a truncate and the refusal for creating a table in the schema, in that order, error lines only
  3. `invariants.txt` -- one line with three fields separated by pipes, the number of objects the role owns, the number of tables in the schema it may truncate, and whether it has create on the schema
  4. `view.txt` -- the number of rows it reads through the view after its select privilege on the table underneath has been revoked, which is one number
hints:
  - 'Two of the four refusals use a different wording from the other two, which is the point of splitting them across two files.'
  - 'Count what a role owns with the owner column of the relation catalog cast to a role name.'
  - 'The truncate count and the create answer both come from functions that take a role name, so no connection as the role is needed.'
  - 'A view in Postgres checks its base tables against its own owner, so the last reading is not a refusal.'
solution: |
  cd /home/learner/lab/ar-cannot
  rm -f ownership.txt privilege.txt invariants.txt view.txt p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "port = 6029" "unix_socket_directories = '/home/learner/lab/ar-cannot'" "listen_addresses = ''" >> p/postgresql.conf
  printf '%s\n' 'local   all   all   trust' > p/pg_hba.conf
  pg_ctl -D p -l p.log start > /dev/null
  export PGHOST=/home/learner/lab/ar-cannot
  export PGPORT=6029
  export PGDATABASE=postgres
  psql -w -q -c "create role mig login"
  psql -w -q -c "create role app login"
  psql -w -q -c "create database shop"
  export PGDATABASE=shop
  psql -w -q -c "create schema app authorization mig"
  psql -w -U mig -q -c "create table app.items (id serial primary key, sku text not null)" -c "insert into app.items (sku) values ('a-1'), ('b-2'), ('c-3')" -c "create view app.item_list as select sku from app.items"
  psql -w -q -c "grant usage on schema app to app"
  psql -w -q -c "grant select, insert, update, delete on app.items to app"
  psql -w -q -c "grant select on app.item_list to app"
  psql -w -U app -c "alter table app.items add column note text" 2>&1 | head -1 > ownership.txt
  psql -w -U app -c "drop table app.items" 2>&1 | head -1 >> ownership.txt
  psql -w -U app -c "truncate app.items" 2>&1 | head -1 > privilege.txt
  psql -w -U app -c "create table app.scratch (id int)" 2>&1 | head -1 >> privilege.txt
  psql -w -tAc "select count(*), (select count(*) from pg_class where relnamespace = 'app'::regnamespace and relkind = 'r' and has_table_privilege('app', oid, 'truncate')), has_schema_privilege('app', 'app', 'create') from pg_class where relowner = 'app'::regrole" > invariants.txt
  psql -w -q -c "revoke select on app.items from app"
  psql -w -U app -tAc "select count(*) from app.item_list" > view.txt
checks:
  - name: "two refusals that no grant fixes"
    run: cd /home/learner/lab/ar-cannot && test -s ownership.txt && cat ownership.txt
    expect: |
      ERROR:  must be owner of table items
      ERROR:  must be owner of table items
  - name: "two that were simply not granted"
    run: cd /home/learner/lab/ar-cannot && test -s privilege.txt && cat privilege.txt
    expect: |
      ERROR:  permission denied for table items
      ERROR:  permission denied for schema app
  - name: "the three numbers worth asserting"
    run: cd /home/learner/lab/ar-cannot && test -s invariants.txt && cat invariants.txt
    expect: |
      0|0|f
  - name: "what a view carries across"
    run: cd /home/learner/lab/ar-cannot && test -s view.txt && cat view.txt
    expect: |
      3
```

```task
id: ar-next
title: The table that arrives next, in both engines
folder: /home/learner/lab/ar-next
timeout: 300
setup: |
  mkdir -p /home/learner/lab/ar-next
  rm -f /home/learner/lab/ar-next/before.txt /home/learner/lab/ar-next/defaults.txt /home/learner/lab/ar-next/after.txt /home/learner/lab/ar-next/mysql.txt
goal: |
  Build a cluster on port 6030 the same way, with a role mig owning a schema app, a role app holding usage on that schema, and one table already granted to app. Then measure what happens to a table the migration role creates afterwards, set default privileges so it stops happening, and measure again. Finish with the MySQL half on the course server, using an account arnext at localhost and two tables arn_one and arn_two in the learner database.

  Produce four files:

  1. `before.txt` -- the refusal the application role gets on a table the migration role created after the grants were made, the error line alone
  2. `defaults.txt` -- the default privileges rows, one line each, with the creating role, the schema, the object kind letter and the list, separated by pipes and ordered by the kind letter
  3. `after.txt` -- the row count the application role reads from a table created after the defaults were set, which is one number
  4. `mysql.txt` -- three lines, the refusal the new account gets naming the database before anything is granted, the count it reads from the first table once that table alone has been granted, and the refusal it gets on the second table
hints:
  - 'Default privileges need two rows here, one for tables and one for sequences, because the new table has a serial key.'
  - 'The first column of the default privileges row is the role that will create the object.'
  - 'Cast the object kind column to text, since a single-character catalog column will not concatenate otherwise.'
  - 'The MySQL refusal that names the database comes from naming it on the command line, which is a use statement.'
solution: |
  cd /home/learner/lab/ar-next
  rm -f before.txt defaults.txt after.txt mysql.txt p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "port = 6030" "unix_socket_directories = '/home/learner/lab/ar-next'" "listen_addresses = ''" >> p/postgresql.conf
  printf '%s\n' 'local   all   all   trust' > p/pg_hba.conf
  pg_ctl -D p -l p.log start > /dev/null
  export PGHOST=/home/learner/lab/ar-next
  export PGPORT=6030
  export PGDATABASE=postgres
  psql -w -q -c "create role mig login"
  psql -w -q -c "create role app login"
  psql -w -q -c "create database shop"
  export PGDATABASE=shop
  psql -w -q -c "create schema app authorization mig"
  psql -w -U mig -q -c "create table app.one (id serial primary key)"
  psql -w -q -c "grant usage on schema app to app"
  psql -w -q -c "grant select on app.one to app"
  psql -w -U mig -q -c "create table app.two (id serial primary key)"
  psql -w -U app -c "select count(*) from app.two" 2>&1 | head -1 > before.txt
  psql -w -q -c "alter default privileges for role mig in schema app grant select, insert on tables to app"
  psql -w -q -c "alter default privileges for role mig in schema app grant usage on sequences to app"
  psql -w -tAc "select defaclrole::regrole, defaclnamespace::regnamespace, defaclobjtype::text, defaclacl from pg_default_acl order by 3" > defaults.txt
  psql -w -U mig -q -c "create table app.three (id serial primary key, sku text)"
  psql -w -U app -q -c "insert into app.three (sku) values ('a-1')"
  psql -w -U app -tAc "select count(*) from app.three" > after.txt
  mysql learner -e "drop user if exists arnext@localhost"
  mysql learner -e "drop table if exists arn_one"
  mysql learner -e "drop table if exists arn_two"
  mysql learner -e "create table arn_one (id int auto_increment primary key, sku varchar(10))"
  mysql learner -e "create table arn_two (id int auto_increment primary key, sku varchar(10))"
  mysql learner -e "insert into arn_one (sku) values ('a-1'), ('b-2')"
  mysql learner -e "create user arnext@localhost identified by 'labpass'"
  MYSQL_PWD=labpass mysql -h localhost -u arnext learner -NB -e "select count(*) from arn_one" > mysql.txt 2>&1
  mysql learner -e "grant select, insert on learner.arn_one to arnext@localhost"
  MYSQL_PWD=labpass mysql -h localhost -u arnext learner -NB -e "select count(*) from arn_one" >> mysql.txt 2>&1
  MYSQL_PWD=labpass mysql -h localhost -u arnext learner -NB -e "select count(*) from arn_two" >> mysql.txt 2>&1
  mysql learner -e "drop user arnext@localhost"
checks:
  - name: "the table nobody granted"
    run: cd /home/learner/lab/ar-next && test -s before.txt && cat before.txt
    expect: |
      ERROR:  permission denied for table two
  - name: "two rules for what comes next"
    run: cd /home/learner/lab/ar-next && test -s defaults.txt && cat defaults.txt
    expect: |
      mig|app|S|{app=U/mig}
      mig|app|r|{app=ar/mig}
  - name: "and the table that arrived with its grants"
    run: cd /home/learner/lab/ar-next && test -s after.txt && cat after.txt
    expect: |
      1
  - name: "one database, one table, one refusal"
    run: cd /home/learner/lab/ar-next && test -s mysql.txt && cat mysql.txt
    expect: |
      ERROR 1044 (42000): Access denied for user 'arnext'@'localhost' to database 'learner'
      2
      ERROR 1142 (42000) at line 1: SELECT command denied to user 'arnext'@'localhost' for table 'arn_two'
```
