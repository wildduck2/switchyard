---
id: client-defaults
title: "Client defaults"
summary: "The settings a connection starts life with, the six places each one can come from, and the order the server resolves them in."
minutes: 55
objectives:
  - "Name the four client default categories and say which of the settings an ordinary role may not change."
  - "Set the same parameter at six different rungs and read back which one won."
  - "Use the four clocks that bound a statement, a lock wait, a transaction and an idle session."
  - "Change how a value is read and printed without changing the value."
  - "Read the equivalent per connection state in MySQL and SQLite and say what neither has."
---

Every setting in the three previous lessons belonged to the cluster. One value, one server, everybody affected. This lesson is about the other kind: settings that belong to a connection, where two sessions on the same server can disagree about what a date means, how long a statement may run, or which schema a bare table name refers to, and both are correct.

That makes this group the easiest to use and the easiest to be caught by. A setting that one connection can change is a setting an application can change for itself, and the value it sees is not the value in the file. There are six places the value can come from, and the whole first half of this lesson is learning to read which one won.

The cluster is its own, on port 5465, with autovacuum off and one parameter set in the file so that the file rung has something in it to beat.

```console runnable
$ initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1; printf "autovacuum = off\nstatement_timeout = '30s'\n" >> pg/postgresql.conf; echo initdb ok
initdb ok
```

```console runnable
$ pg_ctl -D pg -l pg.log -o "-p 5465 -k /home/learner/lab/cl" start | tail -1
server started
```

```console runnable
$ export PGHOST=/home/learner/lab/cl PGPORT=5465 PGDATABASE=postgres
```

## Four categories, forty six settings

Read the categories first, as every lesson in this module has.

```console runnable
$ psql -c "select category, count(*) from pg_settings where category like 'Client Connection Defaults%' group by 1 order by 1"
                        category                        | count 
--------------------------------------------------------+-------
 Client Connection Defaults / Locale and Formatting     |    12
 Client Connection Defaults / Other Defaults            |     3
 Client Connection Defaults / Shared Library Preloading |     4
 Client Connection Defaults / Statement Behavior        |    27
(4 rows)
```

```console runnable
$ psql -c "select count(*) as settings from pg_settings where category like 'Client Connection Defaults%'"
 settings 
----------
       46
(1 row)
```

Forty six settings in four groups, and the shape of the split is worth a sentence each. Statement behaviour is much the largest because it holds the clocks, the transaction defaults and the handful of switches that decide what the server checks before it runs something. Locale and formatting is twelve settings about how a value is read and printed, which is a different subject from how it is stored, and the storage side belongs to [[localization]]. Shared library preloading is four settings about loading code into a backend. Other defaults is three leftovers.

Then the context column, which is the one that decides who may change what.

```console runnable
$ psql -c "select context, count(*) from pg_settings where category like 'Client Connection Defaults%' group by 1 order by 2 desc"
  context   | count 
------------+-------
 user       |    38
 superuser  |     6
 postmaster |     2
(3 rows)
```

Thirty eight of forty six may be set by any session for itself. That is the highest proportion of any category in the module and it is the point of the group. These are defaults a client is expected to override.

```console runnable
$ psql -c "select name, context from pg_settings where category like 'Client Connection Defaults%' and context <> 'user' order by context, name"
           name            |  context   
---------------------------+------------
 jit_provider              | postmaster
 shared_preload_libraries  | postmaster
 dynamic_library_path      | superuser
 event_triggers            | superuser
 extension_control_path    | superuser
 lc_messages               | superuser
 session_preload_libraries | superuser
 session_replication_role  | superuser
(8 rows)
```

The eight that are not plain user context fall into two kinds. The two postmaster ones are about code loaded into the server process before any connection exists, so there is no connection to set them for. The six superuser ones are each a setting where one role changing it for itself would let it do something the cluster did not intend, and `session_replication_role` is the clearest case, since it is the setting that suppresses triggers.

## The search path

The most used setting in the group resolves a bare table name. Read it before anything else.

```console runnable
$ psql -c "show search_path"
   search_path   
-----------------
 "$user", public
(1 row)
```

The default is two entries and the first of them is not a schema. It is a reference to the connecting role's own name, resolved at connection time, which is why the value in the file can be the same for everybody and still mean a different schema per role. There is no schema called `learner` in this cluster, so that entry resolves to nothing and disappears.

```console runnable
$ psql -c "select current_schemas(false) as on_the_path, current_schemas(true) as with_implicit"
 on_the_path |    with_implicit    
-------------+---------------------
 {public}    | {pg_catalog,public}
(1 row)
```

The function with `false` gives the path as the server will actually search it, and here that is one schema. The same function with `true` adds `pg_catalog` at the front, which is where the system tables and every built in function live. That entry is always searched first whether the path mentions it or not, which is why a table of your own called `pg_class` is a bad idea and also why you cannot shadow a built in function by putting a schema earlier in the path.

Make a schema the path does not name and put a table in it.

```console runnable
$ psql -q -c "create schema rep" -c "create table rep.sales (n int)" -c "insert into rep.sales values (7)" && echo "schema and table ready"
schema and table ready
```

```console runnable
$ psql -c "select n from sales"
ERROR:  relation "sales" does not exist
LINE 1: select n from sales
                      ^
```

The error is the ordinary one and it is worth reading carefully, because it does not say the table is in a schema you did not search. It says the relation does not exist, which is true as far as the resolution rules are concerned. A name that is not on the path is not a name.

```console runnable
$ psql -c "set search_path = rep, public" -c "select n from sales"
SET
 n 
---
 7
(1 row)
```

```console runnable
$ psql -c "set search_path = rep, public" -c "select current_schemas(false) as on_the_path"
SET
 on_the_path  
--------------
 {rep,public}
(1 row)
```

That is the whole mechanism. The setting is read at parse time for every statement, so changing it changes the meaning of statements already written, which is the reason a function that depends on the search path is a function whose behaviour depends on its caller. The fix is to schema qualify inside the function or to set the path on the function itself, and both belong to [[functions-and-procedures]].

## Six rungs, and the one that wins

Here is the part of the lesson worth the most. A client default can be set in six places, each one narrower than the last, and the server reports which place the value came from in a column called `source`. One parameter, set six times, read six times, is the whole subject.

Start at the bottom. The file has `statement_timeout` in it.

```console runnable
$ psql -c "select setting, source from pg_settings where name = 'statement_timeout'"
 setting |       source       
---------+--------------------
 30000   | configuration file
(1 row)
```

Thirty thousand milliseconds, from the configuration file. Note that the setting is reported in the unit the server stores it in rather than the one the file was written in, which was `30s`.

The first rung above the file is the database. A value set here applies to every connection to that database and to no other.

```console runnable
$ psql -c "alter database postgres set statement_timeout = '20s'"
ALTER DATABASE
```

```console runnable
$ psql -c "select setting, source from pg_settings where name = 'statement_timeout'"
 setting |  source  
---------+----------
 20000   | database
(1 row)
```

The source changed and the value changed. Nothing was reloaded and no session was involved, because this value is not in a file at all. It is a row in a catalogue table, read when a connection starts.

The next rung is the role.

```console runnable
$ psql -c "alter role learner set statement_timeout = '10s'"
ALTER ROLE
```

```console runnable
$ psql -c "select setting, source from pg_settings where name = 'statement_timeout'"
 setting | source 
---------+--------
 10000   | user
(1 row)
```

The role beat the database. That ordering is the one people get wrong, and the reason to learn it from the output rather than from a rule is that both readings are plausible: a database is a bigger thing than a role, so you might expect it to win, and it does not. The narrower the scope, the later it is applied.

