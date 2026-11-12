---
id: reload-or-restart
title: "Reload or restart"
summary: "Which changes a running server will take from one signal, which ones need it stopped and started again, how to read the difference out of pg_settings before you type anything, and what a restart costs."
minutes: 55
objectives:
  - "Read a parameter's context and say whether changing it needs a signal or a restart."
  - "Deliver a reload three ways, and prove the server reread its files."
  - "Reload the authentication file, and read what the server did when a line in it is wrong."
  - "Read the pending_restart column, and say what does and does not clear it."
  - "Name what a restart discards that a reload does not."
---

A running PostgreSQL server will accept most configuration changes without stopping. Writing the line and sending one signal is the whole job, and it takes less than a second. Sixty nine of the three hundred and ninety nine parameters are not like that: for those the server has to be stopped and started again, and the difference between the two cases is the difference between a change nobody notices and a maintenance window.

The server will tell you which case you are in before you type anything. One column of one catalogue view answers it, and a second column tells you afterwards whether you are done. Learning to read those two columns is most of this lesson. The rest is what a restart actually costs, which is more than the seconds it takes, and the four ways a reload can go wrong while reporting success.

The work happens on a cluster of our own in `/home/learner/lab/rr-lab`, started on port 5499, because the middle of the lesson breaks the authentication file on purpose and restarts the server several times. Which parameter to set to what belongs to [[configuration]]; the rules in the authentication file are the subject of [[client-authentication]]. This lesson is about the mechanics of getting a change into a server that people are connected to.

## Two clocks

The server keeps two timestamps that between them answer every question about reloads and restarts. One is the moment the postmaster started, which only a restart changes. The other is the moment the configuration files were last read, which a reload changes. Start the cluster and ask for both.

```console runnable
$ pg_ctl -D rr -l rr.log -o "-p 5499 -k /home/learner/lab/rr-lab" start
waiting for server to start.... done
server started
```

```console runnable
$ export PGHOST=/home/learner/lab/rr-lab PGPORT=5499 PGDATABASE=postgres
```

On a server that has just started, the two are not the same instant. The postmaster records its start time, then goes and reads the configuration, so the configuration load time is a fraction of a second later and the equality is false.

```console runnable
$ psql -c "select pg_postmaster_start_time() = pg_conf_load_time() as same_moment"
 same_moment 
-------------
 f
(1 row)
```

Keep the start time in a shell variable. The rest of the lesson compares against it, and a timestamp that does not move is more convincing than one that does.

```console runnable
$ P1=$(psql -tAq -c "select pg_postmaster_start_time()")
```

## The column that decides

Every row of `pg_settings` has a `context`, and the context is a single word that says when the value can be changed. Seven words are in use. Counting them groups the parameters into the five cases that matter in practice.

```console runnable
$ psql -c "select count(*) filter (where context in ('user','superuser')) as in_a_session, count(*) filter (where context = 'sighup') as on_a_reload, count(*) filter (where context = 'postmaster') as on_a_restart, count(*) filter (where context in ('backend','superuser-backend')) as at_connect, count(*) filter (where context = 'internal') as never from pg_settings"
 in_a_session | on_a_reload | on_a_restart | at_connect | never 
--------------+-------------+--------------+------------+-------
          200 |         104 |           69 |          6 |    20
(1 row)
```

Two hundred can be set by anybody in their own session and need nothing from the server at all. A hundred and four need the server to reread its files, which is the reload. Sixty nine need a restart. Six can only be set at the moment a connection is made. Twenty cannot be set at all, because the server computes them.

The sixty nine that need a restart are not scattered at random. They are the parameters that decide the size of something the server allocates once, at startup, and then hands out to every process for the rest of its life.

```console runnable
$ psql -c "select category, count(*) from pg_settings where context = 'postmaster' group by category order by 2 desc limit 8"
                       category                       | count 
------------------------------------------------------+-------
 Resource Usage / Memory                              |    14
 Connections and Authentication / Connection Settings |    10
 Write-Ahead Log / Recovery Target                    |     8
 File Locations                                       |     5
 Developer Options                                    |     3
 Replication / Sending Servers                        |     3
 Vacuuming / Automatic Vacuuming                      |     3
 Resource Usage / I/O                                 |     3
(8 rows)
```

Fourteen of them are memory, because the shared memory segment is sized once. Ten are connection settings, because the arrays indexed by backend number are sized once. Eight are recovery targets, because recovery happens before the server is open for business. Five are file locations, because a server that moved its data directory while running would be a different server.

The names are the ones you would guess. These are the ten you will meet first.

```console runnable
$ psql -c "select name, setting from pg_settings where context = 'postmaster' and name in ('max_connections','shared_buffers','wal_level','max_worker_processes','shared_preload_libraries','port','listen_addresses','max_wal_senders','max_prepared_transactions','max_locks_per_transaction') order by name"
           name            |  setting  
---------------------------+-----------
 listen_addresses          | localhost
 max_connections           | 100
 max_locks_per_transaction | 64
 max_prepared_transactions | 0
 max_wal_senders           | 10
 max_worker_processes      | 8
 port                      | 5499
 shared_buffers            | 16384
 shared_preload_libraries  | 
 wal_level                 | replica
(10 rows)
```

The six that can only be set at connection time are a smaller and stranger group. Two have a context of `backend` and four of `superuser-backend`, and the only difference between those two words is who is allowed to supply the value.

```console runnable
$ psql -c "select name, context, setting from pg_settings where context in ('backend','superuser-backend') order by context, name"
         name          |      context      | setting 
-----------------------+-------------------+---------
 ignore_system_indexes | backend           | off
 post_auth_delay       | backend           | 0
 jit_debugging_support | superuser-backend | off
 jit_profiling_support | superuser-backend | off
 log_connections       | superuser-backend | 
 log_disconnections    | superuser-backend | off
(6 rows)
```

These are not parameters you reload. They are parameters a client sends in its startup packet or an environment variable supplies, and after that connection is established they are frozen for its lifetime. Trying to set one in a session is an error, which we will produce later in the lesson.

One family of three shows all three cases in a row. The three library preloading parameters differ only in when the library is loaded, and therefore in what it takes to change them.

```console runnable
$ psql -c "select name, context from pg_settings where name like '%preload_libraries' order by name"
           name            |  context   
---------------------------+------------
 local_preload_libraries   | user
 session_preload_libraries | superuser
 shared_preload_libraries  | postmaster
(3 rows)
```

A library in `local_preload_libraries` is loaded when a backend starts and any user may ask for it. One in `session_preload_libraries` is loaded the same way but only a superuser may change the setting. One in `shared_preload_libraries` is loaded by the postmaster before any backend exists, which is why it needs a restart, and why every extension that installs a shared memory hook says so in its installation instructions.

The autovacuum family is worth a look for the opposite reason. Sixteen parameters, thirteen of which a reload applies, and three that do not.

```console runnable
$ psql -c "select name, context from pg_settings where name like 'autovacuum%' order by name"
                 name                  |  context   
---------------------------------------+------------
 autovacuum                            | sighup
 autovacuum_analyze_scale_factor       | sighup
 autovacuum_analyze_threshold          | sighup
 autovacuum_freeze_max_age             | postmaster
 autovacuum_max_workers                | sighup
 autovacuum_multixact_freeze_max_age   | postmaster
 autovacuum_naptime                    | sighup
 autovacuum_vacuum_cost_delay          | sighup
 autovacuum_vacuum_cost_limit          | sighup
 autovacuum_vacuum_insert_scale_factor | sighup
 autovacuum_vacuum_insert_threshold    | sighup
 autovacuum_vacuum_max_threshold       | sighup
 autovacuum_vacuum_scale_factor        | sighup
 autovacuum_vacuum_threshold           | sighup
 autovacuum_work_mem                   | sighup
 autovacuum_worker_slots               | postmaster
(16 rows)
```

The thirteen are thresholds and delays, which the autovacuum launcher rereads. The three that need a restart are the two freeze ages, which the server uses to size its bookkeeping, and `autovacuum_worker_slots`, which is new enough to be worth noticing: it is the number of slots allocated at startup, while `autovacuum_max_workers`, the number actually used, became changeable by a reload. If you learned that raising autovacuum workers needs a restart, that is now only half true.

## Three ways to deliver a reload

A reload is one signal, SIGHUP, delivered to the postmaster. There are three ways to send it and they are all the same thing. The first is a function, which is the one to use when all you have is a database connection.

```console runnable
$ psql -q -c "alter system set statement_timeout = '11s'"
```

```console runnable
$ psql -tAq -c "select pg_reload_conf()"
t
```

```console runnable
$ psql -tAq -c "show statement_timeout"
11s
```

The function returns true when the signal was sent, not when the server has acted on it, which is a distinction the next section depends on. The value is in force a moment later.

Both clocks confirm what happened. The postmaster is the same process it was, and the configuration load time has moved past the start time we saved.

