---
id: roles-and-login
title: "Roles and login"
summary: "Create roles with and without login, read every attribute out of the catalog, grant membership and prove which of the three grant options is doing the work."
minutes: 55
objectives:
  - "Read every column of pg_authid and say what each attribute does, without ever printing a password verifier"
  - "Tell apart the four reasons a connection is refused, and find the one the client is not told"
  - "Grant membership and explain why the grant's inherit option decides and the role attribute does not"
  - "Use SET ROLE and say what it changes, what it leaves alone, and what it cannot reach"
  - "Drop a role that owns objects or holds privileges, and choose between reassigning and dropping what it owns"
  - "Compare it with MySQL accounts that are a user and a host and roles that have to be activated, and with SQLite, where the account is the file mode"
---

# Roles and login

Everything that can connect to a Postgres server, and everything that can own a table or hold a privilege, is the same kind of object: a role. There is no separate user table and no separate group table. A role that may connect is called a user by convention and by one keyword, a role that may not is called a group by convention, and the only difference between them is one boolean column.

That one object is cluster-wide. Roles live in a shared catalog, not in a database, so the role that owns a table in one database is the same role everywhere in the cluster, and a role dropped is dropped for all of them. This lesson builds the roles an application would actually use, reads every attribute out of the catalog, and then spends most of its length on the three things that go wrong: a login that is refused for a reason the client is not told, a membership that does not do what the role attribute says it should, and a role that cannot be dropped.

Two things in the lesson belong to later lessons in this module and are only used here, not explained. The authentication file that decides whether a connection is asked for a password is the sixth lesson. Passwords and the verifier format are the seventh. What is granted on a table, as opposed to who the role is, is the second.

## The lab

The lab is one cluster of its own on port 5995, with a deliberately short authentication file, plus the course MySQL server and a SQLite file:

```sh
B=/home/learner/lab/rl
mkdir -p $B/lite
initdb -D $B/p1 -U learner --locale=C --encoding=UTF8 --no-sync
printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "port = 5995" "listen_addresses = '127.0.0.1'" "unix_socket_directories = '$B'" >> $B/p1/postgresql.conf
printf '%s\n' "local all all trust" "host all all 127.0.0.1/32 scram-sha-256" > $B/p1/pg_hba.conf
pg_ctl -D $B/p1 -l $B/p1/pg.log start
export PGHOST=$B
psql -p 5995 -d postgres -c "create database shop"
psql -p 5995 -d shop -c "create table orders (id int primary key, amount numeric(10,2))"
psql -p 5995 -d shop -c "insert into orders values (1, 9.99), (2, 19.99), (3, 29.99)"
psql -p 5995 -d shop -c "create table audit_log (at timestamptz, note text)"
psql -p 5995 -d shop -c "insert into audit_log values (now(), 'created')"
```

The two authentication lines are what makes the rest measurable. A connection over the Unix socket is trusted, which is how every administrative command below runs without a password. A connection to 127.0.0.1 is asked for a password, which is the only way the server ever checks whether a password exists, whether it matches, and whether it has expired. On a cluster where everything is trusted, half of this lesson is invisible.

## One table, twelve columns

A role is a row. The table is shared across the cluster, which the tablespace at the bottom of the description says:

```console runnable
$ psql -w -p 5995 -d shop -c "\d pg_authid"
                        Table "pg_catalog.pg_authid"
     Column     |           Type           | Collation | Nullable | Default 
----------------+--------------------------+-----------+----------+---------
 oid            | oid                      |           | not null | 
 rolname        | name                     |           | not null | 
 rolsuper       | boolean                  |           | not null | 
 rolinherit     | boolean                  |           | not null | 
 rolcreaterole  | boolean                  |           | not null | 
 rolcreatedb    | boolean                  |           | not null | 
 rolcanlogin    | boolean                  |           | not null | 
 rolreplication | boolean                  |           | not null | 
 rolbypassrls   | boolean                  |           | not null | 
 rolconnlimit   | integer                  |           | not null | 
 rolpassword    | text                     | C         |          | 
 rolvaliduntil  | timestamp with time zone |           |          | 
Indexes:
    "pg_authid_oid_index" PRIMARY KEY, btree (oid), tablespace "pg_global"
    "pg_authid_rolname_index" UNIQUE CONSTRAINT, btree (rolname), tablespace "pg_global"
Tablespace: "pg_global"
```

Eight of those columns are the attributes, and seven of the eight are booleans. Read them for the role this course has been using all along:

```console runnable
$ psql -w -p 5995 -d shop -c "select rolname, rolsuper, rolcreaterole, rolcreatedb, rolcanlogin, rolreplication, rolbypassrls from pg_roles where rolname = 'learner'"
 rolname | rolsuper | rolcreaterole | rolcreatedb | rolcanlogin | rolreplication | rolbypassrls 
---------+----------+---------------+-------------+-------------+----------------+--------------
 learner | t        | t             | t           | t           | t              | t
(1 row)
```

That is every attribute a role can have, and `learner` has all of them. Superuser bypasses every permission check there is. Create role may make and alter other roles. Create DB may make databases. Can login decides whether the role may be the one at the end of a connection. Replication may open a replication connection, which is what the module on logical decoding spent its length on. Bypass RLS ignores row-level security policies, which is the fifth lesson in this module.

The twelfth column is the password verifier, and it is the one column the server will not show through the ordinary view:

```console runnable
$ psql -w -p 5995 -d shop -c "select rolname, rolpassword from pg_roles where rolname = 'learner'"
 rolname | rolpassword 
---------+-------------
 learner | ********
(1 row)
```

Those eight asterisks are a literal. The view `pg_roles` is defined over the table `pg_authid` with the password column replaced by that constant, so that a role which can read the view cannot read anybody's verifier. The table itself is readable only by a superuser. Everything else in this lesson reads `pg_roles`; the two places that need the verifier read `pg_authid` and print only its shape.

## The sixteen that were already there

A fresh cluster is not empty of roles:

```console runnable
$ psql -w -p 5995 -d shop -c "select count(*) as predefined from pg_roles where rolname like 'pg\_%'"
 predefined 
------------
         16
(1 row)
```

```console runnable
$ psql -w -p 5995 -d shop -c "select rolname from pg_roles where rolname like 'pg\_%' order by 1"
           rolname           
-----------------------------
 pg_checkpoint
 pg_create_subscription
 pg_database_owner
 pg_execute_server_program
 pg_maintain
 pg_monitor
 pg_read_all_data
 pg_read_all_settings
 pg_read_all_stats
 pg_read_server_files
 pg_signal_autovacuum_worker
 pg_signal_backend
 pg_stat_scan_tables
 pg_use_reserved_connections
 pg_write_all_data
 pg_write_server_files
(16 rows)
```

Those are the predefined roles. None of them can log in and none of them has a password; each one is a named bundle of permissions that would otherwise require a superuser, and the only thing you ever do with one is grant it to somebody. Three of them are the subject of the module on [[monitoring]]: a role granted `pg_monitor` can read every statistics view without being a superuser. `pg_read_all_data` and `pg_write_all_data` are a blanket read and a blanket write over every table in every database. `pg_signal_backend` can cancel another session's query. `pg_read_server_files` and `pg_write_server_files` and `pg_execute_server_program` are the three that let a role reach the file system of the machine the server runs on, and are the three to think hardest about before granting.

The prefix is reserved so that a cluster can gain a new predefined role in a new major version without colliding with yours:

```console runnable
$ psql -w -p 5995 -d shop -c "create role pg_shadow_copy" 2>&1 | head -3
ERROR:  role name "pg_shadow_copy" is reserved
DETAIL:  Role names starting with "pg_" are reserved.
```

## A role that cannot log in, and a role that can

Two statements, and the only difference between them is one attribute:

```console runnable
$ psql -w -p 5995 -d shop -c "create role app_read"
CREATE ROLE
```

```console runnable
$ psql -w -p 5995 -d shop -c "create user app_login with password 'labpass'"
CREATE ROLE
```

Both printed CREATE ROLE, because `CREATE USER` is not a separate command. It is `CREATE ROLE` with `LOGIN` implied, and the server does not record which spelling was used:

```console runnable
$ psql -w -p 5995 -d shop -c "select rolname, rolcanlogin, rolinherit, rolconnlimit, rolvaliduntil from pg_roles where rolname in ('app_read', 'app_login') order by 1"
  rolname  | rolcanlogin | rolinherit | rolconnlimit | rolvaliduntil 
-----------+-------------+------------+--------------+---------------
 app_login | t           | t          |           -1 | 
 app_read  | f           | t          |           -1 | 
(2 rows)
```

