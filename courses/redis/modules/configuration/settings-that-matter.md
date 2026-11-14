---
id: settings-that-matter
title: The settings that matter
summary: "Of the server's hundreds of settings, a dozen decide whether it runs well in production. Go through them on a real server: memory and eviction, persistence, client limits and timeouts, I/O threads and the background tasks, lazy freeing, the slow-command guard, logging and supervision, and the operating system settings the admin guide asks for: overcommit, transparent huge pages, swap and the listen backlog."
minutes: 40
objectives:
  - Set maxmemory with room for forks, buffers and fragmentation, and pick an eviction policy
  - Choose the client limits, timeouts, threads and background settings that fit a workload
  - Check the operating system settings Redis needs, and read the server's startup warnings
sources:
  - title: "Redis administration"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/admin/
  - title: "Redis configuration"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/config/
---

## Memory

Start a server, and look at its memory settings:

```console runnable
$ rlab stop

$ rlab server 6400
server 6400

$ redis-cli -p 6400 CONFIG GET maxmemory
1) "maxmemory"
2) "0"

$ redis-cli -p 6400 CONFIG GET maxmemory-policy
1) "maxmemory-policy"
2) "noeviction"

$ free -m | head -2
               total        used        free      shared  buff/cache   available
Mem:            1972         921         417           8         730        1051
```

`maxmemory 0` means no limit: the server grows until the machine runs out, and then the kernel kills it. Always set it. The [[eviction]] module covered the policies; the rule for the limit is to leave room for what isn't data:

- A snapshot or AOF rewrite forks the server, and every page written during the fork is copied. A write-heavy server can need up to twice its data during a `BGSAVE`.
- Client output buffers, replication buffers and the replication backlog count outside the data.
- Fragmentation: the allocator rarely returns every freed byte.

On a machine that only runs Redis, a `maxmemory` of about half the memory is safe with persistence on, and more without. Choose the policy for the data: `allkeys-lru` or `allkeys-lfu` for a pure cache, `noeviction` when every key must stay and writes should fail instead, `volatile-*` when only keys with a TTL may go.

## Persistence

```console runnable
$ redis-cli -p 6400 CONFIG GET save
1) "save"
2) ""

$ redis-cli -p 6400 CONFIG GET appendonly
1) "appendonly"
2) "no"

$ redis-cli -p 6400 CONFIG GET appendfsync
1) "appendfsync"
2) "everysec"
```

The lab's servers turn persistence off, since they're thrown away. A server whose data matters runs AOF with `appendfsync everysec`, and snapshots for backups; a pure cache can run without either. The [[rdb]], [[aof]] and [[persistence-strategy]] modules weighed the choices.

## Clients

```console runnable
$ redis-cli -p 6400 CONFIG GET maxclients
1) "maxclients"
2) "10000"

$ ulimit -n
1048576

$ redis-cli -p 6400 CONFIG GET timeout
1) "timeout"
2) "0"

$ redis-cli -p 6400 CONFIG GET tcp-keepalive
1) "tcp-keepalive"
2) "300"

$ redis-cli -p 6400 CONFIG GET tcp-backlog
1) "tcp-backlog"
2) "511"
```

- `maxclients`, 10000 by default, caps connections. The server also needs a file descriptor per client, and lowers `maxclients` at startup, with a warning in the log, if the process's open file limit is too low. Here, `ulimit -n` allows over a million.
- `timeout` closes clients idle for that many seconds; 0, the default, never does. Connection pools keep idle connections on purpose, so leave it at 0 unless clients leak connections.
- `tcp-keepalive`, 300 seconds by default, has the kernel probe idle connections, so ones whose client vanished, after a crash or a network cut, are noticed and closed.
- `tcp-backlog`, 511, is the queue of connections waiting to be accepted. The kernel caps it at `net.core.somaxconn`, so raise both on a server that sees bursts of new connections.

## Threads and background work

```console runnable
$ redis-cli -p 6400 CONFIG GET io-threads
1) "io-threads"
2) "1"

$ redis-cli -p 6400 CONFIG GET hz
1) "hz"
2) "10"

$ redis-cli -p 6400 CONFIG GET dynamic-hz
1) "dynamic-hz"
2) "yes"

$ redis-cli -p 6400 CONFIG GET 'lazyfree-*'
 1) "lazyfree-lazy-user-del"
 2) "no"
 3) "lazyfree-lazy-server-del"
 4) "no"
 5) "lazyfree-lazy-user-flush"
 6) "no"
 7) "lazyfree-lazy-eviction"
 8) "no"
 9) "lazyfree-lazy-expire"
10) "no"

$ redis-cli -p 6400 CONFIG GET busy-reply-threshold
1) "busy-reply-threshold"
2) "5000"
```

- `io-threads` moves reading and writing sockets to extra threads; commands still run on one. On a server with many clients and several cores, 4 or more threads can multiply throughput, as the performance module, later in this part, measures. It can only be set at startup.
- `hz`, 10, is how many times a second the server runs its background tasks: expiring keys, closing timed-out clients, rehashing. `dynamic-hz` raises it with the number of clients. Raising `hz` makes expiry and timeouts more precise, at a small CPU cost.
- The `lazyfree-lazy-*` settings make the server free big values in a background thread instead of blocking: on eviction, on expiry, on server-side deletes such as `RENAME` over a key, on `DEL` itself with `lazyfree-lazy-user-del`, and on `FLUSHALL` and `FLUSHDB` with `lazyfree-lazy-user-flush`. With them off, clients can use `UNLINK` and `FLUSHALL ASYNC` themselves.
- `busy-reply-threshold`, 5000 ms, is how long a script or function may run before the server starts answering other clients with `BUSY`, so `SCRIPT KILL` can reach it, as the [[lua-scripting]] module showed.

