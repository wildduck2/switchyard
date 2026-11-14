---
id: replicaof
title: Replicas with REPLICAOF
summary: "Give the lab server a replica, an exact copy that follows every write. Read both sides with ROLE and INFO replication, see why a replica refuses writes and throws away its own data, build a chain of replicas, promote one with REPLICAOF NO ONE, and meet SLAVEOF and the other old names."
minutes: 40
objectives:
  - Start a replica, and read ROLE and INFO replication on the primary and on the replica
  - Explain why a replica refuses writes, and what REPLICAOF does to the data a server already had
  - Build a chain of replicas, and promote a replica with REPLICAOF NO ONE
  - Recognise SLAVEOF and the "slave" names as the old spellings of the same things
sources:
  - title: "Redis replication"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/replication/
  - title: "REPLICAOF"
    url: https://redis.io/docs/latest/commands/replicaof/
  - title: "ROLE"
    url: https://redis.io/docs/latest/commands/role/
  - title: "SLAVEOF"
    url: https://redis.io/docs/latest/commands/slaveof/
---

## What replication is for

A **replica** is a Redis server that keeps an exact copy of another server, its **primary**. Redis's own output and older docs call the primary the *master* and the replica the *slave*; the meaning is the same. Every write the primary executes is sent on to its replicas, which execute it too. A primary can have many replicas, and a replica can have replicas of its own.

Replication is **asynchronous**: the primary answers the client first and sends the write to its replicas afterwards, without waiting for them. A replica is usually behind by a few milliseconds, and a write the primary acknowledged can be lost if the primary dies before sending it on. The next module, on replication guarantees, measures that window and the commands that narrow it.

What replicas are for:

- **Read scaling.** Replicas answer reads, so read-heavy traffic spreads over several machines.
- **High availability.** When the primary dies, a replica is promoted to take its place: by hand, by Sentinel, or by Redis Cluster, each in a later module.
- **Persistence off the primary.** A replica can write the snapshots or the AOF the primary skips, so the primary never forks for them ([[persistence-strategy]]).

## A replica in one command

```console runnable
$ rlab replicas 1
replica 6380
```

`rlab replicas 1` starts a second server on port 6380, with its files in `/var/lib/rlab/6380`, and one extra argument: `--replicaof 127.0.0.1 6379`. It returns once the new server has copied the lab server. Both now hold the same keys:

```console runnable
$ redis-cli DBSIZE
(integer) 3207

$ redis-cli -p 6380 DBSIZE
(integer) 3207
```

## ROLE

`ROLE` answers the question "what am I in replication?" in a few fields. On the primary:

```console runnable
$ redis-cli ROLE
1) "master"
2) (integer) 0
3) 1) 1) "127.0.0.1"
      2) "6380"
      3) "0"
```

| Element | Value | Meaning |
|---|---|---|
| 1 | `master` | This server is a primary. |
| 2 | the offset | How many bytes of the **replication stream** this primary has produced: every write it sends to replicas adds its size here. The next lesson uses it to resume a broken link. |
| 3 | one entry per replica | Each replica's address, the port it listens on, and the offset it last confirmed having received. |

Both offsets are 0 here: nothing has gone through the stream since the replica got its copy.

On the replica:

```console runnable
$ redis-cli -p 6380 ROLE
1) "slave"
2) "127.0.0.1"
3) (integer) 6379
4) "connected"
5) (integer) 0
```

| Element | Value | Meaning |
|---|---|---|
| 1 | `slave` | This server is a replica. The old word stays in the output so tools that parse it keep working. |
| 2, 3 | `127.0.0.1`, `6379` | Its primary. |
| 4 | `connected` | The link's state: `connect` (it must connect), `connecting`, `sync` (receiving the primary's data) or `connected`. |
| 5 | the offset | How much of the primary's stream it has received. Equal to the primary's offset means fully caught up. |

## Writes go to the primary

A write on the primary reaches the replica. A write on the replica is refused:

```console runnable
$ redis-cli SET greeting hello
OK

$ redis-cli -p 6380 GET greeting
"hello"

$ redis-cli -p 6380 SET greeting bye
(error) READONLY You can't write against a read only replica.
```

A replica is **read-only** by default (`replica-read-only yes`, a setting the replica settings lesson covers). If a replica accepted writes, its copy would no longer match the primary's, and nothing would send those writes to the primary or to the other replicas. Clients send writes to the primary and may send reads to replicas, accepting that a replica can be a few milliseconds behind.

## INFO replication

`INFO replication` has the same facts as `ROLE` and more. On the primary:

```console runnable
$ redis-cli INFO replication
# Replication
role:master
connected_slaves:1
slave0:ip=127.0.0.1,port=6380,state=online,offset=0,lag=0,io-thread=0
master_failover_state:no-failover
master_replid:6a57244f62c7e84515df8b8199c821e4e53ce8ae
master_replid2:0000000000000000000000000000000000000000
master_repl_offset:61
second_repl_offset:-1
repl_backlog_active:1
repl_backlog_size:1048576
repl_backlog_first_byte_offset:1
repl_backlog_histlen:61
```

| Field | Meaning |
|---|---|
| `role` | `master` or `slave`. |
| `connected_slaves` | How many replicas are connected now. |
| `slave0` | One line per replica: address and port, `state` (`online` once it has its copy, `wait_bgsave` or `send_bulk` while it is still copying), the `offset` it confirmed, and `lag`, the seconds since it last confirmed. |
| `master_failover_state` | `no-failover` unless a `FAILOVER` command is running (the rolling-upgrades module). |
| `master_replid`, `master_repl_offset` | The replication ID and offset, the pair the next lesson is about. |
| `repl_backlog_*` | The **backlog**, the recent part of the stream the primary keeps for replicas that reconnect. Also the next lesson. |

`master_repl_offset` is 61 after the `SET`, while `slave0` still says `offset=0`: a replica reports its offset once a second, so the primary's view of it trails by up to a second.

On the replica:

```console runnable
$ redis-cli -p 6380 INFO replication
# Replication
role:slave
master_host:127.0.0.1
master_port:6379
master_link_status:up
master_last_io_seconds_ago:0
master_sync_in_progress:0
slave_read_repl_offset:61
slave_repl_offset:61
replica_full_sync_buffer_size:0
replica_full_sync_buffer_peak:0
master_current_sync_attempts:1
master_total_sync_attempts:1
master_link_up_since_seconds:0
master_client_io_thread:0
total_disconnect_time_sec:0
slave_priority:100
slave_read_only:1
replica_announced:1
connected_slaves:0
master_failover_state:no-failover
master_replid:6a57244f62c7e84515df8b8199c821e4e53ce8ae
master_replid2:0000000000000000000000000000000000000000
master_repl_offset:61
second_repl_offset:-1
repl_backlog_active:1
repl_backlog_size:1048576
repl_backlog_first_byte_offset:1
repl_backlog_histlen:61
```

| Field | Meaning |
|---|---|
| `master_host`, `master_port` | Its primary. |
| `master_link_status` | `up` while connected and synchronised, `down` otherwise. The first thing to check when a replica looks wrong. |
| `master_last_io_seconds_ago` | Seconds since the replica last heard from its primary. The primary pings every 10 seconds even with no writes, so a value above 10 means trouble. |
| `master_sync_in_progress` | `1` while the replica is receiving a full copy. |
| `slave_read_repl_offset`, `slave_repl_offset` | How much of the stream it has read, and applied. |
| `replica_full_sync_buffer_size`, `_peak` | The writes it holds while it loads a full copy, now and at most; the next lesson explains them. |
| `master_current_sync_attempts`, `master_total_sync_attempts` | How many times it tried to sync for the current link, and in all. More than 1 means syncs failed and were retried. |
| `master_link_up_since_seconds`, `total_disconnect_time_sec` | How long the link has been up, and how long it has been down in all. |
| `master_client_io_thread` | Which I/O thread serves the link; 0 is the main thread, the only one with `io-threads 1`. The primary's `slave0` line shows the same as `io-thread`. |
| `slave_priority` | Which replica Sentinel prefers to promote; 0 means never. |
| `slave_read_only` | `1`: it refuses writes. |
| `replica_announced` | Whether Sentinel reports this replica to its clients. |
| `connected_slaves` and the rest | As on a primary. A replica has its own replication ID, offset and backlog, so it can have replicas of its own, and be promoted. |

## REPLICAOF at runtime

Any running server becomes a replica with `REPLICAOF host port`. Start a plain server on 6381 and give it a key of its own first:

```console runnable
$ rlab server 6381
server 6381

$ redis-cli -p 6381 SET only:here 1
OK

$ redis-cli -p 6381 REPLICAOF 127.0.0.1 6379
OK
```

`OK` comes back at once; the copy happens in the background. The loop waits, at most 15 seconds, for the link to come up, and then looks for the key:

```console runnable
$ i=0; until redis-cli -p 6381 INFO replication | grep -q master_link_status:up || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done; redis-cli -p 6381 EXISTS only:here; redis-cli -p 6381 DBSIZE
(integer) 0
(integer) 3208
```