So `app_read` cannot connect and `app_login` can. Both inherit, both have no connection limit, and neither has a valid-until date. The refusal for the one that cannot is clear and arrives before anything else about the connection is considered:

```console runnable
$ psql -w -p 5995 -d shop -U app_read -c "select 1" 2>&1 | head -2
psql: error: connection to server on socket "/home/learner/lab/rl/.s.PGSQL.5995" failed: FATAL:  role "app_read" is not permitted to log in
```

The password went somewhere, and this is as much of it as is worth printing:

```console runnable
$ psql -w -p 5995 -d shop -c "select rolname, (rolpassword is not null) as has_verifier, split_part(rolpassword, chr(36), 1) as method, length(rolpassword) as verifier_length from pg_authid where rolname in ('app_read', 'app_login') order by 1"
  rolname  | has_verifier |    method     | verifier_length 
-----------+--------------+---------------+-----------------
 app_login | t            | SCRAM-SHA-256 |             133
 app_read  | f            |               |                
(2 rows)
```

The method is the one the server was told to use, the length is fixed by that method, and the salt and the two keys inside it are not shown anywhere in this course. The role with no password has no verifier at all, which is not the same as having an empty one: a role with a null verifier can never authenticate by password, no matter what a client sends.

## Logging in with it

The authentication file is two lines, and the second one is why the next command needs a password:

```console runnable
$ cat p1/pg_hba.conf
local all all trust
host all all 127.0.0.1/32 scram-sha-256
```

```console runnable
$ PGPASSWORD=labpass psql -w -h 127.0.0.1 -p 5995 -d shop -U app_login -c "select current_user, session_user"
 current_user | session_user 
--------------+--------------
 app_login    | app_login
(1 row)
```

Both of those read `app_login`, which is the ordinary case: the role at the end of the connection is both the session's identity and the one its privileges are checked against. The two can differ, and the section on `SET ROLE` below is where they do.

## A password that expired

The valid-until date is an attribute of the role, and it is a property of the password rather than of the role's existence:

```console runnable
$ psql -w -p 5995 -d shop -c "alter role app_login valid until '2020-01-01'"
ALTER ROLE
```

```console runnable
$ psql -w -p 5995 -d shop -c "select (rolvaliduntil at time zone 'UTC') as valid_until_utc from pg_authid where rolname = 'app_login'"
   valid_until_utc   
---------------------
 2020-01-01 00:00:00
(1 row)
```

The date is stored with a time zone, so it is read back here in UTC to keep it from depending on the server's. What that date does arrives at the next connection:

```console runnable
$ PGPASSWORD=labpass psql -w -h 127.0.0.1 -p 5995 -d shop -U app_login -c "select 1" 2>&1 | head -2
psql: error: connection to server at "127.0.0.1", port 5995 failed: FATAL:  password authentication failed for user "app_login"
```

That is the whole of what the client is told. The server is more forthcoming, in its own log:

```console runnable
$ grep "expired password" p1/pg.log | tail -1
DETAIL:  User "app_login" has an expired password.
```

Two things follow from that pair. The first is that the expiry is enforced at authentication and not at any other time, so it stops new connections and does nothing to a session that is already open, and it stops nothing at all over a connection that was never asked for a password. The second is that the client's message is deliberately uninformative, which is the right behaviour for anything facing a network and the reason the server log is the only place to look when a connection is refused.

Put it back, and the connection works again:

```console runnable
$ psql -w -p 5995 -d shop -c "alter role app_login valid until 'infinity'"
ALTER ROLE
```

```console runnable
$ psql -w -p 5995 -d shop -c "select rolvaliduntil from pg_roles where rolname = 'app_login'"
 rolvaliduntil 
---------------
 infinity
(1 row)
```

Infinity is the stored value, not a missing one, and it is what the column shows when the clause is given that word. A role created without the clause has a null there instead, as `app_read` did above, and null and infinity mean the same thing to the authentication code.

## The wrong password

Now the same refusal for an entirely different reason:

```console runnable
$ PGPASSWORD=wrongpass psql -w -h 127.0.0.1 -p 5995 -d shop -U app_login -c "select 1" 2>&1 | head -2
psql: error: connection to server at "127.0.0.1", port 5995 failed: FATAL:  password authentication failed for user "app_login"
```

Byte for byte the message the expired password produced. The log line that goes with it is the interesting part:

```console runnable
$ grep "Connection matched" p1/pg.log | tail -1
DETAIL:  Connection matched file "/home/learner/lab/rl/p1/pg_hba.conf" line 2: "host all all 127.0.0.1/32 scram-sha-256"
```

The server named the rule in the authentication file that matched the connection, and said nothing whatever about the password. That is the pair to remember: a client is told that password authentication failed and is never told why, and the server log distinguishes a password that is wrong from a password that has expired from a role that does not exist, because one of those three is a configuration problem and the other two are not.

## The attribute that is not about passwords

A role can be stopped from connecting without touching its password at all:

```console runnable
$ psql -w -p 5995 -d shop -c "alter role app_login nologin"
ALTER ROLE
```

```console runnable
$ PGPASSWORD=labpass psql -w -h 127.0.0.1 -p 5995 -d shop -U app_login -c "select 1" 2>&1 | head -2
psql: error: connection to server at "127.0.0.1", port 5995 failed: FATAL:  role "app_login" is not permitted to log in
```

Different refusal, different stage. The server has not asked for a password at this point and will not; the login attribute is checked before authentication, which is why a role with no password and no login attribute is the right shape for a group. Turning it back on needs no password either:

```console runnable
$ psql -w -p 5995 -d shop -c "alter role app_login login"
ALTER ROLE
```

## How many at once

The connection limit is the third thing checked at connection time, after the role exists and may log in. Set it to zero and every connection is refused, which is the clearest way to see the message:

```console runnable
$ psql -w -p 5995 -d shop -c "alter role app_login connection limit 0"
ALTER ROLE
```

```console runnable
$ PGPASSWORD=labpass psql -w -h 127.0.0.1 -p 5995 -d shop -U app_login -c "select 1" 2>&1 | head -2
psql: error: connection to server at "127.0.0.1", port 5995 failed: FATAL:  too many connections for role "app_login"
```

Zero is a real setting and occasionally a useful one: it takes an application offline without dropping its sessions or changing its password. The ordinary case is a small positive number, and the refusal arrives only once that many sessions are already connected:

```console runnable
$ psql -w -p 5995 -d shop -c "alter role app_login connection limit 1"
ALTER ROLE
```

```console runnable
$ PGPASSWORD=labpass psql -w -h 127.0.0.1 -p 5995 -d shop -U app_login -c "select pg_sleep(4)" > /dev/null 2>&1 < /dev/null &
```

```console runnable
$ until psql -w -p 5995 -d shop -tAc "select 1 from pg_stat_activity where usename = 'app_login'" | grep -q 1; do sleep 1; done; PGPASSWORD=labpass psql -w -h 127.0.0.1 -p 5995 -d shop -U app_login -c "select 2" 2>&1 | head -2; wait
psql: error: connection to server at "127.0.0.1", port 5995 failed: FATAL:  too many connections for role "app_login"
```

The first connection is still sitting in `pg_sleep`, so the second is refused with exactly the message the limit of zero produced. Two things about that number are worth knowing before relying on it. It counts sessions, not connections in a pool, so an application with a pool of ten and a limit of two will fail at startup rather than queue. And it does not apply to a superuser, which is deliberate, so that a cluster at its limit can still be administered. Put it back to no limit:

```console runnable
$ psql -w -p 5995 -d shop -c "alter role app_login connection limit -1"
ALTER ROLE
```

## Settings that follow the role

A role can carry configuration, which is applied to every session that connects as it:

```console runnable
$ psql -w -p 5995 -d shop -c "alter role app_login set statement_timeout = '3s'"
ALTER ROLE
```

```console runnable
$ psql -w -p 5995 -d shop -c "select rolname, rolconfig from pg_roles where rolname = 'app_login'"
  rolname  |       rolconfig        
-----------+------------------------
 app_login | {statement_timeout=3s}
(1 row)
```

That array is not stored in the role's own row. It is in a catalog of its own, keyed by database and role, which is why the same role can have one setting in one database and another elsewhere:

