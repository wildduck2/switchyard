---
id: reading-the-current-value
title: "Reading the current value"
summary: "Six ways to ask what a parameter is set to, the columns of pg_settings that say where the value came from, the view that reads the files rather than the server, and the blind spot each one has."
minutes: 50
objectives:
  - "Read one parameter with SHOW, current_setting, pg_settings, pg_file_settings, postgres -C and the psql command, and say why the answers differ."
  - "Read the source, sourcefile and sourceline columns, and name the rungs that leave both file columns empty."
  - "Use pg_file_settings to find the line that lost, the line that is wrong and the line that is waiting for a restart."
  - "Read a parameter with no server running, and list what the file readers cannot see."
  - "Read a value and its origin in MySQL and SQLite, and say what each of those lacks."
---

The last lesson put one parameter on ten different rungs and read the winner out of one column. This lesson is the other half: the readers themselves. There are six of them in Postgres, they disagree with each other on purpose, and every one of them has something it will not tell you.

The disagreements are the useful part. A value that `SHOW` reports as `12MB` is `12288` in `pg_settings`, and the same parameter can be `4MB` to the server and `11MB` in the file at the same moment, with no error anywhere. Knowing which reader answers which question is the difference between a five second diagnosis and an afternoon.

The work happens on a cluster of our own in `/home/learner/lab/cv`, on port 5441, because most of the lesson edits configuration files and reloads them. The packaged cluster from [[the-server]] is touched once, read only.

## One parameter, five answers

`initdb` writes a data directory, and the log goes to a file so a reload can be read back afterwards.

```console runnable
$ initdb -D pc -U learner --locale=C --encoding=UTF8 > initdb.log 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ pg_ctl -D pc -l pc.log -o "-p 5441 -k /home/learner/lab/cv" start | tail -1
server started
```

Three environment variables save repeating the socket directory, the port and the database.

```console runnable
$ export PGHOST=/home/learner/lab/cv PGPORT=5441 PGDATABASE=postgres
```

Now the same question, five times. First the statement everybody knows.

```console runnable
$ psql -c "show work_mem"
 work_mem 
----------
 4MB
(1 row)
```

`SHOW` returns one row of one column, as a string, in the prettiest form the server can manage. It is a statement rather than a function, so it cannot appear in a larger query, and it takes a bare name rather than a quoted one.

```console runnable
$ psql -tAq -c "select current_setting('work_mem')"
4MB
```

`current_setting` is the function with the same answer. The string is identical, and because it is a function it can go in a `where` clause, a `coalesce` or a view. Everything in this lesson that reads a value in an expression uses it.

```console runnable
$ psql -c "select setting, unit from pg_settings where name = 'work_mem'"
 setting | unit 
---------+------
 4096    | kB
(1 row)
```

`pg_settings` gives a different number. `setting` is not the pretty string; it is an integer in units of the `unit` column, so this row says four thousand and ninety six kilobytes. Any script comparing values has to read both columns or it will compare `4096` against `4MB` and conclude they differ.

```console runnable
$ postgres -C work_mem -D pc
4096
```

`postgres -C` is the server executable answering a question and exiting. It did not connect to anything. It read the configuration files in that data directory and printed the value in the same raw form `pg_settings` uses. It is the only reader here that works with the server shut down, and the only one that cannot see anything a client did.

```console runnable
$ psql -tAq -c "select count(*) from pg_file_settings where name = 'work_mem'"
0
```

And `pg_file_settings` has no row at all for `work_mem`, because that view lists lines in files, and no file mentions it yet. An empty result from this view means the parameter is not written down, not that it has no value.

Five readers, four different answers, one parameter. Nothing is wrong.

## The row behind the value

`SHOW` is one column of a seventeen column row. The whole row is worth reading once.

```console runnable
$ psql -x -c "select * from pg_settings where name = 'work_mem'"
-[ RECORD 1 ]---+----------------------------------------------------------------------------------------------------------------------
name            | work_mem
setting         | 4096
unit            | kB
category        | Resource Usage / Memory
short_desc      | Sets the maximum memory to be used for query workspaces.
extra_desc      | This much memory can be used by each internal sort operation and hash table before switching to temporary disk files.
context         | user
vartype         | integer
source          | default
min_val         | 64
max_val         | 2147483647
enumvals        | 
boot_val        | 4096
reset_val       | 4096
sourcefile      | 
sourceline      | 
pending_restart | f
```

Nine of those columns describe the parameter and never change: `category` is the heading it appears under in the sample configuration file, `short_desc` and `extra_desc` are the sentences `SHOW ALL` prints, `vartype` is one of `bool`, `string`, `integer`, `real` and `enum`, `min_val` and `max_val` bound the numeric ones, `enumvals` lists the choices for an enum, and `unit` is the multiplier discussed above.

Four of them are about this value right now: `setting` is what the session is using, `boot_val` is the compiled in default, `reset_val` is what a `RESET` would go back to, and `source` is the rung that supplied it.

Three of them point at where the value was written: `sourcefile`, `sourceline` and `pending_restart`. Those are the diagnosis columns and the rest of the lesson is mostly about them.

And one of them, `context`, is the answer to whether a change needs a restart.

The view is a thin wrapper over a function, which matters only because the function is what an extension or a monitoring query calls directly.

```console runnable
$ psql -tAq -c "select pg_get_viewdef('pg_settings'::regclass, true)" | tail -2
    pending_restart
   FROM pg_show_all_settings() a(name, setting, unit, category, short_desc, extra_desc, context, vartype, source, min_val, max_val, enumvals, boot_val, reset_val, sourcefile, sourceline, pending_restart);
```

```console runnable
$ psql -tAq -c "select count(*) from pg_settings"
399
```

Three hundred and ninety nine rows, which is every parameter this build knows. `SHOW ALL` is the same list with three of the columns.

```console runnable
$ psql -c "show all" | head -6
                    name                     |                 setting                 |                                                                description                                                                
---------------------------------------------+-----------------------------------------+-------------------------------------------------------------------------------------------------------------------------------------------
 allow_alter_system                          | on                                      | Allows running the ALTER SYSTEM command.
 allow_in_place_tablespaces                  | off                                     | Allows tablespaces directly inside pg_tblspc, for testing.
 allow_system_table_mods                     | off                                     | Allows modifications of the structure of system tables.
 application_name                            | psql                                    | Sets the application name to be reported in statistics and logs.
```

`SHOW ALL` is readable and nearly useless for diagnosis: no source, no file, no context, no default. It is the right thing to paste into a question and the wrong thing to answer one with.

## The unit is a separate column

The `unit` column is the most common way to misread this view.

```console runnable
$ psql -c "select name, setting, unit, current_setting(name) from pg_settings where name in ('shared_buffers', 'work_mem', 'checkpoint_timeout', 'max_connections') order by 1"
        name        | setting | unit | current_setting 
--------------------+---------+------+-----------------
 checkpoint_timeout | 300     | s    | 5min
 max_connections    | 100     |      | 100
 shared_buffers     | 16384   | 8kB  | 128MB
 work_mem           | 4096    | kB   | 4MB
(4 rows)
```