```console runnable
$ psql -c "select pg_postmaster_start_time() = '$P1' as same_postmaster, pg_conf_load_time() > '$P1' as config_reread"
 same_postmaster | config_reread 
-----------------+---------------
 t               | t
(1 row)
```

The second way is the signal itself. The first line of `postmaster.pid` is the process id, and sending it SIGHUP is exactly what the function does.

```console runnable
$ psql -q -c "alter system set statement_timeout = '12s'"
```

```console runnable
$ kill -HUP $(head -1 rr/postmaster.pid)
```

```console runnable
$ sleep 0.5; psql -tAq -c "show statement_timeout"
12s
```

The third way is the control program, which finds the process id in the same file and sends the same signal. It prints three words and returns immediately.

```console runnable
$ psql -q -c "alter system set statement_timeout = '13s'"
```

```console runnable
$ pg_ctl -D rr reload
server signaled
```

```console runnable
$ sleep 0.5; psql -tAq -c "show statement_timeout"
13s
```

Three spellings, one signal. Which one to use is a question about what you have to hand: a psql session, a shell on the machine, or a shell with the data directory path.

A reload does not reach into sessions that have set the parameter for themselves. A session value wins over anything in a file, and the `source` column says so.

```console runnable
$ psql -tAq -c "set statement_timeout = '99s'; select current_setting('statement_timeout'), source from pg_settings where name = 'statement_timeout'"
99s|session
```

Taking the line out again is `alter system reset`, and the reload after it puts the parameter back to its compiled in default. Zero means no timeout.

```console runnable
$ psql -q -c "alter system reset statement_timeout"
```

```console runnable
$ psql -tAq -c "select pg_reload_conf()"
t
```

```console runnable
$ sleep 0.5; psql -tAq -c "show statement_timeout"
0
```

## What a reload does at once

The useful thing about a reload is how immediate it is. Two logging parameters make that visible, because their effect shows up in the log itself rather than in a catalogue. Set a duration threshold and a line prefix.

```console runnable
$ psql -q -c "alter system set log_min_duration_statement = '100ms'"
```

```console runnable
$ psql -q -c "alter system set log_line_prefix = '%m [%p] %q%u@%d '"
```

The idiom for reading a reload out of the log is the same one the previous lesson used, and it is worth spelling out again because the reason for it is the function's return value. The control program returns the moment the signal is delivered, so counting the log lines first and waiting for the count to grow is the only reliable way to catch what the reload said. The settle time afterwards matters too, because the server writes the SIGHUP line first and the parameter lines microseconds later.

```console runnable
$ N=$(wc -l < rr.log); pg_ctl -D rr reload; until [ "$(wc -l < rr.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) rr.log | sed -E 's/^[^]]+\] //'
server signaled
LOG:  received SIGHUP, reloading configuration files
LOG:  parameter "log_min_duration_statement" changed to "100ms"
LOG:  parameter "log_line_prefix" changed to "%m [%p] %q%u@%d "
```

The server logs one line per parameter whose value actually moved. Now run a statement slower than the threshold and read the log again.

```console runnable
$ N=$(wc -l < rr.log); psql -q -c "select pg_sleep(0.3)" > /dev/null; until [ "$(wc -l < rr.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.2; tail -n +$((N + 1)) rr.log | sed -E 's/^[^]]+\] //; s/duration: [0-9.]+ ms/duration: <N> ms/'
learner@postgres LOG:  duration: <N> ms  statement: select pg_sleep(0.3)
```

Both changes are in that single line. The duration logging is on, and the prefix now carries the user and database before the severity, which is what `%q%u@%d` means: suppress this part for non-session processes, then the user name, an at sign and the database name. The duration itself varies from run to run, so it is masked here.

Undo both. Resetting a parameter that was in the file logs a different sentence, and it is the one to look for when you want to be sure a line is gone rather than merely overridden.

```console runnable
$ psql -q -c "alter system reset log_min_duration_statement"
```

```console runnable
$ psql -q -c "alter system reset log_line_prefix"
```

```console runnable
$ N=$(wc -l < rr.log); pg_ctl -D rr reload; until [ "$(wc -l < rr.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) rr.log | sed -E 's/^[^]]+\] //'
server signaled
LOG:  received SIGHUP, reloading configuration files
LOG:  parameter "log_min_duration_statement" removed from configuration file, reset to default
LOG:  parameter "log_line_prefix" removed from configuration file, reset to default
```

## The file a reload also rereads

A reload is not only about parameters. The signal makes the postmaster reread the authentication file as well, and that is the single most common reason to send one: somebody needs access, or somebody needs it taken away, and neither should cost the database an outage.

On a fresh cluster the file has six rules. The view that reports them is `pg_hba_file_rules`, one row per rule, in the order the server will try them.

```console runnable
$ psql -c "select rule_number, type, database, user_name, address, auth_method from pg_hba_file_rules"
 rule_number | type  |   database    | user_name |  address  | auth_method 
-------------+-------+---------------+-----------+-----------+-------------
           1 | local | {all}         | {all}     |           | trust
           2 | host  | {all}         | {all}     | 127.0.0.1 | trust
           3 | host  | {all}         | {all}     | ::1       | trust
           4 | local | {replication} | {all}     |           | trust
           5 | host  | {replication} | {all}     | 127.0.0.1 | trust
           6 | host  | {replication} | {all}     | ::1       | trust
(6 rows)
```

First match wins, and nothing after a matching line is considered. That makes the position of a line part of its meaning, and it is why a rule meant to refuse somebody has to go at the top rather than the bottom. Create a role and put a reject rule in front of everything else.

```console runnable
$ psql -q -c "create role blocked login"
```

```console runnable
$ printf 'host all blocked 127.0.0.1/32 reject\n' > rr/hba.new
```

```console runnable
$ cat rr/pg_hba.conf >> rr/hba.new
```

```console runnable
$ mv rr/hba.new rr/pg_hba.conf
```

```console runnable
$ head -1 rr/pg_hba.conf
host all blocked 127.0.0.1/32 reject
```

Reload, and notice what the log says, which is nothing beyond the signal. A change to the authentication file produces no log line at all when the file parses, because there are no parameters involved.

```console runnable
$ N=$(wc -l < rr.log); pg_ctl -D rr reload; until [ "$(wc -l < rr.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) rr.log | sed -E 's/^[^]]+\] //'
server signaled
LOG:  received SIGHUP, reloading configuration files
```

The view confirms the new rule is rule number one, on line one, and that the rule that used to be first is now second and still sits at line 118 of the file.

```console runnable
$ psql -c "select rule_number, line_number, type, user_name, address, auth_method from pg_hba_file_rules order by rule_number limit 2"
 rule_number | line_number | type  | user_name |  address  | auth_method 
-------------+-------------+-------+-----------+-----------+-------------
           1 |           1 | host  | {blocked} | 127.0.0.1 | reject
           2 |         118 | local | {all}     |           | trust
(2 rows)
```

The refusal is immediate, and the message is unusually informative: it names the file, the address, the role and the database, and says whether the connection was encrypted. An exit status of 2 is what psql returns when it could not connect.

```console runnable
$ psql -h 127.0.0.1 -U blocked -w -tAq -c "select 1" postgres; echo "exit $?"
psql: error: connection to server at "127.0.0.1", port 5499 failed: FATAL:  pg_hba.conf rejects connection for host "127.0.0.1", user "blocked", database "postgres", no encryption
exit 2
```

Now the part worth rehearsing, because it happens to everybody eventually. Put a line in the file that the server cannot parse, and reload.

```console runnable
$ printf "host all all 127.0.0.3/32 nosuchmethod\n" >> rr/pg_hba.conf
```

```console runnable
$ N=$(wc -l < rr.log); pg_ctl -D rr reload; until [ "$(wc -l < rr.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) rr.log | sed -E 's/^[^]]+\] //'
server signaled
LOG:  received SIGHUP, reloading configuration files
LOG:  invalid authentication method "nosuchmethod"
CONTEXT:  line 128 of configuration file "/home/learner/lab/rr-lab/rr/pg_hba.conf"
LOG:  /home/learner/lab/rr-lab/rr/pg_hba.conf was not reloaded
```

Three lines, and the third one is the whole story. The server read the file, found an invalid authentication method on line 128, and then refused to install any of it: the file was not reloaded. Not the bad line, the file.

The view is reading the file rather than the running rules, which is a distinction that costs people an hour the first time. It happily shows eight rows and one error.

```console runnable
$ psql -c "select count(*) as rows_in_file, count(error) as with_error from pg_hba_file_rules"
 rows_in_file | with_error 
--------------+------------
            8 |          1
(1 row)
```

```console runnable
$ psql -c "select line_number, error from pg_hba_file_rules where error is not null"
 line_number |                    error                     
-------------+----------------------------------------------
         128 | invalid authentication method "nosuchmethod"
(1 row)
```

So the view is how you find the mistake, and the view is not how you find out what is in force. What is in force is the last version of the file that parsed. The reject rule is still rejecting and the good role still connects, which is exactly what you want from a server that has just been handed a broken file.