Narrower still is one role in one database.

```console runnable
$ psql -c "alter role learner in database postgres set statement_timeout = '5s'"
ALTER ROLE
```

```console runnable
$ psql -c "select setting, source from pg_settings where name = 'statement_timeout'"
 setting |    source     
---------+---------------
 5000    | database user
(1 row)
```

Four rungs, each one beating the last. The fifth is the client, which means the connecting program asking for a value as part of making the connection. It can come from the `PGOPTIONS` environment variable or, as here, from the connection string itself.

```console runnable
$ psql "options='-c statement_timeout=2s'" -c "select setting, source from pg_settings where name = 'statement_timeout'"
 setting | source 
---------+--------
 2000    | client
(1 row)
```

The quoting there matters and it is the thing that makes people give up on this rung. The value of `options` is a single connection parameter whose content is a list of command line flags, so a value containing a space has to be quoted inside the connection string, or the space ends the parameter and the server is asked for a parameter called `search_path` that does not exist. Two settings in one `options` value is the normal case, and both arrive as source `client`.

The sixth and narrowest rung is a `SET` in the session.

```console runnable
$ psql -c "set statement_timeout = '1s'" -c "select setting, source, reset_val from pg_settings where name = 'statement_timeout'"
SET
 setting | source  | reset_val 
---------+---------+-----------
 1000    | session | 5000
(1 row)
```

Session beats everything, which is why it is the one to reach for while investigating something and the one never to leave behind in an application. The `reset_val` column alongside is the value a `RESET` would go back to, and here it is five thousand rather than thirty thousand: resetting a session does not return to the file, it returns to whatever the connection started with, which is the rung below.

The three stored rungs are rows in one catalogue table.

```console runnable
$ psql -c "select r.rolname, d.datname, s.setconfig from pg_db_role_setting s left join pg_roles r on r.oid = s.setrole left join pg_database d on d.oid = s.setdatabase order by 1, 2"
 rolname | datname  |        setconfig        
---------+----------+-------------------------
 learner | postgres | {statement_timeout=5s}
 learner |          | {statement_timeout=10s}
         | postgres | {statement_timeout=20s}
(3 rows)
```

Three rows and the pattern in the two key columns is the whole table. A row with both a role and a database is the narrowest rung, a row with a role and no database is the role rung, and a row with a database and no role is the database rung. The values are text in an array, written in the unit the statement used rather than the unit the server stores. There is no row anywhere for the file rung or for a session, which means this table is the only place to look for a stored override and also the only way to find one, since nothing in `pg_settings` will tell you a row exists.

Take all three away.

```console runnable
$ psql -q -c "alter role learner in database postgres reset statement_timeout" -c "alter role learner reset statement_timeout" -c "alter database postgres reset statement_timeout" && echo "three rungs reset"
three rungs reset
```

```console runnable
$ psql -c "select setting, source from pg_settings where name = 'statement_timeout'"
 setting |       source       
---------+--------------------
 30000   | configuration file
(1 row)
```

Back to the file. That sequence is worth doing by hand once, because an unexplained setting on a production cluster is almost always one of those three rows, left behind by somebody who set it for a reason that stopped applying years ago, and [[roles-and-security]] covers who is allowed to write them.

## The four clocks

Statement behaviour holds four settings that stop something taking too long, and they stop four different things. Start by looking at every setting whose name ends in the word.

```console runnable
$ psql -c "select name, setting, context from pg_settings where name like '%timeout' order by name"
                name                 | setting |  context  
-------------------------------------+---------+-----------
 archive_timeout                     | 0       | sighup
 authentication_timeout              | 60      | sighup
 checkpoint_timeout                  | 300     | sighup
 deadlock_timeout                    | 1000    | superuser
 idle_in_transaction_session_timeout | 0       | user
 idle_replication_slot_timeout       | 0       | sighup
 idle_session_timeout                | 0       | user
 lock_timeout                        | 0       | user
 statement_timeout                   | 30000   | user
 tcp_user_timeout                    | 0       | user
 transaction_timeout                 | 0       | user
 wal_receiver_timeout                | 60000   | sighup
 wal_sender_timeout                  | 60000   | user
(13 rows)
```

Thirteen settings match and only five of them are client defaults. The other eight are the cluster's own: an archive timeout, an authentication timeout, a checkpoint timeout, a deadlock detection interval, two replication timeouts and a socket option. A search by name is a bad way to find a group, which is the reason this module reads categories instead.

The first clock bounds one statement.

```console runnable
$ psql -c "set statement_timeout = '150ms'" -c "select count(*) from generate_series(1, 100000000)"
SET
ERROR:  canceling statement due to statement timeout
```

The message says canceling and that is accurate. The statement is cancelled, the transaction is left alive and in the aborted state, and the connection stays open. An application sees an ordinary error it can handle.

The second clock bounds how long a statement will wait for a lock rather than how long it may run. To see it, something else has to be holding the lock, so open a second session in the background and wait for it to take one.

```console runnable
$ psql -c "begin" -c "lock table rep.sales in access exclusive mode" -c "select pg_sleep(6)" > /dev/null 2>&1 < /dev/null &
```

```console runnable
$ until [ "$(psql -tAq -c "select count(*) from pg_locks where relation = 'rep.sales'::regclass and mode = 'AccessExclusiveLock'")" -gt 0 ]; do sleep 0.2; done; echo "another session holds the lock"
another session holds the lock
```

```console runnable
$ psql -c "set lock_timeout = '200ms'" -c "begin" -c "lock table rep.sales in access exclusive mode"
SET
BEGIN
ERROR:  canceling statement due to lock timeout
```

Same word, different cause, and the distinction matters when reading a log. A statement timeout means a statement took too long doing work. A lock timeout means a statement took too long doing nothing, because something else was in the way, and [[locking]] is where that something else gets identified.

```console runnable
$ until [ "$(psql -tAq -c "select count(*) from pg_locks where relation = 'rep.sales'::regclass and mode = 'AccessExclusiveLock'")" = "0" ]; do sleep 0.2; done; echo "the lock is gone"
the lock is gone
```

The third clock bounds a whole transaction, however many statements it contains, and it is new in version 17.

```console runnable
$ psql -c "set transaction_timeout = '200ms'" -c "begin" -c "select pg_sleep(1)" 2>&1 | head -3
SET
BEGIN
FATAL:  terminating connection due to transaction timeout
```

That is a different kind of ending. The other two cancelled a statement; this one says FATAL and the connection is gone, which is why the client prints its own complaint about a lost connection afterwards. The server's own account is in the log.

```console runnable
$ grep -o "FATAL:  terminating connection due to transaction timeout" pg.log | tail -1
FATAL:  terminating connection due to transaction timeout
```

The fourth clock bounds a connection that is doing nothing at all, and demonstrating it needs a real gap rather than several statements sent back to back, because statements sent together never leave the session idle.

```console runnable
$ (echo "set idle_session_timeout = '500ms'; select 1 as before;"; sleep 2; echo "select 2 as after;") | psql -w 2>&1 | head -7
SET
 before 
--------
      1
(1 row)

FATAL:  terminating connection due to idle-session timeout
```

```console runnable
$ grep -o "FATAL:  terminating connection due to idle-session timeout" pg.log | tail -1
FATAL:  terminating connection due to idle-session timeout
```

Those two are the pair to reach for against a connection pool that holds sessions open forever, and the related `idle_in_transaction_session_timeout` is the stricter one of the family, since a session idle inside a transaction is holding a snapshot and preventing vacuuming, which [[mvcc-and-vacuum]] explains the cost of.

## What a transaction starts as

