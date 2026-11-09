---
id: database-and-role-settings
title: "Settings on a database or a role"
summary: "A parameter does not have to live in postgresql.conf and it does not have to be set by hand in every session. It can be attached to a database, to a role, or to one role in one database, and the server works out which of those a new session gets. This lesson sets the same parameter at five levels, reads the winner and its source out of pg_settings, finds every stored setting in one small catalog, takes them all off again, and ends on the parameter that does not exist until you invent it - the mechanism an application uses to tell the database who is asking."
minutes: 45
objectives:
  - Name the levels a parameter can be set at, in the order the server resolves them
  - Attach a parameter to a database with ALTER DATABASE SET and read it in a new session
  - Attach one to a role, and to one role in one database, and predict which wins
  - Read the winner's source out of pg_settings and say which level it names
  - Find every stored setting in pg_db_role_setting and read its four shapes
  - Say why a session SET beats all of them and what RESET returns to
  - Explain why SET ROLE does not pick up the other role's settings
  - Recognise the three refusals - a parameter that needs a restart, one that does not exist, and a value that is not valid
  - Define a custom parameter with a dot in its name and read it with current_setting
  - Grant a non-superuser the right to set a parameter, and read pg_parameter_acl
  - Take settings off with RESET and RESET ALL, and know what a dropped role leaves behind
  - Say which dump program carries these settings and which does not
sources:
  - title: "PostgreSQL ALTER DATABASE"
    url: https://www.postgresql.org/docs/18/sql-alterdatabase.html
  - title: "PostgreSQL ALTER ROLE"
    url: https://www.postgresql.org/docs/18/sql-alterrole.html
resources:
  - kind: reference
    title: "PostgreSQL Setting Parameters"
    url: https://www.postgresql.org/docs/18/config-setting.html
  - kind: reference
    title: "PostgreSQL pg_db_role_setting"
    url: https://www.postgresql.org/docs/18/catalog-pg-db-role-setting.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

There is a question that comes up the first week of running a database for somebody else. The
reporting user needs a statement timeout of thirty seconds and the batch loader needs none at all;
one database on the cluster wants a different time zone; an application wants its own setting that
PostgreSQL has never heard of, so that a view can tell which tenant is asking. None of that belongs
in postgresql.conf, because postgresql.conf is one file for the whole cluster and because editing it
means a reload, a change-management ticket and a line somebody has to remember to remove.

The answer is that a parameter can be stored against a database, against a role, or against one role
in one database, and the server assembles the right set when a session starts. Those settings live in
the catalog, so they are transactional, they are visible to a query, and they travel with a
pg_dumpall. This lesson works through all of it with one parameter set at five levels at once, so the
order of resolution is something you watch rather than something you look up. [[configuration]] is
where the file and ALTER SYSTEM live; this is everything above them.

## The chain, and what each link is called

Start from nothing, with the parameter at its compiled-in default.

```console runnable
$ psql -q -c "ALTER DATABASE learner RESET ALL" -c "DROP ROLE IF EXISTS ds_a" -c "DROP ROLE IF EXISTS ds_b"
NOTICE:  role "ds_a" does not exist, skipping
NOTICE:  role "ds_b" does not exist, skipping
$ psql -tA -F '|' -c "select name, setting, unit, boot_val, reset_val, source from pg_settings where name = 'statement_timeout'"
statement_timeout|0|ms|0|0|default
```


Six fields worth knowing. `setting` is the current value in the parameter's own unit, `unit` is that
unit, `boot_val` is the value compiled into the server, `reset_val` is what a bare `RESET` in this
session would go back to, and `source` is the level the current value came from. All of them agree on
zero, which for `statement_timeout` means no timeout, and the source says `default` - nothing in this
cluster has an opinion yet.

The source field takes one of a fixed set of words, and the words are the levels. In resolution order,
lowest first - `default`, then `configuration file`, then `command line`, then `global`, then
`database`, then `user`, then `database user`, then `client`, then `session`. The last three are per
connection, the four before them are stored in the catalog, and the three before those are the
cluster's own configuration. Everything in this lesson is one of those words.

Not every parameter can be set at every level, and `context` is how you tell.

```console runnable
$ psql -tA -F '|' -c "select name, context, vartype, coalesce(unit, '(none)') from pg_settings where name in ('statement_timeout', 'work_mem', 'lc_messages', 'log_connections', 'shared_buffers') order by 1"
lc_messages|superuser|string|(none)
log_connections|superuser-backend|string|(none)
shared_buffers|postmaster|integer|8kB
statement_timeout|user|integer|ms
work_mem|user|integer|kB
```


`user` means any session may set it, which is the loosest context and the one most parameters have.
`superuser` means a session may set it only if it is a superuser or has been granted the right, which
we do later. `superuser-backend` means it can only be set while the connection is being established,
which rules out a plain `SET`. `postmaster` means it is fixed until the server restarts. Note also
that `unit` is not cosmetic - `shared_buffers` counts 8 kB blocks and `work_mem` counts kilobytes, so
a bare number means different things for different parameters, and writing the unit is always safer.

## A setting on a database

One statement attaches it, and the session that ran the statement is not affected.

```console runnable
$ psql -q -tA -F '|' -c "ALTER DATABASE learner SET statement_timeout = '1min'" -c "select current_setting('statement_timeout'), source from pg_settings where name = 'statement_timeout'"
0|default
```


Still zero, still `default`. A stored setting is read when a session starts, so the session that wrote
it has already read its own settings and will not read them again. That is the single most common
surprise here. Open a new session and the value is there.

