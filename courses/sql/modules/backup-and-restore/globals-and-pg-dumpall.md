---
id: globals-and-pg-dumpall
title: "Globals and pg_dumpall"
summary: "Back up the roles, the memberships, the tablespaces and the database level settings that a dump of a database leaves behind."
minutes: 50
objectives:
  - "Name the parts of a cluster that live outside every database"
  - "Prove what a plain dump of one database does not carry, by restoring it where none of it exists"
  - "Read a globals dump section by section and say which switch produces which part"
  - "Restore a whole cluster from one file, and name the three things that go wrong every time"
  - "Say how the same job is done in MySQL, and why SQLite has no version of this question"
---

The last two lessons dumped a database. A server holds more than its databases.

The roles that own the tables are not in any database. Nor are the memberships between them, the settings attached to a role, the settings attached to a database, the tablespaces, or the fact that this database was created with one collation and that one with another. All of it lives in the shared catalogs, one copy per cluster, and a dump of one database cannot carry any of it because none of it belongs to that database.

So a restore of last night's dump into a new server produces a database full of tables that nobody owns and nobody can read. This lesson is about the other program, `pg_dumpall`, which writes the rest, and about the exact shape of the hole it fills. Roles and grants are the subject of [[roles-and-security]], and tablespaces and database properties of [[databases-and-tablespaces]]; here they are only things that have to be backed up.

The cluster for the lesson is on port 5815, with autovacuum off and an empty log line prefix so that anything a server writes can be quoted as it comes.

## The cluster and what is in it

Three roles. One of them cannot log in at all, which is what a group role looks like, and the other two are members of it.

```console runnable
$ psql -w -c "create role reporting nologin" -c "create role app_owner login password 'labpass'" -c "create role app_read login password 'labpass2' connection limit 5" -c "grant reporting to app_read"
CREATE ROLE
CREATE ROLE
CREATE ROLE
GRANT ROLE
```

Two settings attached to roles rather than to anything they own. A role setting is applied at every login of that role, in every database.

```console runnable
$ psql -w -c "alter role app_owner set search_path = 'app, public'" -c "alter role app_read set statement_timeout = '5s'"
ALTER ROLE
ALTER ROLE
```

A tablespace is a directory somewhere on the machine, so it needs the directory first.

```console runnable
$ mkdir -p ts1
```

```console runnable
$ psql -w -c "create tablespace fast location '/home/learner/lab/ga/ts1'"
CREATE TABLESPACE
```

Two databases, both owned by a role that is not the one running the commands.

```console runnable
$ createdb -O app_owner shop; echo "exit $?"
exit 0
```

The second one is created from `template0` with a different collation, which is a property of the database and a thing a dump has to know in order to recreate it.

```console runnable
$ createdb -O app_owner -T template0 --locale=C.utf8 reports; echo "exit $?"
exit 0
```

Settings attached to a database, and a comment on it. The settings apply to every session in that database whoever opens it.

```console runnable
$ psql -w -c "alter database shop set statement_timeout = '30s'" -c "alter database shop set search_path = 'app, public'" -c "comment on database shop is 'the lab shop'"
ALTER DATABASE
ALTER DATABASE
COMMENT
```

Then the privileges on the database itself, which decide who may connect at all, and one more setting that is attached to a role and a database together.

```console runnable
$ psql -w -c "revoke connect on database shop from public" -c "grant connect, temporary on database shop to app_read" -c "alter role app_read in database shop set work_mem = '8MB'"
REVOKE
GRANT
ALTER ROLE
```

Something inside the database to be dumped, with one table in the tablespace.

```console runnable
$ psql -w -d shop -c "create schema app authorization app_owner" -c "create table app.customer (id int primary key, name text) tablespace fast" -c "create table app.orders (id int primary key, cid int references app.customer, amt numeric)"
CREATE SCHEMA
CREATE TABLE
CREATE TABLE
```

```console runnable
$ psql -w -d shop -c "insert into app.customer select g, 'c' || g from generate_series(1, 200) g" -c "insert into app.orders select g, 1 + (g % 200), g * 1.5 from generate_series(1, 500) g"
INSERT 0 200
INSERT 0 500
```

The tables are then handed to the owning role, and the reading role is given select on them.

```console runnable
$ psql -w -d shop -c "alter table app.customer owner to app_owner" -c "alter table app.orders owner to app_owner" -c "grant select on all tables in schema app to app_read"
ALTER TABLE
ALTER TABLE
GRANT
```

That is the whole lab. Before dumping any of it, here is what the cluster now holds, read out of the catalogs, so that the rest of the lesson can be checked against it.

The roles, with the attributes that matter and whether a password verifier exists. The verifier itself is never printed in this course; the column says only that there is one.

```console runnable
$ psql -w -c "select rolname, rolcanlogin, rolconnlimit, rolpassword is not null as has_verifier from pg_authid where rolname <> 'learner' and rolname not like 'pg_%' order by 1"
  rolname  | rolcanlogin | rolconnlimit | has_verifier 
-----------+-------------+--------------+--------------
 app_owner | t           |           -1 | t
 app_read  | t           |            5 | t
 reporting | f           |           -1 | f
(3 rows)
```

The membership, which is a row in a catalog and not an attribute of either role.

```console runnable
$ psql -w -c "select r.rolname as member, g.rolname as granted_role, m.admin_option from pg_auth_members m join pg_authid r on r.oid = m.member join pg_authid g on g.oid = m.roleid where g.rolname = 'reporting'"
  member  | granted_role | admin_option 
----------+--------------+--------------
 app_read | reporting    | f
(1 row)
```

The settings, which all live in one catalog with two columns naming what they are attached to. A dash means the row is not attached to that side. Three of the four rows here are cluster wide, and the fourth is attached to a role and a database at once.

```console runnable
$ psql -w -c "select coalesce(r.rolname, '-') as role, coalesce(d.datname, '-') as database, s.setconfig from pg_db_role_setting s left join pg_authid r on r.oid = s.setrole left join pg_database d on d.oid = s.setdatabase order by 1, 2"
   role    | database |                       setconfig                       
-----------+----------+-------------------------------------------------------
 -         | shop     | {statement_timeout=30s,"search_path=\"app, public\""}
 app_owner | -        | {"search_path=\"app, public\""}
 app_read  | -        | {statement_timeout=5s}
 app_read  | shop     | {work_mem=8MB}
(4 rows)
```

The tablespaces, with the location on disk.

```console runnable
$ psql -w -c "select spcname, pg_get_userbyid(spcowner) as owner, pg_tablespace_location(oid) as location from pg_tablespace order by 1"
  spcname   |  owner  |         location         
------------+---------+--------------------------
 fast       | learner | /home/learner/lab/ga/ts1
 pg_default | learner | 
 pg_global  | learner | 
(3 rows)
```

The databases, with the owner, the encoding and the collation.

```console runnable
$ psql -w -c "select datname, pg_get_userbyid(datdba) as owner, pg_encoding_to_char(encoding) as encoding, datcollate from pg_database order by 1"
  datname  |   owner   | encoding | datcollate 
-----------+-----------+----------+------------
 postgres  | learner   | UTF8     | C
 reports   | app_owner | UTF8     | C.utf8
 shop      | app_owner | UTF8     | C
 template0 | learner   | UTF8     | C
 template1 | learner   | UTF8     | C
(5 rows)
```

And the comment.

```console runnable
$ psql -w -tAq -c "select shobj_description(oid, 'pg_database') from pg_database where datname = 'shop'"
the lab shop
```

## What a plain dump does not have

Now dump the `shop` database the way the last two lessons did.

```console runnable
$ pg_dump -d shop -f shop.sql; echo "exit $?"
exit 0
```

```console runnable
$ wc -l shop.sql
821 shop.sql
```

Eight hundred and twenty one lines, which is the two tables and their rows and keys. Look for anything from the list above in it.

```console runnable
$ grep -nE '^(CREATE ROLE|CREATE DATABASE|CREATE TABLESPACE|ALTER DATABASE|COMMENT ON DATABASE|GRANT CONNECT)' shop.sql; echo "exit $?"
exit 1
```

Nothing at all, and `grep` exits one because it matched nothing. No role is created, no database is created, no tablespace is created, and the database settings and the comment are not there.

What is in it is worse than nothing, because the dump refers to all of them.

```console runnable
$ grep -nE 'OWNER TO|default_tablespace|^GRANT' shop.sql
29:ALTER SCHEMA app OWNER TO app_owner;
31:SET default_tablespace = fast;
45:ALTER TABLE app.customer OWNER TO app_owner;
47:SET default_tablespace = '';
60:ALTER TABLE app.orders OWNER TO app_owner;
806:GRANT SELECT ON TABLE app.customer TO app_read;
813:GRANT SELECT ON TABLE app.orders TO app_read;
```

Seven lines. Three of them hand an object to `app_owner`, two set the default tablespace to `fast` around the table that lives there, and two grant select to `app_read`. Every one of them names something the dump does not create.

## Restoring it where none of that exists

A second cluster on port 5816, built the same way and holding nothing.

```console runnable
$ initdb -D pg2 -U learner --locale=C --encoding=UTF8 > initdb2.log 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ printf "autovacuum = off\nlog_line_prefix = ''\n" >> pg2/postgresql.conf
```

```console runnable
$ mkdir -p sock2
```

```console runnable
$ pg_ctl -D pg2 -l pg2.log -o "-p 5816 -k /home/learner/lab/ga/sock2" start | tail -1
server started
```

Because the rest of the lesson talks to several clusters in turn, the host and port of each one goes in a variable rather than being typed out every time.