```console runnable
$ psql -w -p 5995 -d shop -c "select setdatabase, setrole::regrole as role, setconfig from pg_db_role_setting"
 setdatabase |   role    |       setconfig        
-------------+-----------+------------------------
           0 | app_login | {statement_timeout=3s}
(1 row)
```

The zero in the database column means every database. What the setting does is not visible in any of the three readings above; it is visible to the session:

```console runnable
$ PGPASSWORD=labpass psql -w -h 127.0.0.1 -p 5995 -d shop -U app_login -c "show statement_timeout"
 statement_timeout 
-------------------
 3s
(1 row)
```

```console runnable
$ psql -w -p 5995 -d shop -c "show statement_timeout"
 statement_timeout 
-------------------
 0
(1 row)
```

Three seconds for the application, no limit for the administrator, with nothing in the application's connection string and nothing in the server's configuration file saying so. This is the mechanism to reach for whenever a limit belongs to one application rather than to the cluster, and the module on [[configuration]] is where the settings themselves are. Reset it, and the row goes away rather than becoming empty:

```console runnable
$ psql -w -p 5995 -d shop -c "alter role app_login reset statement_timeout"
ALTER ROLE
```

```console runnable
$ psql -w -p 5995 -d shop -c "select count(*) as settings_left from pg_db_role_setting"
 settings_left 
---------------
             0
(1 row)
```

## Membership

A role holds privileges, and a role is granted to another role. Those two sentences are the whole design, and the reason there is no group object: a group is a role that has been granted to other roles and never logs in.

Give the group something to hold, and give it to the application:

```console runnable
$ psql -w -q -p 5995 -d shop -c "grant select on orders to app_read"
```

```console runnable
$ psql -w -p 5995 -d shop -c "grant app_read to app_login"
GRANT ROLE
```

The membership is a row, and it has three options rather than being a plain yes:

```console runnable
$ psql -w -p 5995 -d shop -c "select g.rolname as role, r.rolname as member, m.admin_option, m.inherit_option, m.set_option, m.grantor::regrole as grantor from pg_auth_members m join pg_roles r on r.oid = m.member join pg_roles g on g.oid = m.roleid where g.rolname = 'app_read'"
   role   |  member   | admin_option | inherit_option | set_option | grantor 
----------+-----------+--------------+----------------+------------+---------
 app_read | app_login | f            | t              | t          | learner
(1 row)
```

The grantor is recorded because a membership can be revoked by whoever granted it. The three options are the subject of the next three sections, and the one that is doing the work right now is the middle one:

```console runnable
$ psql -w -p 5995 -d shop -U app_login -c "select count(*) from orders"
 count 
-------
     3
(1 row)
```

Three rows, read by a role that was never granted anything on that table. The privilege belongs to `app_read` and the session connected as `app_login`, and the inherit option is what carries one to the other. There is a function that answers the same question without connecting:

```console runnable
$ psql -w -p 5995 -d shop -c "select pg_has_role('app_login', 'app_read', 'MEMBER') as is_member, pg_has_role('app_login', 'app_read', 'USAGE') as inherits, pg_has_role('app_login', 'app_read', 'SET') as may_set"
 is_member | inherits | may_set 
-----------+----------+---------
 t         | t        | t
(1 row)
```

MEMBER asks whether the role is a member at all, USAGE asks whether it inherits the member's privileges, and SET asks whether it may become that role. Those three correspond exactly to the three columns above.

## The rule that catches everybody

The role has an attribute with the same name as the grant option, and it is tempting to read the attribute as the setting that controls the behaviour. It is not:

```console runnable
$ psql -w -p 5995 -d shop -c "alter role app_login noinherit"
ALTER ROLE
```

```console runnable
$ psql -w -p 5995 -d shop -c "select rolinherit from pg_roles where rolname = 'app_login'"
 rolinherit 
------------
 f
(1 row)
```

The attribute says the role does not inherit. The privileges say otherwise:

```console runnable
$ psql -w -p 5995 -d shop -U app_login -c "select count(*) from orders"
 count 
-------
     3
(1 row)
```

```console runnable
$ psql -w -p 5995 -d shop -c "select m.inherit_option from pg_auth_members m join pg_roles r on r.oid = m.member join pg_roles g on g.oid = m.roleid where g.rolname = 'app_read' and r.rolname = 'app_login'"
 inherit_option 
----------------
 t
(1 row)
```

The grant still says it inherits, so the member still inherits. What the role attribute actually does is supply the default for grants made from now on, and nothing else:

```console runnable
$ psql -w -q -p 5995 -d shop -c "create role app_write" -c "grant app_write to app_login"
```

```console runnable
$ psql -w -p 5995 -d shop -c "select g.rolname as role, m.inherit_option from pg_auth_members m join pg_roles r on r.oid = m.member join pg_roles g on g.oid = m.roleid where r.rolname = 'app_login' order by 1"
   role    | inherit_option 
-----------+----------------
 app_read  | t
 app_write | f
(2 rows)
```

One role, two memberships, two different answers, because one was granted while the attribute was on and the other after it was turned off. This is the shape of the mistake: somebody sets NOINHERIT on an application role expecting its existing memberships to stop applying, measures nothing, and ships a role with exactly the privileges it had before. The attribute only reaches a membership when the membership is created, so the way to change an existing one is to grant it again:

```console runnable
$ psql -w -q -p 5995 -d shop -c "revoke app_read from app_login" -c "grant app_read to app_login"
```

```console runnable
$ psql -w -p 5995 -d shop -U app_login -c "select count(*) from orders" 2>&1 | head -2
ERROR:  permission denied for table orders
```

Now the refusal arrives, because the new grant took the role's current default. The listing psql gives shows the same thing in words:

```console runnable
$ psql -w -p 5995 -d shop -c "\drg app_login"
            List of role grants
 Role name | Member of | Options | Grantor 
-----------+-----------+---------+---------
 app_login | app_read  | SET     | learner
 app_login | app_write | SET     | learner
(2 rows)
```

The options column reads SET alone where it would otherwise read INHERIT, SET. A member that does not inherit is not a member that has nothing; it is a member that has to ask:

```console runnable
$ psql -w -p 5995 -d shop -U app_login -c "set role app_read" -c "select count(*) from orders"
SET
 count 
-------
     3
(1 row)
```

Put the attribute and both grants back the way they were:

```console runnable
$ psql -w -q -p 5995 -d shop -c "alter role app_login inherit" -c "revoke app_read from app_login" -c "grant app_read to app_login"
```

```console runnable
$ psql -w -p 5995 -d shop -U app_login -c "select count(*) from orders"
 count 
-------
     3
(1 row)
```

## Becoming the other role

`SET ROLE` changes who the session's privileges are checked against, and leaves who it logged in as alone:

```console runnable
$ psql -w -p 5995 -d shop -U app_login -c "set role app_read" -c "select current_user, session_user" -c "reset role" -c "select current_user"
SET
 current_user | session_user 
--------------+--------------
 app_read     | app_login
(1 row)

RESET
 current_user 
--------------
 app_login
(1 row)
```

The current user is the one privileges are checked against and the session user is the one that authenticated. That distinction is what makes an audit trail possible: a trigger that records `session_user` records who connected no matter how many times the session changed roles, and one that records `current_user` records which role the work was done as. `RESET ROLE` goes back, and so does committing or rolling back nothing at all, because the setting is an ordinary session variable.

The important half is that this is not a privilege escalation. A session may only become a role it is a member of:

```console runnable
$ psql -w -q -p 5995 -d shop -c "create role tenant_a"
```

```console runnable
$ psql -w -p 5995 -d shop -U app_login -c "set role tenant_a" 2>&1 | head -2
ERROR:  permission denied to set role "tenant_a"
```

## The option that says may not become

Membership and the right to become are separate, which the third option on the grant decides:

```console runnable
$ psql -w -p 5995 -d shop -c "grant tenant_a to app_login with set false"
GRANT ROLE
```

```console runnable
$ psql -w -p 5995 -d shop -c "select g.rolname as role, m.inherit_option, m.set_option from pg_auth_members m join pg_roles r on r.oid = m.member join pg_roles g on g.oid = m.roleid where r.rolname = 'app_login' order by 1"
   role    | inherit_option | set_option 
-----------+----------------+------------
 app_read  | t              | t
 app_write | f              | t
 tenant_a  | t              | f
(3 rows)
```