Four parameters, four different shapes. `checkpoint_timeout` counts seconds, so three hundred is five minutes. `max_connections` has no unit at all, so one hundred is one hundred. `work_mem` counts kilobytes. And `shared_buffers` counts blocks of eight kilobytes, because that is the unit the server allocates it in, so sixteen thousand three hundred and eighty four blocks is a hundred and twenty eight megabytes.

```console runnable
$ psql -tAq -c "select setting, unit, pg_size_pretty(setting::bigint * 8192) from pg_settings where name = 'shared_buffers'"
16384|8kB|128 MB
```

That multiplication is the one every monitoring dashboard gets wrong once. The safe habit is to read `current_setting(name)` when a human will see the number and `setting` with `unit` when arithmetic will.

## Three values in every row

`boot_val`, `reset_val` and `setting` are three different questions.

```console runnable
$ psql -tAq -c "select boot_val, reset_val, setting, source from pg_settings where name = 'work_mem'"
4096|4096|4096|default
```

On a cluster with nothing set they are the same, which is why the distinction is easy to miss.

```console runnable
$ psql -tAq -c "set work_mem = '17MB'" -c "select boot_val, reset_val, setting, source from pg_settings where name = 'work_mem'"
4096|4096|17408|session
```

A session level `SET` moves `setting` and leaves the other two alone. `reset_val` is what `RESET work_mem` would restore, and on this cluster that is still the compiled in default. Watch `reset_val` move later in the lesson when a per database value appears underneath the session.

## A file, and the line in it

Append one line to `postgresql.conf` and read the parameter before doing anything else.

```console runnable
$ echo "work_mem = 11MB" >> pc/postgresql.conf
```

```console runnable
$ psql -tAq -c "select setting, source, sourcefile, sourceline from pg_settings where name = 'work_mem'"
4096|default||
```

The server is still using the default. Nothing has told it to look. This is the state that produces most of the questions about configuration: the file plainly says one thing and the server plainly says another, and both are telling the truth about different moments.

```console runnable
$ psql -tAq -c "select sourceline, setting, applied, error from pg_file_settings where name = 'work_mem'"
890|11MB|t|
```

`pg_file_settings` already knows. The view does not report a cached copy of the files; it opens and parses them when the query runs. So this row is the file as it is on disk now, line eight hundred and ninety, and `applied` is true because that line is the winner among the lines in the files, not because the server has acted on it.

That is the single most useful thing about this view and the single easiest thing to misread. `applied` answers which line wins, not whether the running server agrees.

```console runnable
$ N=$(wc -l < pc.log); psql -tAq -c "select pg_reload_conf()" > /dev/null; until [ "$(wc -l < pc.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) pc.log | sed -E 's/^[^]]+\] //'
LOG:  received SIGHUP, reloading configuration files
LOG:  parameter "work_mem" changed to "11MB"
```

The reload says what changed, by name and by value, which is the other half of the diagnosis.

```console runnable
$ psql -tAq -c "select setting, source, sourcefile, sourceline from pg_settings where name = 'work_mem'"
11264|configuration file|/home/learner/lab/cv/pc/postgresql.conf|890
```

Now `source` is `configuration file` and the two file columns are filled in. A value that came from a file always names the file and the line, and that is how a parameter set in an include file three directories away is tracked down in one query.

```console runnable
$ psql -tAq -c "select boot_val, reset_val, setting from pg_settings where name = 'work_mem'"
4096|11264|11264
```

`reset_val` moved with it. A `RESET` in a session goes back to the file value, not to the compiled in default, because resetting means dropping the session rung and taking whatever is underneath.

## The automatic file

`ALTER SYSTEM` writes a second file, and the second file is read last.

```console runnable
$ psql -tAq -c "alter system set work_mem = '19MB'"
```

```console runnable
$ N=$(wc -l < pc.log); psql -tAq -c "select pg_reload_conf()" > /dev/null; until [ "$(wc -l < pc.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) pc.log | sed -E 's/^[^]]+\] //'
LOG:  received SIGHUP, reloading configuration files
LOG:  parameter "work_mem" changed to "19MB"
```

```console runnable
$ psql -tAq -c "select setting, source, sourcefile, sourceline from pg_settings where name = 'work_mem'"
19456|configuration file|/home/learner/lab/cv/pc/postgresql.auto.conf|3
```

Same `source`, different file. Both files are the rung called `configuration file`, and `postgresql.auto.conf` is simply the last one read, so its line wins. A query that groups by `source` will put these two together, which is correct and sometimes surprising.

```console runnable
$ psql -c "select sourcefile, sourceline, setting, applied from pg_file_settings where name = 'work_mem' order by seqno"
                  sourcefile                  | sourceline | setting | applied 
----------------------------------------------+------------+---------+---------
 /home/learner/lab/cv/pc/postgresql.conf      |        890 | 11MB    | f
 /home/learner/lab/cv/pc/postgresql.auto.conf |          3 | 19MB    | t
(2 rows)
```

Ordering by `seqno` puts the lines in the order the server read them, and the last applicable one carries `applied`. Line eight hundred and ninety is still there, still parsed, still valid, and losing. There is no warning for this anywhere; the `applied` column is the whole signal.

## The rungs with no file

Three rungs live in a catalogue rather than a file, and for those the file columns are empty.

```console runnable
$ psql -tAq -c "alter database postgres set work_mem = '13MB'"
```

```console runnable
$ psql -tAq -c "select setting, source, sourcefile, sourceline, reset_val from pg_settings where name = 'work_mem'"
13312|database|||13312
```

`source` is `database`, and `sourcefile` and `sourceline` are both null. The view knows the value arrived from the per database and per role catalogue and will not say which row of it. That is a real blind spot: given this output alone there is no way to tell whether the thirteen megabytes came from a setting on this database, on this role, or on the pair. One query answers it.

```console runnable
$ psql -c "select (select datname from pg_database where oid = setdatabase) as db, setrole, setconfig::text from pg_db_role_setting"
    db    | setrole |    setconfig    
----------+---------+-----------------
 postgres |       0 | {work_mem=13MB}
(1 row)
```

A zero in `setrole` means all roles, and a zero in `setdatabase` means all databases, as the last lesson covered. This is the only place those rows are visible, and no amount of reading `pg_settings` will substitute for it.

```console runnable
$ psql -tAq -c "set work_mem = '14MB'" -c "select setting, source, sourcefile is null as nofile, reset_val from pg_settings where name = 'work_mem'"
14336|session|t|13312
```

A session `SET` on top of it reports `session`, no file, and a `reset_val` of the database value underneath. The three columns together are the whole picture: what is in force, what is under it, and whether a file is involved at all.

```console runnable
$ psql -tAq -c "alter database postgres reset work_mem"
```

## What the files say and what the server is doing

Two lines for the same parameter in the same file, with the automatic file still overriding both.