```console runnable
$ P2="-h /home/learner/lab/ga/sock2 -p 5816"
```

```console runnable
$ createdb $P2 shop; echo "exit $?"
exit 0
```

Then the dump, with its output kept in a file so the errors can be counted.

```console runnable
$ psql -w $P2 -d shop -f shop.sql > r1.out 2>&1; echo "exit $?"
exit 0
```

A zero exit status, which as the formats lesson said means only that `psql` could read the script. Count the errors.

```console runnable
$ grep -cE 'ERROR' r1.out
6
```

```console runnable
$ grep -E 'ERROR|DETAIL' r1.out
psql:shop.sql:29: ERROR:  role "app_owner" does not exist
psql:shop.sql:31: ERROR:  invalid value for parameter "default_tablespace": "fast"
DETAIL:  Tablespace "fast" does not exist.
psql:shop.sql:45: ERROR:  role "app_owner" does not exist
psql:shop.sql:60: ERROR:  role "app_owner" does not exist
psql:shop.sql:806: ERROR:  role "app_read" does not exist
psql:shop.sql:813: ERROR:  role "app_read" does not exist
```

Six. Three of them are the role that owns things, two are the role being granted select, and one is the tablespace. Note that the tablespace one is a `SET` of a parameter rather than a missing object: the dump says `SET default_tablespace = fast`, and a `SET` of an unknown tablespace is an error with a detail line naming what is missing.

The restore then carried on, because every statement after a failed one is independent. Here is what it produced.

```console runnable
$ psql -w $P2 -d shop -c "select relname, pg_get_userbyid(relowner) as owner, coalesce(spcname, 'pg_default') as tablespace from pg_class c join pg_namespace n on n.oid = c.relnamespace left join pg_tablespace t on t.oid = c.reltablespace where n.nspname = 'app' and relkind = 'r' order by 1"
 relname  |  owner  | tablespace 
----------+---------+------------
 customer | learner | pg_default
 orders   | learner | pg_default
(2 rows)
```

Two tables, both owned by `learner`, which is the role that ran `psql`, and both in `pg_default` rather than in `fast`, because the `SET` that would have put one of them in `fast` is the statement that failed.

```console runnable
$ psql -w $P2 -d shop -tAq -c "select count(*) from app.customer"
200
```

Two hundred rows. The data is all there.

```console runnable
$ psql -w $P2 -d shop -c "select datacl is null as no_db_grants, shobj_description(oid, 'pg_database') is null as no_comment from pg_database where datname = 'shop'"
 no_db_grants | no_comment 
--------------+------------
 t            | t
(1 row)
```

No privileges on the database and no comment on it, because neither was in the dump.

```console runnable
$ psql -w $P2 -d shop -tAq -c "select count(*) from pg_db_role_setting"
0
```

No role or database settings at all.

```console runnable
$ psql -w $P2 -d shop -tAq -c "select relacl is null as no_table_grants from pg_class where relname = 'customer'"
t
```

And no privileges on the table either, because the two `GRANT` lines failed with the role that was missing.

This is the whole point of the lesson in one restore. Nothing crashed, the exit status was zero, the rows are all present, and what came back is a database that the application cannot connect to as the user it expects, with tables in the wrong place that only the restoring superuser can read.

## The globals

`pg_dumpall -g` writes everything that is not inside a database and nothing else.

```console runnable
$ pg_dumpall -g -f g.sql; echo "exit $?"
exit 0
```

```console runnable
$ wc -l g.sql
63 g.sql
```

```console runnable
$ stat -c '%s' g.sql
1575
```

Sixty three lines and fifteen hundred bytes, which is the size of a backup of the part people forget. Here it is in full, with the password lines masked because this course does not print verifiers.

```console runnable
$ sed -E -e 's/(PASSWORD ).*/\1<the verifier>;/' -e 's/^(.restrict|.unrestrict) .*/\1 <nonce>/' g.sql
--
-- PostgreSQL database cluster dump
--

\restrict <nonce>

SET default_transaction_read_only = off;

SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;

--
-- Roles
--

CREATE ROLE app_owner;
ALTER ROLE app_owner WITH NOSUPERUSER INHERIT NOCREATEROLE NOCREATEDB LOGIN NOREPLICATION NOBYPASSRLS PASSWORD <the verifier>;
CREATE ROLE app_read;
ALTER ROLE app_read WITH NOSUPERUSER INHERIT NOCREATEROLE NOCREATEDB LOGIN NOREPLICATION NOBYPASSRLS CONNECTION LIMIT 5 PASSWORD <the verifier>;
CREATE ROLE learner;
ALTER ROLE learner WITH SUPERUSER INHERIT CREATEROLE CREATEDB LOGIN REPLICATION BYPASSRLS;
CREATE ROLE reporting;
ALTER ROLE reporting WITH NOSUPERUSER INHERIT NOCREATEROLE NOCREATEDB NOLOGIN NOREPLICATION NOBYPASSRLS;

--
-- User Configurations
--

--
-- User Config "app_owner"
--

ALTER ROLE app_owner SET search_path TO 'app, public';

--
-- User Config "app_read"
--

ALTER ROLE app_read SET statement_timeout TO '5s';


--
-- Role memberships
--

GRANT reporting TO app_read WITH INHERIT TRUE GRANTED BY learner;




--
-- Tablespaces
--

CREATE TABLESPACE fast OWNER learner LOCATION '/home/learner/lab/ga/ts1';


\unrestrict <nonce>

--
-- PostgreSQL database cluster dump complete
--
```

Read it as its four sections, which the comments name.

```console runnable
$ grep -nE '^-- (Roles|User Config|Role memberships|Tablespaces)' g.sql
13:-- Roles
26:-- User Configurations
30:-- User Config "app_owner"
36:-- User Config "app_read"
43:-- Role memberships
52:-- Tablespaces
```

The roles come first, each one as a `CREATE ROLE` with no attributes followed by an `ALTER ROLE` that sets all of them. That split is deliberate: creating the role bare and then altering it means the dump does not depend on the order the attributes are listed in by any particular version. Every attribute is written out explicitly, including the negative ones, so `NOSUPERUSER INHERIT NOCREATEROLE NOCREATEDB LOGIN NOREPLICATION NOBYPASSRLS` is seven decisions recorded rather than six defaults assumed. The connection limit appears only on the role that has one, and the password appears as the verifier that is stored in the catalog, not as the password anybody typed.

The role that is running the dump is in there too. `learner` is the bootstrap superuser of this cluster and it gets a `CREATE ROLE` like any other, which is the first thing that will go wrong on a restore and is dealt with below.

The user configurations are next, one comment and one `ALTER ROLE ... SET` per role that has settings. These are the two cluster wide role settings from the lab.

The role memberships are third, as a `GRANT` of one role to another. The line carries `WITH INHERIT TRUE` and `GRANTED BY learner`, which is who performed the grant. That last clause matters more than it looks, and it has its own section further down.

The tablespaces are last, one `CREATE TABLESPACE` per tablespace with its owner and its absolute location.

Now the switch that makes the file safe to hand to somebody.

```console runnable
$ pg_dumpall -g --no-role-passwords | grep -c PASSWORD; echo "exit $?"
0
exit 1
```

With `--no-role-passwords` there is no `PASSWORD` clause anywhere, so `grep` counts zero and exits one. The roles are still created with all their other attributes; they simply have no password and cannot log in until one is set. That is the right switch for a globals dump that is going into version control or into a ticket, and the wrong one for the copy that is meant to restore a working cluster.

Two more switches cut the globals dump in half.

```console runnable
$ pg_dumpall -r --no-role-passwords | grep -vE '^(--|$|SET|.restrict|.unrestrict)'
CREATE ROLE app_owner;
ALTER ROLE app_owner WITH NOSUPERUSER INHERIT NOCREATEROLE NOCREATEDB LOGIN NOREPLICATION NOBYPASSRLS;
CREATE ROLE app_read;
ALTER ROLE app_read WITH NOSUPERUSER INHERIT NOCREATEROLE NOCREATEDB LOGIN NOREPLICATION NOBYPASSRLS CONNECTION LIMIT 5;
CREATE ROLE learner;
ALTER ROLE learner WITH SUPERUSER INHERIT CREATEROLE CREATEDB LOGIN REPLICATION BYPASSRLS;
CREATE ROLE reporting;
ALTER ROLE reporting WITH NOSUPERUSER INHERIT NOCREATEROLE NOCREATEDB NOLOGIN NOREPLICATION NOBYPASSRLS;
ALTER ROLE app_owner SET search_path TO 'app, public';
ALTER ROLE app_read SET statement_timeout TO '5s';
GRANT reporting TO app_read WITH INHERIT TRUE GRANTED BY learner;
```

`-r` is roles only: the role definitions, their settings and their memberships, with no tablespaces.

```console runnable
$ pg_dumpall -t | grep -vE '^(--|$|SET|.restrict|.unrestrict)'
CREATE TABLESPACE fast OWNER learner LOCATION '/home/learner/lab/ga/ts1';
```

`-t` is tablespaces only, which here is one line. Between them, `-r` and `-t` are `-g`.

There is one setting in the lab that is in none of these files.

```console runnable
$ grep -n work_mem g.sql; echo "exit $?"
exit 1
```

```console runnable
$ grep -n work_mem shop.sql; echo "exit $?"
exit 1
```

`work_mem` was set for one role in one database, and it is neither in the globals dump nor in the dump of the database. A setting attached to a role and a database at once belongs to neither side on its own.

## The database half of it

