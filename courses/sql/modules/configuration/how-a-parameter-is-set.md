---
id: how-a-parameter-is-set
title: "The five places a parameter is set"
summary: "The ladder a parameter's value climbs, from the compiled in default through the two files, the command line, the three places that live in a catalogue, the connection request and the session, and the one column that tells you which rung won."
minutes: 55
objectives:
  - "Read the source column of pg_settings and name the ten rungs of the ladder it reports."
  - "Set one parameter in all five places and predict which one a given connection sees."
  - "Read pg_db_role_setting, and clear a per database, per role or per role in database setting."
  - "Say which places a given parameter may be set in from its context, and grant somebody else the right to set it."
  - "Set a parameter for one statement, one transaction, one function or one session, and say what each one costs."
---

A setting has one value in a given session, and about ten places it could have come from. The last lesson of [[the-server]] put values in two files and read them back; this one is about the order, because the question that actually comes up is not how to write `work_mem = 7MB` somewhere but why the server is running with 14MB when the file plainly says 7.

The answer is always in one column. `pg_settings.source` names the rung of the ladder that supplied the value in force, and the rungs run from the compiled in default at the bottom to the statement you just typed at the top. Nothing about this is per parameter or hidden: the same ladder decides every one of the three hundred and ninety nine.

The work happens on a cluster of our own in `/home/learner/lab/pp`, on port 5440, because half of it writes files and the other half grants privileges. The packaged cluster is left alone.

## A cluster with nothing set

`initdb` writes a data directory, and the log goes to a file so the lesson can read it after a reload.

```console runnable
$ initdb -D pc -U learner --locale=C --encoding=UTF8 > initdb.log 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ pg_ctl -D pc -l pc.log -o "-p 5440 -k /home/learner/lab/pp" start | tail -1
server started
```

Three environment variables save repeating the socket directory, the port and the database on every command in the lesson. `psql` reads them the way every other client does.

```console runnable
$ export PGHOST=/home/learner/lab/pp PGPORT=5440 PGDATABASE=postgres
```

```console runnable
$ psql -tAq -c "select current_database(), current_user, current_setting('port')"
postgres|learner|5440
```

Now the ladder, on a cluster nobody has configured. Five rungs are in use and they add up to the whole list of parameters.

```console runnable
$ psql -tAq -c "select source, count(*) from pg_settings group by 1 order by 2 desc"
default|375
configuration file|14
override|7
command line|2
client|1
```

Three hundred and seventy five of them are the compiled in defaults, which is what `boot_val` holds. The seven marked `override` are the interesting ones: four are paths the postmaster worked out for itself rather than read from anywhere, and three are the per transaction settings that only ever have a value inside a transaction.

```console runnable
$ psql -tAq -c "select name, setting from pg_settings where source = 'override' order by 1"
config_file|/home/learner/lab/pp/pc/postgresql.conf
data_directory|/home/learner/lab/pp/pc
hba_file|/home/learner/lab/pp/pc/pg_hba.conf
ident_file|/home/learner/lab/pp/pc/pg_ident.conf
transaction_deferrable|off
transaction_isolation|read committed
transaction_read_only|off
```

The two from the command line are the two the start command passed, and the one from the client is the application name `psql` sent in its connection request. Both of those rungs are above the files, which is the point of the next few sections.

```console runnable
$ psql -tAq -c "select name, setting, source from pg_settings where source in ('command line', 'client') order by 1"
application_name|psql|client
port|5440|command line
unix_socket_directories|/home/learner/lab/pp|command line
```

That leaves fourteen from a configuration file, which are the fourteen lines `initdb` wrote into `postgresql.conf` when it made the cluster. Everything else in that file is a comment.

```console runnable
$ psql -tAq -c "select name, setting from pg_settings where source = 'configuration file' order by 1"
DateStyle|ISO, MDY
TimeZone|Etc/UTC
autovacuum_worker_slots|16
default_text_search_config|pg_catalog.english
dynamic_shared_memory_type|posix
lc_messages|C
lc_monetary|C
lc_numeric|C
lc_time|C
log_timezone|Etc/UTC
max_connections|100
max_wal_size|1024
min_wal_size|80
shared_buffers|16384
```

## The file, and the file the server writes

`work_mem` is not among the fourteen, so it is still at its default of 4MB. One line appended to the file and one reload change that, and the log says what changed.

```console runnable
$ grep -c "^work_mem" pc/postgresql.conf; echo "exit $?"
0
exit 1
```

```console runnable
$ echo "work_mem = 7MB" >> pc/postgresql.conf
```

```console runnable
$ N=$(wc -l < pc.log); psql -tAq -c "select pg_reload_conf()"; until [ "$(wc -l < pc.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) pc.log | sed -E 's/^[^]]+\] //'
t
LOG:  received SIGHUP, reloading configuration files
LOG:  parameter "work_mem" changed to "7MB"
```

The value is in kilobytes because `work_mem` is counted in kilobytes, which the `unit` column says; the `sourcefile` and `sourceline` columns say which line of which file won.

```console runnable
$ psql -tAq -c "select setting, unit, source, sourcefile, sourceline from pg_settings where name = 'work_mem'"
7168|kB|configuration file|/home/learner/lab/pp/pc/postgresql.conf|890
```

`alter system` writes the other file. It does not change the running value and it does not reload anything, which is the first thing to get straight: the statement edits a file and nothing else.

```console runnable
$ psql -tAq -c "alter system set work_mem = '9MB'"
```

```console runnable
$ cat pc/postgresql.auto.conf
# Do not edit this file manually!
# It will be overwritten by the ALTER SYSTEM command.
work_mem = '9MB'
```

```console runnable
$ psql -tAq -c "select setting, sourcefile, sourceline from pg_settings where name = 'work_mem'"
7168|/home/learner/lab/pp/pc/postgresql.conf|890
```

After the reload, the same parameter is at 9MB and the file it came from is `postgresql.auto.conf`. Both files have the source name `configuration file`, because as far as the ladder is concerned they are one rung; the server simply reads the automatic file last, so its line is the one that survives.

```console runnable
$ N=$(wc -l < pc.log); psql -tAq -c "select pg_reload_conf()"; until [ "$(wc -l < pc.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) pc.log | sed -E 's/^[^]]+\] //'
t
LOG:  received SIGHUP, reloading configuration files
LOG:  parameter "work_mem" changed to "9MB"
```