```console runnable
$ psql -tA -F '|' -c "select current_setting('statement_timeout'), setting, source, reset_val from pg_settings where name = 'statement_timeout'"
1min|60000|database|60000
$ psql -tA -F '|' -c "select source, sourcefile is null, sourceline is null from pg_settings where name = 'statement_timeout'"
database|t|t
```


`1min` as written, 60000 in the parameter's unit of milliseconds, the source naming the level it came
from, and `reset_val` now 60000 as well - a `RESET` in this session goes back to the database's value,
not to zero. The two null checks are the contrast with postgresql.conf: a value that came from a file
reports the file and the line it was read from, and a value that came from the catalog has neither.
That pair of columns is how you answer the question of where on earth a value came from, which
[[monitoring]] uses in anger.

The storage is one row in one catalog.

```console runnable
$ psql -tAc "select setconfig from pg_db_role_setting where setdatabase = (select oid from pg_database where datname = 'learner') and setrole = 0"
{statement_timeout=1min}
```


`setconfig` is a text array of name equals value strings, exactly as they would be written to a
configuration file. One row holds every parameter attached to the same database and role combination,
which is why the array is there.

## A setting on a role, and on a role in one database

Two roles to experiment with, and a parameter on the first of them.

```console runnable
$ psql -q -c "CREATE ROLE ds_a LOGIN PASSWORD 'labpass'" -c "CREATE ROLE ds_b LOGIN PASSWORD 'labpass'" -c "ALTER ROLE ds_a SET statement_timeout = '2min'"
$ PGPASSWORD=labpass psql -h 127.0.0.1 -U ds_a -d learner -tA -F '|' -c "select current_user, current_setting('statement_timeout'), source from pg_settings where name = 'statement_timeout'"
ds_a|2min|user
```


The role's own value wins over the database's, and the source says `user` - the word is historical,
and it means role. Now the most specific level of all.

```console runnable
$ psql -c "ALTER ROLE ds_a IN DATABASE learner SET statement_timeout = '3min'"
ALTER ROLE
$ PGPASSWORD=labpass psql -h 127.0.0.1 -U ds_a -d learner -tA -F '|' -c "select current_setting('statement_timeout'), source from pg_settings where name = 'statement_timeout'"
3min|database user
```


`ALTER ROLE ... IN DATABASE ... SET` applies when that role connects to that database and at no other
time, and its source is the compound word `database user`. This is the level that answers the
reporting-user question from the top of the lesson: one role, one database, one timeout, nothing else
on the cluster affected.

There is a fourth combination - no particular database and no particular role - which is a cluster
default stored in the catalog rather than in the file.

```console runnable
$ psql -c "ALTER ROLE ALL SET statement_timeout = '4min'"
ALTER ROLE
$ psql -tA -F '|' -c "select coalesce(d.datname, 'all databases'), coalesce(r.rolname, 'all roles'), s.setconfig from pg_db_role_setting s left join pg_database d on d.oid = s.setdatabase left join pg_roles r on r.oid = s.setrole where s.setconfig::text like '%statement_timeout%' order by 1, 2"
all databases|all roles|{statement_timeout=4min}
all databases|ds_a|{statement_timeout=2min}
learner|all roles|{statement_timeout=1min}
learner|ds_a|{statement_timeout=3min}
```


Four rows, one per combination, and the join turns the two zeroes into words. Read them as a grid:
all databases and all roles, one database and all roles, all databases and one role, one database and
one role. That is the whole of what this catalog can express, and the resolution order is the order
you just read, most specific last.

Watch two different roles land on two different values from the same four rows.

```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -U ds_b -d learner -tA -F '|' -c "select current_setting('statement_timeout'), source from pg_settings where name = 'statement_timeout'"
1min|database
$ PGPASSWORD=labpass psql -h 127.0.0.1 -U ds_b -d postgres -tA -F '|' -c "select current_setting('statement_timeout'), source from pg_settings where name = 'statement_timeout'"
4min|global
```


`ds_b` has nothing of its own, so in the learner database it gets the database's minute and in another
database it gets the cluster-wide four minutes with the source `global`. Nothing about `ds_b` was
configured; the difference is entirely in which rows applied.

## The session wins, and RESET goes back to the start

A plain `SET` beats every stored level, which is what makes it useful.

```console runnable
$ PGPASSWORD=labpass psql -q -h 127.0.0.1 -U ds_a -d learner -tA -F '|' -c "SET statement_timeout = '5min'" -c "select current_setting('statement_timeout'), source, reset_val from pg_settings where name = 'statement_timeout'"
5min|session|180000
```


The source is `session` and `reset_val` is still the role-in-database value - three minutes in
milliseconds. That is what `reset_val` is for.

```console runnable
$ PGPASSWORD=labpass psql -q -h 127.0.0.1 -U ds_a -d learner -tAc "SET statement_timeout = '5min'" -c "RESET statement_timeout" -c "show statement_timeout"
3min
```


`RESET` returns the parameter to the value the session started with, which here is the stored one. It
is not a synonym for the default, and `SET statement_timeout TO DEFAULT` means exactly the same thing
as `RESET`. If you want the compiled-in zero back you have to ask for zero.

Two scopes narrower than a session.

