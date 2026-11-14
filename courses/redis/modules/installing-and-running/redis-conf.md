---
id: redis-conf
title: redis.conf
summary: "Read the packaged configuration file the way an operator does: its sections, the forty lines that are not comments, the units its sizes take, include files, and the settings that matter on day one. Then change a running server's setting and see why the file and the server can disagree."
minutes: 40
objectives:
  - Find the settings that are in effect in a commented configuration file
  - Read the file's units (`1k`, `1kb`, `1m`, `1mb`, `1gb`) and its quoting rules
  - Name the sections of redis.conf and what each one governs
  - Use `include` to keep local changes in a file of their own
  - Explain why a setting changed with `CONFIG SET` is lost on restart unless the file is rewritten
sources:
  - title: "Redis configuration"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/config/
  - title: "CONFIG GET"
    url: https://redis.io/docs/latest/commands/config-get/
resources:
  - title: "redis.conf for Redis 8.10"
    url: https://raw.githubusercontent.com/redis/redis/8.10.3/redis.conf
    kind: reference
    note: "The self-documented upstream file: every setting, its default and why you would change it."
---

## A self-documenting file

`/etc/redis/redis.conf` is the upstream `redis.conf` with a few paths changed for Debian. Most of its lines are comments, because the file is also Redis's manual for its settings:

```console runnable
$ wc -l /etc/redis/redis.conf
3171 /etc/redis/redis.conf

$ grep -cvE '^\s*(#|$)' /etc/redis/redis.conf
90
```

Out of about 3,200 lines, 90 are settings. The rest explain them. Each setting is one line, `name value`, and a commented-out line such as `# maxmemory <bytes>` shows a setting that is at its default.

## The sections

The file is split into sections, each headed by a banner such as `################### GENERAL ###################`:

```console runnable
$ grep -E '^#{5,} [A-Z]' /etc/redis/redis.conf | sed 's/#//g; s/^ *//; s/ *$//'
INCLUDES
MODULES
NETWORK
TLS/SSL
GENERAL
SNAPSHOTTING
REPLICATION
KEYS TRACKING
SECURITY
CLIENTS
MEMORY MANAGEMENT
LAZY FREEING
THREADED I/O
KERNEL OOM CONTROL
KERNEL transparent hugepage CONTROL
APPEND ONLY MODE
BACKUP / RESTORE
SHUTDOWN
NON-DETERMINISTIC LONG BLOCKING COMMANDS
REDIS CLUSTER
CLUSTER DOCKER/NAT support
SLOW LOG
LATENCY MONITOR
LATENCY TRACKING
EVENT NOTIFICATION
ADVANCED CONFIG
ACTIVE DEFRAGMENTATION
BLOOM FILTERS CONFIG
CUCKOO FILTERS CONFIG
QUERY ENGINE CONFIG
JSON ENGINE CONFIG
TIME SERIES CONFIG
```

The ones this course returns to, in the file's order:

- **INCLUDES** and **MODULES**: other files to read, and modules to load.
- **NETWORK**: `bind`, `port`, `protected-mode`, `timeout`, `tcp-keepalive`.
- **TLS/SSL**: the certificate settings, all off here.
- **GENERAL**: `daemonize`, `supervised`, `pidfile`, `loglevel`, `logfile`, `databases`.
- **SNAPSHOTTING**: `save` points, `dbfilename`, `dir`.
- **REPLICATION**: everything a replica and its primary need.
- **SECURITY**: `requirepass`, `aclfile`, and how to rename commands.
- **CLIENTS** and **MEMORY MANAGEMENT**: `maxclients`, `maxmemory`, the eviction policy.
- **KEYS TRACKING**: client-side caching's memory for the keys it tracks.
- **LAZY FREEING**, **THREADED I/O**, the two **KERNEL** sections (the out-of-memory killer's scores and transparent huge pages), **APPEND ONLY MODE**, **BACKUP / RESTORE** (8.10), **SHUTDOWN**, **REDIS CLUSTER**, **SLOW LOG**, **LATENCY MONITOR**, **EVENT NOTIFICATION**, **ADVANCED CONFIG** and **ACTIVE DEFRAGMENTATION**, each with its own module later.
- The last five sections configure the built-in modules: Bloom and Cuckoo filters, the query engine, JSON and time series.

## The settings in effect

To see what the file actually sets, drop the comments and the blank lines:

```console runnable
$ grep -vE '^\s*(#|$)' /etc/redis/redis.conf | head -24
bind 127.0.0.1 -::1
protected-mode yes
enable-debug-command local
enable-module-command local
port 6379
tcp-backlog 511
timeout 0
tcp-keepalive 300
daemonize no
supervised auto
loglevel notice
logfile /var/log/redis/redis-server.log
databases 16
always-show-logo no
set-proc-title yes
proc-title-template "{title} {listen-addr} {server-mode}"
locale-collate ""
stop-writes-on-bgsave-error yes
rdbcompression yes
rdbchecksum yes
dbfilename dump.rdb
rdb-del-sync-files no
dir /var/lib/redis
replica-serve-stale-data yes
```

Read from the top:

- **`bind 127.0.0.1 -::1`** listens on the loopback addresses only, IPv4 and IPv6. The `-` means "do not fail if this address is not available".
- **`protected-mode yes`** refuses clients from other machines while no password is set, even if `bind` allowed them.
- **`enable-debug-command local`** and **`enable-module-command local`** are this course's two changes: `DEBUG` and `MODULE` are off by default since Redis 7, and the internals lessons need them from this machine.
- **`port 6379`**, **`tcp-backlog 511`**, **`timeout 0`** (never close an idle client), **`tcp-keepalive 300`** (probe idle connections every 300 seconds).
- **`daemonize no`** with **`supervised auto`**: the server stays in the foreground and lets systemd supervise it when systemd started it. The sandbox's start script adds `--daemonize yes` on the command line instead.
- **`loglevel notice`** and **`logfile /var/log/redis/redis-server.log`**.
- **`databases 16`**: numbered databases 0 to 15, which the keyspace module covers.
- **`set-proc-title yes`** and **`proc-title-template`**: what `ps` shows.
- **`dbfilename dump.rdb`** and **`dir /var/lib/redis`**: where the snapshot goes.

The `save` line is missing because it is commented out, which means the default applies: snapshot after 3600 seconds if 1 key changed, 300 seconds if 100 changed, or 60 seconds if 10,000 changed. A setting you do not see in the file is still set, to its default, and the server is the authority on it:

```console runnable
$ redis-cli CONFIG GET save
1) "save"
2) "3600 1 300 100 60 10000"
```

## Units and quoting

Sizes take units, and the file's header defines them:

```console runnable
$ sed -n '/^# Note on units/,/^# units are case/p' /etc/redis/redis.conf
# Note on units: when memory size is needed, it is possible to specify
# it in the usual form of 1k 5GB 4M and so forth:
#
# 1k => 1000 bytes
# 1kb => 1024 bytes
# 1m => 1000000 bytes
# 1mb => 1024*1024 bytes
# 1g => 1000000000 bytes
# 1gb => 1024*1024*1024 bytes
#
# units are case insensitive so 1GB 1Gb 1gB are all the same.
```

`1k` is 1000 bytes and `1kb` is 1024. The same goes for `m`/`mb` and `g`/`gb`. Units are case-insensitive, so `1GB` and `1gb` are the same. Values with spaces go in double quotes, as `proc-title-template` does, and an empty string is `""`.

## Include files

`include /path/file.conf` reads another file at that point. The usual pattern keeps the packaged file untouched and puts local changes in a file of their own, included at the end, so the last value of a setting wins:

```console runnable
$ grep -n '^# include' /etc/redis/redis.conf
42:# include /path/to/local.conf
43:# include /path/to/other.conf
44:# include /path/to/fragments/*.conf
```

The comment in the file warns about the one trap: `CONFIG REWRITE` rewrites the main file only, and a setting that comes from an included file is written into the main file when it is rewritten. Keep local changes in includes and do not use `CONFIG REWRITE`, or use `CONFIG REWRITE` and no includes.

## The file and the server can disagree

The file is read once, at start-up. After that, `CONFIG SET` can change most settings on the running server, and the file knows nothing about it:

```console runnable
$ rlab server 6394
server 6394

$ redis-cli -p 6394 CONFIG GET maxmemory-policy
1) "maxmemory-policy"
2) "noeviction"

$ redis-cli -p 6394 CONFIG SET maxmemory-policy allkeys-lru
OK

$ redis-cli -p 6394 CONFIG GET maxmemory-policy
1) "maxmemory-policy"
2) "allkeys-lru"
```

That server now evicts by LRU, but if it restarted it would read its file and go back to `noeviction`. `CONFIG REWRITE` writes the running settings back into the file the server was started from, which the configuration module covers with `CONFIG SET`'s other rules. On a production server, the habit is to change both or neither: `CONFIG SET` for now, and the file for the next restart.

```mistakes
- **Reading a missing setting as unset.** A commented-out line means the default applies. Ask the server with `CONFIG GET`.
- **Writing `maxmemory 2g` and expecting 2 GiB.** `2g` is 2,000,000,000 bytes; `2gb` is 2,147,483,648.
- **Changing a setting with `CONFIG SET` and forgetting the file.** The next restart reads the file and the change is gone.
- **Combining includes with `CONFIG REWRITE`.** The rewrite copies included settings into the main file, and the include no longer has the last word.
- **Editing the file and expecting the running server to notice.** Redis reads its file at start-up only.
```

## Practice

```quiz
id: conf-units
question: In redis.conf, how many bytes is maxmemory 1gb?
options:
  - 1,000,000,000
  - text: 1,073,741,824
    correct: true
  - 1,048,576
  - It depends on the operating system
explain: A unit ending in b is a power of 1024; 1g without the b would be 10^9.
```

```quiz
id: conf-missing
question: The save line in redis.conf is commented out. What does CONFIG GET save return?
options:
  - An empty string, because snapshots are off
  - text: The default save points, 3600 1 300 100 60 10000
    correct: true
  - An error
  - Whatever the last client set
explain: A commented-out setting is at its default. To turn snapshots off, the file has to say save "".
```

```task
id: conf-effective
title: The settings in effect
goal: |
  Write every line of `/etc/redis/redis.conf` that is a setting, not a comment and not blank, to `~/lab/effective.conf`, in the file's order.
setup: mkdir -p /home/learner/lab
hints:
  - "A comment starts with `#`, maybe after spaces; a blank line has nothing but spaces."
  - "`grep -vE '^\\s*(#|$)'` keeps the other lines."
checks:
  - name: effective.conf has the settings and only them
    run: |
      f=/home/learner/lab/effective.conf
      [ -s "$f" ] && ! grep -qE '^\s*(#|$)' "$f" && [ "$(wc -l < "$f")" = "$(grep -cvE '^\s*(#|$)' /etc/redis/redis.conf)" ] && head -1 "$f"
    expect: bind 127.0.0.1 -::1
solution: |
  grep -vE '^\s*(#|$)' /etc/redis/redis.conf > ~/lab/effective.conf
  head -3 ~/lab/effective.conf
```

```task
id: conf-include
title: Local changes in a file of their own
goal: |
  Start a server on port 6402 from a configuration file `~/lab/r6402/main.conf` that sets `port 6402`, `daemonize yes` and `dir /home/learner/lab/r6402`, and includes `~/lab/r6402/local.conf` as its last line. `local.conf` must set `maxclients 100`. The server must report `maxclients` as 100.
setup: mkdir -p /home/learner/lab/r6402
hints:
  - '`include /home/learner/lab/r6402/local.conf` reads the other file at that point.'
  - 'Write both files with `printf`, then `redis-server ~/lab/r6402/main.conf`.'
checks:
  - name: main.conf includes local.conf
    run: tail -1 /home/learner/lab/r6402/main.conf
    expect: include /home/learner/lab/r6402/local.conf
  - name: the server on 6402 has maxclients 100
    run: |
      i=0; until redis-cli -p 6402 PING >/dev/null 2>&1 || [ $i -ge 50 ]; do i=$((i+1)); sleep 0.1; done
      redis-cli -p 6402 --raw CONFIG GET maxclients | tail -1
    expect: "100"
solution: |
  printf 'maxclients 100\n' > ~/lab/r6402/local.conf
  printf 'port 6402\ndaemonize yes\ndir /home/learner/lab/r6402\ninclude /home/learner/lab/r6402/local.conf\n' > ~/lab/r6402/main.conf
  redis-server ~/lab/r6402/main.conf
```
