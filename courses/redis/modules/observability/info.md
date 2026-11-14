---
id: info
title: INFO, section by section
summary: "INFO is the server's own report: hundreds of fields in sections. Go through them with a server under a little load: server and clients, memory, persistence, stats, replication, CPU, errors, keyspace, and the per-command and latency statistics. Learn the fields to watch and the ones that point at trouble."
minutes: 40
objectives:
  - Ask INFO for one section, the default sections, or everything
  - Read the fields that matter in each section, and what an alarming value looks like
  - Turn counters into rates by sampling them twice
sources:
  - title: "INFO"
    url: https://redis.io/docs/latest/commands/info/
---

## Sections

Start a server, put a little data and traffic on it, and list the sections:

```console runnable
$ rlab stop

$ rlab server 6400
server 6400

$ redis-cli -p 6400 DEBUG POPULATE 10000 item 100
OK

$ for i in $(seq 1 200); do echo "GET item:$i"; done | redis-cli -p 6400 > /dev/null

$ redis-cli -p 6400 GET nosuchkey; redis-cli -p 6400 INCR item:1
(nil)
(error) ERR value is not an integer or out of range

$ redis-cli -p 6400 INFO | grep '^#'
# Server
# Clients
# Memory
# Persistence
# Threads
# Stats
# Replication
# CPU
# Hotkeys
# Modules
# Errorstats
# Cluster
# Keyspace
# Keysizes

$ redis-cli -p 6400 INFO everything | grep '^#' | paste -sd ' '
# Server # Clients # Memory # Persistence # Threads # Stats # Replication # CPU # Hotkeys # Modules # Commandstats # Errorstats # Latencystats # Cluster # Keyspace # Keysizes # search_version # search_indexes # search_runtime_configurations
```

`INFO` alone gives the default sections. `INFO everything` adds `commandstats`, `latencystats` and the modules' own sections, here the query engine's `search_*` ones, and `INFO <section>` gives one. Recent versions added sections: `Threads` for the I/O threads, `Hotkeys` for the `HOTKEYS` command of a later lesson, and `Keysizes`, histograms of key sizes by type. Every field is `name:value`, and the lines end in `\r\n`, so strip the `\r` before comparing values in a script. `DEBUG POPULATE` made 10000 keys of 100 bytes, for the numbers to have something to count.

## Server and clients

```console runnable
$ redis-cli -p 6400 INFO server | grep -E '^(redis_version|redis_mode|process_id|tcp_port|uptime_in_seconds|executable|config_file|io_threads_active)'
redis_version:8.10.3
redis_mode:standalone
process_id:8722
tcp_port:6400
uptime_in_seconds:0
executable:/usr/bin/redis-server
config_file:
io_threads_active:0

$ redis-cli -p 6400 INFO clients | grep -E '^(connected_clients|blocked_clients|maxclients|client_recent_max_input_buffer|client_recent_max_output_buffer|pubsub_clients|watching_clients)'
connected_clients:1
maxclients:10000
client_recent_max_input_buffer:0
client_recent_max_output_buffer:0
blocked_clients:0
pubsub_clients:0
watching_clients:0
```

- `uptime_in_seconds` shows a restart you didn't plan, and `process_id` changes with it.
- `connected_clients` close to `maxclients` means new clients will be refused. A steady climb means an application leaks connections.
- `blocked_clients` counts clients in `BLPOP` and the like; `client_recent_max_output_buffer` large means a client reads its replies slowly, which the [[pub-sub]] module showed for subscribers.

## Memory

```console runnable
$ redis-cli -p 6400 INFO memory | grep -E '^(used_memory_human|used_memory_rss_human|used_memory_peak_human|used_memory_dataset_perc|maxmemory_human|maxmemory_policy|mem_fragmentation_ratio|mem_clients_normal|allocator_frag_ratio)'
used_memory_human:3.00M
used_memory_rss_human:28.11M
used_memory_peak_human:3.00M
used_memory_dataset_perc:69.91%
maxmemory_human:0B
maxmemory_policy:noeviction
allocator_frag_ratio:1.04
mem_fragmentation_ratio:9.54
mem_clients_normal:0
mem_clients_normal_shared:0
mem_clients_normal_unshared:0
```

- `used_memory` is what the allocator gave Redis; `used_memory_rss` what the operating system sees the process use.
- `mem_fragmentation_ratio`, RSS over used memory, above 1.5 means memory is lost to fragmentation, and below 1 that the server is swapping. On a small server like this one, the ratio is high just because the process's fixed overhead dominates.
- `used_memory_peak` is the high-water mark; `used_memory_dataset_perc` the share that's data.

