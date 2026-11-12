---
id: connections-and-pooling
title: "Connections and pooling"
summary: "What a connection costs, the three limits that refuse one, and what a pooler changes about both."
minutes: 55
objectives:
  - "Measure what one idle connection costs in processes, memory and milliseconds."
  - "Set a per role, a per database and a server wide connection limit, and recognise each refusal message."
  - "Explain why `max_connections` needs a restart and what the two reserve settings hold back."
  - "Run pgbouncer in front of this server and read `show pools` while clients queue."
  - "Say what transaction pooling breaks, and what MySQL and SQLite do instead."
---

Every view in this module so far has been read from a connection. This lesson is about the connection itself: what it is on this server, what it costs, how many you get, and what to do when your application wants more than that.

## One process per connection

PostgreSQL serves each connection from its own operating system process. Not a thread, not an entry in an event loop. A process, forked by the postmaster when the connection arrives, which exits when the client goes away. That one fact is behind every number in this lesson, and it is the reason a pooler exists at all.

The settings that count processes are all in the same place.

```console runnable
$ psql -c "select name, setting, context from pg_settings where name in ('max_connections', 'superuser_reserved_connections', 'reserved_connections', 'max_worker_processes', 'autovacuum_max_workers', 'max_wal_senders') order by name"
              name              | setting |  context   
--------------------------------+---------+------------
 autovacuum_max_workers         | 3       | sighup
 max_connections                | 100     | postmaster
 max_wal_senders                | 10      | postmaster
 max_worker_processes           | 8       | postmaster
 reserved_connections           | 0       | postmaster
 superuser_reserved_connections | 3       | postmaster
(6 rows)
```

Six settings and five of them say `postmaster`, which [[configuration]] explains is the context that means a restart. `max_connections` is the headline: a hundred client connections on this server and not one more. The two reserved settings carve slots out of that hundred rather than adding to it, which the section after next measures. `max_worker_processes` is a separate pool for parallel workers and extensions, so the eight workers [[parallel-query-and-jit]] uses are not competing with your clients for the hundred. `max_wal_senders` is its own pool too, and `autovacuum_max_workers` is the one setting here that only needs a reload.

A server with nobody connected is not a server with no processes.

```console runnable
$ psql -c "select backend_type, count(*) as processes from pg_stat_activity group by 1 order by 1"
         backend_type         | processes 
------------------------------+-----------
 autovacuum launcher          |         1
 background writer            |         1
 checkpointer                 |         1
 client backend               |         1
 io worker                    |         3
 logical replication launcher |         1
 walwriter                    |         1
(7 rows)
```

Seven kinds of process and only one of them is a client, which is the session doing the reading. The other six are the server's own, as the previous lessons described them, and the three io workers are what asynchronous I/O is done by on this release. None of them is a connection and none of them counts against `max_connections`.

The counter that does count connections is in `pg_stat_database`.

```console runnable
$ psql -c "select numbackends, (select count(*) from pg_stat_activity where backend_type = 'client backend') as client_backends, (select count(*) from pg_stat_activity) as all_backends from pg_stat_database where datname = current_database()"
 numbackends | client_backends | all_backends 
-------------+-----------------+--------------
           1 |               1 |            9
(1 row)
```

One backend in this database, one client backend on the whole server, nine processes in the view. A monitoring query that reads `numbackends` is counting client connections to that one database. A query that counts rows in `pg_stat_activity` is counting processes, which is a different number and always larger.

Watch what happens to the process table when one client connects. The connection here is a background psql that runs a statement and then holds the session open while a shell sleep keeps its input pipe from closing, which is the sleeper pattern from the second lesson of this module.

```console runnable
$ N1=$(ps -eo args | grep -c "^postgres: 18/main") ; ((printf 'select 1;\n'; sleep 25) | PGAPPNAME=cn-one psql -q > /dev/null 2>&1 &) ; until psql -tAq -c "select count(*) from pg_stat_activity where application_name = 'cn-one' and state = 'idle'" | grep -qx 1; do sleep 0.1; done ; N2=$(ps -eo args | grep -c "^postgres: 18/main") ; echo "postgres processes before $N1 and after $N2"
postgres processes before 8 and after 9
```

Eight processes before and nine after. The ninth is the fork, and it has a title that says who it belongs to.

```console runnable
$ ps -o args= -p $(psql -tAq -c "select pid from pg_stat_activity where application_name = 'cn-one'")
postgres: 18/main: learner learner [local] idle
```

The process title carries the cluster, the database, the user, where the client came from and what the session is doing, which is why `ps` on a PostgreSQL server is almost readable as a session list. The view says the same thing with more columns.

```console runnable
$ psql -c "select application_name, backend_type, state, client_addr is null as over_the_socket, wait_event_type, wait_event from pg_stat_activity where application_name = 'cn-one'"
 application_name |  backend_type  | state | over_the_socket | wait_event_type | wait_event 
------------------+----------------+-------+-----------------+-----------------+------------
 cn-one           | client backend | idle  | t               | Client          | ClientRead
(1 row)
```

An idle session waiting for its next statement, over the Unix socket, waiting on `ClientRead`. That is the normal state of almost every connection in a pool that is bigger than its workload, and it is doing nothing at all.

## What one costs

Doing nothing is not free. The process has a private memory footprint.

```console runnable
$ awk '/^(VmRSS|RssAnon|RssFile|RssShmem):/ {printf "%-10s %d MB\n", $1, int(($2 + 2048) / 4096) * 4}' /proc/$(psql -tAq -c "select pid from pg_stat_activity where application_name = 'cn-one'")/status
VmRSS:     16 MB
RssAnon:   4 MB
RssFile:   8 MB
RssShmem:  4 MB
```

The numbers are rounded to the nearest four megabytes because the exact figures move between runs, and the split is what matters rather than the total. `RssFile` is the executable and the shared libraries, which every backend maps and none of them duplicates. `RssShmem` is the part of shared buffers this process has touched, which is shared with every other backend. `RssAnon` is the only part that is really this connection's own: a few megabytes of catalog caches, query memory and plan caches. A server with a thousand idle connections is not using sixteen gigabytes. It is using a few gigabytes of private memory and a lot of process table entries, which is bad enough.

Most of that private memory has a name.

```console runnable
$ psql -c "select count(*) > 100 as over_a_hundred_contexts, round(sum(total_bytes) / 1024.0 / 1024.0, 1) between 1 and 2 as one_or_two_megabytes, count(*) filter (where name = 'CacheMemoryContext') as the_catalog_cache from pg_backend_memory_contexts"
 over_a_hundred_contexts | one_or_two_megabytes | the_catalog_cache 
-------------------------+----------------------+-------------------
 t                       | t                    |                 1
(1 row)
```

Over a hundred memory contexts in a session that has run one statement, a megabyte or two in total, and the largest of them is the catalog cache. That is per connection, it grows as the session touches more tables, and nothing shrinks it until the connection goes away. Then the backend is terminated and the memory with it.

```console runnable
$ psql -c "select count(pg_terminate_backend(pid)) as stopped from pg_stat_activity where application_name = 'cn-one'"
 stopped 
---------
       1
(1 row)
```

The other cost is time, and it is the one that decides whether you need a pooler. Connecting means a fork, an authentication exchange, a catalog read for the role and the database, and the setup of all those contexts. Here is forty connections that each run one trivial statement, against one connection that runs a statement over forty rows.

```console runnable
$ A=$(date +%s%N) ; for Q in $(seq 1 40); do psql -q -tAc "select 1" > /dev/null; done ; B=$(date +%s%N) ; psql -q -tAc "select count(*) from generate_series(1, 40)" > /dev/null ; C=$(date +%s%N) ; echo "forty connections cost more than ten times one connection: $([ $((B - A)) -gt $((10 * (C - B))) ] && echo yes || echo no)" ; echo "one connection costs under twenty five milliseconds: $([ $(((B - A) / 40000000)) -lt 25 ] && echo yes || echo no)"
forty connections cost more than ten times one connection: yes
one connection costs under twenty five milliseconds: yes
```

Both facts are measured rather than quoted, because the exact milliseconds depend on what else the machine is doing. On this machine a connection costs about eleven milliseconds and the forty statements inside one connection cost about ten milliseconds in total. That is the whole argument for pooling in one line: for a web request that runs three quick queries, opening the connection is the expensive part.

## What the server records about a session

`pg_stat_database` keeps four counters about how sessions end, and they are easy to misread because three of them are almost always zero.

```console runnable
$ psql -q -c "select pg_stat_reset()" > /dev/null ; psql -c "select sessions, sessions_abandoned, sessions_fatal, sessions_killed from pg_stat_database where datname = current_database()"
 sessions | sessions_abandoned | sessions_fatal | sessions_killed 
----------+--------------------+----------------+-----------------
        1 |                  0 |              0 |               0
(1 row)
```

One session since the reset, which is the session that did the reset: it had already finished by the time the next connection read the counter. Each psql invocation in this lesson is one session, so the number goes up by one per command.

```console runnable
$ psql -c "select sessions, round(session_time) > 0 as some_session_time, round(active_time) > 0 as some_active_time, idle_in_transaction_time = 0 as nothing_idle_in_transaction from pg_stat_database where datname = current_database()"
 sessions | some_session_time | some_active_time | nothing_idle_in_transaction 
----------+-------------------+------------------+-----------------------------
        2 | t                 | t                | t
(1 row)
```

The three time columns are cumulative milliseconds, so `session_time` is how long sessions have been connected to this database in total and `active_time` is how much of that was spent running statements. The difference between the two is the server waiting for a client, which on a connection pool that is mostly idle is nearly all of it. `idle_in_transaction_time` is the one worth an alert, because a connection that holds a transaction open while it waits for its client is holding back [[mvcc-and-vacuum]] as well.