```console runnable
$ psql -w -p 5995 -d shop -U app_login -c "set role tenant_a" 2>&1 | head -2
ERROR:  permission denied to set role "tenant_a"
```

The grant exists, the role inherits through it, and it still may not become that role. That combination is worth understanding even though it is rarely what you want: inheriting without the right to set means the privileges apply automatically and cannot be taken off, so a session cannot drop to a smaller identity for one statement. The reverse combination, which the previous section measured, is the useful one.

## Granting it onward

The first option is the right to grant the membership to somebody else:

```console runnable
$ psql -w -q -p 5995 -d shop -c "create role lead with createrole login"
```

```console runnable
$ psql -w -p 5995 -d shop -c "grant app_read to lead with admin option"
GRANT ROLE
```

```console runnable
$ psql -w -p 5995 -d shop -U lead -c "grant app_read to tenant_a"
GRANT ROLE
```

```console runnable
$ psql -w -p 5995 -d shop -c "select r.rolname as member, m.admin_option, m.grantor::regrole as grantor from pg_auth_members m join pg_roles r on r.oid = m.member join pg_roles g on g.oid = m.roleid where g.rolname = 'app_read' order by 1"
  member   | admin_option | grantor 
-----------+--------------+---------
 app_login | f            | learner
 lead      | t            | learner
 tenant_a  | f            | lead
(3 rows)
```

Three memberships of one role, granted by two different roles, and the grantor column is how a revoke knows what it may undo. The role was given CREATE ROLE as well, and that attribute does two things rather than one:

```console runnable
$ psql -w -p 5995 -d shop -U lead -c "create role made_by_lead"
CREATE ROLE
```

```console runnable
$ psql -w -p 5995 -d shop -c "select r.rolname as member, m.admin_option, m.grantor::regrole as grantor from pg_auth_members m join pg_roles r on r.oid = m.member join pg_roles g on g.oid = m.roleid where g.rolname = 'made_by_lead'"
 member | admin_option | grantor 
--------+--------------+---------
 lead   | t            | learner
(1 row)
```

The role it created is a role it is automatically the admin of, which is the part that makes the attribute usable: a role that may create roles but could not then administer them would be of no use at all. What the attribute does not do is let the holder reach past itself:

```console runnable
$ psql -w -p 5995 -d shop -U lead -c "create role try_super with superuser" 2>&1 | head -3
ERROR:  permission denied to create role
DETAIL:  Only roles with the SUPERUSER attribute may create roles with the SUPERUSER attribute.
```

```console runnable
$ psql -w -p 5995 -d shop -U lead -c "drop role learner" 2>&1 | head -3
ERROR:  permission denied to drop role
DETAIL:  Only roles with the SUPERUSER attribute may drop roles with the SUPERUSER attribute.
```

Both refusals come with a DETAIL naming the same rule. CREATE ROLE is not a half-superuser; a role holding it can make and drop and alter ordinary roles and cannot touch a superuser, cannot grant the superuser attribute, and cannot grant itself one. The server has a one-word answer for which side of that line a session is on:

```console runnable
$ psql -w -p 5995 -d shop -U lead -c "select current_setting('is_superuser') as superuser"
 superuser 
-----------
 off
(1 row)
```

```console runnable
$ psql -w -p 5995 -d shop -c "select current_setting('is_superuser') as superuser"
 superuser 
-----------
 on
(1 row)
```

## What a predefined role is for

The predefined roles from the top of the lesson are granted exactly like any other role, and this is what one of them does. Before:

```console runnable
$ psql -w -p 5995 -d shop -U app_login -c "select count(*) from audit_log" 2>&1 | head -2
ERROR:  permission denied for table audit_log
```

Grant it:

```console runnable
$ psql -w -p 5995 -d shop -c "grant pg_read_all_data to app_login"
GRANT ROLE
```

```console runnable
$ psql -w -p 5995 -d shop -U app_login -c "select count(*) from audit_log"
 count 
-------
     1
(1 row)
```

The table it had no privilege on a moment ago is now readable, with nothing granted on the table itself. And only readable:

```console runnable
$ psql -w -p 5995 -d shop -U app_login -c "insert into audit_log values (now(), 'by the application')" 2>&1 | head -2
ERROR:  permission denied for table audit_log
```

That is the bundle in one pair of measurements: `pg_read_all_data` is every select on every table in every database, and nothing else. It is the right answer for a reporting account and the wrong answer for an application, because an application that needs to read two tables should be granted those two tables. Take it away again:

```console runnable
$ psql -w -q -p 5995 -d shop -c "revoke pg_read_all_data from app_login"
```

## Dropping one

A role that owns something cannot be dropped:

```console runnable
$ psql -w -q -p 5995 -d shop -c "create role owner_role" -c "create table owned (id int)" -c "alter table owned owner to owner_role"
```

```console runnable
$ psql -w -p 5995 -d shop -c "drop role owner_role" 2>&1 | head -3
ERROR:  role "owner_role" cannot be dropped because some objects depend on it
DETAIL:  owner of table owned
```

The DETAIL names the object, one line per object, which on a real cluster is how you find out what an abandoned role was for. There is a catalog behind that message:

```console runnable
$ psql -w -p 5995 -d shop -c "select deptype from pg_shdepend where refobjid = (select oid from pg_authid where rolname = 'owner_role')"
 deptype 
---------
 o
(1 row)
```

That single letter is the kind of dependency: o for owner. The two commands that clear the way are not the same, and the difference matters. One moves the objects to somebody else:

```console runnable
$ psql -w -p 5995 -d shop -c "reassign owned by owner_role to learner"
REASSIGN OWNED
```

```console runnable
$ psql -w -p 5995 -d shop -c "drop role owner_role"
DROP ROLE
```

The other destroys them. Try the same drop for a role that holds a privilege rather than an object:

```console runnable
$ psql -w -p 5995 -d shop -c "drop role app_read" 2>&1 | head -3
ERROR:  role "app_read" cannot be dropped because some objects depend on it
DETAIL:  privileges for table orders
```

The letter in that catalog would be a for an access privilege, and the message names the table the privilege is on rather than a table the role owns. The command that clears it is the destructive one, and here that is what is wanted, because what is being destroyed is the grant and not the table:

```console runnable
$ psql -w -p 5995 -d shop -c "drop owned by app_read"
DROP OWNED
```

```console runnable
$ psql -w -p 5995 -d shop -c "drop role app_read" 2>&1 | head -3
DROP ROLE
```

Read that pair carefully before using it on anything real. `DROP OWNED BY` revokes every privilege the role holds, which is harmless, and also drops every object the role owns, which is not. On a role that owns nothing it is exactly the right tool, and on a role that owns a schema full of tables it is a disaster. The safe order on a cluster you care about is to reassign first and drop owned second, so that the only thing left for the destructive command to destroy is the privileges.

One kind of dependency never blocks a drop:

```console runnable
$ psql -w -p 5995 -d shop -c "select count(*) as memberships from pg_auth_members m join pg_roles g on g.oid = m.roleid where g.rolname = 'app_write'"
 memberships 
-------------
           1
(1 row)
```

```console runnable
$ psql -w -p 5995 -d shop -c "drop role app_write"
DROP ROLE
```

The role was a member of something and had a member of its own, and the drop removed those rows without comment. Memberships are not dependencies; only ownership and privileges are.

## What psql shows

Two backslash commands cover almost everything above:

```console runnable
$ psql -w -p 5995 -d shop -c "\du"
                               List of roles
  Role name   |                         Attributes                         
--------------+------------------------------------------------------------
 app_login    | Password valid until infinity
 lead         | Create role
 learner      | Superuser, Create role, Create DB, Replication, Bypass RLS
 made_by_lead | Cannot login
 tenant_a     | Cannot login
```

```console runnable
$ psql -w -p 5995 -d shop -c "\du app_login"
               List of roles
 Role name |          Attributes           
-----------+-------------------------------
 app_login | Password valid until infinity
```

The attributes column is a rendering of the boolean columns, so an empty one means a role with no attributes other than login, and the valid-until line appears only because this lesson set it. Role grants are a separate listing, which is `\drg`, and the one earlier in the lesson printed the options in words.

The count at the end of all that is mostly not mine:

```console runnable
$ psql -w -p 5995 -d shop -c "select count(*) as all_roles from pg_roles"
 all_roles 
-----------
        21
(1 row)
```