```console runnable
$ echo "work_mem = 12MB" >> pc/postgresql.conf
```

```console runnable
$ psql -c "select sourcefile, sourceline, setting, applied from pg_file_settings where name = 'work_mem' order by seqno"
                  sourcefile                  | sourceline | setting | applied 
----------------------------------------------+------------+---------+---------
 /home/learner/lab/cv/pc/postgresql.conf      |        890 | 11MB    | f
 /home/learner/lab/cv/pc/postgresql.conf      |        891 | 12MB    | f
 /home/learner/lab/cv/pc/postgresql.auto.conf |          3 | 19MB    | t
(3 rows)
```

Three rows, one winner, and the two losers are losing for different reasons: line eight hundred and ninety loses to a later line in the same file, and line eight hundred and ninety one loses to a later file.

```console runnable
$ N=$(wc -l < pc.log); psql -tAq -c "select pg_reload_conf()" > /dev/null; until [ "$(wc -l < pc.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) pc.log | sed -E 's/^[^]]+\] //'
LOG:  received SIGHUP, reloading configuration files
```

The reload printed nothing about `work_mem`, because the value in force did not change. The automatic file still wins.

```console runnable
$ psql -tAq -c "select setting, sourcefile, sourceline from pg_settings where name = 'work_mem'"
19456|/home/learner/lab/cv/pc/postgresql.auto.conf|3
```

```console runnable
$ psql -tAq -c "alter system reset work_mem"
```

```console runnable
$ N=$(wc -l < pc.log); psql -tAq -c "select pg_reload_conf()" > /dev/null; until [ "$(wc -l < pc.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) pc.log | sed -E 's/^[^]]+\] //'
LOG:  received SIGHUP, reloading configuration files
LOG:  parameter "work_mem" changed to "12MB"
```

Removing the automatic entry promotes line eight hundred and ninety one, and now the reload does report a change.

```console runnable
$ psql -c "select sourcefile, sourceline, setting, applied from pg_file_settings where name = 'work_mem' order by seqno"
               sourcefile                | sourceline | setting | applied 
-----------------------------------------+------------+---------+---------
 /home/learner/lab/cv/pc/postgresql.conf |        890 | 11MB    | f
 /home/learner/lab/cv/pc/postgresql.conf |        891 | 12MB    | t
(2 rows)
```

```console runnable
$ psql -tAq -c "select setting, sourcefile, sourceline from pg_settings where name = 'work_mem'"
12288|/home/learner/lab/cv/pc/postgresql.conf|891
```

This is the sequence worth keeping: `pg_file_settings` tells you what the files resolve to, `pg_settings` tells you what the server is running, and the log line tells you the moment one became the other.

## Lines that do not apply

A line can fail to apply for three different reasons, and the `error` column distinguishes them.

```console runnable
$ echo "work_mem = banana" >> pc/postgresql.conf
```

```console runnable
$ psql -c "select sourceline, setting, applied, error from pg_file_settings where name = 'work_mem' order by seqno"
 sourceline | setting | applied |            error             
------------+---------+---------+------------------------------
        890 | 11MB    | f       | 
        891 | 12MB    | f       | 
        892 | banana  | f       | setting could not be applied
(3 rows)
```

A value the type rejects gets `setting could not be applied` in the `error` column, and it takes the other two lines down with it: all three are now false, because the parameter as a whole could not be resolved. Notice that this is visible before any reload. The view parsed the file and tried the value, so a configuration mistake can be found from a client session without signalling anything.

```console runnable
$ N=$(wc -l < pc.log); psql -tAq -c "select pg_reload_conf()" > /dev/null; until [ "$(wc -l < pc.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) pc.log | sed -E 's/^[^]]+\] //'
LOG:  received SIGHUP, reloading configuration files
LOG:  invalid value for parameter "work_mem": "banana"
LOG:  configuration file "/home/learner/lab/cv/pc/postgresql.conf" contains errors; unaffected changes were applied
```

The reload is partial. The bad parameter keeps its previous value, every other parameter in the file is applied, and the log says so in those words.

```console runnable
$ psql -tAq -c "select setting, sourceline from pg_settings where name = 'work_mem'"
12288|891
```

Twelve megabytes, from line eight hundred and ninety one, exactly as before the bad line was added.

```console runnable
$ sed -i '/banana/d' pc/postgresql.conf
```

An unrecognised name behaves differently, and the difference matters.

```console runnable
$ echo "app.tenant = 'acme'" >> pc/postgresql.conf
```

```console runnable
$ echo "nosuch = 1" >> pc/postgresql.conf
```

```console runnable
$ psql -c "select sourceline, name, setting, applied, error from pg_file_settings where sourceline > 891 order by sourceline"
 sourceline |    name    | setting | applied |                error                 
------------+------------+---------+---------+--------------------------------------
        892 | app.tenant | acme    | f       | 
        893 | nosuch     | 1       | f       | unrecognized configuration parameter
(2 rows)
```

Two new lines, two different outcomes. `app.tenant` has a dot in it, so the server treats it as a parameter belonging to an extension that may not be loaded yet: not applied, no error. `nosuch` has no dot, so it is simply wrong, and the `error` column says `unrecognized configuration parameter`.

```console runnable
$ N=$(wc -l < pc.log); psql -tAq -c "select pg_reload_conf()" > /dev/null; until [ "$(wc -l < pc.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) pc.log | sed -E 's/^[^]]+\] //'
LOG:  received SIGHUP, reloading configuration files
LOG:  unrecognized configuration parameter "nosuch" in file "/home/learner/lab/cv/pc/postgresql.conf" line 893
LOG:  configuration file "/home/learner/lab/cv/pc/postgresql.conf" contains errors; no changes were applied
```

And this reload applied nothing at all. An unknown name is a parse failure for the whole file, so every other change in it waits. Compare the wording with the previous reload: `unaffected changes were applied` against `no changes were applied`. Those two sentences are the difference between a typo in a value and a typo in a name, and the second one is much worse because a file that has been edited several times will silently keep an old value for everything.

```console runnable
$ psql -tAq -c "select setting from pg_settings where name = 'work_mem'"
12288
```

```console runnable
$ sed -i '/nosuch = 1/d' pc/postgresql.conf
```

```console runnable
$ N=$(wc -l < pc.log); psql -tAq -c "select pg_reload_conf()" > /dev/null; until [ "$(wc -l < pc.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) pc.log | sed -E 's/^[^]]+\] //'
LOG:  received SIGHUP, reloading configuration files
LOG:  parameter "app.tenant" changed to "acme"
```

With the bad name gone the dotted parameter applies, and the log names it like any other.

```console runnable
$ psql -tAq -c "show app.tenant"
acme
```

A parameter with a dot in its name is how a row level security policy learns which tenant is connected, and this is one of the two places it can be given a default.

## A change that is waiting

A parameter whose context is `postmaster` cannot be changed by a reload, and both views say so in their own way.

```console runnable
$ echo "shared_buffers = 192MB" >> pc/postgresql.conf
```

