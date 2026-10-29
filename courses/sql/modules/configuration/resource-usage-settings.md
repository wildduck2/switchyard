---
id: resource-usage-settings
title: "Resource usage settings"
summary: "The worker slots, the I/O method and the vacuum cost limits, what the server computes from them at startup, and the three nested ceilings that decide how many processes a query actually gets."
minutes: 55
objectives:
  - "Name the six resource usage categories and say which of them changed in version 18."
  - "Set `io_method` and `io_workers`, and say which of the two needs a restart and which does not."
  - "Measure read combining with `io_combine_limit` and explain why a value above the ceiling is accepted and ignored."
  - "Work out how many parallel workers a query gets from the three settings that cap it, and read the answer off a plan."
  - "Set a vacuum cost delay and a temporary file limit, and do the same job in MySQL and SQLite."
---

The previous two lessons were about settings that trade correctness for speed
and settings that change what the planner thinks. This one is about the
settings that say how much of the machine the server may use while it does the
work: how many processes, how many file descriptors, how big a read, how fast a
vacuum is allowed to go.

They are easy to tell apart from the memory settings, which share a category
prefix with them and were the second half of the lesson on connections. A
memory setting is an allowance per operation. A resource usage setting is
almost always a count of something the operating system hands out: a process, a
descriptor, a system call, a byte of disk. That difference shows up in the
context column, because a count of operating system objects usually has to be
decided before the server starts handing them out.

This group also changed more in version 18 than any other group in the module.
The asynchronous I/O subsystem that arrived in that version put a whole
category here that did not exist before, and the cost based vacuum delay
settings moved out of this group entirely. If you have read about these
settings in an older book, read the category listing before you trust your
memory of where anything lives.

We will do this on a cluster of its own again, with autovacuum off so that a
measurement is not sharing the disk with a worker that woke up in the middle of
it.

```console runnable
$ initdb -D pc -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1; echo "autovacuum = off" >> pc/postgresql.conf; echo initdb ok
initdb ok
```

```console runnable
$ pg_ctl -D pc -l pc.log -o "-p 5454 -k /home/learner/lab/ru" start | tail -1
server started
```

```console runnable
$ export PGHOST=/home/learner/lab/ru PGPORT=5454 PGDATABASE=postgres
```

## The six categories

```console runnable
$ psql -c "select category, count(*) from pg_settings where category like 'Resource Usage%' group by 1 order by 1"
              category              | count 
------------------------------------+-------
 Resource Usage / Background Writer |     4
 Resource Usage / Disk              |     4
 Resource Usage / I/O               |     8
 Resource Usage / Kernel Resources  |     1
 Resource Usage / Memory            |    22
 Resource Usage / Worker Processes  |     5
(6 rows)
```

Six categories, and the one that dominates by count is the one we have already
covered. Memory is twenty two settings and was the second half of the lesson on
connections and memory. The other five are forty five settings between them,
and they are what this lesson is about.

Two of those names are new in version 18. There was no `Resource Usage / I/O`
category before it, because there was no asynchronous I/O to configure. And
there is no `Resource Usage / Asynchronous Behavior` category any more, which
is where `effective_io_concurrency` and the parallel worker settings used to
live. If you go looking for a category by that name you will find nothing, with
no error and no hint that it was renamed.

The cost based vacuum delay settings also used to be in this group. They are
now under `Vacuuming`, which is where they belong and where we will find them
later in this lesson.

Read the context column before anything else, the same way every lesson in this
module has.

```console runnable
$ psql -c "select context, count(*) from pg_settings where category like 'Resource Usage%' and category not like '%Memory%' group by 1 order by 2 desc"
  context   | count 
------------+-------
 user       |     9
 postmaster |     6
 sighup     |     6
 superuser  |     1
(4 rows)
```

Nine of the twenty three settings outside Memory can be changed by any session
for itself, six need a restart, six take a reload, and exactly one is reserved
to a superuser. That last one is unusual enough to be worth remembering now:
`temp_file_limit` is the only `superuser` context setting in the group, and we
will see why at the end of the Postgres half.

## The category that did not exist

```console runnable
$ psql -c "select name, setting, unit, context, boot_val from pg_settings where category = 'Resource Usage / I/O' order by name"
            name            | setting | unit |  context   | boot_val 
----------------------------+---------+------+------------+----------
 backend_flush_after        | 0       | 8kB  | user       | 0
 effective_io_concurrency   | 16      |      | user       | 16
 io_combine_limit           | 16      | 8kB  | user       | 16
 io_max_combine_limit       | 16      | 8kB  | postmaster | 16
 io_max_concurrency         | 64      |      | postmaster | -1
 io_method                  | worker  |      | postmaster | worker
 io_workers                 | 3       |      | sighup     | 3
 maintenance_io_concurrency | 16      |      | user       | 16
(8 rows)
```

Eight settings, and five of the eight names did not exist two versions ago.
This is the configuration surface of the asynchronous I/O subsystem, and it is
worth going through slowly because it is the newest thing in the module and
because the defaults are good enough that most clusters will never touch it.

The first thing to notice is the context column. `io_method` and
`io_max_combine_limit` and `io_max_concurrency` are `postmaster`, so they need a
restart. `io_workers` is `sighup`, so it takes a reload. The other four are
`user`, so any session can set them for itself.

That split is not arbitrary. The three that need a restart all size something in
shared memory or decide which implementation gets compiled into the process at
startup. The one that takes a reload is a process count that the postmaster can
adjust by starting or stopping children. The four that any session can set are
per query hints about how to issue reads.

A fresh cluster already has those workers running.

```console runnable
$ psql -c "select backend_type, count(*) from pg_stat_activity group by 1 order by 1"
         backend_type         | count 
------------------------------+-------
 background writer            |     1
 checkpointer                 |     1
 client backend               |     1
 io worker                    |     3
 logical replication launcher |     1
 walwriter                    |     1
(6 rows)
```

Six kinds of process on a cluster with one client connected, and three of the
nine processes are io workers. They are new. On a version 17 cluster this
listing has no such row, because every backend issued its own reads
synchronously and there was nothing to hand them to.

One of the three restart settings has a boot value that is not a value at all.

```console runnable
$ psql -tAq -c "select name, setting, boot_val from pg_settings where name = 'io_max_concurrency'"
io_max_concurrency|64|-1
```

The boot value is minus one and the setting is sixty four, which is the same
shape we saw with `wal_buffers` in the lesson on the write ahead log. Minus one
means work it out at startup. For this parameter the computation is a function
of `io_max_concurrency` being unset, and what it produced here is sixty four
I/O operations in flight per process. You cannot see the formula in the view.
You can only see what it decided.

## Three implementations of the same thing

`io_method` picks which mechanism the server uses to issue reads. There are
three values and they are genuinely different pieces of code, not three
settings of one piece of code.

Start with the one that is not asynchronous at all.

```console runnable
$ psql -tAq -c "alter system set io_method = 'sync'" > /dev/null; pg_ctl -D pc -m fast restart -l pc.log -o "-p 5454 -k /home/learner/lab/ru" > /dev/null 2>&1; echo restarted
restarted
```

```console runnable
$ psql -c "select current_setting('io_method') as method, current_setting('io_workers') as workers_configured, (select count(*) from pg_stat_activity where backend_type = 'io worker') as workers_running"
 method | workers_configured | workers_running 
--------+--------------------+-----------------
 sync   | 3                  |               0
(1 row)
```

Three columns and the interesting one is the third. The method is `sync`, the
worker count is still configured as three, and the number of workers actually
running is zero. The setting that says how many workers to run is not wrong and
has not been overridden. It is simply irrelevant, because the method that was
chosen does not use workers. A cluster set this way reads the way a version 17
cluster read, with each backend making its own blocking read call.

This is the value to set when something about the new subsystem is misbehaving
and you want the old behaviour back while you work out what it was.

The second value is the one that uses the kernel interface directly.

```console runnable
$ psql -tAq -c "alter system set io_method = 'io_uring'" > /dev/null; pg_ctl -D pc -m fast restart -l pc.log -o "-p 5454 -k /home/learner/lab/ru" > /dev/null 2>&1; echo restarted
restarted
```

```console runnable
$ psql -c "select current_setting('io_method') as method, (select count(*) from pg_stat_activity where backend_type = 'io worker') as workers_running"
  method  | workers_running 
----------+-----------------
 io_uring |               0
(1 row)
```

