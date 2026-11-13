---
id: info-and-config-get
title: INFO and CONFIG GET
summary: "The two commands that tell you what a server is doing and how it is set up. Read INFO's sections, ask for several at once, parse its fields in a script, and read the keyspace line. Then query settings with CONFIG GET's patterns."
minutes: 35
objectives:
  - Name INFO's sections, and ask for one, several, the default set or everything
  - Read INFO's format and parse one field in a script
  - Read the keyspace section's `keys`, `expires` and `avg_ttl`
  - Query settings with `CONFIG GET` by name, by several names and by glob pattern
  - Say which INFO fields change on their own and must not be compared in a check
sources:
  - title: "INFO"
    url: https://redis.io/docs/latest/commands/info/
  - title: "CONFIG GET"
    url: https://redis.io/docs/latest/commands/config-get/
---

## INFO's sections

`INFO` returns text: sections headed by `# Name`, and under each one `field:value` lines. With no argument it prints the default sections:

```console runnable
$ redis-cli INFO | grep '^#'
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
```

The sections, and what each holds:

- **Server**: version, mode, OS, process, port, uptime, configuration file.
- **Clients**: connected and blocked clients, input and output buffers.
- **Memory**: used memory, peak, RSS, fragmentation, `maxmemory` and the policy.
- **Persistence**: snapshot and AOF state, the last save, a running fork.
- **Stats**: commands processed, connections, keyspace hits and misses, evictions, expirations.
- **Replication**: the role, the replicas, the replication offset.
- **Threads**: the I/O threads, when they are on.
- **CPU**: system and user CPU used by the main process and its children.
- **Hotkeys**: hot-key tracking, which `HOTKEYS` turns on (8.6).
- **Modules**: the loaded modules.
- **Errorstats**: how many times each error was returned.
- **Cluster**: whether cluster mode is on.
- **Keyspace**: keys per database.
- **Keysizes**: histograms of key sizes per type, added in 8.0.