```console runnable
$ psql -h 127.0.0.1 -U blocked -w -tAq -c "select 1" postgres 2>&1 | head -1
psql: error: connection to server at "127.0.0.1", port 5499 failed: FATAL:  pg_hba.conf rejects connection for host "127.0.0.1", user "blocked", database "postgres", no encryption
```

```console runnable
$ psql -h 127.0.0.1 -U learner -w -tAq -c "select 1" postgres
1
```

Delete the bad line and reload again. The count goes back to seven with no errors, and the server says nothing, because from its point of view nothing changed: the file it is now running is the file it was already running.

```console runnable
$ sed -i '/nosuchmethod/d' rr/pg_hba.conf
```

```console runnable
$ N=$(wc -l < rr.log); pg_ctl -D rr reload; until [ "$(wc -l < rr.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) rr.log | sed -E 's/^[^]]+\] //'
server signaled
LOG:  received SIGHUP, reloading configuration files
```

```console runnable
$ psql -tAq -c "select count(*) as rows_in_file, count(error) as with_error from pg_hba_file_rules"
7|0
```

## The name map

Beside the authentication file is a second one, read on the same signal, which maps operating system user names to database role names. It is empty on a fresh cluster and has a view of its own with the same shape, including the same `error` column.

```console runnable
$ psql -c "select * from pg_ident_file_mappings"
 map_number | file_name | line_number | map_name | sys_name | pg_username | error 
------------+-----------+-------------+----------+----------+-------------+-------
(0 rows)
```

```console runnable
$ grep -cvE '^#|^$' rr/pg_ident.conf
0
```

## A certificate without an outage

The parameters that turn on TLS are the best argument for understanding contexts, because a certificate expires on a date somebody chose a year ago and replacing it should not cost an outage. All three of the parameters involved are reloadable.

```console runnable
$ psql -tAq -c "show ssl"
off
```

```console runnable
$ psql -c "select name, context from pg_settings where name in ('ssl','ssl_cert_file','ssl_key_file') order by name"
     name      | context 
---------------+---------
 ssl           | sighup
 ssl_cert_file | sighup
 ssl_key_file  | sighup
(3 rows)
```

Make a certificate and a key. The key has to be unreadable to anybody but the server's own account, and the server checks that before it will use it.

```console runnable
$ openssl req -new -x509 -days 365 -nodes -out rr/server.crt -keyout rr/server.key -subj "/CN=localhost" 2>&1 | tail -1
-----
```

```console runnable
$ chmod 600 rr/server.key
```

```console runnable
$ ls -l rr/server.crt rr/server.key | awk '{print $1, $9}'
-rw-r--r-- rr/server.crt
-rw------- rr/server.key
```

Turn it on and reload. One parameter changed, and the server is now offering TLS.

```console runnable
$ psql -q -c "alter system set ssl = on"
```

```console runnable
$ N=$(wc -l < rr.log); pg_ctl -D rr reload; until [ "$(wc -l < rr.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) rr.log | sed -E 's/^[^]]+\] //'
server signaled
LOG:  received SIGHUP, reloading configuration files
LOG:  parameter "ssl" changed to "on"
```

```console runnable
$ psql -tAq -c "show ssl"
on
```

A client that asks for it gets it, and the session can report its own version and cipher.

```console runnable
$ psql "host=127.0.0.1 port=5499 dbname=postgres sslmode=require" -w -tAq -c "select ssl, version, cipher from pg_stat_ssl where pid = pg_backend_pid()"
t|TLSv1.3|TLS_AES_256_GCM_SHA384
```

A client that asks not to have it still connects, because `ssl = on` means the server offers TLS rather than requires it. Requiring it is a rule in the authentication file, which is the other thing the same signal rereads.

```console runnable
$ psql "host=127.0.0.1 port=5499 dbname=postgres sslmode=disable" -w -tAq -c "select ssl from pg_stat_ssl where pid = pg_backend_pid()"
f
```

The practical consequence is that certificate rotation is a reload. Write the new files, send one signal, and sessions opened after that moment use the new certificate while sessions already open keep the one they negotiated with.

## The pair that catches everybody

Archiving is the classic example of two parameters that look like one setting and have different contexts. Five parameters have names beginning with `archive`, and four of them are reloadable.

```console runnable
$ psql -c "select name, context, setting from pg_settings where name like 'archive%' order by name"
          name           |  context   |  setting   
-------------------------+------------+------------
 archive_cleanup_command | sighup     | 
 archive_command         | sighup     | (disabled)
 archive_library         | sighup     | 
 archive_mode            | postmaster | off
 archive_timeout         | sighup     | 0
(5 rows)
```

The one that is not is the switch. You can fix a broken archive command on a running server, and you cannot turn archiving on. Set the command first.

```console runnable
$ mkdir -p arch
```

```console runnable
$ psql -q -c "alter system set archive_command = 'cp %p /home/learner/lab/rr-lab/arch/%f'"
```

```console runnable
$ N=$(wc -l < rr.log); pg_ctl -D rr reload; until [ "$(wc -l < rr.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) rr.log | sed -E 's/^[^]]+\] //'
server signaled
LOG:  received SIGHUP, reloading configuration files
LOG:  parameter "archive_command" changed to "cp %p /home/learner/lab/rr-lab/arch/%f"
```

That worked, and the log says so by name. Now the switch.

```console runnable
$ psql -q -c "alter system set archive_mode = on"
```

```console runnable
$ N=$(wc -l < rr.log); pg_ctl -D rr reload; until [ "$(wc -l < rr.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) rr.log | sed -E 's/^[^]]+\] //'
server signaled
LOG:  received SIGHUP, reloading configuration files
LOG:  parameter "archive_mode" cannot be changed without restarting the server
LOG:  configuration file "/home/learner/lab/rr-lab/rr/postgresql.auto.conf" contains errors; unaffected changes were applied
```

Two lines where the previous reload had one. The first says the parameter cannot be changed without restarting the server. The second is the sentence the previous lesson introduced, and it is the one people misread: the configuration file contains errors and unaffected changes were applied. That is not an error in the file. It is the server reporting that one line in it could not be acted on, and the word errors is doing a lot of work.

The column to read afterwards is `pending_restart`.

```console runnable
$ psql -c "select name, setting, pending_restart from pg_settings where pending_restart"
     name     | setting | pending_restart 
--------------+---------+-----------------
 archive_mode | off     | t
(1 row)
```

That is the whole shape of the job. Write the value, reload, read that column, and schedule a restart if and only if it came back true.

## The column that will not clear

Suppose you change your mind. The line is in the file, the column says a restart is pending, and you would rather not restart. Take the line out and reload.

```console runnable
$ psql -q -c "alter system reset archive_mode"
```

```console runnable
$ N=$(wc -l < rr.log); pg_ctl -D rr reload; until [ "$(wc -l < rr.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) rr.log | sed -E 's/^[^]]+\] //'
server signaled
LOG:  received SIGHUP, reloading configuration files
```

```console runnable
$ psql -c "select name, setting, pending_restart from pg_settings where pending_restart"
     name     | setting | pending_restart 
--------------+---------+-----------------
 archive_mode | off     | t
(1 row)
```

Nothing in the log, and the column is still true. The line is gone, the file no longer mentions the parameter at all, and the server still believes a restart is owed.

The reason is in how the flag is cleared. A reload clears it when it reads a value for that parameter equal to the one the server is running. Removing the line is not reading a value. So write the running value in explicitly instead.

```console runnable
$ psql -q -c "alter system set archive_mode = off"
```

```console runnable
$ N=$(wc -l < rr.log); pg_ctl -D rr reload; until [ "$(wc -l < rr.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) rr.log | sed -E 's/^[^]]+\] //'
server signaled
LOG:  received SIGHUP, reloading configuration files
```

```console runnable
$ psql -tAq -c "select count(*) from pg_settings where pending_restart"
0
```

Zero. The file now says `archive_mode = off`, the server is running `off`, and the flag is cleared.

Unfortunately that is not the rule for every parameter, which is why the honest advice is to restart rather than to argue with the column. The same experiment with an integer parameter behaves the way you would expect: taking the line out clears the flag.

```console runnable
$ psql -q -c "alter system set max_connections = 123"
```

```console runnable
$ N=$(wc -l < rr.log); pg_ctl -D rr reload; until [ "$(wc -l < rr.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) rr.log | sed -E 's/^[^]]+\] //'
server signaled
LOG:  received SIGHUP, reloading configuration files
LOG:  parameter "max_connections" cannot be changed without restarting the server
LOG:  configuration file "/home/learner/lab/rr-lab/rr/postgresql.auto.conf" contains errors; unaffected changes were applied
```

```console runnable
$ psql -c "select name, setting, pending_restart from pg_settings where pending_restart"
      name       | setting | pending_restart 
-----------------+---------+-----------------
 max_connections | 100     | t
(1 row)
```

