---
id: the-cluster-bus
title: The cluster bus
summary: "Every node talks to every other over a second port, the cluster bus. Read what each node knows from it: its ID and shard ID, every field of CLUSTER NODES, the shards, slots and replicas, the counters in CLUSTER INFO and the links in CLUSTER LINKS. Find the busiest slots with CLUSTER SLOT-STATS, new in Redis 8.2. Then pause a replica and watch the others mark it failing, then clear it."
minutes: 40
objectives:
  - Say what travels on the cluster bus, and on which port
  - Read every field of CLUSTER NODES, and the views CLUSTER SHARDS, SLOTS and REPLICAS give of the same table
  - Read CLUSTER INFO and CLUSTER LINKS, and rank a node's slots with CLUSTER SLOT-STATS
  - Explain how a node goes from PFAIL to FAIL, and see it happen
sources:
  - title: "Redis cluster specification"
    url: https://redis.io/docs/latest/operate/oss_and_stack/reference/cluster-spec/
  - title: "CLUSTER NODES"
    url: https://redis.io/docs/latest/commands/cluster-nodes/
  - title: "CLUSTER SHARDS"
    url: https://redis.io/docs/latest/commands/cluster-shards/
  - title: "CLUSTER INFO"
    url: https://redis.io/docs/latest/commands/cluster-info/
  - title: "CLUSTER LINKS"
    url: https://redis.io/docs/latest/commands/cluster-links/
  - title: "CLUSTER SLOT-STATS"
    url: https://redis.io/docs/latest/commands/cluster-slot-stats/
---

## Two ports

Start a cluster of three primaries with a replica each. The two settings after the counts go to every node: slot statistics, which the end of this lesson reads, and a node timeout of 3 seconds instead of 15, so a failure shows sooner. Write some keys:

```console runnable
$ rlab stop

$ rlab cluster 3 1 --cluster-slot-stats-enabled yes --cluster-node-timeout 3000
cluster 7000-7005: 3 primaries, replicas for each: 1

$ for i in $(seq 1 30); do redis-cli -c -p 7000 SET user:$i x > /dev/null; done

$ ss -ltn | grep -E ':(7000|17000) '
LISTEN 0      511          0.0.0.0:7000       0.0.0.0:*   
LISTEN 0      511          0.0.0.0:17000      0.0.0.0:*   
LISTEN 0      511             [::]:7000          [::]:*   
LISTEN 0      511             [::]:17000         [::]:*   
```

Each node listens on two ports. Clients use 7000. The other nodes use 17000, the **cluster bus**, a binary protocol that clients never speak. A firewall between nodes has to let both through. Every node keeps a connection to every other node, so the nodes form a full mesh. The messages on the bus are:

- `PING` and `PONG`, the heartbeats. Each carries the sender's ID, its config epoch and the highest epoch it has seen, its flags, the slots it serves, its replication offset, and a gossip section with what it knows of a few other nodes.
- `MEET`, a `PING` that makes the receiver accept a node it doesn't know.
- `FAIL`, which tells every node that a node has failed.
- `UPDATE`, which tells a node that its view of some slots is out of date.
- `PUBLISH`, which carries every pub/sub message to every node. The [[cluster-failures-and-limits]] module compares it with sharded pub/sub.
- Messages that modules send to each other.

A node pings a few nodes at random every second, and any node it hasn't heard from in half the node timeout. Although every node is linked to every other, the gossip sections let each node learn about all the others while pinging only a few of them, so the traffic stays manageable as the cluster grows.

## Who a node is

```console runnable
$ redis-cli -p 7000 CLUSTER MYID
"1ad00d0275f1496625d2c60314ce0c123b5268e5"

$ redis-cli -p 7000 CLUSTER MYSHARDID
"df33179c364fcf9bdc0827fb6e820d6ef95c1bb0"

$ r=$(redis-cli -p 7000 CLUSTER REPLICAS $(redis-cli -p 7000 CLUSTER MYID) | awk '{print substr($2, 11, 4)}'); echo "7000's replica: $r"
7000's replica: 7003

$ redis-cli -p $r CLUSTER MYSHARDID
"df33179c364fcf9bdc0827fb6e820d6ef95c1bb0"
```