Three settings decide what a transaction looks like before it has said anything about itself, and each has a read only twin that reports the current transaction rather than the default.

```console runnable
$ psql -c "select current_setting('default_transaction_isolation') as the_default, current_setting('transaction_isolation') as this_transaction"
  the_default   | this_transaction 
----------------+------------------
 read committed | read committed
(1 row)
```

Two names, two values, and on a fresh connection they agree, which is exactly why the pair is easy to confuse. Change the default and start a transaction that overrides it and they come apart.

```console runnable
$ psql -c "set default_transaction_isolation = 'repeatable read'" -c "begin isolation level serializable" -c "select current_setting('default_transaction_isolation') as the_default, current_setting('transaction_isolation') as this_transaction"
SET
BEGIN
   the_default   | this_transaction 
-----------------+------------------
 repeatable read | serializable
(1 row)
```

The left column is the default a transaction will start with and the right column is what this transaction actually is. The distinction is the one to carry into [[isolation-levels]], because a cluster whose default is raised to repeatable read is a cluster where code that never mentions isolation is running at an isolation level its author did not choose.

```console runnable
$ psql -c "select name, setting from pg_settings where name like 'default_transaction%' order by name"
              name              |    setting     
--------------------------------+----------------
 default_transaction_deferrable | off
 default_transaction_isolation  | read committed
 default_transaction_read_only  | off
(3 rows)
```

The third of those three is the one with teeth.

```console runnable
$ psql -c "set default_transaction_read_only = on" -c "insert into rep.sales values (1)"
SET
ERROR:  cannot execute INSERT in a read-only transaction
```

A read only transaction is not a permission check and it is not read only in the sense a role is. It is a property of the transaction, it refuses writes to ordinary tables, and it is the right default for a reporting role because it turns a mistaken write into an error rather than into a row.

## What the server checks and what it tells you

A handful of statement behaviour settings change what the server does before running a statement rather than while running it. The first decides how hard a `CREATE FUNCTION` looks at the body.

```console runnable
$ psql -c "create or replace function f1() returns int language plpgsql as 'begin return notacolumn; end'"
CREATE FUNCTION
```

That succeeded, and it is worth being clear about why, because the function references a name that does not exist. A plpgsql body is checked for syntax when it is created and not for names, since a name may refer to something created later, so the error from that function arrives the first time it is called. Break the syntax instead.

```console runnable
$ psql -c "create or replace function f2() returns int language plpgsql as 'begin retrn 1; end'"
ERROR:  syntax error at or near "retrn"
LINE 1: ...ction f2() returns int language plpgsql as 'begin retrn 1; e...
                                                             ^
```

```console runnable
$ psql -c "set check_function_bodies = off" -c "create or replace function f2() returns int language plpgsql as 'begin retrn 1; end'"
SET
CREATE FUNCTION
```

With the checking off the same broken function is accepted without a word. The setting exists because a restore loads objects in an order that cannot always satisfy every body, so `pg_dump` writes it into the dump, and that is the only place it belongs. Setting it off interactively means the next typo becomes a runtime error in whatever ran first.

Three settings decide where a new object goes and how it is stored.

```console runnable
$ psql -c "select current_setting('default_table_access_method') as am, current_setting('default_toast_compression') as toast, current_setting('default_tablespace') as tablespace, current_setting('temp_tablespaces') as temp"
  am  | toast | tablespace | temp 
------+-------+------------+------
 heap | pglz  |            | 
(1 row)
```

The access method is the table structure itself, and heap is the only one a stock server has. Both tablespace settings are empty, which means the database default, and [[databases-and-tablespaces]] covers what a non empty value does. The compression setting is the interesting one, because it applies to a value only when the value is too big for the page and gets moved out of line.

```console runnable
$ psql -q -c "create table wide1 as select g i, repeat('x', 4000) s from generate_series(1, 20) g" && echo "twenty wide rows"
twenty wide rows
```

```console runnable
$ psql -c "select pg_column_compression(s) as method, count(*) from wide1 group by 1"
 method | count 
--------+-------
 pglz   |    20
(1 row)
```

```console runnable
$ psql -q -c "set default_toast_compression = 'lz4'" -c "create table wide2 as select g i, repeat('x', 4000) s from generate_series(1, 20) g" && echo "twenty more"
twenty more
```

```console runnable
$ psql -c "select pg_column_compression(s) as method, count(*) from wide2 group by 1"
 method | count 
--------+-------
 lz4    |    20
(1 row)
```

Same statement, same data, a different algorithm on disk, decided by a session setting at the moment the row was written. Nothing rewrites existing rows, so a table loaded before and after a change holds both, and the function that reports it is the only way to find out which.

Then the setting that decides how much the server says.

```console runnable
$ psql -c "create table if not exists wide1 (i int)"
NOTICE:  relation "wide1" already exists, skipping
CREATE TABLE
```

```console runnable
$ psql -c "set client_min_messages = 'warning'" -c "create table if not exists wide1 (i int)"
SET
CREATE TABLE
```

The notice is gone and the statement did exactly the same thing. That is a client side filter on messages the server has already decided to produce, which is a different thing from `log_min_messages` in the lesson on the server: one chooses what the connection is told, the other chooses what the log is told, and a message can go to one and not the other.

Two settings restrict what a session may reach at all.

```console runnable
$ psql -c "select current_setting('row_security') as rls, current_setting('restrict_nonsystem_relation_kind') as restrict, current_setting('createrole_self_grant') as self_grant, current_setting('gin_fuzzy_search_limit') as gin"
 rls | restrict | self_grant | gin 
-----+----------+------------+-----
 on  |          |            | 0
(1 row)
```

Both are empty by default, and the second one is newer than most books.

```console runnable
$ psql -q -c "create view sales_v as select n from rep.sales" && echo "a view on the table"
a view on the table
```

```console runnable
$ psql -c "set restrict_nonsystem_relation_kind = 'view'" -c "select n from sales_v"
SET
ERROR:  access to non-system view "sales_v" is restricted
```

A view that works for everybody else is refused for this session only. The setting takes a list of relation kinds and exists for logical replication and for upgrade tooling, where a process is expected to touch tables and nothing else, and reading it as a security feature is a mistake, since a session that can set it can unset it. Row level security is the one in that pair that is a real check, and it belongs to [[roles-and-security]], while the view mechanics belong to [[views]].

## How a value is read and printed

Twelve settings change how text becomes a value and how a value becomes text. None of them changes a single byte of what is stored.

```console runnable
$ psql -c "select name, setting from pg_settings where category = 'Client Connection Defaults / Locale and Formatting' order by name"
            name            |      setting       
----------------------------+--------------------
 DateStyle                  | ISO, MDY
 IntervalStyle              | postgres
 TimeZone                   | Etc/UTC
 client_encoding            | UTF8
 default_text_search_config | pg_catalog.english
 extra_float_digits         | 1
 icu_validation_level       | warning
 lc_messages                | C
 lc_monetary                | C
 lc_numeric                 | C
 lc_time                    | C
 timezone_abbreviations     | Default
(12 rows)
```

The first of them is the one that costs people data. It is two fields in one value: an output format and the order of the parts of an ambiguous date.

```console runnable
$ psql -c "set DateStyle = 'ISO, MDY'" -c "select '3/4/2026'::date as read_as"
SET
  read_as   
------------
 2026-03-04
(1 row)
```

```console runnable
$ psql -c "set DateStyle = 'ISO, DMY'" -c "select '3/4/2026'::date as read_as"
SET
  read_as   
------------
 2026-04-03
(1 row)
```

