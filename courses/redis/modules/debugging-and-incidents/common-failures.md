---
id: common-failures
title: Common failures
summary: "Reproduce the failures that wake people up, read what the server says about each, and fix it: a full server answering OOM, a failed snapshot stopping every write with MISCONF, the client limit refusing connections, a restart answering LOADING, and a replica caught in an endless resync loop. Then map an error's first word to its cause, the way the errors reference does."
minutes: 45
objectives:
  - Recognise OOM, MISCONF, max clients and LOADING, find the cause in INFO and the log, and fix each
  - Find a replica stuck in a resync loop, and fix its output buffer limit
  - Read an error's prefix, and know the failures that show no error at all
sources:
  - title: "Errors"
    url: https://redis.io/docs/latest/develop/reference/errors/
  - title: "Troubleshooting Redis"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/troubleshooting/
---

## Error prefixes

Every error from the server starts with an uppercase word, the **prefix**, and a description follows. The prefix says what kind of error it is, so code can check it without parsing the text: `WRONGTYPE`, `NOAUTH`, `MOVED`, `OOM`. `ERR` is the general one, where the description says the rest. Some module errors break the rule: query engine errors start with codes such as `SEARCH_INDEX_NOT_FOUND`, and some have no prefix at all. Client libraries turn the common prefixes into their own exception classes. The errors reference on the docs site lists every error Redis 8.10 can return, and which commands return it. The failures below are the ones with the worst consequences.

## OOM: the server is full

```console runnable
$ rlab stop

$ rlab server 6400
server 6400

$ redis-cli -p 6400 DEBUG POPULATE 50000 item 100
OK

$ redis-cli -p 6400 CONFIG SET maxmemory 2mb
OK

$ redis-cli -p 6400 SET new value
(error) OOM command not allowed when used memory > 'maxmemory'.

$ redis-cli -p 6400 STRLEN item:1
(integer) 100

$ redis-cli -p 6400 DEL item:1
(integer) 1

$ redis-cli -p 6400 INFO memory | grep -E '^(used_memory_human|maxmemory_human|maxmemory_policy):'
used_memory_human:9.08M
maxmemory_human:2.00M
maxmemory_policy:noeviction
```

Under `noeviction`, a server past `maxmemory` refuses commands that may add memory, with `OOM`, and keeps serving reads and deletes. The fixes: raise `maxmemory` if the machine has room, delete or expire data, or choose an eviction policy if the data is a cache, as the [[eviction]] module showed. A full server shows in `INFO errorstats` as a growing `errorstat_OOM`.

## MISCONF: a snapshot failed

A server with snapshots configured refuses writes when its last snapshot failed, so that nobody keeps writing data that won't be saved. Start a server with a save point, and make its folder read-only, as a full or broken disk would:

```console runnable
$ redis-cli -p 6400 SHUTDOWN NOSAVE

$ rm -rf /var/lib/rlab/6400; rlab server 6400 --save '3600 1'
server 6400

$ redis-cli -p 6400 SET a 1
OK

$ chmod 555 /var/lib/rlab/6400

$ redis-cli -p 6400 BGSAVE
Background saving started

$ for i in $(seq 50); do redis-cli -p 6400 INFO persistence | grep -q 'rdb_bgsave_in_progress:0' && break; sleep 0.1; done; redis-cli -p 6400 INFO persistence | grep bgsave_status
rdb_last_bgsave_status:err

$ redis-cli -p 6400 SET b 1
(error) MISCONF Redis is configured to save RDB snapshots, but it's currently unable to persist to disk. Commands that may modify the data set are disabled, because this instance is configured to report errors during writes if RDB snapshotting fails (stop-writes-on-bgsave-error option). Please check the Redis logs for details about the RDB error.

$ redis-cli -p 6400 GET a
"1"

$ grep -E 'Failed opening|saving error' /var/lib/rlab/6400/log | cut -d ' ' -f 5-
01:40:21.328 # Failed opening the temp RDB file temp-21876.rdb (in server root dir /var/lib/rlab/6400) for saving: Permission denied
01:40:21.428 # Background saving error
```

The log names the cause, here `Permission denied` on the temporary RDB file; on a full disk, `No space left on device`. Reads go on. Fix the disk, and the next successful save lifts the block:

```console runnable
$ chmod 755 /var/lib/rlab/6400

$ redis-cli -p 6400 BGSAVE
Background saving started

$ for i in $(seq 50); do redis-cli -p 6400 INFO persistence | grep -q 'rdb_last_bgsave_status:ok' && break; sleep 0.1; done; redis-cli -p 6400 SET b 1
OK
```

`stop-writes-on-bgsave-error no` would keep accepting writes despite failed saves, which only makes sense where losing them is acceptable. With AOF, a failed write to the AOF also stops writes, until the disk works again, and `INFO persistence` shows `aof_last_write_status:err`. A fork that fails, `Can't save in background: fork: Cannot allocate memory`, has the same effect; its fix is `vm.overcommit_memory = 1`, from the [[configuration]] module.