```console runnable
$ N=$(wc -l < pc.log); psql -tAq -c "select pg_reload_conf()" > /dev/null; until [ "$(wc -l < pc.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) pc.log | sed -E 's/^[^]]+\] //'
LOG:  received SIGHUP, reloading configuration files
LOG:  parameter "shared_buffers" cannot be changed without restarting the server
LOG:  configuration file "/home/learner/lab/cv/pc/postgresql.conf" contains errors; unaffected changes were applied
```

The log is explicit, and it uses the same `contains errors` wording as a bad value, which is worth knowing because the line is not an error in any ordinary sense.

```console runnable
$ psql -tAq -c "select setting, unit, pending_restart, sourceline from pg_settings where name = 'shared_buffers'"
16384|8kB|t|132
```

`pending_restart` is true, the value in force is unchanged, and `sourceline` still points at line one hundred and thirty two, the line that produced the running value. It does not point at the line in the file that is waiting. That is the second blind spot of this view: it describes the value in force, so during a pending change it describes the past.

```console runnable
$ psql -c "select sourceline, setting, applied from pg_file_settings where name = 'shared_buffers' order by seqno"
 sourceline | setting | applied 
------------+---------+---------
        132 | 128MB   | f
        893 | 192MB   | f
(2 rows)
```

`pg_file_settings` fills the gap. Both lines are false, because neither can be applied without a restart, and the new one is at line eight hundred and ninety three. Between the two views the whole state is readable: what is running, what is written, and that a restart is owed.

```console runnable
$ sed -i '/shared_buffers = 192MB/d' pc/postgresql.conf
```

```console runnable
$ N=$(wc -l < pc.log); psql -tAq -c "select pg_reload_conf()" > /dev/null; until [ "$(wc -l < pc.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) pc.log | sed -E 's/^[^]]+\] //'
LOG:  received SIGHUP, reloading configuration files
```

```console runnable
$ psql -tAq -c "select setting, pending_restart from pg_settings where name = 'shared_buffers'"
16384|f
```

Removing the line and reloading clears the flag. `pending_restart` tracks whether the file and the running value disagree, not whether somebody has restarted since the edit, so putting the old value back is as good as a restart for the purpose of that column.

## Reading without a session

Everything so far needed a connection. Two readers do not.

```console runnable
$ psql -tAq -c "set work_mem = '21MB'" -c "show work_mem" -c "select current_setting('work_mem')"
21MB
21MB
```

A session value of twenty one megabytes, agreed on by both in session readers.

```console runnable
$ postgres -C work_mem -D pc
12288
```

```console runnable
$ psql -tAq -c "show work_mem"
12MB
```

The server executable says twelve. It is not wrong and it is not stale: it read the files and reported what they resolve to, and the files know nothing about a `SET` typed into a client. This is the reader to use when the question is what this data directory is configured to do, and the wrong reader when the question is what a particular session is doing.

```console runnable
$ postgres -C shared_memory_size -D pc > c.txt 2>&1; echo "exit $?"; sed -E 's/^.*\[[0-9]+\] //' c.txt | head -1
exit 1
FATAL:  lock file "postmaster.pid" already exists
```

The settings the server computes at startup rather than reads are a special case. Asking for one while a postmaster holds the lock file is refused, because answering would mean starting far enough to work the number out.

```console runnable
$ pg_ctl -D pc -m fast stop | tail -1
server stopped
```

```console runnable
$ postgres -C work_mem -D pc
12288
```

```console runnable
$ postgres -C shared_memory_size -D pc
150
```

With the server stopped both work. This is the mode that matters in a container or a recovery: the data directory is on disk, nothing is running, and the configuration is still readable.

```console runnable
$ pg_ctl -D pc -l pc.log -o "-p 5441 -k /home/learner/lab/cv" start | tail -1
server started
```

## The catalogue of parameters

One more thing the executable will do with no data directory at all.

```console runnable
$ postgres --describe-config | wc -l
348
```

```console runnable
$ postgres --describe-config | grep -E "^work_mem|^shared_buffers" | cat -t
shared_buffers^Ipostmaster^IResource Usage / Memory^IINTEGER^I0^I16^I1073741823^ISets the number of shared memory buffers used by the server.^I
work_mem^Iuser^IResource Usage / Memory^IINTEGER^I0^I64^I2147483647^ISets the maximum memory to be used for query workspaces.^IThis much memory can be used by each internal sort operation and hash table before switching to temporary disk files.
```

Three hundred and forty eight lines of nine tab separated fields: name, context, category, type, then three that depend on the type, then the two descriptions. This is how a packaging script or a documentation build gets the parameter list for a given build without running anything.

It is not the same list as `pg_settings`.

```console runnable
$ postgres --describe-config | cut -f1 | sort > dc.txt; wc -l < dc.txt
348
```

```console runnable
$ psql -c "create table dc (name text)" -c "\copy dc from dc.txt" -c "select category, count(*) from pg_settings s where not exists (select 1 from dc where dc.name = s.name) group by 1 order by 2 desc, 1" -c "drop table dc"
CREATE TABLE
COPY 348
                    category                     | count 
-------------------------------------------------+-------
 Developer Options                               |    25
 Preset Options                                  |    20
 Client Connection Defaults / Statement Behavior |     4
 File Locations                                  |     1
 Reporting and Logging / What to Log             |     1
(5 rows)

DROP TABLE
```

Fifty one parameters are in the running server and not in that output, and the categories say why. Twenty five are developer options, twenty are preset options which report something about the build rather than accept a value, and the remaining six are the three per transaction settings plus one neighbour, the path of the configuration file itself, and the application name. None of them belongs in a configuration file, so the list meant for configuration files leaves them out.

## The packaged reader

Debian ships a reader that knows the packaged layout, which matters because on a packaged cluster the files are not in the data directory.

```console runnable
$ pg_conftool 18 main show port; echo "exit $?"
port = 5432
exit 0
```

```console runnable
$ pg_conftool 18 main show work_mem; echo "exit $?"
exit 1
```

It prints the line as the file holds it and exits one when the parameter is not in the file, which makes it the natural thing to call from a shell script. It reads one file, so it has every blind spot `pg_file_settings` has and one more: it will not tell you that another line later in the same file set the same parameter again.

## What psql shows

`psql` has a command of its own, and it answers a question none of the others do.

```console runnable
$ psql -c '\dconfig'
             List of non-default configuration parameters
         Parameter          |                  Value                  
----------------------------+-----------------------------------------
 TimeZone                   | Etc/UTC
 application_name           | psql
 config_file                | /home/learner/lab/cv/pc/postgresql.conf
 data_directory             | /home/learner/lab/cv/pc
 default_text_search_config | pg_catalog.english
 hba_file                   | /home/learner/lab/cv/pc/pg_hba.conf
 ident_file                 | /home/learner/lab/cv/pc/pg_ident.conf
 lc_messages                | C
 log_timezone               | Etc/UTC
 port                       | 5441
 unix_socket_directories    | /home/learner/lab/cv
 work_mem                   | 12MB
(12 rows)
```