```console runnable
$ PGPASSWORD=labpass psql -q -h 127.0.0.1 -U ds_a -d learner -tAc "BEGIN" -c "SET LOCAL statement_timeout = '5min'" -c "show statement_timeout" -c "COMMIT" -c "show statement_timeout"
5min
3min
$ PGPASSWORD=labpass psql -q -h 127.0.0.1 -U ds_a -d learner -tAc "BEGIN" -c "SET statement_timeout = '5min'" -c "ROLLBACK" -c "show statement_timeout"
3min
```


`SET LOCAL` lasts to the end of the transaction and then the previous value is back. And a plain
`SET` inside a transaction is rolled back with it - settings are transactional, which catches people
who think of them as a property of the connection. [[transactions]] has the general rule that this is
a case of.

One more per-connection level sits between the stored settings and `SET`.

```console runnable
$ PGOPTIONS='-c statement_timeout=90s' psql -tA -F '|' -c "select current_setting('statement_timeout'), source from pg_settings where name = 'statement_timeout'"
90s|client
```


Anything the client passes in its startup packet reports the source `client`, and libpq takes those
from the `PGOPTIONS` environment variable. A connection string can carry the same thing in its
`options` parameter, which is how a pooler or an application framework pins a parameter for every
connection it opens without touching the catalog. [[from-application-code]] covers the pooling side,
including the thing to watch - a pooled connection keeps whatever the last session set unless the
pool resets it.

## SET ROLE does not re-read the role's settings

This one is worth two minutes of your attention, because it is a trap with no error message.

```console runnable
$ psql -q -tA -c "SET ROLE ds_a" -c "select current_user, current_setting('statement_timeout')"
ds_a|1min
```


The session is now `ds_a` and the timeout is still the one the session started with - the database's
minute, not the role's two minutes. Role settings are applied once, at connection time, from the role
that authenticated. `SET ROLE` changes privileges and nothing else. If you switch roles to run work
as somebody else, their settings are not part of the deal and you have to apply them yourself.

## What you cannot attach

Three refusals, each with a different cause. First, a parameter whose value is fixed for the life of
the server.

```console runnable
$ psql -c "ALTER DATABASE learner SET shared_buffers = '1GB'" 2>&1 | head -2
ERROR:  parameter "shared_buffers" cannot be changed without restarting the server
$ psql -c "ALTER DATABASE learner SET log_connections = on" 2>&1 | head -2
ERROR:  parameter "log_connections" cannot be set after connection start
```


A `postmaster` parameter cannot be changed without a restart, and a `superuser-backend` one cannot be
set after the connection has started - so neither can be stored against a database, because storing
it would promise something the server cannot deliver. The check happens at `ALTER` time, which is
better than finding out at login.

Then a name that is not a parameter, and two values that are not valid.

```console runnable
$ psql -c "ALTER DATABASE learner SET nosuch_param = 1" 2>&1 | head -2
ERROR:  unrecognized configuration parameter "nosuch_param"
$ psql -c "ALTER DATABASE learner SET work_mem = 'banana'" 2>&1 | head -3
ERROR:  invalid value for parameter "work_mem": "banana"
$ psql -c "ALTER ROLE ds_a SET statement_timeout = 'nonsense'" 2>&1 | head -3
ERROR:  invalid value for parameter "statement_timeout": "nonsense"
```


Unrecognized parameter for the name, invalid value for the value, and the same validation on
`ALTER ROLE` as on `ALTER DATABASE`. Everything is checked when you write it, which means a stored
setting cannot break logins later - with one exception worth knowing, which is that a parameter whose
valid range depends on another parameter can be stored and then become unusable. That is rare enough
to mention and not to demonstrate.

## Settings your application invents

The error above said the parameter was unrecognized. A name with a dot in it is a different story.

```console runnable
$ psql -c "ALTER DATABASE learner SET myapp.tenant = 'acme'"
ALTER DATABASE
$ psql -tA -F '|' -c "show myapp.tenant" -c "select current_setting('myapp.tenant')"
acme
acme
```


That worked, and the value is readable in a new session two ways - `show`, and the function
`current_setting`. A name of the form prefix dot name is a custom parameter, sometimes called a
placeholder, and PostgreSQL accepts it without knowing anything about it. There is no type, no range
and no validation; it is a string you can store against a database, a role, or a session.

It is not, however, in the usual place.

```console runnable
$ psql -tA -F '|' -c "select (select count(*) from pg_settings where name = 'myapp.tenant'), (select count(*) from pg_settings where name like 'myapp.%'), current_setting('myapp.tenant')"
0|0|acme
```


Zero rows in `pg_settings` under its own name and zero under the prefix, while `current_setting`
returns the value perfectly well. Custom parameters are not listed in `pg_settings` in PostgreSQL 18,
so a script that enumerates settings from that view will not see them. `show` and `current_setting`
are the way to read one, and the catalog row you saw earlier is the way to find out that one was
stored.

A name nobody has set is still an error, and there is a second argument for exactly that case.

```console runnable
$ psql -c "select current_setting('myapp.missing')" 2>&1 | head -2
ERROR:  unrecognized configuration parameter "myapp.missing"
$ psql -tA -F '|' -c "select current_setting('myapp.missing', true) is null"
t
```


`current_setting(name, true)` returns null instead of raising when the parameter is not defined. That
is the form to write in a view or a policy, because a definition that raises in a session where the
application forgot to set the value is a definition that fails closed in the least helpful way.

A session can set one too, and a function can set one for other code to read.

```console runnable
$ psql -q -tA -F '|' -c "SET myapp.tenant = 'beta'" -c "select current_setting('myapp.tenant'), (select count(*) from pg_db_role_setting where setconfig::text like '%myapp%')"
beta|1
$ psql -tA -F '|' -c "select set_config('myapp.tenant', 'gamma', false), current_setting('myapp.tenant')"
gamma|gamma
```


