---
id: configuration-files
title: "Configuration files"
summary: "Where a server's several hundred parameters come from, how to change one in the file, with alter system, per database, per role and per session, and how to read who won from pg_settings and pg_file_settings."
minutes: 55
objectives:
  - "Name the files a server reads at startup and the order it reads them in."
  - "Change a setting in postgresql.conf, in an included file and with alter system, and reload."
  - "Read who won from pg_settings, and read what every file line says from pg_file_settings."
  - "Tell the three kinds of broken configuration line apart by the log line each one produces."
  - "Set a parameter per database, per role, per role in one database and per session, and predict the value."
---

A PostgreSQL server has three hundred and ninety nine parameters. Almost all of them have a sensible default, a handful decide whether the server starts at all, and about a dozen are the difference between a database that keeps up and one that does not. This lesson is about where a parameter's value comes from, which is a different question from what to set it to.

The value comes from one of eight places, and the server will tell you which. Reading that answer out of the catalogue takes one query and settles arguments that otherwise last an afternoon, because a parameter written in the file and not taking effect is the single most common configuration problem there is, and it has about five different causes that look identical from the outside.

The work happens on a cluster of our own in `/home/learner/lab/cf-lab`, started on port 5495, because the middle of the lesson writes a broken configuration file on purpose and reloads it. The packaged cluster is read and never written. Which parameter to set to what belongs to [[configuration]], where every family gets a lesson of its own.

## The parameters and the file that documents them

One query counts them. The number is the same on a packaged cluster and on one made five minutes ago with `initdb`, because the list of parameters is a property of the binaries rather than of the cluster.

```console runnable
$ psql -tAq -c "select count(*) from pg_settings"
399
```

Every parameter has a context, and the context says when it can be changed. Those seven words are the whole subject of the next lesson, but the shape of the distribution is worth seeing now. Most parameters can be changed by anybody in their own session, a quarter of them need a signal to the server, and sixty nine of them cannot be changed without a restart.

```console runnable
$ psql -c "select context, count(*) from pg_settings group by context order by count(*) desc"
      context      | count 
-------------------+-------
 user              |   151
 sighup            |   104
 postmaster        |    69
 superuser         |    49
 internal          |    20
 superuser-backend |     4
 backend           |     2
(7 rows)
```

The documentation for all of them ships as a file. It is not read by anything, it is not the live configuration, and on a packaged install it is not even in the same directory as the file that is live. It is the sample, and it is the best reference on the machine because it lists every parameter with its default and a comment.

```console runnable
$ ls -l /usr/share/postgresql/18/postgresql.conf.sample | awk '{print $5, $9}'
32652 /usr/share/postgresql/18/postgresql.conf.sample
```

```console runnable
$ wc -l < /usr/share/postgresql/18/postgresql.conf.sample
889
```

Four hundred and ninety four of those lines start with a comment character, and three hundred and forty nine of them are a commented out setting, which is where the defaults in the manual actually come from.

```console runnable
$ grep -c '^#' /usr/share/postgresql/18/postgresql.conf.sample
494
```

```console runnable
$ grep -cE '^#[a-z_]+ =' /usr/share/postgresql/18/postgresql.conf.sample
349
```

A slice of it shows the format. A name, an equals sign, a value, and a comment that sometimes says the parameter needs a restart. A line with a comment character in front of it is not a setting of any kind, so a file where every line is commented out is a file that sets nothing, which is exactly what a fresh install wants.

```console runnable
$ sed -n '63,69p' /usr/share/postgresql/18/postgresql.conf.sample
					# (change requires restart)
#port = 5432				# (change requires restart)
#max_connections = 100			# (change requires restart)
#reserved_connections = 0		# (change requires restart)
#superuser_reserved_connections = 3	# (change requires restart)
#unix_socket_directories = '/tmp'	# comma-separated list of directories
					# (change requires restart)
```

The last three lines of the sample are the three ways one configuration file pulls in another. They are all commented out, and all three come back later in this lesson.

```console runnable
$ grep -nE '^#include' /usr/share/postgresql/18/postgresql.conf.sample
879:#include_dir = '...'			# include files ending in '.conf' from
881:#include_if_exists = '...'		# include file only if it exists
882:#include = '...'			# include file
```

## What a packaged cluster actually sets

Debian and Ubuntu generate `postgresql.conf` by copying that sample and uncommenting the lines the packaging cares about, which is why the live file is the same eight hundred and eighty nine lines with twenty six of them active.

```console runnable
$ grep -cvE '^[[:space:]]*#|^[[:space:]]*$' /etc/postgresql/18/main/postgresql.conf
26
```

The twenty six, with their line numbers, are the whole configuration of this server. Four of them are file locations the packaging moved, two are the port and the connection limit, three are the TLS files, and the rest are locale and logging. The comments have been trimmed off here so the names and values line up.

```console runnable
$ grep -nvE '^[[:space:]]*#|^[[:space:]]*$' /etc/postgresql/18/main/postgresql.conf | awk -F'\t' '{print $1}' | head -14
42:data_directory = '/var/lib/postgresql/18/main'
44:hba_file = '/etc/postgresql/18/main/pg_hba.conf'
46:ident_file = '/etc/postgresql/18/main/pg_ident.conf'
50:external_pid_file = '/var/run/postgresql/18-main.pid'
64:port = 5432
65:max_connections = 100
68:unix_socket_directories = '/var/run/postgresql' # comma-separated list of directories
109:ssl = on
111:ssl_cert_file = '/etc/ssl/certs/ssl-cert-snakeoil.pem'
114:ssl_key_file = '/etc/ssl/private/ssl-cert-snakeoil.key'
132:shared_buffers = 128MB
155:dynamic_shared_memory_type = posix
271:max_wal_size = 1GB
272:min_wal_size = 80MB
```

Reading that with `grep` works, but the server has the same information in a catalogue and the catalogue knows things `grep` cannot, starting with which file each line came from.

```console runnable
$ psql -c "select sourcefile, count(*) from pg_file_settings group by sourcefile"
               sourcefile                | count 
-----------------------------------------+-------
 /etc/postgresql/18/main/postgresql.conf |    25
(1 row)
```

`pg_file_settings` has one row per line in every file the server read, in the order it read them, with the file name and the line number. That makes it the answer to the question of where a setting was written, which on a machine with an include directory and an `alter system` file is not a question you want to answer by hand.

```console runnable
$ psql -c "select sourceline, name, setting from pg_file_settings where name in ('port','shared_buffers','cluster_name','ssl') order by sourceline"
 sourceline |      name      | setting 
------------+----------------+---------
         64 | port           | 5432
        109 | ssl            | on
        132 | shared_buffers | 128MB
        649 | cluster_name   | 18/main
(4 rows)
```

The second file every cluster has is `postgresql.auto.conf`. It lives in the data directory, it is where `alter system` writes, and it is read last, which is the whole reason it exists. On a cluster that has never had an `alter system` run against it, it is two comment lines and nothing else.

```console runnable
$ psql -tAq -c "select pg_read_file('postgresql.auto.conf')"
# Do not edit this file manually!
# It will be overwritten by the ALTER SYSTEM command.
```

Those two lines cannot be read with `cat` from this account, because the data directory of a packaged cluster is mode 0700 and owned by `postgres`. The previous lesson met the same wall and the same way round it, which is to ask the server to read its own file.

```console runnable
$ cat /var/lib/postgresql/18/main/postgresql.auto.conf; echo "exit $?"
cat: /var/lib/postgresql/18/main/postgresql.auto.conf: Permission denied
exit 1
```

```console runnable
$ psql -c "select size, isdir from pg_stat_file('postgresql.auto.conf')"
 size | isdir 
------+-------
   88 | f
(1 row)
```

The short version of all of this is a psql command. `\dconfig` lists every parameter whose value is not the built in default, which on this server is eighteen rows and is the fastest way to see what somebody changed.

```console runnable
$ psql -c "\dconfig"
             List of non-default configuration parameters
         Parameter          |                  Value                  
----------------------------+-----------------------------------------
 TimeZone                   | Etc/UTC
 application_name           | psql
 cluster_name               | 18/main
 config_file                | /etc/postgresql/18/main/postgresql.conf
 data_directory             | /var/lib/postgresql/18/main
 default_text_search_config | pg_catalog.english
 external_pid_file          | /var/run/postgresql/18-main.pid
 hba_file                   | /etc/postgresql/18/main/pg_hba.conf
 ident_file                 | /etc/postgresql/18/main/pg_ident.conf
 lc_messages                | C.UTF-8
 lc_monetary                | C.UTF-8
 lc_numeric                 | C.UTF-8
 lc_time                    | C.UTF-8
 log_line_prefix            | %m [%p] %q%u@%d 
 log_timezone               | Etc/UTC
 ssl                        | on
 ssl_cert_file              | /etc/ssl/certs/ssl-cert-snakeoil.pem
 ssl_key_file               | /etc/ssl/private/ssl-cert-snakeoil.key
(18 rows)
```

## The catalogue of parameters itself

The server binary will print the whole parameter list without starting, which is the way to answer a question about a version you have not installed yet.

```console runnable
$ postgres --describe-config | wc -l
348
```

Each line is nine tab separated fields. The first four are the name, the context, the group it appears under in the documentation, and the type, and the eighth is the one line description that `pg_settings` reports as `short_desc`.

```console runnable
$ postgres --describe-config | awk -F'\t' '$1 == "work_mem" { print NF " fields"; print $1; print $2; print $3; print $4; print $8 }'
9 fields
work_mem
user
Resource Usage / Memory
INTEGER
Sets the maximum memory to be used for query workspaces.
```

## A cluster to edit

A cluster made by `initdb` has no packaging behind it, so its `postgresql.conf` is the sample with only the lines `initdb` itself needed, which is fourteen rather than twenty six.

```console runnable
$ grep -cE '^[a-z]' cf/postgresql.conf
14
```

Those fourteen are worth comparing against the packaged twenty six. There is no port, no socket directory, no TLS and no `cluster_name`, because every one of those is a decision the packaging made rather than something `initdb` needs. What is here is the locale, which was fixed when the cluster was created, and the four or five sizes `initdb` probed the machine for.