## Too many clients

```console runnable
$ redis-cli -p 6400 CONFIG SET maxclients 2
OK

$ (timeout 3 redis-cli -p 6400 BLPOP q1 0 > /dev/null 2>&1 &); (timeout 3 redis-cli -p 6400 BLPOP q2 0 > /dev/null 2>&1 &); sleep 0.3

$ redis-cli -p 6400 PING
(error) ERR max number of clients reached

$ sleep 3; redis-cli -p 6400 CONFIG SET maxclients 10000
OK

$ redis-cli -p 6400 INFO stats | grep rejected_connections
rejected_connections:1
```

With two clients connected, the third was refused at once with `ERR max number of clients reached`, and `rejected_connections` counted it. In production, the cause is usually a connection leak in an application, or a pool sized too large for the number of application servers. `CLIENT LIST` shows who holds the connections: their addresses, names, ages and idle times.

## LOADING: still starting

A server loads its data from disk before it serves commands, and answers `LOADING` meanwhile. Make a big dataset, save it, and start a server from it, its loading slowed with `key-load-delay`, a setting meant for tests:

```console runnable
$ redis-cli -p 6400 FLUSHALL; redis-cli -p 6400 DEBUG POPULATE 300000 k 100; redis-cli -p 6400 SAVE
OK
OK
OK

$ mkdir -p /var/lib/rlab/6402 && cp /var/lib/rlab/6400/dump.rdb /var/lib/rlab/6402/

$ redis-server --port 6402 --dir /var/lib/rlab/6402 --daemonize yes --pidfile /var/lib/rlab/6402/pid --logfile /var/lib/rlab/6402/log --save '' --key-load-delay 10 --loading-process-events-interval-bytes 1024

$ sleep 0.5; redis-cli -p 6402 GET k:1
(error) LOADING Redis is loading the dataset in memory

$ redis-cli -p 6402 INFO persistence | grep -E '^loading'
loading:1
loading_start_time:1794620425
loading_total_bytes:9977811
loading_rdb_used_mem:50135216
loading_loaded_bytes:162798
loading_loaded_perc:1.63
loading_eta_seconds:1
```

`INFO persistence` shows the progress, and an estimate of the time left. Clients must retry `LOADING` with a delay; health checks should treat it as not ready, not as down. A big dataset takes time to load, which is part of the cost of a restart, and one reason to restart replicas before primaries.

## A replica that never syncs

A full sync sends the replica a snapshot, and buffers the writes made meanwhile in the replica's output buffer. If that buffer passes `client-output-buffer-limit replica`, the primary closes the connection, the replica asks for a full sync again, and the cycle repeats forever. Make it happen: a smaller dataset, a tiny limit, a snapshot slowed to 100 µs per key with the test setting `rdb-key-save-delay`, and a burst of writes:

```console runnable
$ redis-cli -p 6400 FLUSHALL; redis-cli -p 6400 DEBUG POPULATE 20000 k 100
OK
OK

$ redis-cli -p 6400 CONFIG SET client-output-buffer-limit 'replica 1mb 512kb 5' repl-diskless-sync no rdb-key-save-delay 100
OK

$ rlab server 6401
server 6401

$ redis-cli -p 6401 REPLICAOF 127.0.0.1 6400
OK

$ sleep 0.5; for i in $(seq 1 2000); do echo "SET w:$i $(head -c 2000 /dev/zero | tr '\0' x)"; done | redis-cli -p 6400 > /dev/null

$ sleep 3; grep -E 'Starting BGSAVE|Connection with replica' /var/lib/rlab/6400/log | cut -d ' ' -f 5- | head -6
01:40:26.035 * Starting BGSAVE for SYNC with target: disk
01:40:27.010 * Connection with replica 127.0.0.1:6401 lost.
01:40:30.284 * Starting BGSAVE for SYNC with target: disk

$ redis-cli -p 6400 INFO stats | grep -E '^(sync_full|client_output_buffer_limit_disconnections):'
sync_full:2
client_output_buffer_limit_disconnections:1
```

Each sync started a snapshot, the writes filled the buffer, the connection was cut, and the replica started over: `sync_full` counts the full syncs, and `client_output_buffer_limit_disconnections` the cuts. The fix is a buffer big enough for the writes made during a whole sync, or no limit, `0 0 0`:

```console runnable
$ redis-cli -p 6400 CONFIG SET client-output-buffer-limit 'replica 0 0 0' rdb-key-save-delay 0
OK

$ for i in $(seq 150); do redis-cli -p 6401 INFO replication | grep -q 'master_link_status:up' && break; sleep 0.2; done; redis-cli -p 6401 INFO replication | grep master_link_status
master_link_status:up
```

