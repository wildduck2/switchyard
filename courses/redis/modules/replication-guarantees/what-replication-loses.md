---
id: what-replication-loses
title: What asynchronous replication loses
summary: "Lose an acknowledged write on purpose: cut a primary off from its replica, write to it, promote the replica, and watch the write vanish when the old primary rejoins. Then bound the loss with min-replicas-to-write, and see how a primary with persistence off that restarts empty wipes its replicas too."
minutes: 40
objectives:
  - Explain why a write the primary acknowledged can be lost in a failover
  - Follow a split brain, two primaries at once, and say which writes survive it
  - Make a primary refuse writes when its replicas fall behind, with min-replicas-to-write and min-replicas-max-lag
  - Explain why a primary with persistence off must not restart on its own
sources:
  - title: "Redis replication"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/replication/
  - title: "Redis configuration file example"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/config-file/
---

## Acknowledged is not replicated

When a client sends a write, the primary executes it, answers the client, and sends the write on to its replicas. It does not wait for them. That is what **asynchronous** replication means, and it is why replication costs a write almost nothing: the client's answer never waits on a network round trip to another machine.

The price is a window. Between the moment the primary answers and the moment a replica has the write, the write exists on one machine only. If that machine dies inside the window and a replica takes over, the write is gone, even though the client was told it succeeded. On a healthy network the window is a millisecond or so. When the network between the primary and its replicas breaks, it lasts as long as the break does.

This lesson makes that happen on purpose, then looks at what narrows the window. The next lesson covers `WAIT` and `WAITAOF`, which let a client wait for its own writes to reach replicas or disks.

## A write lost in a failover

Two private servers, a primary on 6390 and its replica on 6391, keep the demonstration away from the lab server:

```console runnable
$ rlab server 6390; rlab server 6391 --replicaof 127.0.0.1 6390; i=0; until redis-cli -p 6391 INFO replication | grep -q master_link_status:up || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done
server 6390
server 6391

$ redis-cli -p 6390 SET order:41 paid
OK

$ i=0; until [ "$(redis-cli -p 6391 GET order:41)" = paid ] || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done; redis-cli -p 6391 GET order:41
"paid"
```

Order 41 is on both. Now the link between them breaks. Here the primary stops listening on 127.0.0.1, the address its replica connects to, and listens on 127.0.0.2 instead, another address on the same loopback interface; then it closes the replica's connection. The replica keeps trying 127.0.0.1 and is refused, exactly as if a network fault had cut it off. Clients that can still reach the primary, here through 127.0.0.2, carry on writing:

```console runnable
$ redis-cli -p 6390 CONFIG SET bind 127.0.0.2
OK

$ redis-cli -h 127.0.0.2 -p 6390 CLIENT KILL TYPE replica
(integer) 1

$ redis-cli -h 127.0.0.2 -p 6390 SET order:42 paid
OK

$ redis-cli -p 6391 INFO replication | grep -E '^master_link_status:'
master_link_status:down
```

The client was told order 42 is stored, and it is, on 6390 only. From the replica's side the primary has gone silent, which is what a dead primary looks like too. So it gets promoted, the usual answer to a primary that stopped answering (Sentinel, two modules on, does this on its own), and the application carries on with the new primary:

```console runnable
$ redis-cli -p 6391 REPLICAOF NO ONE
OK

$ redis-cli -p 6391 SET order:43 paid
OK

$ redis-cli -p 6391 GET order:42
(nil)

$ redis-cli -h 127.0.0.2 -p 6390 GET order:42
"paid"
```

There are two primaries now, each with a write the other lacks. That is a **split brain**: the old primary is alive, just cut off, and any client that still reaches it keeps writing to it.

## Healing the split

When the network heals, the old primary has to become a replica of the new one; Sentinel does this to a returning primary automatically. Here it listens on all its addresses again, `* -::*` being the default for a server started without a configuration file, and follows 6391:

```console runnable
$ redis-cli -h 127.0.0.2 -p 6390 CONFIG SET bind '* -::*'
OK

$ redis-cli -p 6390 REPLICAOF 127.0.0.1 6391; i=0; until redis-cli -p 6390 INFO replication | grep -q master_link_status:up || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done
OK

$ redis-cli -p 6390 GET order:42
(nil)

$ redis-cli -p 6390 GET order:43
"paid"

$ grep -E 'Partial resynchronization not accepted|Full resync requested' /var/lib/rlab/6391/log | head -2 | cut -d ' ' -f 1,5- | cut -c 1-150
27493:M 20:37:27.760 * Partial resynchronization not accepted: Requested offset for second ID was 98, but I can reply up to 61
27493:M 20:37:27.760 * Full resync requested by replica 127.0.0.1:6390 (rdb-channel)
```

