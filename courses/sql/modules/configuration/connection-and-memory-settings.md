---
id: connection-and-memory-settings
title: "Connection and memory settings"
summary: "The slots a cluster has and the three kinds of reservation on them, the four other settings that are also slots, and the per operation allowances that make the worst case a multiplication rather than a number."
minutes: 50
objectives:
  - "Set the connection slots and both kinds of reserved slot, and recognise the three refusal messages."
  - "Add up the process slots a cluster really has, and watch the shared memory and semaphore counts follow."
  - "Say why a per operation allowance is not a per query or per connection one."
  - "Compute the worst case a load can take from the allowances and the slot count."
  - "Free a slot that a client is holding and will not give back."
---

A connection is a process, a process is a slot, and a slot is reserved at startup whether anybody connects or not. That single fact explains why `max_connections` needs a restart, why a cluster with a thousand slots is slower than one with two hundred even while idle, and why the answer to a connection pool is almost never a larger number here.

The memory half of the lesson is the same idea in a different register. Nothing in the configuration says how much memory a backend may use. What the settings say is how much one operation inside a query may use, and the number of operations is decided by the planner. The worst case is therefore a multiplication, and this lesson does the multiplication.

Everything happens in `/home/learner/lab/cm`, on port 5445, with a cluster deliberately given far too few slots so that running out of them takes seven connections rather than a hundred.

## Ten slots, three of them spoken for

```console runnable
$ initdb -D pc -U learner --locale=C --encoding=UTF8 > initdb.log 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ printf 'max_connections = 10\nsuperuser_reserved_connections = 3\n' >> pc/postgresql.conf; tail -2 pc/postgresql.conf
max_connections = 10
superuser_reserved_connections = 3
```

```console runnable
$ pg_ctl -D pc -l pc.log -o "-p 5445 -k /home/learner/lab/cm" start | tail -1
server started
```

```console runnable
$ export PGHOST=/home/learner/lab/cm PGPORT=5445 PGDATABASE=postgres
```

```console runnable
$ psql -c "select name, setting, context from pg_settings where name in ('max_connections', 'superuser_reserved_connections', 'reserved_connections') order by 1"
              name              | setting |  context   
--------------------------------+---------+------------
 max_connections                | 10      | postmaster
 reserved_connections           | 0       | postmaster
 superuser_reserved_connections | 3       | postmaster
(3 rows)
```

Three settings and all three are `postmaster` context. `max_connections` is the number of client slots the postmaster allocates at startup. `superuser_reserved_connections` holds some of them back for superusers, and `reserved_connections`, which arrived in version sixteen, holds some back for a role that has been granted a particular privilege. Both of the reservations come out of `max_connections` rather than being added to it, so a cluster with ten and three is a cluster where an ordinary role can have seven.

```console runnable
$ psql -c "create role app login"
CREATE ROLE
```

```console runnable
$ for i in 1 2 3 4 5 6 7; do psql -w -U app -q -c "select pg_sleep(12)" > /dev/null 2>&1 & done; sleep 2; psql -tAq -c "select count(*) from pg_stat_activity where usename = 'app'"
7
```

Seven ordinary connections, which is exactly the budget.

```console runnable
$ psql -w -U app -tAq -c "select 1" 2>&1 | head -1
psql: error: connection to server on socket "/home/learner/lab/cm/.s.PGSQL.5445" failed: FATAL:  remaining connection slots are reserved for roles with the SUPERUSER attribute
```

The first refusal, and it is worth reading carefully, because it does not say the server is full. It says the remaining slots are reserved, which means there are slots and this role may not have them.

```console runnable
$ psql -w -tAq -c "select current_user"
learner
```

```console runnable
$ for i in 1 2 3; do psql -w -q -c "select pg_sleep(8)" > /dev/null 2>&1 & done; sleep 2; psql -w -tAq -c "select 1" 2>&1 | head -1
psql: error: connection to server on socket "/home/learner/lab/cm/.s.PGSQL.5445" failed: FATAL:  sorry, too many clients already
```

The second refusal is the one people recognise. Three superuser connections took the three reserved slots, all ten are now in use, and there is nothing left for anybody.

Two different messages for what looks like one condition, and the difference matters when you are reading a log at three in the morning. The first says to raise the reservation or stop connecting as that role. The second says the cluster is genuinely out.

```console runnable
$ wait; psql -c "select backend_type, count(*) from pg_stat_activity group by 1 order by 1"
         backend_type         | count 
------------------------------+-------
 autovacuum launcher          |     1
 background writer            |     1
 checkpointer                 |     1
 client backend               |     1
 io worker                    |     3
 logical replication launcher |     1
 walwriter                    |     1
(7 rows)
```

Once the sleepers finish, the cluster is back to one client connection and eight processes that are not clients at all. The point of the listing is that `max_connections` does not govern any of those eight. They have slots of their own.

## The slots that are not client slots

```console runnable
$ psql -c "select name, setting, context from pg_settings where name in ('autovacuum_worker_slots', 'max_worker_processes', 'max_wal_senders', 'max_prepared_transactions') order by 1"
           name            | setting |  context   
---------------------------+---------+------------
 autovacuum_worker_slots   | 16      | postmaster
 max_prepared_transactions | 0       | postmaster
 max_wal_senders           | 10      | postmaster
 max_worker_processes      | 8       | postmaster
(4 rows)
```

```console runnable
$ psql -tAq -c "select (select setting::int from pg_settings where name = 'max_connections') + (select setting::int from pg_settings where name = 'autovacuum_worker_slots') + (select setting::int from pg_settings where name = 'max_worker_processes') + (select setting::int from pg_settings where name = 'max_wal_senders') + 1 as backend_slots"
45
```

Four more settings, all of them `postmaster`, and all of them slots. Every one of those processes needs an entry in the array the postmaster allocates, so the real total is the sum plus one for the postmaster's own bookkeeping, which is forty five on a cluster whose `max_connections` is ten.

That is the number to carry around. Raising `max_connections` raises it, and so does raising the worker processes, the write ahead log senders or the autovacuum slots, and every structure in shared memory that is sized per process is sized against the total rather than against `max_connections`.

```console runnable
$ psql -tAq -c "select current_setting('shared_memory_size'), current_setting('num_os_semaphores')"
143MB|84
```

Two settings that are not settings at all but computed answers, which [[the-server]] introduced. The first is how much shared memory the postmaster will ask the kernel for, and the second is how many semaphores it will want. Both are available before the server starts, which is the only time they are any use.

```console runnable
$ pg_ctl -D pc -m fast stop | tail -1
server stopped
```