```console runnable
$ grep -nE '^[a-z]' cf/postgresql.conf
65:max_connections = 100			# (change requires restart)
132:shared_buffers = 128MB			# min 128kB
155:dynamic_shared_memory_type = posix	# the default is usually the first option
271:max_wal_size = 1GB
272:min_wal_size = 80MB
645:log_timezone = 'Etc/UTC'
687:autovacuum_worker_slots = 16		# autovacuum worker slots to allocate
781:datestyle = 'iso, mdy'
783:timezone = 'Etc/UTC'
797:lc_messages = C				# locale for system error message
799:lc_monetary = C				# locale for monetary formatting
800:lc_numeric = C				# locale for number formatting
801:lc_time = C				# locale for time formatting
807:default_text_search_config = 'pg_catalog.english'
```

Starting it with two options on the command line sets a third thing that is neither file.

```console runnable
$ pg_ctl -D cf -l cf.log -o "-p 5495 -k /home/learner/lab/cf-lab -c work_mem=12MB" start
waiting for server to start.... done
server started
```

Every psql in the rest of the lesson talks to this cluster, which three environment variables arrange once and for all. They are read by the client library rather than by psql, so they work for every program on the machine that links against it.

```console runnable
$ export PGHOST=/home/learner/lab/cf-lab PGPORT=5495 PGDATABASE=postgres
```

Now the question the lesson is about. Of the three hundred and ninety nine parameters, which ones are not at their default, and where did each value come from?

```console runnable
$ psql -c "select name, setting, source, sourceline from pg_settings where source not in ('default','override') order by source, name"
            name            |         setting          |       source       | sourceline 
----------------------------+--------------------------+--------------------+------------
 application_name           | psql                     | client             |           
 port                       | 5495                     | command line       |           
 unix_socket_directories    | /home/learner/lab/cf-lab | command line       |           
 work_mem                   | 12288                    | command line       |           
 DateStyle                  | ISO, MDY                 | configuration file |        781
 TimeZone                   | Etc/UTC                  | configuration file |        783
 autovacuum_worker_slots    | 16                       | configuration file |        687
 default_text_search_config | pg_catalog.english       | configuration file |        807
 dynamic_shared_memory_type | posix                    | configuration file |        155
 lc_messages                | C                        | configuration file |        797
 lc_monetary                | C                        | configuration file |        799
 lc_numeric                 | C                        | configuration file |        800
 lc_time                    | C                        | configuration file |        801
 log_timezone               | Etc/UTC                  | configuration file |        645
 max_connections            | 100                      | configuration file |         65
 max_wal_size               | 1024                     | configuration file |        271
 min_wal_size               | 80                       | configuration file |        272
 shared_buffers             | 16384                    | configuration file |        132
(18 rows)
```

Three sources appear. The fourteen lines of the file say `configuration file` and carry a line number. The three options on the command line say `command line` and have no line number, because there is no file to point at. And `application_name` says `client`, because psql sent it in the startup packet.

The row for one parameter has more to say than the source.

```console runnable
$ psql -c "select name, setting, unit, boot_val, reset_val, source from pg_settings where name = 'work_mem'"
   name   | setting | unit | boot_val | reset_val |    source    
----------+---------+------+----------+-----------+--------------
 work_mem | 12288   | kB   | 4096     | 12288     | command line
(1 row)
```

`setting` is the current value in the parameter's own unit, which for `work_mem` is kilobytes, so twelve thousand two hundred and eighty eight is twelve megabytes. `boot_val` is the value compiled into the binary, four megabytes. `reset_val` is what `reset work_mem` would go back to in this session, which is the twelve megabytes from the command line rather than the four from the binary. The distinction between those last two is the one people get wrong.

psql will do the unit arithmetic for you.

```console runnable
$ psql -c "\dconfig work_mem"
List of configuration parameters
 Parameter | Value 
-----------+-------
 work_mem  | 12MB
(1 row)
```

## A directory of files instead of one file

Two settings go into a file of their own in a directory beside the configuration file.

```console runnable
$ printf "statement_timeout = 15s\nwork_mem = 7MB\n" > cf/conf.d/10-tune.conf
```

The directory is not read until something says to read it, which is one line appended to `postgresql.conf`.

```console runnable
$ printf "include_dir = 'conf.d'\n" >> cf/postgresql.conf
```

A reload is one signal. The idiom used throughout this lesson counts the lines in the log first, signals, waits for the log to grow, gives the server a moment to finish writing the rest and then prints only the new lines with the timestamp and process id trimmed off. All of that is because `pg_ctl reload` returns the moment the signal is delivered, so a log tail taken immediately afterwards shows the previous reload and one taken a moment later can catch half of this one.

```console runnable
$ N=$(wc -l < cf.log); pg_ctl -D cf reload; until [ "$(wc -l < cf.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) cf.log | sed -E 's/^[^]]+\] //'
server signaled
LOG:  received SIGHUP, reloading configuration files
LOG:  parameter "statement_timeout" changed to "15s"
```

Two settings went into that file and the log mentions one of them. That is the first thing to understand about reloads. The server logs a line for every parameter whose value actually moved, and says nothing whatever about a parameter it read and then did not use.

```console runnable
$ psql -c "select name, setting, source, sourcefile, sourceline from pg_settings where name in ('work_mem','statement_timeout') order by name"
       name        | setting |       source       |                   sourcefile                    | sourceline 
-------------------+---------+--------------------+-------------------------------------------------+------------
 statement_timeout | 15000   | configuration file | /home/learner/lab/cf-lab/cf/conf.d/10-tune.conf |          1
 work_mem          | 12288   | command line       |                                                 |           
(2 rows)
```

`statement_timeout` came from the included file and `pg_settings` names the file and the line. `work_mem` is still twelve megabytes from the command line, because the seven megabytes in the file lost. The command line beats both files, every time, and this is the first of the five identical looking failures. The line is in the file, the file was read, the value is not in effect, and nothing anywhere logged a complaint.

The catalogue that proves it is the other one.

```console runnable
$ psql -c "select sourcefile, sourceline, seqno, name, setting, applied from pg_file_settings order by seqno desc limit 4"
                   sourcefile                    | sourceline | seqno |            name            |      setting       | applied 
-------------------------------------------------+------------+-------+----------------------------+--------------------+---------
 /home/learner/lab/cf-lab/cf/conf.d/10-tune.conf |          2 |    16 | work_mem                   | 7MB                | t
 /home/learner/lab/cf-lab/cf/conf.d/10-tune.conf |          1 |    15 | statement_timeout          | 15s                | t
 /home/learner/lab/cf-lab/cf/postgresql.conf     |        807 |    14 | default_text_search_config | pg_catalog.english | t
 /home/learner/lab/cf-lab/cf/postgresql.conf     |        801 |    13 | lc_time                    | C                  | t
(4 rows)
```

`pg_file_settings` has a row for the line that lost, with `applied` reading false. One query answers the question of why a setting that is written in a file is not in effect, and it answers it for every file at once, which is why it is the first thing to run and not the last.

## Where alter system writes

The other way to change a setting is a SQL command, which is the only way on a managed service and the only way from a client that has no shell on the machine.

```console runnable
$ psql -c "alter system set work_mem = '20MB'"
ALTER SYSTEM
```

It writes a file. The file is the one in the data directory, the comment at the top is its whole specification, and the value arrives quoted whatever it was typed as.

```console runnable
$ cat cf/postgresql.auto.conf
# Do not edit this file manually!
# It will be overwritten by the ALTER SYSTEM command.
work_mem = '20MB'
```

A reload after it logs nothing at all, because `work_mem` is still twelve megabytes from the command line.

```console runnable
$ N=$(wc -l < cf.log); pg_ctl -D cf reload; until [ "$(wc -l < cf.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) cf.log | sed -E 's/^[^]]+\] //'
server signaled
LOG:  received SIGHUP, reloading configuration files
```

```console runnable
$ psql -c "select name, setting, source from pg_settings where name = 'work_mem'"
   name   | setting |    source    
----------+---------+--------------
 work_mem | 12288   | command line
(1 row)
```

So the second catalogue has three rows for one parameter now, two of them unapplied, and the winner is the one with the highest sequence number among those the server could use.

```console runnable
$ psql -c "select sourcefile, sourceline, seqno, name, setting, applied from pg_file_settings where name = 'work_mem' order by seqno"
                    sourcefile                    | sourceline | seqno |   name   | setting | applied 
--------------------------------------------------+------------+-------+----------+---------+---------
 /home/learner/lab/cf-lab/cf/conf.d/10-tune.conf  |          2 |    16 | work_mem | 7MB     | f
 /home/learner/lab/cf-lab/cf/postgresql.auto.conf |          3 |    17 | work_mem | 20MB    | t
(2 rows)
```

Sequence number is the order the server read the lines. The include directory was read where the `include_dir` line sat, which is near the end of `postgresql.conf`, and `postgresql.auto.conf` is read after the whole of `postgresql.conf` whatever is in it. Later wins, so the file written by `alter system` beats everything in the configuration file and everything it includes. That is deliberate. It is also the reason a hand edited `postgresql.conf` sometimes appears to be ignored on a cluster somebody ran `alter system` on a year ago.

What beats `postgresql.auto.conf` is the command line, and the way to prove it is to take the command line away.

```console runnable
$ pg_ctl -D cf -l cf.log -o "-p 5495 -k /home/learner/lab/cf-lab" -m fast restart
waiting for server to shut down.... done
server stopped
waiting for server to start.... done
server started
```

```console runnable
$ psql -c "select name, setting, source, sourcefile, sourceline from pg_settings where name = 'work_mem'"
   name   | setting |       source       |                    sourcefile                    | sourceline 
----------+---------+--------------------+--------------------------------------------------+------------
 work_mem | 20480   | configuration file | /home/learner/lab/cf-lab/cf/postgresql.auto.conf |          3
(1 row)
```

Twenty megabytes now, from the file `alter system` wrote, at line three. The same cluster, the same files, one option removed from the command that started it.

## The three include forms

A second file, outside the directory, pulled in by name.

```console runnable
$ printf "log_min_duration_statement = 250ms\n" > cf/extra.conf
```

```console runnable
$ printf "include = 'extra.conf'\n" >> cf/postgresql.conf
```