Twelve rows out of three hundred and ninety nine, because this command lists only what differs from the compiled in default. It is the fastest way to see what somebody has done to a cluster, which is usually the real question. More on the client itself in [[psql-in-depth]].

```console runnable
$ psql -c '\dconfig+ work_mem'
             List of configuration parameters
 Parameter | Value |  Type   | Context | Access privileges 
-----------+-------+---------+---------+-------------------
 work_mem  | 12MB  | integer | user    | 
(1 row)
```

The plus form adds the type, the context and the access privileges, which is where the grants from the last lesson appear.

```console runnable
$ psql -c '\dconfig *buffers*'
 List of configuration parameters
        Parameter         | Value 
--------------------------+-------
 commit_timestamp_buffers | 256kB
 multixact_member_buffers | 256kB
 multixact_offset_buffers | 128kB
 notify_buffers           | 128kB
 serializable_buffers     | 256kB
 shared_buffers           | 128MB
 subtransaction_buffers   | 256kB
 temp_buffers             | 8MB
 transaction_buffers      | 256kB
 wal_buffers              | 4MB
(10 rows)
```

A pattern filters the list, and the pattern is a `psql` pattern rather than a SQL one, so a star is the wildcard.

## A parameter nobody declared

Custom parameters are the one place the readers disagree about whether the parameter exists at all.

```console runnable
$ psql -tAq -c "set app.region = 'eu'" -c "show app.region" -c "select current_setting('app.region')"
eu
eu
```

`SHOW` and `current_setting` both answer.

```console runnable
$ psql -tAq -c "set app.region = 'eu'" -c "select count(*) from pg_settings where name = 'app.region'"
0
```

```console runnable
$ psql -c "set app.region = 'eu'" -c "\dconfig app.region"
SET
List of configuration parameters
 Parameter | Value 
-----------+-------
(0 rows)
```

`pg_settings` has no row for it, and the `psql` command finds nothing either. A dotted name set in a session is a placeholder, not a parameter, and only the two readers that take a name directly will look at it. A script that monitors application settings by querying `pg_settings` will see nothing at all, every time, with no error.

```console runnable
$ psql -c "show app.other"
ERROR:  unrecognized configuration parameter "app.other"
```

```console runnable
$ psql -tAq -c "select current_setting('app.other', true) is null"
t
```

Asking for a name that was never set is an error in both spellings, and the second argument of `current_setting` is the difference between an error and a null. In application code that second argument is almost always the one wanted.

## The value you cannot read

```console runnable
$ psql -tAq -c "set work_mem = '31MB'" -c "select current_setting('work_mem')"
31MB
```

```console runnable
$ psql -tAq -c "select current_setting('work_mem')"
12MB
```

Two connections, two values. The second one never saw the first. That is obvious when it is written down and surprisingly easy to forget when a monitoring query reports a healthy `work_mem` while a reporting job three ports away is using eight times it.

```console runnable
$ psql -tAq -c "select string_agg(attname, ' ' order by attnum) from pg_attribute where attrelid = 'pg_stat_activity'::regclass and attnum > 0" | fold -s -w 92
datid datname pid leader_pid usesysid usename application_name client_addr client_hostname 
client_port backend_start xact_start query_start state_change wait_event_type wait_event 
state backend_xid backend_xmin query_id query backend_type
```

There is no column in `pg_stat_activity` for settings, and there is no view anywhere in the server that shows another session's values. The ways to find out are all indirect: log the parameter in the line prefix, log the statements, or have the application report its own settings. [[monitoring]] covers what the statistics views do carry.

## The same job in MySQL

MySQL splits the question in two before answering it, because a variable has a global value and a session value that are separate things.

```console runnable
$ mysql -NB -e "show variables like 'sort_buffer_size'"
sort_buffer_size	262144
```

```console runnable
$ mysql -NB -e "select @@global.sort_buffer_size, @@session.sort_buffer_size, @@sort_buffer_size"
262144	262144	262144
```

`show variables` without a scope word means the session, and the three spellings of the selector say it directly. A bare `@@name` is the session value when the variable has one and the global value when it does not, which is the small ambiguity worth avoiding in a script.

```console runnable
$ mysql -e "select @@session.innodb_buffer_pool_size"; echo "exit $?"
ERROR 1238 (HY000) at line 1: Variable 'innodb_buffer_pool_size' is a GLOBAL variable
exit 1
```

```console runnable
$ mysql -e "select @@global.timestamp"; echo "exit $?"
ERROR 1238 (HY000) at line 1: Variable 'timestamp' is a SESSION variable
exit 1
```

Asking for the wrong scope is an error rather than a fallback, and the error names which scope the variable actually has. Both directions fail, which is more helpful than it looks: it means a script cannot silently read the wrong one.

```console runnable
$ mysql -e "select @@nosuchvar"; echo "exit $?"
ERROR 1193 (HY000) at line 1: Unknown system variable 'nosuchvar'
exit 1
```

```console runnable
$ mysql -NB -e "show variables like 'nosuchvar'"; echo "exit $?"
exit 0
```

An unknown name is error one one nine three in the selector form and nothing at all in the `show` form. A pattern that matches no variable is an empty result, not a mistake, so a monitoring script built on `show variables like` will report a missing variable as a missing value forever.

```console runnable
$ mysql -e "select variable_name, variable_source, variable_path, min_value, max_value, set_user, set_host from performance_schema.variables_info where variable_name = 'innodb_buffer_pool_size'\G"
*************************** 1. row ***************************
  variable_name: innodb_buffer_pool_size
variable_source: GLOBAL
  variable_path: /etc/mysql/conf.d/sandbox.cnf
      min_value: 5242880
      max_value: 9223372036854775807
       set_user: NULL
       set_host: NULL
```

`variables_info` is the nearest thing to `pg_settings.source` and `sourcefile`. The source is `GLOBAL`, meaning a configuration file, and `variable_path` names it. There is no line number, which is the one thing Postgres gives that this does not.

```console runnable
$ mysql -NB -e "select set_time is null as never_set from performance_schema.variables_info where variable_name = 'innodb_buffer_pool_size'"
1
```

Nobody has set it on this server, so there is no time and no account recorded.

```console runnable
$ mysql -NB -e "set global sort_buffer_size = 1048576"
```

```console runnable
$ mysql -e "select variable_name, variable_source, variable_path, set_user, set_host from performance_schema.variables_info where variable_name = 'sort_buffer_size'\G"
*************************** 1. row ***************************
  variable_name: sort_buffer_size
variable_source: DYNAMIC
  variable_path: 
       set_user: learner
       set_host: localhost
```

Setting it at runtime changes the source to `DYNAMIC` and fills in the account and the host that did it. That is one thing Postgres has no equivalent of: `pg_settings` will tell you a value came from `ALTER SYSTEM` and never who ran it.