```console runnable
$ psql -q -c "alter system reset max_connections"
```

```console runnable
$ N=$(wc -l < rr.log); pg_ctl -D rr reload; until [ "$(wc -l < rr.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) rr.log | sed -E 's/^[^]]+\] //'
server signaled
LOG:  received SIGHUP, reloading configuration files
```

```console runnable
$ psql -tAq -c "select count(*) from pg_settings where pending_restart"
0
```

So `max_connections` forgives a removed line and `archive_mode` does not. Both forgive a line that names the running value. Between those two facts, there is one procedure that always works, which is to write the value the server is already running rather than to delete the line, and one conclusion that is always safe, which is that a true in that column means a restart is owed until a restart happens.

## A library needs a restart

The parameter that most often sends people to a maintenance window is `shared_preload_libraries`, because loading a library can add parameters of its own. Count the parameters first.

```console runnable
$ psql -tAq -c "select count(*) from pg_settings"
399
```

```console runnable
$ psql -q -c "alter system set shared_preload_libraries = 'pg_stat_statements'"
```

```console runnable
$ N=$(wc -l < rr.log); pg_ctl -D rr reload; until [ "$(wc -l < rr.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) rr.log | sed -E 's/^[^]]+\] //'
server signaled
LOG:  received SIGHUP, reloading configuration files
LOG:  parameter "shared_preload_libraries" cannot be changed without restarting the server
LOG:  configuration file "/home/learner/lab/rr-lab/rr/postgresql.auto.conf" contains errors; unaffected changes were applied
```

The same pair of lines, and the same column.

```console runnable
$ psql -c "select name, setting, pending_restart from pg_settings where pending_restart order by name"
           name           | setting | pending_restart 
--------------------------+---------+-----------------
 shared_preload_libraries |         | t
(1 row)
```

The restart is two words and about a second on a cluster this size. Shutting down with the fast mode disconnects sessions rather than waiting for them.

```console runnable
$ pg_ctl -D rr -l rr.log -o "-p 5499 -k /home/learner/lab/rr-lab" -m fast restart
waiting for server to shut down.... done
server stopped
waiting for server to start.... done
server started
```

The column is empty, because a restart is what clears it.

```console runnable
$ psql -c "select name, setting, pending_restart from pg_settings where pending_restart"
 name | setting | pending_restart 
------+---------+-----------------
(0 rows)
```

And the count has moved, which is the point. Loading one library added five parameters to the server.

```console runnable
$ psql -tAq -c "select count(*) from pg_settings"
404
```

```console runnable
$ psql -c "select name, setting, context from pg_settings where name like 'pg_stat_statements%' order by name"
               name                | setting |  context   
-----------------------------------+---------+------------
 pg_stat_statements.max            | 5000    | postmaster
 pg_stat_statements.save           | on      | sighup
 pg_stat_statements.track          | top     | superuser
 pg_stat_statements.track_planning | off     | superuser
 pg_stat_statements.track_utility  | on      | superuser
(5 rows)
```

So the number of parameters is a property of the binaries plus whatever libraries are loaded, and the five new ones have contexts of their own: one needs a restart, one a reload, and three can be set in a session. An extension is not exempt from any of this.

The clock confirms the restart. The postmaster is a new process.

```console runnable
$ psql -c "select pg_postmaster_start_time() > '$P1' as postmaster_is_new"
 postmaster_is_new 
-------------------
 t
(1 row)
```

## Set at connection time

The six parameters with a context of `backend` or `superuser-backend` are the ones a client supplies as it connects. The environment variable the client library reads for that is `PGOPTIONS`, and the source column reports it as coming from the client.

```console runnable
$ PGOPTIONS="-c ignore_system_indexes=on" psql -tAq -c "select name, setting, source from pg_settings where name = 'ignore_system_indexes'"
ignore_system_indexes|on|client
```

Trying the same thing after the connection exists is an error, and the message is specific about why.

```console runnable
$ psql -c "set ignore_system_indexes = on"; echo "exit $?"
ERROR:  parameter "ignore_system_indexes" cannot be set after connection start
exit 1
```

The same environment variable works for ordinary session parameters too, which is the useful everyday case: a one off setting for one program without touching any file.

```console runnable
$ PGOPTIONS="-c work_mem=55MB" psql -tAq -c "select current_setting('work_mem'), source from pg_settings where name = 'work_mem'"
55MB|client
```

## What a restart costs

A restart is not free, and the cost is not the second the process takes. Two things go away, and both of them cost the next few minutes of query performance rather than any data.

The first is the statistics. Make a table and insert a thousand rows.

```console runnable
$ psql -q -c "create table t (a int)"
```

```console runnable
$ psql -q -c "insert into t select generate_series(1, 1000)"
```

```console runnable
$ psql -tAq -c "select n_tup_ins from pg_stat_user_tables where relname = 't'"
1000
```

The second is the buffer cache. Make a second table big enough to measure, with autovacuum turned off so the numbers are reproducible, and look at how many of its pages are in shared memory.

```console runnable
$ psql -q -c "create extension pg_buffercache"
```

```console runnable
$ psql -q -c "create table bc (a int) with (autovacuum_enabled = off)"
```

```console runnable
$ psql -q -c "insert into bc select generate_series(1, 20000)"
```

```console runnable
$ psql -tAq -c "select pg_relation_size('bc') / 8192 as pages"
89
```

```console runnable
$ psql -tAq -c "select count(*) from pg_buffercache b join pg_class c on b.relfilenode = pg_relation_filenode(c.oid) where c.relname = 'bc'"
92
```

Eighty nine pages on disk and ninety two in the cache, because the three extra are the free space map that the insert created. Now restart.

```console runnable
$ pg_ctl -D rr -l rr.log -o "-p 5499 -k /home/learner/lab/rr-lab" -m fast restart
waiting for server to shut down.... done
server stopped
waiting for server to start.... done
server started
```

The statistics survived. A clean shutdown writes them out, and the next start reads them back.

```console runnable
$ psql -tAq -c "select n_tup_ins || ' ' || (select count(*) from t) from pg_stat_user_tables where relname = 't'"
1000 1000
```

The cache did not.

```console runnable
$ psql -tAq -c "select count(*) from pg_buffercache b join pg_class c on b.relfilenode = pg_relation_filenode(c.oid) where c.relname = 'bc'"
0
```

Nothing of that table is in shared memory, and the next query that wants it has to read it from the disk. Read it once.

```console runnable
$ psql -tAq -c "select count(*) from bc"
20000
```

```console runnable
$ psql -tAq -c "select count(*) from pg_buffercache b join pg_class c on b.relfilenode = pg_relation_filenode(c.oid) where c.relname = 'bc'"
89
```

Eighty nine again: the whole table is back in the cache, paid for with real reads. On a server with sixty four gigabytes of cache in use, that is the part of a restart that people notice, and it is why a restart at nine in the morning feels so different from the same restart at three.

## A crash is not a restart

The statistics survive a clean stop because the server writes them on the way out. Stop it the way a power cut would and they do not.

```console runnable
$ pg_ctl -D rr -m immediate stop
waiting for server to shut down.... done
server stopped
```

```console runnable
$ pg_ctl -D rr -l rr.log -o "-p 5499 -k /home/learner/lab/rr-lab" start
waiting for server to start.... done
server started
```

```console runnable
$ tail -8 rr.log | sed -E 's/^[^]]+\] //' | grep -E 'not properly shut down|redo is not required|ready to accept'
LOG:  database system was not properly shut down; automatic recovery in progress
LOG:  redo is not required
LOG:  database system is ready to accept connections
```

The log says what happened: the system was not properly shut down, recovery ran, and in this case there was nothing to redo. Now compare the two numbers.

```console runnable
$ psql -tAq -c "select n_tup_ins || ' ' || (select count(*) from t) from pg_stat_user_tables where relname = 't'"
0 1000
```

A thousand rows are still there and the counter that said a thousand inserts says zero. That is the right trade: the rows are protected by the write ahead log and the counters are not, because losing a counter costs a plan and losing a row costs a customer. It is also worth knowing when you are reading statistics after an incident, because a table that looks untouched may simply have had its counters reset by the crash.

## The shutdown that does not finish

The default shutdown mode waits for every client to disconnect by itself. That is the right default for a server nobody is using and a trap for one somebody is. Hold a session open for thirty seconds.

```console runnable
$ rm -f held.out
```

```console runnable
$ ( psql -w -tAq -c "select pg_sleep(30)" > held.out 2>&1; echo "exit $?" >> held.out ) &
```

Now ask for a smart shutdown with a three second limit.

```console runnable
$ sleep 1; pg_ctl -D rr -m smart -t 3 stop; echo "exit $?"
waiting for server to shut down...... failed
pg_ctl: server does not shut down
HINT: The "-m fast" option immediately disconnects sessions rather than
waiting for session-initiated disconnection.
exit 1
```