```console runnable
$ N=$(wc -l < cf.log); pg_ctl -D cf reload; until [ "$(wc -l < cf.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) cf.log | sed -E 's/^[^]]+\] //'
server signaled
LOG:  received SIGHUP, reloading configuration files
LOG:  parameter "log_min_duration_statement" changed to "250ms"
```

The log named the setting it changed, and `pg_file_settings` now shows three files in read order.

```console runnable
$ psql -c "select sourcefile, sourceline, name, setting from pg_file_settings order by seqno desc limit 3"
                    sourcefile                    | sourceline |            name            | setting 
--------------------------------------------------+------------+----------------------------+---------
 /home/learner/lab/cf-lab/cf/postgresql.auto.conf |          3 | work_mem                   | 20MB
 /home/learner/lab/cf-lab/cf/extra.conf           |          1 | log_min_duration_statement | 250ms
 /home/learner/lab/cf-lab/cf/conf.d/10-tune.conf  |          2 | work_mem                   | 7MB
(3 rows)
```

Point that include at a file that does not exist and the reload fails. Not the line, the reload.

```console runnable
$ sed -i "s|^include = 'extra.conf'\$|include = 'gone.conf'|" cf/postgresql.conf
```

```console runnable
$ N=$(wc -l < cf.log); pg_ctl -D cf reload; until [ "$(wc -l < cf.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) cf.log | sed -E 's/^[^]]+\] //'
server signaled
LOG:  received SIGHUP, reloading configuration files
LOG:  could not open configuration file "/home/learner/lab/cf-lab/cf/gone.conf": No such file or directory
LOG:  configuration file "/home/learner/lab/cf-lab/cf/postgresql.conf" contains errors; no changes were applied
```

Two things happened there. The server could not open the file, and then it threw the whole reload away. The second line is the one that matters. A configuration file with an error in it is not partly applied. Every setting in every file stays at the value it had, so a typo in one included file leaves a server running a configuration that no file on disk describes any more.

The two settings from before the broken line are proof.

```console runnable
$ psql -tAq -c "select current_setting('statement_timeout'), current_setting('log_min_duration_statement')"
15s|250ms
```

Both unchanged, and the server is now running a configuration that disagrees with its own files until somebody fixes the include and reloads again.

```console runnable
$ sed -i "s|^include = 'gone.conf'\$|include = 'extra.conf'|" cf/postgresql.conf
```

The second form exists for exactly this situation.

```console runnable
$ printf "include_if_exists = 'maybe.conf'\n" >> cf/postgresql.conf
```

```console runnable
$ N=$(wc -l < cf.log); pg_ctl -D cf reload; until [ "$(wc -l < cf.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) cf.log | sed -E 's/^[^]]+\] //' | grep -m1 'skipping missing'
server signaled
LOG:  skipping missing configuration file "/home/learner/lab/cf-lab/cf/maybe.conf"
```

`include_if_exists` logs a line and carries on. That line is logged by the postmaster at the reload and then by every backend that starts afterwards, which on a busy server is a lot of identical lines, so this form is for a file that is genuinely optional rather than a way to be relaxed about a file that should be there.

Creating it makes the line go away and the setting arrive.

```console runnable
$ printf "lock_timeout = 3s\n" > cf/maybe.conf
```

```console runnable
$ N=$(wc -l < cf.log); pg_ctl -D cf reload; until [ "$(wc -l < cf.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) cf.log | sed -E 's/^[^]]+\] //' | grep -v 'skipping missing'
server signaled
LOG:  received SIGHUP, reloading configuration files
LOG:  parameter "lock_timeout" changed to "3s"
```

The three directives are now the last three lines of the file, which is where they belong. Anything after an include is read after the included file and therefore wins over it, so an include in the middle of a file is a trap for whoever edits the file next.

```console runnable
$ tail -3 cf/postgresql.conf
include_dir = 'conf.d'
include = 'extra.conf'
include_if_exists = 'maybe.conf'
```

```console runnable
$ psql -tAq -c "select current_setting('lock_timeout')"
3s
```

## Four ways to write a line that does not work

The first is a quote that is never closed.

```console runnable
$ printf "work_mem = '7MB\n" > cf/conf.d/20-bad.conf
```

```console runnable
$ N=$(wc -l < cf.log); pg_ctl -D cf reload; until [ "$(wc -l < cf.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) cf.log | sed -E 's/^[^]]+\] //' | grep -v 'skipping missing'
server signaled
LOG:  received SIGHUP, reloading configuration files
LOG:  syntax error in file "/home/learner/lab/cf-lab/cf/conf.d/20-bad.conf" line 1, near token "'"
LOG:  configuration file "/home/learner/lab/cf-lab/cf/postgresql.conf" contains errors; no changes were applied
```

A syntax error names the file and the line and shows the token it stopped at, and then nothing is applied, as before. This is a real parse error, and it is the only one of the four that is always obvious.

The second is a misspelled parameter name.

```console runnable
$ printf "wrok_mem = 7MB\n" > cf/conf.d/20-bad.conf
```

```console runnable
$ N=$(wc -l < cf.log); pg_ctl -D cf reload; until [ "$(wc -l < cf.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) cf.log | sed -E 's/^[^]]+\] //' | grep -v 'skipping missing'
server signaled
LOG:  received SIGHUP, reloading configuration files
LOG:  unrecognized configuration parameter "wrok_mem" in file "/home/learner/lab/cf-lab/cf/conf.d/20-bad.conf" line 1
LOG:  configuration file "/home/learner/lab/cf-lab/cf/conf.d/20-bad.conf" contains errors; no changes were applied
```

An unrecognised parameter is also fatal to the whole reload, and the message says which file and which line. Note which file the second line names. For the syntax error it was `postgresql.conf`, the file at the top of the chain, and for the unknown name it is the included file itself. The pair is worth remembering because somebody looking only at the top file after a syntax error will find nothing wrong with it.

The third is the one nobody believes.

```console runnable
$ printf "work_mem 7MB\n" > cf/conf.d/20-bad.conf
```

```console runnable
$ N=$(wc -l < cf.log); pg_ctl -D cf reload; until [ "$(wc -l < cf.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) cf.log | sed -E 's/^[^]]+\] //' | grep -v 'skipping missing'
server signaled
LOG:  received SIGHUP, reloading configuration files
```

No equals sign, no error, and no complaint of any kind. The equals sign is optional in this file format. A line of a name, whitespace and a value is a perfectly good setting, which means the thing you were sure was the typo is not the typo.

```console runnable
$ psql -c "select sourcefile, sourceline, name, setting, applied from pg_file_settings where name = 'work_mem' order by seqno"
                    sourcefile                    | sourceline |   name   | setting | applied 
--------------------------------------------------+------------+----------+---------+---------
 /home/learner/lab/cf-lab/cf/conf.d/10-tune.conf  |          2 | work_mem | 7MB     | f
 /home/learner/lab/cf-lab/cf/conf.d/20-bad.conf   |          1 | work_mem | 7MB     | f
 /home/learner/lab/cf-lab/cf/postgresql.auto.conf |          3 | work_mem | 20MB    | t
(3 rows)
```

The fourth is a value the parameter cannot take, and it is only sometimes an error.

```console runnable
$ printf "work_mem = 7ZB\n" > cf/conf.d/20-bad.conf
```

```console runnable
$ N=$(wc -l < cf.log); pg_ctl -D cf reload; until [ "$(wc -l < cf.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) cf.log | sed -E 's/^[^]]+\] //' | grep -v 'skipping missing'
server signaled
LOG:  received SIGHUP, reloading configuration files
```

```console runnable
$ psql -c "select sourcefile, sourceline, name, setting, error from pg_file_settings where error is not null"
 sourcefile | sourceline | name | setting | error 
------------+------------+------+---------+-------
(0 rows)
```

Nothing. A value of seven zettabytes for `work_mem`, no log line, no error, and an empty error column in the catalogue. The reason is the row above it. `postgresql.auto.conf` still sets `work_mem`, so the line in the include directory never wins, and a line that never wins is never validated. A bad value sitting in a file can therefore wait for months and then take the server down on the day somebody removes the line that was overriding it.

```console runnable
$ psql -tAq -c "select current_setting('work_mem'), current_setting('lock_timeout')"
20MB|3s
```

The same bad value in a parameter nothing else sets behaves completely differently.

```console runnable
$ printf "temp_buffers = 7ZB\n" > cf/conf.d/20-bad.conf
```

```console runnable
$ N=$(wc -l < cf.log); pg_ctl -D cf reload; until [ "$(wc -l < cf.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) cf.log | sed -E 's/^[^]]+\] //' | grep -v 'skipping missing'
server signaled
LOG:  received SIGHUP, reloading configuration files
LOG:  invalid value for parameter "temp_buffers": "7ZB"
HINT:  Valid units for this parameter are "B", "kB", "MB", "GB", and "TB".
LOG:  configuration file "/home/learner/lab/cf-lab/cf/conf.d/20-bad.conf" contains errors; unaffected changes were applied
```

```console runnable
$ psql -c "select sourcefile, sourceline, name, setting, error from pg_file_settings where error is not null"
                   sourcefile                   | sourceline |     name     | setting |            error             
------------------------------------------------+------------+--------------+---------+------------------------------
 /home/learner/lab/cf-lab/cf/conf.d/20-bad.conf |          1 | temp_buffers | 7ZB     | setting could not be applied
(1 row)
```

Three lines of log and a populated error column. The first names the parameter and the value, the second is a hint listing the units this parameter accepts, and the third is the one to read carefully. Unaffected changes were applied, which is not the same thing as no changes were applied. A value error in one line does not throw the reload away. Everything else in every file still took effect, and only this parameter kept its old value.

```console runnable
$ psql -tAq -c "select current_setting('temp_buffers'), current_setting('lock_timeout')"
8MB|3s
```

Eight megabytes, the default, and `lock_timeout` is still three seconds from the optional file, which is the proof that the rest of the reload went through.

Removing the file puts the cluster back to a configuration that every line of parses, and `pg_reload_conf` is the SQL spelling of the same signal, available to any superuser with a connection and no shell.

```console runnable
$ rm cf/conf.d/20-bad.conf
```