```console runnable
$ for n in 10 100 500; do sed -i "s/^max_connections = .*/max_connections = $n/" pc/postgresql.conf; echo "$n connections: $(postgres -C shared_memory_size -D pc) MB of shared memory, $(postgres -C num_os_semaphores -D pc) semaphores"; done
10 connections: 143 MB of shared memory, 84 semaphores
100 connections: 150 MB of shared memory, 174 semaphores
500 connections: 172 MB of shared memory, 574 semaphores
```

Fifty times the connections for twenty nine extra megabytes, which is less than people expect, and an extra semaphore for every single slot, which is more. The semaphore count tracks the process total exactly: subtract the forty five computed above from the eighty four here and the remainder is thirty nine, and that remainder does not move when `max_connections` does.

```console runnable
$ sed -i "s/^max_connections = .*/max_connections = 10/" pc/postgresql.conf; echo "max_worker_processes = 24" >> pc/postgresql.conf; echo "24 workers: $(postgres -C shared_memory_size -D pc) MB, $(postgres -C num_os_semaphores -D pc) semaphores"
24 workers: 144 MB, 100 semaphores
```

```console runnable
$ sed -i '/^max_worker_processes = 24/d' pc/postgresql.conf; postgres -C num_os_semaphores -D pc
84
```

Sixteen more worker processes, sixteen more semaphores, one more megabyte. The arithmetic is the same whichever knob you turn, which is the whole point of adding them up rather than looking at `max_connections` alone.

## A reservation for somebody who is not a superuser

Holding slots back for superusers is a last resort, because it means the only person who can get in when the application has filled the cluster is somebody with every privilege there is. Version sixteen added a second reservation that can be granted.

```console runnable
$ sed -i "s/^superuser_reserved_connections = .*/superuser_reserved_connections = 1/" pc/postgresql.conf; echo "reserved_connections = 2" >> pc/postgresql.conf; tail -2 pc/postgresql.conf
superuser_reserved_connections = 1
reserved_connections = 2
```

```console runnable
$ pg_ctl -D pc -l pc.log -o "-p 5445 -k /home/learner/lab/cm" start | tail -1
server started
```

```console runnable
$ psql -tAq -c "select name, setting from pg_settings where name like '%reserved_connections' order by 1"
reserved_connections|2
superuser_reserved_connections|1
```

One slot for superusers and two for whoever has been granted the new privilege, which leaves seven for everybody else on a cluster of ten.

```console runnable
$ psql -c "create role vip login"
CREATE ROLE
```

```console runnable
$ psql -c "grant pg_use_reserved_connections to vip"
GRANT ROLE
```

The privilege is a predefined role, and granting it is the whole of the setup. There is no separate setting naming which roles may use the reserved slots.

```console runnable
$ for i in 1 2 3 4 5 6 7; do psql -w -U app -q -c "select pg_sleep(12)" > /dev/null 2>&1 & done; sleep 2; psql -tAq -c "select count(*) from pg_stat_activity where usename = 'app'"
7
```

```console runnable
$ psql -w -U app -tAq -c "select 1" 2>&1 | head -1
psql: error: connection to server on socket "/home/learner/lab/cm/.s.PGSQL.5445" failed: FATAL:  remaining connection slots are reserved for roles with privileges of the "pg_use_reserved_connections" role
```

```console runnable
$ psql -w -U vip -tAq -c "select current_user" 2>&1 | head -1
vip
```

The same seven ordinary connections, the same refusal for the eighth, and a role with the grant walking straight past it. That is the shape worth building into a cluster before it is needed: an administrative account that can always get in, holding no more privilege than it needs.

```console runnable
$ wait; psql -tAq -c "select count(*) from pg_stat_activity where backend_type = 'client backend'"
1
```

## Raising the number

```console runnable
$ psql -c "alter system set max_connections = 20"
ALTER SYSTEM
```

```console runnable
$ N=$(wc -l < pc.log); psql -tAq -c "select pg_reload_conf()" > /dev/null; until [ "$(wc -l < pc.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; psql -tAq -c "select setting, pending_restart from pg_settings where name = 'max_connections'"
10|t
```

```console runnable
$ tail -n +$((N + 1)) pc.log | sed -E 's/^[^]]+\] //'
LOG:  received SIGHUP, reloading configuration files
LOG:  parameter "max_connections" cannot be changed without restarting the server
LOG:  configuration file "/home/learner/lab/cm/pc/postgresql.auto.conf" contains errors; unaffected changes were applied
```

The value in the file is twenty and the value in force is ten, which is what `pending_restart` is for and what [[the-server]] showed with other settings. The log is more interesting than the flag. The parameter could not be changed, so the file containing it is reported as containing errors, and the message says that unaffected changes were applied: everything else in that file took effect and this one line did not.

```console runnable
$ pg_ctl -D pc -m fast restart -l pc.log -o "-p 5445 -k /home/learner/lab/cm" > /dev/null 2>&1; sleep 1; psql -tAq -c "select setting, pending_restart, source from pg_settings where name = 'max_connections'"
20|f|configuration file
```

After the restart the flag clears and the source becomes the file. There is no way to raise the slot count on a running server, in this engine, at all.

That is the reason connection pooling exists. A pool keeps a small number of server connections and hands them to a large number of clients, which is a different thing from a large `max_connections`, because the cost of a slot is paid whether or not anybody is sitting in it.

```console runnable
$ psql -c "alter system reset max_connections"
ALTER SYSTEM
```

## Getting a slot back

A slot that a client is holding and not using is the most common way a cluster runs out, and there are three settings for it.

```console runnable
$ psql -c "select name, setting, unit, context from pg_settings where name in ('authentication_timeout', 'idle_in_transaction_session_timeout', 'idle_session_timeout', 'tcp_keepalives_idle', 'client_connection_check_interval') order by 1"
                name                 | setting | unit | context 
-------------------------------------+---------+------+---------
 authentication_timeout              | 60      | s    | sighup
 client_connection_check_interval    | 0       | ms   | user
 idle_in_transaction_session_timeout | 0       | ms   | user
 idle_session_timeout                | 0       | ms   | user
 tcp_keepalives_idle                 | 0       | s    | user
(5 rows)
```

Five settings, four of which are `user` context and can therefore be set per role or per database, which is how they are usually deployed. `authentication_timeout` governs how long a half finished connection may sit there. `idle_in_transaction_session_timeout` is the one that matters most, because a session that opened a transaction and went away holds locks and holds back vacuum as well as holding a slot. `idle_session_timeout` is the blunter version for a session that is merely idle. `tcp_keepalives_idle` and `client_connection_check_interval` are about a client that has gone away without saying so.