`CLUSTER MYID` gives the node's ID. `CLUSTER MYSHARDID`, from Redis 7.2, gives the ID of its shard, a primary and its replicas, which share one shard ID. A shard ID survives a failover, when a replica takes over the primary's slots, so it names the data rather than the server that happens to serve it.

## CLUSTER NODES, field by field

```console runnable
$ redis-cli -p 7000 CLUSTER NODES
c88d06e25d55c254517f47d2414b62e5a1baa80c 127.0.0.1:7003@17003 slave 1ad00d0275f1496625d2c60314ce0c123b5268e5 0 1794614649457 1 connected
6a6a4ac4acefd91e93fb9df743ccd7b6490e6d2d 127.0.0.1:7001@17001 master - 0 1794614649965 2 connected 5461-10922
09e59076e810ceb1b479a5157617d24b19516bea 127.0.0.1:7005@17005 slave 43e97191e1e4e55e02c82e5b4e4bc096289dcbad 0 1794614649000 3 connected
43e97191e1e4e55e02c82e5b4e4bc096289dcbad 127.0.0.1:7002@17002 master - 0 1794614649559 3 connected 10923-16383
f6100d857110cdbcb662541a1f417f6f9a34baac 127.0.0.1:7004@17004 slave 6a6a4ac4acefd91e93fb9df743ccd7b6490e6d2d 0 1794614649000 2 connected
1ad00d0275f1496625d2c60314ce0c123b5268e5 127.0.0.1:7000@17000 myself,master - 0 0 1 connected 0-5460
```

Every line is one node, as the node you asked sees it:

1. The node ID.
2. The address: IP, client port, `@` and the bus port. A hostname follows after a comma, when one is set with `cluster-announce-hostname`.
3. The flags. `myself` marks the node that answered, and `master` or `slave` gives the role. Others appear when something is wrong: `fail?` when this node can't reach that one, `fail` when the cluster agrees it has failed, `handshake` while two nodes are first meeting, `noaddr` when the address is unknown, and `nofailover` on a replica that will never take over its primary.
4. For a replica, its primary's ID. For a primary, `-`.
5. When this node sent the last ping still waiting for its pong, in Unix milliseconds, or 0 when none is waiting.
6. When the last pong arrived, in Unix milliseconds. The line for `myself` shows 0.
7. The config epoch. A replica shows its primary's.
8. The link state of the bus connection to that node: `connected` or `disconnected`.
9. The slots a primary serves, as ranges and single slots. During a move, a slot can also appear as `[slot->-ID]`, migrating to another node, or `[slot-<-ID]`, importing from one. The [[resharding]] module, later in this part, makes those.

`nodes.conf` holds the same lines, plus the hostname, TLS port and shard ID in the address field.

## The same table, three other ways

`CLUSTER REPLICAS` lists a primary's replicas, in the same format. `CLUSTER SLAVES` is its old name, deprecated since Redis 5.0:

```console runnable
$ redis-cli -p 7000 CLUSTER REPLICAS $(redis-cli -p 7000 CLUSTER MYID)
1) "c88d06e25d55c254517f47d2414b62e5a1baa80c 127.0.0.1:7003@17003 slave 1ad00d0275f1496625d2c60314ce0c123b5268e5 0 1794614649457 1 connected"

$ redis-cli -p 7000 CLUSTER SLAVES $(redis-cli -p 7000 CLUSTER MYID)
1) "c88d06e25d55c254517f47d2414b62e5a1baa80c 127.0.0.1:7003@17003 slave 1ad00d0275f1496625d2c60314ce0c123b5268e5 0 1794614649457 1 connected"

$ redis-cli -p 7000 CLUSTER REPLICAS $(redis-cli -p $r CLUSTER MYID)
(error) ERR The specified node is not a master
```

Asked for a replica's replicas, it refuses. `CLUSTER SHARDS`, from Redis 7.0, groups the table by shard. It's what cluster clients read to learn which node serves which slot:

```console runnable
$ redis-cli -p 7000 CLUSTER SHARDS
1) 1) "slots"
   2) 1) (integer) 5461
      2) (integer) 10922
   3) "nodes"
   4) 1)  1) "id"
          2) "6a6a4ac4acefd91e93fb9df743ccd7b6490e6d2d"
          3) "port"
          4) (integer) 7001
          5) "ip"
          6) "127.0.0.1"
          7) "endpoint"
          8) "127.0.0.1"
          9) "role"
         10) "master"
         11) "replication-offset"
         12) (integer) 250
         13) "health"
         14) "online"
      2)  1) "id"
          2) "f6100d857110cdbcb662541a1f417f6f9a34baac"
          3) "port"
          4) (integer) 7004
          5) "ip"
          6) "127.0.0.1"
          7) "endpoint"
          8) "127.0.0.1"
          9) "role"
         10) "replica"
         11) "replication-offset"
         12) (integer) 0
         13) "health"
         14) "loading"
2) 1) "slots"
   2) 1) (integer) 10923
      2) (integer) 16383
   3) "nodes"
   4) 1)  1) "id"
          2) "43e97191e1e4e55e02c82e5b4e4bc096289dcbad"
          3) "port"
          4) (integer) 7002
          5) "ip"
          6) "127.0.0.1"
          7) "endpoint"
          8) "127.0.0.1"
          9) "role"
         10) "master"
         11) "replication-offset"
         12) (integer) 0
         13) "health"
         14) "online"
      2)  1) "id"
          2) "09e59076e810ceb1b479a5157617d24b19516bea"
          3) "port"
          4) (integer) 7005
          5) "ip"
          6) "127.0.0.1"
          7) "endpoint"
          8) "127.0.0.1"
          9) "role"
         10) "replica"
         11) "replication-offset"
         12) (integer) 0
         13) "health"
         14) "loading"
3) 1) "slots"
   2) 1) (integer) 0
      2) (integer) 5460
   3) "nodes"
   4) 1)  1) "id"
          2) "1ad00d0275f1496625d2c60314ce0c123b5268e5"
          3) "port"
          4) (integer) 7000
          5) "ip"
          6) "127.0.0.1"
          7) "endpoint"
          8) "127.0.0.1"
          9) "role"
         10) "master"
         11) "replication-offset"
         12) (integer) 384
         13) "health"
         14) "online"
      2)  1) "id"
          2) "c88d06e25d55c254517f47d2414b62e5a1baa80c"
          3) "port"
          4) (integer) 7003
          5) "ip"
          6) "127.0.0.1"
          7) "endpoint"
          8) "127.0.0.1"
          9) "role"
         10) "replica"
         11) "replication-offset"
         12) (integer) 0
         13) "health"
         14) "loading"
```

Each shard lists its slots, as a flat list of first and last slot of each range, then its nodes. For each node:

- `endpoint` is the address the cluster wants clients to use, chosen by `cluster-preferred-endpoint-type`: the IP address by default.
- `role` is `master` or `replica`.
- `replication-offset` is how far into the replication stream the node is, as far as this node knows from its messages.
- `health` is `online`, `loading` or `fail`. A replica shows `loading` while the offset this node knows for it is 0, which on a new cluster lasts until the replica's first message after a write. A client should send it no traffic until it's `online`.

`CLUSTER SLOTS` is the older form, deprecated since Redis 7.0 in favour of `SHARDS`. It gives one entry per range of slots: the first and last slot, then the primary's IP, port and ID, then the same for each replica that's ready to serve:

```console runnable
$ redis-cli -p 7000 CLUSTER SLOTS
1) 1) (integer) 0
   2) (integer) 5460
   3) 1) "127.0.0.1"
      2) (integer) 7000
      3) "1ad00d0275f1496625d2c60314ce0c123b5268e5"
      4) (empty array)
2) 1) (integer) 5461
   2) (integer) 10922
   3) 1) "127.0.0.1"
      2) (integer) 7001
      3) "6a6a4ac4acefd91e93fb9df743ccd7b6490e6d2d"
      4) (empty array)
3) 1) (integer) 10923
   2) (integer) 16383
   3) 1) "127.0.0.1"
      2) (integer) 7002
      3) "43e97191e1e4e55e02c82e5b4e4bc096289dcbad"
      4) (empty array)
```

`SLOTS` leaves a replica out while the offset this node knows for it is 0, the rule that has `SHARDS` call it `loading`. Every replica was `loading` here, so none is listed. The fourth item of each address, an empty array here, holds extra fields such as a hostname.

## CLUSTER INFO