```console runnable
$ psql -tAq -c "select pg_reload_conf()"
t
```

## The settings a reload cannot apply

Sixty nine of the three hundred and ninety nine parameters are fixed at startup. Writing one of them is allowed, reloading is allowed, and nothing happens.

```console runnable
$ psql -c "alter system set shared_buffers = '200MB'"
ALTER SYSTEM
```

```console runnable
$ N=$(wc -l < cf.log); pg_ctl -D cf reload; until [ "$(wc -l < cf.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) cf.log | sed -E 's/^[^]]+\] //' | grep -v 'skipping missing'
server signaled
LOG:  received SIGHUP, reloading configuration files
LOG:  parameter "shared_buffers" cannot be changed without restarting the server
LOG:  configuration file "/home/learner/lab/cf-lab/cf/postgresql.auto.conf" contains errors; unaffected changes were applied
```

The log says the parameter cannot be changed without restarting the server, and then it says the file contains errors and unaffected changes were applied, which is the same pair of lines a bad value produced. The server is not being unhelpful. From its point of view a line it cannot act on is a line it cannot act on, whatever the reason.

The catalogue has a column for exactly this.

```console runnable
$ psql -c "select name, setting, pending_restart from pg_settings where pending_restart"
      name      | setting | pending_restart 
----------------+---------+-----------------
 shared_buffers | 16384   | t
(1 row)
```

`pending_restart` is true for any parameter whose value in the files differs from the value the running server is using because the change needs a restart. It is the single most useful column in `pg_settings` for anybody who has to say whether a maintenance window is still needed, and a query for it is the last step of every configuration change.

```console runnable
$ pg_ctl -D cf -l cf.log -o "-p 5495 -k /home/learner/lab/cf-lab" -m fast restart
waiting for server to shut down.... done
server stopped
waiting for server to start.... done
server started
```

```console runnable
$ psql -c "select name, setting, source, pending_restart from pg_settings where name = 'shared_buffers'"
      name      | setting |       source       | pending_restart 
----------------+---------+--------------------+-----------------
 shared_buffers | 25600   | configuration file | f
(1 row)
```

Twenty five thousand six hundred blocks of eight kilobytes is two hundred megabytes, the source is the file, and `pending_restart` has gone back to false. The shape of the job is therefore always the same. Write the value, reload, read `pending_restart`, and schedule a restart if and only if it came back true.

Undoing an `alter system` is a command of its own, and it empties the file rather than commenting lines out.

```console runnable
$ psql -c "alter system reset all"
ALTER SYSTEM
```

```console runnable
$ cat cf/postgresql.auto.conf
# Do not edit this file manually!
# It will be overwritten by the ALTER SYSTEM command.
```

```console runnable
$ pg_ctl -D cf -l cf.log -o "-p 5495 -k /home/learner/lab/cf-lab" -m fast restart
waiting for server to shut down.... done
server stopped
waiting for server to start.... done
server started
```

```console runnable
$ psql -c "select name, setting, source from pg_settings where name in ('work_mem','shared_buffers') order by name"
      name      | setting |       source       
----------------+---------+--------------------
 shared_buffers | 16384   | configuration file
 work_mem       | 7168    | configuration file
(2 rows)
```

Both back to the files. `work_mem` is seven megabytes from the include directory, which is where it would have been all along if the command line and `alter system` had not been in the way, and `shared_buffers` is sixteen thousand three hundred and eighty four blocks, which is the hundred and twenty eight megabytes `initdb` wrote.

## Contexts, and who is allowed to set what

Seven words cover the whole of when and by whom a parameter may be changed, and one query gives one example of each.

```console runnable
$ psql -c "select name, context, setting from pg_settings where name in ('shared_buffers','archive_timeout','log_statement','work_mem','block_size','session_preload_libraries','ignore_system_indexes') order by context, name"
           name            |  context   | setting 
---------------------------+------------+---------
 ignore_system_indexes     | backend    | off
 block_size                | internal   | 8192
 shared_buffers            | postmaster | 16384
 archive_timeout           | sighup     | 0
 log_statement             | superuser  | none
 session_preload_libraries | superuser  | 
 work_mem                  | user       | 7168
(7 rows)
```

`internal` is a value that was decided when the binaries were compiled and is reported for information only. `postmaster` needs a restart. `sighup` can be changed in a file and reloaded, but not in a session, ever. `superuser` can be set in a session by a superuser. `user` can be set in a session by anybody. `backend` and `superuser-backend` can only be set at connection time, which is what a startup packet parameter or a connection string option is for.

The two refusals that go with them are worth seeing side by side.

```console runnable
$ psql -c "set shared_buffers = '64MB'"; echo "exit $?"
ERROR:  parameter "shared_buffers" cannot be changed without restarting the server
exit 1
```

```console runnable
$ psql -c "set archive_timeout = '60'"; echo "exit $?"
ERROR:  parameter "archive_timeout" cannot be changed now
exit 1
```

Different messages for different reasons. A `postmaster` parameter cannot be changed without restarting, which is a statement about the server. A `sighup` parameter cannot be changed now, which is a statement about the session. Neither of them is about permissions.

Permissions are the other axis, and they need a second role.

```console runnable
$ psql -c "create role app_user login password 'labpass'"
CREATE ROLE
```

```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -U app_user -c "set work_mem = '9MB'" postgres
SET
```

A `user` context parameter can be set by anybody in their own session, which is the whole point of it. Nothing about `work_mem` can hurt another connection, so no privilege is involved.

```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -U app_user -c "set log_statement = 'all'" postgres; echo "exit $?"
ERROR:  permission denied to set parameter "log_statement"
exit 1
```

A `superuser` context parameter is refused by name, because `log_statement` changes what the server writes into a file that the role cannot read.

Since version fifteen that refusal has a way round it that is not making somebody a superuser, which is where parameters meet the privilege system described in [[roles-and-security]].

```console runnable
$ psql -c "grant set on parameter log_statement to app_user"
GRANT
```

```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -U app_user -c "set log_statement = 'all'" postgres
SET
```

The grant is per parameter, and the catalogue of them is tiny and worth knowing about, because a parameter with a row in it has had its permissions changed from the default on this cluster and that is exactly the sort of thing that is invisible otherwise.

```console runnable
$ psql -c "select parname, pg_get_userbyid(grantee) as grantee, privilege_type from pg_parameter_acl, aclexplode(paracl)"
    parname    | grantee  | privilege_type 
---------------+----------+----------------
 log_statement | learner  | SET
 log_statement | learner  | ALTER SYSTEM
 log_statement | app_user | SET
(3 rows)
```

Granting to one role made the owner's own two privileges explicit, which is how access control lists work everywhere in Postgres. `SET` is the privilege to set it in a session and `ALTER SYSTEM` is the privilege to write it into the file.

## Per database, per role, per session

Four more places hold values, and none of them is a file. They live in the catalogue, they are set with `alter`, and they are the reason a parameter can have a different value for one application without any file on the machine mentioning it.

```console runnable
$ psql -q -c "create database app"
```

```console runnable
$ psql -q -c "alter database app set work_mem = '30MB'"
```

```console runnable
$ psql -q -c "alter role app_user set work_mem = '40MB'"
```

```console runnable
$ psql -q -c "alter role app_user in database app set work_mem = '50MB'"
```

Three rows in one catalogue table, keyed by database and role, where a zero means any.

```console runnable
$ psql -c "select setdatabase, setrole, setconfig from pg_db_role_setting order by setdatabase, setrole"
 setdatabase | setrole |    setconfig    
-------------+---------+-----------------
           0 |   16384 | {work_mem=40MB}
       16386 |       0 | {work_mem=30MB}
       16386 |   16384 | {work_mem=50MB}
(3 rows)
```

The oids are not much use to read, so the same rows with names.

```console runnable
$ psql -c "select d.datname, r.rolname, s.setconfig from pg_db_role_setting s left join pg_database d on d.oid = s.setdatabase left join pg_roles r on r.oid = s.setrole"
 datname | rolname  |    setconfig    
---------+----------+-----------------
 app     |          | {work_mem=30MB}
         | app_user | {work_mem=40MB}
 app     | app_user | {work_mem=50MB}
(3 rows)
```

Now the values, in order. A connection to the database as the cluster owner picks up the database setting.

```console runnable
$ psql -tAq -c "select current_setting('work_mem')" app
30MB
```

The same database is not involved for a connection as `app_user` to another database, which gets the role setting.

```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -U app_user -tAq -c "select current_setting('work_mem')" postgres
40MB
```

And the combination of that role in that database beats both.

```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -U app_user -tAq -c "select current_setting('work_mem')" app
50MB
```

Fifty megabytes, because the most specific row wins. The precedence inside the catalogue is database, then role, then role in database, and all three of them beat every file on disk.

A session can still override all of it.

```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -U app_user -tAq -c "set work_mem = '60MB'; select current_setting('work_mem')" app
60MB
```

And a transaction can override the session for the length of itself.

```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -U app_user -tAq -c "begin; set local work_mem = '70MB'; select current_setting('work_mem'); commit; select current_setting('work_mem')" app
70MB
50MB
```

Seventy megabytes inside the transaction and fifty back afterwards, which is `set local` doing what it promises. It is the right way to raise `work_mem` for one heavy statement, because a forgotten `set local` cannot escape its transaction.

The function spelling takes a boolean for the same choice, with false meaning the session and true meaning the transaction.

```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -U app_user -tAq -c "select set_config('work_mem', '80MB', false); select current_setting('work_mem'); reset work_mem; select current_setting('work_mem')" app
80MB
80MB
50MB
```

Eighty megabytes twice and then fifty, because `reset` goes back to the value this session started with, which is `reset_val`, which is the row from the catalogue rather than anything in a file.

Removing the most specific row is the same command with `reset`.

```console runnable
$ psql -q -c "alter role app_user in database app reset work_mem"
```

```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -U app_user -tAq -c "select current_setting('work_mem')" app
40MB
```

Forty megabytes, the role setting, which was there all along underneath. The full order of precedence, lowest to highest, is the compiled in default, `postgresql.conf` and everything it includes in read order, `postgresql.auto.conf`, the command line the server was started with, the database setting, the role setting, the role in database setting, the connection string, the session, and the transaction. Ten places, and `pg_settings.source` names which of them won for every one of the three hundred and ninety nine.

