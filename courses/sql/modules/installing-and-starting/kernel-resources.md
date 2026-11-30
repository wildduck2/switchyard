---
id: kernel-resources
title: "Kernel resources"
summary: "Read the shared memory, semaphore and descriptor limits a server asks the kernel for, ask a stopped cluster what it will want before it starts, and watch huge pages, overcommit, the OOM killer and a 64 MB /dev/shm decide whether it gets it."
minutes: 45
objectives:
  - "Read the nine settings that describe a cluster's demand on the kernel, and say which three are computed rather than configured."
  - "Ask a stopped cluster for its shared memory size, huge page count and semaphore count, and say which settings move each number."
  - "Find the three shared mappings a running postmaster holds, and say which one the 56 byte System V segment is."
  - "Say what huge pages, overcommit and the OOM killer change, and read the one fatal error that covers all three."
  - "Count the descriptors a server needs, start one under a limit too small for it, and read the two refusals that follow."
---

A database server is a program that asks the kernel for things no ordinary program asks for. It wants one block of memory that every one of its processes can see, a semaphore for each process it might ever fork, and a file descriptor for every table file it touches. None of those requests can fail politely once the server is up, so they are all made at startup, and a kernel that says no produces a server that does not exist rather than a server that runs slowly.

This lesson reads that demand from both ends. From inside, the catalogue has nine settings that describe it, three of which are computed rather than chosen. From outside, `/proc` and `ipcs` show exactly what the kernel handed over. In between sit four kernel policies, huge pages, overcommit, the OOM killer and the size of `/dev/shm`, each of which can turn a working configuration into a server that will not start or a query that cannot run.

Nothing here changes a kernel setting. Every knob in `/proc/sys` is read and never written, because this machine's kernel is shared with everything else running on it, and the interesting half of the subject is visible without touching it. What does change is a cluster of our own in `/home/learner/lab/kr-lab`, created with `initdb` and started on port 5460, which is restarted a dozen times in the course of the lesson. The packaged cluster is only read.

## Nine settings and a machine

The first two commands are the whole demand, in two halves. These nine settings describe the shape of the request.

```console runnable
$ psql -c "select name, setting, unit, context from pg_settings where name in ('shared_memory_type','dynamic_shared_memory_type','min_dynamic_shared_memory','huge_pages','huge_page_size','huge_pages_status','shared_memory_size','shared_memory_size_in_huge_pages','num_os_semaphores') order by name"
               name               | setting | unit |  context   
----------------------------------+---------+------+------------
 dynamic_shared_memory_type       | posix   |      | postmaster
 huge_page_size                   | 0       | kB   | postmaster
 huge_pages                       | try     |      | postmaster
 huge_pages_status                | off     |      | internal
 min_dynamic_shared_memory        | 0       | MB   | postmaster
 num_os_semaphores                | 174     |      | internal
 shared_memory_size               | 151     | MB   | internal
 shared_memory_size_in_huge_pages | 76      |      | internal
 shared_memory_type               | mmap    |      | postmaster
(9 rows)
```

The last column is the one to read first. Five of the nine are `postmaster`, which the module on [[configuration]] explains in full and which means a restart. The other four are `internal`, a context that means the server computed the value and nobody can set it. `shared_memory_size` is how much memory this cluster will ask for, `shared_memory_size_in_huge_pages` is how many huge pages that would be, and `num_os_semaphores` is how many semaphores it needs. Those three are the lesson's most useful readings, and they were added precisely because the arithmetic in the manual was too easy to get wrong.

`huge_pages_status` is also computed, and it is not the same thing as `huge_pages`. One is what you asked for and the other is what you got.

The nine values above are results. These ten are the causes.

```console runnable
$ psql -c "select name, setting, unit, source from pg_settings where name in ('shared_buffers','wal_buffers','max_connections','autovacuum_worker_slots','max_worker_processes','max_wal_senders','max_prepared_transactions','max_locks_per_transaction','max_files_per_process','max_stack_depth') order by name"
           name            | setting | unit |       source       
---------------------------+---------+------+--------------------
 autovacuum_worker_slots   | 16      |      | configuration file
 max_connections           | 100     |      | configuration file
 max_files_per_process     | 1000    |      | default
 max_locks_per_transaction | 64      |      | default
 max_prepared_transactions | 10      |      | configuration file
 max_stack_depth           | 2048    | kB   | default
 max_wal_senders           | 10      |      | default
 max_worker_processes      | 8       |      | default
 shared_buffers            | 16384   | 8kB  | configuration file
 wal_buffers               | 512     | 8kB  | default
(10 rows)
```

Nothing in that list is a memory size except the first two. `shared_buffers` at 16384 is in 8 kB pages, so 128 MB, and `wal_buffers` at 512 pages is 4 MB. The rest are counts of things, and each thing has a slot in shared memory and often a semaphore as well. That is why raising `max_connections` costs memory on a server with no connections.

Now the machine. The server's request is only interesting next to what is available.

```console runnable
$ grep -E '^(MemTotal|SwapTotal|Hugepagesize|HugePages_|Hugetlb)' /proc/meminfo
MemTotal:        2019912 kB
SwapTotal:       1048572 kB
HugePages_Total:       0
HugePages_Free:        0
HugePages_Rsvd:        0
HugePages_Surp:        0
Hugepagesize:       2048 kB
Hugetlb:               0 kB
```

Two gigabytes of memory, a gigabyte of swap, and no huge pages at all. The four `HugePages_` counters are the pool, and a pool of zero means the huge page sections below are about a feature that is compiled in, asked for by default, and completely unavailable here. `Hugepagesize` of 2048 kB is the size one huge page would be if there were any.

Overcommit is the policy that decides whether a request for memory can be refused at the moment it is made.

```console runnable
$ awk '/^CommitLimit/ { C = $2 } /^Committed_AS/ { A = $2 } END { print "CommitLimit is", C, "kB and Committed_AS is", (A > C ? "larger" : "smaller") }' /proc/meminfo
CommitLimit is 2058528 kB and Committed_AS is larger
```

That pair of numbers is worth staring at. `Committed_AS` is the sum of everything every process has been promised, and it is larger than `CommitLimit`, the amount the kernel would be willing to promise under a strict policy. A machine in that state has handed out more memory than it has, which is legal only because of the next reading.

```console runnable
$ getconf PAGE_SIZE
4096
```

```console runnable
$ cat /proc/sys/vm/overcommit_memory /proc/sys/vm/overcommit_ratio
1
50
```

A page is 4 kB, and `vm.overcommit_memory` is 1, which means always overcommit. The three values that setting takes are 0 for a heuristic, which refuses only requests that are obviously absurd, 1 for never refuse, and 2 for never promise more than `CommitLimit`, which is `swap + ratio% of RAM` and which the ratio of 50 would put at half of this machine's memory plus its swap. The Postgres manual recommends 2 on a dedicated database host, for one reason: under 0 or 1 a memory allocation never fails, so nothing in the server ever gets the chance to handle the failure, and the machine instead runs out of memory later and kills something. This container runs with 1, which is the Docker default and the reason `Committed_AS` is allowed to be nonsense.

```console runnable
$ cat /proc/sys/vm/nr_hugepages /proc/sys/vm/hugetlb_shm_group
0
0
```

`vm.nr_hugepages` is the size of the huge page pool, which is zero. `vm.hugetlb_shm_group` is a group id allowed to use huge pages for System V shared memory, and zero means root only.

The three System V limits that every database manual written before about 2012 told you to raise are next.

```console runnable
$ cat /proc/sys/kernel/shmmax /proc/sys/kernel/shmall /proc/sys/kernel/shmmni
18446744073692774399
18446744073692774399
4096
```

```console runnable
$ cat /proc/sys/kernel/sem
32000	1024000000	500	32000
```

`kernel.shmmax` is the largest single System V shared memory segment, and on a 64 bit Linux kernel it has defaulted to effectively unlimited for years. `kernel.shmall` is the total across all segments in pages, `kernel.shmmni` is how many segments may exist, and `kernel.sem` is four numbers, semaphores per array, semaphores system wide, operations per `semop` call and number of arrays. The same limits read through the tool that reports them properly:

```console runnable
$ ipcs -l | sed -n '/Shared Memory Limits/,/^$/p'
------ Shared Memory Limits --------
max number of segments = 4096
max seg size (kbytes) = 18014398509465599
max total shared memory (kbytes) = 18446744073709551612
min seg size (bytes) = 1
```

For a modern Linux machine, that whole screen is a historical exhibit. Postgres on Linux maps its shared memory rather than registering it, and takes unnamed POSIX semaphores rather than System V arrays, so of all those numbers exactly none of them is the one that stops this server starting.

## What 151 MB looks like from outside

The kernel's own inventory of System V shared memory shows this cluster using 56 bytes.

```console runnable
$ ipcs -m | awk 'NR > 3 && NF > 2 { print $3, $4, $5 }'
postgres 600 56
```

That is the number from an earlier lesson in this module, and this lesson is where it gets explained. Fifty six bytes is not the shared memory. It is a registration, a tiny segment whose only job is to let a second postmaster detect the first one, and the real block is somewhere else.

The semaphore inventory is emptier still.