```console runnable
$ mysql -NB -e "select set_time is not null as has_a_time from performance_schema.variables_info where variable_name = 'sort_buffer_size'"
1
```

```console runnable
$ mysql -NB -e "set session sort_buffer_size = 2097152; show session variables like 'sort_buffer_size'; show global variables like 'sort_buffer_size'"
sort_buffer_size	2097152
sort_buffer_size	1048576
```

The session value and the global value are now different numbers, which is the normal state of affairs after anybody has tuned anything in a session.

```console runnable
$ mysql -NB -e "select (select count(*) from performance_schema.global_variables) as globals, (select count(*) from performance_schema.session_variables) as sessions, (select count(*) from performance_schema.variables_info) as described"
624	648	648
```

Three tables, two of them the values and one of them the description. The global list is shorter because the variables that only exist per session are not in it.

```console runnable
$ mysql -NB -e "select @@performance_schema, (select count(*) from performance_schema.variables_by_thread) as rows_by_thread"
0	0
```

```console runnable
$ grep -n "performance_schema" /etc/mysql/conf.d/sandbox.cnf
9:performance_schema = OFF
```

The per thread table is the one MySQL has and Postgres does not: one row per thread per session variable, which answers the question the last section said was unanswerable. It is empty here because the performance schema is switched off on this node, in a file of the sandbox's own, to keep the memory for the two servers and the editor. On a server with it on, that table is how another connection's settings are read.

```console runnable
$ mysql -NB -e "select @@global.sort_buffer_size"
1048576
```

```console runnable
$ mysqld --verbose --help 2>/dev/null | grep -E "^sort-buffer-size|^innodb-buffer-pool-size"
innodb-buffer-pool-size                                      67108864
sort-buffer-size                                             262144
```

And the executable reads the files with no server involved, the same way `postgres -C` does. The running global is one megabyte at this moment and the file still says two hundred and fifty six kilobytes, and both numbers are correct answers to different questions. Note the spelling: the help output uses dashes where the variable uses underscores.

```console runnable
$ mysql -NB -e "set global sort_buffer_size = 262144"
```

## And in SQLite

There is no catalogue of settings, because there is almost nothing to set.

```console runnable
$ sqlite3 cv.db "pragma page_size; pragma cache_size; pragma journal_mode"
4096
-2000
delete
```

A pragma read returns the value and nothing else. No source, no default, no unit, no indication of whether the number came from the file header, from this connection, or from the way the library was compiled.

```console runnable
$ sqlite3 cv.db "select * from pragma_cache_size()"
-2000
```

Every pragma has a table valued function with the same name and a `pragma_` prefix, which is how a pragma is joined to a query or read without the shell. That is the whole of the structured interface.

```console runnable
$ sqlite3 cv.db "pragma nosuchpragma"; echo "exit $?"
exit 0
```

```console runnable
$ sqlite3 cv.db "select * from pragma_nosuch()"; echo "exit $?"
Error: in prepare, no such table: pragma_nosuch
exit 1
```

An unknown pragma is silent and successful. An unknown function is an error. So the only way to be sure a pragma name is real is to use the function form, which is a good enough reason to prefer it in scripts.

```console runnable
$ sqlite3 cv.db "select count(*) from pragma_compile_options()"
59
```

```console runnable
$ sqlite3 cv.db "select * from pragma_compile_options() where compile_options like 'DEFAULT_CACHE%' or compile_options like 'DEFAULT_PAGE%'"
DEFAULT_CACHE_SIZE=-2000
DEFAULT_PAGE_SIZE=4096
```

`compile_options` is the closest thing to `boot_val`: the values this library was built with, which is where a cache size of minus two thousand pages and a page size of four thousand and ninety six come from.

```console runnable
$ sqlite3 cv.db "pragma database_list"
0|main|/home/learner/lab/cv/cv.db
```

And `database_list` is the only reader that says where anything came from, by naming the file behind each attached schema. [[other-engines]] goes further into what these three have in common.

## What to remember

`SHOW` and `current_setting` return the same string, prettily formatted, for the session asking. Neither says where the value came from.

`pg_settings.setting` is a number in units of the `unit` column, so sixteen thousand three hundred and eighty four with a unit of eight kilobytes is a hundred and twenty eight megabytes.

`boot_val` is the compiled in default, `reset_val` is what a `RESET` would restore, and `setting` is what is in force. They differ as soon as anything is configured.

`source` names the rung, and `sourcefile` with `sourceline` are filled in only when that rung was a file. A value from the per database and per role catalogue leaves them empty, and `pg_db_role_setting` is the only place to see which row supplied it.

`pg_file_settings` parses the files from disk when the query runs, so it can disagree with the running server, and `applied` says which line wins among the files rather than whether the server has acted.

A line can fail three ways: beaten by a later line, rejected by the type with an error of `setting could not be applied`, or an unknown name. A bad value applies everything else in the file, an unknown name applies nothing in it.

`pending_restart` means the file and the running value disagree for a parameter that needs a restart, and while it is true `sourceline` describes the old value.

`postgres -C` reads the files with or without a server running, refuses the settings the server computes at startup while one is running, and `postgres --describe-config` prints the whole parameter list with no data directory at all.

A custom parameter with a dot in its name is visible to `SHOW` and `current_setting` and invisible to `pg_settings` and the `psql` command.

No view shows another session's values in Postgres. MySQL has one, and it is off on this node.

```quiz
id: cv-q1
question: A query reads setting and unit for shared_buffers and gets 16384 and 8kB. What is the server using?
options:
  - text: 128MB, because the setting is counted in units of the unit column.
    correct: true
  - text: 16384 bytes, and the unit column describes the granularity of the allocation.
    why: The unit is a multiplier for the value, not a description of it.
  - text: 8kB, because that is the unit in force.
    why: The unit column is never the answer on its own. It is what setting is counted in.
  - text: 16MB, because 16384 kilobytes is sixteen megabytes.
    why: That would be right if the unit were kB. It is 8kB, so the value is eight times larger.
explain: setting is an integer in units of unit, and only shared_buffers and a few neighbours use a unit of 8kB
```

```quiz
id: cv-q2
question: A line is appended to postgresql.conf and nothing is reloaded. What do pg_settings and pg_file_settings say?
options:
  - text: pg_settings still reports the old value, and pg_file_settings already reports the new line with applied true.
    correct: true
  - text: Both still report the old value, because neither has been told to reread the file.
    why: pg_file_settings opens and parses the files when the query runs, so it sees the edit immediately.
  - text: Both report the new value, because pg_settings reads the file for every query.
    why: The running value only changes on a reload or a restart.
  - text: pg_file_settings reports the new line with applied false, because the server has not applied it.
    why: applied says which line wins among the files, not whether the server has acted on it.
explain: the two views answer different questions, and the gap between them is the most common configuration confusion
```