The [[memory]] module read these fields, and `MEMORY STATS` and `MEMORY DOCTOR` in depth.

## Persistence

```console runnable
$ redis-cli -p 6400 INFO persistence | grep -E '^(loading|rdb_changes_since_last_save|rdb_bgsave_in_progress|rdb_last_bgsave_status|rdb_last_save_time|aof_enabled|aof_last_write_status|current_fork_perc)'
loading:0
current_fork_perc:0.00
rdb_changes_since_last_save:0
rdb_bgsave_in_progress:0
rdb_last_save_time:1794619531
rdb_last_bgsave_status:ok
aof_enabled:0
aof_last_write_status:ok
```

`rdb_last_bgsave_status` and `aof_last_write_status` must say `ok`: `err` means the last save failed, and with `stop-writes-on-bgsave-error` on, the server is refusing writes. `rdb_changes_since_last_save` counts the writes a crash would lose without AOF. `loading:1` means the server is still loading its data after a start.

## Stats

```console runnable
$ redis-cli -p 6400 INFO stats | grep -E '^(total_connections_received|total_commands_processed|instantaneous_ops_per_sec|rejected_connections|expired_keys|evicted_keys|keyspace_hits|keyspace_misses|total_error_replies|total_net_input_bytes|latest_fork_usec)'
total_connections_received:11
total_commands_processed:217
instantaneous_ops_per_sec:0
total_net_input_bytes:5586
rejected_connections:0
expired_keys:0
expired_keys_active:0
evicted_keys:0
keyspace_hits:200
keyspace_misses:1
latest_fork_usec:0
total_error_replies:1
```

- `instantaneous_ops_per_sec` is the rate over the last few seconds.
- `keyspace_hits` and `keyspace_misses` give a cache's hit rate: hits over hits plus misses.
- `evicted_keys` growing means the server is full; `rejected_connections` that `maxclients` was reached.
- `latest_fork_usec` is how long the last fork blocked the server: hundreds of milliseconds on a big server is a latency spike for every client.

The counters only grow, so a rate is two readings and a subtraction:

```console runnable
$ a=$(redis-cli -p 6400 INFO stats | tr -d '\r' | sed -n 's/^total_commands_processed://p'); for i in $(seq 1 500); do echo PING; done | redis-cli -p 6400 > /dev/null; b=$(redis-cli -p 6400 INFO stats | tr -d '\r' | sed -n 's/^total_commands_processed://p'); echo "$((b - a)) commands"
501 commands
```

500 `PING`s, plus the first `INFO` itself. Monitoring tools sample every few seconds and plot the differences.

## Replication, CPU and errors

```console runnable
$ redis-cli -p 6400 INFO replication | head -4
# Replication
role:master
connected_slaves:0
master_failover_state:no-failover

$ redis-cli -p 6400 INFO cpu | grep -E '^used_cpu_(sys|user):'
used_cpu_sys:0.007401
used_cpu_user:0.014802

$ redis-cli -p 6400 INFO errorstats
# Errorstats
errorstat_ERR:count=1
```

- `replication`, which the [[replication]] module read field by field, gives the role, the replicas and their lag.
- `used_cpu_sys` and `used_cpu_user` are seconds of CPU since the start: sample them like the counters. A server near one full core per second is at its limit, since commands run on one thread.
- `errorstats` counts error replies by their first word: here one `ERR`, from the `INCR` on a value that isn't a number. A rising `NOAUTH`, `WRONGPASS` or `NOPERM` count points at clients with the wrong credentials, and `OOM` at a full server.

## Keyspace and commands

```console runnable
$ redis-cli -p 6400 INFO keyspace
# Keyspace
db0:keys=10000,expires=0,avg_ttl=0,subexpiry=0

$ redis-cli -p 6400 INFO commandstats | grep -E '^cmdstat_(get|incr|debug)'
cmdstat_get:calls=201,usec=90,usec_per_call=0.45,rejected_calls=0,failed_calls=0
cmdstat_debug:calls=1,usec=4203,usec_per_call=4203.00,rejected_calls=0,failed_calls=0
cmdstat_incr:calls=1,usec=3,usec_per_call=3.00,rejected_calls=0,failed_calls=1

$ redis-cli -p 6400 INFO latencystats | grep -E '^latency_percentiles_usec_(get|incr):'
latency_percentiles_usec_get:p50=0.001,p99=2.007,p99.9=5.023
latency_percentiles_usec_incr:p50=3.007,p99=3.007,p99.9=3.007
```