```console runnable
$ tail -1 pc.log
2026-10-29 01:56:34.247 UTC [3706527] LOG:  database system is ready to accept connections
```

The method is `io_uring` and there are no io workers, because this method does
not need them: the backend submits its reads to a kernel ring and collects the
completions itself. The server started, which is the whole test. `io_uring` is
compiled in only when the build had the library, and it only works when the
kernel allows it, so on a machine where either is missing the server refuses to
start and says so in the log rather than falling back quietly. Here it started.

The third value is the default.

```console runnable
$ psql -tAq -c "alter system reset io_method" > /dev/null; pg_ctl -D pc -m fast restart -l pc.log -o "-p 5454 -k /home/learner/lab/ru" > /dev/null 2>&1; echo restarted
restarted
```

```console runnable
$ psql -c "select current_setting('io_method') as method, (select count(*) from pg_stat_activity where backend_type = 'io worker') as workers_running"
 method | workers_running 
--------+-----------------
 worker |               3
(1 row)
```

Back to `worker` and the three processes are back. This is the method to leave
alone. It gets most of the benefit of asynchronous reads without needing
anything special from the kernel, and the backend hands a read to a worker
rather than waiting on it.

## The one you can change without stopping

```console runnable
$ psql -tAq -c "alter system set io_workers = 6" > /dev/null; psql -tAq -c "select pg_reload_conf()" > /dev/null; N=0; until [ "$(psql -tAq -c "select count(*) from pg_stat_activity where backend_type = 'io worker'")" = "6" ] || [ $N -ge 50 ]; do sleep 0.2; N=$((N + 1)); done; echo reloaded
reloaded
```

```console runnable
$ psql -c "select current_setting('io_workers') as configured, (select count(*) from pg_stat_activity where backend_type = 'io worker') as running"
 configured | running 
------------+---------
 6          |       6
(1 row)
```

Six configured and six running, after a reload and with no restart. The
postmaster read the new value, decided it was short three workers, and started
three more. Lower the number and it stops them instead.

This is worth noticing because it is rare. Almost everything in this lesson that
counts processes is `postmaster` context, and this is the exception. The reason
is that an io worker owns nothing in shared memory that was sized for it, so
one can be added or removed at any time, while a parallel worker slot is a
reservation in a fixed size array.

```console runnable
$ psql -tAq -c "alter system reset io_workers" > /dev/null; psql -tAq -c "select pg_reload_conf()" > /dev/null; N=0; until [ "$(psql -tAq -c "select count(*) from pg_stat_activity where backend_type = 'io worker'")" = "3" ] || [ $N -ge 50 ]; do sleep 0.2; N=$((N + 1)); done; echo back to three
back to three
```

## How big a read is

The four `user` context settings in the category are about the shape of the
reads rather than about who issues them, and the one with a measurable effect
is `io_combine_limit`. It says how many adjacent blocks the server may ask for
in one call. The default is sixteen blocks, which at the usual block size is a
hundred and twenty eight kilobytes.

To measure it we need a table bigger than the cache, so that a scan really
reads from the file rather than finding everything already in memory.

```console runnable
$ psql -q -c "create table p as select g i, repeat('y', 60) s from generate_series(1, 1500000) g" > /dev/null; psql -tAq -c "select pg_size_pretty(pg_relation_size('p')) as table_size, current_setting('shared_buffers') as cache"
145 MB|128MB
```

A hundred and forty five megabytes against a hundred and twenty eight of cache,
which is enough. One scan first, so that whatever was left over from building
the table has settled and every measurement after this starts from the same
state.

```console runnable
$ psql -q -c "select count(*) from p" > /dev/null; echo warmed
warmed
```

Now reset the I/O counters, scan once, and divide the bytes read by the number
of read calls.

```console runnable
$ psql -q -c "select pg_stat_reset_shared('io')" > /dev/null; psql -q -c "select count(*) from p" > /dev/null; psql -c "select sum(reads) as read_calls, round(sum(read_bytes) / sum(reads) / 1024.0) as kb_each from pg_stat_io where object = 'relation' and context = 'bulkread'" | sed -E 's/^ +[0-9]+ \|/   (varies) |/'
 read_calls | kb_each 
------------+---------
   (varies) |     126
(1 row)
```

The number of read calls is not stable between runs, because a few of the pages
happen to be resident already and which ones varies, so it is printed here as
`(varies)`. The average size of a read is stable, and that is the number this
section is about. A hundred and twenty six kilobytes per call, against a limit
of a hundred and twenty eight. It is a little under the limit rather than equal
to it, because a run of adjacent blocks ends wherever the next block is already
in the cache, and the last read of each run is short.

Now take the limit down to one block.

```console runnable
$ psql -q -c "select pg_stat_reset_shared('io')" > /dev/null; psql -q -c "set io_combine_limit = '8kB'" -c "select count(*) from p" > /dev/null; psql -tAq -c "select round(sum(read_bytes) / sum(reads) / 1024.0) || ' kB per read call' from pg_stat_io where object = 'relation' and context = 'bulkread'"
8 kB per read call
```

Eight kilobytes per call, exactly, which is one block. The same hundred and
forty five megabytes came off the same disk, and it took about sixteen times as
many system calls to do it. That is what the setting buys. Nothing about the
data changed and no plan changed.

A value in between behaves exactly as you would guess.

```console runnable
$ psql -q -c "select pg_stat_reset_shared('io')" > /dev/null; psql -q -c "set io_combine_limit = '32kB'" -c "select count(*) from p" > /dev/null; psql -tAq -c "select round(sum(read_bytes) / sum(reads) / 1024.0) || ' kB per read call' from pg_stat_io where object = 'relation' and context = 'bulkread'"
32 kB per read call
```

```console runnable
$ psql -q -c "select pg_stat_reset_shared('io')" > /dev/null; psql -q -c "set io_combine_limit = '128kB'" -c "select count(*) from p" > /dev/null; psql -tAq -c "select round(sum(read_bytes) / sum(reads) / 1024.0) || ' kB per read call' from pg_stat_io where object = 'relation' and context = 'bulkread'"
126 kB per read call
```

Thirty two kilobytes is exactly thirty two, and a hundred and twenty eight
gives the hundred and twenty six we started with, which confirms that the first
measurement really was the default and not something else.

## A limit above the limit

There is a second setting with a very similar name, and the relationship
between the two is the easiest thing in this category to get wrong.

```console runnable
$ psql -c "set io_combine_limit = '1MB'" -c "select current_setting('io_combine_limit') as asked_for, current_setting('io_max_combine_limit') as ceiling"
SET
 asked_for | ceiling 
-----------+---------
 1MB       | 128kB
(1 row)
```

The session asked for one megabyte and the setting reports one megabyte. There
was no error and no warning. The ceiling next to it still says a hundred and
twenty eight kilobytes.

```console runnable
$ psql -q -c "select pg_stat_reset_shared('io')" > /dev/null; psql -q -c "set io_combine_limit = '1MB'" -c "select count(*) from p" > /dev/null; psql -tAq -c "select round(sum(read_bytes) / sum(reads) / 1024.0) || ' kB per read call' from pg_stat_io where object = 'relation' and context = 'bulkread'"
126 kB per read call
```

A hundred and twenty six kilobytes per read, which is the same number we got at
the default. The value was accepted, stored, reported back, and then ignored at
the point where it would have mattered, because the effective limit is the
smaller of the two and the ceiling is `postmaster` context.

This is worth dwelling on because it is a shape that appears in a few places in
Postgres and nowhere more confusingly than here. A session setting that reads
back correctly is not proof that the session setting is in force. If you want a
larger combine limit you have to raise `io_max_combine_limit` first, and that
costs a restart, because the buffer that a combined read is assembled in is
sized once when the process starts.

## The setting that changes nothing you can count

The last of the four is `effective_io_concurrency`, and it is the one most
often described wrongly. It does not change how much is read and it does not
change how large a read is. It says how many reads a single backend may have
outstanding at once, which matters on storage that can serve several requests
in parallel and matters not at all on storage that cannot.

Build an index so there is a scan that reads scattered pages, which is the
access pattern the setting exists for.

```console runnable
$ psql -q -c "create index on p (i)" > /dev/null; psql -q -c "analyze p" > /dev/null; echo index built
index built
```