The other three counters are about how a session ended. One of them moves when you stop a connection yourself.

```console runnable
$ ((printf 'select 1;\n'; sleep 25) | PGAPPNAME=cn-kill psql -q > /dev/null 2>&1 &) ; until psql -tAq -c "select count(*) from pg_stat_activity where application_name = 'cn-kill' and state = 'idle'" | grep -qx 1; do sleep 0.1; done ; psql -tAq -c "select count(pg_terminate_backend(pid)) from pg_stat_activity where application_name = 'cn-kill'" > /dev/null ; until psql -tAq -c "select count(*) from pg_stat_activity where application_name = 'cn-kill'" | grep -qx 0; do sleep 0.1; done ; psql -c "select sessions_fatal, sessions_killed from pg_stat_database where datname = current_database()"
 sessions_fatal | sessions_killed 
----------------+-----------------
              0 |               1
(1 row)
```

That is the terminate function from the second lesson, counted. The other two need something less deliberate. A session that is ended by the server for breaking a rule is a fatal end, and the easiest rule to break is one of the timeouts.

```console runnable
$ (printf 'set idle_session_timeout = 500;\nselect 1;\n'; sleep 2; printf 'select 2;\n') | psql -q 2>&1 | grep -E 'FATAL'
FATAL:  terminating connection due to idle-session timeout
```

```console runnable
$ psql -c "select sessions_abandoned, sessions_fatal, sessions_killed from pg_stat_database where datname = current_database()"
 sessions_abandoned | sessions_fatal | sessions_killed 
--------------------+----------------+-----------------
                  0 |              1 |               1
(1 row)
```

A fatal end and a killed end, and `sessions_abandoned` still at zero. That last one counts a client that vanished without saying goodbye, which is what a crashed application process or a dropped network connection looks like to the server. On a healthy server it stays at zero, and a server where it climbs has a client, a load balancer or a network that is cutting connections off.

## Three ways to say no

There are three connection limits and they are enforced in different places. The first two belong to a role and a database, they need no restart, and they are the ones to reach for when one application is misbehaving.

```console runnable
$ psql -c "create role cn_app login password 'labpass'" -c "alter role cn_app connection limit 2"
CREATE ROLE
ALTER ROLE
```

```console runnable
$ psql -c "select rolname, rolsuper, rolcanlogin, rolconnlimit from pg_roles where rolname = 'cn_app'"
 rolname | rolsuper | rolcanlogin | rolconnlimit 
---------+----------+-------------+--------------
 cn_app  | f        | t           |            2
(1 row)
```

The role has a login attribute, no superuser attribute, and a connection limit of two. A limit of minus one, which is the default and what every other role on this server has, means no limit.

Testing it needs a connection that is actually subject to it, which means not using the socket. The rules this server authenticates by are in a view.

```console runnable
$ psql -c "select type, database, user_name, address, auth_method from pg_hba_file_rules where error is null order by line_number"
 type  |   database    | user_name  |  address  |  auth_method  
-------+---------------+------------+-----------+---------------
 local | {all}         | {postgres} |           | peer
 local | {all}         | {all}      |           | peer
 host  | {all}         | {all}      | 127.0.0.1 | scram-sha-256
 host  | {all}         | {all}      | ::1       | scram-sha-256
 local | {replication} | {all}      |           | peer
 host  | {replication} | {all}      | 127.0.0.1 | scram-sha-256
 host  | {replication} | {all}      | ::1       | scram-sha-256
(7 rows)
```

[[client-authentication]] is the lesson about that file. What matters here is the second line and the third: a connection over the local socket is authenticated by `peer`, which means the operating system user has to match the database user, and a connection over TCP to localhost needs a password. So the role cannot connect over the socket at all.

```console runnable
$ psql "dbname=learner user=cn_app" -tAc "select 1" 2>&1 | head -1
psql: error: connection to server on socket "/var/run/postgresql/.s.PGSQL.5432" failed: FATAL:  Peer authentication failed for user "cn_app"
```

Over TCP with its password it gets in.

```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -U cn_app -d learner -tAc "select current_user, inet_server_addr(), inet_server_port()"
cn_app|127.0.0.1|5432
```

Two sessions is its whole allowance.

```console runnable
$ for Q in 1 2; do (PGPASSWORD=labpass PGAPPNAME=cn-role psql -h 127.0.0.1 -U cn_app -d learner -q -c "select pg_sleep(25)" > /dev/null 2>&1 &) ; done ; until psql -tAq -c "select count(*) from pg_stat_activity where application_name = 'cn-role'" | grep -qx 2; do sleep 0.1; done ; echo two sessions are open as cn_app
two sessions are open as cn_app
```

```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -U cn_app -d learner -tAc "select 1" 2>&1 | head -1
psql: error: connection to server at "127.0.0.1", port 5432 failed: FATAL:  too many connections for role "cn_app"
```

A role limit is counted per role, across every database, and the message names the role. The limit does not apply to a superuser.

```console runnable
$ psql -tAc "select 'a superuser is not counted against a role limit'"
a superuser is not counted against a role limit
```

```console runnable
$ psql -c "select count(pg_terminate_backend(pid)) as stopped from pg_stat_activity where application_name = 'cn-role'"
 stopped 
---------
       2
(1 row)
```

The second limit belongs to a database and is stored next to it in the catalog.

```console runnable
$ psql -c "create database cn_db connection limit 1"
CREATE DATABASE
```

```console runnable
$ psql -c "select datname, datconnlimit, datallowconn from pg_database where datname = 'cn_db'"
 datname | datconnlimit | datallowconn 
---------+--------------+--------------
 cn_db   |            1 | t
(1 row)
```

One connection at a time into that database, whoever opens it. [[the-catalogs]] has the rest of those columns, including `datallowconn`, which is the harder version of the same idea: a database with that set to false takes no connections at all, which is how `template0` stays pristine.

```console runnable
$ ((printf 'select 1;\n'; sleep 25) | PGAPPNAME=cn-db psql -q -d cn_db > /dev/null 2>&1 &) ; until psql -tAq -c "select count(*) from pg_stat_activity where application_name = 'cn-db'" | grep -qx 1; do sleep 0.1; done ; echo one session is open in cn_db
one session is open in cn_db
```

```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -U cn_app -d cn_db -tAc "select 1" 2>&1 | head -1
psql: error: connection to server at "127.0.0.1", port 5432 failed: FATAL:  too many connections for database "cn_db"
```

The message names the database this time. And again, a superuser walks past it.

```console runnable
$ psql -d cn_db -tAc "select 'a superuser ignores the database limit as well'"
a superuser ignores the database limit as well
```

```console runnable
$ psql -c "select count(pg_terminate_backend(pid)) as stopped from pg_stat_activity where application_name = 'cn-db'"
 stopped 
---------
       1
(1 row)
```

```console runnable
$ psql -c "alter database cn_db connection limit -1" -c "select datconnlimit from pg_database where datname = 'cn_db'"
ALTER DATABASE
 datconnlimit 
--------------
           -1
(1 row)
```

## The limit that needs a restart

The third limit is the server's own, and it is the one people meet in production. Lowering it here is how the next few blocks can show the three refusal messages without opening a hundred connections.

```console runnable
$ psql -c "alter system set max_connections = 15" -c "alter system set superuser_reserved_connections = 3" -c "alter system set reserved_connections = 2"
ALTER SYSTEM
ALTER SYSTEM
ALTER SYSTEM
```

Those three statements wrote three lines into `postgresql.auto.conf` and changed nothing about the running server. The flag that says so only appears once the server has been told to look at the file.

```console runnable
$ psql -c "select pg_reload_conf()" -c "select name, setting, pending_restart from pg_settings where name in ('max_connections', 'reserved_connections', 'superuser_reserved_connections') order by name"
 pg_reload_conf 
----------------
 t
(1 row)

              name              | setting | pending_restart 
--------------------------------+---------+-----------------
 max_connections                | 100     | f
 reserved_connections           | 0       | f
 superuser_reserved_connections | 3       | f
(3 rows)
```

A reload is what makes the server compare the file with what it is running, and `pending_restart` is it reporting the difference. Until the reload the column reads false even though the file already disagrees, which is worth knowing before you conclude that an `alter system` did not take. The reload is not enough on its own, because the connection slots are an array in shared memory that is sized when the postmaster starts.

```console runnable
$ sudo pg_ctlcluster 18 main restart ; until psql -tAq -c "select 1" | grep -qx 1; do sleep 0.2; done ; psql -c "select name, setting, pending_restart from pg_settings where name in ('max_connections', 'reserved_connections', 'superuser_reserved_connections') order by name"
              name              | setting | pending_restart 
--------------------------------+---------+-----------------
 max_connections                | 15      | f
 reserved_connections           | 2       | f
 superuser_reserved_connections | 3       | f
(3 rows)
```

Fifteen connections, two reserved, three reserved for superusers. A restart also dropped every connection that was open, which is the other reason this setting is awkward in production: you cannot raise it without an outage.

Now fill it. Ten background sessions, each one idle after a single statement.

```console runnable
$ for Q in $(seq 1 10); do ((printf 'select 1;\n'; sleep 25) | PGAPPNAME=cn-fill psql -q > /dev/null 2>&1 &) ; done ; until psql -tAq -c "select count(*) from pg_stat_activity where application_name = 'cn-fill'" | grep -qx 10; do sleep 0.1; done ; psql -c "select count(*) as client_backends, current_setting('max_connections') as max_connections, current_setting('max_connections')::int - 3 - 2 as slots_for_everybody_else from pg_stat_activity where backend_type = 'client backend'"
 client_backends | max_connections | slots_for_everybody_else 
-----------------+-----------------+--------------------------
              11 | 15              |                       10
(1 row)
```

