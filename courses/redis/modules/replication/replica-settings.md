---
id: replica-settings
title: Replica settings
summary: "The settings that decide how replication behaves. Make a replica writable and see where its writes go, replicate from a primary with a password and with an ACL user, choose what a replica answers when its link is down, switch the primary between diskless and disk-based sync, and load the copy on the replica straight from the socket with repl-diskless-load."
minutes: 45
objectives:
  - List the replication settings and their defaults with CONFIG GET
  - Replicate from a primary that needs a password, with masterauth and masteruser
  - Choose what a disconnected replica answers with replica-serve-stale-data
  - Choose between diskless and disk-based sync on the primary, and among the repl-diskless-load modes on the replica
  - Know the limits that end a replica's connection or a sync
sources:
  - title: "Redis replication"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/replication/
  - title: "Redis configuration"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/config/
---

## The settings at a glance

Replication settings live under three prefixes: `repl-` for the stream and the sync, `replica-` for how a replica behaves, and `master` for how a replica logs in to its primary.

```console runnable
$ redis-cli CONFIG GET 'repl-*' | paste - - | sort
repl-backlog-size	1048576
repl-backlog-ttl	3600
repl-compression	0
repl-compression-max-latency	100
repl-disable-tcp-nodelay	no
repl-diskless-load	disabled
repl-diskless-sync	yes
repl-diskless-sync-delay	5
repl-diskless-sync-max-replicas	0
repl-ping-replica-period	10
repl-ping-slave-period	10
repl-timeout	60

$ redis-cli CONFIG GET 'replica-*' | paste - - | sort
replica-announce-ip	
replica-announce-port	0
replica-announced	yes
replica-full-sync-buffer-limit	0
replica-ignore-disk-write-errors	no
replica-ignore-maxmemory	yes
replica-lazy-flush	no
replica-priority	100
replica-read-only	yes
replica-serve-stale-data	yes

$ redis-cli CONFIG GET 'master*' | paste - - | sort
masterauth	
masteruser	
```

`repl-ping-slave-period` is the old name of `repl-ping-replica-period`, listed because the pattern matches it too. The rest of this lesson takes them in groups. `min-replicas-to-write` and `min-replicas-max-lag`, which stop a primary taking writes when its replicas fall away, belong to the next module, with `replica-ignore-maxmemory`.

## Writable replicas

`replica-read-only no` lets a replica accept writes:

```console runnable
$ rlab replicas 1
replica 6380

$ redis-cli -p 6380 CONFIG SET replica-read-only no
OK

$ redis-cli -p 6380 SET scratch:1 tmp
OK

$ redis-cli EXISTS scratch:1
(integer) 0
```

The write stays on that replica. It is never sent to the primary, nor to the replica's own replicas, and the next full sync erases it. The one honest use is scratch space for a slow command run on a replica, such as `SUNIONSTORE` into a temporary key that is read and deleted. Anything else belongs on the primary. Put it back:

```console runnable
$ redis-cli -p 6380 CONFIG SET replica-read-only yes
OK
```

## A primary with a password

A primary that needs a password needs one from its replicas too. Start a primary on 6390 and give it a password after it starts, then a replica of it on 6391:

```console runnable
$ rlab server 6390
server 6390

$ redis-cli -p 6390 SET order:1 paid
OK

$ redis-cli -p 6390 CONFIG SET requirepass s3cret
OK

$ rlab server 6391 --replicaof 127.0.0.1 6390
server 6391

$ redis-cli -p 6391 INFO replication | grep -E '^master_(link_status|link_down_since_seconds):'
master_link_status:down
master_link_down_since_seconds:-1

$ grep NOAUTH /var/lib/rlab/6391/log | tail -2 | cut -d ' ' -f 1,5-
13370:S 20:09:54.113 # Unexpected reply to PSYNC from master: -NOAUTH Authentication required.
13370:S 20:09:54.113 # MASTER aborted replication with an error: NOAUTH Authentication required.
```

`master_link_down_since_seconds:-1` means the link was never up. The primary refused every request of the handshake with `NOAUTH`. `masterauth` is the password the replica sends:

```console runnable
$ redis-cli -p 6391 CONFIG SET masterauth s3cret
OK

$ i=0; until redis-cli -p 6391 INFO replication | grep -q master_link_status:up || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done; redis-cli -p 6391 GET order:1
"paid"
```

With ACLs, which the security module covers in full, a replica can log in as its own user rather than as `default`. A replication user needs only three commands: `PSYNC` to ask for the stream, `REPLCONF` for the handshake and the acknowledgements, and `PING`:

```console runnable
$ redis-cli -p 6390 -a s3cret --no-auth-warning ACL SETUSER replicator on '>r3pl' +psync +replconf +ping
OK

$ redis-cli -p 6391 CONFIG SET masteruser replicator
OK

$ redis-cli -p 6391 CONFIG SET masterauth r3pl
OK

$ redis-cli -p 6391 CLIENT KILL TYPE master
(integer) 1

$ i=0; until redis-cli -p 6391 INFO replication | grep -q master_link_status:up || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done; redis-cli -p 6390 -a s3cret --no-auth-warning CLIENT LIST TYPE replica | grep -o 'user=[a-z]*'
user=replicator
```

`CLIENT KILL` made the replica reconnect, this time as `replicator`; `CLIENT LIST TYPE replica` on the primary shows the connection's user. A replication user with only these rights can't read or change keys if its password leaks.

## When the link is down

Point 6391 at a port where nothing listens, so its link stays down:

```console runnable
$ redis-cli -p 6391 REPLICAOF 127.0.0.1 6399
OK

$ redis-cli -p 6391 INFO replication | grep master_link_status:
master_link_status:down

$ redis-cli -p 6391 GET order:1
"paid"
```

With `replica-serve-stale-data yes`, the default, a replica that lost its primary keeps answering from the data it has, however old. With `no`, it refuses:

```console runnable
$ redis-cli -p 6391 CONFIG SET replica-serve-stale-data no
OK

$ redis-cli -p 6391 GET order:1
(error) MASTERDOWN Link with MASTER is down and replica-serve-stale-data is set to 'no'.

$ redis-cli -p 6391 PING
(error) MASTERDOWN Link with MASTER is down and replica-serve-stale-data is set to 'no'.

$ redis-cli -p 6391 INFO replication | grep master_link_status:
master_link_status:down
```

Even `PING` gets `MASTERDOWN`; only commands such as `INFO`, `CONFIG`, `REPLICAOF` and `SHUTDOWN` still work. Choose `no` where a stale answer is worse than an error, such as a balance or a permission, and keep `yes` where an old answer beats none, as with a cache. Then stop the pair:

```console runnable
$ redis-cli -p 6391 SHUTDOWN NOSAVE; redis-cli -p 6390 -a s3cret --no-auth-warning SHUTDOWN NOSAVE
```

## Timeouts and limits

| Setting | Default | What it does |
|---|---|---|
| `repl-ping-replica-period` | 10 | The primary sends its replicas a `PING` this often, in seconds, so a quiet link still carries traffic. |
| `repl-timeout` | 60 | Seconds without data, in either direction or during a sync, after which the link is dropped. Keep it above the ping period, or idle links time out. |
| `client-output-buffer-limit` `slave` | `256mb 64mb 60` | The primary drops a replica whose unsent output passes 256 MB, or stays above 64 MB for 60 seconds. If that happens during a full sync, the replica reconnects, syncs again and is dropped again: a sync loop. |
| `replica-full-sync-buffer-limit` | 0 | The most a replica holds of the stream while it loads an RDB on the RDB channel. 0 means the same as the `slave` hard limit above. Past it, the rest waits on the primary, under the limit above. |
| `repl-disable-tcp-nodelay` | `no` | `yes` lets the kernel batch small packets: less bandwidth, about 40 ms more delay. Only for slow links. |
| `repl-compression` | 0 | Set on a replica: compress the replication link to its primary with zstd at this level, 1 to 22; 0 is off. It works only with `io-threads` above 1 and in a build made with compression; the lab's server runs one I/O thread. |
| `repl-compression-max-latency` | 100 | With compression on, the most milliseconds compressed data waits before it is sent. |

