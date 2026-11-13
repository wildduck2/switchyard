---
id: upgrading-a-replicated-set
title: Upgrading a replicated set
summary: "Move a primary and two replicas from Redis 8.8 to 8.10 with only a short pause for writes. Back up first. Upgrade the replicas first, because an older server can't load a newer RDB. Restart each one on the new binary so it resyncs partially, from the offset its RDB saved. Hand the primary to an upgraded replica with FAILOVER, and bound the pause with TIMEOUT, FORCE and ABORT."
minutes: 45
objectives:
  - Explain why the replicas go first, from the RDB format version an older server refuses to load
  - Restart a replica on a new binary so it resyncs partially, from the replication ID and offset its RDB saved
  - Hand the primary to a chosen replica with FAILOVER, follow master_failover_state, and bound the write pause with TIMEOUT, FORCE and ABORT
  - Point a chained replica at the new primary with REPLICAOF, and check every server's version at the end
sources:
  - title: "Upgrade Redis Open Source"
    url: https://redis.io/docs/latest/operate/oss_and_stack/install/upgrade/
  - title: "Upgrade a standalone Redis instance to Redis 8"
    url: https://redis.io/docs/latest/operate/oss_and_stack/install/upgrade/standalone/
  - title: "Upgrade a Redis cluster to Redis 8"
    url: https://redis.io/docs/latest/operate/oss_and_stack/install/upgrade/cluster/
  - title: "FAILOVER"
    url: https://redis.io/docs/latest/commands/failover/
  - title: "Redis replication"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/replication/
---

## Two versions on one machine

An upgrade swaps the binary under a running dataset. With one server, that means downtime: stop it, install the new version, start it again. With replicas, you can do better. Each server is restarted in turn while the others serve, and the primary role moves to a server that's already upgraded. Clients only see a short pause while the role moves, usually under a second.

The lab has two builds of Redis. The packages installed 8.10 as `/usr/bin/redis-server`. An older 8.8.4 sits in `/opt/redis-8.8`, and `rlab server --old` starts a server from it:

```console runnable
$ rlab stop

$ redis-server --version
Redis server v=8.10.3 sha=00000000:1 malloc=jemalloc-5.3.0 bits=64 build=6d77dcbd14a06edb

$ /opt/redis-8.8/usr/bin/redis-server --version
Redis server v=8.8.4 sha=00000000:1 malloc=jemalloc-5.3.0 bits=64 build=221da1ff5f1a9895
```

The `v=` field is the version. The `build=` field is a hash of how the binary was built. It differs between the two builds, but it isn't something you need to read.

Start a primary and two replicas on 8.8.4, and give the primary 200 orders:

```console runnable
$ rlab server --old 6390
server 6390

$ rlab server --old 6391 --replicaof 127.0.0.1 6390
server 6391

$ rlab server --old 6392 --replicaof 127.0.0.1 6390
server 6392

$ for i in $(seq 1 200); do echo "SET order:$i paid"; done | redis-cli -p 6390 > /dev/null

$ i=0; until [ "$(redis-cli -p 6390 INFO replication | grep -c 'state=online')" = 2 ] || [ $i -ge 200 ]; do sleep 0.1; i=$((i+1)); done; redis-cli -p 6390 INFO replication | grep -E '^(role|connected_slaves|slave[0-9]|master_repl_offset)'
role:master
connected_slaves:2
slave0:ip=127.0.0.1,port=6391,state=online,offset=7515,lag=0,io-thread=0
slave1:ip=127.0.0.1,port=6392,state=online,offset=7515,lag=0,io-thread=0
master_repl_offset:7515

$ for p in 6390 6391 6392; do echo "$p $(redis-cli -p $p INFO server | grep '^redis_version' | tr -d '\r') keys=$(redis-cli -p $p DBSIZE)"; done
6390 redis_version:8.8.4 keys=200
6391 redis_version:8.8.4 keys=200
6392 redis_version:8.8.4 keys=200
```

`redis-cli` reads commands from its standard input when it has no command on the line, one per line, so the loop sends 200 `SET`s over one connection. The wait loop runs until both replicas show `state=online`, which means their first full sync is done. That takes about five seconds here: `repl-diskless-sync-delay` makes the primary wait five seconds before it streams an RDB, so that replicas arriving together can share one transfer.

Each `slave` line shows the replica as the primary sees it: `ip=127.0.0.1,port=6391`. That host and port pair is what `FAILOVER TO` takes later. `offset` is how far into the primary's replication stream the replica has acknowledged, and it matches `master_repl_offset`, the primary's own position. All three servers run 8.8.4 and hold the 200 keys.