Eleven client backends, because the session doing the counting is one of them. Fifteen minus the two reserves leaves ten slots that anybody can have, and ten sessions are holding them. The eleventh ordinary connection is refused.

```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -U cn_app -d learner -tAc "select 1" 2>&1 | head -1
psql: error: connection to server at "127.0.0.1", port 5432 failed: FATAL:  remaining connection slots are reserved for roles with privileges of the "pg_use_reserved_connections" role
```

That is the first of three messages, and it names the role that would have been allowed in. `reserved_connections` holds back two slots for members of a predefined role, which [[roles-and-security]] covers along with the rest of them. The role itself is the gate, so granting it is all it takes.

```console runnable
$ psql -c "grant pg_use_reserved_connections to cn_app"
GRANT ROLE
```

```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -U cn_app -d learner -tAc "select 'into a reserved slot'" 2>&1 | head -1
into a reserved slot
```

The same connection, the same server, one grant later. Two more sessions take the two reserved slots.

```console runnable
$ for Q in 1 2; do ((printf 'select 1;\n'; sleep 25) | PGAPPNAME=cn-fill psql -q > /dev/null 2>&1 &) ; done ; until psql -tAq -c "select count(*) from pg_stat_activity where application_name = 'cn-fill'" | grep -qx 12; do sleep 0.1; done ; psql -c "select count(*) as client_backends from pg_stat_activity where backend_type = 'client backend'"
 client_backends 
-----------------
              13
(1 row)
```

```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -U cn_app -d learner -tAc "select 1" 2>&1 | head -1
psql: error: connection to server at "127.0.0.1", port 5432 failed: FATAL:  remaining connection slots are reserved for roles with the SUPERUSER attribute
```

Message two, and the arithmetic behind both is worth stating plainly. A connection from an ordinary role is refused when the free slots are down to `superuser_reserved_connections` plus `reserved_connections`, which is five here. A connection from a member of the reserved role is refused when the free slots are down to `superuser_reserved_connections`, which is three. A superuser is refused only when there is nothing left at all. With thirteen of fifteen slots taken there are two free, which is why the reserved role is now out and a superuser is not.

```console runnable
$ psql -tAc "select 'the superuser still gets in'"
the superuser still gets in
```

```console runnable
$ for Q in $(seq 1 6); do ((printf 'select 1;\n'; sleep 25) | PGAPPNAME=cn-fill psql -q > /dev/null 2>&1 &) ; done ; until psql -tAc "select 1" 2>&1 | grep -q "too many clients"; do sleep 0.2; done ; psql -tAc "select 1" 2>&1 | head -1
psql: error: connection to server on socket "/var/run/postgresql/.s.PGSQL.5432" failed: FATAL:  sorry, too many clients already
```

Message three is the one everybody has seen, and it means the server is completely full. The three superuser slots exist exactly so that this message is the last one you get rather than the first: if an ordinary role could take the hundredth slot, nobody could connect to find out what was wrong.

```console runnable
$ pkill -x -f "sleep 25" ; until psql -tAq -c "select count(*) from pg_stat_activity where application_name = 'cn-fill'" | grep -qx 0; do sleep 0.2; done ; echo every filler is gone
every filler is gone
```

Put the settings back, which is another restart and another outage.

```console runnable
$ psql -c "alter system reset max_connections" -c "alter system reset superuser_reserved_connections" -c "alter system reset reserved_connections"
ALTER SYSTEM
ALTER SYSTEM
ALTER SYSTEM
```

```console runnable
$ sudo pg_ctlcluster 18 main restart ; until psql -tAq -c "select 1" | grep -qx 1; do sleep 0.2; done ; psql -c "select name, setting from pg_settings where name in ('max_connections', 'reserved_connections', 'superuser_reserved_connections') order by name"
              name              | setting 
--------------------------------+---------
 max_connections                | 100
 reserved_connections           | 0
 superuser_reserved_connections | 3
(3 rows)
```

## A pooler in front

The numbers so far add up to a problem. A connection costs a process, a few megabytes of private memory and about eleven milliseconds to make, the server will only have a hundred at a time, and raising that needs a restart. An application that opens a connection per request and runs three quick statements in it spends most of its database time connecting, and an application with forty web workers each holding a pool of ten is asking for four hundred connections from a server that has a hundred.

The answer is a pooler: one process that holds a small number of real connections to PostgreSQL and lets a large number of clients take turns on them. The one in this sandbox is pgbouncer, which is a single process, speaks the PostgreSQL wire protocol on both sides, and needs no changes to the application beyond a different port.

```console runnable
$ pgbouncer --version | head -1
PgBouncer 1.25.1
```

Its configuration is one ini file. This one points at the local server over the Unix socket, listens on the loopback address on port 6432, and keeps a pool of two server connections.

```console runnable
$ cd /home/learner/lab/cn-probe && printf '[databases]\nlearner = host=/var/run/postgresql dbname=learner\n[pgbouncer]\nlisten_addr = 127.0.0.1\nlisten_port = 6432\nauth_type = trust\nauth_file = /home/learner/lab/cn-probe/users.txt\nadmin_users = learner\npool_mode = transaction\nmax_client_conn = 50\ndefault_pool_size = 2\nlogfile = /home/learner/lab/cn-probe/pgb.log\npidfile = /home/learner/lab/cn-probe/pgb.pid\nignore_startup_parameters = extra_float_digits\n' > pgb.ini && printf '"learner" ""\n' > users.txt && cat pgb.ini
[databases]
learner = host=/var/run/postgresql dbname=learner
[pgbouncer]
listen_addr = 127.0.0.1
listen_port = 6432
auth_type = trust
auth_file = /home/learner/lab/cn-probe/users.txt
admin_users = learner
pool_mode = transaction
max_client_conn = 50
default_pool_size = 2
logfile = /home/learner/lab/cn-probe/pgb.log
pidfile = /home/learner/lab/cn-probe/pgb.pid
ignore_startup_parameters = extra_float_digits
```

Six of those lines are worth reading closely. The databases section maps a name the client asks for to a real connection string, so the name on the left is what clients use and the right hand side is where the pooler actually goes. It goes over the socket, which matters because of what the authentication rules said earlier: over the socket the pooler is authenticated as `learner` by `peer`, with no password anywhere in the file. The clients coming the other way are authenticated by the pooler itself, and `trust` with an auth file is the simplest thing that works in a sandbox; a real deployment uses `scram-sha-256` and a hashed password list, or has the pooler ask the server. `pool_mode` is the setting the whole lesson turns on, `max_client_conn` is how many clients the pooler will accept, and `default_pool_size` is how many server connections each database and user pair gets.

```console runnable
$ cd /home/learner/lab/cn-probe && pgbouncer -d pgb.ini ; until psql -h 127.0.0.1 -p 6432 -d learner -tAq -c "select 1" | grep -qx 1; do sleep 0.1; done ; echo the pooler is listening on port 6432
the pooler is listening on port 6432
```

Two ports now answer: 6432 is the pooler and 5432 is the server. The pooler also has a fake database called `pgbouncer`, which is an admin console rather than a database, and connecting to it with psql is how you ask the pooler about itself.

```console runnable
$ psql -h 127.0.0.1 -p 6432 -d pgbouncer -tAc "show version"
PgBouncer 1.25.1
```

From the server's side a pooled client looks like a local connection with nothing special about it.

```console runnable
$ psql -h 127.0.0.1 -p 6432 -d learner -c "select current_user, inet_server_port() as port_the_server_sees, (select client_addr is null from pg_stat_activity where pid = pg_backend_pid()) as server_over_socket, (select application_name from pg_stat_activity where pid = pg_backend_pid()) as application_name"
 current_user | port_the_server_sees | server_over_socket | application_name 
--------------+----------------------+--------------------+------------------
 learner      |                      | t                  | psql
(1 row)
```

No port, because the pooler reached the server over the socket. `psql` as the application name, because pgbouncer passes the client's own startup parameters through. That is the first thing a pooler costs you: a dashboard that groups by client address or application name sees the pooler's connections rather than your clients.

## Ten clients and two connections

Here are ten clients at once, each holding a three second statement, against a pool of two.

```console runnable
$ for Q in $(seq 1 10); do (psql -h 127.0.0.1 -p 6432 -d learner -q -c "select pg_sleep(3)" > /dev/null 2>&1 &) ; done ; until psql -h 127.0.0.1 -p 6432 -d pgbouncer -tAq -c "show pools" | awk -F'|' '$1 == "learner" {print $4}' | grep -qx 8; do sleep 0.1; done ; psql -h 127.0.0.1 -p 6432 -d pgbouncer -tAq -c "show pools" | awk -F'|' '$1 == "learner" {print "cl_active " $3, "cl_waiting " $4, "sv_active " $7, "sv_idle " $10, "pool_mode " $16}'
cl_active 2 cl_waiting 8 sv_active 2 sv_idle 0 pool_mode transaction
```

Two clients are being served, eight are queued, both server connections are busy, and none is idle. The pooler is not refusing anybody and it is not opening more connections: it is making them wait, which is the thing a pooler does that a server cannot do for itself. PostgreSQL meanwhile sees almost nothing.

```console runnable
$ psql -c "select count(*) as client_backends, count(*) filter (where application_name = 'psql') as named_psql from pg_stat_activity where backend_type = 'client backend'"
 client_backends | named_psql 
-----------------+------------
               3 |          3
(1 row)
```

Three client backends: the two the pooler opened and the one asking the question. Ten clients, three processes. That is the whole point, and it is why a pooler can turn an application that wants four hundred connections into a server that has twenty.