```console runnable
$ ipcs -s

------ Semaphore Arrays --------
key        semid      owner      perms      nsems     
```

A hundred and seventy four semaphores, and not one of them is visible to `ipcs`, because unnamed POSIX semaphores live inside the shared memory of the process that created them and have no system wide name or id. There is nothing to leak and nothing to clean up by hand, which is exactly why Postgres prefers them.

From the inside the same memory is itemised.

```console runnable
$ psql -tAq -c "select count(*) || ' allocations totalling ' || pg_size_pretty(sum(allocated_size)) from pg_shmem_allocations"
75 allocations totalling 150 MB
```

```console runnable
$ psql -c "select name, size, allocated_size from pg_shmem_allocations where name is not null and name <> '<anonymous>' order by size desc limit 8"
        name        |   size    | allocated_size 
--------------------+-----------+----------------
 Buffer Blocks      | 134221824 |      134221824
 XLOG Ctl           |   4208200 |        4208256
 AioHandleIOV       |   2850816 |        2850816
 AioHandle          |   1603584 |        1603584
 AioHandleData      |   1425408 |        1425408
 Buffer Descriptors |   1048576 |        1048576
 transaction        |    529568 |         529664
 Checkpointer Data  |    524344 |         524416
(8 rows)
```

Seventy five named allocations adding up to the 150 MB the setting predicted, and the largest by a wide margin is `Buffer Blocks` at 134221824 bytes, which is the 128 MB of `shared_buffers` to the byte. `Buffer Descriptors` is the 1 MB of bookkeeping that goes with it, one descriptor per buffer. `XLOG Ctl` is the write ahead log's shared state including `wal_buffers`. The three `AioHandle` rows are new in version 18 and belong to the asynchronous input and output machinery. `transaction` and `Checkpointer Data` are the shared structures their names suggest. Two rows are filtered out of that query because they move between restarts, an `<anonymous>` row for allocations made before the shared memory hash table exists, and a row with no name at all, which is the unused remainder of the segment.

The other shared memory a cluster uses is a filesystem.

```console runnable
$ df -h /dev/shm | tail -1
shm              64M  1.1M   63M   2% /dev/shm
```

```console runnable
$ ls -l /dev/shm | awk 'NR > 1 { print $3, $5 }' | sort | uniq -c
      1 postgres 1048576
      1 postgres 29776
```

```console runnable
$ ls /dev/shm | head -1 | sed -E 's/\.[0-9]+$/.NNNNNNNN/'
PostgreSQL.NNNNNNNN
```

`/dev/shm` is a `tmpfs` mount, which is memory that looks like files, and 64 MB is its size here. That figure is not a kernel default; it is the Docker default for a container, and on a normal Linux host `/dev/shm` is half of RAM. Remember it, because a later section is entirely about what happens when a database needs more of it than that.

The two files in it belong to the packaged cluster. One of 29776 bytes is the dynamic shared memory control segment, which every cluster creates at startup and which is how a crashed backend's segments get cleaned up. The one of 1048576 bytes is where the cumulative statistics live, which have been in dynamic shared memory rather than in a file since version 15. The names are `PostgreSQL.` followed by a random number, so two clusters cannot collide.
## Asking a cluster what it will want

The packaged cluster answered those questions from the catalogue, which needs a running server and a connection. A server that will not start cannot be asked that way, and that is exactly when you want to know. The data directory alone is enough.

```console runnable
$ pg_lsclusters
Ver Cluster Port Status Owner    Data directory              Log file
18  main    5432 online postgres /var/lib/postgresql/18/main /var/log/postgresql/postgresql-18-main.log
```

```console runnable
$ cat kr/PG_VERSION
18
```

There is one packaged cluster, and beside it in the lab directory is a data directory called `kr` created by `initdb` with nothing running in it. The server binary itself will answer questions about it.

```console runnable
$ postgres -C shared_memory_size -D kr
150
```

```console runnable
$ postgres -C shared_memory_size_in_huge_pages -D kr
75
```

```console runnable
$ postgres -C num_os_semaphores -D kr
174
```

Three numbers out of a stopped cluster. This cluster would ask for 150 MB of shared memory, which is 75 huge pages of 2 MB if it were using them, and 174 semaphores. The flag is a capital C and it takes one setting name. It works for ordinary settings too.

```console runnable
$ postgres -C shared_buffers -D kr
16384
```

That is `shared_buffers` in 8 kB pages, read out of `postgresql.conf` without starting anything, which is a useful trick on its own.

The three computed numbers are more interesting when you push them around. Any setting can be overridden on the command line with `-c`, and the computation runs with the override in place, so the question becomes what this cluster would need if it were configured differently. Shared memory first.

```console runnable
$ postgres -C shared_memory_size -D kr -c shared_buffers=256MB
286
```

```console runnable
$ postgres -C shared_memory_size -D kr -c wal_buffers=64MB
210
```

```console runnable
$ postgres -C shared_memory_size -D kr -c max_connections=200
157
```

```console runnable
$ postgres -C shared_memory_size -D kr -c max_locks_per_transaction=128
154
```

```console runnable
$ postgres -C shared_memory_size -D kr -c max_prepared_transactions=100
154
```

```console runnable
$ postgres -C shared_memory_size -D kr -c min_dynamic_shared_memory=32MB
182
```

Six overrides, six answers, and together they are the whole arithmetic of shared memory. Doubling `shared_buffers` from 128 MB to 256 MB takes the total from 150 to 286, which is the 128 MB plus a megabyte of descriptors for the extra buffers. Sixty megabytes of `wal_buffers` costs sixty megabytes. A hundred extra connections cost 7 MB, which is where the usual advice that connections are expensive before they connect comes from. Doubling `max_locks_per_transaction` costs 4 MB, because the lock table is sized as that number times the number of possible backends. A hundred prepared transactions cost 4 MB. And `min_dynamic_shared_memory` is the odd one out: it adds exactly what you ask for, 32 MB, because it is not a structure at all but a reservation, and the section on `/dev/shm` below is where it earns its keep.

Semaphores answer a different question.

```console runnable
$ postgres -C num_os_semaphores -D kr -c max_connections=101
175
```

```console runnable
$ postgres -C num_os_semaphores -D kr -c autovacuum_worker_slots=17
175
```

```console runnable
$ postgres -C num_os_semaphores -D kr -c max_worker_processes=9
175
```

```console runnable
$ postgres -C num_os_semaphores -D kr -c max_wal_senders=11
175
```

```console runnable
$ postgres -C num_os_semaphores -D kr -c max_prepared_transactions=1
174
```

```console runnable
$ postgres -C num_os_semaphores -D kr -c max_connections=200
274
```

One more connection, one more semaphore. One more autovacuum worker slot, one more. One more background worker, one more. One more WAL sender, one more. A prepared transaction, none at all, because a prepared transaction is a record in shared memory and not a process. Two hundred connections instead of a hundred is 274 instead of 174. The rule is simply that every process that could ever exist gets one semaphore, which is why the count is a hundred more than `max_connections` on a default configuration: sixteen autovacuum slots, eight background workers, ten WAL senders and a fixed set of auxiliary processes make up the rest.

On a platform where semaphores are a limited system resource, that number is the one to multiply out before raising a connection limit. On this one it is a number to know and not a number to worry about.

## The three mappings

Now start it and look at the same cluster from outside.

```console runnable
$ pg_ctl -D kr -l kr.log -o "-p 5460 -k /home/learner/lab/kr-lab" start
waiting for server to start.... done
server started
```

```console runnable
$ P=$(head -1 kr/postmaster.pid)
```

The postmaster's pid goes in a variable, and `/proc/<pid>/smaps` has one entry per memory mapping with a size for each. Filtering it to the shared mappings, the ones whose permissions end in `s`, gives the whole picture in three lines.

```console runnable
$ awk '/rw-s/ { N = $6 } /^Size:/ && length(N) > 0 { print $2, $3, N; N = "" }' /proc/$P/smaps | sed -E 's/PostgreSQL\.[0-9]+/PostgreSQL.NNNNNNNN/; s/SYSV[0-9a-f]+/SYSVNNNNNNNN/'
153360 kB /dev/zero
32 kB /dev/shm/PostgreSQL.NNNNNNNN
4 kB /SYSVNNNNNNNN
```

That is where the 150 MB lives. The big mapping is 153360 kB of `/dev/zero`, which is how Linux gives a process a block of anonymous shared memory: open the device that reads as zeroes, map it shared, and every child that inherits the mapping sees the same pages. The file is shown as deleted because the mapping outlives the handle. This is what `shared_memory_type = mmap` means, and it is the default on every platform where it works.

The second mapping is the 32 kB dynamic shared memory control segment in `/dev/shm`, the file from the earlier listing. The third is four kilobytes of System V, and it is the 56 byte segment from `ipcs` rounded up to a page. That segment holds nothing but a pointer and a header, and its reason to exist is the key it is registered under.

```console runnable
$ K=$(ipcs -m | awk '$3 == "learner" { print $1 }')
```

```console runnable
$ I=$(printf '0x%08x' $(stat -c %i kr))
```

```console runnable
$ test "$K" = "$I" && echo "the segment key is the inode of the data directory"
the segment key is the inode of the data directory
```

