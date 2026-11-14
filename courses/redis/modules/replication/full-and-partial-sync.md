---
id: full-and-partial-sync
title: Full and partial resynchronization
summary: "How a replica gets its copy and keeps it. Follow a full sync through both servers' logs, from PSYNC to the streamed RDB, then break the link and watch the replica resume from the backlog with a partial resync, after a dropped connection, after a restart, and after a promotion. Shrink the backlog until a resync can't be partial, and speak the handshake by hand with REPLCONF, PSYNC and SYNC."
minutes: 50
objectives:
  - Explain the replication ID and offset, and read them in INFO replication
  - Follow a full sync in the logs, and say what diskless sync and the RDB channel change
  - Make a replica resume with a partial resync, and say when the backlog is too small for one
  - Explain the secondary replication ID that lets replicas follow a promoted replica cheaply
  - Speak the replication handshake by hand with PING, REPLCONF, PSYNC and SYNC
sources:
  - title: "Redis replication"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/replication/
  - title: "PSYNC"
    url: https://redis.io/docs/latest/commands/psync/
  - title: "SYNC"
    url: https://redis.io/docs/latest/commands/sync/
  - title: "REPLCONF"
    url: https://redis.io/docs/latest/commands/replconf/
---

## Two numbers

Every primary has a **replication ID**, 40 random hex characters, and a **replication offset**, the number of bytes of replication stream it has produced. A replica keeps the same pair for the stream it has received. The pair names an exact state of the data: two servers with the same ID and the same offset hold the same data.

Start a replica and compare:

```console runnable
$ rlab replicas 1
replica 6380

$ redis-cli INFO replication | grep -E '^master_repl(id|_offset):'
master_replid:afa264b09b5a2e1a17b4db620a73d749ce6cf844
master_repl_offset:0

$ redis-cli -p 6380 INFO replication | grep -E '^(master_replid|master_repl_offset|slave_repl_offset):'
slave_repl_offset:0
master_replid:afa264b09b5a2e1a17b4db620a73d749ce6cf844
master_repl_offset:0
```

Same ID, and the same offset, 0: nothing has gone through the stream since the replica got its copy. A write moves both:

```console runnable
$ redis-cli SET a 1
OK

$ for p in 6379 6380; do echo "$p $(redis-cli -p $p INFO replication | grep master_repl_offset:)"; done
6379 master_repl_offset:50
6380 master_repl_offset:50
```

The offset grew by exactly the bytes the primary sent, in RESP, the protocol replicas speak too ([[resp-protocol]]): 27 for `SET a 1`, and 23 for a `SELECT 0` in front of it, since the stream hadn't named a database yet.

## A full sync, from the logs

`rlab replicas 1` just made the replica copy everything. The primary's log, `/var/log/redis/redis-server.log`, tells its side; `cut` keeps the process ID, the role letter (`M` primary, `S` replica, `C` a forked child) and the time:

```console runnable
$ grep -E 'asks for|Full resync|BGSAVE|Streamed|succeeded' /var/log/redis/redis-server.log | cut -d ' ' -f 1,5-
12454:M 20:09:18.521 * Replica 127.0.0.1:6380 asks for synchronization
12454:M 20:09:18.521 * Full resync requested by replica 127.0.0.1:6380 
12454:M 20:09:18.521 * Replica 127.0.0.1:6380 asks for synchronization
12454:M 20:09:18.521 * Full resync requested by replica 127.0.0.1:6380 (rdb-channel)
12454:M 20:09:18.521 * Delay next BGSAVE for diskless SYNC
12454:M 20:09:23.764 * Starting BGSAVE for SYNC with target: replicas sockets (rdb-channel)
12593:C 20:09:23.793 * BGSAVE done, 3207 keys saved, 0 keys skipped, 3981200 bytes written.
12454:M 20:09:23.818 * Synchronization with replica 127.0.0.1:6380 succeeded
```

The replica's log is in its folder:

```console runnable
$ grep -E 'PSYNC|Partial|parallel|RDB|Done loading|Finished|Flushing' /var/lib/rlab/6380/log | cut -d ' ' -f 1,5-
12490:S 20:09:18.521 * Partial resynchronization not possible (no cached master)
12490:S 20:09:18.521 * PSYNC is not possible, initialize RDB channel.
12490:S 20:09:23.764 * Starting to receive RDB and replication stream in parallel.
12490:S 20:09:23.767 * MASTER <-> REPLICA sync: receiving streamed RDB from master with EOF to disk
12490:S 20:09:23.798 * MASTER <-> REPLICA sync: Flushing old data
12490:S 20:09:23.798 * Loading RDB produced by version 8.10.3
12490:S 20:09:23.798 * RDB age 0 seconds
12490:S 20:09:23.798 * RDB memory usage when created 6.59 Mb
12490:S 20:09:23.818 * Done loading RDB, keys loaded: 3207, keys expired: 0.
12490:S 20:09:23.818 * MASTER <-> REPLICA sync: Finished with success
```

In order, the steps were:

1. **The replica asks.** It connects, checks the primary answers `PING`, describes itself with `REPLCONF`, and sends `PSYNC` with the replication ID and offset it has. A new replica has none ("no cached master"), so a partial resync is impossible and the primary answers with a **full resync**: its ID and current offset. The primary logs the request twice, once for the replica's main connection and once for a second one, marked `(rdb-channel)`.
2. **The primary snapshots.** It forks, and the child writes an RDB snapshot of the whole dataset ([[rdb]]).
3. **Diskless.** With `repl-diskless-sync yes`, the default, the child writes the RDB straight into the replica's socket ("target: replicas sockets"), not to a file. First the primary waits `repl-diskless-sync-delay`, 5 seconds, so that replicas arriving together can share one transfer: the "Delay next BGSAVE" line, and the 5-second gap in both logs' times.
4. **The RDB channel.** Since Redis 8.0, in a diskless sync, the replica opens a second connection only for the RDB. On the main connection the primary starts sending new writes at once, and the replica holds them in its own memory until the snapshot is loaded ("receive RDB and replication stream in parallel"). Before 8.0, the primary held those writes in its output buffer for the whole transfer, which is what made big syncs dangerous for the primary.
5. **The replica loads.** It writes the incoming RDB to a file ("EOF to disk": the stream marks its end rather than announcing its length), flushes its old data, loads the file ("Done loading RDB, keys loaded: 3207"), applies the writes it held, and from then on follows the live stream.

A full sync costs a fork on the primary, a whole dataset across the network, and a reload on the replica. Everything else in this lesson is about avoiding it.

## The backlog

The primary keeps the most recent part of its stream in a ring buffer, the **replication backlog**:

```console runnable
$ redis-cli INFO replication | grep -E '^repl_backlog'
repl_backlog_active:1
repl_backlog_size:1048576
repl_backlog_first_byte_offset:1
repl_backlog_histlen:50
```

| Field | Meaning |
|---|---|
| `repl_backlog_active` | 1: there is a backlog. A primary makes one when its first replica connects. |
| `repl_backlog_size` | Its capacity, `repl-backlog-size`: 1 MB by default. |
| `repl_backlog_first_byte_offset` | The offset of the oldest byte still in it. |
| `repl_backlog_histlen` | How many bytes it holds now. |

A replica that lost its link reconnects with `PSYNC <replication ID> <offset>`: "I have everything up to here, from this primary". If the primary has the same ID and the backlog still holds every byte after that offset, it answers `+CONTINUE` and sends only the missing bytes. That is a **partial resynchronization**.

## A dropped connection

`CLIENT KILL TYPE master`, run on the replica, closes its connection to its primary, the way a network blip would:

```console runnable
$ redis-cli -p 6380 CLIENT KILL TYPE master
(integer) 1

$ i=0; until redis-cli -p 6380 INFO replication | grep -q master_link_status:up || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done

$ grep 'Partial resynchronization' /var/log/redis/redis-server.log | tail -1 | cut -d ' ' -f 1,5-
12454:M 20:09:23.870 * Partial resynchronization request from 127.0.0.1:6380 accepted. Sending 0 bytes of backlog starting from offset 51.

$ grep -E 'partial resync' /var/lib/rlab/6380/log | tail -1 | cut -d ' ' -f 1,5-
12490:S 20:09:23.870 * Successful partial resynchronization with master.
```

The replica reconnected at once and asked to continue from its offset, and the primary accepted. "Sending 0 bytes": nothing was written in the moment the link was down, so there was nothing to send. A full sync would have cost a fork and all 3,207 keys; this cost one round trip. The restart below misses real writes.

## A restarted replica

A replica that restarts can resume too. When it receives the RDB in a full sync, it writes it to its folder as `dump.rdb`, and the file records the replication ID and offset it was made at. Stop the replica, write while it's down, and start it again with the same folder:

```console runnable
$ redis-cli -p 6380 SHUTDOWN

$ for i in $(seq 1 20); do redis-cli SET while:down:$i x > /dev/null; done

$ rlab server 6380 --replicaof 127.0.0.1 6379
server 6380

$ i=0; until redis-cli -p 6380 INFO replication | grep -q master_link_status:up || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done; redis-cli -p 6380 EXISTS while:down:20
(integer) 1

$ grep -E 'synthesize|Trying a partial|Successful partial' /var/lib/rlab/6380/log | tail -3 | cut -d ' ' -f 1,5- | cut -c 1-150
12650:S 20:09:23.932 * Before turning into a replica, using my own master parameters to synthesize a cached master: I may be able to synchronize with 
12650:S 20:09:24.848 * Trying a partial resynchronization (request afa264b09b5a2e1a17b4db620a73d749ce6cf844:1).
12650:S 20:09:24.848 * Successful partial resynchronization with master.

$ grep 'Partial resynchronization' /var/log/redis/redis-server.log | tail -1 | cut -d ' ' -f 1,5-
12454:M 20:09:24.848 * Partial resynchronization request from 127.0.0.1:6380 accepted. Sending 841 bytes of backlog starting from offset 1.
```

The replica loaded `dump.rdb`, took the ID and offset recorded in it as its starting point ("synthesize a cached master"), and asked the primary to continue from there: the request is `<ID>:1`, since the file was made when the offset was 0. The primary sent everything after that from its backlog, 841 bytes: 791 for the 20 writes made while the replica was down, and 50 for the `SET a 1` the file predates.

## When the backlog is too small

A partial resync needs every missing byte to be in the backlog. Make the backlog as small as Redis allows, and asking for 1 byte shows the floor:

```console runnable
$ redis-cli CONFIG SET repl-backlog-size 1
OK

$ redis-cli CONFIG GET repl-backlog-size
1) "repl-backlog-size"
2) "16384"
```

16,384 bytes. Stop the replica and write about 250 KB while it's down, far more than the backlog holds. The piped `SET`s are 2,000 values of 100 digits each:

```console runnable
$ redis-cli -p 6380 SHUTDOWN

$ seq 1 2000 | awk '{ printf "SET big:%d %0100d\n", $1, $1 }' | redis-cli > /dev/null

$ rlab server 6380 --replicaof 127.0.0.1 6379
server 6380

$ i=0; until redis-cli -p 6380 INFO replication | grep -q master_link_status:up || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done; grep -E 'lack of backlog|Full resync requested' /var/log/redis/redis-server.log | tail -2 | cut -d ' ' -f 1,5-
12454:M 20:09:25.934 * Unable to partial resync with replica 127.0.0.1:6380 for lack of backlog (Replica request was: 1).
12454:M 20:09:25.934 * Full resync requested by replica 127.0.0.1:6380 (rdb-channel)
```