`set_config` is the function form of `SET`, and its third argument says whether the change is local to
the transaction - false means session-wide, true means `SET LOCAL`. The pair of them is the standard
way an application announces who is asking, which a row security policy then reads with
`current_setting`. [[roles-and-security]] builds the policy half of that pattern.

## Who may set what

A non-superuser setting a `superuser` context parameter is refused.

```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -U ds_a -d learner -c "SET lc_messages = 'C'" 2>&1 | head -3
ERROR:  permission denied to set parameter "lc_messages"
```


The right to set one parameter can be granted on its own, which is a PostgreSQL 15 addition and much
narrower than handing out superuser.

```console runnable
$ psql -c "GRANT SET ON PARAMETER lc_messages TO ds_a"
GRANT
$ psql -tA -F '|' -c "select parname, paracl from pg_parameter_acl where parname = 'lc_messages'"
lc_messages|{postgres=sA/postgres,ds_a=s/postgres}
```


The grant is recorded in `pg_parameter_acl`, a catalog with one row per parameter that anybody has
been granted anything on. The letter `s` is the right to `SET`, and `A` is the right to run
`ALTER SYSTEM` on it; the bootstrap superuser's entry appears alongside yours the moment the row is
created, the same way a table's owner shows up in its ACL. With the grant in place the earlier
statement works.

```console runnable
$ PGPASSWORD=labpass psql -q -h 127.0.0.1 -U ds_a -d learner -tAc "SET lc_messages = 'C'" -c "show lc_messages"
C
```


Taking it back takes the row with it.

```console runnable
$ psql -q -c "REVOKE SET ON PARAMETER lc_messages FROM ds_a"
$ psql -tA -F '|' -c "select count(*) from pg_parameter_acl where parname = 'lc_messages'"
0
```


No rows at all, because the catalog only stores parameters with a non-default ACL. [[the-catalogs]]
has the general shape; the thing to remember here is that this privilege is per parameter and that
`GRANT SET ON PARAMETER` is the alternative to making somebody a superuser so they can raise one
timeout.

## Taking them off again

`RESET` at each level, most specific first, with a login in between to see what is left.

```console runnable
$ psql -c "ALTER ROLE ds_a IN DATABASE learner RESET statement_timeout"
ALTER ROLE
$ PGPASSWORD=labpass psql -h 127.0.0.1 -U ds_a -d learner -tA -F '|' -c "select current_setting('statement_timeout'), source from pg_settings where name = 'statement_timeout'"
2min|user
```


The role-in-database row is gone, so `ds_a` falls back to its own role setting.

```console runnable
$ psql -c "ALTER ROLE ds_a RESET ALL"
ALTER ROLE
$ PGPASSWORD=labpass psql -h 127.0.0.1 -U ds_a -d learner -tA -F '|' -c "select current_setting('statement_timeout'), source from pg_settings where name = 'statement_timeout'"
1min|database
```


`RESET ALL` empties the role's whole array, so now the database's value applies.

```console runnable
$ psql -c "ALTER DATABASE learner RESET statement_timeout"
ALTER DATABASE
$ psql -tA -F '|' -c "select current_setting('statement_timeout'), source from pg_settings where name = 'statement_timeout'"
4min|global
```


And with the database's row gone, the cluster-wide row is what is left.

```console runnable
$ psql -c "ALTER ROLE ALL RESET statement_timeout"
ALTER ROLE
$ psql -tA -F '|' -c "select current_setting('statement_timeout'), source from pg_settings where name = 'statement_timeout'"
0|default
$ psql -tAc "select count(*) from pg_db_role_setting where setconfig::text like '%statement_timeout%'"
0
```


Back to the compiled-in default with the source to match, and nothing stored anywhere. Note the shape
of these statements: `RESET` names one parameter, `RESET ALL` empties the row, and the level is chosen
by which object you name. There is no statement that removes a parameter from every level at once, so
if a value is appearing from somewhere unexpected, the catalog query from earlier is how you find it.

## A dropped role takes its settings with it

```console runnable
$ psql -q -c "ALTER ROLE ds_b SET work_mem = '64MB'"
$ psql -tAc "select count(*) from pg_db_role_setting where setrole = (select oid from pg_roles where rolname = 'ds_b')"
1
$ psql -q -c "DROP ROLE ds_b"
$ psql -tAc "select count(*) from pg_db_role_setting where setconfig::text like '%work_mem%'"
0
```


One row while the role exists, no rows after the drop. The dependency is maintained by the server, so
there is nothing to clean up by hand, and the same is true of a dropped database. This is also why
these rows store oids rather than names, and why the join in the earlier query was necessary to read
them.

## What a dump carries

Put two settings back and look for them in each program's output.

```console runnable
$ psql -q -c "ALTER ROLE ds_a SET statement_timeout = '2min'" -c "ALTER DATABASE learner SET statement_timeout = '1min'"
$ pg_dumpall --globals-only --no-role-passwords | grep "^ALTER ROLE ds_a SET"
ALTER ROLE ds_a SET statement_timeout TO '2min';
```


`pg_dumpall --globals-only` writes roles, their memberships and their settings, which makes it the
only thing in the toolbox that preserves this half of a cluster's configuration. Note the quoting -
the value is emitted as a string literal, which is what makes the restore idempotent.

The per-database settings come out of `pg_dump`, but only one way.