```console runnable
$ redis-cli -p 7000 CLUSTER INFO
cluster_state:ok
cluster_slots_assigned:16384
cluster_slots_ok:16384
cluster_slots_pfail:0
cluster_slots_fail:0
cluster_known_nodes:6
cluster_size:3
cluster_current_epoch:6
cluster_my_epoch:1
cluster_stats_messages_ping_sent:24
cluster_stats_messages_pong_sent:28
cluster_stats_messages_sent:52
cluster_stats_messages_ping_received:23
cluster_stats_messages_pong_received:27
cluster_stats_messages_meet_received:5
cluster_stats_messages_received:55
total_cluster_links_buffer_limit_exceeded:0
cluster_slot_migration_active_tasks:0
cluster_slot_migration_active_trim_running:0
cluster_slot_migration_active_trim_current_job_keys:0
cluster_slot_migration_active_trim_current_job_trimmed:0
cluster_slot_migration_stats_active_trim_started:0
cluster_slot_migration_stats_active_trim_completed:0
cluster_slot_migration_stats_active_trim_cancelled:0
```

- `cluster_state` is `ok` when this node can serve queries. It's `fail` when some slot has no primary, or its primary has failed, or when this node can't reach a majority of the primaries. The [[cluster-failures-and-limits]] module relaxes the first rule.
- `cluster_slots_assigned` counts the slots with a primary. `cluster_slots_ok`, `_pfail` and `_fail` split them by the state of that primary.
- `cluster_known_nodes` counts every node, `handshake` ones included. `cluster_size` counts the primaries that serve at least one slot.
- `cluster_current_epoch` is the highest epoch this node has seen, and `cluster_my_epoch` its own config epoch, or its primary's for a replica.
- The `cluster_stats_messages_` counters count the bus messages this node sent and received, by type. `meet_received` is 5 because `redis-cli --cluster create` told each of the other five nodes to meet 7000.
- `total_cluster_links_buffer_limit_exceeded` counts the links closed because their send buffer grew past `cluster-link-sendbuf-limit`, which is 0, no limit, by default.
- The `cluster_slot_migration_` fields belong to the atomic slot migration of Redis 8.4, which the resharding module covers.

## CLUSTER LINKS

`CLUSTER LINKS`, from Redis 7.0, lists the bus connections. Every pair of nodes uses two, one each way:

```console runnable
$ redis-cli -p 7000 CLUSTER LINKS | head -12
direction
to
node
c88d06e25d55c254517f47d2414b62e5a1baa80c
create-time
1794614642773
events
r
send-buffer-allocated
48
send-buffer-used
48

$ redis-cli -p 7000 CLUSTER LINKS | awk '$0 == "direction" { getline; print }' | sort | uniq -c
      5 from
      5 to
```

A link `to` a node is the connection this node opened to send to it. A link `from` a node is the one that node opened to send here. Each link shows its peer's ID, when it was created, the events it waits for, `r` for reading and `w` for writing, and its send buffer: allocated and used. A peer that stops reading makes the send buffer grow, and `cluster-link-sendbuf-limit` caps it.

## CLUSTER SLOT-STATS

`CLUSTER SLOT-STATS`, new in Redis 8.2, reports statistics for the slots of the node you ask. Pick slots by range with `SLOTSRANGE`, or rank them with `ORDERBY`:

```console runnable
$ redis-cli -p 7000 CLUSTER KEYSLOT user:7
(integer) 2780

$ redis-cli -p 7000 CLUSTER SLOT-STATS SLOTSRANGE 2780 2780
1) 1) (integer) 2780
   2)  1) "key-count"
       2) (integer) 1
       3) "memory-bytes"
       4) (integer) 32
       5) "cpu-usec"
       6) (integer) 4
       7) "network-bytes-in"
       8) (integer) 32
       9) "network-bytes-out"
      10) (integer) 37

$ redis-cli -p 7000 CLUSTER SLOT-STATS ORDERBY key-count LIMIT 3
1) 1) (integer) 377
   2)  1) "key-count"
       2) (integer) 1
       3) "memory-bytes"
       4) (integer) 32
       5) "cpu-usec"
       6) (integer) 1
       7) "network-bytes-in"
       8) (integer) 33
       9) "network-bytes-out"
      10) (integer) 38
2) 1) (integer) 509
   2)  1) "key-count"
       2) (integer) 1
       3) "memory-bytes"
       4) (integer) 32
       5) "cpu-usec"
       6) (integer) 10
       7) "network-bytes-in"
       8) (integer) 33
       9) "network-bytes-out"
      10) (integer) 38
3) 1) (integer) 1035
   2)  1) "key-count"
       2) (integer) 1
       3) "memory-bytes"
       4) (integer) 32
       5) "cpu-usec"
       6) (integer) 1
       7) "network-bytes-in"
       8) (integer) 33
       9) "network-bytes-out"
      10) (integer) 38

$ for i in $(seq 1 20); do redis-cli -p 7000 GET user:7 > /dev/null; done

$ redis-cli -p 7000 CLUSTER SLOT-STATS ORDERBY cpu-usec LIMIT 1
1) 1) (integer) 2780
   2)  1) "key-count"
       2) (integer) 1
       3) "memory-bytes"
       4) (integer) 32
       5) "cpu-usec"
       6) (integer) 21
       7) "network-bytes-in"
       8) (integer) 532
       9) "network-bytes-out"
      10) (integer) 177

$ redis-cli -p 7001 CLUSTER SLOT-STATS SLOTSRANGE 2780 2780
(empty array)
```