The replica asked again for everything after offset 1, and those bytes had long been overwritten in a 16 KB backlog, so the primary fell back to a full sync. Size the backlog for the longest outage you want to survive without one: the bytes the primary writes per second, read as the growth of `master_repl_offset`, times those seconds. At 1 MB per second of writes, a 1 MB backlog covers one second; 256 MB covers four minutes. Put it back:

```console runnable
$ redis-cli CONFIG SET repl-backlog-size 1mb
OK
```

`repl-backlog-ttl`, 3600 seconds by default, frees a primary's backlog after its last replica has been gone that long. A replica never frees its own backlog, since it may be promoted and need one.

## After a promotion: the secondary ID

Give the lab server a second replica, on 6381, wait until it has its copy, and promote 6380:

```console runnable
$ rlab server 6381 --replicaof 127.0.0.1 6379; i=0; until redis-cli -p 6381 INFO replication | grep -q master_link_status:up || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done
server 6381

$ redis-cli -p 6380 REPLICAOF NO ONE
OK

$ redis-cli -p 6380 INFO replication | grep -E '^(master_replid|master_replid2|master_repl_offset|second_repl_offset):'
master_replid:9fac543908cee1af83ccf104a80ccfd793b418cd
master_replid2:afa264b09b5a2e1a17b4db620a73d749ce6cf844
master_repl_offset:269748
second_repl_offset:269749
```

The promoted server has a new replication ID, since from now on its stream differs from the old primary's. It also keeps the old ID as `master_replid2`, with `second_repl_offset`, the offset up to which its history and the old primary's are the same. Now repoint 6381, and turn the old primary into a replica of the new one:

```console runnable
$ redis-cli -p 6381 REPLICAOF 127.0.0.1 6380
OK

$ redis-cli REPLICAOF 127.0.0.1 6380
OK

$ i=0; until redis-cli INFO replication | grep -q master_link_status:up || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done; grep 'Trying a partial' /var/lib/rlab/6381/log | tail -1 | cut -d ' ' -f 1,5-
12902:S 20:09:36.020 * Trying a partial resynchronization (request afa264b09b5a2e1a17b4db620a73d749ce6cf844:269749).

$ grep 'Partial resynchronization request' /var/lib/rlab/6380/log | cut -d ' ' -f 1,5-
12705:M 20:09:36.021 * Partial resynchronization request from 127.0.0.1:6381 accepted. Sending 0 bytes of backlog starting from offset 269749.
12705:M 20:09:36.022 * Partial resynchronization request from 127.0.0.1:6379 accepted. Sending 0 bytes of backlog starting from offset 269749.

$ redis-cli -p 6380 ROLE
1) "master"
2) (integer) 269748
3) 1) 1) "127.0.0.1"
      2) "6381"
      3) "0"
   2) 1) "127.0.0.1"
      2) "6379"
      3) "0"
```

6381 asked with the **old** ID, the one 6380 now keeps as `master_replid2`, and the offset just past the split; so did the old primary. 6380 accepted both as continuations of its own history: two partial resyncs with nothing to send, not two full copies. This is what makes a failover cheap: the surviving replicas, and the old primary when it comes back, follow the new primary without a copy of the dataset each.

## The handshake by hand

The replication protocol is ordinary RESP on an ordinary connection, so `nc` can speak it. Put the lab server back as a primary first:

```console runnable
$ redis-cli REPLICAOF NO ONE
OK
```

The `sleep`s pace the commands, since a server refuses `PSYNC` from a connection that still has replies waiting to be read ("SYNC and PSYNC are invalid with pending output"). `grep -a` keeps the lines that start with `+` or `$`, the first five:

```console runnable
$ (printf 'PING\r\n'; sleep 0.2; printf 'REPLCONF listening-port 7777\r\n'; sleep 0.2; printf 'REPLCONF capa eof capa psync2\r\n'; sleep 0.2; printf 'PSYNC ? -1\r\n'; sleep 7) | timeout 8 nc 127.0.0.1 6379 | tr -d '\r' | grep -a -m 5 -E '^[+$]'
+PONG
+OK
+OK
+FULLRESYNC 962318d2093b9ffbe867b8574fba0e1fd6061b55 269748
$EOF:26404b1ba1dffd1761a771d084fbe3ed2e04c08b
```