```console runnable
$ pg_dump --schema-only --create learner | grep -i "^ALTER DATABASE"
ALTER DATABASE learner OWNER TO learner;
ALTER DATABASE learner SET "myapp.tenant" TO 'acme';
ALTER DATABASE learner SET statement_timeout TO '1min';
$ pg_dump --schema-only learner | grep -i -c "ALTER DATABASE"
0
```


With `--create`, which emits the `CREATE DATABASE` statement, the settings attached to that database
come with it - including the custom parameter, quoted because of the dot. Without `--create`, the dump
is the contents of a database and has none of them, because there is no statement in it that names
the database at all. That distinction has bitten a lot of migrations. [[backup-and-restore]] covers
which program to reach for.

```console runnable
$ psql -q -c "ALTER DATABASE learner RESET ALL" -c "DROP ROLE ds_a"
$ psql -tA -F '|' -c "select current_setting('statement_timeout'), source from pg_settings where name = 'statement_timeout'"
0|default
$ psql -c "show myapp.tenant" 2>&1 | head -2
ERROR:  unrecognized configuration parameter "myapp.tenant"
$ psql -tAc "select count(*) from pg_db_role_setting where setdatabase = (select oid from pg_database where datname = 'learner')"
0
```


Everything back where it started, and the custom parameter is unrecognized again, since it never
existed as anything other than a stored string.

## Other engines

MySQL has global and session scope and nothing in between.

```console runnable
$ mysql -B -N -e "select @@global.wait_timeout, @@session.wait_timeout"
28800	28800
$ mysql -B -N -e "set session wait_timeout = 100; select @@session.wait_timeout, @@global.wait_timeout"
100	28800
```


The two scopes are written as one name with a prefix, and a session change leaves the global value
alone - the same shape as a PostgreSQL `SET`. What MySQL does not have is a level attached to a
database or to a user.

```console runnable
$ mysql learner -e "alter database learner set wait_timeout = 100" 2>&1 | head -2
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'set wait_timeout = 100' at line 1
$ mysql -B -N -e "select count(*) from performance_schema.persisted_variables"
0
```


`ALTER DATABASE` in MySQL takes a character set, a collation and little else, so the statement is a
syntax error rather than a refusal. Its one stored mechanism is `SET PERSIST`, which writes the value
into a file the server reads at startup and records in `performance_schema.persisted_variables` -
cluster-wide, like `ALTER SYSTEM`, with no per-database or per-user form. A per-user limit does exist,
but it covers query and connection rates rather than parameters.

SQLite has pragmas, and the question there is which ones survive closing the file.

```console runnable
$ rm -f /home/learner/lab/ds.db /home/learner/lab/ds.db-wal /home/learner/lab/ds.db-shm
$ sqlite3 /home/learner/lab/ds.db "create table t (x int); pragma user_version = 7; pragma cache_size = 99; select (select count(*) from t), (select 1);"
0|1
$ sqlite3 /home/learner/lab/ds.db "pragma user_version; pragma cache_size;"
7
-2000
```


Two pragmas set on one connection, and on the next connection one of them is still 7 while the other
is back to the default of minus 2000, which means two megabytes rather than a page count. `user_version`
is stored in the database header, and `cache_size` is a property of the connection. There is no list
of which is which other than the documentation, and no catalog to query for the ones that are stored.

The most consequential persistent pragma is the journal mode.

```console runnable
$ sqlite3 /home/learner/lab/ds.db "pragma journal_mode = wal;"
wal
$ sqlite3 /home/learner/lab/ds.db "pragma journal_mode;"
wal
```


Set once, and every later connection to that file gets it. That is as close as SQLite comes to a
stored setting, and it is a decision about the file rather than about a user or a session.
[[other-engines]] has the rest of the comparison.

```console runnable
$ rm -f /home/learner/lab/ds.db /home/learner/lab/ds.db-wal /home/learner/lab/ds.db-shm
```

```quiz
id: ds-order
question: "A parameter is set on the database, on the role, and on that role in that database. Which value does a new session of that role in that database get?"
options:
  - text: The role-in-database value, which is the most specific of the three
    correct: true
  - text: The database value, because a database outranks a role
    correct: false
  - text: The role value, because a role is more specific than a database
    correct: false
  - text: None of them, since three settings for one parameter is a conflict the server refuses
    correct: false
explain: "The stored levels resolve least specific first, so a cluster-wide row is overridden by a database row, which is overridden by a role row, which is overridden by a row naming both. pg_settings reports the winner's level in its source column, and for this case the word is `database user`."
```

```quiz
id: ds-now
question: "You run `ALTER DATABASE app SET statement_timeout = '1min'` in a session connected to `app`. What does `show statement_timeout` print in that same session?"
options:
  - text: Whatever it printed before, because stored settings are read when a session starts
    correct: true
  - text: 1min, because the change is visible to the session that made it
    correct: false
  - text: 1min, but only after the transaction commits
    correct: false
  - text: An error saying the parameter was changed by another command
    correct: false
explain: "A session reads the stored settings for its database and its role once, while the connection is being established. Writing a new one changes what the next session will read and nothing about the current one. If you want it now, SET it in the session as well - which is also the usual reason people believe the ALTER did not work."
```