Sixteen of those twenty-one are the predefined roles the cluster came with.

## The same job in MySQL

MySQL arrived at the same place from the opposite direction. It had users and no roles for twenty years, gained roles in 8.0, and implemented them as users, so the account table holds both and the difference is again a flag. Start with what the course server has:

```console runnable
$ mysql learner -e "select user, host, plugin, account_locked, password_expired, max_user_connections, ssl_type from mysql.user order by user, host"
user	host	plugin	account_locked	password_expired	max_user_connections	ssl_type
debian-sys-maint	localhost	auth_socket	N	N	0	
learner	localhost	auth_socket	N	N	0	
mysql.infoschema	localhost	caching_sha2_password	Y	N	0	
mysql.session	localhost	caching_sha2_password	Y	N	0	
mysql.sys	localhost	caching_sha2_password	Y	N	0	
root	localhost	auth_socket	N	N	0	
```

The first column is only half of a name. An account in MySQL is a user and a host together, so `labapp@localhost` and `labapp@%` are two different accounts with two different passwords and two different privilege sets, and the host part is matched against where the connection came from. That is the single largest difference from Postgres, where a role is a role and where the connection came from is decided separately, in the file this lesson has been using two lines of.

The three locked accounts are how MySQL ships its own internal users: present so that privileges can be granted to them, locked so that nobody can connect as them. Make an account and a role:

```console runnable
$ mysql learner -e "create user labapp@localhost identified by 'labpass'"
```

```console runnable
$ mysql learner -e "create role labread"
```

```console runnable
$ mysql learner -e "select user, host, plugin, account_locked, password_expired from mysql.user where user in ('labapp', 'labread') order by user"
user	host	plugin	account_locked	password_expired
labapp	localhost	caching_sha2_password	N	N
labread	%	caching_sha2_password	Y	Y
```

There is the flag, or rather two of them. A role is an account whose login is locked and whose password has expired, which is MySQL saying NOLOGIN with the two columns it already had. Grant through it:

```console runnable
$ mysql learner -e "grant select on learner.rl_orders to labread"
```

```console runnable
$ mysql learner -e "grant labread to labapp@localhost"
```

```console runnable
$ mysql learner -e "select from_user, from_host, to_user, to_host, with_admin_option from mysql.role_edges"
from_user	from_host	to_user	to_host	with_admin_option
labread	%	labapp	localhost	N
```

The edge table is the equivalent of `pg_auth_members`, with the same admin option and without the other two, and it stores both halves of both account names. The listing is where the difference starts to show:

```console runnable
$ mysql learner -e "show grants for labapp@localhost"
Grants for labapp@localhost
GRANT USAGE ON *.* TO `labapp`@`localhost`
GRANT `labread`@`%` TO `labapp`@`localhost`
```

```console runnable
$ mysql learner -e "show grants for labapp@localhost using labread"
Grants for labapp@localhost
GRANT USAGE ON *.* TO `labapp`@`localhost`
GRANT SELECT ON `learner`.`rl_orders` TO `labapp`@`localhost`
GRANT `labread`@`%` TO `labapp`@`localhost`
```

The first reading shows the role grant and the privilege nowhere; the second shows the privilege because it was asked to assume the role. That is not a presentation detail. It is the behaviour:

```console runnable
$ MYSQL_PWD=labpass mysql -h 127.0.0.1 -u labapp -e "select current_user() as me, coalesce(current_role(), 'nothing') as role"
me	role
labapp@localhost	NONE
```

```console runnable
$ MYSQL_PWD=labpass mysql -h 127.0.0.1 -u labapp -e "select count(*) from learner.rl_orders" 2>&1 | head -2
ERROR 1142 (42000) at line 1: SELECT command denied to user 'labapp'@'localhost' for table 'rl_orders'
```

The account has the role and is denied the privilege, because a granted role in MySQL is not active until the session activates it. Nothing in Postgres behaves this way; an inherited membership there applies from the first statement. Here it has to be asked for:

```console runnable
$ MYSQL_PWD=labpass mysql -h 127.0.0.1 -u labapp -e "set role labread; select current_role() as role; select count(*) as rows_seen from learner.rl_orders"
role
`labread`@`%`
rows_seen
3
```

That is the same `SET ROLE` as Postgres with an entirely different meaning. In Postgres it swaps the identity privileges are checked against, and can only move to a role the session is already a member of; in MySQL it adds the role's privileges to the session's own and is the only way to get them at all.

Two settings and one account property change that. The settings are global:

```console runnable
$ mysql learner -e "select @@activate_all_roles_on_login as activate_all, @@mandatory_roles as mandatory"
activate_all	mandatory
0	
```

Zero is the default, so every session starts with no role active, and the other variable would name roles activated for every account on the server. The account property is per account and is the one to reach for:

```console runnable
$ mysql learner -e "alter user labapp@localhost default role labread"
```

```console runnable
$ mysql learner -e "select user, host, default_role_user, default_role_host from mysql.default_roles"
user	host	default_role_user	default_role_host
labapp	localhost	labread	%
```

```console runnable
$ MYSQL_PWD=labpass mysql -h 127.0.0.1 -u labapp -e "select current_role() as role; select count(*) as rows_seen from learner.rl_orders"
role
`labread`@`%`
rows_seen
3
```

A fresh connection now has the role already active, and the account behaves the way a Postgres role with an inheriting membership behaves. Which is the trade in one line: Postgres decides activation once, when the grant is made, and MySQL decides it per session with a default per account.

## Locking and expiring in MySQL

The two columns the role flag borrowed are both real account properties on their own. Locking is the equivalent of NOLOGIN:

```console runnable
$ mysql learner -e "alter user labapp@localhost account lock"
```

```console runnable
$ MYSQL_PWD=labpass mysql -h 127.0.0.1 -u labapp -e "select 1" 2>&1 | head -2
ERROR 3118 (HY000): Access denied for user 'labapp'@'localhost'. Account is locked.
```

Unlike the Postgres refusal, that one tells the client exactly what is wrong, which is a reasonable choice for a different reason: an account is locked by an administrator, so there is nothing to be learned by guessing. Unlock it and expire the password instead:

```console runnable
$ mysql learner -e "alter user labapp@localhost account unlock"
```

```console runnable
$ mysql learner -e "alter user labapp@localhost password expire"
```

```console runnable
$ mysql learner -e "select user, host, password_expired from mysql.user where user = 'labapp'"
user	host	password_expired
labapp	localhost	Y
```

```console runnable
$ MYSQL_PWD=labpass mysql -h 127.0.0.1 -u labapp -e "select 1" 2>&1 | head -2
Please use --connect-expired-password option or invoke mysql in interactive mode.
```

That is not a refusal from the server. It is the client declining to continue, because an expired MySQL password does not block the connection; it puts the session in a restricted state where the only statement allowed is the one that sets a new password. That is the whole difference from the Postgres valid-until date, which refuses the connection outright and leaves the account holder no way to fix it. Setting a password clears the flag:

```console runnable
$ mysql learner -e "alter user labapp@localhost identified by 'labpass2'"
```

```console runnable
$ mysql learner -e "select user, host, plugin, password_expired, length(authentication_string) as verifier_length from mysql.user where user = 'labapp'"
user	host	plugin	password_expired	verifier_length
labapp	localhost	caching_sha2_password	N	70
```

The verifier is a different length because it is a different format, and like the Postgres one it is never printed in this course. The account definition is printable with the hash taken out:

```console runnable
$ mysql learner -e "show create user labapp@localhost" > cu.txt 2>&1; sed -E 's/ AS .*/ AS <the hash>/' cu.txt
CREATE USER for labapp@localhost
CREATE USER `labapp`@`localhost` IDENTIFIED WITH 'caching_sha2_password' AS <the hash>
```

The connection limit has the same name and nearly the same meaning as the Postgres one, with one difference: it is a property of the account rather than of the role, so the two halves of the account name each get their own:

```console runnable
$ mysql learner -e "alter user labapp@localhost with max_user_connections 1"
```

```console runnable
$ mysql learner -e "select user, host, max_user_connections from mysql.user where user = 'labapp'"
user	host	max_user_connections
labapp	localhost	1
```

Clean up both, and both go without any of the dependency trouble the Postgres drop had, because MySQL has no object ownership to speak of:

```console runnable
$ mysql learner -e "drop user labapp@localhost"
```

```console runnable
$ mysql learner -e "drop role labread"
```