```console runnable
$ { echo "set idle_in_transaction_session_timeout = '1s';"; echo "begin;"; sleep 3; echo "select 1;"; } | psql 2>&1 | tail -5
FATAL:  terminating connection due to idle-in-transaction timeout
server closed the connection unexpectedly
	This probably means the server terminated abnormally
	before or while processing the request.
connection to server was lost
```

```console runnable
$ tail -1 pc.log | sed -E 's/^[^]]+\] //'
FATAL:  terminating connection due to idle-in-transaction timeout
```

One second of sitting inside a transaction and the server closed the connection. The client sees a lost connection with no explanation worth reading, and the server log has the sentence that explains it, which is a good reason to set the parameter and a better reason to tell the application team you have set it.

```console runnable
$ psql -q -c "select pg_sleep(6)" > /dev/null 2>&1 & sleep 1; psql -tAq -c "select pg_terminate_backend(pid) from pg_stat_activity where query like 'select pg_sleep%' and pid <> pg_backend_pid()"; wait
t
```

The manual version takes a process identifier and returns true. It is the escape hatch when a slot is held by something that no timeout covers, and the function is available to any role that has been granted the right predefined role rather than only to superusers, which [[roles-and-security]] covers.

## The allowances are per operation

```console runnable
$ psql -c "select name, setting, unit, boot_val, context from pg_settings where name in ('work_mem', 'hash_mem_multiplier', 'maintenance_work_mem', 'autovacuum_work_mem', 'temp_buffers', 'logical_decoding_work_mem') order by 1"
           name            | setting | unit | boot_val | context 
---------------------------+---------+------+----------+---------
 autovacuum_work_mem       | -1      | kB   | -1       | sighup
 hash_mem_multiplier       | 2       |      | 2        | user
 logical_decoding_work_mem | 65536   | kB   | 65536    | user
 maintenance_work_mem      | 65536   | kB   | 65536    | user
 temp_buffers              | 1024    | 8kB  | 1024     | user
 work_mem                  | 4096    | kB   | 4096     | user
(6 rows)
```

Six settings and only one of them is about a connection. The rest are about operations inside a query, and `work_mem` is the one everybody has heard of and the one most often misread. It is not a budget for a session, and it is not a budget for a query. It is what one node of one plan may use before it starts writing to disk.

```console runnable
$ psql -c "create table t (i int, s text)"
CREATE TABLE
```

```console runnable
$ psql -c "insert into t select g, 'row ' || g from generate_series(1, 200000) g"
INSERT 0 200000
```

```console runnable
$ psql -c "vacuum analyze t"
VACUUM
```

Two hundred thousand rows, enough that a sort of them does not fit in the default allowance.

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 0" -c "set enable_hashjoin = off" -c "set work_mem = '4MB'" -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from t a join t b using (i)"
SET
SET
SET
                               QUERY PLAN                                
-------------------------------------------------------------------------
 Aggregate (actual rows=1.00 loops=1)
   ->  Merge Join (actual rows=200000.00 loops=1)
         Merge Cond: (a.i = b.i)
         ->  Sort (actual rows=200000.00 loops=1)
               Sort Key: a.i
               Sort Method: external merge  Disk: 2360kB
               ->  Seq Scan on t a (actual rows=200000.00 loops=1)
         ->  Materialize (actual rows=200000.00 loops=1)
               Storage: Memory  Maximum Storage: 17kB
               ->  Sort (actual rows=200000.00 loops=1)
                     Sort Key: b.i
                     Sort Method: external merge  Disk: 2360kB
                     ->  Seq Scan on t b (actual rows=200000.00 loops=1)
(13 rows)
```

A merge join with a sort on each side, and each sort reports the same thing independently: an external merge of two thousand three hundred and sixty kilobytes on disk, because four megabytes was not enough. Parallelism is switched off so the plan stays readable, and the hash join is switched off so the planner has to sort. The right hand side also picked up a materialise node, which is the merge join keeping a window of rows in case it has to rewind.

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 0" -c "set enable_hashjoin = off" -c "set work_mem = '64MB'" -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from t a join t b using (i)"
SET
SET
SET
                            QUERY PLAN                             
-------------------------------------------------------------------
 Aggregate (actual rows=1.00 loops=1)
   ->  Merge Join (actual rows=200000.00 loops=1)
         Merge Cond: (a.i = b.i)
         ->  Sort (actual rows=200000.00 loops=1)
               Sort Key: a.i
               Sort Method: quicksort  Memory: 6145kB
               ->  Seq Scan on t a (actual rows=200000.00 loops=1)
         ->  Sort (actual rows=200000.00 loops=1)
               Sort Key: b.i
               Sort Method: quicksort  Memory: 6145kB
               ->  Seq Scan on t b (actual rows=200000.00 loops=1)
(11 rows)
```

At sixty four megabytes both sorts are quicksorts in memory, and each reports six thousand one hundred and forty five kilobytes. That is the sentence to take away. The query used twelve megabytes, not six, because the allowance applies to each sort separately, and a plan with ten sorts in it would have used sixty.

Nothing warns you about this. There is no setting that caps a query, and `explain` will not add the numbers up for you.

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 0" -c "set work_mem = '4MB'" -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from (select distinct s from t) x"
SET
SET
                          QUERY PLAN                          
--------------------------------------------------------------
 Aggregate (actual rows=1.00 loops=1)
   ->  HashAggregate (actual rows=200000.00 loops=1)
         Group Key: t.s
         Batches: 5  Memory Usage: 8249kB  Disk Usage: 3464kB
         ->  Seq Scan on t (actual rows=200000.00 loops=1)
(5 rows)
```

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 0" -c "set work_mem = '4MB'" -c "set hash_mem_multiplier = 4" -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from (select distinct s from t) x"
SET
SET
SET
                        QUERY PLAN                         
-----------------------------------------------------------
 Aggregate (actual rows=1.00 loops=1)
   ->  HashAggregate (actual rows=200000.00 loops=1)
         Group Key: t.s
         Batches: 1  Memory Usage: 10521kB
         ->  Seq Scan on t (actual rows=200000.00 loops=1)
(5 rows)
```

The multiplier is the other half. A hash node is allowed `work_mem` times `hash_mem_multiplier`, which defaults to two, so a four megabyte allowance is eight megabytes for a hash. Eight was not enough here, so the aggregate spilled into five batches and wrote three and a half megabytes to disk. Raising the multiplier to four gives sixteen megabytes, the whole hash table fits in ten and a half, and the batch count drops to one.