## Values, units and the words that mean on

A parameter has a type, and the two columns next to it say what it will accept.

```console runnable
$ psql -c "select name, setting, unit, vartype, min_val, max_val from pg_settings where name in ('work_mem','max_connections','checkpoint_completion_target','log_statement','ssl') order by name"
             name             | setting | unit | vartype | min_val |  max_val   
------------------------------+---------+------+---------+---------+------------
 checkpoint_completion_target | 0.9     |      | real    | 0       | 1
 log_statement                | none    |      | enum    |         | 
 max_connections              | 100     |      | integer | 1       | 262143
 ssl                          | off     |      | bool    |         | 
 work_mem                     | 7168    | kB   | integer | 64      | 2147483647
(5 rows)
```

Five types exist. Integer and real take a number and sometimes a unit. Boolean takes any of a list of words. Enum takes one of a fixed set. String takes anything, which is why a string parameter with a list in it needs care.

A memory or time value may be written with a unit and the server converts it.

```console runnable
$ psql -tAq -c "set work_mem = '0.5GB'; select current_setting('work_mem')"
512MB
```

Half a gigabyte is accepted and reported as five hundred and twelve megabytes. The arithmetic is done at the point the value is set, which is why `pg_settings.setting` is always in the parameter's own unit and never in the one you typed.

A unit it does not know is an error with the list in the hint.

```console runnable
$ psql -c "set work_mem = '7ZB'"; echo "exit $?"
ERROR:  invalid value for parameter "work_mem": "7ZB"
HINT:  Valid units for this parameter are "B", "kB", "MB", "GB", and "TB".
exit 1
```

An enum is the same shape of error with a different list.

```console runnable
$ psql -c "set log_statement = 'maybe'"; echo "exit $?"
ERROR:  invalid value for parameter "log_statement": "maybe"
HINT:  Available values: none, ddl, mod, all.
exit 1
```

That hint is the fastest documentation there is for an enum parameter. There is no need to look up what `log_statement` accepts when the error prints all four values.

A boolean accepts rather a lot of spellings.

```console runnable
$ psql -tAq -c "set track_counts = 1; select current_setting('track_counts'); set track_counts = yes; select current_setting('track_counts')"
on
on
```

A one and the word yes both arrive as on, as do true, t, y and the word on itself. The reverse set is zero, no, false, f, n and off. This is worth knowing because a configuration file written by a tool that emits JSON style booleans works, and so does one written by a shell script that emits ones and zeroes.

A list parameter is the one to be careful with.

```console runnable
$ psql -tAq -c "show search_path"
"$user", public
```

```console runnable
$ psql -tAq -c "set search_path = app, \"My Schema\", public; select current_setting('search_path')"
app, "My Schema", public
```

The double quotes survived, because a schema name with a space in it has to be quoted and the parameter is a list of identifiers rather than a single string. The rule for writing a list into a configuration file is that the whole list goes inside single quotes and any element that needs quoting gets double quotes inside them.

Reading a parameter that does not exist is an error, and there is a second argument that turns it into a null.

```console runnable
$ psql -tAq -c "select current_setting('nope.nope', true) is null as missing_is_null"
t
```

```console runnable
$ psql -c "select current_setting('nope.nope')"; echo "exit $?"
ERROR:  unrecognized configuration parameter "nope.nope"
exit 1
```

That second argument is what makes `current_setting` safe to call from a function that should not fail on an old server where the parameter has a different name.

## Settings of your own

A parameter with a dot in its name does not have to exist. The server accepts any name of the form prefix dot name and keeps it as a string, which is how an application stores its own values where every connection can read them.

```console runnable
$ printf "my.region = 'eu-west'\nmy.tier = '2'\n" >> cf/extra.conf
```

```console runnable
$ psql -tAq -c "select pg_reload_conf()"
t
```

```console runnable
$ psql -tAq -c "show my.region"
eu-west
```

They are strings and nothing but strings, so arithmetic needs a cast.

```console runnable
$ psql -tAq -c "select current_setting('my.region'), current_setting('my.tier')::int + 1"
eu-west|3
```

The surprise is that they are not in the catalogue.

```console runnable
$ psql -c "select count(*) as rows_for_my_star from pg_settings where name like 'my.%'"
 rows_for_my_star 
------------------
                0
(1 row)
```

```console runnable
$ psql -tAq -c "set my.extra = 'x'; select current_setting('my.extra'); select count(*) from pg_settings where name like 'my.%'"
x
0
```

Zero rows both times, before and after setting one in the session, although `show` and `current_setting` both answer. A custom parameter with no extension behind it is a placeholder, and placeholders are deliberately hidden from `pg_settings` and from `show all` so that they do not clutter the list. This is the fifth of the identical looking failures. The parameter is set, the value is readable, and a script that looks for it in `pg_settings` reports that it does not exist.

The way to find them is to read the files, and for a session value there is no way at all except to know the name. An extension that registers its prefix properly does get rows, which is why `pg_stat_statements.track` is in `pg_settings` and `my.region` is not.

## Taking alter system away

One parameter decides whether `alter system` works, and it is the one parameter `alter system` cannot touch.

```console runnable
$ psql -c "select name, setting, context from pg_settings where name = 'allow_alter_system'"
        name        | setting | context 
--------------------+---------+---------
 allow_alter_system | on      | sighup
(1 row)
```

```console runnable
$ psql -c "alter system set allow_alter_system = off"; echo "exit $?"
ERROR:  parameter "allow_alter_system" cannot be changed
exit 1
```

The refusal is flat. A parameter whose whole purpose is to stop configuration being written from a session would be worth nothing if it could be turned off from a session.

Written into a file it does what it says.

```console runnable
$ printf "allow_alter_system = off\n" > cf/conf.d/30-lock.conf
```

```console runnable
$ psql -tAq -c "select pg_reload_conf()"
t
```

```console runnable
$ psql -c "alter system set work_mem = '1MB'"; echo "exit $?"
ERROR:  ALTER SYSTEM is not allowed in this environment
exit 1
```

That message is for the benefit of a tool rather than a person. The reason to turn this off is that something else owns the configuration, a configuration management system or an operator in a container, and an `alter system` from a client would be silently overwritten the next time that something ran. The error tells the client to stop trying.

Taking the line out and reloading logs the change in the other direction.

```console runnable
$ rm cf/conf.d/30-lock.conf
```

```console runnable
$ N=$(wc -l < cf.log); pg_ctl -D cf reload; until [ "$(wc -l < cf.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) cf.log | sed -E 's/^[^]]+\] //' | grep -v 'skipping missing'
server signaled
LOG:  received SIGHUP, reloading configuration files
LOG:  parameter "allow_alter_system" removed from configuration file, reset to default
```

A parameter removed from a configuration file is logged as reset to default, in those words, which is the line to grep for after an edit that deleted a line rather than changing one. Nothing else is logged, because by this point the running server and its files agree about everything else.

## The same job in MySQL

MySQL reads option files too, and the first difference is that there is a tree of them rather than one file with includes.

```console runnable
$ ls -A /etc/mysql
conf.d
debian-start
debian.cnf
my.cnf
my.cnf.fallback
mysql.cnf
mysql.conf.d
```

```console runnable
$ ls -A /etc/mysql/mysql.conf.d /etc/mysql/conf.d
/etc/mysql/conf.d:
mysql.cnf
mysqldump.cnf
sandbox.cnf

/etc/mysql/mysql.conf.d:
mysql.cnf
mysqld.cnf
```

The top file is two lines, and neither of them is a setting.

```console runnable
$ grep -vE '^[[:space:]]*#|^[[:space:]]*$' /etc/mysql/my.cnf
!includedir /etc/mysql/conf.d/
!includedir /etc/mysql/mysql.conf.d/
```

Those two lines are MySQL's include directive, and the leading exclamation mark is part of the syntax rather than a shell artefact. A directory named this way contributes every file in it whose name ends in the right suffix, in alphabetical order, which is the same idea as `include_dir` with the ordering rule written down in a different place.

One of the files in that tree is not readable, and that is on purpose rather than an accident.

```console runnable
$ stat -c '%a %U %n' /etc/mysql/debian.cnf
600 root /etc/mysql/debian.cnf
```

It holds the credentials of the maintenance account the packaging created for the service scripts, which is why it is mode 0600 and owned by root, and why nothing in this course ever reads it.

The file with the settings in it is under the second directory.

```console runnable
$ grep -vE '^[[:space:]]*#|^[[:space:]]*$' /etc/mysql/mysql.conf.d/mysqld.cnf
[mysqld]
user		= mysql
bind-address		= 127.0.0.1
mysqlx-bind-address	= 127.0.0.1
key_buffer_size		= 16M
myisam-recover-options  = BACKUP
log_error = /var/log/mysql/error.log
max_binlog_size   = 100M
```

Eight lines, in sections. The square bracket line is a group name, and a program reads only the groups that belong to it, which means one file can configure the server, the client and the dump tool without them seeing each other's settings. There is no equivalent in Postgres, where each program has its own file or its own environment variables.

A program reads the whole tree in the order it would, and prints it.

```console runnable
$ my_print_defaults mysqld
--innodb_buffer_pool_size=64M
--innodb_redo_log_capacity=32M
--performance_schema=OFF
--user=mysql
--bind-address=127.0.0.1
--mysqlx-bind-address=127.0.0.1
--key_buffer_size=16M
--myisam-recover-options=BACKUP
--log_error=/var/log/mysql/error.log
--max_binlog_size=100M
```

That is the honest answer to what this server was configured with, assembled from four files, and the first three lines are from the sandbox's own file rather than the distribution's. Reading it is a great deal more reliable than reading any one file, and there is no Postgres program that does the same job because `pg_file_settings` does it from inside the server instead.

The server's own view of where each value came from is a table in the performance schema.

```console runnable
$ mysql -e "select variable_name, variable_source, variable_path from performance_schema.variables_info where variable_name in ('datadir','port','socket','log_error','innodb_buffer_pool_size') order by variable_name"
variable_name	variable_source	variable_path
datadir	COMPILED	
innodb_buffer_pool_size	GLOBAL	/etc/mysql/conf.d/sandbox.cnf
log_error	GLOBAL	/etc/mysql/mysql.conf.d/mysqld.cnf
port	COMPILED	
socket	COMPILED	
```