It is not lost, though. `pg_dump --create` is the switch that makes a dump of a database carry the database itself.

```console runnable
$ pg_dump --create -d shop -f shopc.sql; echo "exit $?"
exit 0
```

```console runnable
$ grep -nE '^(CREATE DATABASE|ALTER DATABASE|COMMENT ON DATABASE|ALTER ROLE|REVOKE|GRANT CONNECT)' shopc.sql
26:CREATE DATABASE shop WITH TEMPLATE = template0 ENCODING = 'UTF8' LOCALE_PROVIDER = libc LOCALE = 'C';
29:ALTER DATABASE shop OWNER TO app_owner;
51:COMMENT ON DATABASE shop IS 'the lab shop';
58:ALTER DATABASE shop SET statement_timeout TO '30s';
59:ALTER DATABASE shop SET search_path TO 'app, public';
60:ALTER ROLE app_read IN DATABASE shop SET work_mem TO '8MB';
863:REVOKE CONNECT,TEMPORARY ON DATABASE shop FROM PUBLIC;
865:GRANT CONNECT,TEMPORARY ON DATABASE shop TO app_read;
```

Eight lines that the plain dump did not have. The database is created with its template, encoding, locale provider and locale; it is handed to its owner; the comment is restored; both database settings are restored; the setting attached to the role and the database together is restored; and the privileges on the database are restored as a `REVOKE` from `PUBLIC` followed by a `GRANT` to the reading role.

The shape of the file around those first lines is worth seeing, because it explains how one file can create a database and then fill it.

```console runnable
$ sed -n '22,34p' shopc.sql | sed -E 's/^(.restrict|.unrestrict) .*/\1 <nonce>/'
--
-- Name: shop; Type: DATABASE; Schema: -; Owner: app_owner
--

CREATE DATABASE shop WITH TEMPLATE = template0 ENCODING = 'UTF8' LOCALE_PROVIDER = libc LOCALE = 'C';


ALTER DATABASE shop OWNER TO app_owner;

\unrestrict <nonce>
\connect shop
\restrict <nonce>
```

The first statements run in whatever database `psql` was pointed at. Then `\connect shop` switches the session to the new database, and everything after that happens inside it. A plain dump has no `\connect` at all, which is why it has to be given a database on the command line.

So the division is not between a dump and a globals dump, it is three ways:

A plain `pg_dump` is the contents of one database.

`pg_dump --create` is that plus the database itself and everything attached to it.

`pg_dumpall -g` is the roles, their settings, their memberships and the tablespaces, which belong to no database.

Together they are a complete cluster. Nothing else is left.

## Globals first, then the dump

Restore the globals into the empty cluster from the previous section, which already has the tables in the wrong place.

```console runnable
$ psql -w $P2 -d postgres -f g.sql > g1.out 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ grep -cE 'ERROR' g1.out
2
```

```console runnable
$ grep -E 'ERROR' g1.out
psql:g.sql:20: ERROR:  role "learner" already exists
psql:g.sql:55: ERROR:  directory "/home/learner/lab/ga/ts1/PG_18_202506291" already in use as a tablespace
```

Two errors, and both are worth understanding because they are the two that happen every single time.

The first is `role "learner" already exists`. The dump creates the bootstrap superuser of the cluster it came from, and the cluster being restored into has a bootstrap superuser of its own. If the two have the same name, as they do here, the `CREATE ROLE` fails and the `ALTER ROLE` on the next line succeeds, which means the role's attributes are applied anyway. That is why this error is noise rather than a problem, and why a globals restore is almost never run with `ON_ERROR_STOP`.

The second is the tablespace, and it is a real failure: the directory this cluster would use is already in use as a tablespace, because the cluster that produced the dump is still running and still using it. The next section is about that.

Everything else arrived.

```console runnable
$ psql -w $P2 -c "select rolname, rolcanlogin from pg_roles where rolname not like 'pg_%' order by 1"
  rolname  | rolcanlogin 
-----------+-------------
 app_owner | t
 app_read  | t
 learner   | t
 reporting | f
(4 rows)
```

```console runnable
$ psql -w $P2 -c "select spcname from pg_tablespace order by 1"
  spcname   
------------
 pg_default
 pg_global
(2 rows)
```

```console runnable
$ psql -w $P2 -tAq -c "select count(*) from pg_db_role_setting"
2
```

Four roles, two of the three tablespaces, and the two cluster wide role settings. Now drop the half restored database and do it again in the right order.

```console runnable
$ dropdb $P2 shop; echo "exit $?"
exit 0
```

```console runnable
$ createdb $P2 shop; echo "exit $?"
exit 0
```

```console runnable
$ psql -w $P2 -d shop -f shop.sql > r2.out 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ grep -cE 'ERROR' r2.out
1
```

```console runnable
$ grep -E 'ERROR|DETAIL' r2.out
psql:shop.sql:31: ERROR:  invalid value for parameter "default_tablespace": "fast"
DETAIL:  Tablespace "fast" does not exist.
```

One error instead of six, and it is the tablespace. The five role errors are gone because the roles exist now.

```console runnable
$ psql -w $P2 -d shop -c "select relname, pg_get_userbyid(relowner) as owner, coalesce(spcname, 'pg_default') as tablespace from pg_class c join pg_namespace n on n.oid = c.relnamespace left join pg_tablespace t on t.oid = c.reltablespace where n.nspname = 'app' and relkind = 'r' order by 1"
 relname  |   owner   | tablespace 
----------+-----------+------------
 customer | app_owner | pg_default
 orders   | app_owner | pg_default
(2 rows)
```

```console runnable
$ psql -w $P2 -d shop -tAq -c "select unnest(relacl)::text from pg_class where relname = 'customer'"
app_owner=arwdDxtm/app_owner
app_read=r/app_owner
```

The tables are owned by `app_owner`, and the access list on the table shows `app_owner` with everything and `app_read` with `r` for read, granted by `app_owner`. The only thing still wrong is that `customer` is in `pg_default` instead of `fast`.

## The tablespace is a path on a machine

Here is the line that failed, as the dump writes it.

```console runnable
$ grep -n 'CREATE TABLESPACE' g.sql
55:CREATE TABLESPACE fast OWNER learner LOCATION '/home/learner/lab/ga/ts1';
```

A tablespace is a name in the catalog pointing at a directory on the machine, and the dump records the directory as an absolute path. That path has to be restorable on the machine doing the restore, which gives two failures and no magic.

If the directory does not exist, the create is refused outright.

```console runnable
$ psql -w $P2 -c "create tablespace fast location '/home/learner/lab/ga/nothere'"; echo "exit $?"
ERROR:  directory "/home/learner/lab/ga/nothere" does not exist
exit 1
```

If the directory exists but another cluster is already using it, which is what happened above, the create is refused as well. Two clusters cannot share a tablespace directory, because each one puts a subdirectory named after its catalog version inside it, and both would want the same name.

So on the restoring machine, make the directory and create the tablespace yourself before restoring the globals, at whatever path is right there.

```console runnable
$ mkdir -p ts2
```

```console runnable
$ psql -w $P2 -c "create tablespace fast location '/home/learner/lab/ga/ts2'"; echo "exit $?"
CREATE TABLESPACE
exit 0
```

Now the name exists and anything pointing at it works, including moving the table that should have been there in the first place.

```console runnable
$ psql -w $P2 -d shop -c "alter table app.customer set tablespace fast"
ALTER TABLE
```

The other way out is to decide that the tablespace is not part of the backup at all.

```console runnable
$ pg_dumpall --no-tablespaces -f nots.sql; echo "exit $?"
exit 0
```

```console runnable
$ grep -cE 'CREATE TABLESPACE|default_tablespace' nots.sql; echo "exit $?"
0
exit 1
```

`--no-tablespaces` removes both halves of the problem at once: there is no `CREATE TABLESPACE` in the globals, and no `SET default_tablespace` in the per database parts, so every object lands in the default tablespace with no error anywhere. For a restore onto a different machine with a different set of disks, which is the usual case, that is the switch to reach for. The same switch exists on `pg_dump`.

## The whole cluster in one file

With no switches at all, `pg_dumpall` writes the globals and then every database.

```console runnable
$ pg_dumpall -f all.sql; echo "exit $?"
exit 0
```

```console runnable
$ wc -l all.sql
1080 all.sql
```

```console runnable
$ stat -c '%s' all.sql
17072
```

One thousand and eighty lines, seventeen kilobytes. The map of it is in its comments.

```console runnable
$ grep -nE '^-- (Roles|User Config|Role memberships|Tablespaces|Databases|Database |PostgreSQL)' all.sql
2:-- PostgreSQL database cluster dump
13:-- Roles
26:-- User Configurations
30:-- User Config "app_owner"
36:-- User Config "app_read"
43:-- Role memberships
52:-- Tablespaces
61:-- Databases
65:-- Database "template1" dump
71:-- PostgreSQL database dump
92:-- PostgreSQL database dump complete
98:-- Database "postgres" dump
104:-- PostgreSQL database dump
125:-- PostgreSQL database dump complete
131:-- Database "reports" dump
135:-- PostgreSQL database dump
181:-- PostgreSQL database dump complete
187:-- Database "shop" dump
191:-- PostgreSQL database dump
1072:-- PostgreSQL database dump complete
1078:-- PostgreSQL database cluster dump complete
```

The first sixty lines are the globals, exactly the file from the previous section. Then one section per database, each one introduced by a `-- Database "name" dump` comment and containing a complete `pg_dump` output with its own opening and closing comment. The databases come in the order the catalog returns them, with the templates first.