```console runnable
$ mysql learner -e "select count(*) as left_behind from mysql.user where user in ('labapp', 'labread')"
left_behind
0
```

## And in SQLite

SQLite has no accounts, no roles, no passwords and no privileges:

```console runnable
$ cd lite
```

There is an authorizer interface a program embedding the library can install to veto statements one by one, and it is not compiled into the command-line tool and is not reachable from SQL:

```console runnable
$ sqlite3 roles.db "pragma compile_options;" | grep -c -i "auth"
0
```

There is no function that names a current user either, because there is nobody to name:

```console runnable
$ sqlite3 roles.db "select count(*) from pragma_function_list where name like '%user%';"
0
```

What takes the place of all of it is the file:

```console runnable
$ stat -c '%a %U %G %n' roles.db
644 learner learner roles.db
```

```console runnable
$ stat -c '%a %U %G %n' /home/learner
750 learner learner /home/learner
```

```console runnable
$ sudo -u nobody sqlite3 roles.db "select count(*) from orders" 2>&1 | head -2
Error: unable to open database "roles.db": unable to open database file
```

The database is readable by anybody who can reach the file, and that read failed for a reason that has nothing to do with SQLite: the directory above it is closed to everybody but its owner. Put a copy somewhere a second account can reach:

```console runnable
$ cp roles.db /var/tmp/rl-roles.db; chmod 644 /var/tmp/rl-roles.db; stat -c '%a %U %G %n' /var/tmp/rl-roles.db
644 learner learner /var/tmp/rl-roles.db
```

```console runnable
$ sudo -u nobody sqlite3 /var/tmp/rl-roles.db "select count(*) from orders" 2>&1 | head -2
3
```

Another account read the table, with no password, no account, nothing granted and nothing asked. Now take the mode away:

```console runnable
$ chmod 600 /var/tmp/rl-roles.db
```

```console runnable
$ sudo -u nobody sqlite3 /var/tmp/rl-roles.db "select count(*) from orders" 2>&1 | head -2
Error: unable to open database "/var/tmp/rl-roles.db": unable to open database file
```

```console runnable
$ rm -f /var/tmp/rl-roles.db
```

That is the entire access control model. The account is the operating system account, the privilege list is the file mode, the granularity is the whole database because there is only one file, and there is no read-only grant because the library expects to write a journal beside it. Which is why a shared SQLite database is a decision about directory permissions, and why anything that needs two accounts with different access to the same data needs a server.

```console runnable
$ cd ..
```

## What to remember

A role is the only kind of account object there is, and the difference between a user and a group is the one boolean column `rolcanlogin`.

Roles are cluster-wide and live in a shared catalog, so a role that owns a table in one database is the same role in every database of that cluster.

`pg_roles` prints eight asterisks where the password verifier is, and only a superuser reading `pg_authid` sees the real column, which is why every reading in this lesson prints its method and its length and never its value.

A fresh cluster already has sixteen predefined roles whose names start with `pg_`, the prefix is reserved, and each one is a bundle of permissions you grant rather than an attribute you set.

The client is told that password authentication failed and nothing more, whether the password was wrong or the role's valid-until date had passed; the server log is the only place those two are distinguished.

A connection limit of zero refuses every connection without touching the sessions already open, and the limit does not apply to a superuser so that a cluster at its limit can still be administered.

`ALTER ROLE ... SET` puts a setting in `pg_db_role_setting` rather than in the role's row, so the same role can carry one value in one database and another elsewhere.

A membership carries three options, admin and inherit and set, and it is the grant's inherit option that decides whether privileges flow, not the member role's `rolinherit` attribute.

`ALTER ROLE ... NOINHERIT` only supplies the default for grants made afterwards, so an existing membership keeps inheriting until it is granted again.

`SET ROLE` changes `current_user` and leaves `session_user` alone, and it can only reach a role the session is already a member of with the set option.

CREATE ROLE is not a half-superuser: its holder is automatically admin of the roles it creates and cannot create, drop or alter a superuser.

A role cannot be dropped while it owns an object or holds a privilege, `REASSIGN OWNED BY` moves the objects and `DROP OWNED BY` destroys them along with the privileges, and memberships never block a drop at all.

In MySQL an account is a user and a host together, a role is an account that is locked with an expired password, and a granted role does nothing until a session activates it or the account is given it as a default role.

In SQLite the account is the operating system account and the privilege list is the file mode, so two accounts needing different access to the same data need a server.