A client that arrives while the pool is full is told so and then served.

```console runnable
$ psql -h 127.0.0.1 -p 6432 -d learner -c "select 'queued, then served'" 2>&1 | head -4
NOTICE:  No server connection available in postgres backend, client being queued
      ?column?       
---------------------
 queued, then served
```

The notice is pgbouncer's, not PostgreSQL's, and the client got its answer anyway: it waited for a server connection and then used it. How long it is prepared to wait is `query_wait_timeout`, which is two minutes by default, and a client that waits longer than that is disconnected with an error. That is the tuning question a pooler replaces the old one with. Instead of asking how many connections the server can take you ask how long a client is prepared to queue, and a queue that never empties is a pool that is too small rather than a server that is too busy.

When the work is done the pool goes quiet but the server connections stay.

```console runnable
$ until psql -h 127.0.0.1 -p 6432 -d pgbouncer -tAq -c "show pools" | awk -F'|' '$1 == "learner" {print $3 + $4}' | grep -qx 0; do sleep 0.2; done ; psql -h 127.0.0.1 -p 6432 -d pgbouncer -tAq -c "show pools" | awk -F'|' '$1 == "learner" {print "cl_active " $3, "cl_waiting " $4, "sv_active " $7, "sv_idle " $10}'
cl_active 0 cl_waiting 0 sv_active 0 sv_idle 2
```

Two idle server connections, no clients. They are kept for the next client, which is where the eleven milliseconds goes: the pooler paid it once and the next thousand clients do not. A server connection that stays idle longer than `server_idle_timeout` is closed, and one that has been open longer than `server_lifetime` is retired and replaced, which is how a pool shrinks after a spike and how it recovers from a server restart.

## What transaction pooling breaks

The mode this pooler is in is `transaction`, which means a server connection is assigned to a client for the length of one transaction and then goes back in the pool. That is what makes a pool of two serve ten clients. It also means two clients that never met are running on the same session, and anything one of them leaves behind is there for the other.

```console runnable
$ psql -h 127.0.0.1 -p 6432 -d learner -q -c "create temp table cn_t(id int)" -c "insert into cn_t values (1)" ; psql -h 127.0.0.1 -p 6432 -d learner -tAc "select count(*) as rows_another_client_can_see from cn_t" 2>&1 | head -2
1
```

One row, in a temporary table that a different client created. A temporary table belongs to a session, the session here is the pooled server connection, and nothing cleaned it up between the two clients. Session settings leak the same way.

```console runnable
$ psql -h 127.0.0.1 -p 6432 -d learner -q -c "set statement_timeout = 1234" ; psql -h 127.0.0.1 -p 6432 -d learner -tAc "show statement_timeout" 2>&1 | head -2
1234ms
```

One client set a statement timeout and another client inherited it. On a real server that is the shape of a bug that is almost impossible to find from the application side, because the client that suffers it never set it. The same applies to `LISTEN`, to session level advisory locks from [[locking]], to `set role`, to prepared statements and to anything else that lives in a session rather than a transaction.

The other mode does not have that problem.

```console runnable
$ cd /home/learner/lab/cn-probe && sed -e 's/^listen_port = 6432/listen_port = 6433/' -e 's/^pool_mode = transaction/pool_mode = session/' -e 's#cn-probe/pgb.log#cn-probe/pgb-session.log#' -e 's#cn-probe/pgb.pid#cn-probe/pgb-session.pid#' pgb.ini > pgb-session.ini && grep -E "^(listen_port|pool_mode|logfile)" pgb-session.ini
listen_port = 6433
pool_mode = session
logfile = /home/learner/lab/cn-probe/pgb-session.log
```

```console runnable
$ cd /home/learner/lab/cn-probe && pgbouncer -d pgb-session.ini ; until psql -h 127.0.0.1 -p 6433 -d learner -tAq -c "select 1" | grep -qx 1; do sleep 0.1; done ; echo a second pooler in session mode on port 6433
a second pooler in session mode on port 6433
```

```console runnable
$ psql -h 127.0.0.1 -p 6433 -d learner -q -c "create temp table cn_s(id int)" -c "insert into cn_s values (1)" ; psql -h 127.0.0.1 -p 6433 -d learner -tAc "select count(*) from cn_s" 2>&1 | head -2
ERROR:  relation "cn_s" does not exist
LINE 1: select count(*) from cn_s
```

The table is gone, because in session mode the server connection is held for the client's whole session and handed back when the client disconnects, and pgbouncer runs a reset query over it on the way back. The setting is gone too.

```console runnable
$ psql -h 127.0.0.1 -p 6433 -d learner -q -c "set statement_timeout = 4321" ; psql -h 127.0.0.1 -p 6433 -d learner -tAc "show statement_timeout" 2>&1 | head -2
0
```

Both of those come from one line of configuration.

```console runnable
$ psql -h 127.0.0.1 -p 6432 -d pgbouncer -tAq -c "show config" | grep -E "^(pool_mode|server_reset_query|server_reset_query_always|max_client_conn|default_pool_size|reserve_pool_size|query_wait_timeout|server_lifetime|server_idle_timeout|max_prepared_statements)\|"
default_pool_size|2|20|yes
max_client_conn|50|100|yes
max_prepared_statements|200|200|yes
pool_mode|transaction|session|yes
query_wait_timeout|120|120|yes
reserve_pool_size|0|0|yes
server_idle_timeout|600|600|yes
server_lifetime|3600|3600|yes
server_reset_query|DISCARD ALL|DISCARD ALL|yes
server_reset_query_always|0|0|yes
```

`server_reset_query` is `DISCARD ALL`, which is the statement that throws away temporary tables, session settings, prepared statements and listeners in one go. `server_reset_query_always` is zero, which means that reset is only run in session mode, and that is exactly why transaction mode leaks: running `DISCARD ALL` after every transaction would cost a round trip per transaction, so pgbouncer does not, and the price is that your application must not leave anything in a session it does not own. Transaction pooling is not a setting you turn on, it is a contract your application has to keep.

The rest of that list is the tuning surface. `default_pool_size` of two is small on purpose here; a real one is a handful of connections per application instance. `reserve_pool_size` is zero, and raising it gives the pool a few extra connections it may open when clients have been waiting longer than `reserve_pool_timeout`, which is the pooler's own version of the reserve settings the server has. `max_prepared_statements` of two hundred is what makes protocol level prepared statements work in transaction mode at all: the pooler tracks them per client and replays them onto whichever server connection the client lands on, which is new enough that advice written before version 1.21 says prepared statements and transaction pooling are incompatible.

## What the pooler knows

The admin console has a dozen `show` commands and four of them matter. They are not SQL, they take no where clause and no order by, and the only way to filter one is to pipe it through something.

```console runnable
$ psql -h 127.0.0.1 -p 6432 -d pgbouncer -tAq -c "show pools" | head -1 | awk -F'|' '{print "show pools has", NF, "columns"}'
show pools has 17 columns
```

```console runnable
$ psql -h 127.0.0.1 -p 6432 -d pgbouncer -tAq -c "show clients" | head -1 | awk -F'|' '{print "show clients has", NF, "columns"}'
show clients has 21 columns
```

```console runnable
$ psql -h 127.0.0.1 -p 6432 -d pgbouncer -tAq -c "show servers" | head -1 | awk -F'|' '{print "show servers has", NF, "columns"}'
show servers has 21 columns
```

```console runnable
$ psql -h 127.0.0.1 -p 6432 -d pgbouncer -tAq -c "show stats" | head -1 | awk -F'|' '{print "show stats has", NF, "columns"}'
show stats has 23 columns
```

`show pools` is one row per database and user pair with the client and server counts the last section read. `show clients` and `show servers` are one row per connection on each side, twenty one columns each. `show stats` is per database traffic and timing, twenty three columns of counters and averages.

Two more are worth knowing. `show lists` is the pooler in one screen.

```console runnable
$ psql -h 127.0.0.1 -p 6432 -d pgbouncer -tAq -c "show lists" | head -5
databases|2
users|2
peers|0
pools|2
peer_pools|0
```

Two databases because the admin console counts as one, two pools for the same reason, and no peers because peering is for pgbouncer talking to other pgbouncers. The rest of that list is the object counts, which say how much of the preallocated client and server arrays is in use.

`show servers` with the volatile columns cut away is the pool itself.

```console runnable
$ psql -h 127.0.0.1 -p 6432 -d pgbouncer -tAq -c "show servers" | cut -d'|' -f1-9
S|learner|learner|none|idle|unix|5432|unix|6432
S|learner|learner|none|idle|unix|5432|unix|6432
```

Two rows, both idle, both from the pooler on port 6432 to the server over the socket. The columns that got cut are the ones you want in an incident and cannot assert in a lesson: the pids, the connect and request timestamps, and how long each one has been waiting.

```console runnable
$ psql -h 127.0.0.1 -p 6432 -d pgbouncer -tAq -c "show totals" | cut -d'|' -f1 | tr '\n' ' ' ; echo
total_server_assignment_count total_xact_count total_query_count total_client_bytes total_server_bytes total_xact_time total_query_time total_wait_time total_ps_client_parse_count total_ps_server_parse_count total_ps_bind_count avg_server_assignment_count avg_xact_count avg_query_count avg_client_bytes avg_server_bytes avg_xact_time avg_query_time avg_wait_time avg_ps_client_parse_count avg_ps_server_parse_count avg_ps_bind_count 
```

`show totals` is the same counters as `show stats` added up across every database, eleven totals and eleven averages. The averages are per second over the last stats period rather than per transaction, which is the one thing to know before putting them on a dashboard.

The pooler has its own limit, too, and unlike the server's it can be changed while it runs.