That is the setting to reach for when the problem is hashes rather than sorts, because it buys memory for the nodes that are bad at spilling without buying it for every sort in the cluster.

```console runnable
$ psql -c "set temp_buffers = '16MB'" -c "create temp table tt (i int)" -c "insert into tt values (1)" -c "set temp_buffers = '32MB'" 2>&1 | tail -3
INSERT 0 1
ERROR:  invalid value for parameter "temp_buffers": 4096
DETAIL:  "temp_buffers" cannot be changed after any temporary tables have been accessed in the session.
```

The one allowance that is per connection rather than per operation is also the one with a rule of its own. `temp_buffers` is the private buffer pool a session uses for temporary tables, and it cannot be changed once the session has touched one. The error quotes the value in blocks rather than the megabytes that were asked for, which is a small reminder that the unit for this one is eight kilobyte blocks.

## The multiplication

```console runnable
$ psql -tAq -c "select pg_size_pretty(((select setting::bigint from pg_settings where name = 'max_connections') * (select setting::bigint from pg_settings where name = 'work_mem') * 1024)) as one_sort_each"
80 MB
```

```console runnable
$ psql -tAq -c "select pg_size_pretty(((select setting::bigint from pg_settings where name = 'autovacuum_max_workers') * (select setting::bigint from pg_settings where name = 'maintenance_work_mem') * 1024)) as autovacuum_worst_case"
192 MB
```

Two numbers that are not predictions. The first says that if every one of the ten slots were full and every session ran one query with one sort in it, the cluster would want eighty megabytes on top of its shared memory. The second says that three autovacuum workers each entitled to sixty four megabytes is a hundred and ninety two.

The honest version of the first number multiplies by the number of memory hungry nodes a plan typically has, which on a reporting workload is rarely one. A cluster with two hundred connections and four megabytes of `work_mem` is already eight hundred megabytes at one node each, and a dashboard query with six sorts and two hashes turns that into something no machine has.

This is why the usual advice is to keep `work_mem` small in the configuration and raise it for the sessions that need it, which the first lesson of this module showed how to do for a role, a database or one function.

```console runnable
$ psql -c "select name, setting, unit, context from pg_settings where name in ('max_locks_per_transaction', 'max_pred_locks_per_transaction', 'max_files_per_process', 'max_stack_depth') order by 1"
              name              | setting | unit |  context   
--------------------------------+---------+------+------------
 max_files_per_process          | 1000    |      | postmaster
 max_locks_per_transaction      | 64      |      | postmaster
 max_pred_locks_per_transaction | 64      |      | postmaster
 max_stack_depth                | 2048    | kB   | superuser
(4 rows)
```

```console runnable
$ psql -tAq -c "select (select setting::int from pg_settings where name = 'max_locks_per_transaction') * ((select setting::int from pg_settings where name = 'max_connections') + (select setting::int from pg_settings where name = 'autovacuum_worker_slots') + (select setting::int from pg_settings where name = 'max_worker_processes') + (select setting::int from pg_settings where name = 'max_wal_senders') + 1 + (select setting::int from pg_settings where name = 'max_prepared_transactions')) as lock_table_entries"
3520
```

Two more per process allocations that are easy to forget. The lock table is sized once at startup as `max_locks_per_transaction` times the process total, which is three and a half thousand entries here, and it is a cluster wide pool rather than a per transaction limit: one transaction touching five thousand partitions can exhaust it on its own. `max_files_per_process` caps file descriptors per backend, and `max_stack_depth` is the only one of the four that an ordinary session can change.

```console runnable
$ psql -c "select name, pg_size_pretty(allocated_size) from pg_shmem_allocations where name in ('Buffer Blocks', 'Shared Buffer Lookup Table', 'PROCLOCK hash', 'LOCK hash', 'Proc Array') order by 1"
            name            | pg_size_pretty 
----------------------------+----------------
 Buffer Blocks              | 128 MB
 LOCK hash                  | 2944 bytes
 PROCLOCK hash              | 2944 bytes
 Proc Array                 | 384 bytes
 Shared Buffer Lookup Table | 2944 bytes
(5 rows)
```

```console runnable
$ psql -c "select name, setting, unit, context from pg_settings where name in ('shared_buffers', 'effective_cache_size', 'huge_pages', 'wal_buffers') order by 1"
         name         | setting | unit |  context   
----------------------+---------+------+------------
 effective_cache_size | 524288  | 8kB  | user
 huge_pages           | try     |      | postmaster
 shared_buffers       | 16384   | 8kB  | postmaster
 wal_buffers          | 512     | 8kB  | postmaster
(4 rows)
```

```console runnable
$ pg_ctl -D pc -m fast stop | tail -1
server stopped
```

```console runnable
$ postgres -C shared_memory_size_in_huge_pages -D pc
72
```

The shared side is simpler because there is one of it. `shared_buffers` is the cache every backend reads through, `wal_buffers` is the staging area for the write ahead log, and `effective_cache_size` is not an allocation at all but a number the planner is told to assume about the operating system's own cache. The huge page count is the same shared memory total expressed in two megabyte pages, which is what you hand to the kernel when you want the server to use them.

## The same job in MySQL

```console runnable
$ mysql -NB -e "show variables like '%max_connections%'"
max_connections	151
mysqlx_max_connections	100
```

A hundred and fifty one, which is the default and is a far more generous one than Postgres ships. The reason is the architecture: a MySQL connection is a thread rather than a process, so a slot is cheaper, and the server will happily run with numbers that would be reckless here.

```console runnable
$ mysql -NB -e "select @@sort_buffer_size, @@join_buffer_size, @@read_buffer_size, @@read_rnd_buffer_size, @@thread_stack, @@net_buffer_length"
262144	262144	131072	262144	1048576	16384
```

```console runnable
$ mysql -NB -e "select @@tmp_table_size, @@max_heap_table_size, @@internal_tmp_mem_storage_engine, @@temptable_max_ram"
16777216	16777216	TempTable	1073741824
```

```console runnable
$ mysql -NB -e "select @@innodb_buffer_pool_size, @@innodb_buffer_pool_instances, @@innodb_buffer_pool_chunk_size"
67108864	1	67108864
```

The per session buffers are the same idea as `work_mem` with more names. A sort buffer, a join buffer, two read buffers and a stack, all of them allocated per thread and several of them allocated per join or per table rather than per connection, which makes the worst case arithmetic the same multiplication with more terms in it. The temporary table limits are a pair that have to be raised together, since the smaller of the two wins, and the in memory engine has a ceiling of its own that is a gigabyte here. The buffer pool is the shared side and is the one number most people tune.