```quiz
id: cv-q3
question: pg_settings reports source as database for work_mem. Which row of pg_db_role_setting set it?
options:
  - text: pg_settings cannot say, and the catalogue has to be read directly.
    correct: true
  - text: The one named in sourcefile, which holds the catalogue name for catalogue sources.
    why: sourcefile is null for every source that is not a file.
  - text: The one for this database with a setrole of zero, because that is what source database means.
    why: That is the likely row, but source only names the rung. Nothing in the view identifies the row.
  - text: The row is named in sourceline as an oid.
    why: sourceline is null here too. Both file columns are empty for catalogue sources.
explain: source names the rung and the file columns are for files, so the per database and per role rows need their own query
```

```quiz
id: cv-q4
question: A reload logs that the configuration file contains errors and that no changes were applied. What kind of mistake was it?
options:
  - text: A parameter name the server does not recognise.
    correct: true
  - text: A value the parameter's type rejects.
    why: That gives contains errors with unaffected changes were applied. The bad parameter keeps its value and the rest apply.
  - text: A parameter that needs a restart.
    why: That also says unaffected changes were applied, and sets pending_restart.
  - text: A file the server cannot read.
    why: That is a different message naming the file and the system error.
explain: an unknown name fails the parse of the whole file, so every other change in it waits, which is why that wording is the worse of the two
```

```quiz
id: cv-q5
question: pending_restart is true for shared_buffers. What does sourceline point at?
options:
  - text: The line that produced the value the server is running.
    correct: true
  - text: The line in the file that is waiting for the restart.
    why: pg_settings describes the value in force, so during a pending change it describes the past.
  - text: Nothing, because the value is in transition.
    why: It keeps pointing at the old line. The view never blanks it out.
  - text: The last line of the file, because that is where a pending change is recorded.
    why: Nothing is recorded anywhere for a pending change except the flag itself.
explain: pg_settings describes what is running and pg_file_settings describes what is written, which is why a pending change needs both
```

```quiz
id: cv-q6
question: A session runs set work_mem = 21MB and then postgres -C work_mem -D on the same data directory. What does the executable print?
options:
  - text: The value the configuration files resolve to, which has nothing to do with the session.
    correct: true
  - text: 21MB, because the executable connects and asks.
    why: It does not connect to anything. It reads the files and exits.
  - text: An error, because a postmaster holds the lock file.
    why: Only the settings the server computes at startup are refused while one is running.
  - text: The compiled in default, because a running server does not write its values anywhere the executable can read.
    why: It reads the configuration files, so anything written in them is included.
explain: postgres -C is a file reader, which makes it the right tool for what this data directory is configured to do and the wrong one for what a session is doing
```

```quiz
id: cv-q7
question: An application sets app.tenant in its session. Which readers can see it?
options:
  - text: SHOW and current_setting, and not pg_settings or the psql listing.
    correct: true
  - text: All of them, because a custom parameter behaves like any other once it is set.
    why: A dotted name set in a session is a placeholder, and pg_settings has no row for it.
  - text: Only current_setting, because SHOW requires a declared parameter.
    why: SHOW takes it too. Both readers that take a name directly will look.
  - text: None of them until an extension declares it.
    why: Both direct readers answer immediately. Declaring it only adds validation.
explain: a monitoring query built on pg_settings will never see an application's own settings, with no error to warn it
```

```quiz
id: cv-q8
question: In MySQL, which reader names the file a variable's value came from?
options:
  - text: performance_schema.variables_info, in its variable_path column.
    correct: true
  - text: show global variables, which prints the path beside the value.
    why: It prints the name and the value and nothing else.
  - text: performance_schema.global_variables, which has the same columns as variables_info.
    why: That table has the name and the value only. variables_info is the one with the source.
  - text: The selector form with a third qualifier, as in a path selector.
    why: There is no such spelling. The selector returns a value.
explain: variables_info is the MySQL answer to source and sourcefile, with an account and a time that Postgres has no equivalent for and no line number
```

```quiz
id: cv-q9
question: A script runs pragma nosuchpragma against a SQLite database. What happens?
options:
  - text: Nothing is printed and the exit status is zero.
    correct: true
  - text: An error naming the unknown pragma.
    why: The function form gives an error. The pragma statement is silent.
  - text: An empty row, which a script can test for.
    why: There is no row at all, which is the same thing a valid pragma with no value gives.
  - text: The statement is rejected at parse time.
    why: It parses. An unrecognised pragma name is simply ignored.
explain: the silent failure is the reason to prefer the pragma_ function form in anything automated
```

```task
id: cv-five
title: "One parameter, five readers"
goal: |
  Make a cluster of your own on port 5442, set `work_mem` to twenty three megabytes in `postgresql.conf`, reload, and read it five ways. Write four files.

  1. `show.txt` -- one line, what `SHOW` reports.
  2. `raw.txt` -- one line with two fields separated by a vertical bar, the `setting` and the `unit` from `pg_settings`.
  3. `file.txt` -- one line with three fields separated by vertical bars, the `sourceline`, the `setting` and the `applied` flag from `pg_file_settings`.
  4. `nosrv.txt` -- one line, what the server executable prints for the parameter after the cluster is stopped.
folder: /home/learner/lab/cv-lab/five
setup: |
  mkdir -p /home/learner/lab/cv-lab/five
  rm -f /home/learner/lab/cv-lab/five/show.txt /home/learner/lab/cv-lab/five/raw.txt /home/learner/lab/cv-lab/five/file.txt /home/learner/lab/cv-lab/five/nosrv.txt
hints:
  - 'A fresh postgresql.conf is 889 lines, so an appended line is 890.'
  - 'psql -tAq prints the fields of one row separated by a vertical bar already.'
  - 'The executable reads the files, so it works after the cluster is stopped and prints the raw form.'
  - 'Reload by sending pg_reload_conf and waiting for the log file to grow.'
checks:
  - name: what SHOW reports
    run: cd /home/learner/lab/cv-lab/five && test -s show.txt && cat show.txt
    expect: |
      23MB
  - name: the number and its unit
    run: cd /home/learner/lab/cv-lab/five && test -s raw.txt && cat raw.txt
    expect: |
      23552|kB
  - name: the line in the file
    run: cd /home/learner/lab/cv-lab/five && test -s file.txt && cat file.txt
    expect: |
      890|23MB|t
  - name: the reader that needs no server
    run: cd /home/learner/lab/cv-lab/five && test -s nosrv.txt && cat nosrv.txt
    expect: |
      23552
timeout: 300
solution: |
  cd /home/learner/lab/cv-lab/five
  rm -f show.txt raw.txt file.txt nosrv.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/cv-lab/five
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  echo "work_mem = 23MB" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5442 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5442 PGDATABASE=postgres
  psql -tAq -c "show work_mem" > show.txt
  psql -tAq -c "select setting, unit from pg_settings where name = 'work_mem'" > raw.txt
  psql -tAq -c "select sourceline, setting, applied from pg_file_settings where name = 'work_mem'" > file.txt
  pg_ctl -D pg -m fast stop > /dev/null
  postgres -C work_mem -D pg > nosrv.txt
```