The same eight characters, the same column type, two different dates. Neither is wrong and nothing warned. That is the argument for writing dates as four digit year first in anything that is ever parsed by a server whose setting you did not choose, and it is the reason a loading job should set this explicitly rather than inherit it.

The output half of the same setting is independent of the input half.

```console runnable
$ psql -c "set DateStyle = 'German, DMY'" -c "select '3/4/2026'::date as printed"
SET
  printed   
------------
 03.04.2026
(1 row)
```

Four styles for an interval, which is the type with the most disagreement about how it should look.

```console runnable
$ psql -c "select interval '1 year 2 months 3 days 4:05:06' as postgres"
           postgres            
-------------------------------
 1 year 2 mons 3 days 04:05:06
(1 row)
```

```console runnable
$ psql -c "set IntervalStyle = 'postgres_verbose'" -c "select interval '1 year 2 months 3 days 4:05:06' as verbose"
SET
                   verbose                    
----------------------------------------------
 @ 1 year 2 mons 3 days 4 hours 5 mins 6 secs
(1 row)
```

```console runnable
$ psql -c "set IntervalStyle = 'sql_standard'" -c "select interval '1 year 2 months 3 days 4:05:06' as sql_standard"
SET
   sql_standard   
------------------
 +1-2 +3 +4:05:06
(1 row)
```

```console runnable
$ psql -c "set IntervalStyle = 'iso_8601'" -c "select interval '1 year 2 months 3 days 4:05:06' as iso_8601"
SET
    iso_8601    
----------------
 P1Y2M3DT4H5M6S
(1 row)
```

The fourth is the one to use when the value leaves the database for something that is not a database, since it is the only one of the four defined by a standard outside this server.

Time zones are a display setting too, which surprises people, because the value stored for a `timestamptz` is a point in time and holds no zone at all.

```console runnable
$ psql -c "set TimeZone = 'Etc/UTC'" -c "select '2026-07-01 12:00:00+00'::timestamptz as t, current_setting('TimeZone') as zone"
SET
           t            |  zone   
------------------------+---------
 2026-07-01 12:00:00+00 | Etc/UTC
(1 row)
```

```console runnable
$ psql -c "set TimeZone = 'Asia/Tokyo'" -c "select '2026-07-01 12:00:00+00'::timestamptz as t, current_setting('TimeZone') as zone"
SET
           t            |    zone    
------------------------+------------
 2026-07-01 21:00:00+09 | Asia/Tokyo
(1 row)
```

Same instant, two renderings. The zone was never in the column. It is in the connection, which means two sessions reading one row disagree about what time it says and both are right, and the storage side of that is in [[localization]].

Then the setting that decides how much of a float is printed.

```console runnable
$ psql -c "select 1.0::float8/3 as third, current_setting('extra_float_digits') as digits"
       third        | digits 
--------------------+--------
 0.3333333333333333 | 1
(1 row)
```

```console runnable
$ psql -c "set extra_float_digits = 0" -c "select 1.0::float8/3 as third"
SET
       third       
-------------------
 0.333333333333333
(1 row)
```

```console runnable
$ psql -c "set extra_float_digits = -3" -c "select 1.0::float8/3 as third"
SET
     third      
----------------
 0.333333333333
(1 row)
```

The default of one is the value that prints the shortest text that reads back as the same float, which is what you want almost always. Lowering it loses digits in the output while the stored value is untouched, and the reason it exists at all is that the old default was zero and a text dump taken with it was not exactly reloadable.

Binary is the same question in a different alphabet.

```console runnable
$ psql -c "select 'hi there'::bytea as hex" -c "set bytea_output = 'escape'" -c "select 'hi there'::bytea as escape"
        hex         
--------------------
 \x6869207468657265
(1 row)

SET
  escape  
----------
 hi there
(1 row)
```

The hex form is what every modern client expects and the escape form is the old one, which prints printable bytes as themselves. A client that reads the escape form while the server sends hex gets a string beginning with a backslash and an x and concludes the data is corrupt.

The four locale settings are the ones that behave differently from everything else in this group, because their values are not names the server knows. They are names the C library has to know.

```console runnable
$ locale -a
C
C.utf8
POSIX
```

```console runnable
$ psql -c "set lc_time = 'de_DE.utf8'"
ERROR:  invalid value for parameter "lc_time": "de_DE.utf8"
```

Three locales on this machine, and a name that is not one of them is refused with the same error a nonsense name gets. That is the honest shape of these four settings: they are the only client defaults whose valid values depend on what is installed on the host rather than on the server version, so a value that works on your machine and fails on the server is not a server problem.

The last of the twelve decides what alphabet the connection speaks.

```console runnable
$ psql -c "select convert_to('cafe' || chr(233), 'UTF8') as as_utf8, convert_to('cafe' || chr(233), 'LATIN1') as as_latin1"
    as_utf8     |  as_latin1   
----------------+--------------
 \x63616665c3a9 | \x63616665e9
(1 row)
```

```console runnable
$ psql -c "set client_encoding = 'LATIN1'" -c "select chr(26085)"
SET
ERROR:  character with byte sequence 0xe6 0x97 0xa5 in encoding "UTF8" has no equivalent in encoding "LATIN1"
```

The first command shows the same four letters and one accented character as two different byte strings, which is all an encoding is. The second shows what happens when the character cannot be expressed in what the client asked for: a clean error that names the byte sequence and both encodings, rather than a silently mangled row. The server will convert between encodings it has a conversion for, and it has a lot of them.

```console runnable
$ psql -tAq -c "select count(*) as conversions from pg_conversion"
128
```

## Libraries loaded into a connection

Four settings load compiled code, and the differences between three of them are a precedence question of their own.

```console runnable
$ psql -c "select name, setting, context from pg_settings where category like '%Preloading' order by name"
           name            | setting |  context   
---------------------------+---------+------------
 jit_provider              | llvmjit | postmaster
 local_preload_libraries   |         | user
 session_preload_libraries |         | superuser
 shared_preload_libraries  |         | postmaster
(4 rows)
```

The postmaster one loads a library into the server before any connection exists, and anything that needs shared memory has to be there. The superuser one loads a library into each new backend, which is the rung being demonstrated here, and it can be set per database or per role like any other client default.

```console runnable
$ psql -c "alter database postgres set session_preload_libraries = 'auto_explain'"
ALTER DATABASE
```

```console runnable
$ psql -c "show auto_explain.log_min_duration"
 auto_explain.log_min_duration 
-------------------------------
 -1
(1 row)
```

Setting the parameter did nothing to the current session. The next connection to that database started with the library loaded, which is why a parameter that did not exist a moment ago now answers, and the source column reports the rung the way every other client default does.

```console runnable
$ psql -c "select setting, source from pg_settings where name = 'session_preload_libraries'"
   setting    |  source  
--------------+----------
 auto_explain | database
(1 row)
```

```console runnable
$ psql -q -c "alter database postgres reset session_preload_libraries" && echo "no longer preloaded"
no longer preloaded
```

```console runnable
$ psql -c "show auto_explain.log_min_duration"
ERROR:  unrecognized configuration parameter "auto_explain.log_min_duration"
```

The library is gone and its parameters went with it, which is the clue to recognise in the error. A complaint about an unrecognised parameter with a prefix in it is almost never a typo. It is a library that is not loaded in that session, and [[the-supplied-modules]] is where this particular one earns its keep.

The remaining one of the four, `local_preload_libraries`, is the only one an ordinary role may set, and it is restricted to libraries installed in a directory meant for exactly that purpose, so an unprivileged user cannot load arbitrary code into their own backend. [[extensions]] covers what is in the directory.

## The same job in MySQL