```quiz
id: ds-global
question: "`ALTER ROLE ALL SET work_mem = '32MB'`. Where is that stored and what does `pg_settings.source` say when it is the winner?"
options:
  - text: In pg_db_role_setting with both oids zero, and the source says global
    correct: true
  - text: In postgresql.auto.conf, and the source says configuration file
    correct: false
  - text: In pg_db_role_setting with both oids zero, and the source says default
    correct: false
  - text: In pg_authid against every existing role, and the source says user
    correct: false
explain: "ALTER ROLE ALL SET is the catalog's cluster-wide level - one row with no database and no role - and its source word is global. It is not the same thing as ALTER SYSTEM, which writes postgresql.auto.conf and reports configuration file, and it does not touch the individual roles."
```

```quiz
id: ds-reset
question: "A session's role has `statement_timeout` set to 3min. The session runs `SET statement_timeout = '5min'` and then `RESET statement_timeout`. What is the value?"
options:
  - text: 3min, because RESET returns to the value the session started with
    correct: true
  - text: 0, because RESET returns a parameter to its compiled-in default
    correct: false
  - text: 5min, because RESET only applies to parameters set by SET LOCAL
    correct: false
  - text: 0, because the stored role setting was consumed by the SET
    correct: false
explain: "RESET and SET TO DEFAULT both mean the same thing, and the thing they mean is reset_val - the value this session resolved at startup, stored settings included. The compiled-in default is boot_val, and getting back to it means setting the value explicitly."
```

```quiz
id: ds-setrole
question: "A session connects as `alice` and runs `SET ROLE bob`, where `bob` has `work_mem` set to 64MB. What is `work_mem` after the SET ROLE?"
options:
  - text: Whatever the session resolved at connection time, because SET ROLE does not re-read settings
    correct: true
  - text: 64MB, because the session is now running as bob
    correct: false
  - text: 64MB, but only for the duration of the current transaction
    correct: false
  - text: The default, because switching roles discards the previous role's settings
    correct: false
explain: "Role settings are applied once, during authentication, from the role that logged in. SET ROLE changes which privileges apply and nothing else, and the same is true of SET SESSION AUTHORIZATION. If a job needs another role's parameters it has to connect as that role or set them itself."
```

```quiz
id: ds-custom
question: "`ALTER DATABASE app SET audit.actor = 'web'` succeeds, but `select * from pg_settings where name = 'audit.actor'` returns no rows. Why?"
options:
  - text: Custom parameters are not listed in pg_settings, and current_setting reads them instead
    correct: true
  - text: The parameter only exists in sessions that have set it themselves
    correct: false
  - text: pg_settings hides parameters that no session has read yet
    correct: false
  - text: The row is there but restricted to superusers, so the query returned nothing
    correct: false
explain: "A name with a dot in it is accepted without being a real parameter - no type, no range, no validation. It is readable with show and with current_setting, and the stored one is visible in pg_db_role_setting, but it is not in pg_settings in PostgreSQL 18. A script that enumerates that view will not find it."
```

```quiz
id: ds-cannot
question: "Which of these is refused by `ALTER DATABASE app SET`?"
options:
  - text: "`shared_buffers`, because it cannot be changed without restarting the server"
    correct: true
  - text: "`work_mem`, because a memory parameter is per backend and not per database"
    correct: false
  - text: "`audit.actor`, because the parameter does not exist"
    correct: false
  - text: "`statement_timeout`, because a timeout has to be set by the client"
    correct: false
explain: "The check is the parameter's context. A postmaster parameter like shared_buffers is fixed until a restart and a superuser-backend one cannot be set after the connection starts, so neither can be stored - the ALTER refuses rather than promising something login cannot deliver. A name with a dot is accepted precisely because it is not a real parameter."
```

```quiz
id: ds-grant
question: "A non-superuser needs to set `log_min_duration_statement`, a superuser-context parameter, in its own sessions. What is the narrowest way to allow it?"
options:
  - text: "`GRANT SET ON PARAMETER log_min_duration_statement TO the_role`"
    correct: true
  - text: Make the role a superuser, since parameter rights cannot be granted separately
    correct: false
  - text: "`ALTER ROLE the_role SET log_min_duration_statement`, which also grants the right to change it"
    correct: false
  - text: Grant the role membership in pg_read_all_settings
    correct: false
explain: "GRANT SET ON PARAMETER, added in PostgreSQL 15, gives one role the right to set one parameter, and the grant is recorded in pg_parameter_acl with the letter s. The ALTER ROLE form stores a value for that role but gives it no right to change it, and pg_read_all_settings is about reading. There is also GRANT ALTER SYSTEM ON PARAMETER for writing the value into the server's own configuration."
```

```quiz
id: ds-dump
question: "Which program's output carries a parameter attached to a database with ALTER DATABASE SET?"
options:
  - text: "`pg_dump --create`, and `pg_dumpall`, but not a plain `pg_dump`"
    correct: true
  - text: Every form of pg_dump, since the setting belongs to the database being dumped
    correct: false
  - text: Only pg_dumpall, because per-database settings are cluster-level objects
    correct: false
  - text: Neither, because settings are configuration rather than schema and have to be reapplied by hand
    correct: false
explain: "A plain pg_dump writes the contents of a database and never names the database itself, so there is nowhere to put an ALTER DATABASE statement. With --create it emits the CREATE DATABASE and the settings along with it, and pg_dumpall includes both those and the role settings. Role settings come only from pg_dumpall --globals-only."
```