```task
id: cv-files
title: "What the files say and what the server is doing"
goal: |
  On a cluster of your own on port 5442, make the file and the server disagree in three different ways. Write four files.

  1. `before.txt` -- one line with two fields separated by a vertical bar, the `setting` from `pg_settings` and the `applied` flag from `pg_file_settings` for `work_mem`, after a line setting it to eleven megabytes has been appended and nothing has been reloaded.
  2. `dup.txt` -- two lines, the `applied` flag of each `work_mem` line in order of `seqno`, after a second line setting it to twelve megabytes has been appended and the file reloaded.
  3. `bad.txt` -- one line, the `error` reported for a third line that sets it to the word `banana`.
  4. `pending.txt` -- one line, the `pending_restart` flag for `shared_buffers` after a line setting it to a hundred and ninety two megabytes has been appended and the file reloaded.
folder: /home/learner/lab/cv-lab/files
setup: |
  mkdir -p /home/learner/lab/cv-lab/files
  rm -f /home/learner/lab/cv-lab/files/before.txt /home/learner/lab/cv-lab/files/dup.txt /home/learner/lab/cv-lab/files/bad.txt /home/learner/lab/cv-lab/files/pending.txt
hints:
  - 'The first file is read before any reload, so the two views answer differently.'
  - 'Order the pg_file_settings rows by seqno so the two lines come out in the order the server read them.'
  - 'A bad value puts a sentence in the error column before any reload has happened.'
  - 'pending_restart is a boolean, so psql -tAq prints it as one letter.'
checks:
  - name: the file is ahead of the server
    run: cd /home/learner/lab/cv-lab/files && test -s before.txt && cat before.txt
    expect: |
      4096|t
  - name: which of two lines won
    run: cd /home/learner/lab/cv-lab/files && test -s dup.txt && cat dup.txt
    expect: |
      f
      t
  - name: the value the type rejected
    run: cd /home/learner/lab/cv-lab/files && test -s bad.txt && cat bad.txt
    expect: |
      setting could not be applied
  - name: a change that needs a restart
    run: cd /home/learner/lab/cv-lab/files && test -s pending.txt && cat pending.txt
    expect: |
      t
timeout: 300
solution: |
  cd /home/learner/lab/cv-lab/files
  rm -f before.txt dup.txt bad.txt pending.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/cv-lab/files
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  pg_ctl -D pg -l pg.log -o "-p 5442 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5442 PGDATABASE=postgres
  echo "work_mem = 11MB" >> pg/postgresql.conf
  psql -tAq -c "select (select setting from pg_settings where name = 'work_mem') as running, (select applied from pg_file_settings where name = 'work_mem') as applied" > before.txt
  echo "work_mem = 12MB" >> pg/postgresql.conf
  N=$(wc -l < pg.log); psql -tAq -c "select pg_reload_conf()" > /dev/null; until [ "$(wc -l < pg.log)" -gt "$N" ]; do sleep 0.1; done
  psql -tAq -c "select applied from pg_file_settings where name = 'work_mem' order by seqno" > dup.txt
  echo "work_mem = banana" >> pg/postgresql.conf
  psql -tAq -c "select error from pg_file_settings where name = 'work_mem' and error is not null" > bad.txt
  sed -i '/banana/d' pg/postgresql.conf
  echo "shared_buffers = 192MB" >> pg/postgresql.conf
  N=$(wc -l < pg.log); psql -tAq -c "select pg_reload_conf()" > /dev/null; until [ "$(wc -l < pg.log)" -gt "$N" ]; do sleep 0.1; done
  psql -tAq -c "select pending_restart from pg_settings where name = 'shared_buffers'" > pending.txt
  pg_ctl -D pg -m fast stop > /dev/null
```

```task
id: cv-blind
title: "Four things a reader will not tell you"
goal: |
  Show each reader's blind spot on a cluster of your own on port 5442. Write four files.

  1. `db.txt` -- one line with two fields separated by a vertical bar, the `source` for `work_mem` and whether `sourcefile` is null, after a per database setting of thirteen megabytes.
  2. `custom.txt` -- one line with two fields separated by a vertical bar, what `SHOW` reports for `app.region` set to `eu` in the same session, and the number of rows `pg_settings` has for that name.
  3. `other.txt` -- two lines, the value `current_setting` reports for `work_mem` in a connection that has just set it to thirty one megabytes, and the value a second connection reports straight afterwards.
  4. `mysql.txt` -- one line with two fields separated by a vertical bar, the `variable_source` and the `variable_path` MySQL reports for `innodb_buffer_pool_size`.
folder: /home/learner/lab/cv-lab/blind
setup: |
  mkdir -p /home/learner/lab/cv-lab/blind
  rm -f /home/learner/lab/cv-lab/blind/db.txt /home/learner/lab/cv-lab/blind/custom.txt /home/learner/lab/cv-lab/blind/other.txt /home/learner/lab/cv-lab/blind/mysql.txt
hints:
  - 'A catalogue source leaves both file columns null, so the second field is a boolean test.'
  - 'Both readings of the custom parameter have to be in the same psql command, because a session set does not outlive it.'
  - 'Two connections means two psql commands, the first with the set and the read in it.'
  - 'The MySQL answer is one row of performance_schema.variables_info.'
checks:
  - name: a value with no file behind it
    run: cd /home/learner/lab/cv-lab/blind && test -s db.txt && cat db.txt
    expect: |
      database|t
  - name: the parameter pg_settings cannot see
    run: cd /home/learner/lab/cv-lab/blind && test -s custom.txt && cat custom.txt
    expect: |
      eu|0
  - name: the value the next connection does not have
    run: cd /home/learner/lab/cv-lab/blind && test -s other.txt && cat other.txt
    expect: |
      31MB
      4MB
  - name: where MySQL says the value came from
    run: cd /home/learner/lab/cv-lab/blind && test -s mysql.txt && cat mysql.txt
    expect: |
      GLOBAL|/etc/mysql/conf.d/sandbox.cnf
timeout: 300
solution: |
  cd /home/learner/lab/cv-lab/blind
  rm -f db.txt custom.txt other.txt mysql.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/cv-lab/blind
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  pg_ctl -D pg -l pg.log -o "-p 5442 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5442 PGDATABASE=postgres
  psql -q -c "alter database postgres set work_mem = '13MB'"
  psql -tAq -c "select source, sourcefile is null from pg_settings where name = 'work_mem'" > db.txt
  psql -tAq -c "set app.region = 'eu'" -c "select current_setting('app.region') || '|' || (select count(*) from pg_settings where name = 'app.region')" > custom.txt
  psql -q -c "alter database postgres reset work_mem"
  psql -tAq -c "set work_mem = '31MB'" -c "select current_setting('work_mem')" > other.txt
  psql -tAq -c "select current_setting('work_mem')" >> other.txt
  mysql -NB -e "select concat(variable_source, '|', variable_path) from performance_schema.variables_info where variable_name = 'innodb_buffer_pool_size'" > mysql.txt
  pg_ctl -D pg -m fast stop > /dev/null
```