`only:here` is gone. **REPLICAOF throws away the server's own data** and replaces it with the primary's, because a replica must be an exact copy. Pointing the wrong server at the wrong primary empties it; check twice which side is which.

Asking again for the primary it already has changes nothing:

```console runnable
$ redis-cli -p 6381 REPLICAOF 127.0.0.1 6379
OK Already connected to specified master
```

## Chains of replicas

A replica can be the primary of another replica. Move 6381 under 6380:

```console runnable
$ redis-cli -p 6381 REPLICAOF 127.0.0.1 6380
OK

$ i=0; until redis-cli -p 6381 INFO replication | grep -q master_link_status:up || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done; redis-cli -p 6380 INFO replication | grep -E '^(role|connected_slaves|slave0)'
role:slave
connected_slaves:1
slave0:ip=127.0.0.1,port=6381,state=online,offset=0,lag=0,io-thread=0
```

6380 is still a replica (`role:slave`), and it now has a replica of its own. A write on the top primary passes down the chain:

```console runnable
$ redis-cli SET via:chain 1
OK

$ redis-cli -p 6381 GET via:chain
"1"

$ for p in 6379 6380 6381; do echo "$p $(redis-cli -p $p INFO replication | grep master_replid:)"; done
6379 master_replid:6a57244f62c7e84515df8b8199c821e4e53ce8ae
6380 master_replid:6a57244f62c7e84515df8b8199c821e4e53ce8ae
6381 master_replid:6a57244f62c7e84515df8b8199c821e4e53ce8ae
```

All three report the same `master_replid`: a sub-replica receives exactly the stream the top primary produces, forwarded by the replica in the middle. A chain spares the primary from sending the same stream to many replicas, at the price of one more hop of delay for the last ones.

## Promoting a replica: REPLICAOF NO ONE

`REPLICAOF NO ONE` turns a replica into a primary. It keeps its data and starts accepting writes:

```console runnable
$ redis-cli -p 6380 REPLICAOF NO ONE
OK

$ redis-cli -p 6380 ROLE
1) "master"
2) (integer) 119
3) 1) 1) "127.0.0.1"
      2) "6381"
      3) "0"

$ redis-cli -p 6380 SET promoted yes
OK

$ redis-cli GET promoted
(nil)
```

6380 is a primary now, and 6381 follows it as before: its replicas stay with it. The lab server on 6379 knows nothing of this. There are two primaries, and their data drifts apart with every write; `promoted` exists only on 6380. In a real failover the old primary is either kept down or turned into a replica of the new one, and every client is told where the primary now is. The next lesson shows why those moves don't need a full copy, and the Sentinel modules automate them.

## SLAVEOF, and the other old names

`SLAVEOF` is the command's name before Redis 5. It still works and does the same thing:

```console runnable
$ redis-cli -p 6380 SLAVEOF 127.0.0.1 6379
OK

$ i=0; until redis-cli -p 6380 INFO replication | grep -q master_link_status:up || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done; redis-cli -p 6380 ROLE | head -1
slave
```

The old word survives elsewhere too: `ROLE` and `INFO` say `slave`, `client-output-buffer-limit` has a `slave` class, and every `replica-*` setting answers to a `slave-*` name:

```console runnable
$ redis-cli CONFIG GET slave-read-only
1) "slave-read-only"
2) "yes"
```

Write `REPLICAOF` and the `replica-*` names in new configuration; expect the old ones in output, scripts and old configs.

## In the configuration file

A `REPLICAOF` at runtime lasts until the server restarts. To start as a replica every time, the server's configuration file needs the line `replicaof 127.0.0.1 6379`, or the runtime change has to be written there with `CONFIG REWRITE`. The `rlab` servers run without a configuration file, so they can't save it:

```console runnable
$ redis-cli -p 6380 CONFIG REWRITE
(error) ERR The server is running without a config file
```

When you're done, `rlab status` lists what `rlab` started, and `rlab stop` stops it all and deletes the folders:

```console runnable
$ rlab status
slave 6380
slave 6381

$ rlab stop
```

```mistakes
- **Pointing REPLICAOF at the wrong server.** The server that runs it loses all its own data. Check which side is which before you press Enter.
- **Writing to a replica.** It answers `READONLY`. Writes go to the primary; only reads may go to replicas.
- **Reading from a replica and expecting the latest write.** Replication is asynchronous; a replica can be milliseconds behind, more under load.
- **Promoting a replica and leaving the old primary up.** Two primaries take writes and drift apart. Demote or stop the old one, and repoint the clients.
- **A runtime REPLICAOF on a server that restarts.** Without the `replicaof` line in its config file, it comes back as a primary.
```