```quiz
id: rl-q1
question: What is the difference between a user and a group in Postgres
options:
  - text: One boolean column, rolcanlogin, on the same kind of object, since CREATE USER is CREATE ROLE with LOGIN implied
    correct: true
    explain: Both statements printed CREATE ROLE and the server kept no record of which spelling was used. There is one object, and the convention of calling one a user and the other a group is only a convention.
  - text: A user is a row in pg_authid and a group is a row in pg_auth_members
    why: pg_auth_members holds memberships, not roles. Both the group and the user in the lesson were rows in pg_authid with twelve columns each.
  - text: A user can own objects and a group cannot
    why: A group owns objects perfectly well, and the role that owned the table in the drop section could not log in. Ownership has nothing to do with the login attribute.
  - text: A user is created per database and a group is cluster-wide
    why: Both are cluster-wide. The catalog is shared, which is why pg_authid sits in the pg_global tablespace and why a role dropped is dropped everywhere.
```
```quiz
id: rl-q2
question: Why does selecting rolpassword from pg_roles print eight asterisks
options:
  - text: The view is defined over pg_authid with that constant in place of the column, so a role that may read the view still cannot read anybody's verifier
    correct: true
    explain: The asterisks are a literal in the view definition, not a masked value and not a hash. The real column is in pg_authid, which is readable only by a superuser.
  - text: The verifier is eight bytes long once it has been hashed
    why: The verifier printed in the lesson was 133 characters of SCRAM-SHA-256, which includes an iteration count, a salt and two keys. The asterisks are not a length.
  - text: The password had not been set for that role
    why: A role without a password has a null there, as app_read did. Null and the asterisks are two different readings.
  - text: psql masks any column whose name contains password
    why: It is the server's view definition, not the client. The same select through any other client gives the same asterisks.
```
```quiz
id: rl-q3
question: A client is told that password authentication failed. What are the two different causes that produce that identical message, and where are they distinguished
options:
  - text: A wrong password and a valid-until date that has passed, distinguished only in the server log, where one names the expiry and the other names the matched authentication rule
    correct: true
    explain: That is the pair the lesson measured byte for byte. The client message is deliberately uninformative because it faces a network, so the log is the only place to look.
  - text: A wrong password and a role that cannot log in, distinguished by the error code
    why: A role that cannot log in gets its own message saying it is not permitted to log in, and it arrives before any password is asked for.
  - text: A wrong password and a connection limit that has been reached, distinguished by the DETAIL line sent to the client
    why: The limit has its own message about too many connections for the role, and no DETAIL line is sent to the client in any of these cases.
  - text: Both causes are distinguished in the client message if the client asks for verbose errors
    why: There is nothing more to ask for. The server sends one line and keeps the reason to itself.
```
```quiz
id: rl-q4
question: What does a connection limit of zero on a role do
options:
  - text: It refuses every new connection as that role with a message about too many connections, leaves the sessions already open alone, and does not apply to a superuser
    correct: true
    explain: Which makes it a way to take an application offline without dropping its work and without changing its password. The superuser exemption is deliberate so that a cluster at its limit is still administrable.
  - text: It means no limit, the same as the default
    why: No limit is minus one, which is what the roles in the lesson started with. Zero is a real limit and it is the smallest one.
  - text: It terminates every session currently connected as that role
    why: Nothing in the limit touches an existing session. The one holding a pg_sleep in the lesson carried on while the next connection was refused.
  - text: It refuses connections for everybody, superusers included
    why: A superuser ignores the per-role limit, which is the only reason the lesson could keep administering the cluster between the two measurements.
```
```quiz
id: rl-q5
question: A role is a member of a group and inherits its privileges. You run ALTER ROLE on the member with NOINHERIT. What happens to the existing membership
options:
  - text: Nothing. It keeps inheriting, because the grant's own inherit option decides, and the role attribute only supplies the default for grants made afterwards
    correct: true
    explain: This is the mistake the lesson is built around. The attribute read f, the catalog row still read t, and the member still read the table. The way to change an existing membership is to grant it again.
  - text: It stops inheriting immediately, which is what the attribute means
    why: The measurement says otherwise. After the attribute was turned off, the same select still returned its three rows and the membership row still had inherit_option t.
  - text: It stops inheriting at the member's next connection
    why: It never stops. The next connection, and every one after it, inherits until the membership itself is replaced.
  - text: The membership is revoked
    why: Nothing is revoked. The row is untouched, which is exactly the problem.
```
```quiz
id: rl-q6
question: What does SET ROLE change, and what can it reach
options:
  - text: It changes current_user and leaves session_user as the role that authenticated, and it can only reach a role the session is a member of with the set option
    correct: true
    explain: Which is why it is not an escalation. The two values are also what makes an audit trail possible, one recording who connected and the other recording which role did the work.
  - text: It changes both current_user and session_user for the rest of the session
    why: session_user is fixed at authentication and the lesson printed it unchanged while current_user was the other role. That is the point of having two.
  - text: It can reach any role in the cluster, which is why only superusers should be allowed to use it
    why: A session that is not a member is refused with a message about permission denied to set role, and so is a member whose grant was made with set false.
  - text: It changes the privileges but not the identity, so current_user still names the login role
    why: current_user is the identity privileges are checked against, and it is precisely what changed. The role it moved to is what the next statement is checked against.
```
```quiz
id: rl-q7
question: What can a role with the CREATE ROLE attribute and no superuser attribute do
options:
  - text: Create, alter and drop ordinary roles, and administer the ones it created, but not create, drop or alter a superuser and not grant the superuser attribute
    correct: true
    explain: Both refusals in the lesson came with the same DETAIL saying only a superuser may do that. Being automatically admin of the roles it creates is what makes the attribute usable at all.
  - text: Everything a superuser can do except bypass row-level security
    why: It cannot touch a superuser at all, and bypassing row-level security is its own separate attribute.
  - text: Create roles, but not grant any membership, which still needs a superuser
    why: It granted a membership onward in the lesson and was automatically the admin of the role it created, which is the right that lets it grant one.
  - text: Grant itself the superuser attribute, since it may alter any role
    why: That is the one thing the DETAIL rules out in so many words. A role cannot hand itself an attribute it does not have.
```
```quiz
id: rl-q8
question: A role cannot be dropped because objects depend on it. What is the difference between REASSIGN OWNED BY and DROP OWNED BY
options:
  - text: Reassign moves the objects to another role and leaves the privileges alone, while drop owned revokes the privileges and destroys the objects the role still owns
    correct: true
    explain: Which is why the safe order on anything real is reassign first and drop owned second, so that the only thing left for the destructive command to destroy is grants.
  - text: They do the same thing, one naming a new owner and the other using the current role
    why: One of them deletes tables. The DETAIL in the lesson named an owned table in one case and a privilege on somebody else's table in the other, and only reassign is safe for the first.
  - text: Reassign handles privileges and drop owned handles ownership
    why: The other way round for the privileges. Reassign moves ownership only, and the privileges a role holds are cleared by drop owned.
  - text: Both are needed in every case, because neither alone clears a role
    why: The role that owned a table was dropped straight after a reassign, with no drop owned at all. Which command is needed depends on what the dependency is.
```
```quiz
id: rl-q9
question: In MySQL an account has been granted a role and is still refused the privilege the role holds. Why
options:
  - text: A granted role is not active until the session activates it with SET ROLE, or until the account is given it as a default role, or until the server is told to activate all roles on login
    correct: true
    explain: The account read NONE for its current role and was denied the select, and both the explicit set role and the default role fixed it. Nothing in Postgres behaves this way.
  - text: The grant has not been flushed to the privilege tables yet
    why: The grant was in mysql.role_edges immediately and show grants listed it. The privilege was missing because the role was not active, not because the grant was not there.
  - text: The role was granted to the wrong half of the account name
    why: The edge table showed both halves matching the account that connected. The host part is a real source of this kind of confusion, but it was not the cause here.
  - text: Roles in MySQL only carry global privileges, not privileges on one table
    why: The role held a select on one table and handed it over the moment it was activated.
```