```console runnable
$ mysql -NB -e "show global variables like 'sort_buffer_size'; show session variables like 'sort_buffer_size'"
sort_buffer_size	262144
sort_buffer_size	262144
```

Every one of those buffers has a global value and a session value, which the last lesson covered, and the two are separate things. Changing the global one changes what future connections inherit.

```console runnable
$ mysql -NB -e "select @@wait_timeout, @@interactive_timeout, @@connect_timeout, @@thread_cache_size, @@back_log"
28800	28800	10	9	151
```

Two timeouts of eight hours, which is the setting to look at when a cluster is full of sleeping threads, a connection timeout of ten seconds, a thread cache so that a disconnecting thread can be reused, and a backlog that is the kernel's accept queue rather than anything about memory.

Watching a server run out needs a server of its own, because changing the limit on the one the rest of the course uses would affect every other lesson.

```console runnable
$ mysqld --initialize-insecure --datadir=/home/learner/lab/cm/my5 --log-error=/home/learner/lab/cm/my5i.log > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ mysqld --datadir=/home/learner/lab/cm/my5 --socket=/home/learner/lab/cm/my5.sock --port=3309 --mysqlx=0 --pid-file=/home/learner/lab/cm/my5.pid --log-error=/home/learner/lab/cm/my5.log --max-connections=4 --performance-schema=OFF > /dev/null 2>&1 & until mysqladmin --socket=/home/learner/lab/cm/my5.sock ping > /dev/null 2>&1; do sleep 0.3; done; mysql --socket=/home/learner/lab/cm/my5.sock -u root -NB -e "select @@max_connections, @@port"
4	3309
```

Four slots, which is small enough to fill by hand.

```console runnable
$ mysql --socket=/home/learner/lab/cm/my5.sock -u root -NB -e "create user app@localhost; grant select on *.* to app@localhost"
```

```console runnable
$ for i in 1 2 3 4; do mysql --socket=/home/learner/lab/cm/my5.sock -u app -NB -e "select sleep(6)" > /dev/null 2>&1 & done; sleep 2; mysql --socket=/home/learner/lab/cm/my5.sock -u root -NB -e "show status like 'Threads_connected'"
Threads_connected	5
```

```console runnable
$ mysql --socket=/home/learner/lab/cm/my5.sock -u app -NB -e "select 1" 2>&1 | head -1
ERROR 1040 (08004): Too many connections
```

Four sleeping clients, one administrative connection asking the question, and a fifth ordinary connection refused. Note the count: five threads are connected on a server whose limit is four, because MySQL keeps one extra slot above the limit for an account holding the right privilege, which is the same idea as `superuser_reserved_connections` with a hard coded value of one.

```console runnable
$ mysql --socket=/home/learner/lab/cm/my5.sock -u root -NB -e "select 'the admin slot'" 2>&1 | head -1
the admin slot
```

```console runnable
$ mysql --socket=/home/learner/lab/cm/my5.sock -u root -NB -e "select 'and again'" 2>&1 | head -1
and again
```

The extra slot is not a one off. It is one slot, reusable, which means an administrator can always get in but only one at a time.

```console runnable
$ until [ "$(mysql --socket=/home/learner/lab/cm/my5.sock -u root -NB -e "show status like 'Threads_connected'" | cut -f2)" = "1" ]; do sleep 0.3; done; mysql --socket=/home/learner/lab/cm/my5.sock -u root -NB -e "show status like 'Max_used_connections'"
Max_used_connections	5
```

```console runnable
$ mysql --socket=/home/learner/lab/cm/my5.sock -u root -NB -e "set global max_connections = 20; select @@max_connections"
20
```

The last difference is the important one. `max_connections` in MySQL is dynamic, so a server that has run out can be given more slots without a restart. That is the single biggest operational divergence between the two engines in this lesson, and it comes straight from threads being cheaper than processes.

```console runnable
$ mysql --socket=/home/learner/lab/cm/my5.sock -u root -NB -e "alter user app@localhost with max_user_connections 2"
```

```console runnable
$ for i in 1 2; do mysql --socket=/home/learner/lab/cm/my5.sock -u app -NB -e "select sleep(5)" > /dev/null 2>&1 & done; sleep 2; mysql --socket=/home/learner/lab/cm/my5.sock -u app -NB -e "select 1" 2>&1 | head -1
ERROR 1226 (42000): User 'app' has exceeded the 'max_user_connections' resource (current value: 2)
```

The per account cap has no Postgres equivalent at all. It is a property of the account rather than a server setting, and the refusal names the account, the resource and the value, which is as clear an error message as either engine produces.

```console runnable
$ until [ "$(mysql --socket=/home/learner/lab/cm/my5.sock -u root -NB -e "show status like 'Threads_connected'" | cut -f2)" = "1" ]; do sleep 0.3; done; mysqladmin --socket=/home/learner/lab/cm/my5.sock -u root shutdown; echo "exit $?"
exit 0
```

## SQLite

```console runnable
$ sqlite3 cm.db "pragma page_size; pragma cache_size; pragma mmap_size; pragma temp_store"
4096
-2000
0
0
```

There are no connection settings because there is no server, so everything here is the memory half.

The cache size is the one that matters, and the sign of it is the whole trick: a positive number is a count of pages and a negative number is a size in kibibytes, so minus two thousand is two megabytes regardless of the page size. The memory mapped size of zero means the file is read with ordinary reads rather than mapped into the process. A temporary store of zero means the library's compiled in choice, which is a file on disk.

```console runnable
$ sqlite3 cm.db "pragma cache_size = -8000; pragma cache_size"
-8000
```

```console runnable
$ sqlite3 cm.db "pragma cache_size"
-2000
```

The value set in the first invocation is gone in the second, because a pragma belongs to a connection and each invocation of the shell is a new one. There is no file to put it in and no server to remember it, which is the point [[other-engines]] keeps arriving at.

```console runnable
$ sqlite3 :memory: "select * from pragma_compile_options() where compile_options like 'DEFAULT_CACHE%' or compile_options like 'DEFAULT_PAGE%' or compile_options like '%MMAP%'"
DEFAULT_CACHE_SIZE=-2000
DEFAULT_MMAP_SIZE=0
DEFAULT_PAGE_SIZE=4096
MAX_MMAP_SIZE=0x7fff0000
```

```console runnable
$ sqlite3 cm.db "pragma soft_heap_limit; pragma hard_heap_limit; pragma max_page_count"
0
0
4294967294
```