The key is the inode number of the data directory, printed as eight hexadecimal digits, which is the trick an earlier lesson in this module took apart. Two clusters on one filesystem can never pick the same key, so a second postmaster that finds the key already taken, and finds a live process attached to it, knows that a server is already running on that data directory even if the lock file was deleted. That is all the System V shared memory in a modern Postgres: an interlock.

```console runnable
$ ipcs -m | awk 'NR > 3 && NF > 2 { print $3, $4, $5 }'
postgres 600 56
learner 600 56
```

Two clusters, two registrations, 56 bytes each. Inside, the new cluster accounts for its memory the same way the packaged one did.

```console runnable
$ psql -h /home/learner/lab/kr-lab -p 5460 -tAq -c "select count(*) || ' allocations totalling ' || pg_size_pretty(sum(allocated_size)) from pg_shmem_allocations" postgres
75 allocations totalling 150 MB
```

```console runnable
$ psql -h /home/learner/lab/kr-lab -p 5460 -c "select name, size, allocated_size from pg_shmem_allocations where name is not null and name <> '<anonymous>' order by size desc limit 8" postgres
        name        |   size    | allocated_size 
--------------------+-----------+----------------
 Buffer Blocks      | 134221824 |      134221824
 XLOG Ctl           |   4208200 |        4208256
 AioHandleIOV       |   2850816 |        2850816
 AioHandle          |   1603584 |        1603584
 AioHandleData      |   1425408 |        1425408
 Buffer Descriptors |   1048576 |        1048576
 transaction        |    529568 |         529664
 Checkpointer Data  |    524344 |         524416
(8 rows)
```

The same list of names, and the same `Buffer Blocks` of 134221824 bytes, because both clusters are at the default `shared_buffers` of 128 MB. The totals differ by a megabyte, 150 here and 151 on the packaged cluster, and the reason is the one setting the packaging changed: `max_prepared_transactions` of 10 against 0 here. The semaphore counts are identical at 174, because prepared transactions do not take one. Both facts came out of the matrix above before either server was started.

```console runnable
$ ls -l /dev/shm | awk 'NR > 1 { print $3, $5 }' | sort | uniq -c
      1 learner 1048576
      1 learner 29776
      1 postgres 1048576
      1 postgres 29776
```

Four files in `/dev/shm` now, two per cluster, the same pair of sizes in each case.

## The question a running server will not answer

There is one trap in reading settings this way, and it is better met now than in an outage.

```console runnable
$ postgres -C shared_memory_size -D kr > kr-c.txt 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ sed -E 's/^[0-9-]+ [0-9:.]+ UTC \[[0-9]+\] /<when> [NNN] /; s/PID [0-9]+/PID NNN/' kr-c.txt
<when> [NNN] FATAL:  lock file "postmaster.pid" already exists
<when> [NNN] HINT:  Is another postmaster (PID NNN) running in data directory "/home/learner/lab/kr-lab/kr"?
```

```console runnable
$ postgres -C shared_buffers -D kr
16384
```

Asking a running cluster for a computed setting fails, with the lock file error from the lesson on starting and stopping and an exit status of 1. The reason is in the word computed: to work out how much shared memory it would ask for, the binary has to go through most of its own startup, and that means taking the data directory's lock. An ordinary setting like `shared_buffers` is just a line in a file, so it prints happily while the server runs.

So the two readings are not interchangeable. A running cluster is asked through `pg_settings`, which is where `shared_memory_size` came from at the top of this lesson. A stopped cluster is asked with `postgres -C`, which is the only one of the two available when the server will not start, which is when you need it.

Before stopping this cluster, one table, which a later section needs.

```console runnable
$ psql -h /home/learner/lab/kr-lab -p 5460 -q -c "create table t as select g i, repeat('x', 40) p from generate_series(1, 300000) g" postgres
```

```console runnable
$ psql -h /home/learner/lab/kr-lab -p 5460 -tAq -c "select count(*) || ' rows in ' || pg_size_pretty(pg_total_relation_size('t')) from t" postgres
300000 rows in 22 MB
```
## Huge pages, and the arithmetic for them

```console runnable
$ pg_ctl -D kr -m fast stop
waiting for server to shut down.... done
server stopped
```

A huge page is a 2 MB page instead of a 4 kB one. The reason a database wants them is not the page size but the table that maps pages to memory: 150 MB of shared memory is 38400 ordinary pages to track, or 75 huge ones, and every process that touches shared memory keeps its own entries. On a server with tens of gigabytes of `shared_buffers` the saving is measured in gigabytes of kernel memory and in misses on the chip that caches those translations.

The number to put in `vm.nr_hugepages` is the one the server will tell you, and it depends on the configuration you are about to run.

```console runnable
$ postgres -C shared_memory_size_in_huge_pages -D kr -c shared_buffers=8GB
4222
```

```console runnable
$ postgres -C shared_memory_size_in_huge_pages -D kr -c shared_buffers=8GB -c huge_page_size=1GB
9
```

Eight gigabytes of `shared_buffers` needs 4222 pages of 2 MB. The same configuration with `huge_page_size` set to 1 GB needs 9 of those, which is the other size this architecture offers. That second reading is the one to use if the pool is going to be made of 1 GB pages, and getting it from the server rather than from a calculator is the point of the setting.

Asking for huge pages comes in three strengths. The default is the polite one.

```console runnable
$ pg_ctl -D kr -l kr.log -o "-p 5460 -k /home/learner/lab/kr-lab -c huge_pages=off" start > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ psql -h /home/learner/lab/kr-lab -p 5460 -tAq -c "select current_setting('huge_pages') || ' gives ' || current_setting('huge_pages_status')" postgres
off gives off
```

```console runnable
$ pg_ctl -D kr -m fast stop > /dev/null
```

With `off` the server does not try. The interesting pair is the next two.

```console runnable
$ pg_ctl -D kr -l kr.log -o "-p 5460 -k /home/learner/lab/kr-lab -c huge_pages=on" start > /dev/null 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ sed -E 's/^[0-9-]+ [0-9:.]+ UTC \[[0-9]+\] /<when> [NNN] /' kr.log | tail -3
<when> [NNN] FATAL:  could not map anonymous shared memory: Cannot allocate memory
<when> [NNN] HINT:  This error usually means that PostgreSQL's request for a shared memory segment exceeded available memory, swap space, or huge pages. To reduce the request size (currently 157286400 bytes), reduce PostgreSQL's shared memory usage, perhaps by reducing "shared_buffers" or "max_connections".
<when> [NNN] LOG:  database system is shut down
```

With `on` the server insists, and since the pool is empty it cannot start. Read that message carefully, because it is the single most misread error in this subject: it says it could not map anonymous shared memory and that it cannot allocate memory, and nothing in the first line mentions huge pages at all. The hint is where the three possible causes are listed, available memory, swap space, or huge pages, and on a machine with two gigabytes free the third one is the answer.

The number in the hint is worth checking against the arithmetic above. The request is 157286400 bytes, which is not the 150 MB this cluster normally maps but exactly 75 pages of 2 MB, because asking for huge pages rounds the request up to a whole number of them. The fatal message and `shared_memory_size_in_huge_pages` are two views of one number.

```console runnable
$ pg_ctl -D kr -l kr.log -o "-p 5460 -k /home/learner/lab/kr-lab" start > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ psql -h /home/learner/lab/kr-lab -p 5460 -tAq -c "select current_setting('huge_pages') || ' gives ' || current_setting('huge_pages_status')" postgres
try gives off
```

And with the default of `try` the server starts, which is the whole point of `try`: it attempts the huge page mapping, and on failure it falls back to ordinary pages and says nothing at all in the log. The only way to find out which happened is `huge_pages_status`, which reads `off` here while `huge_pages` reads `try`. On a tuned machine where somebody reserved a pool and the pool later got used by something else, that pair is how you discover that a server you believe is on huge pages is not.

## When the kernel has to choose a victim

Overcommit has a consequence. If allocations never fail, then a machine that runs out of memory has to take it back from somebody, and the kernel's out of memory killer picks a process by score. The postmaster is the worst possible choice, because killing it takes every backend with it, and the packaging knows that.

```console runnable
$ MP=$(pgrep -u postgres -f 'bin/postgres -D' | head -1)
```

```console runnable
$ cat /proc/$MP/oom_score_adj
-900
```

The packaged postmaster carries an `oom_score_adj` of -900, which is an offset applied to its score on a scale where -1000 means never choose this process. Its children do not.

```console runnable
$ pgrep -P $MP | while read C; do cat /proc/$C/oom_score_adj; done | sort -u
0
```

```console runnable
$ psql -tAq -c "select pg_read_file('/proc/self/oom_score_adj')"
0
```

Every child reads 0, and so does the backend serving a connection, which can read its own value because a superuser can read any file on the server with `pg_read_file`. That asymmetry is deliberate, and it is the correct design: under memory pressure the kernel should kill a backend, which costs one connection and leaves the server up to clean up after it, rather than the postmaster, which costs the whole cluster and a crash recovery. The server arranges it with an environment variable that names a file to write and a value to write into it, and each child does the writing for itself after the fork.