- `key-count` is the number of keys in the slot. It's always reported.
- `cpu-usec` is the CPU time spent on commands for the slot, in microseconds, and `network-bytes-in` and `network-bytes-out` the bytes received for it and sent back. Twenty reads of `user:7` made its slot the busiest.
- `memory-bytes` is the memory the slot's keys use.

`ORDERBY` sorts from the highest value down, unless you add `ASC`. Every slot here holds one key, so the first three came out in slot order.

All but `key-count` need `cluster-slot-stats-enabled yes`, which can't be switched on while the server runs, since the memory tracking has to start with the server. That's why this cluster was started with it. 7001 doesn't serve slot 2780, so it reports nothing for it. Run `SLOT-STATS` on each primary to find the hot slots of a whole cluster, the ones to move first when one primary is busier than the others.

`CLUSTER` itself is a container for all these subcommands, and `CLUSTER HELP` lists them:

```console runnable
$ redis-cli -p 7000 CLUSTER HELP | head -5
CLUSTER <subcommand> [<arg> [value] [opt] ...]. Subcommands are:
COUNTKEYSINSLOT <slot>
    Return the number of keys in <slot>.
GETKEYSINSLOT <slot> <count>
    Return key names stored by current node in a slot.
```

## How the nodes notice a failure

A node that gets no pong from another within the node timeout flags it `fail?` in its own table. That's a **PFAIL**, a possible failure, and it's only this node's opinion. The node mentions it in the gossip section of its messages, and the other nodes collect these failure reports. A node that flags it `fail?` itself and holds recent reports from a majority of the primaries marks it `fail`, and sends a `FAIL` message to every node, which marks it too. For a primary, `FAIL` is what lets one of its replicas take over, which the [[cluster-failures-and-limits]] module covers. A failed replica just stops being counted on.

7003 is a replica, so pausing it is safe. `DEBUG SLEEP` blocks it for 8 seconds, run in the background so your terminal stays free. Watch 7000's view of it:

```console runnable
$ (redis-cli -p 7003 DEBUG SLEEP 8 > /dev/null &); s=$(date +%s)

$ for i in $(seq 100); do redis-cli -p 7000 CLUSTER NODES | grep -q ':7003@17003 slave,fail ' && break; sleep 0.2; done; echo "failed after $(( $(date +%s) - s )) s"
failed after 4 s

$ redis-cli -p 7000 CLUSTER NODES | grep ':7003@'
c88d06e25d55c254517f47d2414b62e5a1baa80c 127.0.0.1:7003@17003 slave,fail 1ad00d0275f1496625d2c60314ce0c123b5268e5 1794614650983 1794614649457 1 connected

$ redis-cli -p 7000 CLUSTER INFO | head -5
cluster_state:ok
cluster_slots_assigned:16384
cluster_slots_ok:16384
cluster_slots_pfail:0
cluster_slots_fail:0

$ for i in $(seq 100); do redis-cli -p 7000 CLUSTER NODES | grep -q ':7003@17003 slave ' && break; sleep 0.2; done; echo "back after $(( $(date +%s) - s )) s"
back after 8 s

$ grep -E 'as failing|FAIL message received|Clear FAIL' /var/lib/rlab/7000/log
46593:M 14 Nov 2026 00:04:14.005 * FAIL message received from 43e97191e1e4e55e02c82e5b4e4bc096289dcbad () about c88d06e25d55c254517f47d2414b62e5a1baa80c ()
46593:M 14 Nov 2026 00:04:18.044 * Clear FAIL state for node c88d06e25d55c254517f47d2414b62e5a1baa80c ():replica is reachable again.
```