The limit is how long the control program waits, not how long the server waits. The shutdown was requested, the server is refusing new connections and waiting for the held session, and the program gave up watching and told you about the option that would not have.

The held session is still running.

```console runnable
$ cat held.out; echo "held still running"
held still running
```

The server is still there, and the status command says so with an exit status of zero.

```console runnable
$ pg_ctl -D rr status > st.out 2>&1; echo "exit $?"; sed -E 's/PID: [0-9]+/PID: <pid>/' st.out
exit 0
pg_ctl: server is running (PID: <pid>)
/usr/lib/postgresql/18/bin/postgres "-D" "rr" "-p" "5499" "-k" "/home/learner/lab/rr-lab"
```

But it is not open for business. A new connection gets a message that says exactly what state the server is in.

```console runnable
$ psql -w -tAq -c "select 1" 2>&1 | head -1
psql: error: connection to server on socket "/home/learner/lab/rr-lab/.s.PGSQL.5499" failed: FATAL:  the database system is shutting down
```

So a smart shutdown with one forgotten session is the worst of both worlds: nobody new can connect and the server will not finish stopping. The way out is the fast mode, which disconnects sessions instead of waiting.

```console runnable
$ pg_ctl -D rr -l rr.log -o "-p 5499 -k /home/learner/lab/rr-lab" -m fast restart
waiting for server to shut down.... done
server stopped
waiting for server to start.... done
server started
```

The held session found out the way any client finds out.

```console runnable
$ sleep 0.5; cat held.out
FATAL:  terminating connection due to administrator command
server closed the connection unexpectedly
	This probably means the server terminated abnormally
	before or while processing the request.
connection to server was lost
exit 2
```

Its committed data is untouched, which is the whole point of the distinction between the modes.

```console runnable
$ psql -tAq -c "select count(*) from t"
1000
```

## A restart that does not come back

The reason to read `pending_restart` and then think, rather than reading it and immediately restarting, is that a restart is the moment every line in every configuration file is validated for the first time. A value that a reload ignored becomes a value the server has to accept.

Stop the cluster, and notice first that a reload needs a running server to signal.

```console runnable
$ pg_ctl -D rr -m fast stop
waiting for server to shut down.... done
server stopped
```

```console runnable
$ pg_ctl -D rr reload; echo "exit $?"
pg_ctl: PID file "rr/postmaster.pid" does not exist
Is server running?
exit 1
```

Now start it with a value that is legal as a number and impossible as a configuration.

```console runnable
$ pg_ctl -D rr -l rr2.log -o "-p 5499 -k /home/learner/lab/rr-lab -c max_connections=3" start; echo "exit $?"
waiting for server to start.... stopped waiting
pg_ctl: could not start server
Examine the log output.
exit 1
```

```console runnable
$ tail -1 rr2.log | sed -E 's/^[^]]+\] //'
postgres: "superuser_reserved_connections" (3) plus "reserved_connections" (0) must be less than "max_connections" (3)
```

The server refused to start, the control program says to look at the log, and the log says why in one line: the reserved connections have to leave room for somebody. Three connections with three reserved for superusers leaves nothing.

This is the failure mode that turns a two second restart into an incident. Nothing was wrong while the server was running, because the server was running on the values it started with. Start it again with the options it had.

```console runnable
$ pg_ctl -D rr -l rr.log -o "-p 5499 -k /home/learner/lab/rr-lab" start
waiting for server to start.... done
server started
```

## Four lines, two take effect

One reload, four parameters, two contexts. This is the shape of a real change.

```console runnable
$ psql -q -c "alter system set max_connections = 200"
```

```console runnable
$ psql -q -c "alter system set shared_buffers = '256MB'"
```

```console runnable
$ psql -q -c "alter system set log_min_duration_statement = '250ms'"
```

```console runnable
$ psql -q -c "alter system set max_wal_size = '2GB'"
```

```console runnable
$ N=$(wc -l < rr.log); pg_ctl -D rr reload; until [ "$(wc -l < rr.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) rr.log | sed -E 's/^[^]]+\] //'
server signaled
LOG:  received SIGHUP, reloading configuration files
LOG:  parameter "max_connections" cannot be changed without restarting the server
LOG:  parameter "shared_buffers" cannot be changed without restarting the server
LOG:  parameter "log_min_duration_statement" changed to "250ms"
LOG:  parameter "max_wal_size" changed to "2GB"
LOG:  configuration file "/home/learner/lab/rr-lab/rr/postgresql.auto.conf" contains errors; unaffected changes were applied
```

Four lines in the log for four parameters, and they sort themselves into the two kinds. Two cannot be changed without restarting the server. Two changed, and are named with their new values. Then the summary line, which is there because of the first two.

The column names the two that are waiting, and the `boot_val` column shows what they will be until the restart happens, which is also what they are now.

```console runnable
$ psql -c "select name, setting, boot_val, pending_restart from pg_settings where pending_restart order by name"
      name       | setting | boot_val | pending_restart 
-----------------+---------+----------+-----------------
 max_connections | 100     | 100      | t
 shared_buffers  | 16384   | 16384    | t
(2 rows)
```

The other two are in force already, reported in their own units: milliseconds for the duration threshold, megabytes for the write ahead log size.

```console runnable
$ psql -c "select name, setting, source from pg_settings where name in ('log_min_duration_statement','max_wal_size') order by name"
            name            | setting |       source       
----------------------------+---------+--------------------
 log_min_duration_statement | 250     | configuration file
 max_wal_size               | 2048    | configuration file
(2 rows)
```

## The same job in MySQL

MySQL draws the line in a different place, and mostly in the user's favour. There is no reload signal to speak of, because a global variable is set with a statement and takes effect at once. The parameter that is the textbook example of needing a restart in Postgres is dynamic here.

```console runnable
$ mysql -NB -e "select @@global.max_connections"
151
```

```console runnable
$ mysql -e "set global max_connections = 200"; echo "exit $?"
exit 0
```

```console runnable
$ mysql -NB -e "select @@global.max_connections"
200
```

```console runnable
$ mysql -NB -e "set global max_connections = 151; select @@global.max_connections"
151
```

That is `max_connections` changed on a running server in one statement, with no file, no signal and no restart. The equivalent in Postgres is the line that logged cannot be changed without restarting the server.

What MySQL has instead of contexts is a read only flag, and the variables that carry it are the ones decided when the data directory was created or when the server started.

```console runnable
$ mysql -e "set global innodb_page_size = 8192"; echo "exit $?"
ERROR 1238 (HY000) at line 1: Variable 'innodb_page_size' is a read only variable
exit 1
```

Error 1238 is the one to recognise. The page size is in the tablespace header, so changing it on a running server is not a question of restarting but of rebuilding.

The buffer pool is the interesting case, because it is the one place where MySQL does something Postgres cannot. Three variables describe it.

```console runnable
$ mysql -NB -e "select @@global.innodb_buffer_pool_size, @@global.innodb_buffer_pool_chunk_size, @@global.innodb_buffer_pool_instances"
67108864	67108864	1
```

What MySQL calls a flush is the closest thing it has to a reload, and there are several of them, each rereading one specific thing. The privilege tables, the log files and the table cache are three separate statements.

```console runnable
$ mysql -e "flush privileges"; echo "exit $?"
exit 0
```

```console runnable
$ mysql -e "flush logs"; echo "exit $?"
exit 0
```

```console runnable
$ mysql -e "flush tables"; echo "exit $?"
exit 0
```

None of those touches configuration, which is the difference worth holding on to: a Postgres reload is one signal that rereads everything, and a MySQL flush is one statement that rereads one thing.

For the rest of the comparison we need a server of our own, because the next two experiments change a running server and the course server is shared. Initialising a data directory takes a few seconds and writes its account of itself to the error log rather than to the terminal.

```console runnable
$ /usr/sbin/mysqld --initialize-insecure --datadir=/home/learner/lab/rr-lab/my2 --log-error=/home/learner/lab/rr-lab/my2.log; echo "exit $?"
exit 0
```

```console runnable
$ ls /home/learner/lab/rr-lab/my2 | wc -l
22
```

Start it on a port and socket of its own, with the X protocol turned off so it cannot collide.

```console runnable
$ /usr/sbin/mysqld --datadir=/home/learner/lab/rr-lab/my2 --port=3399 --socket=/home/learner/lab/rr-lab/my2.sock --mysqlx=0 --log-error=/home/learner/lab/rr-lab/my2.log --pid-file=/home/learner/lab/rr-lab/my2.pid &
```

```console runnable
$ until [ -S /home/learner/lab/rr-lab/my2.sock ]; do sleep 0.2; done; sleep 0.5; echo "listening"
listening
```

```console runnable
$ mysql --socket=/home/learner/lab/rr-lab/my2.sock -u root -NB -e "select @@port, @@global.max_connections"
3399	151
```

Now the statement Postgres has no equivalent of at all. MySQL can be told to restart itself from a SQL connection.