```console runnable
$ grep -n oom_score_adj /usr/bin/pg_ctlcluster
127:        $ENV{PG_OOM_ADJUST_FILE} = "/proc/self/oom_score_adj" unless (exists $ENV{PG_OOM_ADJUST_FILE});
474:        if (-w '/proc/self/oom_score_adj') {
475:	    open F, '>/proc/self/oom_score_adj';
```

```console runnable
$ sed -n '474,476p' /usr/bin/pg_ctlcluster
        if (-w '/proc/self/oom_score_adj') {
	    open F, '>/proc/self/oom_score_adj';
	    print F "-900\n";
```

Three lines of Perl in the wrapper from the lesson on the distribution wrappers. The first sets the environment variable that makes children reset themselves, and the other two write -900 into the postmaster's own file. This is also why an unpackaged cluster is not protected.

```console runnable
$ cat /proc/$(head -1 kr/postmaster.pid)/oom_score_adj
0
```

Our own cluster, started with `pg_ctl` from a shell, reads 0. The kernel will treat its postmaster as an ordinary process, which for a cluster you started by hand in a lab is correct, and for a production server you started by hand is a quiet mistake.

## Descriptors, and two ways to run out

A server opens a file for every relation it touches and keeps it open, because reopening a file for every page read would be absurd. There are three limits on that, and they are not the same limit.

```console runnable
$ ulimit -n
1048576
```

```console runnable
$ ulimit -Hn
1048576
```

```console runnable
$ cat /proc/sys/fs/file-max /proc/sys/fs/nr_open
201432
1048576
```

The shell's own limit, soft and hard, is 1048576 descriptors. `fs.nr_open` is the ceiling a process may raise its soft limit to, and `fs.file-max` is the number of open files the whole machine allows, which at 201432 is smaller than one process's limit, a combination that is normal and slightly absurd. The limit that matters is the one the postmaster inherits, because children inherit it from there.

```console runnable
$ P=$(head -1 kr/postmaster.pid)
```

```console runnable
$ ls /proc/$P/fd | wc -l
10
```

```console runnable
$ ls -l /proc/$P/fd | awk 'NR > 1 { print $9, $10, $11 }' | sed -E 's#/home/learner/lab/kr-lab#<dir>#; s/pipe:\[[0-9]+\]/pipe/; s#socket:\[[0-9]+\]#socket#'
0 -> /dev/null
1 -> <dir>/kr.log
2 -> <dir>/kr.log
3 -> anon_inode:[signalfd]
4 -> pipe
5 -> pipe
6 -> socket
7 -> socket
8 -> socket
9 -> anon_inode:[eventpoll]
```

Ten descriptors, and the list is worth reading once. Zero is `/dev/null`, one and two are both the log file, which is what the `-l` flag of `pg_ctl` does. Three is a `signalfd`, which is how the postmaster waits for signals and connections in one place. Four and five are a pipe, the self pipe that wakes it up. Six, seven and eight are the three listening sockets, two for the loopback address in both protocols and one for the Unix socket. Nine is the epoll instance that waits on all of them. That is the entire file descriptor usage of a postmaster: it opens no data files at all, because it never reads any.

```console runnable
$ grep -E 'open files|stack size|core file' /proc/$P/limits
Max stack size            8388608              unlimited            bytes     
Max core file size        0                    unlimited            bytes     
Max open files            1048576              1048576              files     
```

The limits it passed down: 8 MB of stack, no core dumps, and the full million descriptors. The backends are where descriptors get used.

```console runnable
$ psql -h /home/learner/lab/kr-lab -p 5460 -tAq -c "create temp table fd0 as select count(*) n from pg_ls_dir('/proc/self/fd')" -c "select count(*) from t" -c "select (select count(*) from pg_ls_dir('/proc/self/fd')) > (select n from fd0) as grew" -c "select count(*) from pg_class" -c "select (select count(*) from pg_ls_dir('/proc/self/fd')) - (select n from fd0) >= 5 as grew_more" postgres
300000
t
419
t
```

Three answers and two of them are `t`. A fresh backend holds a dozen or so descriptors, reading a table adds at least one, and counting the rows of `pg_class` adds five or more, because the catalogue is a set of tables and indexes and each one is a file. The absolute numbers move between connections, which is why they are compared here rather than printed: the first backend after a startup opens far more than the tenth, because it writes the relation cache init file that later backends read.

The ceiling on that growth is a setting, and it has a floor of its own.

```console runnable
$ pg_ctl -D kr -m fast stop > /dev/null
```

```console runnable
$ echo "max_files_per_process = 48" >> kr/postgresql.conf
```

```console runnable
$ pg_ctl -D kr -l kr.log -o "-p 5460 -k /home/learner/lab/kr-lab" start > /dev/null 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ sed -E 's/^[0-9-]+ [0-9:.]+ UTC \[[0-9]+\] /<when> [NNN] /' kr.log | tail -2
<when> [NNN] LOG:  48 is outside the valid range for parameter "max_files_per_process" (64 .. 2147483647)
<when> [NNN] FATAL:  configuration file "/home/learner/lab/kr-lab/kr/postgresql.conf" contains errors
```

A value of 48 is refused with the valid range in the message, and the server will not start at all, because a bad value in `postgresql.conf` is a configuration error rather than a clamp. Sixty four is the lowest it accepts. That is the first way to run out of descriptors: ask for a limit the server considers unworkable.

```console runnable
$ sed -i '/^max_files_per_process/d' kr/postgresql.conf
```

The second way is more interesting, because nothing in `postgresql.conf` is wrong at all.

```console runnable
$ sh -c 'ulimit -n 20; exec pg_ctl -D kr -l kr-small.log -o "-p 5460 -k /home/learner/lab/kr-lab" start' > /dev/null 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ sed -E 's/^[0-9-]+ [0-9:.]+ UTC \[[0-9]+\] /<when> [NNN] /' kr-small.log
<when> [NNN] FATAL:  insufficient file descriptors available to start server process
<when> [NNN] DETAIL:  System allows 16, server needs at least 58, 4 files are already open.
<when> [NNN] LOG:  database system is shut down
```

Started from a shell whose descriptor limit is 20, the server refuses before it opens anything, and the detail line is one of the most informative in the whole log: the system allows 16, the server needs at least 58, and 4 files are already open. The 16 is the limit minus what `pg_ctl` already had open, and the 58 is a floor below which the server knows it cannot function. A service manager that sets a low `LimitNOFILE`, or a container with a small `nofile` limit, produces exactly this.

```console runnable
$ sh -c 'ulimit -n 64; exec pg_ctl -D kr -l kr.log -o "-p 5460 -k /home/learner/lab/kr-lab" start' > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ psql -h /home/learner/lab/kr-lab -p 5460 -tAq -c "show max_files_per_process" postgres
1000
```

With 64 descriptors it starts, and here is the trap: `max_files_per_process` still reads 1000. The setting is a request, not a promise. At startup the server probes how many descriptors it can actually open and silently uses the smaller of the two, so on a machine with a tight limit the configured value tells you nothing about what the server is really working with. The rule is that `max_files_per_process` is a cap you impose and the operating system limit is a cap imposed on you, and the server takes the lower.

```console runnable
$ pg_ctl -D kr -l kr.log -o "-p 5460 -k /home/learner/lab/kr-lab" restart > /dev/null 2>&1; echo "exit $?"
exit 0
```

One more limit comes from the same family.

```console runnable
$ ulimit -s
8192
```

```console runnable
$ psql -h /home/learner/lab/kr-lab -p 5460 -tAq -c "show max_stack_depth" -c "set max_stack_depth = '100MB'" postgres; echo "exit $?"
2MB
ERROR:  invalid value for parameter "max_stack_depth": 102400
DETAIL:  "max_stack_depth" must not exceed 7680kB.
HINT:  Increase the platform's stack depth limit via "ulimit -s" or local equivalent.
exit 1
```

The shell's stack limit is 8192 kB, and the server will not let `max_stack_depth` exceed 7680 kB, which is that limit less a 512 kB safety margin. The setting exists because recursion in SQL, in a recursive query or a nest of functions, is recursion in C, and a stack overflow in a backend is a crash rather than an error. Postgres checks the depth it has used against this number and raises an ordinary error instead, so the margin is what turns a segmentation fault into a message. The hint names `ulimit -s`, which is the only way to make the number bigger.
## The 64 megabytes nobody mentions

Dynamic shared memory is the second kind. The main segment is fixed at startup, but a parallel query needs a block of memory that the leader and its workers can all write to, for the duration of that one query, and `dynamic_shared_memory_type` of `posix` means those blocks are files in `/dev/shm`. The module on [[parallel-query-and-jit]] is about what they are used for. This is about what happens when there is no room for them.

```console runnable
$ df -h /dev/shm | tail -1
shm              64M  2.1M   62M   4% /dev/shm
```

Sixty four megabytes, of which 2.1 are in use. Filling it needs no database at all.

```console runnable
$ fallocate -l 70M /dev/shm/kr-fill; echo "exit $?"
fallocate: fallocate failed: No space left on device
exit 1
```

```console runnable
$ fallocate -l 60M /dev/shm/kr-fill; echo "exit $?"
exit 0
```