```console runnable
$ psql -tAq -c "select setting, sourcefile, sourceline from pg_settings where name = 'work_mem'"
9216|/home/learner/lab/pp/pc/postgresql.auto.conf|3
```

`pg_file_settings` is the view that shows the losing line as well as the winning one. Two rows, one per line in a file, and the `applied` column is the whole answer to why the edit did nothing.

```console runnable
$ psql -tAq -c "select sourcefile, sourceline, setting, applied from pg_file_settings where name = 'work_mem' order by sourcefile"
/home/learner/lab/pp/pc/postgresql.auto.conf|3|9MB|t
/home/learner/lab/pp/pc/postgresql.conf|890|7MB|f
```

## What alter system will not write

Three refusals, and each one is a different check. The first is a short list of parameters whose value the statement is not allowed to touch at all, because they decide where the server reads everything else from and a bad one would leave a cluster that cannot start.

```console runnable
$ psql -c "alter system set data_directory = '/elsewhere'"; echo "exit $?"
ERROR:  parameter "data_directory" cannot be changed
exit 1
```

The second is the value itself. `alter system` parses the value against the parameter's type and unit before writing anything, which is more than can be said for a hand edit of `postgresql.conf`.

```console runnable
$ psql -c "alter system set work_mem = 'banana'"
ERROR:  invalid value for parameter "work_mem": "banana"
```

The third is the name. An unknown parameter is an error here, where the same line typed into `postgresql.conf` would be a startup failure found much later.

```console runnable
$ psql -c "alter system set no_such_param = 1"
ERROR:  unrecognized configuration parameter "no_such_param"
```

## The switch that turns alter system off

Version 17 added a parameter whose only job is to take this place off the ladder. It is `sighup`, so it can be turned on and off on a running server, and it is on by default.

```console runnable
$ psql -tAq -c "select name, context, setting from pg_settings where name = 'allow_alter_system'"
allow_alter_system|sighup|on
```

Set it off in the file, reload, and the statement is refused for a reason that has nothing to do with privileges.

```console runnable
$ echo "allow_alter_system = off" >> pc/postgresql.conf
```

```console runnable
$ N=$(wc -l < pc.log); psql -tAq -c "select pg_reload_conf()"; until [ "$(wc -l < pc.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) pc.log | sed -E 's/^[^]]+\] //'
t
LOG:  received SIGHUP, reloading configuration files
LOG:  parameter "allow_alter_system" changed to "off"
```

```console runnable
$ psql -c "alter system set work_mem = '10MB'"
ERROR:  ALTER SYSTEM is not allowed in this environment
```

The point of it is a cluster whose configuration is owned by something outside the database, an operator or a configuration management tool, where a superuser quietly writing a line into `postgresql.auto.conf` is a change nobody can see in the tool that is supposed to own it. It is not a security feature, because a superuser can turn it back on; it is a fence against accidents.

```console runnable
$ sed -i '/^allow_alter_system = off$/d' pc/postgresql.conf
```

```console runnable
$ N=$(wc -l < pc.log); psql -tAq -c "select pg_reload_conf()"; until [ "$(wc -l < pc.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) pc.log | sed -E 's/^[^]]+\] //'
t
LOG:  received SIGHUP, reloading configuration files
LOG:  parameter "allow_alter_system" removed from configuration file, reset to default
```

## The command line, which the files cannot see

Everything after `-o` on the start command is passed to the server executable, and `-c name=value` there is a rung above both files. Restarting with one makes the point.

```console runnable
$ pg_ctl -D pc -m fast restart -l pc.log -o "-p 5440 -k /home/learner/lab/pp -c work_mem=8MB" | tail -1
server started
```

```console runnable
$ psql -tAq -c "select setting, source from pg_settings where name = 'work_mem'"
8192|command line
```

Neither file changed, and a reload would not help: the command line beats them both until the server is restarted without it.

```console runnable
$ grep -n "^work_mem" pc/postgresql.conf pc/postgresql.auto.conf
pc/postgresql.conf:890:work_mem = 7MB
pc/postgresql.auto.conf:3:work_mem = '9MB'
```

```console runnable
$ pg_ctl -D pc -m fast restart -l pc.log -o "-p 5440 -k /home/learner/lab/pp" | tail -1
server started
```

```console runnable
$ psql -tAq -c "select setting, source from pg_settings where name = 'work_mem'"
9216|configuration file
```

This is the rung that makes a container confusing, because the arguments after the image name land here and nothing in the data directory records them. It is also the rung the packaging uses, which is why `port` and `unix_socket_directories` showed up on it at the start of the lesson.

## The three places that live in a catalogue

Above the files and the command line are three places that are not files at all. They are rows in one catalogue, `pg_db_role_setting`, and the server reads them while a connection is being set up.

A database to set them on, and a role to set them for.

```console runnable
$ psql -tAq -c "create database shop"
```

```console runnable
$ psql -tAq -c "create role app login"
```

Four statements, one per place, and the fourth is the pair of the other two.

```console runnable
$ psql -tAq -c "alter role all set work_mem = '14MB'"
```

```console runnable
$ psql -tAq -c "alter database shop set work_mem = '11MB'"
```

```console runnable
$ psql -tAq -c "alter role app set work_mem = '12MB'"
```

```console runnable
$ psql -tAq -c "alter role app in database shop set work_mem = '13MB'"
```

The catalogue has one row per pair, with a zero standing for all databases or all roles, and an array of `name=value` strings as the value. Joining the two zeros away gives the four places in one reading.

```console runnable
$ psql -tAq -c "select coalesce(d.datname, 'all databases') as db, coalesce(r.rolname, 'all roles') as role, s.setconfig from pg_db_role_setting s left join pg_database d on d.oid = s.setdatabase left join pg_roles r on r.oid = s.setrole order by 1, 2"
all databases|all roles|{work_mem=14MB}
all databases|app|{work_mem=12MB}
shop|all roles|{work_mem=11MB}
shop|app|{work_mem=13MB}
```

Now four connections, one for each row. The source column names the rung, and the names are the ones to learn here, because `global`, `database`, `user` and `database user` appear nowhere else.

```console runnable
$ psql -tAq -d postgres -c "select current_database(), current_user, setting, source from pg_settings where name = 'work_mem'"
postgres|learner|14336|global
```

```console runnable
$ psql -tAq -d shop -c "select current_database(), current_user, setting, source from pg_settings where name = 'work_mem'"
shop|learner|11264|database
```