```console runnable
$ mysql --socket=/home/learner/lab/rr-lab/my2.sock -u root -e "restart"; echo "exit $?"
ERROR 3707 (HY000) at line 1: Restart server failed (mysqld is not managed by supervisor process).
exit 1
```

On this server it refuses, and the reason is the useful part: the statement works by exiting with a status that tells a supervisor to start the server again, so it needs a supervisor. Started by hand, as this one was, there is nobody to do the starting, and the server sensibly declines to stop. Under systemd or the wrapper script it would work, and that is a real operational difference: a MySQL restart can be driven from a client, and a Postgres restart cannot.

```console runnable
$ mysql --socket=/home/learner/lab/rr-lab/my2.sock -u root -NB -e "select @@port"
3399
```

And the buffer pool resize, which is the thing Postgres genuinely cannot do.

```console runnable
$ mysql --socket=/home/learner/lab/rr-lab/my2.sock -u root -NB -e "select @@global.innodb_buffer_pool_size"
67108864
```

```console runnable
$ mysql --socket=/home/learner/lab/rr-lab/my2.sock -u root -e "set global innodb_buffer_pool_size = 134217728"; echo "exit $?"
exit 0
```

```console runnable
$ mysql --socket=/home/learner/lab/rr-lab/my2.sock -u root -NB -e "select @@global.innodb_buffer_pool_size"
134217728
```

Sixty four megabytes to a hundred and twenty eight on a running server, in one statement. The Postgres equivalent is `shared_buffers`, which is the fourteen parameters of shared memory sized once at startup, and the restart is not negotiable. If you have been wondering why Postgres tuning guides are so insistent about getting `shared_buffers` right the first time, this is why.

Shut it down the way it was started, by hand.

```console runnable
$ mysqladmin --socket=/home/learner/lab/rr-lab/my2.sock -u root shutdown; echo "exit $?"
exit 0
```

```console runnable
$ sleep 1; ls -l /home/learner/lab/rr-lab/my2.sock 2>&1 | tail -1
ls: cannot access '/home/learner/lab/rr-lab/my2.sock': No such file or directory
```

And the course server is where it was, which is the point of having done all that somewhere else.

```console runnable
$ mysql -NB -e "select @@port, @@global.max_connections"
3306	151
```

## And in SQLite

With no server there is nothing to signal, and the question becomes which pragmas live in the file and which live in the connection. Two pragmas make the distinction visible without any configuration at all.

```console runnable
$ sqlite3 rr.db "create table t (a int); insert into t values (1)"
```

The schema version is four bytes in the database header, incremented by every change to the schema. It is the file's own answer to the question of whether anything changed, and every process reads the same number.

```console runnable
$ sqlite3 rr.db "pragma schema_version"
1
```

```console runnable
$ sqlite3 rr.db "create table u (b int)"
```

```console runnable
$ sqlite3 rr.db "pragma schema_version"
2
```

Foreign keys are the other kind. Turning them on affects the connection that asked, and nothing else.

```console runnable
$ sqlite3 rr.db "pragma foreign_keys = on; pragma foreign_keys"
1
```

A second process gets the default, which is off, because the setting was never written anywhere.

```console runnable
$ sqlite3 rr.db "pragma foreign_keys"
0
```

That is the SQLite version of a parameter with a context of `user`, and it is the single most common cause of foreign keys that are declared and not enforced: every connection has to ask, including every connection a pooling library opens on your behalf.

## Back on the packaged cluster

The wrapper has the same three verbs, and the reload is the one that needs no privileges beyond being allowed to signal the cluster's own process, which the wrapper arranges.

```console runnable
$ sudo pg_ctlcluster 18 main reload; echo "exit $?"
exit 0
```

It reports nothing, because the signal was delivered, which is all it knows. Reading the result is a query, as it has been throughout: the parameter is at its default and the configuration load time is later than the start time, so this server has been reloaded at least once since it started.

```console runnable
$ psql -h /var/run/postgresql -p 5432 -tAq -c "select current_setting('statement_timeout'), pg_conf_load_time() > pg_postmaster_start_time()" postgres
0|t

[rc 0]
```

## What to remember

The context column of `pg_settings` answers the question before you type anything: `user` and `superuser` need nothing, `sighup` needs a reload, `postmaster` needs a restart, `backend` and `superuser-backend` can only be set as a connection is made, and `internal` cannot be set at all.

A reload is one signal. The function `pg_reload_conf()`, a SIGHUP to the process id in the first line of `postmaster.pid`, and `pg_ctl reload` are three spellings of the same thing, and all three return before the server has finished acting.

The same signal rereads the authentication file and the user name map, which is why granting or revoking access costs no outage.

A line in the authentication file that does not parse makes the server keep the whole previous version of the file. The view `pg_hba_file_rules` reads the file rather than the running rules, so it will show you the mistake and will not show you what is in force.

The log line saying a parameter cannot be changed without restarting the server is always followed by one saying the configuration file contains errors and unaffected changes were applied. That second line is not about a broken file.

The `pending_restart` column is the answer to whether you are done. It is set by a reload that could not apply a change, and it is cleared by a restart, or by a reload that reads a value equal to the one in force. Removing the line is not reliable: it cleared the flag for `max_connections` and did not for `archive_mode`.

A restart keeps the statistics and loses the buffer cache. An immediate stop, and a crash, lose the statistics and keep the data.

A smart shutdown waits for every session to disconnect by itself and refuses new ones in the meantime, so one forgotten session turns a shutdown into an outage. The timeout limits how long `pg_ctl` waits, not how long the server does.

A restart is when every value in every file is validated for the first time, so a reload that reported nothing can still be hiding a server that will not start.

MySQL sets most global variables with a statement and no restart, including the buffer pool size, and reports the ones it cannot with error 1238. Its `restart` statement needs a supervisor to do the starting, and Postgres has no equivalent at all.

```quiz
id: rr-q1
question: You need to raise max_connections on a server with users on it. Which sequence tells you what the change will cost before you make it?
options:
  - text: Read the context column of pg_settings for max_connections, see postmaster, and schedule a restart.
    correct: true
  - text: Write the line, reload, and read pending_restart to find out whether a restart is needed.
    why: That works, but it finds out after the fact. The context column answers the same question before anything is written, which is the difference between planning a window and discovering you need one.
  - text: Try set max_connections = 200 in a session and see whether it is refused.
    why: A refusal in a session only tells you the parameter is not user settable. It does not distinguish a reload from a restart, since both sighup and postmaster parameters are refused the same way.
  - text: Reload and check whether the value changed, because a reload applies everything it can.
    why: A reload does apply everything it can, and for this parameter it applies nothing while reporting that unaffected changes were applied. The value not changing is the symptom, not the diagnosis.
explain: the context column is the answer in advance and pending_restart is the answer afterwards
```

```quiz
id: rr-q2
question: A reload logs one line saying a parameter cannot be changed without restarting the server, and a second saying the configuration file contains errors and unaffected changes were applied. What is wrong with the file?
options:
  - text: Nothing. The second line is the server reporting that one line could not be acted on, and every other change in the file was applied.
    correct: true
  - text: There is a syntax error somewhere else in the file, which the reload found at the same time.
    why: A real syntax error produces its own message naming the file, the line and the token, and then nothing at all is applied. Here the other changes were applied, which proves the file parsed.
  - text: The parameter name is misspelled, which is why the server could not change it.
    why: An unrecognised name produces a message saying so by name. This message names the parameter correctly and says it cannot be changed without a restart, which is a statement about the parameter rather than the spelling.
  - text: The file has a value the parameter cannot accept, and the server rejected the whole file.
    why: An impossible value produces a message about an invalid value with a hint listing the valid ones. It also would not stop the other changes, since a reload is not all or nothing once the file parses.
explain: the word errors in that summary line covers a parameter that needs a restart, and it appears whenever one does
```

```quiz
id: rr-q3
question: A new line in pg_hba.conf has a misspelled authentication method. The reload has happened. What is the state of the server?
options:
  - text: Running the previous version of the file, with every rule it had before still in force, and a log line saying the file was not reloaded.
    correct: true
  - text: Running the new file with the bad line skipped and every other rule applied.
    why: That is how postgresql.conf behaves for a parameter it cannot apply, and it is not how the authentication file behaves. One bad line means none of the file is installed.
  - text: Refusing every connection, because the authentication rules could not be loaded.
    why: The rules that were already loaded stay loaded. A server that threw away its rules on a bad reload would be far more dangerous than one that kept them.
  - text: Running the new file, since pg_hba_file_rules shows the new rules with one error row.
    why: That view reads the file from disk rather than the running rules, which is exactly the trap. Eight rows in the view and seven rules in force is a normal state after a failed reload.
explain: the authentication file is all or nothing, and pg_hba_file_rules reads the file rather than what is in force
```