```console runnable
$ df -h /dev/shm | tail -1
shm              64M   63M  2.0M  97% /dev/shm
```

A request for 70 MB on a 64 MB filesystem is refused outright, with the message any full filesystem gives. Sixty megabytes is accepted, `tmpfs` being memory that looks like a filesystem, and now there are two megabytes free. A parallel query in that state is where the error comes from.

```console runnable
$ psql -h /home/learner/lab/kr-lab -p 5460 -q -c "set min_parallel_table_scan_size = 0" -c "set parallel_setup_cost = 0" -c "set work_mem = '64MB'" -c "select count(*) from t a join t b using (i)" postgres > kr-q.txt 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ sed -E 's#/PostgreSQL\.[0-9]+#/PostgreSQL.NNNNNNNN#' kr-q.txt
ERROR:  could not resize shared memory segment "/PostgreSQL.NNNNNNNN" to 4206592 bytes: No space left on device
```

That message is the single most common Postgres error in container deployments, and now it is explainable. The segment named in it is a `/dev/shm` file, the four megabytes it wanted to grow to is the hash table the parallel workers were building, and the no space left is `tmpfs` being full rather than a disk being full. A query that worked on a laptop and fails in a container, with a message about shared memory that mentions no setting you have ever set, is this.

Two things fix it. The obvious one is a bigger `/dev/shm`, which for a container is a flag on the runtime and not a database setting at all. The other is a setting, and it is the one that looked pointless in the matrix earlier.

```console runnable
$ pg_ctl -D kr -l kr.log -o "-p 5460 -k /home/learner/lab/kr-lab -c min_dynamic_shared_memory=64MB" restart > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ psql -h /home/learner/lab/kr-lab -p 5460 -tAq -c "select current_setting('min_dynamic_shared_memory') || ' inside ' || current_setting('shared_memory_size')" postgres
64MB inside 214MB
```

```console runnable
$ psql -h /home/learner/lab/kr-lab -p 5460 -tAq -c "set min_parallel_table_scan_size = 0" -c "set parallel_setup_cost = 0" -c "set work_mem = '64MB'" -c "select count(*) from t a join t b using (i)" postgres; echo "exit $?"
300000
exit 0
```

`min_dynamic_shared_memory` of 64 MB makes the server reserve that much inside its main shared memory, which is why `shared_memory_size` went from 150 MB to 214 MB, and dynamic segments are taken from that reservation first and only fall back to `/dev/shm` when it is exhausted. With two megabytes left in `/dev/shm` and a 64 MB reservation in the main segment, the same query that just failed returns 300000.

```console runnable
$ ls -l /dev/shm | awk 'NR > 1 { print $3, $5 }' | sort | uniq -c
      1 learner 29776
      1 learner 62914560
      1 postgres 1048576
      1 postgres 29776
```

The listing proves it twice over. The learner's 60 MB filler file is still there, and the cluster's 1 MB statistics segment has disappeared from `/dev/shm`, because it now lives in the reservation too. Only the control segment of 29776 bytes remains outside.

```console runnable
$ rm -f /dev/shm/kr-fill
```

```console runnable
$ df -h /dev/shm | tail -1
shm              64M  1.1M   63M   2% /dev/shm
```

## Back to System V, for one restart

The other `shared_memory_type` is the old one, and it is worth seeing once because every piece of advice written before 2012 assumes it.

```console runnable
$ pg_ctl -D kr -l kr.log -o "-p 5460 -k /home/learner/lab/kr-lab -c shared_memory_type=sysv" restart > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ ipcs -m | awk 'NR > 3 && NF > 2 { print $3, $4, $5 }'
postgres 600 56
learner 600 157040640
```

```console runnable
$ P=$(head -1 kr/postmaster.pid)
```

```console runnable
$ awk '/rw-s/ { N = $6 } /^Size:/ && length(N) > 0 { print $2, $3, N; N = "" }' /proc/$P/smaps | sed -E 's/PostgreSQL\.[0-9]+/PostgreSQL.NNNNNNNN/; s/SYSV[0-9a-f]+/SYSVNNNNNNNN/'
153360 kB /SYSVNNNNNNNN
32 kB /dev/shm/PostgreSQL.NNNNNNNN
```

```console runnable
$ psql -h /home/learner/lab/kr-lab -p 5460 -tAq -c "select current_setting('shared_memory_type') || ' and huge pages ' || current_setting('huge_pages_status')" postgres
sysv and huge pages off
```

With `shared_memory_type = sysv` the 56 byte registration becomes the real thing: `ipcs` now reports 157040640 bytes against the same key, and the big mapping in `/proc` is `/SYSV` followed by that key instead of `/dev/zero`. Nothing else changes, the server behaves identically, and `huge_pages_status` still reads `off`. The two reasons to know this setting exist are that the System V limits in the first section would suddenly apply, and that huge pages for a System V segment are controlled by `vm.hugetlb_shm_group` rather than by the pool alone.

```console runnable
$ pg_ctl -D kr -l kr.log -o "-p 5460 -k /home/learner/lab/kr-lab" restart > /dev/null 2>&1; echo "exit $?"
exit 0
```

## The same questions in MySQL

MySQL answers almost none of these questions, and the reason is architectural rather than a matter of taste.

```console runnable
$ MY=$(pgrep -x mysqld | head -1)
```

```console runnable
$ grep -E 'open files|locked memory' /proc/$MY/limits
Max open files            8161                 8161                 files     
Max locked memory         unlimited            unlimited            bytes     
```

```console runnable
$ grep -E '^RssShmem' /proc/$MY/status
RssShmem:	       0 kB
```

Eight thousand one hundred and sixty one open files, soft and hard, which is not the shell's limit and not a kernel default. The server computed what it wanted from its own settings and raised its own limit to it at startup, which a program may do up to the hard limit, and then reported the result as a variable.

`RssShmem` of zero kB is the sentence this whole section turns on. The MySQL server has no shared memory, because MySQL is one process with a thread per connection while Postgres is a process per connection. A buffer pool that every thread can reach is just ordinary memory in one address space, so there is no segment, no `ipcs` row, no `/dev/shm` file and no semaphore arithmetic.

```console runnable
$ cat /proc/$MY/oom_score_adj
0
```

Nothing protects it from the out of memory killer either, which for a single process is a different kind of risk: there is no backend to sacrifice.

```console runnable
$ mysql -e "select @@innodb_buffer_pool_size, @@innodb_buffer_pool_chunk_size, @@innodb_buffer_pool_instances, @@innodb_page_size\G"
*************************** 1. row ***************************
      @@innodb_buffer_pool_size: 67108864
@@innodb_buffer_pool_chunk_size: 67108864
 @@innodb_buffer_pool_instances: 1
             @@innodb_page_size: 16384
```

```console runnable
$ mysql -e "select @@open_files_limit, @@table_open_cache, @@table_definition_cache, @@max_connections, @@thread_stack\G"
*************************** 1. row ***************************
      @@open_files_limit: 8161
      @@table_open_cache: 4000
@@table_definition_cache: 2000
       @@max_connections: 151
          @@thread_stack: 1048576
```

```console runnable
$ mysql -e "select @@large_pages, @@innodb_use_native_aio, @@innodb_flush_method, @@innodb_dedicated_server\G"
*************************** 1. row ***************************
            @@large_pages: 0
  @@innodb_use_native_aio: 1
    @@innodb_flush_method: O_DIRECT
@@innodb_dedicated_server: 0
```

The buffer pool is 64 MB in one chunk and one instance, with 16 kB pages, which the status counter confirms.

```console runnable
$ mysql -e "show status like 'Open_files'"
Variable_name	Value
Open_files	14
```

```console runnable
$ mysql -e "show status like 'Innodb_buffer_pool_pages_total'"
Variable_name	Value
Innodb_buffer_pool_pages_total	4096
```

Four thousand and ninety six pages of 16 kB is the 64 MB pool, and fourteen open files is the whole server, because InnoDB keeps one file per table and this instance has very few. `open_files_limit` and `table_open_cache` are the pair to reason about: the cache of open tables is what consumes descriptors, and the limit was derived from it. `table_definition_cache` is the same idea for table metadata. `thread_stack` of 1 MB per connection is the counterpart of `max_stack_depth`, except that it is a real stack allocation per thread rather than a limit on recursion depth.

`large_pages` is the huge page setting under another name, and it is off. `innodb_dedicated_server` is a switch that would size the buffer pool and the redo log from the machine's memory automatically, which is the feature Postgres deliberately does not have. `innodb_flush_method` of `O_DIRECT` means the buffer pool bypasses the kernel's page cache, which matters here because it is the reason a MySQL server's memory figure is more honest than a Postgres one: Postgres relies on the page cache as a second layer of cache, so its real memory use includes a share of the machine's cache that no tool attributes to it.

```console runnable
$ ipcs -m | awk '$3 == "mysql" { S = S + 1 } END { print S + 0, "shared memory segments owned by mysql" }'
0 shared memory segments owned by mysql
```

## And in SQLite

SQLite has no server, so most of this lesson has nothing to bite on. It has exactly one piece of shared memory, and it is a file.

```console runnable
$ cd sq
```