```console runnable
$ psql -q -c "select pg_stat_reset_shared('io')" > /dev/null; psql -q -c "set effective_io_concurrency = 1" -c "set enable_seqscan = off" -c "select count(s) from p where i % 97 = 0" > /dev/null; psql -tAq -c "select round(sum(read_bytes) / sum(reads) / 1024.0) || ' kB per read call at a concurrency of 1' from pg_stat_io where object = 'relation'"
126 kB per read call at a concurrency of 1
```

```console runnable
$ psql -q -c "select pg_stat_reset_shared('io')" > /dev/null; psql -q -c "set effective_io_concurrency = 64" -c "set enable_seqscan = off" -c "select count(s) from p where i % 97 = 0" > /dev/null; psql -tAq -c "select round(sum(read_bytes) / sum(reads) / 1024.0) || ' kB per read call at a concurrency of 64' from pg_stat_io where object = 'relation'"
126 kB per read call at a concurrency of 64
```

The same number at a concurrency of one and at a concurrency of sixty four. The
counter did not move, and that is the point rather than a failure of the
experiment. The bytes are the same bytes and the calls are the same calls. What
differs is how many of them are in the air at the same moment, which no counter
in the statistics views reports and which shows up only as wall clock time on
hardware that can exploit it.

There is a second copy of the setting, `maintenance_io_concurrency`, which does
the same job for vacuum and index builds and defaults to the same sixteen. The
reason it is separate is that maintenance runs in the background and can afford
to be greedier with the queue than a query a person is waiting for, which is
the same argument that gives vacuum its own cost settings later in this lesson.

## Five settings and three ceilings

```console runnable
$ psql -c "select name, setting, context, boot_val from pg_settings where category = 'Resource Usage / Worker Processes' order by name"
               name               | setting |  context   | boot_val 
----------------------------------+---------+------------+----------
 max_parallel_maintenance_workers | 2       | user       | 2
 max_parallel_workers             | 8       | user       | 8
 max_parallel_workers_per_gather  | 2       | user       | 2
 max_worker_processes             | 8       | postmaster | 8
 parallel_leader_participation    | on      | user       | on
(5 rows)
```

Five settings, four of which any session can change for itself and one of which
needs a restart. The module on [[parallel-query-and-jit]] covered what a
parallel plan is and when the planner picks one. This section is about the
three numbers that decide how many workers a plan that already wants them
actually gets, and about the difference between the two lines in the plan that
report it.

Start with the default.

```console runnable
$ psql -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from p"
                                QUERY PLAN                                
--------------------------------------------------------------------------
 Finalize Aggregate (actual rows=1.00 loops=1)
   ->  Gather (actual rows=3.00 loops=1)
         Workers Planned: 2
         Workers Launched: 2
         ->  Partial Aggregate (actual rows=1.00 loops=3)
               ->  Parallel Seq Scan on p (actual rows=500000.00 loops=3)
(6 rows)
```

Two lines matter here. `Workers Planned` is what the planner decided when it
built the plan. `Workers Launched` is how many actually started when the plan
ran. They agree here, which is the ordinary case and the reason most people
never learn that they are different numbers.

The loop count is the third number to read. The partial aggregate ran three
times for two workers, because the leader joined in and did a share of the
scan. Five hundred thousand rows each, three times, is the table.

Raise the first ceiling.

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 6" -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from p"
SET
                                QUERY PLAN                                
--------------------------------------------------------------------------
 Finalize Aggregate (actual rows=1.00 loops=1)
   ->  Gather (actual rows=4.00 loops=1)
         Workers Planned: 3
         Workers Launched: 3
         ->  Partial Aggregate (actual rows=1.00 loops=4)
               ->  Parallel Seq Scan on p (actual rows=375000.00 loops=4)
(6 rows)
```

Three planned rather than six, which is the first thing worth explaining. The
setting is a cap, not a request. What the planner actually wanted came from the
size of the table, by a rule that is pure arithmetic.

```console runnable
$ psql -c "select w as workers, pg_size_pretty(pg_size_bytes(current_setting('min_parallel_table_scan_size')) * pow(3, w - 1)::bigint) as table_at_least from generate_series(1, 5) w"
 workers | table_at_least 
---------+----------------
       1 | 8192 kB
       2 | 24 MB
       3 | 72 MB
       4 | 216 MB
       5 | 648 MB
(5 rows)
```

A table gets one worker once it is at least `min_parallel_table_scan_size`, and
one more worker for every tripling after that. Our table is a hundred and forty
five megabytes, which is past seventy two and short of two hundred and sixteen,
so the planner wants three. Raising the per gather cap to six did not invent a
fourth worker because there was no fourth worker to invent.

## The second ceiling

`max_parallel_workers` is a pool shared by every parallel query on the cluster
at once, rather than a per query number.

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 6" -c "set max_parallel_workers = 2" -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from p"
SET
SET
                                QUERY PLAN                                
--------------------------------------------------------------------------
 Finalize Aggregate (actual rows=1.00 loops=1)
   ->  Gather (actual rows=3.00 loops=1)
         Workers Planned: 3
         Workers Launched: 2
         ->  Partial Aggregate (actual rows=1.00 loops=3)
               ->  Parallel Seq Scan on p (actual rows=500000.00 loops=3)
(6 rows)
```

Three planned and two launched. This is the first time the two lines disagree,
and the disagreement is the whole lesson of this section. The plan was built
asking for three workers. At the moment it ran, the pool had two to give, so it
got two and ran anyway with the work split three ways across two workers and
the leader.

Nothing failed. No error was raised, no warning appeared, and a person reading
only the first line of the plan would have no idea. On a busy cluster this is
the normal state of affairs, and a query that is mysteriously slower than it
was yesterday is often a query whose workers were planned and not launched
because something else got there first.

That is also the argument for checking `Workers Launched` rather than
`Workers Planned` when you are tuning. The module on [[query-tuning]] is where
that habit belongs; this is where the number comes from.

## Whether the leader helps

```console runnable
$ psql -c "set parallel_leader_participation = off" -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from p"
SET
                                QUERY PLAN                                
--------------------------------------------------------------------------
 Finalize Aggregate (actual rows=1.00 loops=1)
   ->  Gather (actual rows=2.00 loops=1)
         Workers Planned: 2
         Workers Launched: 2
         ->  Partial Aggregate (actual rows=1.00 loops=2)
               ->  Parallel Seq Scan on p (actual rows=750000.00 loops=2)
(6 rows)
```

Two workers, two loops. With `parallel_leader_participation` off the leader
does not take a share of the scan, so the same table is divided between two
processes rather than three and each one reads seven hundred and fifty thousand
rows instead of five hundred thousand.

The setting exists because a leader that is scanning cannot be collecting
results from the workers, and on a plan where the gather itself is expensive
the leader is more useful as a pure collector. In practice the default is right
almost always, and this setting is most useful as a way to make a measurement
cleaner by removing the leader's contribution from it.

## The third ceiling, which is not a parallel setting at all

```console runnable
$ psql -tAq -c "alter system set max_worker_processes = 2" > /dev/null; pg_ctl -D pc -m fast restart -l pc.log -o "-p 5454 -k /home/learner/lab/ru" > /dev/null 2>&1; echo restarted
restarted
```

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 6" -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from p"
SET
                                QUERY PLAN                                
--------------------------------------------------------------------------
 Finalize Aggregate (actual rows=1.00 loops=1)
   ->  Gather (actual rows=2.00 loops=1)
         Workers Planned: 3
         Workers Launched: 1
         ->  Partial Aggregate (actual rows=1.00 loops=2)
               ->  Parallel Seq Scan on p (actual rows=750000.00 loops=2)