Five variables and three answers. `COMPILED` means the value is the one built into the binary and no file mentions it. `GLOBAL` means a file set it, and the path column names the file. The other values that appear in that column are `DYNAMIC` for a variable changed at runtime, `PERSISTED` for one read from the persisted file at startup, and `COMMAND_LINE` for one passed to the process.

The table has a row for every variable the server has.

```console runnable
$ mysql -NB -e "select count(*) from performance_schema.variables_info"
648
```

Six hundred and forty eight, against three hundred and ninety nine, and the comparison is not quite fair because MySQL counts the session copies of some variables separately. The useful difference is that this table exists at all even though the performance schema is turned off on this server, because it is metadata about variables rather than collected statistics.

Scope in MySQL is a property of the variable and of the statement that sets it.

```console runnable
$ mysql -e "select @@global.sort_buffer_size, @@session.sort_buffer_size"
@@global.sort_buffer_size	@@session.sort_buffer_size
262144	262144
```

```console runnable
$ mysql -e "set session sort_buffer_size = 524288; select @@global.sort_buffer_size, @@session.sort_buffer_size"
@@global.sort_buffer_size	@@session.sort_buffer_size
262144	524288
```

A session value and a global value for one variable, which is exactly `set` versus a value from the file in Postgres, except that the global value here is readable with a prefix rather than needing a second connection.

```console runnable
$ mysql -e "set global sort_buffer_size = 1048576; select @@global.sort_buffer_size"
@@global.sort_buffer_size
1048576
```

`set global` changes the running server and nothing else. It is `alter system` without the file, which means it is lost at the next restart, and the number of production incidents that come from somebody setting a variable globally and never writing it down is not small.

```console runnable
$ mysql -e "select variable_name, variable_source from performance_schema.variables_info where variable_name = 'sort_buffer_size'"
variable_name	variable_source
sort_buffer_size	DYNAMIC
```

The source column now reads `DYNAMIC`, which is how to find every variable somebody changed since the server started.

Since version eight there has been a way to make it stick.

```console runnable
$ mysql -e "set persist sort_buffer_size = 2097152"; sudo cat /var/lib/mysql/mysqld-auto.cnf | sed -E 's/"Timestamp"[ ]*:[ ]*[0-9]+/"Timestamp": <when>/'; echo
{"Version": 2, "mysql_dynamic_variables": {"sort_buffer_size": {"Value": "2097152", "Metadata": {"Host": "localhost", "User": "learner", "Timestamp": <when>}}}}
```

That is MySQL's `postgresql.auto.conf`, and it is JSON rather than lines of settings. It records who set the value and when, which the Postgres file does not, and it is read at startup after the option files, which the Postgres file also is.

```console runnable
$ mysql -e "select variable_name, variable_source from performance_schema.variables_info where variable_name = 'sort_buffer_size'"
variable_name	variable_source
sort_buffer_size	DYNAMIC
```

```console runnable
$ mysql -e "reset persist if exists sort_buffer_size"; sudo stat -c '%s %n' /var/lib/mysql/mysqld-auto.cnf
14 /var/lib/mysql/mysqld-auto.cnf
```

`reset persist` removes the value from the file and leaves the running server alone, which is the opposite of what the name suggests to most people. The file is fourteen bytes afterwards, which is the version header and an empty object.

```console runnable
$ mysql -e "set global sort_buffer_size = 262144; select @@global.sort_buffer_size"
@@global.sort_buffer_size
262144
```

Two refusals finish it, and they are different from each other.

```console runnable
$ mysql -e "set global version = 'x'"; echo "exit $?"
ERROR 1238 (HY000) at line 1: Variable 'version' is a read only variable
exit 1
```

```console runnable
$ mysql -e "set global nope = 1"; echo "exit $?"
ERROR 1193 (HY000) at line 1: Unknown system variable 'nope'
exit 1
```

A read only variable is refused by error one two three eight and an unknown variable by error one one nine three, which is the pair to check when a `set global` fails in a script. Postgres puts both of those cases in one message about an unrecognised configuration parameter, because a read only parameter in Postgres has a context of `internal` and cannot be named in a `set` at all.

## And in SQLite

There is no server, so there is no configuration file and no catalogue. The settings are pragmas, they are issued on a connection, and the only question that matters is whether each one lives in the database file or in the connection.

```console runnable
$ sqlite3 cf.db "create table t (a int)"
```

```console runnable
$ sqlite3 cf.db "pragma page_size; pragma journal_mode; pragma foreign_keys; pragma cache_size; pragma synchronous"
4096
delete
0
-2000
2
```

Five of the common ones. The page size is four kilobytes, the journal mode is the rollback journal rather than the write ahead log, foreign keys are not enforced, the cache is two thousand pages with the negative sign meaning kibibytes rather than pages, and the synchronous setting is full.

Foreign keys are the per connection kind, and the demonstration is two processes.

```console runnable
$ sqlite3 cf.db "pragma foreign_keys = on; pragma foreign_keys"
1
```

```console runnable
$ sqlite3 cf.db "pragma foreign_keys"
0
```

On in the connection that set it and off in the next one, which is why every application that wants foreign keys has to issue that pragma on every connection it opens, and why a library that pools connections has to issue it on each one. There is no file anywhere that can turn it on for good, and this is the single most common cause of a SQLite database with foreign key constraints that are not enforced.

The journal mode is the other kind.

```console runnable
$ sqlite3 cf.db "pragma journal_mode = wal"
wal
```

```console runnable
$ sqlite3 cf.db "pragma journal_mode"
wal
```

Written into the database header, so the next process reads it back without being told. A pragma that returns a value when you set it is usually one that was stored.

The page size is a third case, which is neither.

```console runnable
$ sqlite3 cf.db "pragma page_size = 8192; pragma page_size"
4096
```

```console runnable
$ sqlite3 cf.db "pragma page_size"
4096
```

Setting it on a database that already has a page in it does nothing at all, not even an error, because the page size is fixed at the moment the first page is written. The way to change it is to set it and then rewrite the whole file.

```console runnable
$ sqlite3 cf.db "pragma page_size = 8192; vacuum"
```

```console runnable
$ sqlite3 cf.db "pragma page_size"
4096
```

Eight kilobytes, after a vacuum. The same is true of the auto vacuum mode, and the rule to carry away is that a pragma which changes the file format needs a vacuum behind it.

The compiled in defaults are readable, which is the equivalent of `postgres --describe-config` for the decisions that cannot be changed at all.

```console runnable
$ sqlite3 cf.db "pragma compile_options" | wc -l
59
```

```console runnable
$ sqlite3 cf.db "pragma compile_options" | head -6
ALLOW_ROWID_IN_VIEW
ATOMIC_INTRINSICS=1
COMPILER=gcc-15.2.0
DEFAULT_AUTOVACUUM
DEFAULT_CACHE_SIZE=-2000
DEFAULT_FILE_FORMAT=4
```

Fifty nine of them, including the compiler, the default cache size and the default file format, and this is where to look when a database behaves differently under two builds of the same version.

Putting the journal mode back where it was is the same pragma with the other value, and it is stored in the file in the same way.

```console runnable
$ sqlite3 cf.db "pragma journal_mode = delete"
delete
```

Two more pragmas are worth knowing because they are storage for the application rather than settings for the library.

```console runnable
$ sqlite3 cf.db "pragma user_version = 7; pragma user_version"
7
```

```console runnable
$ sqlite3 cf.db "pragma user_version"
7

[rc 0]
```

`user_version` is a four byte integer in the header that SQLite itself never looks at, and every migration tool for SQLite uses it to record which migration was applied last. It is the closest thing in the file to the custom `my.region` parameter in Postgres, and unlike that one it survives a restart.

## What to remember

A server has three hundred and ninety nine parameters, and the number is a property of the binaries rather than of the cluster.

`postgresql.conf.sample` is the best reference on the machine, because it lists every parameter with its default and a comment, and it is read by nothing.

A packaged `postgresql.conf` is that sample with twenty six lines uncommented, and a cluster from `initdb` is the same sample with fourteen.

`pg_settings` has one row per parameter with the value that won and a `source` column naming where it came from.

`pg_file_settings` has one row per line in every file the server read, in read order, with the file, the line number and an `applied` flag, which is how to find out why a line in a file is not in effect.

`postgresql.auto.conf` lives in the data directory, is where `alter system` writes, and is read after the whole of `postgresql.conf`, so it beats everything in it.

The command line the server was started with beats both files, which is why a setting written in a file can be ignored on a server somebody started by hand with an option.

The order of precedence, lowest to highest, is the compiled in default, `postgresql.conf` and its includes in read order, `postgresql.auto.conf`, the command line, the database setting, the role setting, the role in database setting, the connection string, the session and the transaction.

`include_dir` and `include` are resolved relative to the directory holding the file that names them, and anything after an include wins over what the include brought in.

An include naming a file that does not exist throws the whole reload away and every setting keeps its old value, so a server can be left running a configuration that no file on disk describes.

`include_if_exists` logs a line and carries on, and that line is repeated by every backend that starts afterwards.

A syntax error and an unknown parameter name both end with no changes were applied, and the two messages name different files, the top one for a syntax error and the included one for an unknown name.

The equals sign in a configuration file is optional, so a name, whitespace and a value is a valid setting.

A bad value is only reported if its line is the one that wins, because an overridden line is never validated.

A value error or a parameter that needs a restart ends with unaffected changes were applied, which means everything else in every file did take effect.

`pending_restart` in `pg_settings` is true for a parameter whose file value differs from the running value because the change needs a restart, and reading it is the last step of every configuration change.

The seven contexts are internal, postmaster, sighup, superuser, user, backend and superuser-backend, and the refusals they produce are about the server or the session rather than about permissions.

`grant set on parameter` gives a non-superuser the right to set one `superuser` context parameter, and `pg_parameter_acl` lists every parameter whose permissions have been changed.

Database, role and role in database settings live in `pg_db_role_setting`, the most specific of the three wins, and all three beat every file.