MySQL has the same idea and a different shape. Almost every variable has both a global value and a session value, the session value is copied from the global one when the connection opens, and from then on the two are independent. That is two rungs where Postgres has six.

The variable that does the most work has no Postgres equivalent at all. It is a single string holding a list of flags that change how strictly the server behaves.

```console runnable
$ mysql -NB -e "select @@session.sql_mode" | tr ',' '\n'
ONLY_FULL_GROUP_BY
STRICT_TRANS_TABLES
NO_ZERO_IN_DATE
NO_ZERO_DATE
ERROR_FOR_DIVISION_BY_ZERO
NO_ENGINE_SUBSTITUTION
```

Six flags, and the second is the one that decides what a bad value does.

```console runnable
$ mysql learner -e "insert into sm values ('abcdef')"
ERROR 1406 (22001) at line 1: Data too long for column 'x' at row 1
```

```console runnable
$ mysql learner -e "set session sql_mode = ''; insert into sm values ('abcdef'); show warnings"
Level	Code	Message
Warning	1265	Data truncated for column 'x' at row 1
```

```console runnable
$ mysql learner -e "select x, length(x) from sm"
x	length(x)
abc	3
```

That is the whole argument for the flag in three commands. With it on, data that does not fit is an error and nothing is written. With it off, the same statement succeeds, a warning is produced that a program has to ask for, and the column now holds three characters where six were sent. The flag has been on by default since version 5.7 and the reason to know it is still there is that an application carrying an old connection setup can turn it off for itself.

Which brings up the rung question.

```console runnable
$ mysql -e "select @@global.sql_mode = @@session.sql_mode as same_as_global"
same_as_global
1
```

```console runnable
$ mysql -e "set session sql_mode = 'ANSI_QUOTES'; select @@session.sql_mode as mine, @@global.sql_mode = 'ANSI_QUOTES' as global_changed"
mine	global_changed
ANSI_QUOTES	0
```

```console runnable
$ mysql -NB -e "select @@session.sql_mode as next_connection"
ONLY_FULL_GROUP_BY,STRICT_TRANS_TABLES,NO_ZERO_IN_DATE,NO_ZERO_DATE,ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION
```

The session changed, the global did not, and the next connection is back to the global value. That is the same lesson as the Postgres session rung, with the important difference that there is no narrower rung to reset to and no wider rung between the session and the server, so the three middle rungs of the Postgres ladder simply do not exist here.

Time zones work the same way and are set as an offset or a name.

```console runnable
$ mysql -e "select @@global.time_zone as global, @@session.time_zone as session, timestampdiff(hour, utc_timestamp(), now()) as hours_from_utc"
global	session	hours_from_utc
SYSTEM	SYSTEM	0
```

```console runnable
$ mysql -e "set session time_zone = '+09:00'; select @@session.time_zone as session, timestampdiff(hour, utc_timestamp(), now()) as hours_from_utc"
session	hours_from_utc
+09:00	9
```

The system value means take the host's zone, and the offset form is what to use when the time zone tables have not been loaded, which on a fresh server they have not.

Character sets are where MySQL has more settings than Postgres rather than fewer, and reading them on this server shows why they cause trouble.

```console runnable
$ mysql -e "show variables where variable_name in ('character_set_client','character_set_connection','character_set_results','character_set_database','collation_connection','collation_database')"
Variable_name	Value
character_set_client	latin1
character_set_connection	latin1
character_set_database	utf8mb4
character_set_results	latin1
collation_connection	latin1_swedish_ci
collation_database	utf8mb4_0900_ai_ci
```

Three of those describe the connection and two describe the database, and they do not agree. The database is a four byte Unicode encoding and the connection is Latin 1, because the connection values come from what the client asked for in the handshake rather than from the server. A client that never says otherwise gets whatever it was compiled to prefer. One statement sets all three.

```console runnable
$ mysql -e "set names utf8mb4; show variables where variable_name in ('character_set_client','character_set_connection','character_set_results','collation_connection')"
Variable_name	Value
character_set_client	utf8mb4
character_set_connection	utf8mb4
character_set_results	utf8mb4
collation_connection	utf8mb4_0900_ai_ci
```

That statement is the fix for most of the mojibake anybody will ever see in MySQL, and the fact that it is needed at all is the difference from Postgres, where the client encoding is one setting with one name.

The clocks are a shorter list and the units are not what a Postgres reader expects.

```console runnable
$ mysql -e "show variables where variable_name in ('max_execution_time','lock_wait_timeout','innodb_lock_wait_timeout','wait_timeout','interactive_timeout')"
Variable_name	Value
innodb_lock_wait_timeout	50
interactive_timeout	28800
lock_wait_timeout	31536000
max_execution_time	0
wait_timeout	28800
```

The statement clock is in milliseconds and applies only to read only statements, which is a real limitation and not a detail. Zero means no limit.

```console runnable
$ mysql learner -e "set session max_execution_time = 50; select count(*) from big a join big b on a.i = b.i + 1"
ERROR 3024 (HY000) at line 1: Query execution was interrupted, maximum statement execution time exceeded
```

```console runnable
$ mysql learner -e "select count(*) from big a join big b on a.i = b.i + 1"
count(*)
199999
```

The same query with no clock finishes and returns its count, so the clock did its job and nothing else changed.

The lock clock is separate, as in Postgres, and there are two of them because MySQL has two kinds of lock. The large one is for metadata locks and the small one is for row locks, so the row one is the one that matters day to day.

```console runnable
$ mysql learner -e "begin; select s from rl where i = 1 for update; select sleep(6)" > /dev/null 2>&1 < /dev/null &
```

```console runnable
$ until [ "$(mysql -NB -e "select count(*) from information_schema.innodb_trx" 2>/dev/null)" -ge 1 ]; do sleep 0.2; done; echo "another connection holds the row"
another connection holds the row
```

```console runnable
$ mysql learner -e "set session innodb_lock_wait_timeout = 1; select s from rl where i = 1 for update"
ERROR 1205 (HY000) at line 1: Lock wait timeout exceeded; try restarting transaction
```

A row lock wait that gives up after one second, with a message that tells the application to retry, which is the MySQL convention: the failed statement is rolled back and the transaction is left alive.

Three more variables describe what a transaction starts as.

```console runnable
$ mysql -e "select @@session.transaction_isolation as iso, @@session.autocommit as autocommit, @@session.transaction_read_only as read_only"
iso	autocommit	read_only
REPEATABLE-READ	1	0
```

```console runnable
$ mysql learner -e "set session transaction_read_only = ON; insert into sm values ('ab')"
ERROR 1792 (25006) at line 1: Cannot execute statement in a READ ONLY transaction.
```

Repeatable read rather than read committed is the default, which is the single biggest behavioural difference between the two servers for application code, and the read only variable refuses writes exactly as the Postgres one does.

Finally, the rung that does not exist.

```console runnable
$ mysql -e "show variables like 'init_connect'"
Variable_name	Value
init_connect	
```

```console runnable
$ mysql -NB -e "select count(*) as persisted from performance_schema.persisted_variables"
0
```

There is no per role and no per database default. The nearest thing is `init_connect`, a string of SQL the server runs for every connecting user who does not hold the privilege to skip it, which is a blunt instrument because it is one string for the whole server and a syntax error in it locks out every ordinary account. Persisted variables are the other half of the answer and there are none here, because persisting is a way of writing a global value down, not of narrowing it.

## And in SQLite

There is no server, so there is no global rung and nothing to inherit from. Every setting belongs to the connection that set it, and the connection is a function call inside a process. That makes SQLite the clearest demonstration in the module of what a per connection setting actually is.