The statements that stitch them together are these.

```console runnable
$ grep -nE '^(.connect|CREATE DATABASE|ALTER DATABASE|COMMENT ON DATABASE)' all.sql
68:\connect template1
101:\connect postgres
159:CREATE DATABASE reports WITH TEMPLATE = template0 ENCODING = 'UTF8' LOCALE_PROVIDER = libc LOCALE = 'C.utf8';
162:ALTER DATABASE reports OWNER TO app_owner;
165:\connect reports
215:CREATE DATABASE shop WITH TEMPLATE = template0 ENCODING = 'UTF8' LOCALE_PROVIDER = libc LOCALE = 'C';
218:ALTER DATABASE shop OWNER TO app_owner;
221:\connect shop
240:COMMENT ON DATABASE shop IS 'the lab shop';
247:ALTER DATABASE shop SET statement_timeout TO '30s';
248:ALTER DATABASE shop SET search_path TO 'app, public';
253:\connect shop
```

`template1` and `postgres` get a `\connect` and no `CREATE DATABASE`, because every cluster already has them; whatever somebody put in them is dumped into the existing database. The two real databases get a `CREATE DATABASE` with their encoding and locale, an `ALTER DATABASE` for the owner, and then a `\connect`. The second `\connect shop` is `pg_dump --create` reconnecting after the database properties have been set.

Note what is not there: no `CREATE DATABASE template0`. `pg_dumpall` never dumps `template0`, because it is meant to be the pristine template and anything in it would be a mistake.

A third cluster, and the whole file into it.

```console runnable
$ initdb -D pg3 -U learner --locale=C --encoding=UTF8 > initdb3.log 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ printf "autovacuum = off\nlog_line_prefix = ''\n" >> pg3/postgresql.conf
```

```console runnable
$ mkdir -p sock3
```

```console runnable
$ pg_ctl -D pg3 -l pg3.log -o "-p 5817 -k /home/learner/lab/ga/sock3" start | tail -1
server started
```

```console runnable
$ P3="-h /home/learner/lab/ga/sock3 -p 5817"
```

```console runnable
$ psql -w $P3 -d postgres -f all.sql > a3.out 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ grep -cE 'ERROR' a3.out
3
```

```console runnable
$ grep -E 'ERROR|DETAIL' a3.out
psql:all.sql:20: ERROR:  role "learner" already exists
psql:all.sql:55: ERROR:  directory "/home/learner/lab/ga/ts1/PG_18_202506291" already in use as a tablespace
psql:all.sql:277: ERROR:  invalid value for parameter "default_tablespace": "fast"
DETAIL:  Tablespace "fast" does not exist.
```

Three errors, and all three are now familiar. The bootstrap superuser already exists. The tablespace directory is in use by the cluster the dump came from. And because the tablespace was not created, the `SET default_tablespace` inside the `shop` section failed, which is the same error as before.

Nothing else went wrong. Here is the restored cluster.

```console runnable
$ psql -w $P3 -c "select datname, pg_get_userbyid(datdba) as owner, datcollate from pg_database order by 1"
  datname  |   owner   | datcollate 
-----------+-----------+------------
 postgres  | learner   | C
 reports   | app_owner | C.utf8
 shop      | app_owner | C
 template0 | learner   | C
 template1 | learner   | C
(5 rows)
```

Both databases, with their owners and their collations, including the one created from `template0` with `C.utf8`.

```console runnable
$ psql -w $P3 -d shop -tAq -c "select count(*) from app.customer"
200
```

```console runnable
$ psql -w $P3 -d shop -c "select relname, pg_get_userbyid(relowner) as owner, coalesce(spcname, 'pg_default') as tablespace from pg_class c join pg_namespace n on n.oid = c.relnamespace left join pg_tablespace t on t.oid = c.reltablespace where n.nspname = 'app' and relkind = 'r' order by 1"
 relname  |   owner   | tablespace 
----------+-----------+------------
 customer | app_owner | pg_default
 orders   | app_owner | pg_default
(2 rows)
```

```console runnable
$ psql -w $P3 -c "select coalesce(r.rolname, '-') as role, d.datname, s.setconfig from pg_db_role_setting s left join pg_authid r on r.oid = s.setrole join pg_database d on d.oid = s.setdatabase order by 1"
   role   | datname |                       setconfig                       
----------+---------+-------------------------------------------------------
 -        | shop    | {statement_timeout=30s,"search_path=\"app, public\""}
 app_read | shop    | {work_mem=8MB}
(2 rows)
```

```console runnable
$ psql -w $P3 -d shop -tAq -c "select shobj_description(oid, 'pg_database') from pg_database where datname = 'shop'"
the lab shop
```

Two hundred rows, the tables owned by the right role, both database settings and the role and database setting, and the comment. Everything in the lab came back except the tablespace, and the tablespace failed for a reason that has nothing to do with the dump.

## Choosing databases

A cluster with forty databases where one of them is a hundred gigabytes of logs is a cluster where `pg_dumpall` on its own is the wrong tool. There are two ways to leave a database out.

```console runnable
$ pg_dumpall --exclude-database=reports -f noreports.sql; echo "exit $?"
exit 0
```

```console runnable
$ grep -nE '^(.connect|CREATE DATABASE)' noreports.sql
68:\connect template1
101:\connect postgres
159:CREATE DATABASE shop WITH TEMPLATE = template0 ENCODING = 'UTF8' LOCALE_PROVIDER = libc LOCALE = 'C';
165:\connect shop
197:\connect shop
```

`--exclude-database` takes a pattern, and it can be given more than once. The excluded database is simply not there: no `CREATE DATABASE`, no `\connect`, no contents.

The other way is a filter file, the same mechanism the previous lesson used on `pg_restore`.

```console runnable
$ printf '%s\n' 'exclude database reports' > fdb.txt; cat fdb.txt
exclude database reports
```

```console runnable
$ pg_dumpall --filter=fdb.txt -f f1.sql; echo "exit $?"
exit 0
```

```console runnable
$ grep -cE '^.connect' f1.sql
4
```

Four `\connect` lines, which is `template1`, `postgres` and the two for `shop`. The filter did what the switch did.

The filter file here has one restriction worth knowing about.

```console runnable
$ printf '%s\n' 'include database shop' > fdb2.txt
```

```console runnable
$ pg_dumpall --filter=fdb2.txt -f f2.sql > f2.out 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ cat f2.out
pg_dumpall: error: invalid format in filter read from file "fdb2.txt" on line 1: include filter for "database" is not allowed
```

An `include database` line is refused. Think about why: a dump of everything with one database included would be a contradiction, since the dump is of a cluster and the other databases are either in it or not. Exclusion is the only direction that means anything, and the program says so by name and line number. To dump a single database, use `pg_dump --create` on that database, which is what the section above was about.

## Dropping what is there first

`-c` adds the drops, and `--if-exists` makes them tolerate the objects not being there, exactly as on `pg_restore`.

```console runnable
$ pg_dumpall -c --if-exists -f allc.sql; echo "exit $?"
exit 0
```

```console runnable
$ grep -nE '^DROP' allc.sql
16:DROP DATABASE IF EXISTS reports;
17:DROP DATABASE IF EXISTS shop;
24:DROP TABLESPACE IF EXISTS fast;
31:DROP ROLE IF EXISTS app_owner;
32:DROP ROLE IF EXISTS app_read;
33:DROP ROLE IF EXISTS learner;
34:DROP ROLE IF EXISTS reporting;
115:DROP DATABASE template1;
210:DROP DATABASE postgres;
```

The order is the order a restore needs. The databases go first, because a role cannot be dropped while it owns a database. Then the tablespace, then the roles. All of those are `IF EXISTS` and therefore silent on a fresh cluster.

The last two lines are a trap.

```console runnable
$ grep -n -A1 'datistemplate = false' allc.sql
114:UPDATE pg_catalog.pg_database SET datistemplate = false WHERE datname = 'template1';
115-DROP DATABASE template1;
```

`template1` is dropped and recreated, which is how a `pg_dumpall` restore reproduces whatever somebody put in `template1`. Dropping a template database is refused by the server, so the dump first turns the template flag off with an `UPDATE` on `pg_catalog.pg_database`, which is one of the few places in Postgres where the supplied tooling writes to a catalog directly. The `postgres` database gets the same treatment a hundred lines later, and that one cannot work at all when the restore is running inside `postgres`, because a session cannot drop the database it is connected to. The practical answer is to run a `-c` restore from a session connected somewhere else, or to accept the error.

While the subject is things that cannot be done, here is the one that catches people who have read about `--single-transaction`.

```console runnable
$ psql -w $P3 -d shop --single-transaction -c "create database zz" > ct.out 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ cat ct.out
ERROR:  CREATE DATABASE cannot run inside a transaction block
```

`CREATE DATABASE` cannot run inside a transaction block, so a `pg_dumpall` output can never be restored as a single transaction. The previous lesson's advice, that a restore which must not half happen should use one transaction, applies to one database and not to a cluster. A cluster restore is many transactions whatever you do, and the way to make it stop at the first problem is the other switch.

```console runnable
$ psql -w $P3 -d postgres -v ON_ERROR_STOP=1 -f all.sql > st.out 2>&1; echo "exit $?"
exit 3
```

```console runnable
$ tail -2 st.out
SET
psql:all.sql:16: ERROR:  role "app_owner" already exists
```

`ON_ERROR_STOP` gives exit status three and stops at the first error, which on a second restore into the same cluster is a role that already exists. That is the switch to use when the restore is going into a cluster that is supposed to be empty, because then any error at all is news.