```console runnable
$ psql -tAq -U app -d postgres -c "select current_database(), current_user, setting, source from pg_settings where name = 'work_mem'"
postgres|app|12288|user
```

```console runnable
$ psql -tAq -U app -d shop -c "select current_database(), current_user, setting, source from pg_settings where name = 'work_mem'"
shop|app|13312|database user
```

The order is the order of the readings: a setting for all roles in all databases is the weakest of the four, a database beats it, a role beats a database, and a role in one database beats everything. Every one of them beats both files and the command line.

## They are read when the connection is made

The rows are not consulted again after that. A session that is already open keeps the value it was given, which is why a change here appears to do nothing until somebody reconnects. The session below makes the change itself and still does not see it.

```console runnable
$ psql -tAq -c "show work_mem" -c "alter database postgres set work_mem = '21MB'" -c "show work_mem"
14MB
14MB
```

The next connection gets the new value.

```console runnable
$ psql -tAq -c "show work_mem"
21MB
```

```console runnable
$ psql -tAq -c "alter database postgres reset work_mem"
```

## Taking them away again

`from current` is the spelling that copies the value in force into the catalogue, which saves reading it first and typing it twice.

```console runnable
$ psql -tAq -c "set work_mem = '23MB'" -c "alter role app set work_mem from current"
```

```console runnable
$ psql -tAq -c "select setconfig from pg_db_role_setting s join pg_roles r on r.oid = s.setrole where r.rolname = 'app' and s.setdatabase = 0"
{work_mem=23MB}
```

`reset all` clears the settings of one scope, and a scope is a pair. Clearing the role does not clear the role in a database, which is the mistake worth making once in a lab rather than later.

```console runnable
$ psql -tAq -c "alter role app reset all"
```

```console runnable
$ psql -tAq -c "alter database shop reset work_mem"
```

```console runnable
$ psql -tAq -c "select count(*) from pg_db_role_setting"
2
```

```console runnable
$ psql -tAq -c "select coalesce(d.datname, 'all databases') as db, coalesce(r.rolname, 'all roles') as role, s.setconfig from pg_db_role_setting s left join pg_database d on d.oid = s.setdatabase left join pg_roles r on r.oid = s.setrole order by 1, 2"
all databases|all roles|{work_mem=14MB}
shop|app|{work_mem=13MB}
```

The row that was left needs its own statement, naming both halves of the pair.

```console runnable
$ psql -tAq -c "alter role app in database shop reset all"
```

```console runnable
$ psql -tAq -c "select count(*) from pg_db_role_setting"
1
```

## A parameter of your own

A name with a dot in it is a custom parameter. The server will not validate it, will not have a default for it, and will store it anywhere a real parameter can be stored, which includes the catalogue we have just been reading.

```console runnable
$ psql -tAq -c "alter role app set my.tenant = 'acme'"
```

```console runnable
$ psql -tAq -U app -c "select current_setting('my.tenant')"
acme
```

```console runnable
$ psql -tAq -c "alter role app reset my.tenant"
```

That is the mechanism behind every row level security policy that filters by tenant: the application sets a custom parameter, the policy reads it with `current_setting`, and a per role default gives it a value for sessions that forget.

## The connection request

A client can ask for settings in the packet that opens the connection. `libpq` reads the `PGOPTIONS` environment variable for them, and the same string can be written into a connection string as the `options` keyword, which is how a driver with no environment to speak of does it. The source is `client`.

```console runnable
$ PGOPTIONS="-c work_mem=5MB" psql -tAq -c "select setting, source from pg_settings where name = 'work_mem'"
5120|client
```

```console runnable
$ psql -tAq "options='-c work_mem=5MB'" -c "select setting, source from pg_settings where name = 'work_mem'"
5120|client
```

A parameter that cannot be changed after the server started cannot be asked for here either, and the failure is a refused connection rather than a warning. The message is worth recognising, because an application that sets one of these in its connection string does not start at all.

```console runnable
$ PGOPTIONS="-c shared_buffers=200MB" psql -tAq -c "select 1"
psql: error: connection to server on socket "/home/learner/lab/pp/.s.PGSQL.5440" failed: FATAL:  parameter "shared_buffers" cannot be changed without restarting the server
```

This rung is the only way to set one small family of parameters at all. Their context is `backend`, which means they are read once while the connection is being set up and are not settable afterwards.

```console runnable
$ PGOPTIONS="-c post_auth_delay=0" psql -tAq -c "select setting, source from pg_settings where name = 'post_auth_delay'"
0|client
```

## The session, and what may be set in one

The context column decides which rungs are open to a given parameter. Five contexts matter here and each one has its own refusal.

```console runnable
$ psql -tAq -c "select name, context from pg_settings where name in ('shared_buffers', 'log_filename', 'log_connections', 'post_auth_delay', 'work_mem') order by 2"
post_auth_delay|backend
shared_buffers|postmaster
log_filename|sighup
log_connections|superuser-backend
work_mem|user
```

A `postmaster` parameter needs a restart, and says so.

```console runnable
$ psql -c "set shared_buffers = '200MB'"
ERROR:  parameter "shared_buffers" cannot be changed without restarting the server
```

A `sighup` parameter is the server's to change, not a session's.

```console runnable
$ psql -c "set log_filename = 'x.log'"
ERROR:  parameter "log_filename" cannot be changed now
```

A `backend` parameter was read while the connection was being made and the moment has passed.

```console runnable
$ psql -c "set post_auth_delay = 1"
ERROR:  parameter "post_auth_delay" cannot be set after connection start
```

A `user` parameter is the ordinary case, and `set` puts it on the top rung. The `reset_val` column is worth noticing: it holds the value the session would go back to, which is the value the rung below supplied.

```console runnable
$ psql -tAq -c "set work_mem = '6MB'" -c "select setting, source, reset_val from pg_settings where name = 'work_mem'"
6144|session|14336
```

```console runnable
$ psql -tAq -c "set work_mem = '6MB'" -c "reset work_mem" -c "show work_mem"
14MB
```

`set local` is the same thing for the length of a transaction. The value goes back at commit or rollback, which makes it the right spelling for a statement that needs more memory than the rest of the application.

```console runnable
$ psql -tAq -c "begin" -c "set local work_mem = '18MB'" -c "show work_mem" -c "commit" -c "show work_mem"
18MB
14MB
```