```console runnable
$ psql -h 127.0.0.1 -p 6433 -d pgbouncer -c "set max_client_conn = 3" ; psql -h 127.0.0.1 -p 6433 -d pgbouncer -tAq -c "show config" | grep -E "^max_client_conn\|"
SET max_client_conn=3
max_client_conn|3|100|yes
```

Three clients at a time. Six clients arrive.

```console runnable
$ for Q in $(seq 1 6); do (psql -h 127.0.0.1 -p 6433 -d learner -q -c "select pg_sleep(3)" > /dev/null 2>&1 &) ; done ; until psql -h 127.0.0.1 -p 6433 -d learner -tAc "select 1" 2>&1 | grep -q max_client_conn; do sleep 0.1; done ; psql -h 127.0.0.1 -p 6433 -d learner -tAc "select 1" 2>&1 | head -1
psql: error: connection to server at "127.0.0.1", port 6433 failed: FATAL:  no more connections allowed (max_client_conn)
```

That is the pooler refusing, not the server, and the message names the setting. It is a different failure from the queue: a client over `max_client_conn` is not queued and not served, it is disconnected. The pooler writes a line about it in its own log.

```console runnable
$ cd /home/learner/lab/cn-probe && grep "no more connections allowed" pgb-session.log | tail -1 | sed -E 's/^[0-9-]+ [0-9:.]+ [A-Z]+ //; s/\[[0-9]+\]/[PID]/; s/0x[0-9a-f]+/0xPTR/; s/:[0-9]+ pooler/:PORT pooler/'
[PID] WARNING C-0xPTR: (nodb)/(nouser)@127.0.0.1:PORT pooler error: no more connections allowed (max_client_conn)
```

The pid, the pointer and the port are replaced here so the page is the same every time. The important part is the shape: pgbouncer logs a warning per refused client, with no database and no user because the client never got far enough to name either. A pooler log full of those lines means `max_client_conn` is too low, and the number to set it to is the total number of connections every application instance will ever open at once, which is a much larger number than the pool size.

```console runnable
$ pkill -x pgbouncer ; until ! pgrep -x pgbouncer > /dev/null 2>&1; do sleep 0.1; done ; echo both poolers are stopped
both poolers are stopped
```

## MySQL

MySQL serves each connection from a thread rather than a process, which changes the cost but not the arithmetic. The variables are the same shape as PostgreSQL's settings.

```console runnable
$ mysql -e "show variables where variable_name in ('max_connections', 'max_user_connections', 'thread_cache_size', 'thread_handling', 'wait_timeout', 'interactive_timeout', 'back_log')"
Variable_name	Value
back_log	151
interactive_timeout	28800
max_connections	151
max_user_connections	0
thread_cache_size	9
thread_handling	one-thread-per-connection
wait_timeout	28800
```

Seven variables and three differences worth having. `max_connections` is a hundred and fifty one here rather than a hundred, and the important part is not the number: it is dynamic, so it can be raised on a running server from a client, with no file to edit and no restart. `thread_handling` is `one-thread-per-connection`, which is the only value this build has; the thread pool that would make this value interesting is an enterprise plugin. `wait_timeout` of twenty eight thousand eight hundred seconds is eight hours, and it is the idle timeout that PostgreSQL only grew in version fourteen, on by default where PostgreSQL's is off. `back_log` is the listen queue, which has no PostgreSQL equivalent exposed as a setting.

The status side has the counters.

```console runnable
$ mysql -e "show status where variable_name in ('Threads_connected', 'Threads_cached')"
Variable_name	Value
Threads_cached	8
Threads_connected	1
```

`Threads_connected` is the live count, which is this session. `Threads_cached` is the one with no PostgreSQL equivalent at all, and it is what the next measurement is about.

```console runnable
$ B1=$(mysql -N -e "select variable_value from performance_schema.global_status where variable_name = 'Connections'") ; T1=$(mysql -N -e "select variable_value from performance_schema.global_status where variable_name = 'Threads_created'") ; for Q in $(seq 1 20); do mysql -N -e "select 1" > /dev/null; done ; B2=$(mysql -N -e "select variable_value from performance_schema.global_status where variable_name = 'Connections'") ; T2=$(mysql -N -e "select variable_value from performance_schema.global_status where variable_name = 'Threads_created'") ; echo "connections made $((B2 - B1))" ; echo "threads created $((T2 - T1))"
connections made 22
threads created 0
```

Twenty two connections made, counting the two readings, and not one new thread created. The threads were taken from the cache, used and put back. That is a connection pool inside the server, sized by `thread_cache_size`, and it is why connecting to MySQL is cheaper than connecting to PostgreSQL: there is no fork, and on a warm server there is not even a thread creation. It does not remove the need for a pooler on a busy application, because the thread cache does not pool the sessions themselves, but it does mean a MySQL server tolerates connection churn that would hurt a PostgreSQL one.

The limit is dynamic, which makes the refusal easy to show.

```console runnable
$ mysql -e "set global max_connections = 4" ; mysql -N -e "select @@global.max_connections as max_connections"
4
```

```console runnable
$ mysql -e "create user cn_app@'%' identified by 'labpass'" ; mysql -e "grant select on *.* to cn_app@'%'" ; mysql -N -e "select user, host, max_user_connections from mysql.user where user = 'cn_app'"
cn_app	%	0
```

Four is the limit, and four sleeping sessions take it.

```console runnable
$ for Q in $(seq 1 4); do (mysql -N -e "select sleep(8)" > /dev/null 2>&1 &) ; done ; until [ "$(mysql -N -e "select variable_value from performance_schema.global_status where variable_name = 'Threads_connected'")" = 5 ]; do sleep 0.2; done ; echo four sleepers plus the reader make five threads against a limit of four
four sleepers plus the reader make five threads against a limit of four
```

Five threads against a limit of four, because MySQL always allows one connection over the limit for an account with the right privilege. That is its whole reserve mechanism: one slot, not two settings. The account without the privilege is refused.

```console runnable
$ MYSQL_PWD=labpass mysql -u cn_app -h 127.0.0.1 -N -e "select 1" 2>&1 | head -1
ERROR 1040 (08004): Too many connections
```

```console runnable
$ mysql -N -e "select 'the account with SUPER gets the one extra connection'"
the account with SUPER gets the one extra connection
```

Error 1040 is the message to recognise, and the server counts how many times it has sent it.

```console runnable
$ mysql -e "select variable_name, variable_value > 0 as nonzero from performance_schema.global_status where variable_name in ('Connection_errors_max_connections', 'Max_used_connections')"
variable_name	nonzero
Connection_errors_max_connections	1
Max_used_connections	1
```

`Connection_errors_max_connections` is a counter PostgreSQL has no equivalent of, and `Max_used_connections` is the high water mark since the server started. A MySQL server will tell you that it ran out of connections last Tuesday. A PostgreSQL server will not, unless somebody was reading the log.

```console runnable
$ until [ "$(mysql -N -e "select variable_value from performance_schema.global_status where variable_name = 'Threads_connected'")" = 1 ]; do sleep 0.2; done ; mysql -e "set global max_connections = 151" ; mysql -N -e "select @@global.max_connections as max_connections"
151
```

The per account limit is the same idea as the role limit, written differently.

```console runnable
$ mysql -e "alter user cn_app@'%' with max_user_connections 1" ; mysql -N -e "select user, host, max_user_connections from mysql.user where user = 'cn_app'"
cn_app	%	1
```

```console runnable
$ (MYSQL_PWD=labpass mysql -u cn_app -h 127.0.0.1 -N -e "select sleep(8)" > /dev/null 2>&1 &) ; until mysql -e "show processlist" | grep -q cn_app; do sleep 0.2; done ; MYSQL_PWD=labpass mysql -u cn_app -h 127.0.0.1 -N -e "select 1" 2>&1 | head -1
ERROR 1226 (42000): User 'cn_app' has exceeded the 'max_user_connections' resource (current value: 1)
```

One connection per account, a different error number, and the message says which resource ran out. The same clause can limit queries per hour and updates per hour, which PostgreSQL has nothing like.

The idle timeout is the last one, and it is the one that catches application pools that hold connections overnight.

```console runnable
$ printf 'set session wait_timeout = 2;\nselect 1;\nsystem sleep 4\nselect 2;\n' | mysql 2>&1 | tail -2
1
ERROR 4031 (HY000) at line 4: The client was disconnected by the server because of inactivity. See wait_timeout and interactive_timeout for configuring this behavior.
```

The client was disconnected after two seconds of sitting at the prompt, and the error tells you which two variables to look at. An application connection pool that does not test a connection before handing it out will hand out one of these, which is the single most common reason a Java or PHP application sees a dead connection on the first request of the morning.

```console runnable
$ mysql -e "alter user cn_app@'%' with max_user_connections 0" ; mysql -e "drop user cn_app@'%'" ; mysql -N -e "select count(*) as cn_app_rows from mysql.user where user = 'cn_app'"
0
```

That drops the account, and the server is back at the hundred and fifty one connections it started with.

## SQLite

SQLite has no connections in the sense this lesson has been using, because there is no server to connect to. A connection is a file handle inside your own process, opened by a library call, and everything about it is yours.

```console runnable
$ cd /home/learner/lab/cn-probe && sqlite3 cn.db "pragma busy_timeout; pragma journal_mode; pragma page_count"
0
delete
47
```

A busy timeout of zero, the ordinary rollback journal, and a file of a few dozen pages. There is no connection count, no connection limit and no setting anywhere that mentions one.

Opening one is cheap enough that the comparison with PostgreSQL is almost unfair.