```console runnable
$ sqlite3 s.db "pragma foreign_keys; pragma recursive_triggers; pragma defer_foreign_keys; pragma legacy_alter_table; pragma busy_timeout; pragma trusted_schema;"
0
0
0
0
0
0
```

Six pragmas, six zeroes, and the first of them is the one that catches everybody.

```console runnable
$ sqlite3 s.db "create table p (id integer primary key); create table c (id integer primary key, pid integer references p(id)); insert into c values (1, 99); select count(*) as inserted from c;"
1
```

A row pointing at a parent that does not exist was accepted, by a database with a foreign key declared in its schema, with no error. Foreign keys are off by default and the declaration is parsed and remembered and not enforced until a connection asks for it.

```console runnable
$ sqlite3 s.db "pragma foreign_keys = on; delete from c; insert into c values (1, 99);"
Error: stepping, FOREIGN KEY constraint failed (19)
```

```console runnable
$ sqlite3 s.db "pragma foreign_keys; select count(*) as rows_now from c;"
0
0
```

Same file, same schema, same statement, refused. And then the setting is back to zero in the next connection, which is the point: the enforcement of a constraint written into the file depends on a pragma set by whoever opened it. A program that sets it and a command line that does not will disagree about whether the data is valid, and the usual way this is discovered is a report that finds orphans in a database that has had a foreign key since the day it was made.

The wait is the next most useful one.

```console runnable
$ sqlite3 s.db "pragma busy_timeout = 3000; pragma busy_timeout;"
3000
3000
```

```console runnable
$ sqlite3 s.db "pragma busy_timeout;"
0
```

Three thousand milliseconds in the connection that asked, zero in the next. That setting is how long a connection will keep retrying when another connection holds the write lock, and the default of zero means fail immediately, which is the cause of most of the busy errors anybody meets. Note that the assignment prints the new value as well as the read, which is how pragmas report themselves.

What the defaults are is a property of the library rather than of anything you can change.

```console runnable
$ sqlite3 s.db "pragma compile_options;" | grep DEFAULT
DEFAULT_AUTOVACUUM
DEFAULT_CACHE_SIZE=-2000
DEFAULT_FILE_FORMAT=4
DEFAULT_JOURNAL_SIZE_LIMIT=-1
DEFAULT_MMAP_SIZE=0
DEFAULT_PAGE_SIZE=4096
DEFAULT_PCACHE_INITSZ=20
DEFAULT_RECURSIVE_TRIGGERS
DEFAULT_SECTOR_SIZE=4096
DEFAULT_SYNCHRONOUS=2
DEFAULT_WAL_AUTOCHECKPOINT=1000
DEFAULT_WAL_SYNCHRONOUS=2
DEFAULT_WORKER_THREADS=0
MAX_DEFAULT_PAGE_SIZE=32768
```

That list is the equivalent of the boot values from the first lesson of this module, except that changing one means compiling the library again. The cache size of minus two thousand is the value read earlier, the page size is what a new file gets, and the worker thread count of zero is why a sort in SQLite happens in the calling thread unless the connection says otherwise.

Finally, the one distinction this module keeps coming back to.

```console runnable
$ sqlite3 s.db "pragma journal_mode; pragma cache_size;"
delete
-2000
```

```console runnable
$ sqlite3 s.db "pragma journal_mode = wal; pragma cache_size = -8000;"
wal
```

```console runnable
$ sqlite3 s.db "pragma journal_mode; pragma cache_size;"
wal
-2000
```

Two pragmas set in one connection, and one of them survived into the next connection while the other did not. The journal mode is written into the file header, so it is a property of the database that every connection inherits and the nearest thing SQLite has to a configuration file. The cache size is a property of the connection and went away with it. Telling those two apart by reading the pragma names is impossible, which is why the manual is the only authority on which pragmas persist, and why the safest assumption is that a pragma does not.

## What to remember

A client default belongs to a connection, so two sessions on one server can disagree about dates, timeouts and schemas and both be correct.

There are six rungs and the narrowest wins, in the order file, database, role, role in database, client, session, and the `source` column names the one that won.

The role rung beats the database rung, which is the ordering people guess wrong.

`reset_val` is what a `RESET` returns to, which is the rung below the session rather than the file.

The three stored rungs live in `pg_db_role_setting` and nothing in `pg_settings` reveals that a row exists, so an unexplained value is found by reading that table.

The four clocks stop four different things, and only `transaction_timeout` and `idle_session_timeout` end the connection rather than cancelling a statement.

Thirteen settings have names ending in timeout and only five of them are client defaults, which is why reading by category beats searching by name.

`DateStyle` changes how a date literal is parsed as well as how it is printed, so the same eight characters can be two different days with no warning.

A `timestamptz` holds no zone, so `TimeZone` changes the rendering and never the stored value.

The four locale settings are the only client defaults whose valid values depend on what is installed on the host.

`session_preload_libraries` loads code into each new backend and can be set per database, which is why a parameter can exist for one connection and be unrecognised in another.

MySQL has two rungs, global and session, with no per database or per role default, and `sql_mode` is one string of flags with no Postgres equivalent.

A MySQL connection's character set comes from what the client asked for in the handshake, not from the server, and one `SET NAMES` fixes all three.

SQLite enforces a declared foreign key only when the connection asks, and `journal_mode` is in the file while almost every other pragma is not.

```quiz
id: cd-q1
question: A parameter is set in postgresql.conf, on the database with ALTER DATABASE, and on the role with ALTER ROLE. A new connection reads it. Which value does it get?
options:
  - text: The one set on the role, because the role rung is narrower than the database rung
    correct: true
  - text: The one set on the database, because a database is a wider scope and so takes priority
    why: Width is the opposite of priority here. The wider the scope, the earlier it is applied and the more easily it is overridden.
  - text: The one in the file, because a file is the authoritative configuration
    why: The file is the lowest of the six rungs. Every other rung beats it.
  - text: The server refuses the connection because the three values conflict
    why: Nothing is checked against anything. Each rung is applied in turn and the last one to speak wins.
explain: The order is file, database, role, role in database, client, session, and the source column reports which one the value came from.
```

```quiz
id: cd-q2
question: A session runs SET statement_timeout, then RESET statement_timeout. There is also a value set with ALTER ROLE for this role. What does the session end up with?
options:
  - text: The role's value, because a reset returns to whatever the connection started with
    correct: true
  - text: The value in the configuration file, because a reset undoes every override
    why: A reset undoes the session rung only. The rungs below it were applied before the session existed.
  - text: Zero, because resetting a timeout means removing it
    why: Reset means return to the starting value, which may well not be zero.
  - text: The value set with SET, because a reset only takes effect in a new transaction
    why: A reset takes effect immediately. The value after it is what the pg_settings column reset_val reported all along.
explain: The reset_val column is the honest answer to what a reset will do, and reading it is quicker than reasoning about which rungs are in play.
```

```quiz
id: cd-q3
question: A cluster has a statement_timeout nobody can account for. It is not in postgresql.conf and not in any included file. Where do you look?
options:
  - text: In pg_db_role_setting, which holds the database, role and role in database rungs
    correct: true
  - text: In pg_file_settings, which lists every value set anywhere
    why: That view reads the configuration files only. A stored rung is a catalogue row and never appears in it.
  - text: In pg_settings, which has a column naming the file and line the value came from
    why: Those columns are filled in for a file value. For a stored rung the source says database or user and the file columns are empty.
  - text: In the server log, which records every parameter applied at connection start
    why: Nothing is logged at connection start about parameters. The value is applied silently.
explain: That one table is the only place the three stored rungs exist, and a non null setconfig array is the only evidence that somebody set one.
```