```quiz
id: rr-q4
question: pending_restart is true for archive_mode. You decide not to make the change after all, so you run alter system reset archive_mode and reload. What does the column say?
options:
  - text: Still true, because the flag is cleared by reading a value equal to the running one, and removing the line reads no value.
    correct: true
  - text: False, because the file no longer mentions the parameter and there is nothing left to apply.
    why: That is what happens for max_connections, which is why the behaviour is so confusing. For archive_mode the flag survives the removal, and alter system reset all does not clear it either.
  - text: False, because alter system reset logs the parameter as removed from the configuration file and reset to default.
    why: That log line appears for a parameter whose value actually moved. A postmaster parameter that never took effect has nothing to move, so the reload logs nothing at all and the flag stays.
  - text: True, but only until the next reload, which will notice the file and the server agree.
    why: Further reloads make no difference. Nothing in the file names the parameter, so no reload will ever read a value for it to compare.
explain: write the value the server is already running to clear the flag, or accept that a restart is owed
```

```quiz
id: rr-q5
question: Which of these does a clean restart discard?
options:
  - text: The contents of the buffer cache, so the next query for each table reads it from disk again.
    correct: true
  - text: The cumulative statistics in pg_stat_user_tables, which are counted from the last restart.
    why: A clean shutdown writes the statistics out and the next start reads them back. It is an immediate stop or a crash that discards them.
  - text: Rows inserted by committed transactions that had not been checkpointed.
    why: Those are protected by the write ahead log, which is the entire point of it. Committed data survives a restart, an immediate stop and a power cut alike.
  - text: Settings written by alter system, which live in shared memory until a checkpoint.
    why: They live in postgresql.auto.conf on disk, which is a file like any other. A restart is the thing that applies them rather than the thing that loses them.
explain: a restart keeps the data and the statistics and loses the cache, which is the cost people underestimate
```

```quiz
id: rr-q6
question: pg_ctl -m smart -t 3 stop returns after a few seconds with an exit status of 1 and the message that the server does not shut down. One session is running a long query. What is true now?
options:
  - text: The shutdown is still in progress, new connections are refused with a message saying the system is shutting down, and the long query is still running.
    correct: true
  - text: The shutdown was cancelled when the timeout expired, so the server is serving normally again.
    why: The timeout limits how long the control program waits, not how long the server waits. The request was delivered and the server is still acting on it.
  - text: The long query was cancelled at the three second mark and the server is finishing its shutdown.
    why: That is what the fast mode does. The smart mode waits for sessions to disconnect by themselves, for as long as that takes.
  - text: The server has stopped, and the exit status reflects only that pg_ctl stopped watching.
    why: The status command immediately afterwards reports the server running with its process id, which is how you can tell the difference between a slow shutdown and a finished one.
explain: a smart shutdown with one forgotten session refuses new work and never finishes, and the fix is the fast mode
```

```quiz
id: rr-q7
question: A line setting shared_buffers to an impossible value has been in postgresql.conf for a month. Nothing has gone wrong. Why, and when does it?
options:
  - text: Another source overrides it, so the losing line is never validated, and the server will fail to start the day the override is removed or the server is restarted onto that line.
    correct: true
  - text: Reloads do not validate postmaster parameters at all, so the value will be rejected at the next reload once someone looks.
    why: A reload does validate a line it would otherwise apply. A winning bad value produces an invalid value message at the reload. It is the losing line that goes unchecked.
  - text: The value was clamped to the nearest legal one when the line was written, so there is nothing impossible left in the file.
    why: Nothing rewrites a configuration file. An out of range value is refused with the valid range in brackets rather than clamped, and only when the line is the one being applied.
  - text: shared_buffers is validated only by initdb, so a bad value in the file cannot stop a server that already has a data directory.
    why: It is validated every time the server reads a value for it, which includes every start. A start is exactly when a bad value becomes a server that will not come back.
explain: a line that never wins is never validated, so a restart is the first moment every file is fully checked
```

```quiz
id: rr-q8
question: Which spelling of a reload reports what the server actually did with the new configuration?
options:
  - text: None of them. All three deliver a signal and return, and the result is in the log and in pg_settings.
    correct: true
  - text: pg_ctl reload, which prints server signaled and then the parameters it applied.
    why: It prints server signaled and nothing else. The two words describe the signal, not the outcome.
  - text: select pg_reload_conf(), which returns true when the configuration was applied and false when it was not.
    why: It returns true when the signal was sent. A reload that applied nothing at all still returns true.
  - text: kill -HUP on the postmaster, which writes the result to the terminal that sent it.
    why: A signal carries no reply channel. The sending process learns only whether the signal was delivered.
explain: every spelling returns before the server has acted, which is why reading a reload means waiting for the log to grow
```

```quiz
id: rr-q9
question: You need to raise the buffer pool or cache size on a running production server. What is possible?
options:
  - text: In MySQL, one statement setting innodb_buffer_pool_size, applied at once. In Postgres, nothing short of a restart.
    correct: true
  - text: In both, one statement, since both engines size their cache dynamically.
    why: Postgres allocates shared memory once at startup and shared_buffers has a context of postmaster. There is no statement, no signal and no reload that changes it.
  - text: In neither, since the cache is part of the shared memory segment in both engines.
    why: MySQL is one process with a thread per connection and no shared memory segment at all, so its buffer pool is ordinary private memory that can be grown in chunks while it runs.
  - text: In Postgres with a reload, since shared_buffers is listed under Resource Usage rather than File Locations.
    why: The category is only a grouping for the sample file. The context column is what decides, and for every one of the fourteen memory parameters it reads postmaster.
explain: MySQL resizes its buffer pool on a running server and Postgres sizes shared memory once, which is why that setting gets so much attention up front
```

```task
id: rr-one
title: "One of each, and the column that tells you"
goal: |
  Make a cluster of your own, apply one reloadable parameter and one that needs a restart, and record what the server said at each step. Write four files.

  1. `applied.txt` -- one line with two fields, the value and the `source` of `statement_timeout` after `alter system` has set it to seven seconds and the configuration has been reloaded.
  2. `pending.txt` -- one line with two fields, the name of the parameter waiting for a restart after `alter system` has set `wal_level` to `logical` and the configuration has been reloaded, and the value still in force.
  3. `sticky.txt` -- one line with two fields, how many parameters are still waiting after `alter system reset wal_level` and another reload, and the name of the one that is.
  4. `cleared.txt` -- one line with two fields, how many are waiting once the file names the value the server is actually running, and the value of `wal_level` after a restart that takes `logical`.
folder: /home/learner/lab/rr-lab/one
setup: |
  mkdir -p /home/learner/lab/rr-lab/one
  rm -f /home/learner/lab/rr-lab/one/applied.txt /home/learner/lab/rr-lab/one/pending.txt /home/learner/lab/rr-lab/one/sticky.txt /home/learner/lab/rr-lab/one/cleared.txt
hints:
  - 'The source column of pg_settings reads configuration file for anything in any file, including the one alter system writes.'
  - 'A parameter waiting for a restart has pending_restart true, and the setting column still shows the value the server is running rather than the one in the file.'
  - 'Taking the line out again does not clear the column for this parameter, which is the point of the third file.'
  - 'Writing the value the server is already running does clear it, and wal_level on a fresh cluster is replica.'
checks:
  - name: the reloadable parameter is in force
    run: cd /home/learner/lab/rr-lab/one && test -s applied.txt && cat applied.txt
    expect: |
      7s configuration file
  - name: one parameter waiting and the value still in force
    run: cd /home/learner/lab/rr-lab/one && test -s pending.txt && cat pending.txt
    expect: |
      wal_level replica
  - name: removing the line does not clear the column
    run: cd /home/learner/lab/rr-lab/one && test -s sticky.txt && cat sticky.txt
    expect: |
      1 wal_level
  - name: writing the running value clears it, and the restart takes the change
    run: cd /home/learner/lab/rr-lab/one && test -s cleared.txt && cat cleared.txt
    expect: |
      0 logical
solution: |
  cd /home/learner/lab/rr-lab/one
  rm -f applied.txt pending.txt sticky.txt cleared.txt
  if [ -f c/postmaster.pid ]; then pg_ctl -D c -m immediate stop > /dev/null; fi
  rm -rf c c.log
  initdb -D c -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  pg_ctl -D c -l c.log -o "-p 5501 -k /home/learner/lab/rr-lab/one" start > /dev/null
  export PGHOST=/home/learner/lab/rr-lab/one PGPORT=5501 PGDATABASE=postgres
  psql -q -c "alter system set statement_timeout = '7s'"
  psql -tAq -c "select pg_reload_conf()" > /dev/null
  sleep 0.5
  psql -tAq -c "select current_setting('statement_timeout') || ' ' || source from pg_settings where name = 'statement_timeout'" > applied.txt
  psql -q -c "alter system set wal_level = logical"
  psql -tAq -c "select pg_reload_conf()" > /dev/null
  sleep 0.5
  psql -tAq -c "select name || ' ' || setting from pg_settings where pending_restart" > pending.txt
  psql -q -c "alter system reset wal_level"
  psql -tAq -c "select pg_reload_conf()" > /dev/null
  sleep 0.5
  psql -tAq -c "select count(*) || ' ' || max(name) from pg_settings where pending_restart" > sticky.txt
  psql -q -c "alter system set wal_level = replica"
  psql -tAq -c "select pg_reload_conf()" > /dev/null
  sleep 0.5
  W=$(psql -tAq -c "select count(*) from pg_settings where pending_restart")
  psql -q -c "alter system set wal_level = logical"
  pg_ctl -D c -l c.log -o "-p 5501 -k /home/learner/lab/rr-lab/one" -m fast restart > /dev/null
  psql -tAq -c "select '$W ' || current_setting('wal_level')" > cleared.txt
  pg_ctl -D c -m fast stop > /dev/null
```