## An RDB only moves forward

Which server goes first matters, and the reason is in the first bytes of an RDB file. Save one from the 8.8 primary, and one from an empty 8.10 server:

```console runnable
$ redis-cli -p 6390 SAVE
OK

$ head -c 9 /var/lib/rlab/6390/dump.rdb; echo
REDIS0014

$ rlab server 6399
server 6399

$ redis-cli -p 6399 SAVE
OK

$ head -c 9 /var/lib/rlab/6399/dump.rdb; echo
REDIS0015
```

Every RDB starts with `REDIS` and a four-digit format version. 8.8 writes version 14, and 8.10 writes version 15. A server reads every format up to its own, and no newer one. Now make an 8.8 server a replica of the 8.10 one:

```console runnable
$ rlab server --old 6398 --replicaof 127.0.0.1 6399
server 6398

$ i=0; until grep -q "Can't handle RDB format" /var/lib/rlab/6398/log || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done; redis-cli -p 6398 INFO replication | grep '^master_link_status'
master_link_status:down

$ grep -E "RDB format|Failed trying|Reconnecting" /var/lib/rlab/6398/log | head -3 | cut -d ' ' -f 5,7-
23:15:51.981 Can't handle RDB format version 15
23:15:51.981 Failed trying to load the MASTER synchronization DB from disk, check server logs.
23:15:51.981 Reconnecting to MASTER 127.0.0.1:6399 after failure

$ redis-cli -p 6398 SHUTDOWN NOSAVE; redis-cli -p 6399 SHUTDOWN NOSAVE
```

A new replica has nothing to resync from, so its first sync is a full one. The primary sends a snapshot of its whole dataset as an RDB, in its own format. The 8.8 replica can't load version 15, drops the sync and reconnects. It would keep failing like this forever, with its link `down`. An 8.10 replica under an 8.8 primary has no such problem, because 8.10 reads version 14.

That gives the order every upgrade follows. Upgrade the replicas first, one at a time, and the primary last, after its role has moved to an upgraded server. Not every release changes the RDB format, but this order works whether or not it changes, so you never need to check.

## Back up before you touch anything

The upgrade guide for a single server starts with a snapshot and a copy of it. `SAVE` writes the RDB; you ran it on 6390 above, and nothing has changed since. `CONFIG GET dir` tells you where the server keeps its files:

```console runnable
$ redis-cli -p 6390 CONFIG GET dir
1) "dir"
2) "/var/lib/rlab/6390"

$ mkdir -p ~/backup && cp /var/lib/rlab/6390/dump.rdb ~/backup/6390-before.rdb && ls ~/backup
6390-before.rdb
```

`SAVE` blocks every client while it writes. That takes a moment on 200 keys, and much longer on a large dataset. On a busy primary, use `BGSAVE` instead, and wait until `LASTSAVE` returns a later time before you copy the file. With AOF on, copy the `appendonlydir` folder too. The copy is your way back if the new version misbehaves: stop the server, put the file back in its `dir`, and start the old binary.

## Upgrade a replica

Check that the replica is caught up before you stop it. It should report the same offset as the primary, with its link `up`:

```console runnable
$ redis-cli -p 6390 INFO replication | grep -E '^master_repl_offset'
master_repl_offset:7529

$ redis-cli -p 6391 INFO replication | grep -E '^(master_link_status|slave_repl_offset)'
master_link_status:up
slave_repl_offset:7529

$ redis-cli -p 6391 SHUTDOWN SAVE

$ redis-check-rdb /var/lib/rlab/6391/dump.rdb | grep -E 'redis-ver|repl-id|repl-offset|keys read'
[offset 26] AUX FIELD redis-ver = '8.8.4'
[offset 135] AUX FIELD repl-id = '4dcc1655253b0a3ed7ceb0e60be82d93a64923e7'
[offset 151] AUX FIELD repl-offset = '7529'
[info] 200 keys read
```

`SHUTDOWN SAVE` writes an RDB even though rlab starts its servers with `--save ""`, and then exits. `redis-check-rdb` reads the file without loading it. Besides the keys, the RDB holds auxiliary fields. `redis-ver` is the version that wrote it. On a replica, `repl-id` and `repl-offset` record which replication stream it was following, and how far it had read. Those two fields are what save the next step from a full sync.

Start 6391 again, this time on the 8.10 binary, from the same folder:

```console runnable
$ rlab server 6391 --replicaof 127.0.0.1 6390
server 6391

$ i=0; until redis-cli -p 6391 INFO replication | grep -q master_link_status:up || [ $i -ge 100 ]; do sleep 0.1; i=$((i+1)); done; redis-cli -p 6391 INFO server | grep '^redis_version'
redis_version:8.10.3

$ grep -E 'Loading RDB produced|keys loaded|synthesize a cached master|Trying a partial|Successful partial' /var/lib/rlab/6391/log | tail -5 | cut -d ' ' -f 5,7-
23:15:52.103 Loading RDB produced by version 8.8.4
23:15:52.103 Done loading RDB, keys loaded: 200, keys expired: 0.
23:15:52.104 Before turning into a replica, using my own master parameters to synthesize a cached master: I may be able to synchronize with the new master with just a partial transfer.
23:15:52.104 Trying a partial resynchronization (request 4dcc1655253b0a3ed7ceb0e60be82d93a64923e7:7530).
23:15:52.104 Successful partial resynchronization with master.

$ redis-cli -p 6390 INFO stats | grep -E '^sync_(full|partial_ok)'
sync_full:2
sync_partial_ok:1
```

The new server loaded the RDB that 8.8.4 wrote, all 200 keys. Then it used the saved replication ID and offset to make a "cached master", the state a replica keeps about the primary it was following. With that, it asked 6390 for a partial resynchronization: `<replication id>:<offset + 1>`, meaning "send me everything after the byte I have". The primary accepted. Its counters show it: two full syncs, when the replicas first came up, and now one partial.

A partial resync only sends the writes the replica missed, so the restart is cheap. The primary keeps those writes in its replication backlog, and it can only serve a partial resync while the missed writes still fit in it:

```console runnable
$ redis-cli -p 6390 CONFIG GET repl-backlog-size
1) "repl-backlog-size"
2) "1048576"
```

That's 1 MB by default. If the replica stays down while more than that is written, it needs a full sync when it returns. On a primary that's written to heavily, raise `repl-backlog-size` before the upgrade, so it covers the longest restart you expect.

Upgrade 6392 the same way, and write an order while it's down:

```console runnable
$ redis-cli -p 6392 SHUTDOWN SAVE

$ redis-cli -p 6390 SET order:201 paid
OK

$ rlab server 6392 --replicaof 127.0.0.1 6390
server 6392

$ i=0; until redis-cli -p 6392 INFO replication | grep -q master_link_status:up || [ $i -ge 100 ]; do sleep 0.1; i=$((i+1)); done; redis-cli -p 6392 GET order:201
"paid"

$ redis-cli -p 6390 INFO stats | grep -E '^sync_(full|partial_ok)'
sync_full:2
sync_partial_ok:2
```

`order:201` was written while 6392 was stopped. It came to 6392 from the backlog, in the partial resync, which is the primary's second. Both replicas now run 8.10. The primary still runs 8.8, and it's the one server that clients write to.

## Hand the primary over with FAILOVER

`FAILOVER` (since 6.2.0) moves the primary role to one of the primary's replicas, and unless you add `FORCE`, it doesn't lose a write doing so. You send it to the primary. It answers `OK` straight away, and the hand-over runs in the background:

1. The primary pauses writes from clients, as `CLIENT PAUSE WRITE` would. Reads go on.
2. It waits until a replica has acknowledged its whole replication stream. With `TO`, it waits for that replica.
3. It turns itself into a replica. It keeps its data, so it can take the role back if the next step fails.
4. It sends the target a special `PSYNC FAILOVER` request, which tells it to become a primary.
5. Once the target accepts, it lets its clients go again.

`INFO replication` reports where it is in `master_failover_state`. `no-failover` means there's none. `waiting-for-sync` covers step 2, and `failover-in-progress` covers steps 3 and 4.

First, the requests it refuses:

```console runnable
$ redis-cli -p 6391 FAILOVER
(error) ERR FAILOVER is not valid when server is a replica.

$ redis-cli -p 6390 FAILOVER ABORT
(error) ERR No failover in progress.

$ redis-cli -p 6390 FAILOVER TO 127.0.0.1 6397
(error) ERR FAILOVER target HOST and PORT is not a replica.
```

You can only ask a primary to hand its role over. `ABORT` needs a failover that's running. `TO` needs one of the primary's replicas, given exactly as the primary lists it in `INFO replication`. A primary with no replicas at all answers `ERR FAILOVER requires connected replicas.`

### TIMEOUT: a ceiling on the pause

Step 2 is where the pause can drag on. A replica that's behind holds back every write until it catches up. `TIMEOUT` sets a limit in milliseconds, after which the primary gives up and goes back to normal. To see it, put 6391 to sleep for three seconds with `DEBUG SLEEP`, write while it sleeps, and ask for a failover to it that waits at most one second:

```console runnable
$ (redis-cli -p 6391 DEBUG SLEEP 3 > /dev/null &); sleep 0.3

$ redis-cli -p 6390 SET order:202 paid
OK

$ redis-cli -p 6390 FAILOVER TO 127.0.0.1 6391 TIMEOUT 1000
OK

$ redis-cli -p 6390 INFO replication | grep '^master_failover_state'
master_failover_state:waiting-for-sync

$ s=$(date +%s%N); redis-cli -p 6390 SET order:203 paid; echo "the SET waited $(( ($(date +%s%N) - s) / 1000000 )) ms"
OK
the SET waited 1074 ms

$ redis-cli -p 6390 INFO replication | grep -E '^(role|master_failover_state)'
role:master
master_failover_state:no-failover

$ grep FAILOVER /var/lib/rlab/6390/log | cut -d ' ' -f 5,7-
23:15:52.867 FAILOVER requested to 127.0.0.1:6391.
23:15:53.944 FAILOVER to 127.0.0.1:6391 aborted: Replica never caught up before timeout

$ redis-cli -p 6391 PING
PONG
```

The sleeping replica couldn't acknowledge `order:202`, so the primary sat in `waiting-for-sync`. The next `SET` was held for about a second. Then the timeout ran out, and the primary rolled back. The log says the replica "never caught up before timeout", the primary is still a primary, and the held `SET` went through. The `PING` at the end waits for 6391 to wake up, since `DEBUG SLEEP` blocks the whole server. Without `TIMEOUT`, the primary would wait as long as the replica took.

### ABORT: stopping it by hand

`FAILOVER ABORT` ends a failover that's running and returns the primary to normal. Try it on one with no timeout:

```console runnable
$ (redis-cli -p 6391 DEBUG SLEEP 3 > /dev/null &); sleep 0.3

$ redis-cli -p 6390 SET order:204 paid
OK

$ redis-cli -p 6390 FAILOVER TO 127.0.0.1 6391
OK

$ redis-cli -p 6390 INFO replication | grep '^master_failover_state'
master_failover_state:waiting-for-sync

$ redis-cli -p 6390 FAILOVER ABORT
OK

$ redis-cli -p 6390 INFO replication | grep -E '^(role|master_failover_state)'
role:master
master_failover_state:no-failover

$ grep FAILOVER /var/lib/rlab/6390/log | tail -2 | cut -d ' ' -f 5,7-
23:15:55.878 FAILOVER requested to 127.0.0.1:6391.
23:15:55.885 FAILOVER to 127.0.0.1:6391 aborted: Failover manually aborted

$ redis-cli -p 6391 PING
PONG
```

The log calls it a "manually aborted" failover. In `waiting-for-sync`, as here, an abort has no side effects: the primary never stopped being one. In `failover-in-progress` it's riskier. The old primary has already turned itself into a replica, and the target may have accepted `PSYNC FAILOVER` too. Aborting then can leave two primaries, and you have to pick the one with the latest data yourself. `REPLICAOF` is refused while a failover runs, so it can't get in the way.

### The hand-over

Now do it for real, with 6391 awake and caught up:

```console runnable
$ redis-cli -p 6390 FAILOVER TO 127.0.0.1 6391
OK

$ i=0; until [ "$(redis-cli -p 6391 ROLE | head -1)" = master ] && redis-cli -p 6390 INFO replication | grep -q master_link_status:up || [ $i -ge 100 ]; do sleep 0.1; i=$((i+1)); done; for p in 6390 6391 6392; do echo "$p: $(redis-cli -p $p INFO replication | grep -E '^(role|master_port)' | tr -d '\r' | paste -sd ' ')"; done
6390: role:slave master_port:6391
6391: role:master
6392: role:slave master_port:6390

$ grep -E 'FAILOVER requested|is synced|synthesize a cached master|Successful partial' /var/lib/rlab/6390/log | tail -4 | cut -d ' ' -f 5,7-
23:15:58.575 FAILOVER requested to 127.0.0.1:6391.
23:15:58.989 Failover target 127.0.0.1:6391 is synced, failing over.
23:15:58.989 Before turning into a replica, using my own master parameters to synthesize a cached master: I may be able to synchronize with the new master with just a partial transfer.
23:15:58.990 Successful partial resynchronization with master.

$ redis-cli -p 6390 INFO replication | grep -E '^(connected_slaves|slave[0-9])'
connected_slaves:1
slave0:ip=127.0.0.1,port=6392,state=online,offset=0,lag=1,io-thread=0
```