```console runnable
$ cd /home/learner/lab/cn-probe && printf 'import sqlite3, time\nt0 = time.monotonic()\nfor i in range(40):\n    c = sqlite3.connect("cn.db")\n    c.execute("select count(*) from t").fetchone()\n    c.close()\nt1 = time.monotonic()\nc = sqlite3.connect("cn.db")\nfor i in range(40):\n    c.execute("select count(*) from t").fetchone()\nc.close()\nt2 = time.monotonic()\nprint("forty opens under ten milliseconds:", (t1 - t0) * 1000 < 10)\nprint("one open and forty statements under ten milliseconds:", (t2 - t1) * 1000 < 10)\nprint("one open under a tenth of a millisecond:", (t1 - t0) * 1000 / 40 < 0.1)\n' > opens.py && cat opens.py
import sqlite3, time
t0 = time.monotonic()
for i in range(40):
    c = sqlite3.connect("cn.db")
    c.execute("select count(*) from t").fetchone()
    c.close()
t1 = time.monotonic()
c = sqlite3.connect("cn.db")
for i in range(40):
    c.execute("select count(*) from t").fetchone()
c.close()
t2 = time.monotonic()
print("forty opens under ten milliseconds:", (t1 - t0) * 1000 < 10)
print("one open and forty statements under ten milliseconds:", (t2 - t1) * 1000 < 10)
print("one open under a tenth of a millisecond:", (t1 - t0) * 1000 / 40 < 0.1)
```

```console runnable
$ cd /home/learner/lab/cn-probe && python3 opens.py
forty opens under ten milliseconds: True
one open and forty statements under ten milliseconds: True
one open under a tenth of a millisecond: True
```

Forty opens of the file in under ten milliseconds, which is under a tenth of a millisecond each, against the eleven milliseconds a PostgreSQL connection cost at the start of the lesson. A hundred times cheaper, because an open is a file open and a page of header reading rather than a fork and an authentication exchange. Pooling SQLite connections is something you do to avoid reopening the file, not to avoid overloading a server.

Nor is there a limit on how many you hold.

```console runnable
$ cd /home/learner/lab/cn-probe && printf 'import sqlite3\ncs = [sqlite3.connect("cn.db") for i in range(200)]\nprint("open handles", len(cs))\nprint("rows one of them can read", cs[0].execute("select count(*) from t").fetchone()[0])\nfor c in cs:\n    c.close()\n' > handles.py && python3 handles.py
open handles 200
rows one of them can read 20000
```

Two hundred handles to the same file in one process, all usable. The limit is your process's file descriptors and your own memory, since each handle has its own page cache, which the previous lesson measured.

What SQLite has instead of a connection limit is a lock. One writer at a time, and the second one does not wait by default.

```console runnable
$ cd /home/learner/lab/cn-probe && printf 'import sqlite3\na = sqlite3.connect("cn.db", isolation_level=None, timeout=0)\nb = sqlite3.connect("cn.db", isolation_level=None, timeout=0)\na.execute("begin immediate")\na.execute("insert into t values (99999, ?)", ("x",))\ntry:\n    b.execute("begin immediate")\n    print("the second writer got in")\nexcept sqlite3.OperationalError as e:\n    print("the second writer:", e)\nprint("a reader while the writer holds it:", b.execute("select count(*) from t").fetchone()[0])\na.execute("rollback")\na.close()\nb.close()\n' > locked.py && python3 locked.py
the second writer: database is locked
a reader while the writer holds it: 20000
```

The second writer is refused immediately with the message every SQLite user knows, while a reader goes on reading as though nothing is happening. That is the whole concurrency story of a rollback journal: many readers or one writer, enforced by locks on the file rather than by anything that knows what a connection is. [[transactions]] has what changes under write ahead logging, where readers and one writer can run at the same time.

The setting that turns that refusal into a wait is the busy timeout.

```console runnable
$ cd /home/learner/lab/cn-probe && sqlite3 cn.db "pragma busy_timeout = 3000; pragma busy_timeout"
3000
3000
```

Three seconds, per connection, set by a pragma that nothing in the file remembers. A program that wants to wait rather than fail sets it on every connection it opens, which is the same conclusion the last three lessons have reached from three directions: on SQLite the instrumentation, the limits and the retry policy all live in your program, because there is nowhere else for them to be.

## What to remember

A PostgreSQL connection is a forked process with its own memory, its own catalog cache and its own row in `pg_stat_activity`, which is why connecting is expensive and holding a connection is not free.

One connection cost about as much to make as forty statements cost to run inside one, so an application that opens a connection per request spends most of its database time on connecting.

An idle session is a live process waiting on `Client` and `ClientRead`, and it still holds its memory, its temporary tables and, inside a transaction, its snapshot.

`pg_stat_database` counts sessions as they end, split into the ones that closed normally and the ones killed and the ones that died of an error and the ones whose client vanished.

Three things can refuse a connection and they are checked in this order, the role limit, the database limit, and then the global one.

`rolconnlimit` and `datconnlimit` are per role and per database, they are set with `alter role` and `alter database`, minus one means no limit, and neither of them applies to a superuser.

`max_connections` has the postmaster context, so changing it takes a restart, and so do `superuser_reserved_connections` and `reserved_connections`.

The three refusal messages are different on purpose, one naming the reserved role, one naming the superuser attribute, and `sorry, too many clients already` when there is nothing left at all.

A pooler keeps a few server connections and hands them to many clients, so the server sees the pooler's connections and never the clients, and a dashboard grouped by client address or application name sees the pooler instead.

In transaction pooling a client holds a server connection only for the length of a transaction, which is what makes a small pool serve many clients and also what breaks anything that outlives a transaction.

A temporary table, a `set`, a prepared statement, an advisory lock and `listen` all belong to a session, so in transaction mode they leak to whoever gets that server connection next.

Session pooling keeps the connection for the whole session and runs `server_reset_query`, which is `DISCARD ALL`, when the client leaves, so nothing leaks and the pool has to be as big as your busiest moment.

`max_client_conn` is how many clients the pooler accepts and `default_pool_size` is how many server connections it opens, and the first is normally many times the second.

A client over the pool size waits and gets a `NOTICE` about being queued, while a client over `max_client_conn` is refused outright with a message naming the setting.

MySQL serves each connection from a thread rather than a process, caches the threads so a warm server creates none, and lets you change `max_connections` while it runs.

MySQL allows one connection over the limit for an account with the right privilege, counts the refusals in `Connection_errors_max_connections`, and has an idle timeout on by default in `wait_timeout`.

SQLite has no connections to limit, since a handle is a file open costing well under a tenth of a millisecond, and what it has instead is one writer at a time and a `busy_timeout` you set on every connection.

```quiz
id: cn-q1
question: A server with eight processes gets one new client connection and then has nine. What is the ninth?
options:
  - text: A backend process forked for that connection, with its own memory and its own catalog cache.
    correct: true
  - text: A thread inside the postmaster, which is why connecting is cheap.
    why: PostgreSQL forks a process per connection. MySQL is the one that uses a thread.
  - text: An io worker, since asynchronous reads are done on behalf of the new session.
    why: The three io workers are already there before anybody connects, and they are not per session.
  - text: A parallel worker started for the first query the session runs.
    why: A parallel worker appears while a parallel plan is running and goes away afterwards. This process appeared at connection time and stayed.
explain: One connection is one process, which is the fact the rest of the lesson follows from, and it is visible in the process list with a title giving the user, the database and what the session is doing.
```

```quiz
id: cn-q2
question: Connecting forty times took about as long as running four hundred statements inside one connection. What does that tell you to do in an application?
options:
  - text: Open the connection once and keep it, or take one from a pool, rather than connecting per request.
    correct: true
  - text: Raise max_connections so that more connections can be made at the same time.
    why: The cost is in making a connection, not in being allowed one. A higher limit lets you waste more of them at once.
  - text: Nothing, because eleven milliseconds is small enough to ignore.
    why: It is small once. It is the whole request budget when every page view pays it, and it is paid on the server as well as the client.
  - text: Use a smaller shared_buffers so that each new process costs less to set up.
    why: The fork and the authentication exchange are what cost the time, and shared memory is attached rather than copied.
explain: The measurement is the whole argument for connection pooling, and it is why the second half of the lesson exists.
```

```quiz
id: cn-q3
question: A role has a connection limit of two and two of its sessions are open. You connect as a superuser and it works. Why?
options:
  - text: Role and database connection limits are not applied to superusers at all.
    correct: true
  - text: The superuser connection went to a reserved slot from superuser_reserved_connections.
    why: Those reserved slots are about the global limit. The role limit was not consulted for the superuser in the first place.
  - text: The limit counts only sessions that are actively running a statement.
    why: It counts open sessions whatever they are doing. The two sleeping sessions are counted.
  - text: The limit applies to the role you connected as, and a superuser connects as no role.
    why: A superuser connects as a role like anybody else. The exemption is an explicit one for the superuser attribute.
explain: Both per role and per database limits exempt superusers, which is how an administrator can still get in when an application has used up its allowance, and also why testing a limit as a superuser shows you nothing.
```

```quiz
id: cn-q4
question: max_connections is fifteen, superuser_reserved_connections is three and reserved_connections is two. An ordinary role connects when thirteen connections are already open. What happens?
options:
  - text: It is refused with a message saying the remaining slots are reserved for roles with the SUPERUSER attribute.
    correct: true
  - text: It connects, because thirteen is below fifteen.
    why: The last three slots are for superusers and the two before those for a privileged role, so an ordinary role runs out at ten.
  - text: It is refused with the message about too many clients already.
    why: That message arrives when nothing at all is left, at fifteen open connections.
  - text: It is refused with a message naming the pg_use_reserved_connections role.
    why: That is the message between eleven and thirteen open connections, where the reserved_connections slots are the ones being protected.
explain: The three different messages are deliberate, and reading which one you got tells you which pool of slots ran out, which is the difference between a server that is full and a server that is only full for unprivileged roles.
```