(6 rows)
```

Three planned, one launched. The per gather cap is still six and the pool is
still its default of eight, and yet only one worker started.

`max_worker_processes` is the total number of background worker processes the
cluster may have, of any kind. Parallel workers come out of it, but so does
every extension that registers a worker, and so does the logical replication
launcher we saw in the process listing earlier. Set it to two and one of the
two is already taken before any query runs.

This is the setting that makes the other two misleading if you read them on
their own. `max_parallel_workers` cannot exceed it in effect no matter what it
says, and the server does not complain about an inconsistent pair. The order to
read them in is outermost first: the process total, then the parallel pool,
then the per query cap, then what the table size justifies, and the answer is
the smallest of the four.

It is also the only one of the five that needs a restart, for the reason given
earlier. A worker slot is an entry in a fixed size array in shared memory.

```console runnable
$ psql -tAq -c "alter system reset max_worker_processes" > /dev/null; pg_ctl -D pc -m fast restart -l pc.log -o "-p 5454 -k /home/learner/lab/ru" > /dev/null 2>&1; echo restarted
restarted
```

## The one that is not about queries

The fifth setting applies to maintenance rather than to queries, and there is
no `explain` output for a maintenance command. There is something better: a
vacuum will tell you in words.

```console runnable
$ psql -q -c "create table w as select g i, g % 1000 k, repeat('z', 50) s from generate_series(1, 1500000) g" > /dev/null; psql -q -c "create index on w (i)" -c "create index on w (k)" -c "create index on w (s)" > /dev/null; echo three indexes
three indexes
```

```console runnable
$ psql -q -c "update w set k = k + 1 where i % 3 = 0" > /dev/null; psql -c "vacuum (parallel 2, verbose) w" 2>&1 | grep launched
INFO:  launched 2 parallel vacuum workers for index vacuuming (planned: 2)
```

The server says it launched two workers for index vacuuming and that it planned
two. Parallel vacuum splits the work by index rather than by table, so a table
with three indexes can use at most two helpers, one per index beyond the first
that the leader takes.

Take the ceiling to zero and the same command does the same work alone.

```console runnable
$ psql -q -c "update w set k = k + 1 where i % 3 = 1" > /dev/null; psql -c "set max_parallel_maintenance_workers = 0" -c "vacuum (parallel 2, verbose) w" 2>&1 | grep -c launched
0
```

Not one line mentioning a launch, because nothing was launched. `vacuum` did not
refuse and did not warn. It cleaned all three indexes in the one process, which
is exactly what it did in every version before parallel vacuum existed.

The same setting caps the workers a `create index` may use, which is where most
people meet it, and the reason it is a separate setting from
`max_parallel_workers_per_gather` is that a maintenance command usually runs
when nobody is waiting and can afford to take more of the pool than a query
should. Raising it to the number of indexes on your largest table, for the
session that rebuilds them, is a reasonable thing to do and a bad thing to put
in the configuration file.

## The writer that nobody configures

```console runnable
$ psql -c "select name, setting, unit, context from pg_settings where name like 'bgwriter%' order by name"
          name           | setting | unit | context 
-------------------------+---------+------+---------
 bgwriter_delay          | 200     | ms   | sighup
 bgwriter_flush_after    | 64      | 8kB  | sighup
 bgwriter_lru_maxpages   | 100     |      | sighup
 bgwriter_lru_multiplier | 2       |      | sighup
(4 rows)
```

Four settings, all `sighup`, and together they describe one small loop. The
background writer wakes up every `bgwriter_delay`, looks at the least recently
used end of the buffer pool, writes out some number of dirty pages it finds
there, and goes back to sleep.

The number it writes is the only interesting part.

```console runnable
$ psql -c "select current_setting('bgwriter_lru_multiplier')::float * 40 as scanned_after_40_allocations, current_setting('bgwriter_lru_maxpages') as hard_cap_per_round, current_setting('bgwriter_delay') as one_round_every"
 scanned_after_40_allocations | hard_cap_per_round | one_round_every 
------------------------------+--------------------+-----------------
                           80 | 100                | 200ms
(1 row)
```

The writer keeps a running estimate of how many buffers backends have been
taking per round. It multiplies that by `bgwriter_lru_multiplier` to decide how
far ahead to clean, and then refuses to write more than `bgwriter_lru_maxpages`
in one round whatever the multiplier says. So after a round in which backends
took forty buffers it will try to clean eighty, and the hard cap of a hundred
is what it hits on a busy cluster.

A hundred pages every two hundred milliseconds is five hundred pages a second,
which is four megabytes a second. On a cluster doing real work that is not very
much, and the shortfall is made up by backends writing their own dirty pages
when they need a buffer and find none clean. That is the counter to watch.

```console runnable
$ psql -q -c "select pg_stat_reset_shared('bgwriter')" > /dev/null; psql -q -c "update p set s = s where i % 4 = 0" > /dev/null; psql -q -c "select count(*) from w" > /dev/null; sleep 3; psql -c "select buffers_clean > 0 as writer_wrote_pages, buffers_alloc > 0 as backends_took_buffers from pg_stat_bgwriter"
 writer_wrote_pages | backends_took_buffers 
--------------------+-----------------------
 t                  | t
(1 row)
```

Both true. The writer wrote pages and backends took buffers. These are
printed as booleans rather than as counts because the counts depend on exactly
when the writer's two hundred millisecond timer fell relative to the update,
and that is not reproducible. What is reproducible is that both happened.

The same numbers are in the I/O view, under a backend type of their own.

```console runnable
$ psql -c "select backend_type, object, context, writes > 0 as wrote from pg_stat_io where backend_type = 'background writer' and object = 'relation' and writes > 0"
   backend_type    |  object  | context | wrote 
-------------------+----------+---------+-------
 background writer | relation | normal  | t
(1 row)
```

This is the same relationship we met in the lesson on durability. The old
per subsystem views still exist and still work, and the I/O view is where the
same events are now reported in one shape with a row per process type and
context. For anything new, prefer the I/O view, because it is the only one of
the two that can tell you the writer wrote relation pages rather than some
other kind.

The module on [[monitoring]] goes through the rest of that view. What matters
here is that the four settings above are the only knobs behind it, and that the
usual mistake is to raise `bgwriter_lru_maxpages` in the hope of reducing
checkpoint work. It does not. The writer and the checkpointer clean the same
pages for different reasons, and the module on [[durability-and-recovery]]
covers which one you actually want to tune.

## The settings that moved

```console runnable
$ psql -c "select name, setting, unit, context from pg_settings where name like '%vacuum_cost%' order by name"
             name             | setting | unit | context 
------------------------------+---------+------+---------
 autovacuum_vacuum_cost_delay | 2       | ms   | sighup
 autovacuum_vacuum_cost_limit | -1      |      | sighup
 vacuum_cost_delay            | 0       | ms   | user
 vacuum_cost_limit            | 200     |      | user
 vacuum_cost_page_dirty       | 20      |      | user
 vacuum_cost_page_hit         | 1       |      | user
 vacuum_cost_page_miss        | 2       |      | user
(7 rows)
```

Seven settings, and none of them is in a `Resource Usage` category any more.
They are under `Vacuuming / Cost-Based Vacuum Delay`, which is a better home
for them and a change that will break your memory if you learned them in an
older version.

The arrangement is a budget. Every page vacuum touches costs it something:
one unit if the page was already in the buffer pool, two if it had to be read,
twenty if vacuum dirtied it. When the running total passes `vacuum_cost_limit`,
vacuum sleeps for `vacuum_cost_delay` and resets the total.

With the delay at zero, which is the default for a manual vacuum, the limit is
never reached in any meaningful sense because the sleep is zero seconds long.
Set the delay and the arithmetic becomes a rate.

```console runnable
$ psql -tAq -c "select current_setting('vacuum_cost_limit')::int * (1000 / 10) as cost_units_a_second_at_a_10ms_delay"
20000
```

Two hundred cost units per ten milliseconds is twenty thousand units a second.
At two units per page read that is ten thousand pages a second at worst, which
is eighty megabytes a second, and at one unit per cached page it is four times
that. Those are the numbers to reason with when somebody says a vacuum is
saturating the disk.

Measure it on a table small enough to be quick.

```console runnable
$ psql -q -c "create table v as select g i, repeat('x', 40) s from generate_series(1, 400000) g" > /dev/null; psql -tAq -c "select pg_size_pretty(pg_relation_size('v'))"
30 MB
```

```console runnable
$ psql -q -c "update v set s = s" > /dev/null; A=$(date +%s%N); psql -q -c "vacuum v" > /dev/null; B=$(date +%s%N); M1=$(( (B - A) / 1000000 )); if [ $M1 -lt 1000 ]; then echo "vacuum with no delay finished in under a second"; else echo "took $M1 ms"; fi
vacuum with no delay finished in under a second
```

```console runnable
$ psql -q -c "update v set s = s" > /dev/null; A=$(date +%s%N); psql -q -c "set vacuum_cost_delay = '10ms'" -c "vacuum v" > /dev/null; B=$(date +%s%N); M2=$(( (B - A) / 1000000 )); if [ $M2 -gt $(( M1 * 5 )) ]; then echo "the same vacuum with a 10ms delay took at least five times as long"; else echo "took $M2 ms against $M1 ms"; fi
the same vacuum with a 10ms delay took at least five times as long
```

The same vacuum, on the same table, with the same work to do, taking at least
five times as long because it was told to stop and wait. The exact multiple
depends on how much of the table was in cache, which is why it is reported as a
bound rather than a number.

The two settings with the `autovacuum_` prefix are the same budget for the
autovacuum workers, and they are the pair you actually set. The delay there
defaults to two milliseconds rather than zero, because an autovacuum worker is
by definition running while somebody else is using the cluster. The limit
defaults to minus one, which means use `vacuum_cost_limit`, so setting the
plain one changes autovacuum too unless you set both. The module on
[[mvcc-and-vacuum]] is where that interaction belongs.

## Disk, descriptors, and one superuser setting

```console runnable
$ psql -c "select name, setting, unit, context from pg_settings where category in ('Resource Usage / Disk', 'Resource Usage / Kernel Resources') order by context, name"
          name          |     setting     | unit |  context   