The compile time options are the closest thing to a boot value, and the default cache size of minus two thousand and the default page size of four thousand and ninety six are exactly the values the connection reported. The heap limits are the only thing resembling a cluster wide memory cap, both of them off, and the page ceiling is a limit on the size of the database rather than on memory.

## What to remember

A connection is a process and a slot is allocated at startup, so `max_connections` is a restart and the cost of a slot is paid whether anybody is sitting in it or not.

`superuser_reserved_connections` and `reserved_connections` both come out of `max_connections` rather than being added to it, and they produce two different refusal messages that mean two different things.

The real process total is `max_connections` plus the autovacuum slots plus the worker processes plus the write ahead log senders plus one, and the semaphore count follows it one for one.

`postgres -C shared_memory_size` and `postgres -C num_os_semaphores` answer with the server stopped, which is the only time the answer is useful.

`work_mem` is per operation, so a plan with two sorts can use twice it and a plan with ten can use ten times it, and nothing in the configuration caps the total.

`hash_mem_multiplier` buys memory for hash nodes without buying it for every sort, which is the right lever when the spilling is in a hash aggregate or a hash join.

`temp_buffers` is per session rather than per operation and refuses to change once the session has touched a temporary table.

`idle_in_transaction_session_timeout` is the setting that gets slots back from clients that are not using them, and `pg_terminate_backend` is the manual version.

MySQL gives a thread per connection, a default limit of a hundred and fifty one, one extra slot for an administrator, a per account cap, and a `max_connections` that can be raised on a running server.

SQLite has no connection settings at all, and its cache size is a count of pages when positive and a size in kibibytes when negative, belonging to one connection and forgotten when it closes.

```quiz
id: cm-q1
question: A cluster has max_connections = 100 and superuser_reserved_connections = 3. How many connections can an ordinary role hold at once?
options:
  - text: Ninety seven, because the reservation comes out of the hundred.
    correct: true
  - text: A hundred, because the three reserved slots are added on top.
    why: They are not added. The reservation is a floor inside max_connections, not an extra allowance.
  - text: A hundred and three, since superusers get their own pool.
    why: There is no separate pool. The postmaster allocates exactly max_connections client slots.
  - text: Ninety seven for the first ordinary role and ninety seven for each of the others.
    why: The budget is for the cluster, not per role.
explain: both reservations come out of max_connections rather than being added to it, which is the first thing to check when the arithmetic does not match the refusals
```

```quiz
id: cm-q2
question: Which refusal means the cluster has slots left but this role may not have them?
options:
  - text: remaining connection slots are reserved for roles with the SUPERUSER attribute.
    correct: true
  - text: sorry, too many clients already.
    why: That one means every slot is in use, including the reserved ones.
  - text: the database system is starting up.
    why: That is a server that has not finished recovery, which has nothing to do with slots.
  - text: too many connections for role.
    why: That is the per role connection limit, which is a different mechanism and a different message.
explain: two messages for what looks like one condition, and the difference tells you whether to raise the limit or stop connecting as that role
```

```quiz
id: cm-q3
question: Besides max_connections, which settings consume a process slot at startup?
options:
  - text: autovacuum_worker_slots, max_worker_processes and max_wal_senders.
    correct: true
  - text: None of them. Only client connections have slots.
    why: Every background process needs an entry in the same array, which is why the semaphore count follows them too.
  - text: Only autovacuum_worker_slots, since the others are threads.
    why: Postgres has no threads. All of these are processes.
  - text: work_mem and maintenance_work_mem, because memory is allocated per slot.
    why: Those are per operation allowances and allocate nothing at startup.
explain: the real total is max_connections plus the autovacuum slots plus the worker processes plus the wal senders plus one, and every per process structure is sized against that
```

```quiz
id: cm-q4
question: A query plan contains three Sort nodes and work_mem is 16MB. What is the most that query can use for sorting before anything spills?
options:
  - text: Forty eight megabytes, because the allowance is per operation.
    correct: true
  - text: Sixteen megabytes, because the allowance is per query.
    why: There is no per query cap at all. Each node gets its own allowance.
  - text: Sixteen megabytes, because the allowance is per session.
    why: Per session is temp_buffers. work_mem is per operation.
  - text: It depends on max_connections, which divides the allowance between sessions.
    why: Nothing divides it. Every backend gets the full allowance for every node.
explain: a plan with ten memory hungry nodes can use ten times work_mem and nothing in the configuration stops it
```

```quiz
id: cm-q5
question: A hash aggregate is spilling to disk and you do not want every sort in the cluster to get more memory. Which setting helps?
options:
  - text: hash_mem_multiplier, which multiplies work_mem for hash nodes only.
    correct: true
  - text: maintenance_work_mem, which is the allowance for the bigger operations.
    why: That one is for vacuum, index builds and a few other maintenance operations, not for query execution.
  - text: temp_buffers, since the spill goes to temporary files.
    why: temp_buffers is the buffer pool for temporary tables and has nothing to do with the spill.
  - text: effective_cache_size, which tells the planner more memory is available.
    why: It is a planner hint about the operating system cache and allocates nothing.
explain: the multiplier buys memory for the nodes that are worst at spilling without buying it for every sort
```

```quiz
id: cm-q6
question: A session creates a temporary table and then tries to raise temp_buffers. What happens?
options:
  - text: An error saying it cannot be changed after any temporary tables have been accessed.
    correct: true
  - text: It succeeds, and the new value applies to the next temporary table.
    why: The buffer pool is allocated on first use and cannot be resized afterwards.
  - text: It succeeds and silently does nothing.
    why: It is a real error with a detail line, not a silent no-op.
  - text: It needs a restart, like the other memory settings.
    why: It is user context and can be set freely, but only before a temporary table is touched.
explain: temp_buffers is the one allowance that is per session rather than per operation, and it has a rule of its own
```

```quiz
id: cm-q7
question: A cluster is full and the application cannot connect. Which of these can be done without a restart?
options:
  - text: Terminate the backends that are idle in a transaction.
    correct: true
  - text: Raise max_connections and reload.
    why: It is postmaster context. The reload logs that it cannot be changed and leaves the old value in force.
  - text: Raise superuser_reserved_connections and reload.
    why: Also postmaster context, and raising it would take slots away rather than add them.
  - text: Lower work_mem so that each connection costs less.
    why: A slot is allocated at startup whatever work_mem says, so this frees nothing.
explain: the slot count cannot change on a running server, which is why the timeouts and pg_terminate_backend are the operational answer
```