```quiz
id: cd-q4
question: Which of the four clocks ends the connection rather than cancelling the statement?
options:
  - text: transaction_timeout, which terminates the session with a FATAL
    correct: true
  - text: statement_timeout, because a cancelled statement cannot leave the session usable
    why: It leaves the session perfectly usable. The transaction is aborted and the connection stays open.
  - text: lock_timeout, because the lock wait has already blocked other work
    why: It cancels the waiting statement and nothing else. The message says canceling, like the statement clock.
  - text: All four, because every timeout is a disconnection
    why: Two cancel and two disconnect. Telling them apart is the reason to learn the group.
explain: The transaction clock and the idle session clock both say FATAL and end the connection, which is why a client sees a lost connection rather than an error it can handle.
```

```quiz
id: cd-q5
question: The search path is the default and the connecting role is called reporter. There is no schema called reporter. What does the path resolve to?
options:
  - text: Just public, because the first entry resolves to nothing and is skipped
    correct: true
  - text: An error at connection time, because the path names a schema that does not exist
    why: A missing schema on the path is not an error. It is silently ignored, which is what makes the default usable for every role.
  - text: A schema called reporter is created automatically on first use
    why: Nothing is created. The entry simply has nothing to resolve to.
  - text: pg_catalog only, because a path with an invalid entry is discarded
    why: The rest of the path is unaffected, and pg_catalog is searched first in any case whether it is named or not.
explain: Reading current_schemas with false is the way to see what the server will actually search, which is not the same as what the setting says.
```

```quiz
id: cd-q6
question: A loading job inserts the text 3/4/2026 into a date column. What determines which day is stored?
options:
  - text: The DateStyle of the connection doing the insert, since its second field sets the field order
    correct: true
  - text: The locale of the database, which fixes the date order at creation time
    why: The database locale affects collation and formatting of names, not the field order of an ambiguous date literal.
  - text: The server always reads it as month first, since that is the SQL standard
    why: The standard says nothing about this literal. The server reads it in whatever order the setting gives.
  - text: The server refuses an ambiguous literal and demands an explicit format
    why: It is not ambiguous to the server. The setting has already decided, and no warning is produced.
explain: Two connections to one server can insert two different dates from the same eight characters, which is the argument for writing the year first in anything a machine will parse.
```

```quiz
id: cd-q7
question: Why does pg_dump write check_function_bodies off into the dump it produces?
options:
  - text: Because a restore cannot always create objects in an order that satisfies every function body
    correct: true
  - text: Because function bodies are already known to be valid, so rechecking them wastes time
    why: Speed is not the reason. Correctness of the restore is.
  - text: Because the setting is required to create a function in another database
    why: It is not required for anything. A function whose body is valid creates fine with the checking on.
  - text: Because plpgsql bodies are not checked at creation time anyway
    why: Syntax is checked at creation time, which is exactly what this setting switches off. Names are the part that is not checked.
explain: That is the whole legitimate use of the setting. Switching it off interactively just turns the next typo into an error discovered at call time.
```

```quiz
id: cd-q8
question: A MySQL application writes a name with an accented character and reads back something unreadable. The database and server are both utf8mb4. What is the likely cause?
options:
  - text: The connection character set, which the client chose in the handshake and nothing else overrides
    correct: true
  - text: The column's collation, which decides how bytes are stored
    why: A collation decides comparison and sorting. The bytes on the way in and out are the character set's business.
  - text: The server needs restarting for character_set_server to take effect
    why: The server value is already correct in this case. The three connection values are the ones that disagree with it.
  - text: MySQL cannot store characters outside Latin 1 in a varchar column
    why: A utf8mb4 column stores anything Unicode has. The problem is in the conversion on the wire.
explain: Reading the three connection character set variables is the first thing to do, and one SET NAMES statement sets all three at once.
```

```quiz
id: cd-q9
question: A SQLite database has a foreign key in its schema and a connection inserts a row pointing at a missing parent without error. Why?
options:
  - text: Foreign keys are off by default and are enforced only when the connection turns them on
    correct: true
  - text: The constraint was declared without an index, so it cannot be checked
    why: An index is needed for speed on the parent side, not for enforcement, and its absence is not what made this succeed.
  - text: SQLite checks foreign keys only at commit, and this was inside a transaction
    why: It checks immediately unless deferred is asked for, once enforcement is on at all.
  - text: The declaration is invalid and was ignored when the table was created
    why: It was parsed and stored correctly. The same statement is refused once the pragma is on.
explain: This is the difference between a constraint written in the file and a constraint enforced by whoever opened it, and it is why orphans turn up in databases that have had a foreign key since the day they were made.
```

```task
id: cd-rungs
title: "Six rungs, and reading which one won"
goal: |
  Build a cluster of your own on port 5466 with `statement_timeout` set to forty five seconds in the configuration file, then set the same parameter at three more rungs and write four files. Every file holds the setting and the source from `pg_settings`, separated by a vertical bar.

  1. `file.txt` -- one line, read before anything else has been set.
  2. `rungs.txt` -- two lines, the first after setting thirty seconds on the database, the second after also setting twenty seconds on the role.
  3. `client.txt` -- one line, from a connection that asks for ten seconds as part of connecting.
  4. `stored.txt` -- two lines, the number of rows in the catalogue table that holds the stored rungs, before and after resetting both of them.
folder: /home/learner/lab/cl-lab/rungs
setup: |
  mkdir -p /home/learner/lab/cl-lab/rungs
  rm -f /home/learner/lab/cl-lab/rungs/file.txt /home/learner/lab/cl-lab/rungs/rungs.txt /home/learner/lab/cl-lab/rungs/client.txt /home/learner/lab/cl-lab/rungs/stored.txt
hints:
  - 'The setting is reported in milliseconds whatever unit the statement used, so forty five seconds reads back as 45000.'
  - 'A value set with alter database or alter role applies to new connections, so read it with a fresh psql rather than in the same one.'
  - 'The client rung comes from a conninfo options value, and a value containing a space must be single quoted inside the connection string.'
  - 'The stored rungs are rows in pg_db_role_setting, and resetting a rung removes its row.'
checks:
  - name: the file rung
    run: cd /home/learner/lab/cl-lab/rungs && test -s file.txt && cat file.txt
    expect: |
      45000|configuration file
  - name: database then role
    run: cd /home/learner/lab/cl-lab/rungs && test -s rungs.txt && cat rungs.txt
    expect: |
      30000|database
      20000|user
  - name: what the connection asked for
    run: cd /home/learner/lab/cl-lab/rungs && test -s client.txt && cat client.txt
    expect: |
      10000|client
  - name: the rows behind the rungs
    run: cd /home/learner/lab/cl-lab/rungs && test -s stored.txt && cat stored.txt
    expect: |
      2
      0
timeout: 300
solution: |
  cd /home/learner/lab/cl-lab/rungs
  rm -f file.txt rungs.txt client.txt stored.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/cl-lab/rungs
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  echo "autovacuum = off" >> pg/postgresql.conf
  echo "statement_timeout = '45s'" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5466 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5466 PGDATABASE=postgres
  psql -tAq -c "select setting || '|' || source from pg_settings where name = 'statement_timeout'" > file.txt
  psql -q -c "alter database postgres set statement_timeout = '30s'" > /dev/null
  psql -tAq -c "select setting || '|' || source from pg_settings where name = 'statement_timeout'" > rungs.txt
  psql -q -c "alter role learner set statement_timeout = '20s'" > /dev/null
  psql -tAq -c "select setting || '|' || source from pg_settings where name = 'statement_timeout'" >> rungs.txt
  psql "options='-c statement_timeout=10s'" -tAq -c "select setting || '|' || source from pg_settings where name = 'statement_timeout'" > client.txt
  psql -tAq -c "select count(*) from pg_db_role_setting" > stored.txt
  psql -q -c "alter role learner reset statement_timeout" -c "alter database postgres reset statement_timeout" > /dev/null
  psql -tAq -c "select count(*) from pg_db_role_setting" >> stored.txt
  pg_ctl -D pg -m fast stop > /dev/null
```