`master_last_io_seconds_ago` in a replica's `INFO replication` shows the ping working: it never passes 10 on a healthy link.

```console runnable
$ redis-cli -p 6380 INFO replication | grep -E '^master_(last_io_seconds_ago|link_status):'
master_link_status:up
master_last_io_seconds_ago:2
```

## Diskless or disk-based sync

The primary chooses how to make the RDB for a full sync, the one the previous lesson followed:

| Setting | Default | What it does |
|---|---|---|
| `repl-diskless-sync` | `yes` | The forked child streams the RDB into the replicas' sockets. `no` writes it to a file first, then sends the file. |
| `repl-diskless-sync-delay` | 5 | Seconds to wait before starting a diskless transfer, so replicas arriving together share it. Replicas arriving after it started wait for the next one. |
| `repl-diskless-sync-max-replicas` | 0 | Start at once when this many replicas are waiting, without waiting out the delay. 0: always wait. |

Turn diskless sync off and add a replica:

```console runnable
$ redis-cli CONFIG SET repl-diskless-sync no
OK

$ rlab server 6382 --replicaof 127.0.0.1 6379; i=0; until redis-cli -p 6382 INFO replication | grep -q master_link_status:up || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done
server 6382

$ grep 'Starting BGSAVE for SYNC' /var/log/redis/redis-server.log | tail -1 | cut -d ' ' -f 1,5-
13197:M 20:09:59.874 * Starting BGSAVE for SYNC with target: disk

$ redis-cli CONFIG SET repl-diskless-sync yes
OK
```

"target: disk": the snapshot went to the primary's `dump.rdb` first. Diskless is the better default: no disk write, and with modern networks the socket is fast. Disk-based helps when many replicas sync over a slow network, since one file serves each replica at its own speed, and replicas arriving while it is written share it.

## Loading without a file: repl-diskless-load

The replica, too, can skip the disk. `repl-diskless-load` decides what it does with an RDB arriving in a full sync:

| Value | What the replica does |
|---|---|
| `disabled` | The default. Writes the RDB to a file, then loads the file. Slower, but the data in memory is untouched until the whole file has arrived, and the file is there to resume from after a restart. |
| `on-empty-db` | Loads straight from the socket only when it has no data; otherwise as `disabled`. The safe way to speed up a new replica. |
| `swapdb` | Loads straight from the socket into a second, new dataset while the old one stays in memory and keeps serving reads; swaps them when the load succeeds, and keeps the old one if it fails. Needs memory for both. |
| `flushdb` | Flushes its data, then loads straight from the socket. Least memory; if the transfer fails, the replica is left empty. |

On the lab's replica, it doesn't take:

```console runnable
$ redis-cli -p 6380 CONFIG SET repl-diskless-load swapdb
OK

$ redis-cli -p 6380 REPLICAOF NO ONE; redis-cli -p 6380 SET own 1; redis-cli -p 6380 REPLICAOF 127.0.0.1 6379; i=0; until redis-cli -p 6380 INFO replication | grep -q master_link_status:up || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done
OK
OK
OK

$ grep 'Skipping diskless-load' /var/lib/rlab/6380/log | tail -1 | cut -d ' ' -f 1,5-
13243:S 20:10:05.588 * Skipping diskless-load because there are modules that are not aware of async replication.

$ grep 'EOF to' /var/lib/rlab/6380/log | tail -1 | cut -d ' ' -f 1,5-
13243:S 20:10:05.566 * MASTER <-> REPLICA sync: receiving streamed RDB from master with EOF to disk
```

The write on the promoted 6380 made its history differ from the primary's, so it needed a full sync. It still received the RDB to disk: the lab's servers load the query engine and other modules, and a module that can't handle an asynchronous load makes a replica skip diskless load. The same on two plain servers, started without modules, on 6392 and 6393:

```console runnable
$ rm -rf ~/lab/dl && mkdir -p ~/lab/dl/p ~/lab/dl/r; redis-server --port 6392 --dir ~/lab/dl/p --logfile ~/lab/dl/p/log --daemonize yes --save ''; redis-server --port 6393 --dir ~/lab/dl/r --logfile ~/lab/dl/r/log --daemonize yes --save '' --repl-diskless-load swapdb; for p in 6392 6393; do i=0; until [ "$(redis-cli -p $p PING 2> /dev/null)" = PONG ] || [ $i -ge 100 ]; do sleep 0.1; i=$((i+1)); done; done

$ seq 1 1000 | awk '{ print "SET k:" $1 " " $1 }' | redis-cli -p 6392 > /dev/null

$ redis-cli -p 6393 REPLICAOF 127.0.0.1 6392; i=0; until redis-cli -p 6393 INFO replication | grep -q master_link_status:up || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done
OK

$ grep -E 'EOF to|Swapping|Done loading' ~/lab/dl/r/log | cut -d ' ' -f 1,5-
13804:S 20:10:10.737 * MASTER <-> REPLICA sync: receiving streamed RDB from master with EOF to parser
13804:S 20:10:10.738 * Done loading RDB, keys loaded: 1000, keys expired: 0.
13804:S 20:10:10.738 * MASTER <-> REPLICA sync: Swapping active DB with loaded DB

$ ls ~/lab/dl/r
log
```

"EOF to parser": the RDB went from the socket straight into the loader, and "Swapping active DB with loaded DB" swapped the new dataset in. The replica's folder holds only its log: there is no `dump.rdb`, so after a restart this replica can't resume and needs a full sync. Clean up:

```console runnable
$ redis-cli -p 6392 SHUTDOWN NOSAVE; redis-cli -p 6393 SHUTDOWN NOSAVE; rlab stop
```

## The rest

| Setting | Default | What it does |
|---|---|---|
| `replica-lazy-flush` | `no` | `yes` frees the old data in a background thread when a full sync replaces it, instead of blocking. |
| `replica-priority` | 100 | Which replica Sentinel promotes first: lower wins; 0 means never this one. |
| `replica-announced` | `yes` | `no` leaves the replica out of what Sentinel reports to clients. Sentinel can still promote it; only `replica-priority 0` prevents that. The primary still lists it. |
| `replica-announce-ip`, `replica-announce-port` | empty, 0 | The address the replica reports to its primary, for when the address the primary sees isn't one others can reach. The next lesson uses them. |
| `replica-ignore-disk-write-errors` | `no` | A replica that can't write a command from its primary to its AOF crashes rather than drift from it. `yes` only logs a warning, as old versions did. |

```mistakes
- **A writable replica used as a second primary.** Its writes go nowhere and vanish at the next full sync.
- **A password on the primary and none on the replica.** The link never comes up; the replica's log says `NOAUTH`. Set `masterauth`, and `masteruser` with ACLs.
- **A replication user with `+@all`.** It needs `+psync +replconf +ping`; anything more is risk.
- **`repl-timeout` below `repl-ping-replica-period`.** Quiet links time out between pings.
- **An output buffer limit smaller than a full sync's writes.** The replica is dropped mid-sync, reconnects and syncs again, forever.
- **`flushdb` load on the only copy.** A failed transfer leaves the replica empty.
```

## Practice

```quiz
id: rs-writable
question: A replica has `replica-read-only no` and a client writes `SET temp 1` to it. Where does `temp` exist?
options:
  - On the primary and every replica
  - On the replica and its own replicas
  - text: On that replica only, until its next full sync
    correct: true
  - Nowhere, the write is refused
explain: Writes on a writable replica are never sent on.
```

```quiz
id: rs-noauth
question: A replica's link never comes up and its log says `NOAUTH Authentication required`. What is missing?
options:
  - requirepass on the replica
  - text: masterauth on the replica (and masteruser, if it should log in as an ACL user)
    correct: true
  - A bigger backlog
  - protected-mode no on the replica
explain: masterauth is the password the replica sends to its primary.
```

```quiz
id: rs-acl
question: Which rights does an ACL user for replication need?
options:
  - "`+@all ~*`"
  - "`+@read ~*`"
  - text: "`+psync +replconf +ping`"
    correct: true
  - "`+sync` only"
explain: It never reads keys with commands; the data arrives in the stream.
```