The default limit, `256mb 64mb 60`, suits most servers; a big dataset with heavy writes needs more. The [[replication]] module covered full syncs.

## Failures without an error

Some incidents never produce an error, only slowness, or nothing at all:

- **Slow commands**, which make every client wait: the slow log and the latency monitor, from the [[observability]] module, find them, and the [[performance]] module showed the usual culprits.
- **Swapping**, which turns microseconds into milliseconds: `mem_fragmentation_ratio` below 1, and the operating system's swap counters.
- **A cluster with a slot down**, which answers `CLUSTERDOWN` to everyone by default, as the [[cluster-failures-and-limits]] module showed.
- **A silent data loss** after a failover, when writes acknowledged by a primary hadn't reached its replica. `WAIT` and `min-replicas-to-write`, from the [[replication-guarantees]] module, narrow that window.

```console runnable
$ rlab stop; pkill -f 'port 6402'; rm -rf /var/lib/rlab/6402
```

```quiz
id: cf2-prefix
question: "What does an error's first word tell a program?"
options:
  - text: "The kind of error, such as WRONGTYPE or OOM, so code can check it without parsing the text"
    correct: true
  - "The command that failed"
  - "The server's version"
  - "Nothing: it's always ERR"
explain: "ERR is the general prefix; some module errors use their own codes."
```

```quiz
id: cf2-oom
question: "A server under noeviction is past maxmemory. What still works?"
options:
  - text: "Reads and deletes; commands that may add memory get OOM"
    correct: true
  - "Nothing"
  - "Only writes"
  - "Everything, slowly"
explain: "Raise maxmemory, remove data, or pick an eviction policy for a cache."
```

```quiz
id: cf2-misconf
question: "Writes fail with MISCONF. What happened, and where's the cause?"
options:
  - text: "The last snapshot failed, and stop-writes-on-bgsave-error stops writes; the log says why the save failed"
    correct: true
  - "The config file is broken"
  - "The server is a replica"
  - "maxmemory was reached"
explain: "The next successful save lifts the block."
```

```quiz
id: cf2-misconf-saves
question: "Why does a server with save \"\" never answer MISCONF after a failed BGSAVE?"
options:
  - text: "stop-writes-on-bgsave-error only applies when snapshots are configured with save points"
    correct: true
  - "BGSAVE can't fail"
  - "MISCONF needs AOF"
  - "It does"
explain: "With AOF, a failed AOF write stops writes too."
```

```quiz
id: cf2-maxclients
question: "New clients get ERR max number of clients reached. What should you look at first?"
options:
  - text: "CLIENT LIST, for who holds the connections: a leak or oversized pools"
    correct: true
  - "The slow log"
  - "The RDB file"
  - "maxmemory"
explain: "rejected_connections in INFO stats counts the refusals."
```

```quiz
id: cf2-loading
question: "How should a health check treat LOADING?"
options:
  - text: "As not ready yet: retry after a delay"
    correct: true
  - "As down: restart the server"
  - "As ready"
  - "As a wrong password"
explain: "INFO persistence shows the loading progress and an estimate."
```

```quiz
id: cf2-loop
question: "A replica's log shows full sync after full sync, and the primary's client_output_buffer_limit_disconnections grows. What's wrong?"
options:
  - text: "The writes buffered during each sync pass client-output-buffer-limit replica, so the primary cuts the replica and it starts over"
    correct: true
  - "The replica's disk is full"
  - "The network is down"
  - "The replica has the wrong password"
explain: "Raise the replica limit, or set it to 0 0 0."
```

```task
id: cf2-unblock
title: Writes are refused
goal: |
  A server on 6400 refuses writes with `MISCONF`. Find why in its log, fix the cause without restarting it, and make it accept writes again.
setup: |
  rlab stop > /dev/null 2>&1
  rm -rf /var/lib/rlab/6400
  rlab server 6400 --save '3600 1' > /dev/null
  redis-cli -p 6400 SET a 1 > /dev/null
  chmod 555 /var/lib/rlab/6400
  redis-cli -p 6400 BGSAVE > /dev/null
  i=0; until redis-cli -p 6400 INFO persistence | grep -q 'rdb_last_bgsave_status:err' || [ $i -ge 50 ]; do sleep 0.1; i=$((i+1)); done
hints:
  - "`grep -i saving /var/lib/rlab/6400/log` names the problem: the server can't write in its folder."
  - "Give the folder back its write permission, then `BGSAVE` again."
checks:
  - name: the server accepts writes
    run: redis-cli -p 6400 SET b 2
    expect: OK
    within: 10
solution: |
  chmod 755 /var/lib/rlab/6400
  redis-cli -p 6400 BGSAVE
  i=0; until redis-cli -p 6400 INFO persistence | grep -q 'rdb_last_bgsave_status:ok' || [ $i -ge 50 ]; do sleep 0.1; i=$((i+1)); done
```