```task
id: rr-hba
title: "A reload that is not only parameters"
goal: |
  Put a rule in the authentication file that refuses one role, prove it works, then break the file and prove the server kept the rules it had. Write four files.

  1. `reject.txt` -- one number, the exit status of a psql that a reject rule matched.
  2. `notreloaded.txt` -- one number, how many lines the reload logged saying the file was not reloaded, after a line with a misspelled authentication method was appended.
  3. `rules.txt` -- one line with two fields, how many rows `pg_hba_file_rules` has at that point and how many of them carry an error.
  4. `still.txt` -- one line with two fields, the exit status of the rejected role and the answer the good role gets, both tried after the bad line went in.
folder: /home/learner/lab/rr-lab/hba
setup: |
  mkdir -p /home/learner/lab/rr-lab/hba
  rm -f /home/learner/lab/rr-lab/hba/reject.txt /home/learner/lab/rr-lab/hba/notreloaded.txt /home/learner/lab/rr-lab/hba/rules.txt /home/learner/lab/rr-lab/hba/still.txt
hints:
  - 'The rules are first match wins, so a rule that refuses somebody has to go at the top of the file rather than the bottom.'
  - 'A reject rule needs a host line and an address, so the connection has to be made over TCP to 127.0.0.1 rather than over the socket.'
  - 'Count the log lines before the reload and read only the new ones, because the file has a lot of comments and no parameter changed.'
  - 'pg_hba_file_rules reads the file rather than the running rules, which is why it can report eight rows while seven are in force.'
checks:
  - name: the rejected role cannot connect
    run: cd /home/learner/lab/rr-lab/hba && test -s reject.txt && cat reject.txt
    expect: |
      2
  - name: the server refused the whole file
    run: cd /home/learner/lab/rr-lab/hba && test -s notreloaded.txt && cat notreloaded.txt
    expect: |
      1
  - name: the view shows the file, error and all
    run: cd /home/learner/lab/rr-lab/hba && test -s rules.txt && cat rules.txt
    expect: |
      8 1
  - name: the previous rules are still in force
    run: cd /home/learner/lab/rr-lab/hba && test -s still.txt && cat still.txt
    expect: |
      2 1
solution: |
  cd /home/learner/lab/rr-lab/hba
  rm -f reject.txt notreloaded.txt rules.txt still.txt
  if [ -f c/postmaster.pid ]; then pg_ctl -D c -m immediate stop > /dev/null; fi
  rm -rf c c.log
  initdb -D c -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  pg_ctl -D c -l c.log -o "-p 5502 -k /home/learner/lab/rr-lab/hba" start > /dev/null
  export PGHOST=/home/learner/lab/rr-lab/hba PGPORT=5502 PGDATABASE=postgres
  psql -q -c "create role blocked login"
  printf 'host all blocked 127.0.0.1/32 reject\n' > c/hba.new
  cat c/pg_hba.conf >> c/hba.new
  mv c/hba.new c/pg_hba.conf
  psql -tAq -c "select pg_reload_conf()" > /dev/null
  sleep 0.5
  psql -h 127.0.0.1 -U blocked -w -tAq -c "select 1" postgres > /dev/null 2>&1
  echo "$?" > reject.txt
  N=$(wc -l < c.log)
  printf "host all all 127.0.0.3/32 nosuchmethod\n" >> c/pg_hba.conf
  psql -tAq -c "select pg_reload_conf()" > /dev/null
  sleep 0.8
  tail -n +$((N + 1)) c.log | grep -c "was not reloaded" > notreloaded.txt
  psql -tAq -c "select count(*) || ' ' || count(error) from pg_hba_file_rules" > rules.txt
  psql -h 127.0.0.1 -U blocked -w -tAq -c "select 1" postgres > /dev/null 2>&1
  R=$?
  G=$(psql -h 127.0.0.1 -U learner -w -tAq -c "select 1" postgres)
  echo "$R $G" > still.txt
  pg_ctl -D c -m fast stop > /dev/null
```

```task
id: rr-cost
title: "What a restart costs"
goal: |
  Measure the two things a restart and a crash take away from a running server, and what a smart shutdown does with a session that will not leave. Write four files.

  1. `clean.txt` -- one line with two fields, the `n_tup_ins` counter for a table of twenty thousand rows and the number of rows in it, both read after a clean restart.
  2. `cache.txt` -- one line with two fields, how many of that table's pages are in shared memory immediately after the restart and how many after one query has read it.
  3. `crash.txt` -- one line with two fields, the same counter and the same row count after an immediate stop and a start.
  4. `held.txt` -- one line with two fields, the exit status of a smart shutdown with a three second limit while one session is sleeping, and the exit status of a status check immediately afterwards.
folder: /home/learner/lab/rr-lab/cost
setup: |
  mkdir -p /home/learner/lab/rr-lab/cost
  rm -f /home/learner/lab/rr-lab/cost/clean.txt /home/learner/lab/rr-lab/cost/cache.txt /home/learner/lab/rr-lab/cost/crash.txt /home/learner/lab/rr-lab/cost/held.txt
hints:
  - 'pg_buffercache is the extension that lists shared memory page by page, and joining it to pg_class on pg_relation_filenode is how to count one table.'
  - 'Create the table with autovacuum_enabled off so that nothing touches it between the insert and the measurement.'
  - 'Read the cache count before any query that reads the table, because counting the rows is itself enough to load every page.'
  - 'Put the sleeping session in the background with an ampersand and give it a second to connect before asking for the shutdown.'
checks:
  - name: a clean restart keeps the statistics
    run: cd /home/learner/lab/rr-lab/cost && test -s clean.txt && cat clean.txt
    expect: |
      20000 20000
  - name: and loses the cache until something reads the table
    run: cd /home/learner/lab/rr-lab/cost && test -s cache.txt && cat cache.txt
    expect: |
      0 89
  - name: a crash keeps the rows and loses the counters
    run: cd /home/learner/lab/rr-lab/cost && test -s crash.txt && cat crash.txt
    expect: |
      0 20000
  - name: a smart shutdown gives up and the server stays
    run: cd /home/learner/lab/rr-lab/cost && test -s held.txt && cat held.txt
    expect: |
      1 0
solution: |
  cd /home/learner/lab/rr-lab/cost
  rm -f clean.txt cache.txt crash.txt held.txt
  if [ -f c/postmaster.pid ]; then pg_ctl -D c -m immediate stop > /dev/null; fi
  rm -rf c c.log held.out
  initdb -D c -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  pg_ctl -D c -l c.log -o "-p 5503 -k /home/learner/lab/rr-lab/cost" start > /dev/null
  export PGHOST=/home/learner/lab/rr-lab/cost PGPORT=5503 PGDATABASE=postgres
  psql -q -c "create extension pg_buffercache"
  psql -q -c "create table t (a int) with (autovacuum_enabled = off)"
  psql -q -c "insert into t select generate_series(1, 20000)"
  pg_ctl -D c -l c.log -o "-p 5503 -k /home/learner/lab/rr-lab/cost" -m fast restart > /dev/null
  B=$(psql -tAq -c "select count(*) from pg_buffercache b join pg_class c on b.relfilenode = pg_relation_filenode(c.oid) where c.relname = 't'")
  psql -tAq -c "select n_tup_ins || ' ' || (select count(*) from t) from pg_stat_user_tables where relname = 't'" > clean.txt
  A=$(psql -tAq -c "select count(*) from pg_buffercache b join pg_class c on b.relfilenode = pg_relation_filenode(c.oid) where c.relname = 't'")
  echo "$B $A" > cache.txt
  pg_ctl -D c -m immediate stop > /dev/null
  pg_ctl -D c -l c.log -o "-p 5503 -k /home/learner/lab/rr-lab/cost" start > /dev/null
  psql -tAq -c "select n_tup_ins || ' ' || (select count(*) from t) from pg_stat_user_tables where relname = 't'" > crash.txt
  ( psql -w -tAq -c "select pg_sleep(30)" > held.out 2>&1 ) &
  sleep 1
  pg_ctl -D c -m smart -t 3 stop > /dev/null 2>&1
  H=$?
  pg_ctl -D c status > /dev/null 2>&1
  echo "$H $?" > held.txt
  pg_ctl -D c -m fast stop > /dev/null
```