```console runnable
$ sqlite3 w.db "pragma journal_mode = wal; create table t(a); insert into t values (1), (2);"
wal
```

```console runnable
$ ls -l | awk 'NR > 1 { print $1, $5, $9 }'
-rw-r--r-- 8192 w.db
```

A database in write ahead log mode, two rows, and after the connection closes the directory holds one file of 8192 bytes. Open a connection and look again from inside it.

```console runnable
$ sqlite3 w.db "create temp table x as select * from t;" ".shell ls"
w.db
w.db-shm
w.db-wal
```

```console runnable
$ sqlite3 w.db "create temp table x as select * from t;" ".shell stat -c '%n is %s bytes' w.db w.db-wal w.db-shm"
w.db is 8192 bytes
w.db-wal is 0 bytes
w.db-shm is 32768 bytes
```

Three files. The `-wal` file is the log, zero bytes here because nothing has been written since the last checkpoint. The `-shm` file of 32768 bytes is SQLite's shared memory: an index of the WAL that every connection maps, so that readers can find the latest version of a page without scanning the log. It is a real file, created on the first connection and deleted when the last one closes, which is why the first listing showed only the database.

```console runnable
$ ls
w.db
```

That file is also the reason WAL mode does not work on a network filesystem. Two processes on different machines cannot share memory through a file that each of them maps locally, and SQLite says so in its documentation rather than corrupting your database. There is one way to have WAL without it.

```console runnable
$ sqlite3 w.db ".output /dev/null" "pragma locking_mode = exclusive; create temp table x as select * from t;" ".output stdout" ".shell ls"
w.db
w.db-wal
```

With `locking_mode = exclusive` the connection takes the database for itself and no `-shm` file is created at all, because nothing else is ever going to join. That is the mode for a single writer on a filesystem that cannot share memory.

The rest of SQLite's resource story is per connection and lives in the process's own heap.

```console runnable
$ sqlite3 w.db "pragma page_size; pragma cache_size; pragma mmap_size; pragma soft_heap_limit; pragma hard_heap_limit;"
4096
-2000
0
0
0
```

```console runnable
$ sqlite3 w.db "pragma mmap_size = 268435456; select count(*) from t; pragma mmap_size;"
268435456
2
268435456
```

```console runnable
$ sqlite3 :memory: "select * from pragma_compile_options where compile_options like '%MMAP%' or compile_options like '%CACHE%'"
DEFAULT_CACHE_SIZE=-2000
DEFAULT_MMAP_SIZE=0
DEFAULT_PCACHE_INITSZ=20
MAX_MMAP_SIZE=0x7fff0000
```

A page is 4096 bytes and the cache is 2000, which is negative, and that is not a mistake: a negative `cache_size` is kibibytes rather than pages, so the default cache is 2000 KiB per connection and does not change meaning when the page size does. `mmap_size` of zero means the database file is read with ordinary reads, and setting it maps the file into the process instead, read only, up to the compiled in `MAX_MMAP_SIZE` of 0x7fff0000, which is just under 2 GB. The two heap limits of zero mean no limit, and they are the only way to tell SQLite that it may not allocate more than a given amount of memory.

```console runnable
$ cd ..
```

```console runnable
$ pg_lsclusters
Ver Cluster Port Status Owner    Data directory              Log file
18  main    5432 online postgres /var/lib/postgresql/18/main /var/log/postgresql/postgresql-18-main.log
```

The packaged cluster is where it started, which is the one thing every section of this lesson was careful about: the cluster being experimented on was always the other one.
## What to remember

Nine settings describe a cluster's demand on the kernel, and four of them have a context of internal because the server computes them, `shared_memory_size`, `shared_memory_size_in_huge_pages`, `num_os_semaphores` and `huge_pages_status`.

`postgres -C` reads a setting out of a stopped cluster's data directory, which is the only way to ask these questions of a server that will not start.

The same command refuses a computed setting while the cluster is running, with the lock file error, because computing it means going through most of a startup.

Every process that could ever exist takes one semaphore, so the connection limit, the autovacuum slots, the background workers and the WAL senders each add one per slot, while prepared transactions add none.

Shared memory grows with `shared_buffers` and `wal_buffers` byte for byte, with about 7 MB per hundred connections, and with 4 MB for doubling the lock table or for a hundred prepared transactions.

The 56 bytes that `ipcs` shows for a Postgres cluster are an interlock, not the shared memory, and the key is the inode number of the data directory.

The real shared memory is a mapping of `/dev/zero` and shows up in `/proc/<pid>/smaps` rather than in any System V tool, which is what `shared_memory_type = mmap` means.

Postgres on Linux takes unnamed POSIX semaphores, so `ipcs -s` is empty however many semaphores the server is using and the four numbers in `kernel.sem` do not apply.

A huge page is 2 MB instead of 4 kB, and the reason to want them is the size of the page tables rather than the pages, which is why the saving grows with `shared_buffers`.

`huge_pages = try` falls back to ordinary pages in silence, so `huge_pages_status` is the only way to find out whether a server that asked for them got them.

`huge_pages = on` on a machine with no pool gives a fatal error about mapping anonymous shared memory whose first line never mentions huge pages, and whose byte count is the request rounded up to a whole number of huge pages.

Under an overcommit policy of 0 or 1 an allocation never fails, so the kernel takes memory back later by killing a process, which is why the packaged postmaster carries an `oom_score_adj` of -900 and its children carry 0.

That asymmetry is the right one: losing a backend costs one connection, and losing the postmaster costs the cluster and a recovery.

A cluster started by hand gets no score adjustment at all, because the -900 is three lines of Perl in `pg_ctlcluster` rather than anything the server does for itself.

A postmaster holds about ten descriptors and opens no data files, so descriptor pressure is a property of backends, each of which keeps a file open per relation it has touched.

`max_files_per_process` has a floor of 64 and a value below it stops the server with a configuration error rather than being clamped.

The setting is a request, not a promise: the server probes what the operating system will allow and uses the smaller number, so the configured value can be ten times what the server is really working with.

A descriptor limit too small to start with gives a fatal error that names three numbers, what the system allows, what the server needs at a minimum, and how many files were already open.

`max_stack_depth` may not exceed the shell's stack limit less a safety margin, and the margin is what turns a stack overflow into an error message.

Dynamic shared memory is the second kind, taken per parallel query, and `dynamic_shared_memory_type = posix` means it comes from `/dev/shm`, which in a container is 64 MB by default and on a host is half of memory.

A full `/dev/shm` produces an error about resizing a shared memory segment with no space left on the device, which is a `tmpfs` being full rather than a disk.

`min_dynamic_shared_memory` reserves space for those segments inside the main shared memory, which both avoids `/dev/shm` and shows up as a larger `shared_memory_size`.

MySQL has no shared memory at all, because it is one process with a thread per connection, so its buffer pool is ordinary private memory and none of the System V arithmetic applies to it.

MySQL raises its own descriptor limit at startup from its own settings and reports the result in `open_files_limit`, where Postgres accepts whatever it inherits.

SQLite's only shared memory is the `-shm` file beside a database in write ahead log mode, which every connection maps, which is created by the first connection and deleted by the last, and which is the reason that mode does not work on a network filesystem.

A negative `cache_size` in SQLite is kibibytes rather than pages, so the default cache of 2000 does not change meaning when the page size does.

```quiz
id: kr-q1
question: Which three of a cluster's resource settings cannot be set, only read?
options:
  - text: shared_memory_size, shared_memory_size_in_huge_pages and num_os_semaphores, whose context is internal because the server computes them from the others.
    correct: true
  - text: shared_buffers, wal_buffers and max_connections, because they can only be changed by a restart.
    why: Those three are ordinary settings with a context of postmaster. A restart is needed to change them, but they are set in the configuration file like anything else.
  - text: huge_pages, huge_page_size and min_dynamic_shared_memory, because the kernel owns them.
    why: All three are settable. The computed one in that family is huge_pages_status, which reports what the server actually got.
  - text: shmmax, shmall and shmmni, because they belong to the kernel rather than to Postgres.
    why: Those are kernel parameters and not Postgres settings at all, so they do not appear in pg_settings in any context.
explain: A context of internal means the value was determined by the server rather than configured, and these three exist so that nobody has to do the shared memory and semaphore arithmetic by hand.
```

```quiz
id: kr-q2
question: A server will not start and you want to know how much shared memory it is asking for. The cluster is stopped. What works?
options:
  - text: postgres -C shared_memory_size -D <datadir>, which computes the value from the data directory without a server.
    correct: true
  - text: A query against pg_settings, since the value is in the catalogue.
    why: Any query needs a running server to answer it, and the server is exactly what will not start.
  - text: pg_controldata, which reads the control file without connecting.
    why: pg_controldata reports what was decided at initdb and at the last checkpoint. The shared memory size is computed from settings and is not in the control file.
  - text: pg_conftool, which reads settings out of the configuration file.
    why: That tool prints what is written in the file. The shared memory size is not written anywhere; it is the result of adding up many settings.
explain: The capital C flag of the server binary is the only way to read a computed setting from a cluster that is not running, and it is the reading you want precisely when the server is refusing to start.
```