Order 42 is gone from everywhere. The old primary asked 6391 to continue the history they shared, from offset 98. But 6391 shares that history only up to offset 61, where it was promoted and kept the old ID as its secondary one; the bytes from 61 to 98 are order 42, written on the other side of the split. So 6391 refused the partial resync and sent a full copy. A full sync replaces the replica's data: 6390 flushed everything it had, order 42 with it, and loaded 6391's.

That is the rule for every failover with asynchronous replication: **the promoted replica's data wins, and every write it never received is lost**, whether the old primary crashed or was only cut off. A client that got `OK` has no way to tell, afterwards, that its write did not survive.

```console runnable
$ rlab stop
```

## Bounding the loss: min-replicas-to-write

The split brain lost one write because the cut-off primary kept accepting them. Two settings make a primary stop doing that when it loses touch with its replicas:

- `min-replicas-to-write N`: refuse writes unless at least N replicas are connected and **good**.
- `min-replicas-max-lag S`: a replica is good if its last acknowledgement arrived no more than S seconds ago.

Replicas acknowledge once a second (with `REPLCONF ACK`, carrying their offset), so a replica that falls more than S seconds silent stops counting. Both settings default to off: `min-replicas-to-write` is 0 and `min-replicas-max-lag` is 10. They have old names too, `min-slaves-to-write` and `min-slaves-max-lag`:

```console runnable
$ redis-cli CONFIG GET 'min-*' | paste - - | sort
min-replicas-max-lag	10
min-replicas-to-write	0
min-slaves-max-lag	10
min-slaves-to-write	0
```

Give the lab server a replica and require it, with a lag of 2 seconds so the demonstration is quick:

```console runnable
$ rlab replicas 1
replica 6380

$ redis-cli CONFIG SET min-replicas-to-write 1
OK

$ redis-cli CONFIG SET min-replicas-max-lag 2
OK

$ redis-cli INFO replication | grep -E '^(min_slaves_good_slaves|slave0):'
min_slaves_good_slaves:1
slave0:ip=127.0.0.1,port=6380,state=online,offset=14,lag=0,io-thread=0
```

`min_slaves_good_slaves` appears in `INFO replication` only while `min-replicas-to-write` is set: the count of replicas that are good right now. `lag` in the `slave0` line is the number of seconds since that replica's last acknowledgement.

To make the replica fall silent without breaking its connection, freeze it: `kill -STOP` stops a process where it is, the way an overloaded or swapping machine stops answering. Its connection stays open, so this is what a hung replica looks like rather than a cut network:

```console runnable
$ kill -STOP $(cat /var/lib/rlab/6380/pid)

$ i=0; until redis-cli INFO replication | grep -q '^min_slaves_good_slaves:0' || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done; redis-cli INFO replication | grep -E '^(min_slaves_good_slaves|slave0):'
min_slaves_good_slaves:0
slave0:ip=127.0.0.1,port=6380,state=online,offset=14,lag=3,io-thread=0

$ redis-cli SET order:44 paid
(error) NOREPLICAS Not enough good replicas to write.

$ redis-cli EVAL "return redis.call('SET', 'order:44', 'paid')" 0
(error) NOREPLICAS Not enough good replicas to write. script: d84b0508934e90f884bd476aa0e465c6bde79edd, on @user_script:1.

$ redis-cli HGET user:178 name
"Hana Fischer"
```

The replica is still listed as `online`, but its lag passed 2 seconds and it no longer counts. The primary refuses every write, from a command or from a script, with `NOREPLICAS`; reads go on as before. Wake the replica and writes come back within a second, at its next acknowledgement:

```console runnable
$ kill -CONT $(cat /var/lib/rlab/6380/pid)

$ i=0; until redis-cli INFO replication | grep -q '^min_slaves_good_slaves:1' || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done; redis-cli SET order:44 paid
OK
```

What the setting buys, and what it doesn't:

- **It bounds the loss, it doesn't end it.** A primary cut off from its replicas still accepts writes for up to `min-replicas-max-lag` seconds, until their silence counts. Those writes can be lost exactly as order 42 was. With a lag of 10, a split brain can cost about 10 seconds of writes rather than all of them until someone notices.
- **It trades availability for it.** With `min-replicas-to-write 1` and one replica, a replica restart or a slow replica stops every write. Set N below the number of replicas you run, so that losing one doesn't stop the service.
- **It measures acknowledgements, not data.** A good replica acknowledged recently; it may still be a few writes behind. `WAIT`, in the next lesson, waits for particular writes.

Turn it off again and stop the replica:

```console runnable
$ redis-cli CONFIG SET min-replicas-to-write 0
OK

$ redis-cli CONFIG SET min-replicas-max-lag 10
OK

$ rlab stop
```

## A primary that restarts empty

rlab's servers run with persistence off, `--save ''` and `--appendonly no`: they keep nothing on disk. That is a fair choice for a cache, and the Redis docs call out one way it destroys data in a replicated set. Load some data into a primary with a replica:

```console runnable
$ rlab server 6390; rlab server 6391 --replicaof 127.0.0.1 6390; i=0; until redis-cli -p 6391 INFO replication | grep -q master_link_status:up || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done
server 6390
server 6391

$ seq 1 500 | awk '{ print "SET acct:" $1 " " $1 }' | redis-cli -p 6390 > /dev/null

$ i=0; until [ "$(redis-cli -p 6391 DBSIZE)" = 500 ] || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done; redis-cli -p 6391 DBSIZE
(integer) 500
```