```quiz
id: cn-q5
question: Which of these needs a restart of the server?
options:
  - text: Raising max_connections.
    correct: true
  - text: Raising a role's connection limit with alter role.
    why: It takes effect immediately and applies to the next connection attempt.
  - text: Changing a database's connection limit with alter database.
    why: Also immediate. The catalog row is read when a connection is made.
  - text: Turning idle_session_timeout on for everybody with alter system.
    why: It is a user context setting, so a reload is enough and running sessions pick it up.
explain: max_connections sizes shared memory and the process array at startup, so it has the postmaster context, and so do the two reserved settings. Everything else about connections in the lesson is changeable on a running server.
```

```quiz
id: cn-q6
question: Ten clients are connected to a pooler whose pool size is two, and all ten are running a statement. What does pg_stat_activity on the server show?
options:
  - text: Three client backends, two from the pooler and the one doing the looking.
    correct: true
  - text: Ten client backends, one per client, with the pooler as their client address.
    why: The point of the pooler is that it does not open a server connection per client. Only two exist.
  - text: Two client backends and eight sessions in a waiting state.
    why: The eight waiting clients are waiting inside the pooler and the server knows nothing about them.
  - text: Ten rows, two of them active and eight of them idle in transaction.
    why: There are no server connections for the eight to be idle on. They have not reached the server at all.
explain: The server sees the pooler's connections and never the clients, which is both the whole benefit and the reason a queue building up in front of the pooler is invisible in every PostgreSQL view.
```

```quiz
id: cn-q7
question: In transaction pooling, one client creates a temporary table and a later client finds it there. Why?
options:
  - text: The server connection is handed to the next client as it was left, and a temporary table belongs to the session rather than the transaction.
    correct: true
  - text: Temporary tables in PostgreSQL are visible to every session in the database.
    why: They are private to the session that made them. The problem is that two clients ended up sharing one session.
  - text: The pooler copies session state between clients so that pooling is transparent.
    why: It does the opposite. In transaction mode it hands over the connection without resetting it, and in session mode it resets it.
  - text: The temporary table was created outside a transaction, so it was promoted to a permanent one.
    why: It is still a temporary table on that server connection. Nothing promoted it.
explain: Anything that outlives a transaction leaks in transaction mode, which includes temporary tables, session settings, prepared statements, advisory locks and listen, and session pooling is the setting that stops it because the reset query runs when the client disconnects.
```

```quiz
id: cn-q8
question: A pooler is configured with max_client_conn of fifty and default_pool_size of two. What do the two numbers mean?
options:
  - text: Fifty clients may be connected to the pooler at once, and two server connections are opened per database and user pair.
    correct: true
  - text: Fifty clients may connect and two of them may be active at a time, with the rest refused.
    why: The ones over the pool size are queued rather than refused. Refusal is what happens over max_client_conn.
  - text: Two clients at a time and fifty server connections held in reserve.
    why: The two numbers are the other way round. The pooler accepts many clients and holds few server connections.
  - text: Fifty is the queue length and two is how many clients can wait.
    why: Neither. The queue is bounded by max_client_conn and by query_wait_timeout, not by the pool size.
explain: max_client_conn is sized by the total number of connections every application instance will ever hold at once, and the pool size by how much concurrency the database can actually do, which is why the first is normally many times the second.
```

```quiz
id: cn-q9
question: What does MySQL do about connections that PostgreSQL does not?
options:
  - text: It lets you change max_connections on a running server, caches the threads it serves connections from, and counts the refusals it has sent.
    correct: true
  - text: It reserves two kinds of slot for privileged accounts, the way reserved_connections and superuser_reserved_connections do.
    why: MySQL has one extra connection for an account with the right privilege, not two settings worth of reserved slots.
  - text: It has no limit on connections at all, since threads are cheap.
    why: max_connections is a hundred and fifty one by default and running out of it gives error 1040.
  - text: It pools sessions internally, so a pooler in front of MySQL is pointless.
    why: The thread cache pools threads, not sessions. The session state still belongs to the client, and a busy application still wants a pooler.
explain: The thread model makes connecting cheaper and the dynamic setting makes the limit easier to manage, and against that MySQL offers an idle timeout that is on by default, which is what disconnects an application pool that has been holding connections overnight.
```

```task
id: cn-what-one-costs
title: "What one connection is"
goal: |
  Open one extra session that stays idle under the application name `tk-one` and measure it. Write four files.

  1. `procs.txt` -- how many server processes with a title beginning `postgres: 18/main: learner learner` the connection added, as a single number counted before and after.
  2. `who.txt` -- one line with the session's `backend_type`, `wait_event_type` and `wait_event` separated by single spaces.
  3. `title.txt` -- the process title of that session exactly as `ps` prints it.
  4. `cost.txt` -- one line with two words, `yes` or `no` for whether the session's `VmRSS` in `/proc` is under sixty four megabytes, then the same for whether its `RssAnon` is under sixteen megabytes.

  Stop the session when you are done.
folder: /home/learner/lab/cn-lab/one
setup: |
  mkdir -p /home/learner/lab/cn-lab/one
  psql -q -c "select count(pg_terminate_backend(pid)) from pg_stat_activity where application_name like 'tk-%'" > /dev/null
hints:
  - 'A session that runs one statement and then sleeps can be made with a subshell, and the loop that waits for it should ask pg_stat_activity rather than sleeping for a fixed time.'
  - 'ps -eo args piped into grep -c counts the processes, and ps -o args= -p prints one title with no header.'
  - 'The two lines in /proc/PID/status are in kilobytes, so sixty four megabytes is 65536 and sixteen is 16384.'
checks:
  - name: one connection is one process
    run: cd /home/learner/lab/cn-lab/one && test -s procs.txt && cat procs.txt
    expect: |
      1
  - name: and it is a client backend waiting for the client
    run: cd /home/learner/lab/cn-lab/one && test -s who.txt && cat who.txt
    expect: |
      client backend Client ClientRead
  - name: the title says who it is and what it is doing
    run: cd /home/learner/lab/cn-lab/one && test -s title.txt && cat title.txt
    expect: |
      postgres: 18/main: learner learner [local] idle
  - name: and most of its resident memory is shared
    run: cd /home/learner/lab/cn-lab/one && test -s cost.txt && cat cost.txt
    expect: |
      yes yes
solution: |
  cd /home/learner/lab/cn-lab/one
  rm -f procs.txt who.txt title.txt cost.txt
  N1=$(ps -eo args | grep -c "^postgres: 18/main: learner learner")
  ((printf 'select 1;\n'; sleep 25) | PGAPPNAME=tk-one psql -q > /dev/null 2>&1 &)
  until psql -tAq -c "select count(*) from pg_stat_activity where application_name = 'tk-one' and state = 'idle'" | grep -qx 1; do sleep 0.1; done
  N2=$(ps -eo args | grep -c "^postgres: 18/main: learner learner")
  echo $((N2 - N1)) > procs.txt
  psql -tAqF ' ' -c "select backend_type, wait_event_type, wait_event from pg_stat_activity where application_name = 'tk-one'" > who.txt
  P=$(psql -tAq -c "select pid from pg_stat_activity where application_name = 'tk-one'")
  ps -o args= -p "$P" > title.txt
  awk '/^VmRSS:/ {a = ($2 < 65536 ? "yes" : "no")} /^RssAnon:/ {b = ($2 < 16384 ? "yes" : "no")} END {print a, b}' /proc/"$P"/status > cost.txt
  psql -q -c "select count(pg_terminate_backend(pid)) from pg_stat_activity where application_name = 'tk-one'" > /dev/null
```