`set_config` is the function form, and its third argument is the `local` flag. Outside a transaction block, a single statement is its own transaction, so the setting lasts exactly as long as that statement.

```console runnable
$ psql -tAq -c "select set_config('work_mem', '24MB', true)" -c "show work_mem"
24MB
14MB
```

There is also an update you can write against `pg_settings`, which is a rule the system catalogue carries and is exactly equivalent to `set`. It exists so that a client with no way to send a `set` can still send one.

```console runnable
$ psql -tAq -c "update pg_settings set setting = '7MB' where name = 'work_mem'" -c "select setting, source from pg_settings where name = 'work_mem'"
7MB
7168|session
```

## A function that carries its own setting

A function can be declared with a `set` clause. The value is applied when the function is called and restored when it returns, including when it returns by raising an error, which is the part that makes it safe.

```console runnable
$ psql -tAq -c 'create function f() returns text language sql set work_mem = 17408 as $x$ select current_setting($p$work_mem$p$) $x$'
```

```console runnable
$ psql -tAq -c 'select f(), current_setting($p$work_mem$p$)'
17MB|14MB
```

Without the clause, a function that changes a setting changes it for the session that called it, and the caller has no way to know. This is a leak, and the fix is either the clause above or `set local`.

```console runnable
$ psql -tAq -c 'create function g() returns void language plpgsql as $x$ begin perform set_config($p$work_mem$p$, $p$25MB$p$, false); end $x$'
```

```console runnable
$ psql -tAq -c "select g()" -c "show work_mem"

25MB
```

## When the name is not a parameter

A custom parameter can be set in a session as well, and reading one that was never set is an error unless the second argument says otherwise.

```console runnable
$ psql -tAq -c "set my.flag = 'abc'" -c "select current_setting('my.flag')"
abc
```

```console runnable
$ psql -tAq -c "select coalesce(current_setting('no.such', true), '(not set)')"
(not set)
```

```console runnable
$ psql -c "select current_setting('no.such')"
ERROR:  unrecognized configuration parameter "no.such"
```

## Letting somebody else set one

The context column also says who may use the session rung. `log_min_duration_statement` is `superuser`, so an ordinary role cannot set it even for itself.

```console runnable
$ psql -tAq -U app -c "set log_min_duration_statement = 100"
ERROR:  permission denied to set parameter "log_min_duration_statement"
```

Since version 15 the right to set one named parameter can be granted, which beats the two bad alternatives of making the application a superuser or wrapping every statement in a security definer function.

```console runnable
$ psql -tAq -c "grant set on parameter log_min_duration_statement to app"
```

```console runnable
$ psql -tAq -U app -c "set log_min_duration_statement = 100" -c "select setting, source from pg_settings where name = 'log_min_duration_statement'"
100|session
```

That grant covers the session rung only. Writing to `postgresql.auto.conf` is a second, separate privilege.

```console runnable
$ psql -tAq -U app -c "alter system set log_min_duration_statement = 100"
ERROR:  permission denied to set parameter "log_min_duration_statement"
```

```console runnable
$ psql -tAq -c "grant alter system on parameter log_min_duration_statement to app"
```

```console runnable
$ psql -tAq -U app -c "alter system set log_min_duration_statement = 100"; echo "exit $?"
exit 0
```

```console runnable
$ cat pc/postgresql.auto.conf
# Do not edit this file manually!
# It will be overwritten by the ALTER SYSTEM command.
work_mem = '9MB'
log_min_duration_statement = '100'
```

The grants live in their own catalogue, which has a row only for parameters somebody has been granted something on. The letters are the two privileges, `s` for set and `A` for alter system.

```console runnable
$ psql -tAq -c "select parname, paracl from pg_parameter_acl"
log_min_duration_statement|{learner=sA/learner,app=sA/learner}
```

```console runnable
$ psql -tAq -c "revoke alter system on parameter log_min_duration_statement from app"
```

```console runnable
$ psql -tAq -c "select parname, paracl from pg_parameter_acl"
log_min_duration_statement|{learner=sA/learner,app=s/learner}
```

```console runnable
$ psql -tAq -c "alter system reset log_min_duration_statement"
```

## Reading the files with no server at all

The server executable will read the configuration files and print one value without starting anything, which is the only way to ask what the files say while the server is down. Note what it answers: the file value, because the three catalogue rungs are rows in a database that is not open.

```console runnable
$ pg_ctl -D pc -m fast stop | tail -1
server stopped
```

```console runnable
$ /usr/lib/postgresql/18/bin/postgres -C work_mem -D pc
9216
```

```console runnable
$ grep -n "^work_mem" pc/postgresql.conf pc/postgresql.auto.conf
pc/postgresql.conf:890:work_mem = 7MB
pc/postgresql.auto.conf:3:work_mem = '9MB'
```

```console runnable
$ pg_ctl -D pc -l pc.log -o "-p 5440 -k /home/learner/lab/pp" start | tail -1
server started
```

## The same job in MySQL

MySQL draws the line in the same place and spells every part of it differently. A variable has a global value and a session value, and they are separate things you can read in one statement.

```console runnable
$ mysql -NB -e "select @@global.sort_buffer_size, @@session.sort_buffer_size"
262144	262144
```

`set session` changes the session copy and leaves the global one alone.

```console runnable
$ mysql -NB -e "set session sort_buffer_size = 1048576; select @@global.sort_buffer_size, @@session.sort_buffer_size"
262144	1048576
```

The next connection takes its session value from the global one, so the change is gone.

```console runnable
$ mysql -NB -e "select @@session.sort_buffer_size"
262144
```

`set global` changes the global value and every session that starts afterwards, and does not touch the session that set it. That pair of readings is the whole difference between the two.

```console runnable
$ mysql -NB -e "set global sort_buffer_size = 524288; select @@global.sort_buffer_size, @@session.sort_buffer_size"
524288	262144
```

There is a view that answers the source question, and its answer is the closest thing MySQL has to the `source` column. `DYNAMIC` means somebody set it while the server was running, and the account and host that did it are recorded beside it.

```console runnable
$ mysql -NB -e "select variable_name, variable_source, set_user, set_host from performance_schema.variables_info where variable_name = 'sort_buffer_size'"
sort_buffer_size	DYNAMIC	learner	localhost
```

None of that survives a restart. The file that does is written by one word in the statement, and it does not exist until something writes it.