```task
id: rl-attrs
title: Two roles and three refusals
folder: /home/learner/lab/rl-attrs
timeout: 300
setup: |
  d=/home/learner/lab/rl-attrs
  mkdir -p "$d"
  rm -f "$d"/*.txt
goal: |
  Build a cluster on port 6007 whose authentication file trusts the Unix socket and asks for a scram password on 127.0.0.1. Create a role called app_read with no login and a role called app_login with the password labpass, then collect the three refusals a login can meet. Write four files:

  1. `made.txt` -- two lines, each a role name and whether it may log in separated by a space, in name order
  2. `nologin.txt` -- the part of the refusal app_read gets over the socket that says it is not permitted to log in
  3. `expired.txt` -- the part of the server log line that says the password has expired, after giving app_login a valid-until date in the past and trying to connect over 127.0.0.1
  4. `limit.txt` -- the part of the refusal app_login gets over 127.0.0.1 once its connection limit is zero, naming the role
hints:
  - 'The authentication file is two lines and has to be written before the server starts, or reloaded afterwards; writing it with printf is enough.'
  - 'Concatenating a boolean into text with the double pipe operator gives the words true and false.'
  - 'A valid-until date in the past is only checked when a password is asked for, so the attempt has to go to 127.0.0.1 rather than to the socket.'
  - 'The client is told nothing about the expiry, so the third file comes from the server log and not from the connection attempt.'
solution: |
  cd /home/learner/lab/rl-attrs
  rm -f made.txt nologin.txt expired.txt limit.txt p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "port = 6007" "listen_addresses = '127.0.0.1'" "unix_socket_directories = '/home/learner/lab/rl-attrs'" >> p/postgresql.conf
  printf '%s\n' "local all all trust" "host all all 127.0.0.1/32 scram-sha-256" > p/pg_hba.conf
  pg_ctl -D p -l p.log start
  export PGHOST=/home/learner/lab/rl-attrs
  timeout 90 sh -c 'until psql -w -p 6007 -d postgres -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -q -p 6007 -d postgres -c "create role app_read"
  psql -w -q -p 6007 -d postgres -c "create user app_login with password 'labpass'"
  psql -w -q -A -t -p 6007 -d postgres -c "select rolname || ' ' || rolcanlogin from pg_roles where rolname in ('app_read', 'app_login') order by 1" > made.txt
  psql -w -p 6007 -d postgres -U app_read -c "select 1" 2>&1 | grep -o 'is not permitted to log in' > nologin.txt
  psql -w -q -p 6007 -d postgres -c "alter role app_login valid until '2020-01-01'"
  PGPASSWORD=labpass psql -w -h 127.0.0.1 -p 6007 -d postgres -U app_login -c "select 1" > /dev/null 2>&1
  grep -o 'has an expired password' p.log | head -1 > expired.txt
  psql -w -q -p 6007 -d postgres -c "alter role app_login valid until 'infinity'"
  psql -w -q -p 6007 -d postgres -c "alter role app_login connection limit 0"
  PGPASSWORD=labpass psql -w -h 127.0.0.1 -p 6007 -d postgres -U app_login -c "select 1" 2>&1 | grep -o 'too many connections for role "app_login"' > limit.txt
  pg_ctl -D p -m fast stop
checks:
  - name: "one attribute apart"
    run: cd /home/learner/lab/rl-attrs && test -s made.txt && cat made.txt
    expect: |
      app_login true
      app_read false
  - name: "the one that may not connect at all"
    run: cd /home/learner/lab/rl-attrs && test -s nologin.txt && cat nologin.txt
    expect: |
      is not permitted to log in
  - name: "what the client was not told"
    run: cd /home/learner/lab/rl-attrs && test -s expired.txt && cat expired.txt
    expect: |
      has an expired password
  - name: "and how many at once"
    run: cd /home/learner/lab/rl-attrs && test -s limit.txt && cat limit.txt
    expect: |
      too many connections for role "app_login"
```
```task
id: rl-inherit
title: The attribute that changed nothing
folder: /home/learner/lab/rl-inherit
timeout: 300
setup: |
  d=/home/learner/lab/rl-inherit
  mkdir -p "$d"
  rm -f "$d"/*.txt
goal: |
  Build a cluster on port 6008 with a database shop holding a table orders with three rows. Create app_read with a select on that table, create app_login, grant the first to the second, and then prove what the role's inherit attribute does and does not change. Write four files:

  1. `granted.txt` -- the membership's admin, inherit and set options on one line separated by spaces
  2. `kept.txt` -- one line, taken after altering app_login to noinherit, holding how many rows app_login can still read and the membership's inherit option, separated by a space
  3. `regranted.txt` -- the part of the error app_login gets after the membership is revoked and granted again, naming the table
  4. `became.txt` -- one line with the current user and the session user after app_login runs SET ROLE to app_read, separated by a space
hints:
  - 'The three options are columns of pg_auth_members, which has to be joined to pg_roles twice because it stores the role and the member as oids.'
  - 'Nothing about the membership row changes when the attribute does, which is the whole point of the second file.'
  - 'A session that is not inheriting can still read the catalog, so both halves of the second file can come from one connection as app_login.'
  - 'Passing -q to psql keeps the SET command tag out of the output, which the last file needs.'
solution: |
  cd /home/learner/lab/rl-inherit
  rm -f granted.txt kept.txt regranted.txt became.txt p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "port = 6008" "unix_socket_directories = '/home/learner/lab/rl-inherit'" >> p/postgresql.conf
  pg_ctl -D p -l p.log start
  export PGHOST=/home/learner/lab/rl-inherit
  timeout 90 sh -c 'until psql -w -p 6008 -d postgres -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -q -p 6008 -d postgres -c "create database shop"
  psql -w -q -p 6008 -d shop -c "create table orders (id int primary key, amount numeric(10,2))"
  psql -w -q -p 6008 -d shop -c "insert into orders values (1, 9.99), (2, 19.99), (3, 29.99)"
  psql -w -q -p 6008 -d shop -c "create role app_read"
  psql -w -q -p 6008 -d shop -c "create user app_login"
  psql -w -q -p 6008 -d shop -c "grant select on orders to app_read"
  psql -w -q -p 6008 -d shop -c "grant app_read to app_login"
  psql -w -q -A -t -p 6008 -d shop -c "select m.admin_option || ' ' || m.inherit_option || ' ' || m.set_option from pg_auth_members m join pg_roles r on r.oid = m.member join pg_roles g on g.oid = m.roleid where g.rolname = 'app_read' and r.rolname = 'app_login'" > granted.txt
  psql -w -q -p 6008 -d shop -c "alter role app_login noinherit"
  psql -w -q -A -t -p 6008 -d shop -U app_login -c "select (select count(*) from orders) || ' ' || (select m.inherit_option from pg_auth_members m join pg_roles r on r.oid = m.member join pg_roles g on g.oid = m.roleid where g.rolname = 'app_read' and r.rolname = 'app_login')" > kept.txt
  psql -w -q -p 6008 -d shop -c "revoke app_read from app_login" -c "grant app_read to app_login"
  psql -w -p 6008 -d shop -U app_login -c "select count(*) from orders" 2>&1 | grep -o 'permission denied for table orders' > regranted.txt
  psql -w -q -A -t -p 6008 -d shop -U app_login -c "set role app_read" -c "select current_user::text || ' ' || session_user::text" > became.txt
  pg_ctl -D p -m fast stop
checks:
  - name: "three options on one grant"
    run: cd /home/learner/lab/rl-inherit && test -s granted.txt && cat granted.txt
    expect: |
      false true true
  - name: "the attribute said no and the grant said yes"
    run: cd /home/learner/lab/rl-inherit && test -s kept.txt && cat kept.txt
    expect: |
      3 true
  - name: "granted again under the new default"
    run: cd /home/learner/lab/rl-inherit && test -s regranted.txt && cat regranted.txt
    expect: |
      permission denied for table orders
  - name: "who it became and who it stayed"
    run: cd /home/learner/lab/rl-inherit && test -s became.txt && cat became.txt
    expect: |
      app_read app_login
```
```task
id: rl-drop
title: A role that will not drop, and one that is not active
folder: /home/learner/lab/rl-drop
timeout: 300
setup: |
  d=/home/learner/lab/rl-drop
  mkdir -p "$d"
  rm -f "$d"/*.txt
goal: |
  Build a cluster on port 6009 with a database shop holding a table orders. Make one role the owner of a second table and give another role a select on orders, find out why neither can be dropped, clear each with the right command and prove both are gone. Then, on the course MySQL server, create an account and a role and show that the account does not get the privilege until it activates the role. Write four files:

  1. `owner.txt` -- the part of the DETAIL line that names what the first role owns
  2. `privileges.txt` -- the part of the DETAIL line that names what the second role holds
  3. `gone.txt` -- how many of the two roles are left in pg_roles once both have been dropped
  4. `inactive.txt` -- two lines, the MySQL account's current role on a fresh connection and then how many rows it can count after a SET ROLE
hints:
  - 'The two DETAIL lines are different because one dependency is ownership and the other is a privilege, and the two commands that clear them are not interchangeable.'
  - 'REASSIGN OWNED BY needs a role to give the objects to, and learner will do.'
  - 'DROP OWNED BY is the one that clears a privilege, and on a role that owns nothing it is safe.'
  - 'A MySQL role is not active until a session asks for it, and the function that names the active one returns the word NONE rather than a null when there is none.'
solution: |
  cd /home/learner/lab/rl-drop
  rm -f owner.txt privileges.txt gone.txt inactive.txt p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "port = 6009" "unix_socket_directories = '/home/learner/lab/rl-drop'" >> p/postgresql.conf
  pg_ctl -D p -l p.log start
  export PGHOST=/home/learner/lab/rl-drop
  timeout 90 sh -c 'until psql -w -p 6009 -d postgres -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -q -p 6009 -d postgres -c "create database shop"
  psql -w -q -p 6009 -d shop -c "create table orders (id int primary key, amount numeric(10,2))"
  psql -w -q -p 6009 -d shop -c "create role owner_role" -c "create table owned (id int)" -c "alter table owned owner to owner_role"
  psql -w -p 6009 -d shop -c "drop role owner_role" 2>&1 | grep -o 'owner of table owned' > owner.txt
  psql -w -q -p 6009 -d shop -c "reassign owned by owner_role to learner"
  psql -w -q -p 6009 -d shop -c "drop role owner_role"
  psql -w -q -p 6009 -d shop -c "create role priv_role" -c "grant select on orders to priv_role"
  psql -w -p 6009 -d shop -c "drop role priv_role" 2>&1 | grep -o 'privileges for table orders' > privileges.txt
  psql -w -q -p 6009 -d shop -c "drop owned by priv_role" -c "drop role priv_role"
  psql -w -q -A -t -p 6009 -d shop -c "select count(*) from pg_roles where rolname in ('owner_role', 'priv_role')" > gone.txt
  pg_ctl -D p -m fast stop
  mysql learner -e "drop user if exists labapp@localhost"
  mysql learner -e "drop role if exists labread"
  mysql learner -e "drop table if exists rl_orders"
  mysql learner -e "create table rl_orders (id int primary key, amount decimal(10,2))"
  mysql learner -e "insert into rl_orders values (1, 9.99), (2, 19.99), (3, 29.99)"
  mysql learner -e "create user labapp@localhost identified by 'labpass'"
  mysql learner -e "create role labread"
  mysql learner -e "grant select on learner.rl_orders to labread"
  mysql learner -e "grant labread to labapp@localhost"
  MYSQL_PWD=labpass mysql -NB -h 127.0.0.1 -u labapp -e "select coalesce(current_role(), 'none at all')" > inactive.txt
  MYSQL_PWD=labpass mysql -NB -h 127.0.0.1 -u labapp -e "set role labread; select count(*) from learner.rl_orders" >> inactive.txt
  mysql learner -e "drop user labapp@localhost"
  mysql learner -e "drop role labread"
  mysql learner -e "drop table rl_orders"
checks:
  - name: "what the first role owns"
    run: cd /home/learner/lab/rl-drop && test -s owner.txt && cat owner.txt
    expect: |
      owner of table owned
  - name: "what the second role holds"
    run: cd /home/learner/lab/rl-drop && test -s privileges.txt && cat privileges.txt
    expect: |
      privileges for table orders
  - name: "both cleared the right way"
    run: cd /home/learner/lab/rl-drop && test -s gone.txt && cat gone.txt
    expect: |
      0
  - name: "granted and not active"
    run: cd /home/learner/lab/rl-drop && test -s inactive.txt && cat inactive.txt
    expect: |
      NONE
      3
```