------------------------+-----------------+------+------------
 max_files_per_process  | 1000            |      | postmaster
 max_notify_queue_pages | 1048576         |      | postmaster
 file_extend_method     | posix_fallocate |      | sighup
 temp_file_limit        | -1              | kB   | superuser
 file_copy_method       | copy            |      | user
(5 rows)
```

Five settings across two categories, and they are a collection rather than a
group. Reading them in context order, as the ordering here does, is the only
way they make sense together.

`max_files_per_process` is how many files one backend will keep open at once
before it starts closing the least recently used one to open another. It is a
cache size, not a limit on what a query may touch: a backend that needs more
files than this still works, it just pays a system call to reopen them.

`max_notify_queue_pages` bounds the queue behind `listen` and `notify`.

`file_extend_method` and `file_copy_method` are two of the newest settings in
the server and both are about how a file grows or is duplicated, which affects
how fragmented a relation becomes on the file system. The module on
[[physical-storage]] is the right place for what they actually do.

And then the one that is `superuser` context.

```console runnable
$ psql -c "set work_mem = '64kB'" -c "set temp_file_limit = '1MB'" -c "select count(*) from (select i from p order by s, i) x" 2>&1 | tail -1
ERROR:  temporary file size exceeds "temp_file_limit" (1024kB)
```

`temp_file_limit` caps the total size of the temporary files a single session
may write, and the error names the setting and the limit in kilobytes. It is
`superuser` because it is a guard rail against one session, rather than a
setting a session would choose for itself. A session that could raise its own
limit would not be limited.

This is the setting to reach for when one runaway report has filled the disk
with sort files twice, and the right place for it is on a role rather than in
the file, because the sessions you want to limit are usually a particular
application rather than everybody.

The descriptor setting is worth one piece of arithmetic before we leave.

```console runnable
$ psql -tAq -c "select current_setting('max_files_per_process')::int * (current_setting('max_connections')::int + current_setting('max_worker_processes')::int + current_setting('autovacuum_worker_slots')::int + 6) as worst_case_descriptors"
130000
```

```console runnable
$ ulimit -n
1048576
```

A hundred and thirty thousand descriptors in the worst case, against a system
limit of a million. Comfortable here. On a machine with a smaller limit, or a
cluster with a much higher connection count, this is the multiplication that
produces the too many open files error that looks like a kernel problem and is
a configuration problem. The server reduces its own per process figure at
startup if it can tell the limit is too low, which it cannot always tell.

```console runnable
$ psql -q -c "drop table p" -c "drop table w" -c "drop table v" > /dev/null; pg_ctl -D pc -m fast stop | tail -1
server stopped
```

## The same job in MySQL

MySQL has the same settings and almost the opposite rule about when you may
change them. In Postgres the I/O settings are mostly `user` context and the
process counts need a restart. In MySQL the I/O thread counts need a restart
and the rate limits are dynamic.

```console runnable
$ mysql -NB -e "select @@innodb_read_io_threads, @@innodb_write_io_threads, @@innodb_page_cleaners, @@innodb_purge_threads, @@innodb_flush_method"
4	4	1	1	O_DIRECT
```

Four reader threads, four writer threads, one page cleaner, one purge thread,
and a flush method of `O_DIRECT`, which means InnoDB bypasses the operating
system cache for its data files because it has a cache of its own and does not
want the same page held twice.

Try to change one of them.

```console runnable
$ mysql -e "set global innodb_read_io_threads = 8" 2>&1 | head -1
ERROR 1238 (HY000) at line 1: Variable 'innodb_read_io_threads' is a read only variable
```

Read only, which is MySQL's phrase for what Postgres calls `postmaster`
context. The thread counts, the page cleaner count, the buffer pool instance
count and the flush method are all read only, so the whole of the structural
half of this group is a restart and an edit to a file. That is more restarts
than Postgres needs for the equivalent settings, and it is the main operational
difference in this half of the lesson.

What is dynamic is the rate.

```console runnable
$ mysql -e "select @@innodb_io_capacity, @@innodb_io_capacity_max"
@@innodb_io_capacity	@@innodb_io_capacity_max
10000	20000
```

```console runnable
$ mysql -e "set global innodb_io_capacity = 400; select @@innodb_io_capacity"
@@innodb_io_capacity
400
```

Ten thousand I/O operations a second is what InnoDB thinks the storage can do,
and it is the number the background flushing loop paces itself against. It is
the closest thing MySQL has to the Postgres background writer settings, and it
is one number rather than four, which is easier to reason about and gives you
less control.

Changing it took effect immediately, with no restart and no reload step.

There is a second number next to it, and the relationship repeats the shape we
met with the combine limit.

```console runnable
$ mysql -e "set global innodb_io_capacity = 30000; select @@innodb_io_capacity, @@innodb_io_capacity_max"
@@innodb_io_capacity	@@innodb_io_capacity_max
20000	20000
```

Thirty thousand was asked for and twenty thousand is what the variable holds.
Unlike the Postgres case, MySQL clamped the value at assignment rather than at
use, so what you read back is the truth. That is the better design of the two,
and the thing to take from the pair is to always read a resource setting back
after setting it rather than assuming the assignment did what it said.

```console runnable
$ mysql -e "set global innodb_io_capacity = 10000" > /dev/null; echo put back
put back
```

The thread and concurrency settings have the same shape as the Postgres worker
settings with different names.

```console runnable
$ mysql -NB -e "select @@thread_cache_size, @@innodb_thread_concurrency, @@innodb_buffer_pool_instances"
9	0	1
```

`thread_cache_size` is how many finished connection threads are kept around to
be reused, which has no Postgres equivalent at all because a Postgres
connection is a process and a process is never reused.
`innodb_thread_concurrency` at zero means no limit on how many threads may be
inside InnoDB at once, and it is the setting people used to raise and lower in
the days when it mattered. `innodb_buffer_pool_instances` splits the pool into
separately locked pieces, which is the same contention argument that gives
Postgres nothing, because Postgres partitions its buffer mapping table instead
and does not expose the number.

The descriptor settings are more detailed than the Postgres ones.

```console runnable
$ mysql -NB -e "select @@open_files_limit, @@innodb_open_files, @@table_open_cache, @@table_open_cache_instances"
8161	4000	4000	16
```

Three separate caps where Postgres has one. `open_files_limit` is what the
server asked the operating system for, `innodb_open_files` is how many tablespace
files InnoDB will keep open, and `table_open_cache` is how many table instances
are cached across all threads, split into sixteen independently locked pieces.
The equivalent of the Postgres arithmetic is already done for you here, because
the server computes `open_files_limit` at startup from the other two and from
the connection limit.

The temporary file setting is where the two engines diverge most.

```console runnable
$ mysql -e "select @@global.tmp_table_size, @@session.tmp_table_size, @@internal_tmp_mem_storage_engine, @@temptable_max_ram"
@@global.tmp_table_size	@@session.tmp_table_size	@@internal_tmp_mem_storage_engine	@@temptable_max_ram
16777216	16777216	TempTable	1073741824
```

```console runnable
$ mysql -e "set session tmp_table_size = 1048576; select @@session.tmp_table_size, @@global.tmp_table_size"
@@session.tmp_table_size	@@global.tmp_table_size
1048576	16777216
```

Two values rather than one, and a session can lower its own. In Postgres the
equivalent cap is `superuser` context precisely so that a session cannot. The
reason the two engines can disagree is that these are not the same setting:
`tmp_table_size` is an allowance for an in memory temporary table before it
spills, which is a memory setting, while `temp_file_limit` is a cap on bytes
written to disk, which is a guard rail. MySQL has no equivalent of the second
one at all, which is the honest summary.

`internal_tmp_mem_storage_engine` names which engine holds those in memory
tables, and `temptable_max_ram` is a cluster wide ceiling across all of them,
which is the one piece of this that does behave like a guard rail.

## And SQLite

```console runnable
$ cd /home/learner/lab/ru && rm -f ru.db && sqlite3 ru.db "create table t (i integer primary key, s text); insert into t select value, 'row ' || value from generate_series(1, 200000);" && echo table built
table built
```

SQLite has no server, so there is no process count, no worker pool and no
background writer. What it has is a handful of pragmas about how much memory
and how many threads one connection may use, and one compile time ceiling
behind each of them.

```console runnable
$ sqlite3 ru.db "pragma threads; pragma mmap_size; pragma temp_store; pragma cache_size; pragma cache_spill; pragma soft_heap_limit; pragma hard_heap_limit;"
0
0
0
-2000
483
0
0
```

Seven values and five of them are zero. `threads` at zero means a query does
its sorting in the calling thread and will not start helpers.  `mmap_size` at
zero means the database file is read with ordinary read calls rather than
mapped into memory. `temp_store` at zero means the compiled in default decides
where a temporary table goes. The two heap limits at zero mean no limit.

`cache_size` at minus two thousand is the sign trick from the lesson on
connections and memory: negative counts kibibytes, so this is two megabytes.
And `cache_spill` reports four hundred and eighty three, which is not a setting
anybody wrote. It is the cache size expressed in pages, which is what the spill
threshold is measured in.

Set one and read it back.

```console runnable
$ sqlite3 ru.db "pragma threads = 4;"
4
```

```console runnable
$ sqlite3 ru.db "pragma threads;"
0
```

Four in the connection that set it, zero in the next one. This is the rule we
have met in every lesson of this module and it is the whole reason SQLite needs
no configuration file. There is nowhere for a setting to live between
connections, so there is nothing to put in a file.

```console runnable
$ sqlite3 ru.db "pragma mmap_size = 268435456;"
268435456
```

Two hundred and sixty eight million bytes, which is two hundred and fifty six
megabytes of the file mapped into the process. This is the one pragma in the
group that can make a large read workload measurably faster, and the one that
can turn a disk error into a signal rather than an error return, which is the
trade and the reason the default is off.

```console runnable
$ sqlite3 ru.db "pragma cache_size = -8000; pragma cache_spill;"
1935
```

Changing the cache size changed the spill threshold with it, from four hundred
and eighty three to one thousand nine hundred and thirty five, because the
threshold is derived rather than stored. Eight megabytes of cache at a page
size of four kilobytes is about two thousand pages, and the handful missing
from the round number is the per page overhead.

The ceilings behind all of this are compiled in.

```console runnable
$ sqlite3 ru.db "pragma compile_options;" | grep -E "THREAD|MMAP|DEFAULT_CACHE"
DEFAULT_CACHE_SIZE=-2000
DEFAULT_MMAP_SIZE=0
DEFAULT_WORKER_THREADS=0
MAX_MMAP_SIZE=0x7fff0000
MAX_WORKER_THREADS=8
MUTEX_PTHREADS
THREADSAFE=1
```

`DEFAULT_WORKER_THREADS` is zero, which is the default we read.
`MAX_WORKER_THREADS` is eight, which is the largest value `pragma threads` will
accept whatever you ask for, and it is the exact analogue of
`io_max_combine_limit` capping `io_combine_limit`, except that here you cannot
raise the ceiling without rebuilding the library. `MAX_MMAP_SIZE` is the same
for the mapping. `THREADSAFE=1` says the library was built with locking, which
is what makes the thread settings meaningful at all.

```console runnable
$ sqlite3 ru.db "pragma soft_heap_limit = 1048576; select count(*) from (select s from t order by s);"
1048576
200000
```

A heap limit of one megabyte and a sort over two hundred thousand rows that
completed anyway, because `soft_heap_limit` is a hint that tells SQLite to try
harder to release memory rather than a cap that makes an allocation fail. The
one that makes an allocation fail is `hard_heap_limit`, which is the only
setting in the SQLite half of this lesson that behaves like `temp_file_limit`
does in Postgres.

## What to remember

There are six resource usage categories and the largest of them, Memory, was the previous lesson. The other five are forty five settings about processes, descriptors, reads and rates.

Version 18 added a `Resource Usage / I/O` category that did not exist before and removed the Asynchronous Behavior one, and the cost based vacuum delay settings moved out of this group into `Vacuuming / Cost-Based Vacuum Delay`.

Outside Memory there are nine `user` settings, six `postmaster`, six `sighup` and exactly one `superuser`, which is `temp_file_limit`.

`io_method` chooses between `sync`, `worker` and `io_uring`, needs a restart, and decides whether the `io_workers` setting means anything at all.

`io_workers` is `sighup`, so the number of I/O processes can be changed on a running cluster, which is unusual for anything in this lesson that counts processes.

`io_combine_limit` is how many adjacent blocks go into one read call, and a value above `io_max_combine_limit` is accepted, reported back, and silently ignored at the point of use.

`effective_io_concurrency` changes how many reads are outstanding at once and changes nothing any counter reports, which is why it can only be evaluated against wall clock time.

A parallel query is capped four times over, by the table size, by `max_parallel_workers_per_gather`, by `max_parallel_workers`, and by `max_worker_processes`, and the answer is the smallest of the four.

`Workers Planned` is what the planner asked for and `Workers Launched` is what it got, and a gap between them is a busy cluster rather than an error.

`max_parallel_maintenance_workers` caps parallel vacuum and index builds, and parallel vacuum splits the work by index, so a table with three indexes can use at most two helpers.

The background writer writes `bgwriter_lru_multiplier` times the recent allocation rate every `bgwriter_delay`, capped at `bgwriter_lru_maxpages`, which is about four megabytes a second at the defaults.

Vacuum charges one unit for a cached page, two for a read, and twenty for a page it dirties, and sleeps for `vacuum_cost_delay` whenever the total passes `vacuum_cost_limit`.

`autovacuum_vacuum_cost_limit` defaults to minus one, meaning use the plain limit, so changing the plain one changes autovacuum too.

`temp_file_limit` is `superuser` because a session that could raise its own cap would not be capped, and it belongs on a role rather than in the file.

In MySQL the I/O thread counts and the flush method are read only and need a restart, while `innodb_io_capacity` is dynamic and is clamped at assignment by `innodb_io_capacity_max`.

In SQLite every one of these is a pragma on one connection with a compiled in ceiling behind it, `soft_heap_limit` is a hint and `hard_heap_limit` is the only one that makes an allocation fail.

```quiz
id: ru-q1
question: A cluster is started with `io_method` set to `sync`. How many io worker processes are running?
options:
  - text: None, because the sync method does not use them, whatever `io_workers` says
    correct: true
  - text: Three, because `io_workers` still reports three
    why: The configured value is still three and the view still reports it, but the method that was chosen never asks a worker for anything, so none are started.
  - text: One, as a fallback
    why: There is no fallback worker. The sync method issues blocking reads from the backend itself, which is how every version before 18 worked.
  - text: The server refuses to start with both settings present
    why: The two settings are not in conflict. One is simply irrelevant to the other, and the server starts normally.