```console runnable
$ sudo ls -l /var/lib/mysql/mysqld-auto.cnf; echo "exit $?"
ls: cannot access '/var/lib/mysql/mysqld-auto.cnf': No such file or directory
exit 2
```

```console runnable
$ mysql -NB -e "set persist sort_buffer_size = 1048576; select @@global.sort_buffer_size"
1048576
```

The file is JSON rather than the key and value of a configuration file, and it records who set each variable and when.

```console runnable
$ sudo cat /var/lib/mysql/mysqld-auto.cnf | python3 -c 'import json, sys; print(json.dumps(json.load(sys.stdin), indent=1))' | sed -E 's/"Timestamp": [0-9]+/"Timestamp": N/'
{
 "Version": 2,
 "mysql_dynamic_variables": {
  "sort_buffer_size": {
   "Value": "1048576",
   "Metadata": {
    "Host": "localhost",
    "User": "learner",
    "Timestamp": N
   }
  }
 }
}
```

```console runnable
$ mysql -NB -e "select variable_name, variable_source, set_user from performance_schema.variables_info where variable_name = 'sort_buffer_size'"
sort_buffer_size	DYNAMIC	learner
```

`persist_only` writes the file without changing the running value, which is the spelling for a variable that cannot be changed on a running server, and for a change you want the next restart to pick up.

```console runnable
$ mysql -NB -e "set persist_only sort_buffer_size = 2097152; select @@global.sort_buffer_size"
1048576
```

```console runnable
$ sudo cat /var/lib/mysql/mysqld-auto.cnf | python3 -c 'import json, sys; print(json.dumps(json.load(sys.stdin), indent=1))' | sed -E 's/"Timestamp": [0-9]+/"Timestamp": N/'
{
 "Version": 2,
 "mysql_dynamic_variables": {
  "sort_buffer_size": {
   "Value": "2097152",
   "Metadata": {
    "Host": "localhost",
    "User": "learner",
    "Timestamp": N
   }
  }
 }
}
```

`reset persist` takes an entry out of the file, and with no name takes all of them.

```console runnable
$ mysql -NB -e "reset persist sort_buffer_size"
```

```console runnable
$ sudo cat /var/lib/mysql/mysqld-auto.cnf | python3 -c 'import json, sys; print(json.dumps(json.load(sys.stdin), indent=1))'
{
 "Version": 2
}
```

```console runnable
$ mysql -NB -e "set global sort_buffer_size = 262144; select @@global.sort_buffer_size"
262144
```

What MySQL does not have is the middle of the Postgres ladder. There is no per database value and no per role value; the grant system has nothing to say about variables except who may change the global ones. The nearest thing is one global variable holding a statement that every connecting client runs, which is a blunt instrument rather than a default.

```console runnable
$ mysql -NB -e "create user appuser@localhost"
```

```console runnable
$ mysql -NB -e "set global init_connect = 'set @@session.sort_buffer_size = 1048576'"
```

```console runnable
$ mysql -u appuser -NB -e "select current_user(), @@session.sort_buffer_size"
appuser@localhost	1048576
```

It is skipped for accounts that hold `CONNECTION_ADMIN` or `SUPER`, which is what keeps a broken value in it from locking everybody out.

```console runnable
$ mysql -NB -e "select current_user(), @@session.sort_buffer_size"
learner@localhost	262144
```

```console runnable
$ mysql -NB -e "set global init_connect = ''"
```

```console runnable
$ mysql -NB -e "drop user appuser@localhost"
```

## The same job in SQLite

There is no server, so there is no global value and nothing to reload. Every pragma is a property of one connection, except for a handful that are properties of the file.

```console runnable
$ sqlite3 d.db "create table t (x int)" "pragma page_size" "pragma cache_size" "pragma journal_mode" "pragma user_version"
4096
-2000
delete
0
```

The cache size is the ordinary case. It applies to the connection that set it and is gone with it.

```console runnable
$ sqlite3 d.db "pragma cache_size = -8000" "pragma cache_size"
-8000
```

```console runnable
$ sqlite3 d.db "pragma cache_size"
-2000
```

The page size is the awkward case. Setting it is accepted, records an intention, and changes nothing, because the only way to change the page size of a file is to rewrite the file.

```console runnable
$ sqlite3 d.db "pragma page_size = 8192" "pragma page_size"
4096
```

```console runnable
$ sqlite3 d.db "pragma page_size"
4096
```

A vacuum in the same connection is that rewrite, and the new page size is in the file afterwards for every connection that opens it.

```console runnable
$ sqlite3 d.db "pragma page_size = 8192" "vacuum" "pragma page_size"
8192
```

```console runnable
$ sqlite3 d.db "pragma page_size"
8192
```

Three pragmas are stored in the file header and are the closest thing SQLite has to `alter system`. The journal mode, which survives because it is two bytes of the header, and the two integers the format reserves for the application to use as it likes.

```console runnable
$ sqlite3 d.db "pragma journal_mode = wal" "pragma user_version = 7" "pragma application_id = 1234"
wal
```

```console runnable
$ sqlite3 d.db "pragma journal_mode" "pragma user_version" "pragma application_id"
wal
7
1234
```

Below all of that are the compile time defaults, which are the `boot_val` of this library and are readable from the library itself.

```console runnable
$ sqlite3 d.db "pragma compile_options" | grep DEFAULT | head -6
DEFAULT_AUTOVACUUM
DEFAULT_CACHE_SIZE=-2000
DEFAULT_FILE_FORMAT=4
DEFAULT_JOURNAL_SIZE_LIMIT=-1
DEFAULT_MMAP_SIZE=0
DEFAULT_PAGE_SIZE=4096
```

The shell prints the per connection flags that are not pragmas, which is a list worth seeing once.

```console runnable
$ sqlite3 d.db ".dbconfig" | head -6
          defensive on
            dqs_ddl on
            dqs_dml on
        enable_fkey off
        enable_qpsg off
     enable_trigger on
```

```console runnable
$ sqlite3 d.db "pragma journal_mode = delete"
delete
```

## What to remember

A value comes from one rung of a ladder, and `pg_settings.source` names the rung.

The ladder runs default, then the two configuration files, then the command line, then all roles in all databases, then a database, then a role, then a role in one database, then the connection request, then the session.

`postgresql.conf` and `postgresql.auto.conf` are one rung, not two; the automatic file is read last, so its line wins.