```task
id: cn-three-ways-to-say-no
title: "Three ways to say no"
goal: |
  Make a role `tk_app` that can log in with the password `labpass` and a connection limit of two, and a database `tk_db` with a connection limit of one. Write four files.

  1. `role.txt` -- the `FATAL` part of the message a third connection as `tk_app` gets while two of its sessions are open, with everything before the word `FATAL` cut away.
  2. `db.txt` -- the same for a second connection as `tk_app` into `tk_db` while one session is open there.
  3. `super.txt` -- the `current_user` a superuser sees when it connects to `tk_db` while that database is at its limit.
  4. `contexts.txt` -- three lines of a setting name and its context separated by a space, for `max_connections`, `reserved_connections` and `superuser_reserved_connections`, ordered by name.

  Stop the sessions and drop the database and the role when you are done.
folder: /home/learner/lab/cn-lab/limits
setup: |
  mkdir -p /home/learner/lab/cn-lab/limits
  psql -q -c "select count(pg_terminate_backend(pid)) from pg_stat_activity where application_name like 'tk-%'" > /dev/null
  psql -q -c "set client_min_messages = warning" -c "drop database if exists tk_db" -c "drop role if exists tk_app" > /dev/null
hints:
  - 'A non-superuser cannot connect over the Unix socket here because that line of pg_hba.conf asks for peer authentication, so use -h 127.0.0.1 with PGPASSWORD.'
  - 'grep -o with a pattern anchored on the word FATAL keeps the part of the line you want and throws away the connection details before it.'
  - 'The role limit is checked before the database limit, so give the role enough room that the second refusal is about the database.'
checks:
  - name: the role limit refuses by name
    run: cd /home/learner/lab/cn-lab/limits && test -s role.txt && cat role.txt
    expect: |
      FATAL:  too many connections for role "tk_app"
  - name: and so does the database limit
    run: cd /home/learner/lab/cn-lab/limits && test -s db.txt && cat db.txt
    expect: |
      FATAL:  too many connections for database "tk_db"
  - name: neither one applies to a superuser
    run: cd /home/learner/lab/cn-lab/limits && test -s super.txt && cat super.txt
    expect: |
      learner
  - name: and the global limit needs a restart
    run: cd /home/learner/lab/cn-lab/limits && test -s contexts.txt && cat contexts.txt
    expect: |
      max_connections postmaster
      reserved_connections postmaster
      superuser_reserved_connections postmaster
solution: |
  cd /home/learner/lab/cn-lab/limits
  rm -f role.txt db.txt super.txt contexts.txt
  psql -q -c "create role tk_app login password 'labpass' connection limit 2" > /dev/null
  psql -q -c "create database tk_db connection limit 1" > /dev/null
  for Q in 1 2; do (PGPASSWORD=labpass PGAPPNAME=tk-role psql -h 127.0.0.1 -U tk_app -d learner -q -c "select pg_sleep(30)" > /dev/null 2>&1 &) ; done
  until psql -tAq -c "select count(*) from pg_stat_activity where application_name = 'tk-role'" | grep -qx 2; do sleep 0.1; done
  PGPASSWORD=labpass psql -h 127.0.0.1 -U tk_app -d learner -tAc "select 1" 2>&1 | grep -o "FATAL.*" > role.txt
  psql -q -c "select count(pg_terminate_backend(pid)) from pg_stat_activity where application_name = 'tk-role'" > /dev/null
  (PGPASSWORD=labpass PGAPPNAME=tk-db psql -h 127.0.0.1 -U tk_app -d tk_db -q -c "select pg_sleep(30)" > /dev/null 2>&1 &)
  until psql -tAq -c "select count(*) from pg_stat_activity where application_name = 'tk-db'" | grep -qx 1; do sleep 0.1; done
  PGPASSWORD=labpass psql -h 127.0.0.1 -U tk_app -d tk_db -tAc "select 1" 2>&1 | grep -o "FATAL.*" > db.txt
  psql -d tk_db -tAc "select current_user" > super.txt
  psql -tAqF ' ' -c "select name, context from pg_settings where name in ('max_connections', 'reserved_connections', 'superuser_reserved_connections') order by name" > contexts.txt
  psql -q -c "select count(pg_terminate_backend(pid)) from pg_stat_activity where application_name = 'tk-db'" > /dev/null
  psql -q -c "set client_min_messages = warning" -c "drop database if exists tk_db" -c "drop role if exists tk_app" > /dev/null
```

```task
id: cn-a-pooler-in-front
title: "A pooler in front"
goal: |
  Run two poolers on 127.0.0.1, one in transaction mode on port 6432 and one in session mode on port 6433, both with a pool size of two for the `learner` database over the Unix socket, with `auth_type = trust` and `learner` as an admin user. A MySQL table is not needed, but a SQLite database `tk.db` is built for you. Write four files.

  1. `pool.txt` -- two lines. The first is `cl_active N cl_waiting N sv_active N sv_idle N` from `show pools` for the `learner` pool while six clients are each running a four second sleep through port 6432. The second is how many client backends PostgreSQL itself reports at that moment, with only the transaction mode pooler started so far.
  2. `leak.txt` -- one line with two values separated by a space. Set `statement_timeout` to 1234 in one client through port 6432 and read it back in another, then do the same through port 6433 with 4321.
  3. `mysql.txt` -- the `ERROR` part of what a non privileged MySQL account gets when `max_connections` is four and four sessions are already sleeping. Put the limit back to 151 afterwards.
  4. `sqlite.txt` -- the message SQLite gives a second writer that will not wait.

  Stop both poolers when you are done.
folder: /home/learner/lab/cn-lab/pooled
setup: |
  mkdir -p /home/learner/lab/cn-lab/pooled
  rm -f /home/learner/lab/cn-lab/pooled/tk.db
  sqlite3 /home/learner/lab/cn-lab/pooled/tk.db "create table t (id integer primary key, note text not null); insert into t values (1, 'a');"
  psql -q -c "select count(pg_terminate_backend(pid)) from pg_stat_activity where application_name like 'tk-%'" > /dev/null
hints:
  - 'show pools is not SQL, so the way to read one column out of it is to pipe psql -tAq through awk with the pipe as the field separator.'
  - 'A pooler is started with pgbouncer -d and stopped with pkill -x pgbouncer, and the second configuration can be made from the first with sed.'
  - 'MySQL always allows one more connection for an account with the right privilege, which is how your own session can still read Threads_connected while the limit is full.'
checks:
  - name: the pool is small and the server sees only the pool
    run: cd /home/learner/lab/cn-lab/pooled && test -s pool.txt && cat pool.txt
    expect: |
      cl_active 2 cl_waiting 4 sv_active 2 sv_idle 0
      3
  - name: transaction mode leaks a setting and session mode does not
    run: cd /home/learner/lab/cn-lab/pooled && test -s leak.txt && cat leak.txt
    expect: |
      1234ms 0
  - name: mysql refuses with its own error number
    run: cd /home/learner/lab/cn-lab/pooled && test -s mysql.txt && cat mysql.txt
    expect: |
      ERROR 1040 (08004): Too many connections
  - name: and sqlite has one writer at a time
    run: cd /home/learner/lab/cn-lab/pooled && test -s sqlite.txt && cat sqlite.txt
    expect: |
      database is locked
solution: |
  cd /home/learner/lab/cn-lab/pooled
  rm -f pool.txt leak.txt mysql.txt sqlite.txt pgb.ini pgbs.ini users.txt pgb.log pgbs.log pgb.pid pgbs.pid locked.py
  pkill -x pgbouncer
  printf '[databases]\nlearner = host=/var/run/postgresql dbname=learner\n[pgbouncer]\nlisten_addr = 127.0.0.1\nlisten_port = 6432\nauth_type = trust\nauth_file = /home/learner/lab/cn-lab/pooled/users.txt\nadmin_users = learner\npool_mode = transaction\nmax_client_conn = 50\ndefault_pool_size = 2\nlogfile = /home/learner/lab/cn-lab/pooled/pgb.log\npidfile = /home/learner/lab/cn-lab/pooled/pgb.pid\nignore_startup_parameters = extra_float_digits\n' > pgb.ini
  printf '"learner" ""\n' > users.txt
  sed -e 's/^listen_port = 6432/listen_port = 6433/' -e 's/^pool_mode = transaction/pool_mode = session/' -e 's#pooled/pgb.log#pooled/pgbs.log#' -e 's#pooled/pgb.pid#pooled/pgbs.pid#' pgb.ini > pgbs.ini
  pgbouncer -d pgb.ini
  until psql -h 127.0.0.1 -p 6432 -d learner -tAq -c "select 1" | grep -qx 1; do sleep 0.1; done
  for Q in $(seq 1 6); do (psql -h 127.0.0.1 -p 6432 -d learner -q -c "select pg_sleep(4)" > /dev/null 2>&1 &) ; done
  until psql -h 127.0.0.1 -p 6432 -d pgbouncer -tAq -c "show pools" | awk -F'|' '$1 == "learner" {print $4}' | grep -qx 4; do sleep 0.1; done
  psql -h 127.0.0.1 -p 6432 -d pgbouncer -tAq -c "show pools" | awk -F'|' '$1 == "learner" {print "cl_active " $3, "cl_waiting " $4, "sv_active " $7, "sv_idle " $10}' > pool.txt
  psql -tAq -c "select count(*) from pg_stat_activity where backend_type = 'client backend'" >> pool.txt
  until psql -h 127.0.0.1 -p 6432 -d pgbouncer -tAq -c "show pools" | awk -F'|' '$1 == "learner" {print $3 + $4}' | grep -qx 0; do sleep 0.2; done
  pgbouncer -d pgbs.ini
  until psql -h 127.0.0.1 -p 6433 -d learner -tAq -c "select 1" | grep -qx 1; do sleep 0.1; done
  psql -h 127.0.0.1 -p 6432 -d learner -q -c "set statement_timeout = 1234" > /dev/null
  T=$(psql -h 127.0.0.1 -p 6432 -d learner -tAc "show statement_timeout")
  psql -h 127.0.0.1 -p 6433 -d learner -q -c "set statement_timeout = 4321" > /dev/null
  U=$(psql -h 127.0.0.1 -p 6433 -d learner -tAc "show statement_timeout")
  echo "$T $U" > leak.txt
  mysql -e "drop user if exists tk_m@'%'" > /dev/null
  mysql -e "create user tk_m@'%' identified by 'labpass'" > /dev/null
  mysql -e "set global max_connections = 4" > /dev/null
  for Q in $(seq 1 4); do (mysql -N -e "select sleep(8)" > /dev/null 2>&1 &) ; done
  until [ "$(mysql -N -e "select variable_value from performance_schema.global_status where variable_name = 'Threads_connected'")" = 5 ]; do sleep 0.2; done
  MYSQL_PWD=labpass mysql -u tk_m -h 127.0.0.1 -N -e "select 1" 2>&1 | grep -o "ERROR 1040.*" > mysql.txt
  mysql -e "set global max_connections = 151" > /dev/null
  mysql -e "drop user tk_m@'%'" > /dev/null
  printf 'import sqlite3\na = sqlite3.connect("tk.db", isolation_level=None, timeout=0)\nb = sqlite3.connect("tk.db", isolation_level=None, timeout=0)\na.execute("begin immediate")\ntry:\n    b.execute("begin immediate")\n    print("the second writer got in")\nexcept sqlite3.OperationalError as e:\n    print(e)\na.execute("rollback")\na.close()\nb.close()\n' > locked.py
  python3 locked.py > sqlite.txt
  pkill -x pgbouncer
```