The flag was `fail` a second or two after the 3 second timeout: the time it takes to gather the reports. A `fail?` stage came first, too short to catch here. The cluster stayed `ok`: every slot still had its primary. The log shows how 7000 learnt of the failure. Either it gathered the reports itself and logged `Marking node ... as failing (quorum reached)`, or another node did, and 7000 logged the `FAIL message received`. Once 7003 woke and answered again, the flag was cleared at once, since a replica that's reachable again is simply back. A primary that comes back still serving its slots keeps the flag until twice the node timeout has passed since it failed, which leaves its replicas the time to take over.

```console runnable
$ rlab stop
```

```quiz
id: cb-port
question: "A node serves clients on 6379 with cluster-port left at 0. Which ports must a firewall between the nodes allow?"
options:
  - "6379 only"
  - text: "6379 for clients and 16379 for the cluster bus"
    correct: true
  - "16379 only"
  - "6379 and 26379"
explain: "The nodes talk on the bus port, the client port plus 10000. Clients never use it."
```

```quiz
id: cb-ping
question: "What does a PING on the cluster bus carry, besides the sender's ID?"
options:
  - "Only a timestamp"
  - text: "Its epochs, flags, the slots it serves, its replication offset, and gossip about a few other nodes"
    correct: true
  - "Every key it holds"
  - "The full CLUSTER NODES table"
explain: "Heartbeats are how every node's table stays up to date, a few nodes at a time."
```

```quiz
id: cb-shard-id
question: "What do a primary and its replica have in common in CLUSTER NODES and nodes.conf?"
options:
  - "Their node ID"
  - text: "Their shard ID, and the config epoch shown on their lines"
    correct: true
  - "Their bus port"
  - "Nothing"
explain: "Each node has its own ID. The shard ID names the shard, and a replica shows its primary's config epoch."
```

```quiz
id: cb-flags
question: "A CLUSTER NODES line shows the flags slave,fail?. What does that mean?"
options:
  - "The cluster agrees the replica has failed"
  - text: "The node you asked hasn't heard from that replica within the node timeout: a PFAIL, its own opinion"
    correct: true
  - "The replica refuses to fail over"
  - "The replica is still in its handshake"
explain: "PFAIL becomes FAIL only when a majority of primaries report it."
```

```quiz
id: cb-shards-slots
question: "What should a new client library read to learn which node serves which slot?"
options:
  - "CLUSTER SLOTS, which replaced CLUSTER SHARDS"
  - text: "CLUSTER SHARDS, which replaced CLUSTER SLOTS in Redis 7.0"
    correct: true
  - "CLUSTER INFO"
  - "nodes.conf"
explain: "SHARDS also gives each node's role, replication offset and health."
```

```quiz
id: cb-loading
question: "CLUSTER SHARDS shows a replica with health loading. What should a client do?"
options:
  - "Send it writes"
  - text: "Send it no traffic until it's online"
    correct: true
  - "Remove it with CLUSTER FORGET"
  - "Fail over to it"
explain: "loading means the replica isn't ready to serve, but may be later."
```

```quiz
id: cb-size
question: "A cluster has three primaries serving slots, three replicas, and one new primary with no slots yet. What does cluster_size show?"
options:
  - "7"
  - "4"
  - text: "3"
    correct: true
  - "6"
explain: "cluster_size counts the primaries that serve at least one slot. cluster_known_nodes counts all seven."
```

```quiz
id: cb-links
question: "How many bus connections does each pair of nodes use?"
options:
  - "One, shared both ways"
  - text: "Two: each node opens one to send to the other"
    correct: true
  - "One per slot"
  - "None between replicas"
explain: "CLUSTER LINKS shows them as to and from."
```