`alter system` writes a file and changes nothing until a reload, and it refuses an unknown name, a bad value and the handful of parameters that say where everything else is.

The three middle rungs are rows in `pg_db_role_setting`, read while a connection is being made and never again.

`reset all` clears one scope, and a role and that role in a database are two scopes.

The connection request is the only place a `backend` parameter can be set, and asking there for a `postmaster` parameter fails the connection rather than the statement.

`set local` and a function's `set` clause are the two ways to change a value for less than a whole session.

The right to set one named parameter can be granted, and the right to write it into the automatic file is a second grant.

In MySQL the rungs are the session value, the global value and the persisted file, with no per database or per role rung at all.

In SQLite a pragma belongs to a connection, except for the few that live in the file header and the page size, which needs the file rewritten.

```quiz
id: pp-q1
question: postgresql.conf sets work_mem to 7MB, postgresql.auto.conf sets it to 9MB, and a session reports 14MB with a source of global. Which statement produced the 14MB?
options:
  - text: alter role all set work_mem = '14MB', which writes a row with both of its catalogue columns zero and is read when a connection is made.
    correct: true
  - text: alter system set work_mem = '14MB', which would be in the automatic file.
    why: That file is the 9MB, and anything it holds reports a source of configuration file rather than global.
  - text: A line on the server command line, passed after -o at start.
    why: The command line reports a source of command line, and it is below all three catalogue rungs anyway.
  - text: set work_mem = '14MB' in that session.
    why: A set in the session reports a source of session. The source column names exactly one rung and it is never ambiguous.
explain: global is the source name for a setting made for all roles in all databases, which is the weakest of the three catalogue rungs and still beats both files
```

```quiz
id: pp-q2
question: alter system set work_mem = '9MB' has just returned without error. What has changed?
options:
  - text: One line in postgresql.auto.conf, and nothing else at all until something reloads or restarts the server.
    correct: true
  - text: The running value, for every session that connects afterwards.
    why: The statement writes a file. The server has not been told to read it, so no backend has seen the new line yet.
  - text: The running value, for every session including the ones already open.
    why: Nothing in Postgres changes a setting in a session that is already open except that session itself.
  - text: Nothing, because alter system only takes effect at the next restart.
    why: A reload is enough for any parameter whose context is sighup or below, which work_mem is. The restart is only needed for postmaster parameters.
explain: alter system is a file edit with a SQL spelling, and the reload is a separate step that people leave out
```

```quiz
id: pp-q3
question: A parameter has a context of backend. Which of these can set it?
options:
  - text: The connection request, through PGOPTIONS or the options keyword of a connection string, and the rungs below it.
    correct: true
  - text: set, in the session, as the first statement after connecting.
    why: Backend means the value is read while the connection is being set up. By the time a statement can be sent it is too late, and the error says so.
  - text: Nothing, because backend means the value is fixed at compile time.
    why: That is what a preset option is. A backend parameter is perfectly settable, just not after the connection exists.
  - text: alter role, but not alter database.
    why: Both of those work for a backend parameter, since both are read while the connection is being made. The one thing that does not work is a later set.
explain: a backend parameter is read once during connection setup, which makes the connection request the highest rung available to it
```

```quiz
id: pp-q4
question: A role has a setting from alter role app set, and another from alter role app in database shop set. What does alter role app reset all clear?
options:
  - text: Only the row for that role in all databases, leaving the row for that role in that one database untouched.
    correct: true
  - text: Both rows, because the role is named in both of them.
    why: A row is identified by the pair of database and role. Naming only the role names only the pair whose database half is zero.
  - text: Neither, because reset all needs a parameter name.
    why: reset all is the spelling that takes no name. It clears every parameter in the scope it names.
  - text: Both rows and the row for all roles in all databases.
    why: The row for all roles belongs to alter role all, which is a third scope again. Nothing clears a scope you did not name.
explain: pg_db_role_setting has one row per database and role pair, and a reset clears exactly the pair it names
```

```quiz
id: pp-q5
question: A plpgsql function calls set_config('work_mem', '25MB', false) and returns. What does the session that called it see?
options:
  - text: work_mem at 25MB for the rest of the session, because a false local flag means the change outlives the statement.
    correct: true
  - text: The value it had before, because a function's settings are restored when it returns.
    why: That happens only when the function is declared with a set clause for that parameter. Without one there is nothing to restore.
  - text: The value it had before, because set_config inside a function affects only the function.
    why: There is no function level scope for settings. A function runs in the calling session and shares its settings.
  - text: An error, because a function may not change a setting.
    why: A function may change any setting its caller may change. The volatility and security rules are about data and privileges, not settings.
explain: the third argument of set_config is the only thing that limits the change to a transaction, and a set clause on the function is the only thing that limits it to the call
```

```quiz
id: pp-q6
question: An application puts shared_buffers into the options of its connection string. What happens?
options:
  - text: Every connection attempt fails with a fatal error naming the parameter, so the application cannot connect at all.
    correct: true
  - text: The option is ignored and the connection succeeds with the server's value.
    why: Unknown or unsettable options in a connection request are fatal rather than ignored, which is the opposite of how a configuration file treats an unapplied line.
  - text: The connection succeeds and the session gets its own buffer pool.
    why: There is one buffer pool per cluster. Nothing about it is per session, which is exactly why the parameter is postmaster context.
  - text: The server restarts with the new value.
    why: Nothing a client sends can restart a server.
explain: a postmaster parameter in a connection request is refused during connection setup, so the symptom is an application that never connects
```

```quiz
id: pp-q7
question: A role needs to set log_min_duration_statement for its own sessions and nothing more. What is the smallest grant?
options:
  - text: grant set on parameter log_min_duration_statement to the role, which allows set and nothing else.
    correct: true
  - text: grant alter system on parameter log_min_duration_statement to the role.
    why: That is the other privilege on the same parameter and it allows writing the automatic file, which is cluster wide and persistent. It does not even imply the right to set.
  - text: Make the role a superuser, since the parameter has a context of superuser.
    why: The context says which privilege is needed by default, and the grant exists precisely so that the answer is no longer all or nothing.
  - text: grant pg_read_all_settings to the role.
    why: That role is about reading settings a non superuser cannot see. Reading and setting are different privileges.
explain: since version 15 the two rights on a parameter, set and alter system, are grantable one parameter at a time and are independent of each other
```