```quiz
id: kr-q3
question: ipcs -m shows a Postgres cluster owning a shared memory segment of 56 bytes. Where is the rest?
options:
  - text: In a mapping of /dev/zero that only /proc shows, because the default shared_memory_type is mmap and the 56 bytes are an interlock.
    correct: true
  - text: In /dev/shm, which is where shared_memory_type of posix puts it.
    why: /dev/shm holds the dynamic shared memory segments, the control segment and the statistics. The main segment is an anonymous mapping, and there is no posix value for shared_memory_type.
  - text: Spread across several System V segments that ipcs did not show because they belong to the backends.
    why: There is one System V segment per cluster and the backends inherit the mapping rather than making their own. The 56 bytes is the whole System V usage.
  - text: In the page cache, since shared_buffers is only a cache of the data files.
    why: shared_buffers is a real allocation made at startup, whatever the page cache is doing with the same files.
explain: The tiny segment exists so that a second postmaster can detect the first one through a key derived from the data directory's inode, and the actual shared memory is a shared mapping of /dev/zero that no System V tool can see.
```

```quiz
id: kr-q4
question: huge_pages is left at its default of try on a machine whose huge page pool is empty. What happens?
options:
  - text: The server starts on ordinary pages, logs nothing about it, and huge_pages_status reads off.
    correct: true
  - text: The server refuses to start, because try means attempt and fail.
    why: That is what on does. try exists precisely so that a configuration can ask for huge pages without becoming machine specific.
  - text: The server starts and reserves huge pages for later, growing the pool as it needs them.
    why: Nothing in Postgres can grow the pool. The pool is vm.nr_hugepages and only root can change it.
  - text: The server starts and logs a warning naming the number of pages it wanted.
    why: The fallback is completely silent, which is the trap. The number it wanted is available from shared_memory_size_in_huge_pages, but nothing puts it in the log.
explain: try is the default and it never fails, so the only way to know whether a server is on huge pages is huge_pages_status, which reports what happened rather than what was asked for.
```

```quiz
id: kr-q5
question: A start fails with a fatal error saying it could not map anonymous shared memory and could not allocate memory, on a machine with gigabytes free. What is the most likely cause?
options:
  - text: huge_pages is set to on and the huge page pool is too small, which the hint mentions as the third of its three causes.
    correct: true
  - text: shared_buffers is larger than the machine's memory, and the arithmetic in the hint says so.
    why: The hint prints the request size, which would make that obvious. On a machine with gigabytes free the request in this case fit easily.
  - text: Another cluster already holds the shared memory and the kernel refused a second segment.
    why: Clusters do not share a segment, and a collision on the System V key gives a different message about a lock file and another postmaster.
  - text: The overcommit policy is 2 and the commit limit was reached.
    why: That is a real cause of this message, and it is the second of the hint's three, but it needs a machine with little free memory or a strict policy, neither of which is the case here.
explain: One message covers three causes, available memory, swap space and huge pages, and the hint lists all three in that order, so the way to read it is to rule out the first two and look at huge_pages_status.
```

```quiz
id: kr-q6
question: Why does the packaged postmaster carry an oom_score_adj of -900 while every one of its children carries 0?
options:
  - text: So that memory pressure costs one connection rather than the whole cluster, since killing a backend leaves the postmaster to clean up after it.
    correct: true
  - text: Because children are short lived and the kernel ignores the score for processes younger than the postmaster.
    why: The score has nothing to do with age. The difference is deliberate and is set by the server after each fork.
  - text: Because the postmaster allocates the shared memory and would be charged for all of it otherwise.
    why: Shared memory is accounted to every process that maps it, and the score adjustment is an offset chosen by the administrator, not a correction for accounting.
  - text: Because a value below zero may only be set once per process tree, so the children could not inherit it.
    why: A privileged process can lower the value as often as it likes, and the children are reset deliberately rather than being unable to inherit it.
explain: The postmaster is the one process whose death takes everything with it, so the packaging protects it and the server resets each child, which makes a backend the kernel's natural victim.
```

```quiz
id: kr-q7
question: show max_files_per_process reports 1000 on a server started from a shell whose descriptor limit was 64. How many files can a backend keep open?
options:
  - text: Far fewer than 1000, because the server probes what the operating system allows at startup and uses the smaller of the two numbers.
    correct: true
  - text: A thousand, because the setting is what the server enforces and the shell's limit applied only to the shell.
    why: The limit is inherited across fork and exec, so it applies to the postmaster and to every backend it starts.
  - text: Sixty four, exactly, because the two limits are the same thing under different names.
    why: The server reserves some of them for its own use and leaves a margin, so the usable number is smaller than the inherited limit.
  - text: A thousand, because the server raised its own limit at startup to cover the setting.
    why: That is what MySQL does. Postgres accepts the limit it inherited and works within it.
explain: The setting is a cap you impose and the inherited limit is a cap imposed on you, and the server silently takes the lower, which is why the configured value can be no guide at all to what is really available.
```

```quiz
id: kr-q8
question: A parallel query fails with an error about resizing a shared memory segment and no space left on the device, while the data disk is nearly empty. What is full?
options:
  - text: /dev/shm, the tmpfs that dynamic_shared_memory_type of posix takes its per-query segments from, which in a container is 64 MB by default.
    correct: true
  - text: The main shared memory segment, which cannot grow after startup.
    why: Dynamic segments are not taken from the main segment unless min_dynamic_shared_memory reserves space there, and running out of that reservation falls back to /dev/shm rather than failing.
  - text: The temporary tablespace, since a parallel hash join spills to disk.
    why: A spill to disk gives an error about temporary files or a temp_file_limit, and names a path on the data disk.
  - text: The kernel's limit on the number of shared memory segments.
    why: Hitting shmmni gives a different error about creating a segment, and it applies to System V segments rather than to files in /dev/shm.
explain: The message is about a tmpfs mount being full, so the two fixes are a bigger /dev/shm, which is a container flag, or min_dynamic_shared_memory, which moves the space into the main segment.
```

```quiz
id: kr-q9
question: Which statement about the other two engines is true?
options:
  - text: MySQL has no shared memory segment at all, because it is one process with a thread per connection, while SQLite's only shared memory is the -shm file beside a database in write ahead log mode.
    correct: true
  - text: MySQL registers its buffer pool as a System V segment, which is why ipcs shows a row for it.
    why: ipcs shows no row for mysqld, and the process reports zero shared resident memory. A buffer pool inside one address space needs no segment.
  - text: SQLite uses no shared memory in any mode, since it has no server process.
    why: Write ahead log mode has a real shared memory file, the -shm index of the log, which every connection maps and which is why that mode fails on a network filesystem.
  - text: Both engines expose a computed count of the semaphores they need, as Postgres does.
    why: Neither does. MySQL needs none of that arithmetic and SQLite has no processes to synchronise beyond file locks and the -shm file.
explain: The architecture decides the question, since separate processes need shared memory and semaphores, one process with threads needs neither, and a library needs shared memory only for the one structure two processes must agree on.
```

## Tasks

```task
id: kr-ask
title: "Asking a cluster what it will want"
goal: |
  Make a cluster of your own in the folder and ask it the three computed questions, before and after it is running. Write four files.

  1. `size.txt` -- one line with three fields, the shared memory size in megabytes, the same size in huge pages, and the number of semaphores, read from the stopped cluster in that order.
  2. `grow.txt` -- one line with two fields, the shared memory size with a buffer setting of 256MB and a connection limit of 200 together, and the semaphore count with that connection limit alone.
  3. `running.txt` -- one line with two fields, the exit code of asking the running cluster for its shared memory size, and the value of the buffer setting read the same way, which does work.
  4. `live.txt` -- one line with two fields, the shared memory size and the huge page status as the running server reports them.
folder: /home/learner/lab/kr-lab/ask
setup: |
  mkdir -p /home/learner/lab/kr-lab/ask
  rm -f /home/learner/lab/kr-lab/ask/size.txt /home/learner/lab/kr-lab/ask/grow.txt /home/learner/lab/kr-lab/ask/running.txt /home/learner/lab/kr-lab/ask/live.txt /home/learner/lab/kr-lab/ask/a.log
hints:
  - 'The capital C flag of the server binary reads one setting at a time out of a data directory, so three readings are three commands and paste can join them onto one line.'
  - 'Settings passed with the small c flag are applied before the value is computed, which is how a question about a different configuration is asked without editing any file.'
  - 'The same command refuses while the cluster is running, so capture its exit code in the branch of an or and let the second reading print normally.'
  - 'The running server answers the first through current_setting, and huge_pages_status is a setting like any other.'
checks:
  - name: three readings from a stopped cluster
    run: cd /home/learner/lab/kr-lab/ask && test -s size.txt && cat size.txt
    expect: |
      150 75 174
  - name: what two settings cost
    run: cd /home/learner/lab/kr-lab/ask && test -s grow.txt && cat grow.txt
    expect: |
      294 274
  - name: the refusal, and the reading that works
    run: cd /home/learner/lab/kr-lab/ask && test -s running.txt && cat running.txt
    expect: |
      1 16384
  - name: the same two facts from the server
    run: cd /home/learner/lab/kr-lab/ask && test -s live.txt && cat live.txt
    expect: |
      150MB off
solution: |
  cd /home/learner/lab/kr-lab/ask
  rm -f size.txt grow.txt running.txt live.txt a.log
  if [ -f a/postmaster.pid ]; then pg_ctl -D a -m immediate stop > /dev/null; fi
  rm -rf a
  initdb -D a -U learner --locale=C --encoding=UTF8 > /dev/null
  for V in shared_memory_size shared_memory_size_in_huge_pages num_os_semaphores; do postgres -C $V -D a; done | paste -sd' ' > size.txt
  { postgres -C shared_memory_size -D a -c shared_buffers=256MB -c max_connections=200; postgres -C num_os_semaphores -D a -c max_connections=200; } | paste -sd' ' > grow.txt
  pg_ctl -D a -l a.log -o "-p 5461 -k /home/learner/lab/kr-lab/ask" start > /dev/null
  postgres -C shared_memory_size -D a > /dev/null 2>&1 || printf '%s ' "$?" > running.txt
  postgres -C shared_buffers -D a >> running.txt
  psql -h /home/learner/lab/kr-lab/ask -p 5461 -tAq -c "select current_setting('shared_memory_size') || ' ' || current_setting('huge_pages_status')" postgres > live.txt
  pg_ctl -D a -m fast stop > /dev/null
```