```quiz
id: rs-stale
question: A replica's link is down and it has `replica-serve-stale-data no`. What does `GET user:1` return?
options:
  - The value as of the last sync
  - (nil)
  - text: A MASTERDOWN error
    correct: true
  - It waits until the link is up
explain: With yes, the default, it answers from the data it has.
```

```quiz
id: rs-delay
question: What is `repl-diskless-sync-delay` for?
options:
  - It slows replication down to save bandwidth
  - text: The primary waits that long before a diskless transfer, so replicas arriving together share one transfer
    correct: true
  - It delays the replica's load of the RDB
  - It is the timeout for a full sync
explain: A replica arriving after the transfer started waits for the next one.
```

```quiz
id: rs-load
question: Which `repl-diskless-load` value keeps serving the old data during a full sync, and keeps it if the transfer fails?
options:
  - disabled
  - on-empty-db
  - text: swapdb
    correct: true
  - flushdb
explain: It needs memory for both datasets during the load.
```

```quiz
id: rs-nofile
question: A replica uses `repl-diskless-load swapdb` and restarts. Why does it need a full sync?
options:
  - swapdb forbids partial resyncs
  - text: It never wrote the RDB to a file, so it has no dump.rdb recording an offset to resume from
    correct: true
  - The primary's backlog is always cleared on a replica restart
  - It doesn't; it resumes as usual
explain: With disabled, the RDB received is kept as dump.rdb.
```

```quiz
id: rs-buffer
question: A replica syncs, is dropped, reconnects and syncs again, over and over. The primary's log shows it closing the replica's connection for its output buffer. Which setting is too small?
options:
  - repl-backlog-size
  - text: client-output-buffer-limit for the replica (slave) class
    correct: true
  - repl-diskless-sync-delay
  - replica-priority
explain: Raise it so it holds the writes made during a whole sync, or use the RDB channel so the replica holds them.
```

```task
id: rs-task
title: The replica that never synced
goal: |
  Two servers are running: a primary on 6392 that needs the password `hunter2`, with the key `order:1`, and a replica of it on 6393 whose link has never come up. It also refuses to serve stale data, so it answers `MASTERDOWN`. Make 6393 synchronise without changing the primary: its link must come up and it must answer `GET order:1` with the primary's value.
setup: |
  redis-cli -p 6393 SHUTDOWN NOSAVE > /dev/null 2>&1; redis-cli -p 6392 -a hunter2 --no-auth-warning SHUTDOWN NOSAVE > /dev/null 2>&1; redis-cli -p 6392 SHUTDOWN NOSAVE > /dev/null 2>&1
  for p in 6392 6393; do i=0; while redis-cli -p $p PING > /dev/null 2>&1 && [ $i -lt 150 ]; do sleep 0.1; i=$((i+1)); done; rm -rf /var/lib/rlab/$p; done
  rlab server 6392 > /dev/null
  redis-cli -p 6392 SET order:1 paid > /dev/null
  redis-cli -p 6392 CONFIG SET requirepass hunter2 > /dev/null
  rlab server 6393 --replicaof 127.0.0.1 6392 > /dev/null
  redis-cli -p 6393 CONFIG SET replica-serve-stale-data no > /dev/null
hints:
  - "Read the replica's log, `/var/lib/rlab/6393/log`: what did the primary answer?"
  - "`CONFIG SET masterauth` on the replica."
checks:
  - name: the replica's link is up
    run: redis-cli -p 6393 INFO replication | tr -d '\r' | grep -E '^(master_port|master_link_status):'
    expect: |
      master_port:6392
      master_link_status:up
    within: 20
  - name: the replica has the primary's data
    run: redis-cli -p 6393 GET order:1
    expect: paid
  - name: the primary still needs its password
    run: redis-cli -p 6392 -a hunter2 --no-auth-warning CONFIG GET requirepass | tail -1
    expect: hunter2
solution: |
  redis-cli -p 6393 CONFIG SET masterauth hunter2
  i=0; until redis-cli -p 6393 INFO replication | grep -q master_link_status:up || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done
  redis-cli -p 6393 GET order:1
```