6391 is the primary now, and 6390 replicates from it. The log shows each step. The primary waited until 6391 had acknowledged its whole stream, which took under a second because 6391 was caught up, and then failed over. Before it became a replica, it turned its own replication state into a cached master. That let it resync partially from 6391, which kept the old replication ID as its second one.

6390 is still running 8.8, and it's now a replica of an 8.10 server: the arrangement that failed in the RDB test above. It works here, because a partial resync sends commands, not an RDB. Any full sync, after a backlog overflow or a restart without a saved RDB, would fail as 6398's did. Upgrade it next, before anything forces one.

`connected_slaves:1` on 6390 is 6392. `FAILOVER` only moves the primary's own role. The other replicas keep replicating from the old primary, so 6392 now gets its writes through two hops, 6391 to 6390 to 6392. Point it at the new primary:

```console runnable
$ redis-cli -p 6392 REPLICAOF 127.0.0.1 6391
OK

$ i=0; until [ "$(redis-cli -p 6392 INFO replication | grep -E '^(master_port|master_link_status)' | tr -d '\r' | paste -sd ' ')" = "master_port:6391 master_link_status:up" ] || [ $i -ge 100 ]; do sleep 0.1; i=$((i+1)); done; redis-cli -p 6391 INFO replication | grep -E '^(connected_slaves|slave[0-9])'
connected_slaves:2
slave0:ip=127.0.0.1,port=6390,state=online,offset=0,lag=1,io-thread=0
slave1:ip=127.0.0.1,port=6392,state=online,offset=0,lag=0,io-thread=0

$ redis-cli -p 6391 INFO stats | grep -E '^sync_(full|partial_ok)'
sync_full:0
sync_partial_ok:2

$ redis-cli -p 6391 INFO replication | grep -E '^master_replid'
master_replid:089d1e9743e5631bf672e4a6e99e27443e38cd9f
master_replid2:4dcc1655253b0a3ed7ceb0e60be82d93a64923e7
```

The offsets read 0 only because the replicas have just connected. A replica reports its offset once a second, with `REPLCONF ACK`.

Both moves were partial resyncs, 6390's and 6392's, and 6391 has done no full sync at all. When 6391 became a primary, it started a new replication ID, `master_replid`, and kept the old one as `master_replid2`. That's the `repl-id` from 6391's RDB earlier, and the stream both replicas were following, so it accepts their offsets in it.

## Upgrade the old primary

6390 is a replica now, so it's upgraded like the others:

```console runnable
$ redis-cli -p 6390 SHUTDOWN SAVE

$ rlab server 6390 --replicaof 127.0.0.1 6391
server 6390

$ i=0; until redis-cli -p 6390 INFO replication | grep -q master_link_status:up || [ $i -ge 100 ]; do sleep 0.1; i=$((i+1)); done; for p in 6390 6391 6392; do echo "$p $(redis-cli -p $p INFO server | grep '^redis_version' | tr -d '\r') $(redis-cli -p $p INFO replication | grep -E '^(role|master_port)' | tr -d '\r' | paste -sd ' ') keys=$(redis-cli -p $p DBSIZE)"; done
6390 redis_version:8.10.3 role:slave master_port:6391 keys=204
6391 redis_version:8.10.3 role:master keys=204
6392 redis_version:8.10.3 role:slave master_port:6391 keys=204

$ redis-cli -p 6391 INFO stats | grep -E '^sync_(full|partial_ok)'
sync_full:0
sync_partial_ok:3
```

Every server runs 8.10.3 with all 204 orders, and there wasn't a single full sync after the first two. That last check is the one the upgrade guide ends on, `INFO server` and its `redis_version`, plus a look at the data.

## Handing it back, with FORCE

Your clients still have 6390 in their configuration. A write sent there now gets a `READONLY` error, because it's a replica. With Sentinel, clients would ask where the primary is, as the [[sentinel]] module showed. Here, the simplest fix is to give the role back.

`FORCE` changes what happens when `TIMEOUT` runs out. It only works together with `TO` and `TIMEOUT`. Instead of rolling back, the primary goes ahead with the failover to that replica. The pause has a ceiling, and the failover still happens. Make 6390 lag again, and hand the role back with a one-second limit:

```console runnable
$ (redis-cli -p 6390 DEBUG SLEEP 3 > /dev/null &); sleep 0.3

$ redis-cli -p 6391 SET order:205 paid
OK

$ redis-cli -p 6391 FAILOVER TO 127.0.0.1 6390 TIMEOUT 1000 FORCE
OK

$ s=$(date +%s%N); redis-cli -p 6391 SET order:206 paid; echo "the SET waited $(( ($(date +%s%N) - s) / 1000000 )) ms"
(error) READONLY You can't write against a read only replica.
the SET waited 2695 ms

$ grep FAILOVER /var/lib/rlab/6391/log | cut -d ' ' -f 5,7-
23:15:59.580 FAILOVER requested to 127.0.0.1:6390.
23:16:00.612 FAILOVER to 127.0.0.1:6390 time out exceeded, failing over.

$ redis-cli -p 6390 GET order:205
"paid"

$ redis-cli -p 6390 SET order:206 paid
OK
```

After one second, the log says "time out exceeded, failing over". 6391 turned itself into a replica and sent `PSYNC FAILOVER` to 6390, which was still asleep. The `SET` of `order:206` was held all that time. When 6390 woke up and took the role, the `SET` was let go, to a server that was no longer a primary, so it failed with `READONLY`. A client in that position has to find the new primary and send the write again, which is what the second `SET` did.

`order:205` arrived because it was already in 6390's socket, waiting to be read, when 6390 went to sleep. `FORCE` skips the check that the target has every write. A target that's really behind becomes primary without the writes it never received, and when the old primary resyncs with it, those writes are gone. Use `FORCE` when a bounded pause matters more than the last few writes. Without it, a slow replica costs you a retry, not data.

6392 is chained again, this time under 6391. Point it at 6390, and check the final state:

```console runnable
$ redis-cli -p 6392 REPLICAOF 127.0.0.1 6390
OK

$ i=0; until [ "$(redis-cli -p 6392 INFO replication | grep -E '^(master_port|master_link_status)' | tr -d '\r' | paste -sd ' ')" = "master_port:6390 master_link_status:up" ] || [ $i -ge 100 ]; do sleep 0.1; i=$((i+1)); done; for p in 6390 6391 6392; do echo "$p $(redis-cli -p $p INFO server | grep '^redis_version' | tr -d '\r') $(redis-cli -p $p INFO replication | grep -E '^(role|master_port)' | tr -d '\r' | paste -sd ' ') keys=$(redis-cli -p $p DBSIZE)"; done
6390 redis_version:8.10.3 role:master keys=206
6391 redis_version:8.10.3 role:slave master_port:6390 keys=206
6392 redis_version:8.10.3 role:slave master_port:6390 keys=206

$ rlab stop
```

## With Sentinel, or a cluster

The order is the same everywhere: back up, replicas first, move the primary role, then upgrade the old primary. What changes is who moves the role.

When Sentinel watches the set, let Sentinel do the hand-over with `SENTINEL FAILOVER`, from the [[sentinel]] module. Sentinel then records the new primary in its configuration, and its clients follow. A plain `FAILOVER` would change the roles behind Sentinel's back. `SENTINEL FAILOVER` picks the replica itself, so steer it with `replica-priority`: a lower number wins, and 0 means never. Sentinels run the same `redis-server` binary. Upgrade them one at a time too, so a majority keeps running at every step.

In a cluster, the upgrade guide says to `SAVE` on every node, primaries and replicas both, then to upgrade one node at a time, starting with the replicas. Each shard moves its primary role with `CLUSTER FAILOVER`, run on a replica: the cluster's own version of `FAILOVER`. Redis Search isn't fully working until every primary is upgraded, and until then queries can fail or answer "Waiting for all nodes to connect". The guide ends with `redis-cli --cluster check` along with `INFO server`. The cluster modules later in the course run those commands.

```quiz
id: ru-order
question: "A primary and two replicas run Redis 8.8. You're moving them to 8.10, which writes a newer RDB format. Which order works?"
options:
  - "The primary first, so the replicas get the new features from it"
  - text: "The replicas one at a time, then move the primary role to an upgraded replica, then the old primary"
    correct: true
  - "All three at once, from a backup"
  - "Any order, since replication sends commands"
explain: "An 8.8 replica can't load the version 15 RDB an 8.10 primary sends in a full sync. Upgraded replicas read the older format, so they go first, and the primary goes last, after its role has moved."
```

```quiz
id: ru-partial
question: "A replica is stopped with SHUTDOWN SAVE and started on the new binary with the same folder and replicaof. Why does it resync partially rather than fully?"
options:
  - "The new binary always tries a partial resync first"
  - text: "The RDB it saved carries repl-id and repl-offset, so it can ask the primary for just the bytes after its offset"
    correct: true
  - "The primary remembers each replica by its port"
  - "SHUTDOWN SAVE sends the primary a checkpoint"
explain: "The replica rebuilds a cached master from the replication ID and offset in its RDB, and asks for a partial resync from there. The primary serves it from its backlog."
```