| Sent | Answer | Meaning |
|---|---|---|
| `PING` | `+PONG` | The primary answers. A primary with a password needs `AUTH` first. |
| `REPLCONF listening-port 7777` | `+OK` | The port the replica listens on, for `INFO` and `ROLE` to show. `REPLCONF ip-address` does the same for the address. |
| `REPLCONF capa eof capa psync2` | `+OK` | What the replica understands: `eof`, an RDB streamed with no length known in advance; `psync2`, the secondary replication ID. |
| `PSYNC ? -1` | `+FULLRESYNC <ID> <offset>` | "I have no history." The answer is the ID and offset the copy starts from. |
| | `$EOF:<40 characters>` | The RDB follows, streamed, and ends with the same 40 characters. |

Between the replies the primary sends bare newlines while it waits out the 5-second diskless delay, so the connection doesn't look dead; `grep` drops them. After the full sync, a real replica tells the primary its offset every second with `REPLCONF ACK <offset>`, which is where `lag` and the replica's offset in `INFO` come from. `REPLCONF` and `PSYNC` are for servers, not for applications.

`SYNC` is the protocol before Redis 2.8: no ID, no offset, a full copy every time. A client that sends `SYNC` didn't say `capa eof`, so the primary writes the RDB to disk first to learn its length and sends it as one bulk string:

```console runnable
$ (printf 'SYNC\r\n'; sleep 3) | timeout 4 nc 127.0.0.1 6379 | head -c 24 | tr -c '[:print:]' '.'; echo
$4029282..REDIS0015..red

$ grep 'Starting BGSAVE for SYNC' /var/log/redis/redis-server.log | tail -1 | cut -d ' ' -f 1,5-
12454:M 20:09:43.647 * Starting BGSAVE for SYNC with target: disk
```

`$` and the length in bytes, then the file itself, which starts with `REDIS` and the RDB version. Then clean up:

```console runnable
$ rlab stop
```

```mistakes
- **A backlog sized by default on a busy primary.** 1 MB covers a second or less of heavy writing, so every network blip becomes a full sync.
- **Ignoring full syncs in the logs.** "Full resync requested" more than once per new replica means the backlog or the output buffer limits are too small.
- **Restarting a replica that loads its data without a file.** With diskless load (the next lesson), there is no `dump.rdb` to resume from, and the restart costs a full sync.
- **Speaking PSYNC from an application.** It turns the connection into a replica. Use the documented replication setup, or a tool built for it.
```

## Practice

```quiz
id: fs-pair
question: Two servers report the same `master_replid` and the same `master_repl_offset`. What does that tell you?
options:
  - They are both primaries
  - text: They hold the same data
    correct: true
  - They were started at the same time
  - They share a backlog
explain: The ID names a history, the offset a point in it.
```

```quiz
id: fs-partial
question: A replica reconnects with `PSYNC <id> <offset>`. When does the primary answer with a partial resync?
options:
  - Always, if the replica was connected before
  - text: When its ID matches (or its secondary ID does) and the backlog still holds every byte after that offset
    correct: true
  - When the replica has fewer keys than the primary
  - Only when diskless sync is off
explain: Otherwise it falls back to +FULLRESYNC.
```

```quiz
id: fs-size
question: A primary writes about 2 MB of replication stream per second. Its replicas should survive 60-second network outages without a full sync. Which backlog is enough?
options:
  - The default, 1 MB
  - 16 MB
  - text: 128 MB
    correct: true
  - The backlog doesn't matter for outages
explain: 2 MB/s × 60 s = 120 MB of stream to keep.
```

```quiz
id: fs-diskless
question: What does `repl-diskless-sync yes` change in a full sync?
options:
  - The replica keeps the RDB in memory only
  - text: The forked child writes the RDB straight into the replicas' sockets instead of a file
    correct: true
  - The primary sends commands instead of an RDB
  - The full sync no longer needs a fork
explain: The delay lets several replicas share one transfer.
```