```task
id: kr-fds
title: "Two ways to run out of descriptors"
goal: |
  Make a second cluster of your own in the folder and find the two limits that stop it. Write four files.

  1. `small.txt` -- one line with two fields, the exit code of a start under a descriptor limit of 20, and the number of descriptors the log says the server needs at a minimum.
  2. `range.txt` -- one line with the lower end of the valid range the log prints when the file setting is 48.
  3. `post.txt` -- one line with two fields, how many descriptors the running postmaster holds, and the open file limit from its own limits file.
  4. `depth.txt` -- one line with two fields, the shell's stack limit in kilobytes, and the number of kilobytes the server says a stack depth of 100MB must not exceed.
folder: /home/learner/lab/kr-lab/fds
setup: |
  mkdir -p /home/learner/lab/kr-lab/fds
  rm -f /home/learner/lab/kr-lab/fds/small.txt /home/learner/lab/kr-lab/fds/range.txt /home/learner/lab/kr-lab/fds/post.txt /home/learner/lab/kr-lab/fds/depth.txt /home/learner/lab/kr-lab/fds/small.log /home/learner/lab/kr-lab/fds/b.log
hints:
  - 'A descriptor limit is lowered for one command by setting it in a subshell before the control program runs, and the limit is inherited across the fork.'
  - 'The detail line names three numbers, so grep for the phrase about needing at least and take the field after it.'
  - 'A value below the floor is refused by the configuration reader rather than clamped, and the message carries both ends of the range in brackets.'
  - 'The postmaster pid is the first line of its pid file, and both the descriptors it holds and its limits are under the directory for that pid in the process filesystem.'
checks:
  - name: too few to start
    run: cd /home/learner/lab/kr-lab/fds && test -s small.txt && cat small.txt
    expect: |
      1 58
  - name: the floor of the setting
    run: cd /home/learner/lab/kr-lab/fds && test -s range.txt && cat range.txt
    expect: |
      64
  - name: what the postmaster itself holds
    run: cd /home/learner/lab/kr-lab/fds && test -s post.txt && cat post.txt
    expect: |
      10 1048576
  - name: the stack and its margin
    run: cd /home/learner/lab/kr-lab/fds && test -s depth.txt && cat depth.txt
    expect: |
      8192 7680
solution: |
  cd /home/learner/lab/kr-lab/fds
  rm -f small.txt range.txt post.txt depth.txt small.log b.log
  if [ -f b/postmaster.pid ]; then pg_ctl -D b -m immediate stop > /dev/null; fi
  rm -rf b
  initdb -D b -U learner --locale=C --encoding=UTF8 > /dev/null
  sh -c 'ulimit -n 20; exec pg_ctl -D b -l small.log -o "-p 5462 -k /home/learner/lab/kr-lab/fds" start' > /dev/null 2>&1 || printf '%s ' "$?" > small.txt
  grep -o 'needs at least [0-9]*' small.log | tail -1 | awk '{print $4}' >> small.txt
  echo "max_files_per_process = 48" >> b/postgresql.conf
  pg_ctl -D b -l b.log -o "-p 5462 -k /home/learner/lab/kr-lab/fds" start > /dev/null 2>&1 || true
  awk -F'[()]' '/outside the valid range/ {print $2}' b.log | tail -1 | awk '{print $1}' > range.txt
  sed -i '/^max_files_per_process/d' b/postgresql.conf
  pg_ctl -D b -l b.log -o "-p 5462 -k /home/learner/lab/kr-lab/fds" start > /dev/null
  P=$(head -1 b/postmaster.pid)
  echo "$(ls /proc/$P/fd | wc -l) $(awk '/Max open files/ {print $4}' /proc/$P/limits)" > post.txt
  echo "$(ulimit -s) $(psql -h /home/learner/lab/kr-lab/fds -p 5462 -tAq -c "set max_stack_depth = '100MB'" postgres 2>&1 | awk -F'exceed ' '/must not exceed/ {print $2}' | tr -d 'kB.')" > depth.txt
  pg_ctl -D b -m fast stop > /dev/null
```

```task
id: kr-mem
title: "Where the shared memory actually is"
goal: |
  Make a third cluster of your own in the folder and look at its shared memory from three sides. Write four files.

  1. `mmap.txt` -- one line with two fields, how many shared mappings the running postmaster has, and the size in kilobytes of the largest of them.
  2. `sysv.txt` -- one line with two fields, the owner and the byte count of the System V segment whose key is this cluster's data directory inode, after a restart with the System V shared memory type.
  3. `huge.txt` -- one line with two fields, the exit code of a start that insists on huge pages, and the byte count the hint in the log names as the current request.
  4. `dsm.txt` -- one line with two fields, the shared memory size in megabytes with the default settings, and the same size with 64MB reserved for dynamic shared memory.
folder: /home/learner/lab/kr-lab/mem
setup: |
  mkdir -p /home/learner/lab/kr-lab/mem
  rm -f /home/learner/lab/kr-lab/mem/mmap.txt /home/learner/lab/kr-lab/mem/sysv.txt /home/learner/lab/kr-lab/mem/huge.txt /home/learner/lab/kr-lab/mem/dsm.txt /home/learner/lab/kr-lab/mem/c.log
hints:
  - 'A shared mapping is the one with an s in the fourth position of the permission field in the detailed mapping file, and the size follows on its own line underneath.'
  - 'The key is the inode number of the data directory printed as eight hexadecimal digits behind a prefix, which stat and printf produce between them.'
  - 'The default shared memory type is mmap, so the System V reading needs a restart with that setting given on the command line.'
  - 'The start that insists will fail, so take its exit code from the branch of an or and read the byte count out of the hint with grep.'
checks:
  - name: three mappings, one of them large
    run: cd /home/learner/lab/kr-lab/mem && test -s mmap.txt && cat mmap.txt
    expect: |
      3 153360
  - name: the same memory as a System V segment
    run: cd /home/learner/lab/kr-lab/mem && test -s sysv.txt && cat sysv.txt
    expect: |
      learner 157040640
  - name: insisting on huge pages
    run: cd /home/learner/lab/kr-lab/mem && test -s huge.txt && cat huge.txt
    expect: |
      1 157286400
  - name: reserving space for parallel queries
    run: cd /home/learner/lab/kr-lab/mem && test -s dsm.txt && cat dsm.txt
    expect: |
      150 214
solution: |
  cd /home/learner/lab/kr-lab/mem
  rm -f mmap.txt sysv.txt huge.txt dsm.txt c.log
  if [ -f c/postmaster.pid ]; then pg_ctl -D c -m immediate stop > /dev/null; fi
  rm -rf c
  initdb -D c -U learner --locale=C --encoding=UTF8 > /dev/null
  pg_ctl -D c -l c.log -o "-p 5463 -k /home/learner/lab/kr-lab/mem" start > /dev/null
  P=$(head -1 c/postmaster.pid)
  awk '/rw-s/ { N = 1 } /^Size:/ && N == 1 { C = C + 1; if ($2 > M) M = $2; N = 0 } END { print C, M }' /proc/$P/smaps > mmap.txt
  pg_ctl -D c -l c.log -o "-p 5463 -k /home/learner/lab/kr-lab/mem -c shared_memory_type=sysv" restart > /dev/null 2>&1
  ipcs -m | awk -v K="$(printf '0x%08x' $(stat -c %i c))" '$1 == K { print $3, $5 }' > sysv.txt
  pg_ctl -D c -m fast stop > /dev/null
  pg_ctl -D c -l c.log -o "-p 5463 -k /home/learner/lab/kr-lab/mem -c huge_pages=on" start > /dev/null 2>&1 || printf '%s ' "$?" > huge.txt
  grep -o 'currently [0-9]* bytes' c.log | tail -1 | awk '{print $2}' >> huge.txt
  { postgres -C shared_memory_size -D c; postgres -C shared_memory_size -D c -c min_dynamic_shared_memory=64MB; } | paste -sd' ' > dsm.txt
```