```mistakes
- mistake: Expecting ALTER DATABASE SET to change the current session
  fix: Open a new session, or SET the parameter in this one as well. Stored settings are read while a connection is being established, so the session that wrote one has already read its own.
- mistake: Reading RESET as a way back to the default
  fix: Read it as a way back to reset_val, which is what the session resolved at startup including every stored setting. SET TO DEFAULT means the same thing. Getting the compiled-in value means writing it out.
- mistake: Using SET ROLE to pick up another role's parameters
  fix: Connect as that role, or set the parameters yourself. SET ROLE changes privileges only, because role settings are applied once during authentication.
- mistake: Putting a per-application parameter in postgresql.conf
  fix: Attach it to the database or the role that needs it. One file for the whole cluster means a reload for every change and a line nobody dares remove, and the catalog version is transactional and visible to a query.
- mistake: Enumerating settings from pg_settings and expecting custom ones
  fix: Read a custom parameter with current_setting, and find stored ones in pg_db_role_setting. A name with a dot is not listed in pg_settings at all.
- mistake: Calling current_setting on a custom parameter that may not be set
  fix: Pass true as the second argument, which returns null instead of raising. A view or a policy that raises when the application forgot to set a value fails in the least useful way possible.
- mistake: Granting superuser so somebody can raise one timeout
  fix: Use GRANT SET ON PARAMETER for that one parameter. The grant is per parameter, recorded in pg_parameter_acl, and revocable without touching anything else.
- mistake: Assuming a plain pg_dump carries the database's settings
  fix: Use pg_dump --create for the per-database ones and pg_dumpall --globals-only for the role ones. A plain dump never names the database, so it has nowhere to put them.
- mistake: Setting a parameter on a pooled connection and trusting it to stay
  fix: Set it inside the transaction with SET LOCAL, or make the pool reset on release. A pooled connection handed to the next request keeps whatever the last one left behind.
- mistake: Hunting through postgresql.conf for a value that is not in it
  fix: Read source, sourcefile and sourceline from pg_settings. A value from the catalog names its level and has no file or line, which tells you to go and query pg_db_role_setting instead.
```

## Practice

```task
id: xs-levels
title: "Set one parameter at three levels"
goal: |
  Work in `/home/learner/lab/databases/sett`. Create a login role `xs_r` with the password `labpass`.

  Attach `work_mem` of `8MB` to the `learner` database, then `16MB` to the role, then `32MB` to that
  role in that database. After each one, connect over TCP as `xs_r` to `learner` and read the value
  and the level it came from.

  Take all three settings off again and drop the role when you are done.

  Write four files, each one line, pipe separated where there are two values:

  1. `db.txt`: the value and the source with only the database setting in place.
  2. `role.txt`: the value and the source with the role setting added.
  3. `both.txt`: the value and the source with the role-in-database setting added.
  4. `rows.txt`: the number of rows in `pg_db_role_setting` whose stored array mentions `work_mem`.
folder: /home/learner/lab/databases/sett
setup: |
  mkdir -p /home/learner/lab/databases/sett
  rm -f /home/learner/lab/databases/sett/*.txt
  psql -q -c "ALTER DATABASE learner RESET work_mem" -c "DROP ROLE IF EXISTS xs_r" 2>/dev/null
hints:
  - "PGPASSWORD=labpass psql -h 127.0.0.1 -U xs_r -d learner opens a session as that role."
  - "current_setting gives the value in written units and pg_settings.source gives the level."
  - "The source words for the three levels are database, user and database user."
checks:
  - name: The database setting applies to a role with nothing of its own
    run: cd /home/learner/lab/databases/sett && test -s db.txt && cat db.txt
    expect: "8MB|database"
  - name: The role setting wins over the database
    run: cd /home/learner/lab/databases/sett && test -s role.txt && cat role.txt
    expect: "16MB|user"
  - name: The role in one database wins over both
    run: cd /home/learner/lab/databases/sett && test -s both.txt && cat both.txt
    expect: "32MB|database user"
  - name: All three are stored as three rows of one catalog
    run: cd /home/learner/lab/databases/sett && test -s rows.txt && cat rows.txt
    expect: "3"
solution: |
  cd /home/learner/lab/databases/sett
  psql -q -c "CREATE ROLE xs_r LOGIN PASSWORD 'labpass'"
  psql -q -c "ALTER DATABASE learner SET work_mem = '8MB'"
  PGPASSWORD=labpass psql -h 127.0.0.1 -U xs_r -d learner -tA -F '|' -c "select current_setting('work_mem'), source from pg_settings where name = 'work_mem'" > db.txt
  psql -q -c "ALTER ROLE xs_r SET work_mem = '16MB'"
  PGPASSWORD=labpass psql -h 127.0.0.1 -U xs_r -d learner -tA -F '|' -c "select current_setting('work_mem'), source from pg_settings where name = 'work_mem'" > role.txt
  psql -q -c "ALTER ROLE xs_r IN DATABASE learner SET work_mem = '32MB'"
  PGPASSWORD=labpass psql -h 127.0.0.1 -U xs_r -d learner -tA -F '|' -c "select current_setting('work_mem'), source from pg_settings where name = 'work_mem'" > both.txt
  psql -q -tAc "select count(*) from pg_db_role_setting where setconfig::text like '%work_mem%'" > rows.txt
  psql -q -c "ALTER ROLE xs_r IN DATABASE learner RESET ALL" -c "ALTER ROLE xs_r RESET ALL" -c "ALTER DATABASE learner RESET work_mem" -c "DROP ROLE xs_r"
  cat db.txt role.txt both.txt rows.txt
```