`set local` lasts for the transaction and `set` for the session, and `reset` goes back to `reset_val` rather than to the compiled in default.

A custom parameter of the form prefix dot name is accepted and readable with `show` and `current_setting`, but it has no row in `pg_settings` at all unless an extension registered the prefix.

`allow_alter_system` can be set in a file but never by `alter system`, and with it off the command fails with a message that says it is not allowed in this environment.

MySQL reads a tree of option files, grouped by program in square brackets and pulled in with `!includedir`, and `my_print_defaults` prints the assembled result.

MySQL's `set global` changes the running server and is lost at restart, `set persist` writes JSON into `mysqld-auto.cnf` with the account and the timestamp, and `reset persist` removes it from the file without touching the running value.

SQLite has no configuration file, and the only question about a pragma is whether it lives in the connection, like `foreign_keys`, or in the database header, like `journal_mode` and `user_version`.

A pragma that changes the file format, such as `page_size`, is accepted and does nothing until the file is rewritten by a vacuum.

```quiz
id: cf-q1
question: A line reading work_mem = 7MB is in a file the server read, the reload logged no complaint about it, and the running value is twelve megabytes. Which query names the reason in one row?
options:
  - text: select name, setting, applied from pg_file_settings where name = 'work_mem', which shows the losing row with applied false and the winning row beside it.
    correct: true
  - text: select pg_reload_conf(), because the file was never read and the reload will pick it up.
    why: The reload already happened and the line was read. Reloading again changes nothing, which is exactly the loop people get stuck in.
  - text: select * from pg_stat_activity, because another session has set work_mem for everybody.
    why: A session setting only affects that session. There is no way for one connection to change another connection's value.
  - text: show work_mem, because the discrepancy is a reporting problem in pg_settings.
    why: show and pg_settings agree always, since show reads the same in-memory value. The disagreement is between the file and the server, not between two views of the server.
explain: pg_file_settings has one row per line in every file with an applied flag, so one query says which line won and which lost
```

```quiz
id: cf-q2
question: A configuration file contains include = 'tuning.conf' and that file has been deleted. What does a reload do?
options:
  - text: It logs that it could not open the file, discards the whole reload, and leaves every setting in every file at the value it had.
    correct: true
  - text: It skips the missing file with a warning and applies the rest of the configuration.
    why: That is what include_if_exists does. The plain include form treats a missing file as an error.
  - text: It refuses to start the next backend, so existing connections keep working and new ones fail.
    why: A reload never affects whether connections are accepted. The listener is unrelated to the configuration file being parseable.
  - text: It applies everything above the include line and ignores everything below it.
    why: Parsing a configuration file is all or nothing. There is no partial application by position in the file.
explain: A parse or open error anywhere in the chain ends with no changes were applied, so the running server can keep a configuration that no file describes
```

```quiz
id: cf-q3
question: Which of these four lines in postgresql.conf is accepted without any complaint?
options:
  - text: work_mem 7MB
    correct: true
  - text: work_mem = '7MB
    why: An unterminated quote is a real syntax error. The log names the file, the line and the token it stopped at, and nothing is applied.
  - text: wrok_mem = 7MB
    why: An unrecognised parameter name is fatal to the whole reload, and the message names the included file rather than the top one.
  - text: work_mem := 7MB
    why: There is no assignment operator in this file format. A colon is not part of the syntax and the line is a syntax error.
explain: The equals sign is optional, so a name followed by whitespace and a value is a perfectly good setting and the thing that looks like the typo is not the typo
```

```quiz
id: cf-q4
question: A file in the include directory says work_mem = 7ZB, which is not a valid unit. The reload logs nothing and the error column of pg_file_settings is empty. Why?
options:
  - text: Another file later in the read order also sets work_mem, so this row never wins, and a row that never wins is never validated.
    correct: true
  - text: Zettabytes are a valid unit in recent versions, so the value is simply very large.
    why: The hint for this parameter lists B, kB, MB, GB and TB and nothing else. The value is invalid, it just was not checked.
  - text: Value errors are only reported at startup, never at a reload.
    why: A winning bad value does log at a reload, with the parameter, the value and a hint listing the valid units.
  - text: The include directory is read before postgresql.conf, so its contents are advisory.
    why: An include directory is read at the point its directive appears, and the lines in it are ordinary settings, not advice.
explain: Validation happens for the line the server is about to use, which is why a bad value can sit in a file for months and only fail on the day the line above it is removed
```

```quiz
id: cf-q5
question: Two reload messages end differently. One says no changes were applied and the other says unaffected changes were applied. What distinguishes them?
options:
  - text: The first is a parse or open error, which throws the whole reload away, and the second is a value or context error in one line, which leaves every other setting applied.
    correct: true
  - text: The first comes from postgresql.conf and the second from postgresql.auto.conf.
    why: Either message can name either file. The file named is where the failing line is, not which of the two it is.
  - text: The first is a reload and the second is a restart.
    why: Both lines are logged by a reload. A restart that cannot parse its configuration does not start at all.
  - text: The first means the server is about to shut down and the second means it recovered.
    why: Neither message affects whether the server keeps running. A reload that fails leaves the server up on its previous configuration.
explain: A file that cannot be parsed is all or nothing, while a single line the server cannot act on costs only that line
```

```quiz
id: cf-q6
question: alter system set shared_buffers = '200MB' was run and the configuration reloaded. What tells you a restart is still needed?
options:
  - text: The pending_restart column of pg_settings is true for shared_buffers, and the log says the parameter cannot be changed without restarting the server.
    correct: true
  - text: The source column of pg_settings reads command line.
    why: The source would read configuration file, naming postgresql.auto.conf. Nothing about source says whether the value is in effect yet.
  - text: The applied column of pg_file_settings is false for that line.
    why: applied reports whether the line is the winning one, not whether the running server has adopted the value. It is true here.
  - text: The server stops accepting new connections until it is restarted.
    why: A pending restart has no effect on connections. The server runs on the old value indefinitely.
explain: pending_restart is the one column that compares the files against the running value, which makes it the last step of every configuration change
```

```quiz
id: cf-q7
question: work_mem is 7MB in an included file, 30MB for the database, 40MB for the role and 50MB for that role in that database. What does the role see on connecting to that database?
options:
  - text: 50MB, because the role in database setting is the most specific of the three catalogue rows and all three beat every file.
    correct: true
  - text: 7MB, because a file on disk is the authority and the catalogue rows are only defaults.
    why: It is the other way round. Every row in pg_db_role_setting beats every line in every configuration file.
  - text: 40MB, because a role setting is more specific than a database setting and there is nothing more specific than a role.
    why: There is. A row keyed by both the database and the role is more specific than either, and it wins over both.
  - text: 30MB, because the database is chosen first when a connection is made.
    why: The order of evaluation is not the order of precedence. The database row is the least specific of the three.
explain: The catalogue rows are applied in the order database, role, role in database, so the most specific one is the last to be applied and therefore the one in effect
```

```quiz
id: cf-q8
question: A file sets my.region = 'eu-west', show my.region returns eu-west, and select count(*) from pg_settings where name like 'my.%' returns zero. What is going on?
options:
  - text: A custom parameter with no extension behind it is a placeholder, and placeholders are deliberately hidden from pg_settings and from show all.
    correct: true
  - text: pg_settings only lists parameters that are not at their default, so a custom one never appears.
    why: pg_settings lists every parameter whatever its value. The view that hides defaults is the psql command dconfig.
  - text: The like pattern is wrong, because a dot has a special meaning in like.
    why: A dot is an ordinary character in like. Only the percent sign and the underscore are special, and the query matches nothing because there is no row.
  - text: The parameter is only visible to the session that set it, and this query ran in another session.
    why: The value came from a file, so every session can read it. The invisibility is in the catalogue, not in the session.
explain: show and current_setting both answer for a placeholder while pg_settings has no row at all, which is why a script that looks in the catalogue reports that a working custom setting does not exist
```

```quiz
id: cf-q9
question: Which pair correctly describes where SQLite keeps the setting?
options:
  - text: foreign_keys lives in the connection and has to be set on every one, while journal_mode is written into the database header and the next process reads it back.
    correct: true
  - text: Both live in the database header, so setting either one once is enough for every connection afterwards.
    why: foreign_keys reads zero again in the next process. There is no way to turn it on for good in the file.
  - text: Both live in the connection, so neither survives the process that set it.
    why: journal_mode does survive. A pragma that returns a value when you set it is usually one that was stored in the file.
  - text: foreign_keys lives in the header and journal_mode in the connection, which is why write ahead log mode has to be set at every open.
    why: It is the other way round, and write ahead log mode in particular is sticky, which is why a database left in it needs the index file beside it.
explain: The only question about a SQLite pragma is whether it is stored in the file or in the connection, and foreign keys not being stored is the most common cause of constraints nobody is enforcing
```