## The name of the superuser doing the restore

Back to the one line in the globals dump that was flagged earlier.

```console runnable
$ grep -n 'GRANTED BY' g.sql
46:GRANT reporting TO app_read WITH INHERIT TRUE GRANTED BY learner;
```

`GRANTED BY learner` records who granted the membership, and a grant can only be made by the role that holds the admin option on the role being granted, or by that role itself. On the cluster this dump came from, and on any cluster whose bootstrap superuser is also called `learner`, the line works because the role doing the restore is the role named. On a cluster whose superuser has a different name, it does not.

A fourth cluster, built with a superuser called `admin`.

```console runnable
$ initdb -D pg5 -U admin --locale=C --encoding=UTF8 > initdb5.log 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ printf "autovacuum = off\nlog_line_prefix = ''\n" >> pg5/postgresql.conf
```

```console runnable
$ mkdir -p sock5
```

```console runnable
$ pg_ctl -D pg5 -l pg5.log -o "-p 5819 -k /home/learner/lab/ga/sock5" start | tail -1
server started
```

```console runnable
$ P5="-h /home/learner/lab/ga/sock5 -p 5819 -U admin"
```

```console runnable
$ psql -w $P5 -d postgres -v ON_ERROR_STOP=1 -f all.sql > st3.out 2>&1; echo "exit $?"
exit 3
```

```console runnable
$ tail -3 st3.out
ALTER ROLE
psql:all.sql:46: ERROR:  permission denied to grant privileges as role "learner"
DETAIL:  The grantor must have the ADMIN option on role "reporting".
```

Exit status three, and the restore stopped at line forty six with `permission denied to grant privileges as role "learner"`, whose detail line says the grantor must have the admin option on `reporting`. Being a superuser is not enough: the `GRANTED BY` clause names a grantor, and `admin` cannot act as `learner` for this purpose even though `learner` was created two lines earlier by the same script.

```console runnable
$ psql -w $P5 -c "select rolname from pg_roles where rolname not like 'pg_%' order by 1"
  rolname  
-----------
 admin
 app_owner
 app_read
 learner
 reporting
(5 rows)
```

```console runnable
$ psql -w $P5 -tAq -c "select count(*) from pg_database"
3
```

The roles and their settings are all there, because they come before the memberships, and no database was created at all, because the stop happened first. There is no switch that removes the `GRANTED BY` clause. The ways out are to restore under a superuser with the same name as the one that took the dump, which is the reason production clusters keep the same bootstrap superuser name everywhere, or to let the error happen and recreate the memberships by hand afterwards.

Without `ON_ERROR_STOP` this is one error in the middle of a long restore, and what it costs is a role that is no longer a member of its group. A member of a group role is usually how an application gets its read access, so the application is still broken after a restore that looked like it worked. It is worth grepping a restore log for the word `GRANT` before declaring the restore good.

## Which database it connects to

`pg_dumpall` has to connect somewhere to read the shared catalogs, and it does not read them from a file. By default it connects to `postgres`, and if that fails it tries `template1`. Take both away.

```console runnable
$ psql -w -d shop -c "alter database postgres allow_connections = false"
ALTER DATABASE
```

```console runnable
$ psql -w -d shop -c "alter database template1 allow_connections = false"
ALTER DATABASE
```

```console runnable
$ pg_dumpall -g -f gq.sql > gq.out 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ cat gq.out
pg_dumpall: error: connection to server on socket "/home/learner/lab/ga/.s.PGSQL.5815" failed: FATAL:  database "template1" is not currently accepting connections
```

The error names `template1`, because that was the second attempt, and the exit status is one. Nothing was written.

```console runnable
$ pg_dumpall -l shop -g -f gq.sql; echo "exit $?"
exit 0
```

```console runnable
$ grep -c '^CREATE ROLE' gq.sql
4
```

`-l` names the database to connect to for the globals, and with it the dump works and holds the same four roles. On a cluster where somebody dropped the `postgres` database, which is a perfectly legal thing to do, every `pg_dumpall` in every script needs that switch. It is also `--database`, and it has no effect on what gets dumped: the connection is only the way in.

Put the cluster back as it was.

```console runnable
$ psql -w -d shop -c "alter database postgres allow_connections = true"
ALTER DATABASE
```

```console runnable
$ psql -w -d shop -c "alter database template1 allow_connections = true"
ALTER DATABASE
```

## No archive, and the pair to use instead

The formats lesson spent its length on what the custom and directory formats buy. None of it is available here.

```console runnable
$ pg_dumpall -F c -f x.dump > fc.out 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ cat fc.out
/usr/lib/postgresql/18/bin/pg_dumpall: invalid option -- 'F'
pg_dumpall: hint: Try "pg_dumpall --help" for more information.
```

There is no format switch at all. `pg_dumpall` writes SQL text to a file or to standard output, and that is the only thing it does. So there is no table of contents, no selective restore, no parallel dump, no parallel restore, and no compression except by piping the output through a compressor. For a cluster of any size, dumping all of it into one text file is the slowest option available and produces the one artifact that cannot be restored in part.

Which is why the pattern worth remembering is not `pg_dumpall` on its own. It is the globals from `pg_dumpall` and each database from `pg_dump` in a format with an archive.

```console runnable
$ pg_dumpall -g -f globals.sql; echo "exit $?"
exit 0
```

```console runnable
$ pg_dump -F c -d shop -f shop.dump; echo "exit $?"
exit 0
```

```console runnable
$ pg_dump -F c -d reports -f reports.dump; echo "exit $?"
exit 0
```

```console runnable
$ stat -c '%s %n' globals.sql shop.dump reports.dump
1575 globals.sql
7339 shop.dump
894 reports.dump
```

Fifteen hundred bytes of globals and one archive per database. The globals file is restored first with `psql`, and then each database is restored with `pg_restore`, which means parallel jobs, selective restores, and the choice to leave one database out by simply not restoring its file. The only thing given up against a single `pg_dumpall` file is that there are now three files instead of one, which is what a backup script is for.

## The same job in MySQL

MySQL has the same division, accounts and grants on one side and databases on the other, and no program that writes the first side as statements. A small lab, built the same shape as the Postgres one.

```console runnable
$ mysql -e "drop database if exists ga_shop; create database ga_shop default character set utf8mb4 collate utf8mb4_0900_ai_ci"; echo "exit $?"
exit 0
```

```console runnable
$ mysql ga_shop -e "create table customer (id int primary key, name varchar(40)); insert into customer values (1, 'a'), (2, 'b')"; echo "exit $?"
exit 0
```

An account with a connection limit, and a role, which MySQL has had since 8.0 and which is an account that nobody logs in as.

```console runnable
$ mysql -e "drop role if exists ga_reporting; create role ga_reporting; drop user if exists ga_read@localhost; create user ga_read@localhost identified by 'labpass' with max_user_connections 5"; echo "exit $?"
exit 0
```

```console runnable
$ mysql -e "grant select on ga_shop.* to ga_read@localhost; grant ga_reporting to ga_read@localhost"; echo "exit $?"
exit 0
```

A dump of the database is the database and nothing else.

```console runnable
$ mysqldump ga_shop > m1.sql; echo "exit $?"
exit 0
```

```console runnable
$ grep -cE '^(CREATE DATABASE|USE |CREATE USER|GRANT)' m1.sql; echo "exit $?"
0
exit 1
```

Zero lines that create a database, select one, create a user or grant anything, and `grep` exits one. The same hole, for the same reason.

The equivalent of `pg_dump --create` is `--databases`, which is also what turns a single argument into a list of them.

```console runnable
$ mysqldump --databases ga_shop > m2.sql; echo "exit $?"
exit 0
```

```console runnable
$ grep -nE '^(CREATE DATABASE|USE )' m2.sql | cut -c 1-110
22:CREATE DATABASE /*!32312 IF NOT EXISTS*/ `ga_shop` /*!40100 DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_0
24:USE `ga_shop`;
```

A `CREATE DATABASE IF NOT EXISTS` with the character set and collation, and a `USE` to switch into it, which is `\connect` by another name. Note that the character set and the collation are all there is: MySQL has no settings attached to a database, so there is no equivalent of the `ALTER DATABASE ... SET` lines, and the only database level properties in a dump are the two in that line.

Now the accounts. On this server there is no switch for them.

```console runnable
$ mysqldump --system=users > m3.out 2>&1; echo "exit $?"
exit 7
```

```console runnable
$ cat m3.out
mysqldump: [ERROR] unknown variable 'system=users'.
```

The program on this machine has no such option, and says so and exits seven. So the accounts have to come out of the place they are stored, which is a schema called `mysql` holding ordinary tables.

```console runnable
$ mysqldump --no-data mysql > ms.sql; echo "exit $?"
exit 0
```

```console runnable
$ grep -cE '^CREATE TABLE' ms.sql
36
```

```console runnable
$ grep -oE '^CREATE TABLE .[a-z_]+.' ms.sql | head -10
CREATE TABLE `columns_priv`
CREATE TABLE `component`
CREATE TABLE `db`
CREATE TABLE `default_roles`
CREATE TABLE `engine_cost`
CREATE TABLE `func`
CREATE TABLE `global_grants`
CREATE TABLE `help_category`
CREATE TABLE `help_keyword`
CREATE TABLE `help_relation`
```

Thirty six tables, of which the first ten are shown. Some of them are the grant tables, `user` and `db` and `global_grants` and `role_edges` and `tables_priv` and `columns_priv` and the rest; others are the help text the `help` command reads, and the optimizer cost constants. Backing up the accounts means backing up that schema.