- `keyspace` gives each database's keys, keys with a TTL, and their average TTL.
- `commandstats` gives, for each command, its calls, total and average microseconds, and how many calls were refused before running (`rejected_calls`, such as a wrong number of arguments) or failed while running (`failed_calls`, such as the `INCR`).
- `latencystats` gives each command's latency percentiles, the 50th, 99th and 99.9th by default, from the histograms the next lesson reads with `LATENCY HISTOGRAM`.

`CONFIG RESETSTAT`, from the [[configuration]] module, zeroes `stats`, `commandstats`, `errorstats` and `latencystats`, but not the keyspace or the memory.

```console runnable
$ rlab stop
```

```quiz
id: in-everything
question: "Which INFO call includes commandstats and latencystats?"
options:
  - "INFO"
  - text: "INFO everything, or INFO commandstats and INFO latencystats by name"
    correct: true
  - "INFO default"
  - "INFO server"
explain: "INFO alone gives the default sections."
```

```quiz
id: in-frag
question: "mem_fragmentation_ratio is 0.7 on a big server. What does it suggest?"
options:
  - "Healthy"
  - text: "RSS is below used memory: part of the server is swapped out"
    correct: true
  - "Too much fragmentation"
  - "maxmemory is too low"
explain: "Above 1.5 on a big server means memory lost to fragmentation."
```

```quiz
id: in-bgsave-err
question: "rdb_last_bgsave_status is err. What may clients see?"
options:
  - "Nothing"
  - text: "Writes refused, if stop-writes-on-bgsave-error is on"
    correct: true
  - "Slower reads"
  - "Lost keys"
explain: "Check the log for why the save failed."
```

```quiz
id: in-hitrate
question: "How do you compute a cache's hit rate from INFO?"
options:
  - text: "keyspace_hits / (keyspace_hits + keyspace_misses)"
    correct: true
  - "expired_keys / total_commands_processed"
  - "used_memory / maxmemory"
  - "instantaneous_ops_per_sec / 100"
explain: "Sample twice and use the differences for a recent rate."
```

```quiz
id: in-rate
question: "total_commands_processed only grows. How do you get commands per second?"
options:
  - "Divide by uptime"
  - text: "Read it twice, a known time apart, and divide the difference by the time"
    correct: true
  - "It is already per second"
  - "Use CONFIG RESETSTAT each second"
explain: "Dividing by uptime gives the average since the start, which hides spikes."
```

```quiz
id: in-errorstats
question: "errorstats shows errorstat_NOPERM growing. What's wrong?"
options:
  - "The server is out of memory"
  - text: "Clients are running commands or touching keys their ACL user may not"
    correct: true
  - "The disk is full"
  - "Replication broke"
explain: "The ACL log says which user and what."
```

```quiz
id: in-fork
question: "latest_fork_usec is 400000. What did clients feel?"
options:
  - "Nothing: forks run in the background"
  - text: "The server stopped for 0.4 s while it forked"
    correct: true
  - "Slower writes for an hour"
  - "Lost keys"
explain: "The fork itself blocks; the save after it runs in the child."
```

```task
id: in-hits
title: A cache's hit rate
goal: |
  A server runs on 6400, and some reads hit and some missed. Write its hit rate, as a whole percentage with no % sign (for example `75`), into `~/hitrate.txt`.
setup: |
  rlab stop > /dev/null 2>&1
  rlab server 6400 > /dev/null
  for i in 1 2 3; do redis-cli -p 6400 SET k$i v > /dev/null; done
  for i in 1 2 3 1 2 3; do redis-cli -p 6400 GET k$i > /dev/null; done
  for i in 7 8; do redis-cli -p 6400 GET k$i > /dev/null; done
  rm -f /home/learner/hitrate.txt
hints:
  - "`INFO stats` has `keyspace_hits` and `keyspace_misses`."
checks:
  - name: the file holds the rate
    run: tr -d ' %\n' < ~/hitrate.txt
    expect: "75"
solution: |
  h=$(redis-cli -p 6400 INFO stats | tr -d '\r' | sed -n 's/^keyspace_hits://p'); m=$(redis-cli -p 6400 INFO stats | tr -d '\r' | sed -n 's/^keyspace_misses://p'); echo $((h * 100 / (h + m))) > ~/hitrate.txt
```