explain: The two settings are independent. `io_workers` is a count the postmaster honours only when the chosen method is `worker`, so on a `sync` cluster it is a number that describes nothing.
```

```quiz
id: ru-q2
question: Which setting in the I/O category can be changed on a running cluster without a restart?
options:
  - text: '`io_workers`, which is `sighup` context'
    correct: true
  - text: '`io_method`, because the three methods are interchangeable'
    why: It is postmaster context. Which implementation a process uses is decided when the process starts.
  - text: '`io_max_concurrency`, because its boot value is computed anyway'
    why: A computed boot value does not make a setting reloadable. It is postmaster context because it sizes a structure in shared memory.
  - text: None of them, the whole category needs a restart
    why: Four of the eight are user context and one is sighup. Only three of the eight need a restart.
explain: An io worker owns nothing in shared memory that was sized for it, so the postmaster can start or stop one at any moment. That is why this is the only process count in the lesson that reloads.
```

```quiz
id: ru-q3
question: A session sets `io_combine_limit` to 1MB on a cluster where `io_max_combine_limit` is 128kB. What happens?
options:
  - text: The set succeeds, the setting reads back as 1MB, and reads are still at most 128kB
    correct: true
  - text: The set fails with an error naming the ceiling
    why: There is no error. The value is accepted and stored exactly as written.
  - text: The set succeeds and reads back as 128kB
    why: The value reads back as 1MB. The clamping happens where the read is issued, not where the value is assigned, which is what makes it easy to miss.
  - text: The ceiling is raised to 1MB for that session
    why: The ceiling is postmaster context and cannot be raised by a session at all.