```task
id: cf-order
title: "Who wins, four files deep"
goal: |
  Make a cluster, give one parameter a value in an included file, then with `alter system`, then on the command line, and write down who won each time. Write four files.

  1. `src.txt` -- one line with two fields, the `source` and the value of `work_mem` on a server started with nothing but its files, where an included file sets it to nine megabytes.
  2. `won.txt` -- one line with two fields, the number of rows `pg_file_settings` has for `work_mem` after `alter system` has set it to eleven megabytes, and how many of them are applied.
  3. `cmd.txt` -- one line with two fields, the `source` and the value after a restart that passes thirteen megabytes on the command line.
  4. `restart.txt` -- one line with two fields, the number of parameters waiting for a restart after `alter system` has set `shared_buffers` to a hundred and sixty megabytes and the configuration has been reloaded, and the name of the one that is.
folder: /home/learner/lab/cf-lab/order
setup: |
  mkdir -p /home/learner/lab/cf-lab/order
  rm -f /home/learner/lab/cf-lab/order/src.txt /home/learner/lab/cf-lab/order/won.txt /home/learner/lab/cf-lab/order/cmd.txt /home/learner/lab/cf-lab/order/restart.txt
hints:
  - 'An include directory is not read until a line in postgresql.conf names it, and the path is resolved against the directory holding the file that names it.'
  - 'The source column of pg_settings is the whole answer to the first and third files, and it reads configuration file for anything in any file including the one alter system writes.'
  - 'pg_file_settings has one row per line in every file, and the applied column is false for the rows that lost.'
  - 'A parameter whose change needs a restart is logged at the reload and shows up in the pending_restart column until the restart happens.'
checks:
  - name: the value from the included file
    run: cd /home/learner/lab/cf-lab/order && test -s src.txt && cat src.txt
    expect: |
      configuration file 9MB
  - name: two rows for one parameter and one winner
    run: cd /home/learner/lab/cf-lab/order && test -s won.txt && cat won.txt
    expect: |
      2 1
  - name: the command line beats both files
    run: cd /home/learner/lab/cf-lab/order && test -s cmd.txt && cat cmd.txt
    expect: |
      command line 13MB
  - name: one parameter waiting for a restart
    run: cd /home/learner/lab/cf-lab/order && test -s restart.txt && cat restart.txt
    expect: |
      1 shared_buffers
solution: |
  cd /home/learner/lab/cf-lab/order
  rm -f src.txt won.txt cmd.txt restart.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  mkdir -p pg/conf.d
  printf "work_mem = 9MB\n" > pg/conf.d/10-mem.conf
  printf "include_dir = 'conf.d'\n" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5496 -k /home/learner/lab/cf-lab/order" start > /dev/null
  export PGHOST=/home/learner/lab/cf-lab/order PGPORT=5496 PGDATABASE=postgres
  psql -tAq -c "select source || ' ' || current_setting('work_mem') from pg_settings where name = 'work_mem'" > src.txt
  psql -q -c "alter system set work_mem = '11MB'"
  psql -tAq -c "select pg_reload_conf()" > /dev/null
  psql -tAq -c "select count(*) || ' ' || count(*) filter (where applied) from pg_file_settings where name = 'work_mem'" > won.txt
  pg_ctl -D pg -l pg.log -o "-p 5496 -k /home/learner/lab/cf-lab/order -c work_mem=13MB" -m fast restart > /dev/null
  psql -tAq -c "select source || ' ' || current_setting('work_mem') from pg_settings where name = 'work_mem'" > cmd.txt
  psql -q -c "alter system set shared_buffers = '160MB'"
  psql -tAq -c "select pg_reload_conf()" > /dev/null
  psql -tAq -c "select count(*) || ' ' || max(name) from pg_settings where pending_restart" > restart.txt
  pg_ctl -D pg -m fast stop > /dev/null
```

```task
id: cf-broken
title: "Four lines that do not work"
goal: |
  Write the four kinds of broken configuration line into a cluster of your own, reload after each one, and record what the server said. Write four files.

  1. `syntax.txt` -- one number, how many lines the reload logged saying that no changes were applied, after a line whose quote is never closed.
  2. `unknown.txt` -- one word, the parameter name the server reported as unrecognised, taken out of the log line rather than typed.
  3. `noeq.txt` -- one value, what `work_mem` reads after a line that gives the name and the value with no equals sign between them.
  4. `value.txt` -- one line with two fields, the parameter name and the `error` text `pg_file_settings` reports for a winning line whose value has an impossible unit. Use `temp_buffers` for this one, because nothing else in the cluster sets it.
folder: /home/learner/lab/cf-lab/broken
setup: |
  mkdir -p /home/learner/lab/cf-lab/broken
  rm -f /home/learner/lab/cf-lab/broken/syntax.txt /home/learner/lab/cf-lab/broken/unknown.txt /home/learner/lab/cf-lab/broken/noeq.txt /home/learner/lab/cf-lab/broken/value.txt
hints:
  - 'Count the log lines before signalling, wait until the count grows, and read only the new lines, because pg_ctl reload returns before the server has read anything.'
  - 'A sed expression with the p flag and the n option prints only the captured part of a line, which is how to get a name out of a message without typing it.'
  - 'The equals sign is optional in this file format, so one of the four lines is not broken at all.'
  - 'A bad value is only validated when its line is the winning one, so pick a parameter nothing else sets.'
checks:
  - name: an unterminated quote throws the reload away
    run: cd /home/learner/lab/cf-lab/broken && test -s syntax.txt && cat syntax.txt
    expect: |
      1
  - name: the name the server did not recognise
    run: cd /home/learner/lab/cf-lab/broken && test -s unknown.txt && cat unknown.txt
    expect: |
      wrok_mem
  - name: a line with no equals sign is valid
    run: cd /home/learner/lab/cf-lab/broken && test -s noeq.txt && cat noeq.txt
    expect: |
      9MB
  - name: the error a winning bad value records
    run: cd /home/learner/lab/cf-lab/broken && test -s value.txt && cat value.txt
    expect: |
      temp_buffers setting could not be applied
solution: |
  cd /home/learner/lab/cf-lab/broken
  rm -f syntax.txt unknown.txt noeq.txt value.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  mkdir -p pg/conf.d
  printf "include_dir = 'conf.d'\n" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5497 -k /home/learner/lab/cf-lab/broken" start > /dev/null
  export PGHOST=/home/learner/lab/cf-lab/broken PGPORT=5497 PGDATABASE=postgres
  printf "work_mem = '9MB\n" > pg/conf.d/10-x.conf
  N=$(wc -l < pg.log); pg_ctl -D pg reload > /dev/null; until [ "$(wc -l < pg.log)" -gt "$N" ]; do sleep 0.1; done
  tail -n +$((N + 1)) pg.log | grep -c 'no changes were applied' > syntax.txt
  printf "wrok_mem = 9MB\n" > pg/conf.d/10-x.conf
  N=$(wc -l < pg.log); pg_ctl -D pg reload > /dev/null; until [ "$(wc -l < pg.log)" -gt "$N" ]; do sleep 0.1; done
  tail -n +$((N + 1)) pg.log | sed -nE 's/.*unrecognized configuration parameter "([a-z_]+)".*/\1/p' > unknown.txt
  printf "work_mem 9MB\n" > pg/conf.d/10-x.conf
  N=$(wc -l < pg.log); pg_ctl -D pg reload > /dev/null; until [ "$(wc -l < pg.log)" -gt "$N" ]; do sleep 0.1; done
  psql -tAq -c "select current_setting('work_mem')" > noeq.txt
  printf "temp_buffers = 9ZB\n" > pg/conf.d/20-y.conf
  N=$(wc -l < pg.log); pg_ctl -D pg reload > /dev/null; until [ "$(wc -l < pg.log)" -gt "$N" ]; do sleep 0.1; done
  psql -tAq -c "select name || ' ' || error from pg_file_settings where error is not null" > value.txt
  pg_ctl -D pg -m fast stop > /dev/null
```

```task
id: cf-levels
title: "The same parameter at four levels"
goal: |
  Set one parameter per database, per role and per role in that database on a cluster of your own, then read it back from each combination. Write four files.

  1. `db.txt` -- one value, what the cluster owner sees for `work_mem` in a database called `shop` whose setting is twenty one megabytes.
  2. `role.txt` -- one value, what a role called `rep` with a setting of twenty two megabytes sees in a different database.
  3. `both.txt` -- one line with three fields, what `rep` sees in `shop` where the role in database setting is twenty three megabytes, what it sees inside a transaction that has set it to twenty four with `set local`, and what it sees again after the commit.
  4. `rows.txt` -- one line with two fields, the number of rows in `pg_db_role_setting` and the single setting held by the row that has both a database and a role.
folder: /home/learner/lab/cf-lab/levels
setup: |
  mkdir -p /home/learner/lab/cf-lab/levels
  rm -f /home/learner/lab/cf-lab/levels/db.txt /home/learner/lab/cf-lab/levels/role.txt /home/learner/lab/cf-lab/levels/both.txt /home/learner/lab/cf-lab/levels/rows.txt
hints:
  - 'A fresh cluster has one role and three databases, so the role and the database both have to be created before anything can be set on them.'
  - 'The socket of a cluster of your own only accepts the account that owns it, so another role has to arrive over TCP on the loopback address.'
  - 'Three selects in one psql argument separated by semicolons give three lines, and one command turns three lines into one.'
  - 'setconfig is an array, so the single setting in it is its first element.'
checks:
  - name: the database setting
    run: cd /home/learner/lab/cf-lab/levels && test -s db.txt && cat db.txt
    expect: |
      21MB
  - name: the role setting elsewhere
    run: cd /home/learner/lab/cf-lab/levels && test -s role.txt && cat role.txt
    expect: |
      22MB
  - name: the most specific row and a transaction over the top of it
    run: cd /home/learner/lab/cf-lab/levels && test -s both.txt && cat both.txt
    expect: |
      23MB 24MB 23MB
  - name: three rows in the catalogue
    run: cd /home/learner/lab/cf-lab/levels && test -s rows.txt && cat rows.txt
    expect: |
      3 work_mem=23MB
solution: |
  cd /home/learner/lab/cf-lab/levels
  rm -f db.txt role.txt both.txt rows.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  pg_ctl -D pg -l pg.log -o "-p 5498 -k /home/learner/lab/cf-lab/levels" start > /dev/null
  export PGHOST=/home/learner/lab/cf-lab/levels PGPORT=5498 PGDATABASE=postgres
  psql -q -c "create role rep login password 'labpass'"
  psql -q -c "create database shop"
  psql -q -c "alter database shop set work_mem = '21MB'"
  psql -q -c "alter role rep set work_mem = '22MB'"
  psql -q -c "alter role rep in database shop set work_mem = '23MB'"
  psql -tAq -c "select current_setting('work_mem')" shop > db.txt
  PGPASSWORD=labpass psql -h 127.0.0.1 -U rep -tAq -c "select current_setting('work_mem')" postgres > role.txt
  PGPASSWORD=labpass psql -h 127.0.0.1 -U rep -tAq -c "select current_setting('work_mem'); begin; set local work_mem = '24MB'; select current_setting('work_mem'); commit; select current_setting('work_mem')" shop | paste -sd' ' > both.txt
  psql -tAq -c "select count(*) || ' ' || (select setconfig[1] from pg_db_role_setting where setdatabase <> 0 and setrole <> 0) from pg_db_role_setting" > rows.txt
  pg_ctl -D pg -m fast stop > /dev/null
```