```quiz
id: ru-backlog
question: "A replica is down for its upgrade while the primary takes 5 MB of writes. repl-backlog-size is at its default. What happens when the replica comes back?"
options:
  - "A partial resync, since the replica has a saved offset"
  - text: "A full sync, because the writes it missed no longer fit in the 1 MB backlog"
    correct: true
  - "The replica refuses to start"
  - "The primary blocks writes until the replica returns"
explain: "A partial resync can only send what's still in the backlog. Raise repl-backlog-size before an upgrade so it covers the longest restart."
```

```quiz
id: ru-states
question: "During FAILOVER, which master_failover_state means the primary has already turned itself into a replica?"
options:
  - "waiting-for-sync"
  - text: "failover-in-progress"
    correct: true
  - "no-failover"
  - "paused"
explain: "waiting-for-sync means it's still a primary, waiting for the target to catch up. failover-in-progress means it has demoted itself and is handing the role to the target."
```

```quiz
id: ru-hold
question: "FAILOVER TO 127.0.0.1 6391 TIMEOUT 1000 runs while 6391 is a few seconds behind. What happens to writes sent to the primary?"
options:
  - "They fail with READONLY at once"
  - text: "They're held for up to a second; then the failover rolls back and they go through"
    correct: true
  - "They go to 6391 instead"
  - "They're lost"
explain: "The primary pauses writes while it waits for the target. When the timeout ends without the target catching up, it rolls back, and the held writes run on the primary."
```

```quiz
id: ru-force
question: "What does FORCE add to FAILOVER TO host port TIMEOUT ms?"
options:
  - "It skips the write pause"
  - "It lets FAILOVER run on a replica"
  - text: "When the timeout runs out, the failover goes ahead to that replica instead of rolling back, even if it's behind"
    correct: true
  - "It makes the failover wait for every replica"
explain: "FORCE caps the pause and still fails over. If the target never received some writes, they're lost."
```

```quiz
id: ru-chain
question: "A primary had replicas A and B. FAILOVER TO A succeeds. Where does B replicate from now?"
options:
  - "From A, automatically"
  - text: "From the old primary, now a replica of A, until you run REPLICAOF on B"
    correct: true
  - "From nowhere, until it restarts"
  - "From both"
explain: "FAILOVER only moves the primary's own role. Other replicas stay attached to the old primary, which makes them chained replicas."
```

```quiz
id: ru-abort
question: "When is FAILOVER ABORT safe to run?"
options:
  - "Only after the failover has finished"
  - text: "In waiting-for-sync, where it has no side effects; in failover-in-progress it can leave two primaries"
    correct: true
  - "Always, since the primary keeps its data"
  - "Never on a primary with replicas"
explain: "Before the primary demotes itself, aborting just ends the wait. After that, the target may already have taken the role."
```

```task
id: ru-replica
title: Upgrade a replica without a full sync
goal: |
  An 8.8 primary on 6390 has an 8.8 replica on 6391 and 100 orders. Move 6391 to the lab's own Redis binary, `/usr/bin/redis-server`, keeping it a replica of 6390 (`127.0.0.1 6390`) and its data in `/var/lib/rlab/6391`. Its return must be a partial resync: 6390 must count no full sync beyond the first.
setup: |
  rlab stop > /dev/null 2>&1
  rlab server --old 6390 > /dev/null
  rlab server --old 6391 --replicaof 127.0.0.1 6390 > /dev/null
  for i in $(seq 1 100); do echo "SET order:$i paid"; done | redis-cli -p 6390 > /dev/null
  i=0; until redis-cli -p 6391 INFO replication | grep -q master_link_status:up || [ $i -ge 200 ]; do sleep 0.1; i=$((i+1)); done
hints:
  - "A replica saves its replication ID and offset in its RDB when it shuts down with `SHUTDOWN SAVE`."
  - "`rlab server <port> ...` starts the new binary, `rlab server --old <port> ...` the old one. Arguments after the port go to the server."
checks:
  - name: 6391 runs the lab's own version
    run: '[ "$(redis-cli -p 6391 INFO server | tr -d "\r" | sed -n "s/^redis_version://p")" = "$(redis-server --version | sed "s/.* v=\([^ ]*\) .*/\1/")" ] && echo same'
    expect: same
  - name: 6391 replicates from 6390, with its link up
    run: redis-cli -p 6391 INFO replication | tr -d '\r' | grep -E '^(master_port|master_link_status):'
    expect: |
      master_port:6390
      master_link_status:up
    within: 15
  - name: it has all 100 orders
    run: redis-cli -p 6391 DBSIZE
    expect: "100"
  - name: 6390 did one full sync and one partial
    run: redis-cli -p 6390 INFO stats | tr -d '\r' | grep -E '^sync_(full|partial_ok):'
    expect: |
      sync_full:1
      sync_partial_ok:1
solution: |
  redis-cli -p 6391 SHUTDOWN SAVE
  rlab server 6391 --replicaof 127.0.0.1 6390
```