```quiz
id: cb-slot-stats
question: "On a server started without cluster-slot-stats-enabled, you run CONFIG SET cluster-slot-stats-enabled yes, then CLUSTER SLOT-STATS ORDERBY cpu-usec. What happens?"
options:
  - text: "The CONFIG SET fails, since memory tracking can't start at runtime, and ORDERBY cpu-usec is refused"
    correct: true
  - "Both work, with CPU counted from now on"
  - "ORDERBY cpu-usec works without the setting"
  - "SLOT-STATS reports every slot in the cluster"
explain: "Only key-count works without the setting, which has to be on when the server starts."
```

```quiz
id: cb-pfail-fail
question: "What turns a PFAIL into a FAIL?"
options:
  - "The node timeout passing twice"
  - text: "A node that flagged it itself and holds recent failure reports from a majority of primaries, which then sends a FAIL message to every node"
    correct: true
  - "The failed node's replica voting"
  - "An operator running CLUSTER FAILOVER"
explain: "One node's timeout is only its opinion. FAIL needs a majority of primaries."
```

```task
id: cb-shard
title: The nodes of one shard
goal: |
  A cluster of three primaries with a replica each runs on 7000 to 7005. Write the node IDs of every node in 7001's shard, 7001 itself and its replica, into `~/shard.txt`, one per line, in any order.
setup: |
  rlab stop > /dev/null 2>&1
  rlab cluster 3 1 > /dev/null
  rm -f ~/shard.txt
hints:
  - "`CLUSTER MYID` on 7001 gives its own ID."
  - "`CLUSTER REPLICAS <ID>` lists its replicas, the ID in the first field. Or compare `CLUSTER MYSHARDID` across the nodes."
checks:
  - name: the file holds the shard's IDs
    run: 'm=$(redis-cli -p 7001 CLUSTER MYID); [ "$(LC_ALL=C sort ~/shard.txt)" = "$( (echo $m; redis-cli -p 7001 CLUSTER REPLICAS $m | cut -d " " -f 1) | LC_ALL=C sort)" ] && echo right'
    expect: right
solution: |
  m=$(redis-cli -p 7001 CLUSTER MYID)
  (echo $m; redis-cli -p 7001 CLUSTER REPLICAS $m | cut -d ' ' -f 1) > ~/shard.txt
```

```task
id: cb-hot
title: The busiest slot
goal: |
  A cluster of three primaries runs on 7000 to 7002, with keys spread over it. One slot on 7000 holds far more keys than any other. Write its number into `~/hot.txt`.
setup: |
  rlab stop > /dev/null 2>&1
  rlab cluster 3 > /dev/null
  for i in $(seq 1 40); do redis-cli -c -p 7000 SET item:$i x > /dev/null; done
  for i in $(seq 1 25); do redis-cli -p 7000 SET "{report}:$i" x > /dev/null; done
  rm -f ~/hot.txt
hints:
  - "`CLUSTER SLOT-STATS` on 7000 can rank its slots."
  - "`ORDERBY key-count LIMIT 1` gives the slot with the most keys first."
checks:
  - name: the file names the slot
    run: '[ "$(tr -d " \n" < ~/hot.txt)" = "$(redis-cli -p 7000 CLUSTER KEYSLOT "{report}")" ] && echo right'
    expect: right
solution: |
  redis-cli -p 7000 CLUSTER SLOT-STATS ORDERBY key-count LIMIT 1 | head -1 > ~/hot.txt
```

```task
id: cb-fail
title: A replica the cluster marks failed
goal: |
  A cluster of three primaries with a replica each runs on 7000 to 7005, with a node timeout of 3 seconds. Make the cluster mark the replica on 7003 as failed, by pausing it for 10 seconds without holding your terminal. 7000's log must show that it learnt of the failure.
setup: |
  rlab stop > /dev/null 2>&1
  rlab cluster 3 1 --cluster-node-timeout 3000 > /dev/null
  redis-cli -p 7003 CLUSTER MYID > /tmp/cb-7003-id
hints:
  - "`DEBUG SLEEP 10` blocks a server for 10 seconds."
  - "`(redis-cli -p 7003 DEBUG SLEEP 10 > /dev/null &)` runs it in the background."
checks:
  - name: 7000 logged 7003's failure
    run: 'id=$(cat /tmp/cb-7003-id); grep -qE "Marking node $id .*as failing|FAIL message received from .* about $id" /var/lib/rlab/7000/log && echo failed'
    expect: failed
    within: 20
solution: |
  (redis-cli -p 7003 DEBUG SLEEP 10 > /dev/null &)
```