## Logging and supervision

```console runnable
$ redis-cli -p 6400 CONFIG GET loglevel
1) "loglevel"
2) "notice"

$ redis-cli -p 6400 CONFIG GET supervised
1) "supervised"
2) "no"

$ grep -E '# WARNING|# Server' /var/lib/rlab/6400/log | cut -d ' ' -f 5- | head -5
01:19:25.327 # WARNING: Redis does not require authentication. Redis will accept connections from any local client.
```

`loglevel notice` logs what an operator needs: starts, saves, replication, warnings. `supervised` tells the server it runs under systemd, which it then notifies when it's ready. At startup, the server logs a warning for each problem it finds: here only that it needs no password. Read those lines after every install.

## The operating system

The admin guide asks for a few kernel settings. The lab shares its kernel with other sandboxes, so read them, but don't change them here:

```console runnable
$ cat /proc/sys/vm/overcommit_memory
1

$ cat /sys/kernel/mm/transparent_hugepage/enabled
[always] madvise never

$ cat /proc/sys/net/core/somaxconn
4096

$ redis-cli -p 6400 CONFIG GET disable-thp
1) "disable-thp"
2) "yes"

$ rlab stop
```

- `vm.overcommit_memory = 1` lets the kernel fork a large process without reserving memory for a full copy. With 0, the default on many systems, a `BGSAVE` on a big server can fail with `Can't save in background: fork: Cannot allocate memory`. Set it with `sysctl vm.overcommit_memory=1`, and in `/etc/sysctl.conf` to keep it.
- **Transparent huge pages** make the kernel use 2 MB pages, so a write during a fork copies 2 MB instead of 4 KB, and latency suffers. The machine says `[always]`, but `disable-thp yes`, the default, makes Redis turn them off for its own process.
- **Swap**: a server whose memory is swapped out answers in milliseconds instead of microseconds. Size memory so it never swaps, and keep a little swap only as a cushion.
- `net.core.somaxconn`, 4096 here, caps `tcp-backlog`.

```quiz
id: sm-maxmemory0
question: "What does maxmemory 0 mean, and why change it?"
options:
  - "No memory: the server refuses writes"
  - text: "No limit: the server grows until the kernel kills it, so always set one"
    correct: true
  - "Use half the machine"
  - "Evict everything"
explain: "Leave room for forks, buffers and fragmentation."
```

```quiz
id: sm-fork
question: "Why must maxmemory leave room beyond the data on a server with persistence?"
options:
  - "Keys grow over time"
  - text: "A fork for BGSAVE or an AOF rewrite copies every page written while it runs"
    correct: true
  - "The AOF is kept in memory"
  - "Replicas share memory"
explain: "Client and replication buffers, and fragmentation, also count outside the data."
```

```quiz
id: sm-timeout
question: "Why leave timeout at 0 for applications with connection pools?"
options:
  - "0 means 1 second"
  - text: "Pools keep idle connections on purpose; a timeout would close them under the pool"
    correct: true
  - "timeout only affects replicas"
  - "It saves memory"
explain: "tcp-keepalive still closes connections whose client vanished."
```

```quiz
id: sm-backlog
question: "tcp-backlog is 511, but net.core.somaxconn is 128. What backlog does the server get?"
options:
  - "511"
  - text: "128: the kernel caps it"
    correct: true
  - "639"
  - "None"
explain: "Raise both on a server that sees bursts of new connections."
```

```quiz
id: sm-io-threads
question: "What do io-threads run?"
options:
  - "Commands, in parallel"
  - text: "Reading and writing sockets; commands still run on one thread"
    correct: true
  - "Snapshots"
  - "Lua scripts"
explain: "It can only be set at startup."
```

```quiz
id: sm-lazyfree
question: "What does lazyfree-lazy-user-del yes change?"
options:
  - "DEL is refused"
  - text: "DEL frees big values in a background thread, like UNLINK"
    correct: true
  - "Keys are deleted later"
  - "Eviction stops"
explain: "Other lazyfree settings cover eviction, expiry, server-side deletes and FLUSHALL."
```

```quiz
id: sm-overcommit
question: "With vm.overcommit_memory 0, what can happen to BGSAVE on a big server?"
options:
  - "It gets faster"
  - text: "The fork fails: Can't save in background: fork: Cannot allocate memory"
    correct: true
  - "It writes an empty file"
  - "Nothing"
explain: "Set it to 1, with sysctl, and in /etc/sysctl.conf to keep it."
```

```quiz
id: sm-thp
question: "Why are transparent huge pages bad for Redis, and what does disable-thp do?"
options:
  - text: "A write during a fork copies a 2 MB page instead of 4 KB, hurting latency; disable-thp yes turns them off for the Redis process"
    correct: true
  - "They waste disk"
  - "They break TLS"
  - "disable-thp turns them off for the whole machine"
explain: "It's on by default."
```

```task
id: sm-cache
title: Settings for a cache
goal: |
  A server runs on 6400, to be used as a pure cache. Limit it to 100 MB, make it evict the least recently used keys of any kind when full, and have it free evicted values in the background.
setup: |
  rlab stop > /dev/null 2>&1
  rlab server 6400 > /dev/null
hints:
  - "`maxmemory`, `maxmemory-policy` and `lazyfree-lazy-eviction`."
checks:
  - name: the settings match
    run: "for n in maxmemory maxmemory-policy lazyfree-lazy-eviction; do redis-cli -p 6400 CONFIG GET $n | tail -1; done | paste -sd ' '"
    expect: 104857600 allkeys-lru yes
solution: |
  redis-cli -p 6400 CONFIG SET maxmemory 100mb maxmemory-policy allkeys-lru lazyfree-lazy-eviction yes
```