```quiz
id: pp-q8
question: In MySQL, set persist_only sort_buffer_size = 2097152 has just run. What is true?
options:
  - text: The value in mysqld-auto.cnf changed and the running global value did not.
    correct: true
  - text: Both the file and the running global value changed.
    why: That is plain set persist. The point of persist_only is to write the file without touching the running server.
  - text: The running value changed and the file did not.
    why: That is set global, which keeps nothing across a restart.
  - text: Nothing changed until the next restart reads the file, including the file itself.
    why: The file is written immediately. It is the running value that waits for the restart.
explain: MySQL splits the Postgres alter system into two statements, one that writes and applies and one that only writes
```

```quiz
id: pp-q9
question: A SQLite database has been opened and pragma page_size = 8192 has been run on the connection. What does the next connection see?
options:
  - text: The old page size, because the setting records an intention that only a vacuum in the same connection carries out.
    correct: true
  - text: 8192, because page_size is stored in the file header.
    why: It is stored in the header, but the header is only rewritten when the file is, and nothing has rewritten it yet.
  - text: The old page size, because page_size cannot be changed after the file is created.
    why: It can, with a vacuum. It cannot be changed on a database in write ahead log mode, which is a different restriction.
  - text: An error, because the pragma is read only.
    why: The pragma is settable and returns no error. Doing nothing visible is what makes it confusing.
explain: most pragmas belong to a connection, the handful in the file header belong to the file, and page_size belongs to the file but needs the file rewritten
```

```task
id: pp-ladder
title: "Four rungs that are rows"
goal: |
  Make a cluster of your own and climb the ladder on it. Write four files.

  1. `file.txt` -- one line with two fields, the base name of the file `work_mem` came from and its value, on a cluster where `postgresql.conf` sets it to seven megabytes and `alter system` has set it to nine.
  2. `four.txt` -- four lines, the `source` reported for `work_mem` by four connections, after a database `shop`, a role `app`, a setting for all roles, one for the database, one for the role and one for the role in that database all exist. The four connections are you to `postgres`, you to `shop`, `app` to `postgres` and `app` to `shop`, in that order.
  3. `keep.txt` -- one line with two fields, the number of rows left in `pg_db_role_setting` after `alter role app reset all`, and the `setconfig` of the one that still mentions `app`.
  4. `cmd.txt` -- one line with two fields, the `source` and the value you see in `postgres` after a restart that passes eight megabytes on the command line.
folder: /home/learner/lab/pp-lab/ladder
setup: |
  mkdir -p /home/learner/lab/pp-lab/ladder
  rm -f /home/learner/lab/pp-lab/ladder/file.txt /home/learner/lab/pp-lab/ladder/four.txt /home/learner/lab/pp-lab/ladder/keep.txt /home/learner/lab/pp-lab/ladder/cmd.txt
hints:
  - 'The base name is everything after the last slash of sourcefile, which regexp_replace will take off.'
  - 'Four connections means four psql commands, each with its own -U and -d, appending one line each.'
  - 'alter role app reset all names one scope, so the row for that role in one database is not in it.'
  - 'The command line is below all three catalogue rungs, so the value you see does not have to be the one you passed.'
checks:
  - name: the file that won
    run: cd /home/learner/lab/pp-lab/ladder && test -s file.txt && cat file.txt
    expect: |
      postgresql.auto.conf 9MB
  - name: four connections and four rungs
    run: cd /home/learner/lab/pp-lab/ladder && test -s four.txt && cat four.txt
    expect: |
      global
      database
      user
      database user
  - name: what reset all left behind
    run: cd /home/learner/lab/pp-lab/ladder && test -s keep.txt && cat keep.txt
    expect: |
      3 {work_mem=13MB}
  - name: the command line does not beat a role
    run: cd /home/learner/lab/pp-lab/ladder && test -s cmd.txt && cat cmd.txt
    expect: |
      global 14MB
timeout: 300
solution: |
  cd /home/learner/lab/pp-lab/ladder
  rm -f file.txt four.txt keep.txt cmd.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/pp-lab/ladder
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  echo "work_mem = 7MB" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5441 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5441 PGDATABASE=postgres
  psql -q -c "alter system set work_mem = '9MB'"
  N=$(wc -l < pg.log); psql -tAq -c "select pg_reload_conf()" > /dev/null; until [ "$(wc -l < pg.log)" -gt "$N" ]; do sleep 0.1; done
  psql -tAq -c "select regexp_replace(sourcefile, '^.*/', '') || ' ' || current_setting('work_mem') from pg_settings where name = 'work_mem'" > file.txt
  psql -q -c "create database shop"
  psql -q -c "create role app login"
  psql -q -c "alter role all set work_mem = '14MB'"
  psql -q -c "alter database shop set work_mem = '11MB'"
  psql -q -c "alter role app set work_mem = '12MB'"
  psql -q -c "alter role app in database shop set work_mem = '13MB'"
  psql -tAq -d postgres -c "select source from pg_settings where name = 'work_mem'" > four.txt
  psql -tAq -d shop -c "select source from pg_settings where name = 'work_mem'" >> four.txt
  psql -tAq -U app -d postgres -c "select source from pg_settings where name = 'work_mem'" >> four.txt
  psql -tAq -U app -d shop -c "select source from pg_settings where name = 'work_mem'" >> four.txt
  psql -q -c "alter role app reset all"
  psql -tAq -c "select (select count(*) from pg_db_role_setting) || ' ' || (select s.setconfig::text from pg_db_role_setting s join pg_roles r on r.oid = s.setrole where r.rolname = 'app')" > keep.txt
  pg_ctl -D pg -l pg.log -o "-p 5441 -k $T -c work_mem=8MB" -m fast restart > /dev/null
  psql -tAq -c "select source || ' ' || current_setting('work_mem') from pg_settings where name = 'work_mem'" > cmd.txt
  pg_ctl -D pg -m fast stop > /dev/null
```