```quiz
id: cm-q8
question: What is the biggest operational difference between the two engines in this lesson?
options:
  - text: MySQL can raise max_connections on a running server because a connection is a thread.
    correct: true
  - text: MySQL has no equivalent of work_mem, so the worst case arithmetic does not apply.
    why: It has several, one per kind of buffer, and the arithmetic has more terms rather than fewer.
  - text: MySQL reserves no slot for an administrator.
    why: It keeps one extra slot above the limit for an account with the right privilege.
  - text: MySQL allocates its buffers at startup rather than per connection.
    why: The pool is allocated at startup, but the per session buffers are per thread exactly as in Postgres.
explain: threads are cheaper than processes, which is why MySQL ships a default of a hundred and fifty one and lets it be raised without a restart
```

```quiz
id: cm-q9
question: A SQLite connection reports a cache size of minus two thousand. How much memory is that?
options:
  - text: Two megabytes, because a negative value is a size in kibibytes.
    correct: true
  - text: Two thousand pages, which at the default page size is about eight megabytes.
    why: That is what a positive two thousand would mean. The sign is the unit.
  - text: Two kilobytes, because the value is in kibibytes and the sign marks it as a limit.
    why: The magnitude is the number of kibibytes, so two thousand of them is two megabytes.
  - text: Nothing, because a negative cache size disables the cache.
    why: A negative value is a perfectly ordinary setting. Zero would be the one that disables it.
explain: the sign of the cache size is the unit, which is the single most misread number in the SQLite pragmas
```

```task
id: cm-slots
title: "Running out of slots, twice"
goal: |
  On a cluster of your own on port 5446 with `max_connections` set to eight and `superuser_reserved_connections` to three, provoke both refusals and add up the slots. Write four files.

  1. `full.txt` -- one line, the refusal an ordinary role gets once the five slots available to it are taken, with everything before and including the `FATAL` marker stripped off.
  2. `out.txt` -- one line, the refusal a superuser gets once the reserved slots are taken too, stripped the same way.
  3. `slots.txt` -- one line, the process total, which is `max_connections` plus the autovacuum worker slots plus the worker processes plus the write ahead log senders plus one.
  4. `semis.txt` -- one line, how many more semaphores the server asks for when `max_connections` goes from eight to a hundred and eight, with the cluster stopped.
folder: /home/learner/lab/cm-lab/slots
setup: |
  mkdir -p /home/learner/lab/cm-lab/slots
  rm -f /home/learner/lab/cm-lab/slots/full.txt /home/learner/lab/cm-lab/slots/out.txt /home/learner/lab/cm-lab/slots/slots.txt /home/learner/lab/cm-lab/slots/semis.txt
hints:
  - 'Background a handful of psql processes running pg_sleep, then try one more in the foreground.'
  - 'Pass -w to psql so a refused connection does not stop to ask for a password.'
  - 'A sed substitution that deletes everything up to and including the FATAL marker leaves just the sentence.'
  - 'postgres -C num_os_semaphores answers only when the cluster is stopped.'
checks:
  - name: the reservation refusal
    run: cd /home/learner/lab/cm-lab/slots && test -s full.txt && cat full.txt
    expect: |
      remaining connection slots are reserved for roles with the SUPERUSER attribute
  - name: genuinely out
    run: cd /home/learner/lab/cm-lab/slots && test -s out.txt && cat out.txt
    expect: |
      sorry, too many clients already
  - name: the process total
    run: cd /home/learner/lab/cm-lab/slots && test -s slots.txt && cat slots.txt
    expect: |
      43
  - name: a semaphore per slot
    run: cd /home/learner/lab/cm-lab/slots && test -s semis.txt && cat semis.txt
    expect: |
      100
timeout: 300
solution: |
  cd /home/learner/lab/cm-lab/slots
  rm -f full.txt out.txt slots.txt semis.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/cm-lab/slots
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf 'max_connections = 8\nsuperuser_reserved_connections = 3\n' >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5446 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5446 PGDATABASE=postgres
  psql -tAq -c "create role app login" > /dev/null
  for i in 1 2 3 4 5; do psql -w -U app -q -c "select pg_sleep(10)" > /dev/null 2>&1 & done
  sleep 2
  psql -w -U app -tAq -c "select 1" 2>&1 | sed -E 's/.*FATAL:  //' | head -1 > full.txt
  for i in 1 2 3; do psql -w -q -c "select pg_sleep(6)" > /dev/null 2>&1 & done
  sleep 2
  psql -w -tAq -c "select 1" 2>&1 | sed -E 's/.*FATAL:  //' | head -1 > out.txt
  wait
  psql -tAq -c "select (select setting::int from pg_settings where name = 'max_connections') + (select setting::int from pg_settings where name = 'autovacuum_worker_slots') + (select setting::int from pg_settings where name = 'max_worker_processes') + (select setting::int from pg_settings where name = 'max_wal_senders') + 1" > slots.txt
  pg_ctl -D pg -m fast stop > /dev/null
  A=$(postgres -C num_os_semaphores -D pg)
  sed -i "s/^max_connections = .*/max_connections = 108/" pg/postgresql.conf
  B=$(postgres -C num_os_semaphores -D pg)
  echo $((B - A)) > semis.txt
```