```console runnable
$ mysqldump --databases mysql --flush-privileges > mp.sql; echo "exit $?"
exit 0
```

```console runnable
$ wc -l mp.sql
1080 mp.sql
```

```console runnable
$ stat -c '%s' mp.sql | awk '{printf "%d KB\n", $1 / 1024}'
1183 KB
```

One thousand and eighty lines and more than a megabyte, almost all of which is the help text. The rows that matter are these.

```console runnable
$ for N in user db global_grants role_edges tables_priv columns_priv; do printf '%s %s\n' "$N" "$(grep -c "^INSERT INTO .$N." mp.sql)"; done
user 1
db 1
global_grants 1
role_edges 1
tables_priv 1
columns_priv 0
```

One row in `user` is the one account; one row in `db` is its database level grant; one in `global_grants` is its usage; one in `role_edges` is the membership in the role; one in `tables_priv` is a table grant; and `columns_priv` is empty because nothing in the lab grants on a column. Those rows are not statements, they are the catalog as rows, which is the whole difference from `pg_dumpall -g`.

That difference has a cost. A restore of this file writes rows straight into the grant tables, so the tables have to have the same columns as the server they came from, which means the same major version. Postgres dumps `CREATE ROLE ... LOGIN NOCREATEDB` and lets the new server interpret it; MySQL dumps the bytes of a row in `mysql.user`. The second one does not survive an upgrade, and the switch at the end of the dump is the acknowledgement that it is a special case.

```console runnable
$ grep -n 'FLUSH PRIVILEGES' mp.sql
1068:/*! FLUSH PRIVILEGES */;
```

`FLUSH PRIVILEGES` tells the running server to read the grant tables again, because it keeps them in memory and a direct write to the tables is invisible until it does. Nothing like it exists in Postgres, where a `CREATE ROLE` is an ordinary transaction.

The whole server at once includes that schema.

```console runnable
$ mysqldump --all-databases --no-data > ma.sql; echo "exit $?"
exit 0
```

```console runnable
$ grep -E '^-- Current Database' ma.sql
-- Current Database: `mysql`
-- Current Database: `ga_shop`
-- Current Database: `learner`
```

Three databases, and `mysql` is one of them, so `--all-databases` is the closest thing here to `pg_dumpall` with no switches. It also means that anybody who has ever run `--all-databases` has a copy of every password hash on the server in that file, which is worth knowing before deciding where the file goes.

The readable route for one account is the server's own two statements.

```console runnable
$ mysql -NB -e "show create user ga_read@localhost" | sed -E 's/ AS .*/ AS <the hash>/'
CREATE USER `ga_read`@`localhost` IDENTIFIED WITH 'caching_sha2_password' AS <the hash>
```

```console runnable
$ mysql -NB -e "show grants for ga_read@localhost"
GRANT USAGE ON *.* TO `ga_read`@`localhost`
GRANT SELECT ON `ga_shop`.* TO `ga_read`@`localhost`
GRANT `ga_reporting`@`%` TO `ga_read`@`localhost`
```

`show create user` gives the account as the statement that would create it, with the hash where the password would be, and `show grants` gives its privileges as the statements that would grant them, including the role membership. A backup script that loops over `select user, host from mysql.user` and collects those two outputs produces something very close to `pg_dumpall -g`: text that a different major version can read. It is more work than one switch, and it is the thing to do if the restore might not be onto the same version.

## The same job in SQLite

SQLite has no roles, no grants, no tablespaces and no cluster, so three quarters of this lesson does not apply. The file is the database and the operating system decides who may open it.

It does have globals of a kind, and they are easy to lose. Four of them are set on a new file here.

```console runnable
$ sqlite3 g1.db "pragma page_size = 8192; pragma journal_mode = wal; pragma user_version = 7; pragma application_id = 9; create table t (id integer primary key, v text); insert into t select value, 'v' || value from generate_series(1, 300);"
wal
```

```console runnable
$ sqlite3 g1.db "pragma page_size; pragma journal_mode; pragma user_version; pragma application_id; select count(*) from t;"
8192
wal
7
9
300
```

An eight kilobyte page size, write ahead logging, and two numbers that applications use to recognise their own files, the user version and the application id. Then three hundred rows, and a dump.

```console runnable
$ sqlite3 g1.db ".dump" > d.sql; echo "exit $?"
exit 0
```

```console runnable
$ wc -l d.sql
304 d.sql
```

```console runnable
$ head -4 d.sql
PRAGMA foreign_keys=OFF;
BEGIN TRANSACTION;
CREATE TABLE t (id integer primary key, v text);
INSERT INTO t VALUES(1,'v1');
```

The dump opens with `PRAGMA foreign_keys=OFF`, which is an instruction to the session doing the restore and not a recorded setting, then a transaction, then the schema and the rows. Look for the four settings in it.

```console runnable
$ grep -cE 'page_size|journal_mode|user_version|application_id' d.sql; echo "exit $?"
0
exit 1
```

None of them. A dump describes the tables and the rows, and every one of those four is a property of the file. Reload it and see.

```console runnable
$ sqlite3 g2.db ".read d.sql"; echo "exit $?"
exit 0
```

```console runnable
$ sqlite3 g2.db "pragma page_size; pragma journal_mode; pragma user_version; pragma application_id; select count(*) from t;"
4096
delete
0
0
300
```

The rows all came back. The page size is the four kilobyte default, the journal mode is the rollback journal default, and both of the application's own numbers are zero. For an application that checks the application id before opening a file, the restored database is not its file.

The fix is to set them around the reload, in one connection, because the page size can only be set on a database with nothing in it.

```console runnable
$ printf 'pragma page_size = 8192;\n.read d.sql\npragma journal_mode = wal;\npragma user_version = 7;\npragma application_id = 9;\n' | sqlite3 g4.db
wal
```

```console runnable
$ sqlite3 g4.db "pragma page_size; pragma journal_mode; pragma user_version; pragma application_id; select count(*) from t;"
8192
wal
7
9
300
```

```console runnable
$ stat -c '%s %n' g1.db g2.db g4.db
16384 g1.db
8192 g2.db
16384 g4.db
```

Eight kilobytes again, write ahead logging again, both numbers back, three hundred rows. The one that has to come first is the page size; the other three can be set at any point.

Which is the SQLite version of the lesson. There are no roles to lose, but there is a short list of things about the file that a dump does not carry, and the only backup that keeps them without being told is a copy of the file.

## What to remember

A dump of a database holds no roles, no memberships, no tablespaces, no database settings and no database privileges, because none of those live in a database.

A restore of such a dump where those are missing exits zero, loads every row, and leaves the tables owned by whoever ran the restore with no grants on them.

`pg_dumpall -g` writes the roles, their settings, their memberships and the tablespaces, and nothing else. `-r` is the first three of those, `-t` is the last.

`--no-role-passwords` is the switch for a globals dump that somebody other than the server is going to read.

A setting attached to a role and a database together is in neither the globals dump nor a plain dump of the database; it is in `pg_dump --create`.

`pg_dump --create` is the switch that makes a dump carry the database itself, with its encoding, locale, owner, comment, settings and privileges.

The three pieces that make a complete cluster are the globals, the database properties and the database contents, and the second one comes free with `--create`.

A globals restore always reports the bootstrap superuser as already existing, and that error is harmless because the `ALTER ROLE` after it still applies the attributes.

A tablespace is an absolute path on a machine, so a globals restore fails unless that directory exists and is unused, and `--no-tablespaces` is how to stop caring.

`GRANTED BY` on a membership means a cluster restored under a differently named superuser loses its role memberships, with one error in the middle of the log.

`pg_dumpall` output cannot be restored in one transaction, because `CREATE DATABASE` cannot run inside one.

`pg_dumpall` has no archive format, no parallelism and no selective restore, so the pattern worth using is its globals plus one `pg_dump -F c` per database.

In MySQL the accounts are rows in the `mysql` schema, so backing them up means dumping that schema, which ties the backup to the major version, and `show create user` with `show grants` is the portable alternative.

In SQLite the things a dump loses are the page size, the journal mode, the user version and the application id, and a copy of the file is the backup that keeps them.

```quiz
id: ga-q1
question: "A plain pg_dump of a database is restored into a brand new cluster that has no roles. What happens?"
options:
  - text: "Every row is loaded, the exit status is zero, and the tables end up owned by the role that ran the restore with no grants on them"
    correct: true
  - text: "The restore refuses to start, because the dump names roles that do not exist"
    why: "Nothing checks the dump up front. The statements run one by one and only the ones that name a missing role fail."
  - text: "The roles are created automatically with no attributes, because the dump refers to them"
    why: "A dump of a database never creates a role. That is what pg_dumpall is for."
  - text: "The rows are loaded but the tables are left with no owner at all"
    why: "Every table has an owner. The failed ALTER OWNER means the owner stays whoever created it, which is the restoring role."
explain: "The ALTER ... OWNER TO and GRANT statements fail, and every other statement succeeds, so the data arrives and the access does not."
```

```quiz
id: ga-q2
question: "Which of these is in `pg_dumpall -g` output?"
options:
  - text: "A GRANT of one role to another, with the role that granted it recorded in the line"
    correct: true
  - text: "The CREATE DATABASE statements for every database in the cluster"
    why: "Those are in a full pg_dumpall or in pg_dump --create. The -g switch means globals only, no databases."
  - text: "The ALTER DATABASE ... SET statements for each database"
    why: "A database setting belongs to a database, so it is dumped with that database by pg_dump --create."
  - text: "The contents of template1"
    why: "That is a database, and -g dumps no databases at all."
explain: "The four sections of a globals dump are the roles, their settings, their memberships and the tablespaces."
```