The primary crashes, and a supervisor (systemd, a container's restart policy) starts it again at once, as supervisors do. `SHUTDOWN NOSAVE` stands in for the crash, and `rlab server 6390` for the supervisor:

```console runnable
$ redis-cli -p 6390 SHUTDOWN NOSAVE

$ rlab server 6390
server 6390

$ redis-cli -p 6390 DBSIZE
(integer) 0
```

The primary is back, empty: it had nothing on disk to load. And the replica, which still had all 500 keys, reconnects to it:

```console runnable
$ i=0; until [ "$(redis-cli -p 6391 DBSIZE)" = 0 ] || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done; redis-cli -p 6391 DBSIZE
(integer) 0

$ grep -E 'Trying a partial|Flushing old data|Done loading' /var/lib/rlab/6391/log | tail -3 | cut -d ' ' -f 1,5- | cut -c 1-150
28072:S 20:37:47.668 * Trying a partial resynchronization (request a8fc608f55faef308f27ff291ec0e6b040bb5918:17845).
28072:S 20:37:52.810 * MASTER <-> REPLICA sync: Flushing old data
28072:S 20:37:52.811 * Done loading RDB, keys loaded: 0, keys expired: 0.
```

The replica asked to continue the old history, with the old replication ID and offset 17,845. The restarted primary has a new ID and no memory of the old one, so the replica got a full sync, five seconds later (the diskless sync delay), and a full sync flushes the replica's data and loads the primary's: nothing. The copy that would have saved the data was destroyed by the very mechanism meant to keep it.

The docs' advice: on a primary with persistence off, **turn off automatic restarts**, so that a crash is followed by a failover to a replica (which has the data) rather than by an empty primary. Better still, turn persistence on in the primary; the persistence modules showed what it costs. Sentinel, which watches for a dead primary, may not notice one that restarts in less time than it takes to declare it down.

```console runnable
$ rlab stop
```

## What to take from this

- Replication is asynchronous: an acknowledged write can be lost when a replica is promoted, and the promoted replica's data is what survives.
- A split brain, an old primary still taking writes while cut off, loses every write it took: it full-syncs from the new primary when it rejoins.
- `min-replicas-to-write` and `min-replicas-max-lag` make a cut-off primary stop accepting writes after the lag, which bounds the loss to about that many seconds.
- A primary with persistence off must not restart automatically: an empty primary empties its replicas.

## Practice

```quiz
id: wl-ack
question: When does a primary answer `OK` to a client's `SET`?
options:
  - After every replica has acknowledged it
  - After at least one replica has acknowledged it
  - text: After executing it itself, before the replicas have it
    correct: true
  - After writing it to the AOF on disk
explain: Replication is asynchronous. The write is sent on to the replicas after the answer.
```

```quiz
id: wl-crash
question: A client gets `OK` for a write, the primary crashes a millisecond later, and its replica is promoted. Is the write on the new primary?
options:
  - Yes, an acknowledged write is always on the replicas
  - text: Not necessarily. If the replica hadn't received it yet, it is lost
    correct: true
  - Yes, the replica fetches it from the dead primary's disk
  - No, a promotion always discards the last second of writes
explain: The promoted replica has what it had received, and nothing else survives.
```

```quiz
id: wl-split
question: An old primary was cut off from its replicas but kept taking writes from some clients. Meanwhile a replica was promoted. When the old primary rejoins as a replica of the new one, what happens to the writes it took while cut off?
options:
  - They are merged into the new primary
  - They are sent to the new primary in the partial resync
  - text: They are discarded. Its history differs from the new primary's, so it takes a full sync, which replaces its data
    correct: true
  - The old primary refuses to become a replica until they are replicated
explain: The new primary's data wins. A full sync flushes the replica's data and loads the primary's.
```

```quiz
id: wl-minrep
question: "A primary has `min-replicas-to-write 1` and `min-replicas-max-lag 10`. When does it refuse writes?"
options:
  - When it has fewer than 10 replicas
  - When a write has not reached a replica within 10 seconds
  - text: When no replica has acknowledged within the last 10 seconds
    correct: true
  - Never. These settings only log a warning
explain: A replica counts as good while its last acknowledgement is at most 10 seconds old, and replicas acknowledge every second.
```

```quiz
id: wl-bound
question: With `min-replicas-to-write 1` and `min-replicas-max-lag 10`, can a split brain still lose writes?
options:
  - No, the primary refuses every write a replica hasn't received
  - text: Yes, up to about 10 seconds of them. The cut-off primary keeps accepting writes until its replicas' silence passes the lag
    correct: true
  - Yes, but only writes made by scripts
  - No, the replicas fetch the missing writes when the network heals
explain: The settings bound the loss to about the lag. They don't remove it.
```

```quiz
id: wl-noreplicas
question: A primary answers `NOREPLICAS Not enough good replicas to write.` What still works on it?
options:
  - Nothing until a replica returns
  - Writes from Lua scripts
  - text: Reads
    correct: true
  - Writes to keys that already exist
explain: Only writes are refused, from commands and from scripts alike.
```

```quiz
id: wl-lag
question: "In `slave0:ip=127.0.0.1,port=6380,state=online,offset=4120,lag=3`, what does `lag=3` mean?"
options:
  - The replica is 3 writes behind
  - The replica is 3 bytes behind
  - text: The replica's last acknowledgement arrived 3 seconds ago
    correct: true
  - The replica has been connected for 3 seconds
explain: Replicas acknowledge once a second, so a lag above 1 or 2 means the replica stopped answering.
```

```quiz
id: wl-empty
question: A primary runs with persistence off and is restarted automatically after a crash. What happens to its replicas?
options:
  - They keep their data and the primary copies it back from them
  - text: They reconnect, take a full sync from the empty primary, and lose their data too
    correct: true
  - They refuse to follow a primary with a new replication ID
  - One of them is promoted automatically
explain: A full sync replaces the replica's data with the primary's, empty or not. Turn off automatic restarts, or turn persistence on.
```

```task
id: wl-task
title: Writes only with a replica
goal: |
  The lab server on 6379 has one replica, on 6380. Make 6379 refuse writes whenever no replica has acknowledged it within the last 5 seconds. Leave the replica running.
setup: |
  kill -CONT $(cat /var/lib/rlab/*/pid 2>/dev/null) 2>/dev/null
  rlab stop > /dev/null 2>&1
  redis-cli CONFIG SET min-replicas-to-write 0 > /dev/null
  redis-cli CONFIG SET min-replicas-max-lag 10 > /dev/null
  rlab replicas 1 > /dev/null
hints:
  - "Two settings: how many good replicas, and how old an acknowledgement may be."
  - "`CONFIG SET min-replicas-to-write 1` and `CONFIG SET min-replicas-max-lag 5`"
checks:
  - name: 6379 needs one good replica
    run: redis-cli CONFIG GET min-replicas-to-write
    expect: |
      min-replicas-to-write
      1
  - name: a replica is good for 5 seconds
    run: redis-cli CONFIG GET min-replicas-max-lag
    expect: |
      min-replicas-max-lag
      5
  - name: the replica counts as good, so writes go through
    run: redis-cli INFO replication | tr -d '\r' | grep '^min_slaves_good_slaves:'
    expect: "min_slaves_good_slaves:1"
    within: 10
solution: |
  redis-cli CONFIG SET min-replicas-to-write 1
  redis-cli CONFIG SET min-replicas-max-lag 5
```