```task
id: xs-custom
title: "Invent a parameter"
goal: |
  Work in `/home/learner/lab/databases/sett`. Attach a custom parameter `app.region` with the value
  `eu-west` to the `learner` database, and read it back in a new session.

  Then show where it is and where it is not - the stored array in the catalog holds it, and
  `pg_settings` does not list it. Finally read a parameter nobody has defined in the form that
  returns null rather than raising.

  Take the setting off again when you are done.

  Write four files, each one line:

  1. `val.txt`: the value a new session reads for `app.region`.
  2. `hidden.txt`: the number of rows `pg_settings` has for names starting with `app.`.
  3. `stored.txt`: the first element of the stored array for the `learner` database.
  4. `safe.txt`: whether `current_setting` returns null for `app.missing` when asked not to raise.
folder: /home/learner/lab/databases/sett
setup: |
  mkdir -p /home/learner/lab/databases/sett
  rm -f /home/learner/lab/databases/sett/*.txt
  psql -q -c "ALTER DATABASE learner RESET ALL" 2>/dev/null
hints:
  - "show reads a custom parameter and so does current_setting, with the same result."
  - "setconfig is a text array, so setconfig[1] is its first element."
  - "current_setting takes a second argument that turns the error for an undefined parameter into a null."
checks:
  - name: A new session reads the invented parameter
    run: cd /home/learner/lab/databases/sett && test -s val.txt && cat val.txt
    expect: "eu-west"
  - name: It is not listed in pg_settings
    run: cd /home/learner/lab/databases/sett && test -s hidden.txt && cat hidden.txt
    expect: "0"
  - name: It is stored in the catalog like any other setting
    run: cd /home/learner/lab/databases/sett && test -s stored.txt && cat stored.txt
    expect: "app.region=eu-west"
  - name: An undefined parameter can be read without raising
    run: cd /home/learner/lab/databases/sett && test -s safe.txt && cat safe.txt
    expect: "t"
solution: |
  cd /home/learner/lab/databases/sett
  psql -q -c "ALTER DATABASE learner SET app.region = 'eu-west'"
  psql -q -tAc "show app.region" > val.txt
  psql -q -tAc "select count(*) from pg_settings where name like 'app.%'" > hidden.txt
  psql -q -tAc "select setconfig[1] from pg_db_role_setting where setdatabase = (select oid from pg_database where datname = 'learner')" > stored.txt
  psql -q -tAc "select current_setting('app.missing', true) is null" > safe.txt
  psql -q -c "ALTER DATABASE learner RESET app.region"
  cat val.txt hidden.txt stored.txt safe.txt
```

```task
id: xs-grant
title: "Grant one parameter"
goal: |
  Work in `/home/learner/lab/databases/sett`. Create a login role `xs_g` with the password `labpass`
  and have it try to set `lc_messages`, which is a superuser-context parameter, over a TCP session.

  Grant that role the right to set exactly that parameter, check the catalog that records the grant,
  and have the role set it successfully. Then revoke the grant and look at the catalog again.

  Drop the role when you are done.

  Write four files, each one line:

  1. `denied.txt`: the number of permission denied lines the first attempt produced.
  2. `acl.txt`: whether `pg_parameter_acl` now records a SET grant for `xs_g` on that parameter.
  3. `allowed.txt`: the value the role reads back after setting it to `C`.
  4. `after.txt`: the number of rows `pg_parameter_acl` has for that parameter after the revoke.
folder: /home/learner/lab/databases/sett
setup: |
  mkdir -p /home/learner/lab/databases/sett
  rm -f /home/learner/lab/databases/sett/*.txt
  psql -q -c "DROP ROLE IF EXISTS xs_g" 2>/dev/null
hints:
  - "The refusal goes to stderr, so redirect it before counting the lines."
  - "paracl is an array of grant strings, and the letter for SET is s, so a text comparison with like will do."
  - "Revoking the last grant on a parameter removes its row from the catalog entirely."
checks:
  - name: A superuser parameter is refused to a plain role
    run: cd /home/learner/lab/databases/sett && test -s denied.txt && cat denied.txt
    expect: "1"
  - name: The grant is recorded against the parameter
    run: cd /home/learner/lab/databases/sett && test -s acl.txt && cat acl.txt
    expect: "t"
  - name: The role can now set it
    run: cd /home/learner/lab/databases/sett && test -s allowed.txt && cat allowed.txt
    expect: "C"
  - name: Revoking the last grant removes the row
    run: cd /home/learner/lab/databases/sett && test -s after.txt && cat after.txt
    expect: "0"
solution: |
  cd /home/learner/lab/databases/sett
  psql -q -c "CREATE ROLE xs_g LOGIN PASSWORD 'labpass'"
  PGPASSWORD=labpass psql -h 127.0.0.1 -U xs_g -d learner -c "SET lc_messages = 'C'" 2>&1 | grep -c "permission denied to set parameter" > denied.txt
  psql -q -c "GRANT SET ON PARAMETER lc_messages TO xs_g"
  psql -q -tAc "select paracl::text like '%xs_g=s/%' from pg_parameter_acl where parname = 'lc_messages'" > acl.txt
  PGPASSWORD=labpass psql -q -h 127.0.0.1 -U xs_g -d learner -tAc "SET lc_messages = 'C'" -c "show lc_messages" > allowed.txt
  psql -q -c "REVOKE SET ON PARAMETER lc_messages FROM xs_g"
  psql -q -tAc "select count(*) from pg_parameter_acl where parname = 'lc_messages'" > after.txt
  psql -q -c "DROP ROLE xs_g"
  cat denied.txt acl.txt allowed.txt after.txt
```