```quiz
id: ga-q3
question: "A role has a setting that was applied with `alter role app_read in database shop set work_mem`. Which file carries it?"
options:
  - text: "pg_dump --create of the shop database"
    correct: true
  - text: "pg_dumpall -g, because it is attached to a role"
    why: "The globals dump carries only the settings that are attached to a role alone. A row naming a database as well is left to that database."
  - text: "A plain pg_dump of shop, because it is attached to that database"
    why: "A plain dump carries nothing about the database itself, settings included."
  - text: "pg_dumpall -r, because it is a role setting"
    why: "-r is the roles half of -g and has the same boundary."
explain: "A setting attached to a role and a database at once belongs to neither half on its own, and it is dumped by pg_dump --create."
```

```quiz
id: ga-q4
question: "What does `--no-role-passwords` change in a globals dump?"
options:
  - text: "The PASSWORD clause is left out entirely, so the roles are created with every other attribute and cannot log in"
    correct: true
  - text: "The password verifier is replaced by the plain text password"
    why: "The plain text password is not stored anywhere, so no program can put it in a dump."
  - text: "The roles are not dumped at all"
    why: "The roles are dumped with all their other attributes. Only the password is dropped."
  - text: "The verifier is encrypted with the dump's restrict key"
    why: "There is no such mechanism. The clause is simply omitted."
explain: "It is the switch for a globals dump a person is going to read, and the wrong one for the copy that has to restore a working cluster."
```

```quiz
id: ga-q5
question: 'A globals restore on a fresh cluster reports `role "postgres" already exists`. What should be done?'
options:
  - text: "Nothing. The ALTER ROLE on the next line still applies the attributes, so the role ends up correct"
    correct: true
  - text: "Drop the role first and run the restore again"
    why: "The bootstrap superuser owns the system catalogs and cannot be dropped."
  - text: "Add --if-exists so the create is skipped"
    why: "--if-exists affects the drops that -c adds, not the creates."
  - text: "Restore the globals as a different user"
    why: "The error is about the role existing in the cluster, not about who is connected."
explain: "Every cluster has a bootstrap superuser, so a globals dump always tries to create one that is already there, and the dump splits create from alter precisely so the attributes still arrive."
```

```quiz
id: ga-q6
question: "A globals dump holds `CREATE TABLESPACE fast OWNER dba LOCATION '/mnt/fast'` and is restored on a machine with no /mnt/fast. What happens?"
options:
  - text: "The create is refused because the directory does not exist, and every object that was in that tablespace lands in the default one with an error"
    correct: true
  - text: "The directory is created, since the restoring user is a superuser"
    why: "The server never creates a tablespace location. The directory has to be there first."
  - text: "The tablespace is created as a name with no storage behind it"
    why: "A tablespace is a name pointing at a directory. There is nothing to create without the directory."
  - text: "The restore stops, because a missing tablespace is fatal"
    why: "It is one error among others unless ON_ERROR_STOP is in force."
explain: "The two tablespace failures on a restore are a directory that is not there and a directory another cluster is already using, and --no-tablespaces avoids both."
```

```quiz
id: ga-q7
question: "Why can a pg_dumpall output not be restored with psql --single-transaction?"
options:
  - text: "CREATE DATABASE cannot run inside a transaction block"
    correct: true
  - text: "The file is too large to hold in one transaction"
    why: "Size is not the reason. A single database restore of any size can be one transaction."
  - text: "psql refuses --single-transaction when the file contains \\connect"
    why: "psql does not inspect the file. The refusal comes from the server, on the first CREATE DATABASE."
  - text: "The globals are written outside any transaction by design"
    why: "Roles and tablespaces are created by ordinary transactional statements."
explain: "A cluster restore is many transactions whatever you do, and the way to make it stop at the first problem is ON_ERROR_STOP, which exits three."
```

```quiz
id: ga-q8
question: "A cluster dumped from a server whose superuser is called postgres is restored on a server whose superuser is called admin. Which part fails?"
options:
  - text: "The role memberships, because each GRANT names the original grantor in a GRANTED BY clause"
    correct: true
  - text: "The role creations, because only the matching superuser may create roles"
    why: "Any superuser may create roles. The creations succeed."
  - text: "The database creations, because the owner is recorded by name"
    why: "The owning roles are created earlier in the same file, so ALTER DATABASE OWNER TO works."
  - text: "Nothing. A superuser may do anything in its own cluster"
    why: "A GRANTED BY clause names a grantor, and being a superuser does not let one role act as another for that clause."
explain: "There is no switch that drops the clause, which is why production clusters keep the same bootstrap superuser name everywhere."
```

```quiz
id: ga-q9
question: "Where are a MySQL server's accounts and grants when a backup is taken?"
options:
  - text: "In tables in the mysql schema, so they are dumped as rows and the restore needs the same major version"
    correct: true
  - text: "In a file beside the data directory that mysqldump copies"
    why: "There is no such file. The grant tables are tables."
  - text: "In the output of mysqldump for every database, like a Postgres dump of each database"
    why: "A dump of a database holds no accounts at all, exactly as in Postgres."
  - text: "Nowhere. MySQL accounts cannot be backed up"
    why: "They can, in three ways. Dumping the mysql schema is the direct one."
explain: "The portable alternative is show create user with show grants per account, which produces statements rather than rows."
```

```task
id: ga-left
title: "What the dump left behind"
goal: |
  In this folder, build a cluster on port 5820 with autovacuum off, and in it create a role called t_owner that can log in, a role called t_read that can log in, and a database called t_shop owned by t_owner with a statement timeout of 12s set on the database, a comment reading the test shop, and a table called reading in the public schema with 100 rows, owned by t_owner, with select granted on it to t_read. Dump that database with pg_dump into plain.sql and with pg_dump --create into created.sql. Then write four files.

  1. `plain.txt` -- how many lines of plain.sql start with CREATE ROLE, CREATE DATABASE, CREATE TABLESPACE, ALTER DATABASE or COMMENT ON DATABASE, the number only.
  2. `created.txt` -- how many lines of created.sql start with CREATE DATABASE, ALTER DATABASE or COMMENT ON DATABASE, the number only.
  3. `globals.txt` -- how many CREATE ROLE lines a globals dump of that cluster holds, the number only.
  4. `bare.txt` -- build a second cluster on port 5821 with nothing in it, create an empty database called t_shop there, restore plain.sql into it, and write the number of error lines on the first line and the owner of the reading table on the second.
folder: /home/learner/lab/ga-lab/left
setup: |
  mkdir -p /home/learner/lab/ga-lab/left
  rm -f /home/learner/lab/ga-lab/left/plain.txt /home/learner/lab/ga-lab/left/created.txt /home/learner/lab/ga-lab/left/globals.txt /home/learner/lab/ga-lab/left/bare.txt
  if [ -f /home/learner/lab/ga-lab/left/pg/postmaster.pid ]; then pg_ctl -D /home/learner/lab/ga-lab/left/pg -m immediate stop > /dev/null 2>&1; fi
  if [ -f /home/learner/lab/ga-lab/left/pg2/postmaster.pid ]; then pg_ctl -D /home/learner/lab/ga-lab/left/pg2 -m immediate stop > /dev/null 2>&1; fi
hints:
  - 'grep -c with a few alternatives anchored at the start of the line answers the first three files.'
  - 'A globals dump is pg_dumpall -g, and the cluster it is taken from has a bootstrap superuser of its own.'
  - 'The second cluster needs its own socket directory as well as its own port.'
  - 'pg_get_userbyid on relowner in pg_class gives the owner of a table by name.'
checks:
  - name: what the plain dump does not have
    run: cd /home/learner/lab/ga-lab/left && test -s plain.txt && cat plain.txt
    expect: |
      0
  - name: what --create adds
    run: cd /home/learner/lab/ga-lab/left && test -s created.txt && cat created.txt
    expect: |
      4
  - name: the roles in the globals
    run: cd /home/learner/lab/ga-lab/left && test -s globals.txt && cat globals.txt
    expect: |
      3
  - name: and the restore where none of them exist
    run: cd /home/learner/lab/ga-lab/left && test -s bare.txt && cat bare.txt
    expect: |
      2
      learner
solution: |
  cd /home/learner/lab/ga-lab/left
  rm -f plain.txt created.txt globals.txt bare.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  if [ -f pg2/postmaster.pid ]; then pg_ctl -D pg2 -m immediate stop > /dev/null; fi
  rm -rf pg pg2 sock2 pg.log pg2.log plain.sql created.sql r.out
  T=/home/learner/lab/ga-lab/left
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf '%s\n' "autovacuum = off" "log_line_prefix = ''" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5820 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5820 PGDATABASE=postgres
  psql -w -q -c "create role t_owner login" -c "create role t_read login"
  createdb -O t_owner t_shop
  psql -w -q -c "alter database t_shop set statement_timeout = '12s'" -c "comment on database t_shop is 'the test shop'"
  psql -w -q -d t_shop -c "create table reading (id int primary key, v text)"
  psql -w -q -d t_shop -c "insert into reading select g, 'v' || g from generate_series(1, 100) g"
  psql -w -q -d t_shop -c "alter table reading owner to t_owner" -c "grant select on reading to t_read"
  pg_dump -d t_shop -f plain.sql
  pg_dump --create -d t_shop -f created.sql
  grep -cE '^(CREATE ROLE|CREATE DATABASE|CREATE TABLESPACE|ALTER DATABASE|COMMENT ON DATABASE)' plain.sql > plain.txt
  grep -cE '^(CREATE DATABASE|ALTER DATABASE|COMMENT ON DATABASE)' created.sql > created.txt
  pg_dumpall -g --no-role-passwords | grep -c '^CREATE ROLE' > globals.txt
  initdb -D pg2 -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf '%s\n' "autovacuum = off" "log_line_prefix = ''" >> pg2/postgresql.conf
  mkdir -p sock2
  pg_ctl -D pg2 -l pg2.log -o "-p 5821 -k $T/sock2" start > /dev/null
  createdb -h $T/sock2 -p 5821 t_shop
  psql -w -h $T/sock2 -p 5821 -d t_shop -f plain.sql > r.out 2>&1
  grep -cE 'ERROR' r.out > bare.txt
  psql -w -h $T/sock2 -p 5821 -d t_shop -tAq -c "select pg_get_userbyid(relowner) from pg_class where relname = 'reading'" >> bare.txt
  pg_ctl -D pg2 -m fast stop > /dev/null
  pg_ctl -D pg -m fast stop > /dev/null
```