```quiz
id: fs-channel
question: What does the RDB channel of Redis 8 move off the primary?
options:
  - The fork
  - text: 'Holding the writes made during the transfer: the replica receives and holds them itself, on a second connection'
    correct: true
  - Compressing the RDB
  - Checking the replica's password
explain: Before 8.0 the primary's output buffer held them for the whole transfer.
```

```quiz
id: fs-replid2
question: A replica is promoted. Why can the other replicas of the old primary then follow it without a full sync?
options:
  - Promotion copies the backlog to every replica
  - text: The promoted server keeps the old replication ID as its secondary ID, valid up to the offset where the histories split
    correct: true
  - Replicas always resync partially
  - They do need a full sync
explain: "`master_replid2` and `second_repl_offset` in INFO replication."
```

```quiz
id: fs-restart
question: An rlab replica restarts with its folder intact and resumes with a partial resync. Where did it get its offset?
options:
  - From the primary's log
  - text: From its dump.rdb, which records the replication ID and offset of the copy
    correct: true
  - From the Sentinel
  - It guessed
explain: The log line is "synthesize a cached master".
```

```quiz
id: fs-sync
question: How does `SYNC` differ from `PSYNC`?
options:
  - text: SYNC always asks for a full copy; it has no replication ID or offset
    correct: true
  - SYNC is the newer, faster command
  - SYNC copies only the keys that changed
  - They are the same
explain: SYNC is the protocol from before Redis 2.8.
```

```quiz
id: fs-ack
question: Where does the `lag` value in a primary's `slave0:` line come from?
options:
  - From pings the primary sends
  - text: From the `REPLCONF ACK <offset>` each replica sends every second
    correct: true
  - From the backlog's size
  - From the RDB's age
explain: The lag is the seconds since the last acknowledgement.
```

```task
id: fs-task
title: A link that resumes
goal: |
  Give the lab server on 6379 a backlog of 10 MB. Then start a replica of it on port 6387 with `rlab server`, drop the replica's connection to its primary once with `CLIENT KILL TYPE master`, and let it reconnect. Its log, `/var/lib/rlab/6387/log`, must show that it resumed with a partial resynchronization.
setup: |
  redis-cli -p 6387 SHUTDOWN NOSAVE > /dev/null 2>&1; i=0; while redis-cli -p 6387 PING > /dev/null 2>&1 && [ $i -lt 150 ]; do sleep 0.1; i=$((i+1)); done
  rm -rf /var/lib/rlab/6387
  redis-cli CONFIG SET repl-backlog-size 1mb > /dev/null
hints:
  - "`redis-cli CONFIG SET repl-backlog-size 10mb`"
  - "`rlab server 6387 --replicaof 127.0.0.1 6379`, then `redis-cli -p 6387 CLIENT KILL TYPE master`."
checks:
  - name: the backlog is 10 MB
    run: redis-cli CONFIG GET repl-backlog-size | tail -1
    expect: "10485760"
  - name: 6387 follows the lab server
    run: redis-cli -p 6387 INFO replication | tr -d '\r' | grep -E '^(master_port|master_link_status):'
    expect: |
      master_port:6379
      master_link_status:up
    within: 20
  - name: 6387 resumed with a partial resync
    run: grep -c 'Successful partial resynchronization' /var/lib/rlab/6387/log
    match: "[1-9][0-9]*"
    within: 10
solution: |
  redis-cli CONFIG SET repl-backlog-size 10mb
  rlab server 6387 --replicaof 127.0.0.1 6379
  i=0; until redis-cli -p 6387 INFO replication | grep -q master_link_status:up || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done
  redis-cli -p 6387 CLIENT KILL TYPE master
  i=0; until grep -q 'Successful partial resynchronization' /var/lib/rlab/6387/log || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done
```