```task
id: cd-clocks
title: "The clocks and what a transaction starts as"
goal: |
  Build a cluster of your own on port 5467 and write four files, each holding one line.

  1. `stmt.txt` -- the last line the client is given when a statement runs past a statement timeout of a hundred milliseconds.
  2. `txn.txt` -- the line the server log holds after a transaction runs past a transaction timeout of two hundred milliseconds.
  3. `iso.txt` -- the default isolation level and this transaction's own isolation level, separated by a vertical bar, read inside a transaction that was begun as read committed while the default was serializable.
  4. `ro.txt` -- the last line the client is given when a session whose default transaction is read only tries to insert a row.
folder: /home/learner/lab/cl-lab/clocks
setup: |
  mkdir -p /home/learner/lab/cl-lab/clocks
  rm -f /home/learner/lab/cl-lab/clocks/stmt.txt /home/learner/lab/cl-lab/clocks/txn.txt /home/learner/lab/cl-lab/clocks/iso.txt /home/learner/lab/cl-lab/clocks/ro.txt
hints:
  - 'A long running statement to be cancelled can be a count over a large generate_series.'
  - 'The transaction clock ends the connection, so the client prints its own complaint about a lost connection and the server account has to come from the log file.'
  - 'The two isolation values are current_setting of default_transaction_isolation and of transaction_isolation, and both have to be read inside the transaction.'
  - 'Redirect stderr into stdout and keep the last line to capture an error message.'
checks:
  - name: a statement that ran too long
    run: cd /home/learner/lab/cl-lab/clocks && test -s stmt.txt && cat stmt.txt
    expect: |
      ERROR:  canceling statement due to statement timeout
  - name: a transaction that ran too long
    run: cd /home/learner/lab/cl-lab/clocks && test -s txn.txt && cat txn.txt
    expect: |
      FATAL:  terminating connection due to transaction timeout
  - name: the default and this transaction
    run: cd /home/learner/lab/cl-lab/clocks && test -s iso.txt && cat iso.txt
    expect: |
      serializable|read committed
  - name: a write that was refused
    run: cd /home/learner/lab/cl-lab/clocks && test -s ro.txt && cat ro.txt
    expect: |
      ERROR:  cannot execute INSERT in a read-only transaction
timeout: 300
solution: |
  cd /home/learner/lab/cl-lab/clocks
  rm -f stmt.txt txn.txt iso.txt ro.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/cl-lab/clocks
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  echo "autovacuum = off" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5467 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5467 PGDATABASE=postgres
  psql -q -c "create table t (n int)" > /dev/null
  psql -c "set statement_timeout = '100ms'" -c "select count(*) from generate_series(1, 100000000)" 2>&1 | tail -1 > stmt.txt
  psql -c "set transaction_timeout = '200ms'" -c "begin" -c "select pg_sleep(1)" > /dev/null 2>&1
  grep -o "FATAL:  terminating connection due to transaction timeout" pg.log | tail -1 > txn.txt
  psql -tAq -c "set default_transaction_isolation = 'serializable'" -c "begin isolation level read committed" -c "select current_setting('default_transaction_isolation') || '|' || current_setting('transaction_isolation')" > iso.txt
  psql -c "set default_transaction_read_only = on" -c "insert into t values (1)" 2>&1 | tail -1 > ro.txt
  pg_ctl -D pg -m fast stop > /dev/null
```

```task
id: cd-printing
title: "Reading, printing, and three engines that disagree"
goal: |
  Build a cluster of your own on port 5468 and write four files.

  1. `dates.txt` -- two lines, the text 3/4/2026 cast to a date and printed in the ISO style, first with the month before the day and then with the day before the month.
  2. `interval.txt` -- one line, the interval of one year two months three days four hours five minutes and six seconds, printed in the style defined by a standard outside this server.
  3. `mysql.txt` -- two lines, the last line of the error MySQL gives when six characters are inserted into a three character column with the strict flag on, and then the length of the stored value after the same insert with an empty mode.
  4. `sqlite.txt` -- two lines, the foreign keys pragma and the journal mode pragma, both read from a new connection after an earlier connection turned the first on and set the second to write ahead logging.
folder: /home/learner/lab/cl-lab/printing
setup: |
  mkdir -p /home/learner/lab/cl-lab/printing
  rm -f /home/learner/lab/cl-lab/printing/dates.txt /home/learner/lab/cl-lab/printing/interval.txt /home/learner/lab/cl-lab/printing/mysql.txt /home/learner/lab/cl-lab/printing/sqlite.txt
hints:
  - 'DateStyle takes two fields, an output format and a field order, and both go in one value such as ISO, MDY.'
  - 'The interval style named after a standard is iso_8601.'
  - 'Use a MySQL table of your own with a varchar of three characters, and set the session mode to the empty string for the second insert.'
  - 'Two sqlite3 invocations are two connections, which is the whole point of the fourth file.'
checks:
  - name: one literal, two days
    run: cd /home/learner/lab/cl-lab/printing && test -s dates.txt && cat dates.txt
    expect: |
      2026-03-04
      2026-04-03
  - name: the style from outside
    run: cd /home/learner/lab/cl-lab/printing && test -s interval.txt && cat interval.txt
    expect: |
      P1Y2M3DT4H5M6S
  - name: refused, then truncated
    run: cd /home/learner/lab/cl-lab/printing && test -s mysql.txt && cat mysql.txt
    expect: |
      ERROR 1406 (22001) at line 1: Data too long for column 'x' at row 1
      3
  - name: one pragma kept, one lost
    run: cd /home/learner/lab/cl-lab/printing && test -s sqlite.txt && cat sqlite.txt
    expect: |
      0
      wal
timeout: 300
solution: |
  cd /home/learner/lab/cl-lab/printing
  rm -f dates.txt interval.txt mysql.txt sqlite.txt t.db
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/cl-lab/printing
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  echo "autovacuum = off" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5468 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5468 PGDATABASE=postgres
  psql -tAq -c "set DateStyle = 'ISO, MDY'" -c "select '3/4/2026'::date" > dates.txt
  psql -tAq -c "set DateStyle = 'ISO, DMY'" -c "select '3/4/2026'::date" >> dates.txt
  psql -tAq -c "set IntervalStyle = 'iso_8601'" -c "select interval '1 year 2 months 3 days 4:05:06'" > interval.txt
  mysql learner -e "drop table if exists cd_t; create table cd_t (x varchar(3))" > /dev/null 2>&1
  mysql learner -e "insert into cd_t values ('abcdef')" 2>&1 | tail -1 > mysql.txt
  mysql learner -e "set session sql_mode = ''; insert into cd_t values ('abcdef')" > /dev/null 2>&1
  mysql learner -NB -e "select length(x) from cd_t" >> mysql.txt
  sqlite3 t.db "create table p (id integer primary key); pragma foreign_keys = on; pragma journal_mode = wal;" > /dev/null
  sqlite3 t.db "pragma foreign_keys;" > sqlite.txt
  sqlite3 t.db "pragma journal_mode;" >> sqlite.txt
  mysql learner -e "drop table if exists cd_t" > /dev/null 2>&1
  pg_ctl -D pg -m fast stop > /dev/null
```