explain: The effective limit is the smaller of the two, applied at the point a read is assembled. A session setting that reads back correctly is not proof that the session setting is in force.
```

```quiz
id: ru-q4
question: What does raising `effective_io_concurrency` from 1 to 64 change in the statistics views?
options:
  - text: Nothing, because it changes how many reads are in flight rather than how many there are
    correct: true
  - text: The read count falls, because reads are combined
    why: Combining is `io_combine_limit`. Concurrency is about how many separate requests are outstanding at the same moment.
  - text: The bytes read fall, because less is read
    why: The same pages are needed either way. No setting in this category changes which pages a plan reads.
  - text: The average read size rises
    why: The average read size is set by `io_combine_limit` and by how long the runs of adjacent blocks are. Concurrency does not enter into it.
explain: It is the one setting in the category with no counter behind it. The only way to evaluate it is wall clock time on storage that can serve several requests at once.
```

```quiz
id: ru-q5
question: A plan reports three workers planned and two workers launched. What does that mean?
options:
  - text: The planner asked for three and only two were free in the cluster pool when it ran
    correct: true
  - text: One worker crashed during the query
    why: A worker that failed would be an error in the log, not a quiet difference between two numbers in the plan.
  - text: The table only justified two workers
    why: What the table justifies is what the planner uses to decide the planned figure. The launched figure is decided later, when the query runs.
  - text: The query was rewritten to use fewer workers
    why: The plan is not rewritten at execution time. It runs as planned, with whatever workers it was given.
explain: Planning happens once and launching happens every time the plan runs. On a busy cluster the gap between the two lines is the ordinary explanation for a query that is slower today than yesterday.
```

```quiz
id: ru-q6
question: Which of these caps on parallel workers needs a restart to change?
options:
  - text: '`max_worker_processes`, because a worker slot is an entry in a fixed size array'
    correct: true
  - text: '`max_parallel_workers`, because it is the cluster wide pool'
    why: It is user context. The pool it names is counted against the slots that `max_worker_processes` already allocated.
  - text: '`max_parallel_workers_per_gather`, because the planner reads it'
    why: It is user context, and a session changing it is the ordinary way to test whether a query benefits from more workers.
  - text: '`parallel_leader_participation`, because it changes the process count'
    why: It is user context, and it changes whether an existing process joins in rather than how many processes exist.
explain: It is also the outermost of the caps, and the one that makes the other two misleading when read on their own, because extensions and the logical replication launcher draw from the same total.
```

```quiz
id: ru-q7
question: A vacuum of a table with three indexes is run with `parallel 2`. How many parallel workers does it launch, and why?
options:
  - text: Two, because parallel vacuum divides the work by index and the leader takes one of the three
    correct: true
  - text: Three, one per index
    why: The leader is one of the workers on the job. Three indexes means the leader plus at most two helpers.
  - text: Two, because the table is divided into two halves
    why: Parallel vacuum does not split the heap. It splits the index cleaning, which is why the index count is what matters.
  - text: None, because vacuum is always single process
    why: Parallel vacuum has existed since version 13, and the server prints a line saying how many workers it launched.
explain: The unit of parallel vacuum is one index, so the useful worker count is one less than the number of indexes, and `max_parallel_maintenance_workers` caps it from above.
```

```quiz
id: ru-q8
question: Why is `temp_file_limit` superuser context rather than user context?
options:
  - text: Because a session that could raise its own cap would not be capped by it
    correct: true
  - text: Because it is read at startup like the other limits
    why: It is read per session and takes effect immediately. A startup setting would be postmaster context.
  - text: Because it is sized in shared memory
    why: It caps bytes written to ordinary files on disk and allocates nothing in shared memory.
  - text: Because changing it would affect other sessions
    why: It applies to one session only. The restriction is about who may lift it, not about who it affects.
explain: It is a guard rail rather than an allowance, and a guard rail the guarded party can move is not one. That is also why it belongs on a role rather than in the configuration file.
```

```quiz
id: ru-q9
question: In SQLite, `pragma threads` is set to 4 and the connection is closed. What does the next connection report?
options:
  - text: Zero, because a pragma belongs to a connection and there is nowhere else for it to live
    correct: true
  - text: Four, because the value was written into the database file
    why: Only a handful of pragmas live in the file, such as the journal mode and the page size. The resource pragmas are not among them.
  - text: Four, because it was stored in a configuration file
    why: SQLite has no configuration file at all. That is the direct consequence of having no server process.
  - text: Eight, because `MAX_WORKER_THREADS` is eight
    why: That compile time value is a ceiling on what the pragma will accept, not a default. The default is `DEFAULT_WORKER_THREADS`, which is zero.
explain: Every resource pragma in SQLite is connection state over a compile time ceiling, which is the whole reason the engine needs no configuration file and has no equivalent of a reload.
```

```task
id: ru-io
title: "The method, the size, and the ceiling"
goal: |
  Build a cluster of your own on port 5456 with autovacuum off and `io_method = sync` in the configuration file before the first start, then switch it to `worker`, load a table of one and a half million rows holding an integer `i` and a sixty character string, and write four files.

  1. `method.txt` -- one line, the value of `io_method` and the number of io worker processes running under it, separated by a vertical bar, taken while the cluster is still on `sync`.
  2. `combine.txt` -- one line, the average size of a read call in whole kilobytes while `io_combine_limit` is one block, measured over a full scan of the table.
  3. `ceiling.txt` -- one line, `true` or `false`, whether that same average is still above a hundred kilobytes when `io_combine_limit` is set to one megabyte.
  4. `workers.txt` -- one line, the configured value of `io_workers` and the number running, separated by a vertical bar, after setting it to five and reloading without a restart.
folder: /home/learner/lab/ru-lab/io
setup: |
  mkdir -p /home/learner/lab/ru-lab/io
  rm -f /home/learner/lab/ru-lab/io/method.txt /home/learner/lab/ru-lab/io/combine.txt /home/learner/lab/ru-lab/io/ceiling.txt /home/learner/lab/ru-lab/io/workers.txt
hints:
  - 'pg_stat_activity has a backend_type column, and the value to count is the two words io worker.'
  - 'Reset the io statistics before the scan you want to measure, and divide read_bytes by reads.'
  - 'A scan only reads from disk if the table is bigger than shared_buffers, so one and a half million rows is the point of the row count.'
  - 'Wait for the worker count to reach five after the reload rather than sleeping a fixed time.'
checks:
  - name: the method that uses no workers
    run: cd /home/learner/lab/ru-lab/io && test -s method.txt && cat method.txt
    expect: |
      sync|0
  - name: one block per read call
    run: cd /home/learner/lab/ru-lab/io && test -s combine.txt && cat combine.txt
    expect: |
      8
  - name: the value above the ceiling
    run: cd /home/learner/lab/ru-lab/io && test -s ceiling.txt && cat ceiling.txt
    expect: |
      true
  - name: five workers with no restart
    run: cd /home/learner/lab/ru-lab/io && test -s workers.txt && cat workers.txt
    expect: |
      5|5