## Practice

```quiz
id: ro-role
question: "`ROLE` on a server answers `slave`, `10.0.0.5`, `6379`, `connect`, `-1`. What does it tell you?"
options:
  - The server is a primary with one replica
  - text: The server is a replica of 10.0.0.5:6379 and is not connected to it yet
    correct: true
  - The server is fully synchronised
  - The server refuses to replicate
explain: "`connect` means the replica still has to connect; `connected` and an offset come later."
```

```quiz
id: ro-data
question: A server with 2,000 keys of its own runs `REPLICAOF 10.0.0.5 6379`. What happens to its keys?
options:
  - They are merged with the primary's
  - They are sent to the primary
  - text: They are deleted, and replaced with a copy of the primary's data
    correct: true
  - REPLICAOF refuses to run on a server that has data
explain: A replica is an exact copy of its primary, so its own data goes.
```

```quiz
id: ro-write
question: Why does a replica answer `READONLY` to a SET by default?
options:
  - text: A write on the replica would make its copy differ from the primary's, and nothing would send it on
    correct: true
  - Replicas have no memory for new keys
  - Writes on replicas are too slow
  - The replica must ask the primary for permission
explain: "Writes go to the primary; `replica-read-only` is covered in the replica settings lesson."
```

```quiz
id: ro-chain
question: 6381 replicates from 6380, which replicates from 6379. A client writes to 6379. Where does the write end up?
options:
  - On 6379 only
  - On 6379 and 6380 only
  - text: On all three, passed down the chain
    correct: true
  - On 6381 only, since it is last
explain: A sub-replica receives the top primary's stream, forwarded by the replica in the middle.
```

```quiz
id: ro-noone
question: What does `REPLICAOF NO ONE` do?
options:
  - Deletes the server's data and leaves it empty
  - text: Turns the replica into a primary that keeps its data and accepts writes
    correct: true
  - Disconnects every replica of the server
  - Makes the server a replica of every other server
explain: Its own replicas keep following it.
```

```quiz
id: ro-slaveof
question: What is `SLAVEOF`?
options:
  - A command that makes a primary out of a replica
  - text: The older name of REPLICAOF, which still works
    correct: true
  - A command that lists a primary's replicas
  - A Sentinel command
explain: "The `slave` word also stays in ROLE, INFO and the `slave-*` setting names."
```

```quiz
id: ro-restart
question: A server became a replica at runtime with REPLICAOF and then restarts. Its config file has no `replicaof` line. What is it after the restart?
options:
  - A replica of the same primary
  - text: A primary
    correct: true
  - A replica with no primary
  - It refuses to start
explain: "Add `replicaof` to the config file, or run `CONFIG REWRITE` after the REPLICAOF."
```

```task
id: ro-task
title: A chain of two
goal: |
  Start two servers with `rlab server`, on ports 6385 and 6386. Make 6385 a replica of the lab server on 6379, and 6386 a replica of 6385, so a write on 6379 travels down the chain. Leave both running.
setup: |
  for p in 6385 6386; do redis-cli -p $p SHUTDOWN NOSAVE > /dev/null 2>&1; i=0; while redis-cli -p $p PING > /dev/null 2>&1 && [ $i -lt 150 ]; do sleep 0.1; i=$((i+1)); done; rm -rf /var/lib/rlab/$p; done
  true
hints:
  - "`rlab server 6385` starts a server; `redis-cli -p 6385 REPLICAOF 127.0.0.1 6379` makes it a replica."
  - "6386's primary is 6385, not 6379."
checks:
  - name: 6385 follows the lab server
    run: redis-cli -p 6385 INFO replication | tr -d '\r' | grep -E '^(role|master_port|master_link_status):'
    expect: |
      role:slave
      master_port:6379
      master_link_status:up
    within: 20
  - name: 6386 follows 6385
    run: redis-cli -p 6386 INFO replication | tr -d '\r' | grep -E '^(role|master_port|master_link_status):'
    expect: |
      role:slave
      master_port:6385
      master_link_status:up
    within: 20
  - name: a write on 6379 reaches 6386
    run: v=chain-$$; redis-cli SET chain:probe $v > /dev/null; i=0; until [ "$(redis-cli -p 6386 GET chain:probe 2> /dev/null)" = "$v" ] || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done; [ $i -lt 150 ] && echo arrived
    expect: arrived
solution: |
  rlab server 6385
  rlab server 6386
  redis-cli -p 6385 REPLICAOF 127.0.0.1 6379
  redis-cli -p 6386 REPLICAOF 127.0.0.1 6385
```