```task
id: cm-memory
title: "Per operation, not per query"
goal: |
  On a cluster of your own on port 5446 with `max_connections` set to fifty, show what the allowances are really per. Build a table of two hundred thousand rows holding an integer and a short string, vacuum and analyse it, and write four files.

  1. `two.txt` -- two lines, the memory figure each Sort node reports in a merge join of the table with itself at a `work_mem` of sixty four megabytes, with parallelism and the hash join switched off.
  2. `batches.txt` -- two lines, the batch count a hash aggregate over the distinct strings reports at a `work_mem` of four megabytes, first with the default hash multiplier and then with it set to four.
  3. `temp.txt` -- one line, the detail line of the error a session gets when it raises `temp_buffers` after creating and writing to a temporary table.
  4. `worst.txt` -- one line, the pretty printed product of `max_connections` and `work_mem`.
folder: /home/learner/lab/cm-lab/memory
setup: |
  mkdir -p /home/learner/lab/cm-lab/memory
  rm -f /home/learner/lab/cm-lab/memory/two.txt /home/learner/lab/cm-lab/memory/batches.txt /home/learner/lab/cm-lab/memory/temp.txt /home/learner/lab/cm-lab/memory/worst.txt
hints:
  - 'grep -o on the Memory and Batches fragments pulls them out of the plan without the rest of the line.'
  - 'Pass costs off, timing off, summary off and buffers off so nothing in the plan varies between runs.'
  - 'The detail line is the one that begins with DETAIL in the error.'
  - 'setting is a text column, so cast it before multiplying.'
checks:
  - name: two sorts, one allowance each
    run: cd /home/learner/lab/cm-lab/memory && test -s two.txt && cat two.txt
    expect: |
      Memory: 6145kB
      Memory: 6145kB
  - name: what the multiplier bought
    run: cd /home/learner/lab/cm-lab/memory && test -s batches.txt && cat batches.txt
    expect: |
      Batches: 5
      Batches: 1
  - name: the allowance that cannot move
    run: cd /home/learner/lab/cm-lab/memory && test -s temp.txt && cat temp.txt
    expect: |
      DETAIL:  "temp_buffers" cannot be changed after any temporary tables have been accessed in the session.
  - name: one sort each
    run: cd /home/learner/lab/cm-lab/memory && test -s worst.txt && cat worst.txt
    expect: |
      200 MB
timeout: 300
solution: |
  cd /home/learner/lab/cm-lab/memory
  rm -f two.txt batches.txt temp.txt worst.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/cm-lab/memory
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  echo "max_connections = 50" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5446 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5446 PGDATABASE=postgres
  psql -q -c "create table t (i int, s text)" > /dev/null
  psql -q -c "insert into t select g, 'row ' || g from generate_series(1, 200000) g" > /dev/null
  psql -q -c "vacuum analyze t" > /dev/null
  psql -tAq -c "set max_parallel_workers_per_gather = 0" -c "set enable_hashjoin = off" -c "set work_mem = '64MB'" -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from t a join t b using (i)" | grep -o "Memory: [0-9]*kB" > two.txt
  { psql -tAq -c "set max_parallel_workers_per_gather = 0" -c "set work_mem = '4MB'" -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from (select distinct s from t) x" | grep -o "Batches: [0-9]*"
    psql -tAq -c "set max_parallel_workers_per_gather = 0" -c "set work_mem = '4MB'" -c "set hash_mem_multiplier = 4" -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from (select distinct s from t) x" | grep -o "Batches: [0-9]*"; } > batches.txt
  psql -c "set temp_buffers = '16MB'" -c "create temp table tt (i int)" -c "insert into tt values (1)" -c "set temp_buffers = '32MB'" 2>&1 | grep "^DETAIL" > temp.txt
  psql -tAq -c "select pg_size_pretty(((select setting::bigint from pg_settings where name = 'max_connections') * (select setting::bigint from pg_settings where name = 'work_mem') * 1024))" > worst.txt
  pg_ctl -D pg -m fast stop > /dev/null
```

```task
id: cm-reserve
title: "A slot for somebody, and a slot back"
goal: |
  On a cluster of your own on port 5446 with `max_connections` set to eight, one slot reserved for superusers and two for the predefined role, prove the reservation works and then take a slot back twice. Write four files.

  1. `refused.txt` -- one line, the refusal an ordinary role gets once its five slots are taken, with everything up to and including the `FATAL` marker stripped off.
  2. `vip.txt` -- one line, the user name reported by a role that has been granted `pg_use_reserved_connections`, connecting at the same moment.
  3. `idle.txt` -- one line, the sentence the server log records when a session with `idle_in_transaction_session_timeout` set to one second opens a transaction and then does nothing for three seconds, starting at the word `terminating`.
  4. `killed.txt` -- one line, what `pg_terminate_backend` returns for a backend running a long sleep.
folder: /home/learner/lab/cm-lab/reserve
setup: |
  mkdir -p /home/learner/lab/cm-lab/reserve
  rm -f /home/learner/lab/cm-lab/reserve/refused.txt /home/learner/lab/cm-lab/reserve/vip.txt /home/learner/lab/cm-lab/reserve/idle.txt /home/learner/lab/cm-lab/reserve/killed.txt
hints:
  - 'The grant is a predefined role, so a plain grant statement is the whole of the setup.'
  - 'A session can be made to sit idle inside a transaction by feeding psql from a pipe with a shell sleep in the middle.'
  - 'grep -o starting at the word terminating trims the timestamp and the severity off the log line.'
  - 'Exclude your own process identifier so the statement does not terminate the session running it.'
checks:
  - name: the ordinary role is refused
    run: cd /home/learner/lab/cm-lab/reserve && test -s refused.txt && cat refused.txt
    expect: |
      remaining connection slots are reserved for roles with privileges of the "pg_use_reserved_connections" role
  - name: the granted role is not
    run: cd /home/learner/lab/cm-lab/reserve && test -s vip.txt && cat vip.txt
    expect: |
      vip
  - name: a slot taken back by timeout
    run: cd /home/learner/lab/cm-lab/reserve && test -s idle.txt && cat idle.txt
    expect: |
      terminating connection due to idle-in-transaction timeout
  - name: a slot taken back by hand
    run: cd /home/learner/lab/cm-lab/reserve && test -s killed.txt && cat killed.txt
    expect: |
      t
timeout: 300
solution: |
  cd /home/learner/lab/cm-lab/reserve
  rm -f refused.txt vip.txt idle.txt killed.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/cm-lab/reserve
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf 'max_connections = 8\nsuperuser_reserved_connections = 1\nreserved_connections = 2\n' >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5446 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5446 PGDATABASE=postgres
  psql -tAq -c "create role app login" > /dev/null
  psql -tAq -c "create role vip login" > /dev/null
  psql -tAq -c "grant pg_use_reserved_connections to vip" > /dev/null
  for i in 1 2 3 4 5; do psql -w -U app -q -c "select pg_sleep(10)" > /dev/null 2>&1 & done
  sleep 2
  psql -w -U app -tAq -c "select 1" 2>&1 | sed -E 's/.*FATAL:  //' | head -1 > refused.txt
  psql -w -U vip -tAq -c "select current_user" 2>&1 | head -1 > vip.txt
  wait
  { echo "set idle_in_transaction_session_timeout = '1s';"; echo "begin;"; sleep 3; echo "select 1;"; } | psql > /dev/null 2>&1
  grep -o "terminating connection due to .*" pg.log | tail -1 > idle.txt
  psql -q -c "select pg_sleep(6)" > /dev/null 2>&1 &
  sleep 1
  psql -tAq -c "select pg_terminate_backend(pid) from pg_stat_activity where query like 'select pg_sleep%' and pid <> pg_backend_pid()" > killed.txt
  wait
  pg_ctl -D pg -m fast stop > /dev/null
```