timeout: 300
solution: |
  cd /home/learner/lab/ru-lab/io
  rm -f method.txt combine.txt ceiling.txt workers.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/ru-lab/io
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  echo "autovacuum = off" >> pg/postgresql.conf
  echo "io_method = sync" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5456 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5456 PGDATABASE=postgres
  psql -tAq -c "select current_setting('io_method') || '|' || (select count(*) from pg_stat_activity where backend_type = 'io worker')" > method.txt
  psql -tAq -c "alter system set io_method = 'worker'" > /dev/null
  pg_ctl -D pg -m fast restart -l pg.log -o "-p 5456 -k $T" > /dev/null 2>&1
  psql -q -c "create table big as select g i, repeat('y', 60) s from generate_series(1, 1500000) g" > /dev/null
  psql -q -c "select count(*) from big" > /dev/null
  psql -q -c "select pg_stat_reset_shared('io')" > /dev/null
  psql -q -c "set io_combine_limit = '8kB'" -c "select count(*) from big" > /dev/null
  psql -tAq -c "select round(sum(read_bytes) / sum(reads) / 1024.0) from pg_stat_io where object = 'relation' and context = 'bulkread'" > combine.txt
  psql -q -c "select pg_stat_reset_shared('io')" > /dev/null
  psql -q -c "set io_combine_limit = '1MB'" -c "select count(*) from big" > /dev/null
  psql -tAq -c "select (round(sum(read_bytes) / sum(reads) / 1024.0) > 100)::text from pg_stat_io where object = 'relation' and context = 'bulkread'" > ceiling.txt
  psql -tAq -c "alter system set io_workers = 5" > /dev/null
  psql -tAq -c "select pg_reload_conf()" > /dev/null
  N=0
  until [ "$(psql -tAq -c "select count(*) from pg_stat_activity where backend_type = 'io worker'")" = "5" ] || [ $N -ge 100 ]; do sleep 0.2; N=$((N + 1)); done
  psql -tAq -c "select current_setting('io_workers') || '|' || (select count(*) from pg_stat_activity where backend_type = 'io worker')" > workers.txt
  pg_ctl -D pg -m fast stop > /dev/null
```

```task
id: ru-workers
title: "Four caps and the smallest one"
goal: |
  Build a cluster of your own on port 5457 with autovacuum off, load a table of one and a half million rows holding an integer `i`, an integer `k` that is `i` modulo a thousand, and a sixty character string, vacuum and analyse it, and write four files.

  1. `short.txt` -- one line, the two worker lines of the plan for `select count(*) from t` with the per gather cap at six and the cluster pool at two, each stripped of leading spaces and joined with a vertical bar.
  2. `loops.txt` -- one line, the loop count on the parallel scan node of the same query with `parallel_leader_participation` off and every cap back at its default.
  3. `size.txt` -- one line, how many workers the size of the table justifies, counted from `min_parallel_table_scan_size` and a tripling for each worker after the first.
  4. `vac.txt` -- one line, the number of parallel workers a `vacuum (parallel 2, verbose)` says it launched, after three indexes are built and a third of the rows are updated.
folder: /home/learner/lab/ru-lab/workers
setup: |
  mkdir -p /home/learner/lab/ru-lab/workers
  rm -f /home/learner/lab/ru-lab/workers/short.txt /home/learner/lab/ru-lab/workers/loops.txt /home/learner/lab/ru-lab/workers/size.txt /home/learner/lab/ru-lab/workers/vac.txt
hints:
  - 'A grep for the word Workers finds both lines, and paste joins them onto one line.'
  - 'The loop count is the last field of the parallel scan line, and a sed can pull the digits out of loops=N.'
  - 'pg_size_bytes turns the setting into a number and pow(3, w - 1) is the tripling.'
  - 'The verbose output goes to stderr, so redirect it before grepping.'
checks:
  - name: planned against launched
    run: cd /home/learner/lab/ru-lab/workers && test -s short.txt && cat short.txt
    expect: |
      Workers Planned: 3|Workers Launched: 2
  - name: the leader sitting out
    run: cd /home/learner/lab/ru-lab/workers && test -s loops.txt && cat loops.txt
    expect: |
      2
  - name: what the size justifies
    run: cd /home/learner/lab/ru-lab/workers && test -s size.txt && cat size.txt
    expect: |
      3
  - name: one helper per index beyond the first
    run: cd /home/learner/lab/ru-lab/workers && test -s vac.txt && cat vac.txt
    expect: |
      2
timeout: 300
solution: |
  cd /home/learner/lab/ru-lab/workers
  rm -f short.txt loops.txt size.txt vac.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/ru-lab/workers
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  echo "autovacuum = off" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5457 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5457 PGDATABASE=postgres
  psql -q -c "create table t as select g i, g % 1000 k, repeat('z', 60) s from generate_series(1, 1500000) g" > /dev/null
  psql -q -c "vacuum analyze t" > /dev/null
  psql -tAq -c "set max_parallel_workers_per_gather = 6" -c "set max_parallel_workers = 2" -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from t" | grep Workers | sed 's/^ *//' | paste -sd '|' - > short.txt
  psql -tAq -c "set parallel_leader_participation = off" -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from t" | grep "Parallel Seq Scan" | sed -E 's/.*loops=([0-9]+).*/\1/' > loops.txt
  psql -tAq -c "select count(*) from generate_series(1, 10) w where pg_size_bytes(current_setting('min_parallel_table_scan_size')) * pow(3, w - 1)::bigint <= pg_relation_size('t')" > size.txt
  psql -q -c "create index on t (i)" -c "create index on t (k)" -c "create index on t (s)" > /dev/null
  psql -q -c "update t set k = k + 1 where i % 3 = 0" > /dev/null
  psql -tAq -c "vacuum (parallel 2, verbose) t" 2>&1 | grep launched | sed -E 's/.*launched ([0-9]+) parallel.*/\1/' > vac.txt
  pg_ctl -D pg -m fast stop > /dev/null
```

```task
id: ru-limits
title: "The guard rail and the budget"
goal: |
  Build a cluster of your own on port 5458 with autovacuum off, load a table of one and a half million rows holding an integer `i` and a sixty character string, and write four files.

  1. `refused.txt` -- one line, the last line of the output when a sort too large for a `work_mem` of sixty four kilobytes is run with `temp_file_limit` set to one megabyte.
  2. `ctx.txt` -- one line, the context of `bgwriter_delay`, `io_workers`, `max_files_per_process` and `temp_file_limit`, each written as the name, an equals sign and the context, in name order and separated by commas.
  3. `rate.txt` -- one line, how many vacuum cost units a second a limit of three hundred buys at a delay of five milliseconds.
  4. `moved.txt` -- one line, the one category the `vacuum_cost` settings are in.
folder: /home/learner/lab/ru-lab/limits
setup: |
  mkdir -p /home/learner/lab/ru-lab/limits
  rm -f /home/learner/lab/ru-lab/limits/refused.txt /home/learner/lab/ru-lab/limits/ctx.txt /home/learner/lab/ru-lab/limits/rate.txt /home/learner/lab/ru-lab/limits/moved.txt
hints:
  - 'Sorting by the wide string column rather than the integer is what makes the sort spill.'
  - 'string_agg with an order by inside it builds the whole second line in one query.'
  - 'The rate is the limit multiplied by how many delays fit in a second.'
  - 'A distinct on the category column answers the fourth one in a single row.'
checks:
  - name: the sort that was stopped
    run: cd /home/learner/lab/ru-lab/limits && test -s refused.txt && cat refused.txt
    expect: |
      ERROR:  temporary file size exceeds "temp_file_limit" (1024kB)
  - name: four settings and four contexts
    run: cd /home/learner/lab/ru-lab/limits && test -s ctx.txt && cat ctx.txt
    expect: |
      bgwriter_delay=sighup,io_workers=sighup,max_files_per_process=postmaster,temp_file_limit=superuser
  - name: the budget a second
    run: cd /home/learner/lab/ru-lab/limits && test -s rate.txt && cat rate.txt
    expect: |
      60000
  - name: where they live now
    run: cd /home/learner/lab/ru-lab/limits && test -s moved.txt && cat moved.txt
    expect: |
      Vacuuming / Cost-Based Vacuum Delay
timeout: 300
solution: |
  cd /home/learner/lab/ru-lab/limits
  rm -f refused.txt ctx.txt rate.txt moved.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/ru-lab/limits
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  echo "autovacuum = off" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5458 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5458 PGDATABASE=postgres
  psql -q -c "create table t as select g i, repeat('y', 60) s from generate_series(1, 1500000) g" > /dev/null
  psql -c "set work_mem = '64kB'" -c "set temp_file_limit = '1MB'" -c "select count(*) from (select i from t order by s, i) x" 2>&1 | tail -1 > refused.txt
  psql -tAq -c "select string_agg(name || '=' || context, ',' order by name) from pg_settings where name in ('bgwriter_delay', 'io_workers', 'max_files_per_process', 'temp_file_limit')" > ctx.txt
  psql -tAq -c "set vacuum_cost_limit = 300" -c "select current_setting('vacuum_cost_limit')::int * (1000 / 5)" > rate.txt
  psql -tAq -c "select distinct category from pg_settings where name like 'vacuum_cost%'" > moved.txt
  pg_ctl -D pg -m fast stop > /dev/null
```