`INFO` takes one or more section names, and three special ones: `default` (what no argument prints), `all` (everything except the modules' own sections), and `everything` (all of it, modules included). `commandstats` and `latencystats` are not in the default set:

```console runnable
$ redis-cli INFO keyspace clients
# Clients
connected_clients:1
cluster_connections:0
maxclients:10000
client_recent_max_input_buffer:0
client_recent_max_output_buffer:0
blocked_clients:0
tracking_clients:0
pubsub_clients:0
watching_clients:0
clients_in_timeout_table:0
active_clients:3
total_watched_keys:0
total_blocking_keys:0
total_blocking_keys_on_nokey:0

# Keyspace
db0:keys=3207,expires=0,avg_ttl=0,subexpiry=0

$ redis-cli INFO everything | grep '^#'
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
# Commandstats
# Errorstats
# Latencystats
# Cluster
# Keyspace
# Keysizes
# search_version
# search_indexes
# search_runtime_configurations
```

`everything` adds `Commandstats`, `Latencystats` and the modules' own sections such as `search_*` and `timeseries_*`. Asking for several sections in one call, as above, works since 7.0.

## Reading a field in a script

INFO's lines end with `\r\n`, a carriage return and a newline, which matters the moment you compare a value in a shell:

```console runnable
$ redis-cli INFO server | grep '^tcp_port' | od -c | head -2
0000000   t   c   p   _   p   o   r   t   :   6   3   7   9  \r  \n
0000017

$ redis-cli INFO server | grep '^tcp_port' | cut -d: -f2 | tr -d '\r'
6379
```

The `\r` before `\n` would make `[ "$port" = 6379 ]` fail, which `tr -d '\r'` fixes. The other trap is a field that changes on its own: `uptime_in_seconds`, `used_memory`, `instantaneous_ops_per_sec` and `run_id` differ from one call to the next or from one start to the next. Read them; never compare them with a fixed value.

## The keyspace line

```console runnable
$ redis-cli INFO keyspace
# Keyspace
db0:keys=3207,expires=0,avg_ttl=0,subexpiry=0
```

One line per database that has keys: `db0` holds 3207 keys, `expires=0` of them have a time to live, `avg_ttl=0` is the average remaining TTL in milliseconds of a sample, and `subexpiry=0` counts hashes with fields that expire. Give a key a TTL and watch the line change:

```console runnable
$ redis-cli SET session:demo x EX 600
OK

$ redis-cli INFO keyspace
# Keyspace
db0:keys=3208,expires=1,avg_ttl=0,subexpiry=0
```

Now `keys=3208` and `expires=1`. `avg_ttl` is still `0`: the server updates it from the keys it samples as it expires keys in the background, so a key set a moment ago is not in it yet. Ask again a few seconds later and it shows a figure near 600000, the TTL in milliseconds.

## Stats worth knowing now

```console runnable
$ redis-cli GET product:1 > /dev/null

$ redis-cli GET no-such-key
(nil)

$ redis-cli INFO stats | grep -E '^(total_commands_processed|keyspace_hits|keyspace_misses|expired_keys|evicted_keys):'
total_commands_processed:19
expired_keys:0
evicted_keys:0
keyspace_hits:2547
keyspace_misses:1
```

`keyspace_hits` and `keyspace_misses` count reads that found a key and reads that did not; their ratio is a cache's hit rate. `expired_keys` and `evicted_keys` count keys removed by TTL and by the memory limit. The numbers depend on everything that ran since the server started, so they are yours to read, not to compare.

## CONFIG GET

`CONFIG GET` reads settings from the running server. It takes one or more names, and each can be a glob pattern:

```console runnable
$ redis-cli CONFIG GET maxmemory
1) "maxmemory"
2) "0"

$ redis-cli CONFIG GET maxmemory maxmemory-policy
1) "maxmemory"
2) "0"
3) "maxmemory-policy"
4) "noeviction"

$ redis-cli CONFIG GET 'maxmemory*'
 1) "maxmemory"
 2) "0"
 3) "maxmemory-eviction-tenacity"
 4) "10"
 5) "maxmemory-samples"
 6) "5"
 7) "maxmemory-policy"
 8) "noeviction"
 9) "maxmemory-clients"
10) "0"
```

The reply is a list of name, value pairs. `maxmemory*` matched every setting whose name starts with `maxmemory`: the policy, the samples, the limit, the client limit and the eviction tenacity. With two names, the reply came in the server's own order, not the order asked. `CONFIG GET *` returns every setting, which is how to find a setting whose exact name you forgot:

```console runnable
$ redis-cli CONFIG GET '*' | paste - - | grep -i notify
notify-keyspace-events	
```

`paste - -` joins each name with its value on one line: `notify-keyspace-events` is empty, which means no notifications, and a module later turns them on. A pattern needs quotes in the shell, so that the shell does not expand `*` into file names itself.

```mistakes
- **Comparing an INFO value without removing the `\r`.** Every line ends with `\r\n`. `tr -d '\r'`.
- **Checking a value that changes on its own.** Uptime, memory, ops per second and the run id differ every call. Compare invariants, such as the mode or the port.
- **Expecting `INFO` with no argument to show command statistics.** `commandstats` is not in the default set: ask for it, or for `everything`.
- **Leaving a CONFIG GET pattern unquoted.** The shell expands `*` before redis-cli sees it.
- **Reading `avg_ttl` as exact.** It is the average over a sample the server keeps as it expires keys.
```

## Practice

```quiz
id: info-everything
question: Which INFO argument includes the modules' own sections, such as search_*?
options:
  - all
  - default
  - text: everything
    correct: true
  - modules
explain: all prints every server section but leaves out the modules' own; everything includes them.
```

```quiz
id: info-keyspace
question: 'INFO keyspace prints db0:keys=10,expires=4,avg_ttl=9000. What does expires=4 mean?'
options:
  - Four keys expired since the server started
  - text: Four of the ten keys have a time to live set
    correct: true
  - Keys expire every four seconds
  - Four databases are in use
explain: expires counts keys with a TTL now. expired_keys in INFO stats counts keys removed by expiry.
```

```task
id: info-port-script
title: Read a field cleanly
goal: |
  Write the value of `connected_clients` from `INFO clients` to `~/lab/clients.txt`, as a bare number with no carriage return, and also write the value of `maxclients` from `CONFIG GET` to `~/lab/maxclients.txt`.
setup: mkdir -p /home/learner/lab
hints:
  - '`cut -d: -f2` keeps what follows the colon, and `tr -d "\r"` removes the carriage return.'
  - '`redis-cli --raw CONFIG GET maxclients | tail -1` prints the value alone.'
checks:
  - name: clients.txt is a bare number
    run: |
      f=/home/learner/lab/clients.txt
      grep -qE '^[0-9]+$' "$f" && ! grep -q "$(printf '\r')" "$f" && echo number
    expect: number
  - name: maxclients.txt has the server's maxclients
    run: test "$(cat /home/learner/lab/maxclients.txt)" = "$(redis-cli --raw CONFIG GET maxclients | tail -1)" && echo same
    expect: same
solution: |
  redis-cli INFO clients | grep '^connected_clients:' | cut -d: -f2 | tr -d '\r' > ~/lab/clients.txt
  redis-cli --raw CONFIG GET maxclients | tail -1 > ~/lab/maxclients.txt
  cat ~/lab/clients.txt ~/lab/maxclients.txt
```

```task
id: info-ttl-count
title: Keys with a time to live
goal: |
  Give the three keys `cache:a`, `cache:b` and `cache:c` the value `1` each, all with a time to live of 3600 seconds, so that `INFO keyspace` reports `expires=3` for db0.
hints:
  - '`SET key value EX seconds` sets a value with a TTL.'
  - 'Or `MSETEX`, which sets several keys with one TTL since 8.4.'
checks:
  - name: db0 reports three keys with a TTL
    run: redis-cli INFO keyspace | tr -d '\r' | grep -o 'expires=[0-9]*'
    expect: expires=3
  - name: each of the three has a TTL near 3600
    run: for k in cache:a cache:b cache:c; do t=$(redis-cli --raw TTL $k); [ "$t" -gt 3500 ] && [ "$t" -le 3600 ] && echo ok; done
    expect: |
      ok
      ok
      ok
solution: |
  redis-cli SET cache:a 1 EX 3600
  redis-cli SET cache:b 1 EX 3600
  redis-cli SET cache:c 1 EX 3600
  redis-cli INFO keyspace
```