```task
id: ru-handover
title: Hand the primary to the upgraded replica
goal: |
  6390 runs 8.8 as the primary, with an upgraded replica on 6391 and an 8.8 replica on 6392. Move the primary role to 6391 with `FAILOVER`, so that 6390 becomes its replica, and make 6392 replicate from 6391 directly.
setup: |
  rlab stop > /dev/null 2>&1
  rlab server --old 6390 > /dev/null
  rlab server 6391 --replicaof 127.0.0.1 6390 > /dev/null
  rlab server --old 6392 --replicaof 127.0.0.1 6390 > /dev/null
  for i in $(seq 1 100); do echo "SET order:$i paid"; done | redis-cli -p 6390 > /dev/null
  i=0; until [ "$(redis-cli -p 6390 INFO replication | grep -c 'state=online')" = 2 ] || [ $i -ge 200 ]; do sleep 0.1; i=$((i+1)); done
hints:
  - "`FAILOVER TO <host> <port>` goes to the primary, with the replica's address as `INFO replication` lists it."
  - "`FAILOVER` doesn't move the other replicas. `REPLICAOF <host> <port>` does."
checks:
  - name: 6391 is the primary
    run: redis-cli -p 6391 ROLE | head -1
    expect: master
    within: 15
  - name: 6390 handed it over with FAILOVER
    run: grep -o 'FAILOVER requested to 127.0.0.1:6391' /var/lib/rlab/6390/log | head -1
    expect: FAILOVER requested to 127.0.0.1:6391
  - name: 6390 and 6392 both replicate from 6391
    run: 'for p in 6390 6392; do echo "$p $(redis-cli -p $p INFO replication | tr -d "\r" | grep -E "^(master_port|master_link_status):" | paste -sd " ")"; done'
    expect: |
      6390 master_port:6391 master_link_status:up
      6392 master_port:6391 master_link_status:up
    within: 15
  - name: 6391 has the orders
    run: redis-cli -p 6391 DBSIZE
    expect: "100"
solution: |
  redis-cli -p 6390 FAILOVER TO 127.0.0.1 6391
  i=0; until [ "$(redis-cli -p 6391 ROLE | head -1)" = master ] || [ $i -ge 100 ]; do sleep 0.1; i=$((i+1)); done
  redis-cli -p 6392 REPLICAOF 127.0.0.1 6391
```

```task
id: ru-timeout
title: A failover that rolls back
goal: |
  6390 is a primary with a replica on 6391. Make a failover to 6391 roll back on its own: put 6391 to sleep for a few seconds, write a key to 6390, and ask for a failover to 6391 that waits no more than 500 milliseconds. 6390's log must record that the replica never caught up, and 6390 must still be the primary.
setup: |
  rlab stop > /dev/null 2>&1
  rlab server 6390 > /dev/null
  rlab server 6391 --replicaof 127.0.0.1 6390 > /dev/null
  i=0; until redis-cli -p 6391 INFO replication | grep -q master_link_status:up || [ $i -ge 200 ]; do sleep 0.1; i=$((i+1)); done
hints:
  - "`(redis-cli -p 6391 DEBUG SLEEP 3 > /dev/null &)` puts 6391 to sleep without holding your terminal."
  - "Write while it sleeps, so the primary is ahead of it, then `FAILOVER TO 127.0.0.1 6391 TIMEOUT 500` on 6390."
checks:
  - name: the failover rolled back at its timeout
    run: "grep -o 'aborted: Replica never caught up before timeout' /var/lib/rlab/6390/log | head -1"
    expect: "aborted: Replica never caught up before timeout"
    within: 10
  - name: 6390 is still the primary, with no failover running
    run: redis-cli -p 6390 INFO replication | tr -d '\r' | grep -E '^(role|master_failover_state):'
    expect: |
      role:master
      master_failover_state:no-failover
solution: |
  (redis-cli -p 6391 DEBUG SLEEP 3 > /dev/null &); sleep 0.3
  redis-cli -p 6390 SET order:1 paid
  redis-cli -p 6390 FAILOVER TO 127.0.0.1 6391 TIMEOUT 500
```