```task
id: pp-session
title: "For a statement, a transaction, a call and a session"
goal: |
  On a cluster of your own whose `postgresql.conf` sets `work_mem` to seven megabytes, change it four ways and record what each one costs. Write four files.

  1. `ses.txt` -- one line with three fields separated by vertical bars, the setting, the source and the `reset_val` after `set work_mem = '6MB'` in that session.
  2. `tx.txt` -- two lines, what `show work_mem` reports inside a transaction that ran `set local work_mem = '18MB'`, and what it reports after the commit.
  3. `fn.txt` -- one line with two fields separated by a vertical bar, what a function declared with a set clause of seventeen megabytes reports from inside itself, and what the session reports in the same statement.
  4. `cli.txt` -- one line with two fields separated by a vertical bar, the setting and the source when five megabytes is asked for in the connection request.
folder: /home/learner/lab/pp-lab/session
setup: |
  mkdir -p /home/learner/lab/pp-lab/session
  rm -f /home/learner/lab/pp-lab/session/ses.txt /home/learner/lab/pp-lab/session/tx.txt /home/learner/lab/pp-lab/session/fn.txt /home/learner/lab/pp-lab/session/cli.txt
hints:
  - 'Several -c flags in one psql are one session, which is what makes a transaction and a reset visible in one command.'
  - 'reset_val is a column of pg_settings and holds the value a reset would go back to.'
  - 'A set clause on a function takes the value as a bare number in the parameter unit, and work_mem is counted in kilobytes.'
  - 'PGOPTIONS in front of the command is the environment spelling of the connection request.'
checks:
  - name: a set in the session
    run: cd /home/learner/lab/pp-lab/session && test -s ses.txt && cat ses.txt
    expect: |
      6144|session|7168
  - name: a set for one transaction
    run: cd /home/learner/lab/pp-lab/session && test -s tx.txt && cat tx.txt
    expect: |
      18MB
      7MB
  - name: a set that belongs to a function
    run: cd /home/learner/lab/pp-lab/session && test -s fn.txt && cat fn.txt
    expect: |
      17MB|7MB
  - name: a set asked for at connection time
    run: cd /home/learner/lab/pp-lab/session && test -s cli.txt && cat cli.txt
    expect: |
      5120|client
timeout: 300
solution: |
  cd /home/learner/lab/pp-lab/session
  rm -f ses.txt tx.txt fn.txt cli.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/pp-lab/session
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  echo "work_mem = 7MB" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5442 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5442 PGDATABASE=postgres
  psql -tAq -c "set work_mem = '6MB'" -c "select setting || '|' || source || '|' || reset_val from pg_settings where name = 'work_mem'" > ses.txt
  psql -tAq -c "begin" -c "set local work_mem = '18MB'" -c "show work_mem" -c "commit" -c "show work_mem" > tx.txt
  psql -q -c 'create function f() returns text language sql set work_mem = 17408 as $x$ select current_setting($p$work_mem$p$) $x$'
  psql -tAq -c 'select f() || $s$|$s$ || current_setting($p$work_mem$p$)' > fn.txt
  PGOPTIONS="-c work_mem=5MB" psql -tAq -c "select setting || '|' || source from pg_settings where name = 'work_mem'" > cli.txt
  pg_ctl -D pg -m fast stop > /dev/null
```

```task
id: pp-grant
title: "Who may set it"
goal: |
  On a cluster of your own, find out what a role without privileges may change and hand it one parameter. Write four files.

  1. `den.txt` -- the first line of what the server says when a plain login role runs `set log_min_duration_statement = 100`.
  2. `ok.txt` -- one line with two fields separated by a vertical bar, the setting and the source when the same role runs the same statement after being granted the right to set that one parameter.
  3. `acl.txt` -- one line with two fields, the parameter name from `pg_parameter_acl` and the word `true` if the role appears in its access list with the set privilege.
  4. `ctx.txt` -- three lines, the first line of the error from `set shared_buffers = '200MB'`, from `set log_filename = 'x.log'` and from `set post_auth_delay = 1`, in that order.
folder: /home/learner/lab/pp-lab/grant
setup: |
  mkdir -p /home/learner/lab/pp-lab/grant
  rm -f /home/learner/lab/pp-lab/grant/den.txt /home/learner/lab/pp-lab/grant/ok.txt /home/learner/lab/pp-lab/grant/acl.txt /home/learner/lab/pp-lab/grant/ctx.txt
hints:
  - 'An error from psql goes to standard error, so the redirection has to bring it back before the pipe.'
  - 'The grant statement names one parameter and one role and is spelled grant set on parameter.'
  - 'pg_parameter_acl has one row per parameter somebody has been granted something on, and the access list is an array that casts to text.'
  - 'The three refusals are three different contexts, and each message says something different about why.'
checks:
  - name: refused without a grant
    run: cd /home/learner/lab/pp-lab/grant && test -s den.txt && cat den.txt
    expect: |
      ERROR:  permission denied to set parameter "log_min_duration_statement"
  - name: allowed with one
    run: cd /home/learner/lab/pp-lab/grant && test -s ok.txt && cat ok.txt
    expect: |
      100|session
  - name: the grant is in the catalogue
    run: cd /home/learner/lab/pp-lab/grant && test -s acl.txt && cat acl.txt
    expect: |
      log_min_duration_statement true
  - name: three contexts and three refusals
    run: cd /home/learner/lab/pp-lab/grant && test -s ctx.txt && cat ctx.txt
    expect: |
      ERROR:  parameter "shared_buffers" cannot be changed without restarting the server
      ERROR:  parameter "log_filename" cannot be changed now
      ERROR:  parameter "post_auth_delay" cannot be set after connection start
timeout: 300
solution: |
  cd /home/learner/lab/pp-lab/grant
  rm -f den.txt ok.txt acl.txt ctx.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/pp-lab/grant
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  pg_ctl -D pg -l pg.log -o "-p 5443 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5443 PGDATABASE=postgres
  psql -q -c "create role app login"
  psql -q -U app -c "set log_min_duration_statement = 100" 2>&1 | head -1 > den.txt
  psql -q -c "grant set on parameter log_min_duration_statement to app"
  psql -tAq -U app -c "set log_min_duration_statement = 100" -c "select setting || '|' || source from pg_settings where name = 'log_min_duration_statement'" > ok.txt
  psql -tAq -c "select parname || ' ' || (paracl::text like '%app=s%')::text from pg_parameter_acl" > acl.txt
  psql -q -c "set shared_buffers = '200MB'" 2>&1 | head -1 > ctx.txt
  psql -q -c "set log_filename = 'x.log'" 2>&1 | head -1 >> ctx.txt
  psql -q -c "set post_auth_delay = 1" 2>&1 | head -1 >> ctx.txt
  pg_ctl -D pg -m fast stop > /dev/null
```