```task
id: ga-globals
title: "The four sections of a globals dump"
goal: |
  In this folder, build a cluster on port 5822 with autovacuum off, and in it create a role called g_app that can log in with the password labpass and a connection limit of 3, a role called g_group that cannot log in, a membership making g_app a member of g_group, a statement timeout of 9s set on g_app, and a tablespace called g_fast whose location is a directory called ts inside this folder. Then write four files.

  1. `roles.txt` -- how many CREATE ROLE lines the roles only dump holds, the number only.
  2. `nopw.txt` -- how many PASSWORD clauses a globals dump holds with --no-role-passwords on the first line, and how many it holds without that switch on the second.
  3. `space.txt` -- the one statement the tablespaces only dump produces.
  4. `member.txt` -- the one GRANT line of the role memberships section.
folder: /home/learner/lab/ga-lab/globals
setup: |
  mkdir -p /home/learner/lab/ga-lab/globals
  rm -f /home/learner/lab/ga-lab/globals/roles.txt /home/learner/lab/ga-lab/globals/nopw.txt /home/learner/lab/ga-lab/globals/space.txt /home/learner/lab/ga-lab/globals/member.txt
  if [ -f /home/learner/lab/ga-lab/globals/pg/postmaster.pid ]; then pg_ctl -D /home/learner/lab/ga-lab/globals/pg -m immediate stop > /dev/null 2>&1; fi
hints:
  - 'The two halves of a globals dump are -r for the roles and -t for the tablespaces.'
  - 'A tablespace needs its directory to exist before the create.'
  - 'The statement wanted in space.txt is the whole line, which grep can pick out by name.'
  - 'A membership line starts with GRANT and names the role it was granted by.'
checks:
  - name: the roles
    run: cd /home/learner/lab/ga-lab/globals && test -s roles.txt && cat roles.txt
    expect: |
      3
  - name: with and without the verifiers
    run: cd /home/learner/lab/ga-lab/globals && test -s nopw.txt && cat nopw.txt
    expect: |
      0
      1
  - name: the tablespace
    run: cd /home/learner/lab/ga-lab/globals && test -s space.txt && cat space.txt
    expect: |
      CREATE TABLESPACE g_fast OWNER learner LOCATION '/home/learner/lab/ga-lab/globals/ts';
  - name: and the membership
    run: cd /home/learner/lab/ga-lab/globals && test -s member.txt && cat member.txt
    expect: |
      GRANT g_group TO g_app WITH INHERIT TRUE GRANTED BY learner;
solution: |
  cd /home/learner/lab/ga-lab/globals
  rm -f roles.txt nopw.txt space.txt member.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log g.sql
  T=/home/learner/lab/ga-lab/globals
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf '%s\n' "autovacuum = off" "log_line_prefix = ''" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5822 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5822 PGDATABASE=postgres
  psql -w -q -c "create role g_group nologin" -c "create role g_app login password 'labpass' connection limit 3"
  psql -w -q -c "grant g_group to g_app" -c "alter role g_app set statement_timeout = '9s'"
  mkdir -p ts
  psql -w -q -c "create tablespace g_fast location '$T/ts'"
  pg_dumpall -r --no-role-passwords | grep -c '^CREATE ROLE' > roles.txt
  pg_dumpall -g --no-role-passwords | grep -c 'PASSWORD' > nopw.txt
  pg_dumpall -g > g.sql
  grep -c 'PASSWORD' g.sql >> nopw.txt
  pg_dumpall -t | grep '^CREATE TABLESPACE' > space.txt
  grep '^GRANT g_group' g.sql > member.txt
  pg_ctl -D pg -m fast stop > /dev/null
```

```task
id: ga-whole
title: "One file, one cluster"
goal: |
  In this folder, build a cluster on port 5823 with autovacuum off, and in it create a role called w_own that can log in and a database called w_shop owned by it with a statement timeout of 11s set on the database and a table called item of 150 rows owned by w_own. Dump the whole cluster into all.sql. Then build a second cluster on port 5824 with nothing in it, restore all.sql into it, and write four files.

  1. `errors.txt` -- how many error lines the restore produced, the number only.
  2. `dbs.txt` -- the names of the databases on the second cluster that are neither templates nor postgres, one per line.
  3. `rows.txt` -- the row count of the item table on the second cluster on the first line, and the owner of that table on the second.
  4. `onetx.txt` -- the part of the error from the words CREATE DATABASE onwards when a create database is attempted on the second cluster with psql --single-transaction.
folder: /home/learner/lab/ga-lab/whole
setup: |
  mkdir -p /home/learner/lab/ga-lab/whole
  rm -f /home/learner/lab/ga-lab/whole/errors.txt /home/learner/lab/ga-lab/whole/dbs.txt /home/learner/lab/ga-lab/whole/rows.txt /home/learner/lab/ga-lab/whole/onetx.txt
  if [ -f /home/learner/lab/ga-lab/whole/pg/postmaster.pid ]; then pg_ctl -D /home/learner/lab/ga-lab/whole/pg -m immediate stop > /dev/null 2>&1; fi
  if [ -f /home/learner/lab/ga-lab/whole/pg2/postmaster.pid ]; then pg_ctl -D /home/learner/lab/ga-lab/whole/pg2 -m immediate stop > /dev/null 2>&1; fi
hints:
  - 'pg_dumpall with no switches writes the globals and every database.'
  - 'The only error on a clean restore is the bootstrap superuser of the cluster the dump came from.'
  - 'datistemplate is false for the databases wanted, and postgres has to be excluded by name.'
  - 'grep -o can take a fixed phrase out of an error line.'
checks:
  - name: how many errors
    run: cd /home/learner/lab/ga-lab/whole && test -s errors.txt && cat errors.txt
    expect: |
      1
  - name: what arrived
    run: cd /home/learner/lab/ga-lab/whole && test -s dbs.txt && cat dbs.txt
    expect: |
      w_shop
  - name: the rows and their owner
    run: cd /home/learner/lab/ga-lab/whole && test -s rows.txt && cat rows.txt
    expect: |
      150
      w_own
  - name: and the one transaction that cannot be
    run: cd /home/learner/lab/ga-lab/whole && test -s onetx.txt && cat onetx.txt
    expect: |
      CREATE DATABASE cannot run inside a transaction block
solution: |
  cd /home/learner/lab/ga-lab/whole
  rm -f errors.txt dbs.txt rows.txt onetx.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  if [ -f pg2/postmaster.pid ]; then pg_ctl -D pg2 -m immediate stop > /dev/null; fi
  rm -rf pg pg2 sock2 pg.log pg2.log all.sql r.out ct.out
  T=/home/learner/lab/ga-lab/whole
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf '%s\n' "autovacuum = off" "log_line_prefix = ''" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5823 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5823 PGDATABASE=postgres
  psql -w -q -c "create role w_own login"
  createdb -O w_own w_shop
  psql -w -q -c "alter database w_shop set statement_timeout = '11s'"
  psql -w -q -d w_shop -c "create table item (id int primary key, v text)"
  psql -w -q -d w_shop -c "insert into item select g, 'v' || g from generate_series(1, 150) g"
  psql -w -q -d w_shop -c "alter table item owner to w_own"
  pg_dumpall -f all.sql
  initdb -D pg2 -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf '%s\n' "autovacuum = off" "log_line_prefix = ''" >> pg2/postgresql.conf
  mkdir -p sock2
  pg_ctl -D pg2 -l pg2.log -o "-p 5824 -k $T/sock2" start > /dev/null
  psql -w -h $T/sock2 -p 5824 -d postgres -f all.sql > r.out 2>&1
  grep -cE 'ERROR' r.out > errors.txt
  psql -w -h $T/sock2 -p 5824 -tAq -c "select datname from pg_database where not datistemplate and datname <> 'postgres' order by 1" > dbs.txt
  psql -w -h $T/sock2 -p 5824 -tAq -d w_shop -c "select count(*) from item" > rows.txt
  psql -w -h $T/sock2 -p 5824 -tAq -d w_shop -c "select pg_get_userbyid(relowner) from pg_class where relname = 'item'" >> rows.txt
  psql -w -h $T/sock2 -p 5824 -d w_shop --single-transaction -c "create database zz" > ct.out 2>&1
  grep -o 'CREATE DATABASE cannot run inside a transaction block' ct.out > onetx.txt
  pg_ctl -D pg2 -m fast stop > /dev/null
  pg_ctl -D pg -m fast stop > /dev/null
```
