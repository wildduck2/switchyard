---
id: cluster-limits
title: What a cluster changes
summary: "A cluster is not one big server. Decide what happens while a slot has no primary with cluster-require-full-coverage and cluster-allow-reads-when-down. Then go through what changes for applications: one database, keyspace commands that see one node, multi-key commands in one slot, pub/sub that floods every node unless you shard it with SSUBSCRIBE and SPUBLISH, and a query engine that fans each search out to every shard."
minutes: 40
objectives:
  - Choose between refusing every command and serving the remaining slots while a slot is down, and allow reads during an outage
  - List what changes in a cluster for databases, keyspace commands and multi-key commands
  - Compare PUBLISH, which every node receives, with sharded pub/sub
  - Create and query a search index across every shard
sources:
  - title: "Scale with Redis Cluster"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/scaling/
  - title: "Redis cluster specification: overview and implemented subset"
    url: https://redis.io/docs/latest/operate/oss_and_stack/reference/cluster-spec/
  - title: "Sharded pub/sub"
    url: https://redis.io/docs/latest/develop/pubsub/
  - title: "SPUBLISH"
    url: https://redis.io/docs/latest/commands/spublish/
---

## A slot with no primary

Start three primaries without replicas, so a failed primary stays failed, and write keys on all of them. `user:1` is on 7001, `user:3` on 7000, and `user:4` on 7002:

```console runnable
$ rlab stop

$ rlab cluster 3 --cluster-node-timeout 3000
cluster 7000-7002: 3 primaries, replicas for each: 0

$ for i in 1 2 3 4; do redis-cli -c -p 7000 SET user:$i u$i; done
OK
OK
OK
OK

$ (redis-cli -p 7002 DEBUG SLEEP 10 > /dev/null &)

$ for i in $(seq 100); do redis-cli -p 7000 CLUSTER INFO | grep -q cluster_state:fail && break; sleep 0.1; done; redis-cli -p 7000 CLUSTER INFO | head -1
cluster_state:fail

$ redis-cli -p 7000 GET user:3
(error) CLUSTERDOWN The cluster is down

$ redis-cli -p 7001 GET user:1
(error) CLUSTERDOWN The cluster is down
```

7002 is marked failed, and has no replica to take over. `cluster-require-full-coverage yes`, the default, makes every node refuse every command while any slot has no working primary: `user:3` lives on a healthy node, and is still refused. That keeps a cluster from serving a part of its data as if it were all of it. Set it to `no` on the healthy primaries, and they serve their own slots:

```console runnable
$ for p in 7000 7001; do redis-cli -p $p CONFIG SET cluster-require-full-coverage no; done
OK
OK

$ sleep 0.3; redis-cli -p 7000 CLUSTER INFO | head -1
cluster_state:ok

$ redis-cli -p 7000 GET user:3
"u3"

$ redis-cli -p 7000 GET user:4
(error) MOVED 15039 127.0.0.1:7002
```

`user:4`'s slot is still on 7002, so it gets `MOVED` there, and a client trying 7002 finds it down. Choose `no` when serving part of the data beats serving none of it, as for a cache. A third choice keeps the whole cluster readable: `cluster-allow-reads-when-down yes` lets nodes serve reads of their own slots, and refuse writes, while the cluster is down:

```console runnable
$ for i in $(seq 150); do redis-cli -p 7000 CLUSTER NODES | grep -q ':7002@17002 master ' && break; sleep 0.1; done

$ for p in 7000 7001 7002; do redis-cli -p $p CONFIG SET cluster-require-full-coverage yes > /dev/null; redis-cli -p $p CONFIG SET cluster-allow-reads-when-down yes > /dev/null; done

$ for i in $(seq 100); do redis-cli -p 7000 CLUSTER INFO | grep -q cluster_state:ok && break; sleep 0.1; done

$ (redis-cli -p 7002 DEBUG SLEEP 10 > /dev/null &)

$ for i in $(seq 100); do redis-cli -p 7000 CLUSTER INFO | grep -q cluster_state:fail && break; sleep 0.1; done; redis-cli -p 7000 CLUSTER INFO | head -1
cluster_state:fail

$ redis-cli -p 7000 GET user:3
"u3"

$ redis-cli -p 7000 SET user:3 x
(error) CLUSTERDOWN The cluster is down and only accepts read commands

$ for i in $(seq 150); do redis-cli -p 7000 CLUSTER INFO | grep -q cluster_state:ok && break; sleep 0.1; done; for p in 7000 7001 7002; do redis-cli -p $p CONFIG SET cluster-allow-reads-when-down no > /dev/null; done
```

The read was served from a cluster in state `fail`, and the write refused with `The cluster is down and only accepts read commands`. The same setting also lets a node that's cut off in a minority partition serve reads, which may be stale.

## One database, and one node at a time

A cluster node has only database 0:

```console runnable
$ redis-cli -p 7000 SELECT 1
(error) ERR SELECT is not allowed in cluster mode

$ redis-cli -p 7000 SELECT 0
OK
```

Applications that used databases as namespaces use key prefixes instead. Commands about the keyspace as a whole only see the node they're sent to: `DBSIZE`, `KEYS`, `SCAN`, `RANDOMKEY`, `FLUSHALL`, `INFO keyspace`. To cover a cluster, run them on every primary, with `redis-cli --cluster call` or a client that does, as node-redis did with `dbSize` in the [[redirects-and-clients]] module:

```console runnable
$ redis-cli -p 7000 DBSIZE
(integer) 1

$ redis-cli -p 7000 --scan
"user:3"

$ redis-cli --cluster call 127.0.0.1:7000 DBSIZE
>>> Calling DBSIZE
127.0.0.1:7000: 1
127.0.0.1:7001: 2
127.0.0.1:7002: 1
```

Commands with several keys, transactions and scripts need their keys in one slot, with hash tags to put them there: the [[hash-slots]] module covered that rule, and the resharding module showed `TRYAGAIN` while a slot moves.

## Pub/sub in a cluster

Classic pub/sub channels belong to no slot. A message published on any node reaches subscribers on every node, because the node sends it to all the others over the cluster bus:

```console runnable
$ (timeout 2 redis-cli -p 7000 SUBSCRIBE news < /dev/null > ~/sub.out &); sleep 0.3

$ redis-cli -p 7001 PUBLISH news hello
(integer) 0

$ sleep 0.3; cat ~/sub.out
subscribe
news
1
message
news
hello

$ for p in 7000 7001 7002; do echo "$p $(redis-cli -p $p CLUSTER INFO | tr -d '\r' | grep publish)"; done
7000 cluster_stats_messages_publish_received:1
7001 cluster_stats_messages_publish_sent:2
7002 cluster_stats_messages_publish_received:1
```

The subscriber on 7000 got the message, yet `PUBLISH` answered 0: it counts the subscribers on its own node only. 7001 sent the message to both other nodes, and each received it, whether or not anyone there subscribed. Every message costs a bus message per node, so heavy pub/sub traffic slows a large cluster down.

**Sharded pub/sub**, from Redis 7.0, maps each channel to a slot, like a key, and keeps its messages inside that slot's shard: the primary and its replicas. `SSUBSCRIBE` and `SPUBLISH` must go to a node of that shard, and are redirected otherwise:

```console runnable
$ redis-cli -p 7000 CLUSTER KEYSLOT news
(integer) 5161

$ redis-cli -p 7001 SPUBLISH news hi
(error) MOVED 5161 127.0.0.1:7000

$ (timeout 2 redis-cli -p 7000 SSUBSCRIBE news < /dev/null > ~/ssub.out &); sleep 0.3

$ redis-cli -p 7000 SPUBLISH news hi
(integer) 1

$ redis-cli -p 7000 PUBSUB SHARDCHANNELS
1) "news"

$ redis-cli -p 7000 PUBSUB SHARDNUMSUB news
1) "news"
2) (integer) 1

$ sleep 0.3; cat ~/ssub.out
ssubscribe
news
1
smessage
news
hi

$ for p in 7000 7001 7002; do echo "$p $(redis-cli -p $p CLUSTER INFO | tr -d '\r' | grep publish)"; done
7000 cluster_stats_messages_publish_received:1
7001 cluster_stats_messages_publish_sent:2
7002 cluster_stats_messages_publish_received:1

$ rm ~/sub.out ~/ssub.out
```

The subscriber received an `smessage`, and the bus counters didn't move: no bus message was sent, since the shard has no other node here. The counters only grow, and `CONFIG RESETSTAT` doesn't reset them. With replicas, the primary sends it only to them. Channel names follow the slot rules of keys, hash tags included, and cluster clients route them like keys: `sSubscribe` in node-redis. `cluster-allow-pubsubshard-when-down`, on by default, keeps sharded pub/sub working on healthy shards while the cluster is down. The [[pub-sub]] module covered both kinds on a single server.

## The query engine across shards

Each node indexes only its own keys, yet a search covers them all. Create an index through any node, and add documents spread over the shards:

```console runnable
$ redis-cli -p 7000 FT.CREATE idx ON HASH PREFIX 1 doc: SCHEMA name TEXT age NUMERIC
OK

$ for i in 1 2 3 4 5 6; do redis-cli -c -p 7000 HSET doc:$i name "person $i" age $i > /dev/null; done

$ for p in 7000 7001 7002; do echo "$p: index $(redis-cli -p $p FT._LIST), $(redis-cli -p $p DBSIZE) keys, search finds $(redis-cli -p $p FT.SEARCH idx '*' LIMIT 0 0)"; done
7000: index idx, 4 keys, search finds 6
7001: index idx, 4 keys, search finds 6
7002: index idx, 2 keys, search finds 6

$ redis-cli -p 7001 FT.SEARCH idx '@age:[2 5]' NOCONTENT SORTBY age
1) (integer) 4
2) "doc:2"
3) "doc:3"
4) "doc:4"
5) "doc:5"

$ redis-cli -p 7002 FT.AGGREGATE idx '*' GROUPBY 0 REDUCE COUNT 0 AS docs
1) (integer) 1
2) 1) "docs"
   2) "6"

$ rlab stop > /dev/null
Error: Server closed the connection
Error: Server closed the connection
```

`FT.CREATE` sent to one node created the index on every shard. Each node holds a few documents, but a search sent to any node found all six: the node that gets the query sends it to every shard, and merges the results, sorting included. The [[search-indexes]] module built indexes on one server, and they work the same way here, with one cost: every query reaches every shard, so a cluster spreads the data and the indexing, while each search still involves every primary.

```quiz
id: lim-full-coverage
question: "One primary has failed with no replica to replace it, and cluster-require-full-coverage is yes. What do the healthy primaries do?"
options:
  - "Serve their own slots"
  - text: "Refuse every command with CLUSTERDOWN, even for keys they hold"
    correct: true
  - "Serve the failed primary's slots too"
  - "Turn read-only"
explain: "With no, they serve their own slots, and the failed slots get MOVED to the dead node."
```

```quiz
id: lim-reads-down
question: "What does cluster-allow-reads-when-down yes change?"
options:
  - "Writes are queued until the cluster is back"
  - text: "Nodes serve reads of their own slots while the cluster is down, and refuse writes"
    correct: true
  - "Replicas take over faster"
  - "Nothing in a cluster with replicas"
explain: "The write error says the cluster only accepts read commands."
```

```quiz
id: lim-select
question: "What does SELECT 1 answer on a cluster node?"
options:
  - "OK"
  - text: "An error: SELECT is not allowed in cluster mode"
    correct: true
  - "MOVED"
  - "It selects database 1 on every node"
explain: "Only database 0 exists. Use key prefixes as namespaces."
```

```quiz
id: lim-keyspace
question: "DBSIZE on 7000 answers 2 in a cluster of three primaries. What does that count?"
options:
  - "Every key in the cluster"
  - text: "Only the keys on 7000"
    correct: true
  - "The keys in slot 2"
  - "The number of databases"
explain: "Keyspace commands see one node. --cluster call runs them on all."
```

```quiz
id: lim-publish
question: "A message is PUBLISHed on 7001, and its only subscriber is on 7000. What happens?"
options:
  - "The subscriber misses it"
  - text: "7001 sends it to every other node over the cluster bus, the subscriber gets it, and PUBLISH answers 0"
    correct: true
  - "PUBLISH answers MOVED"
  - "Only 7000 gets the bus message"
explain: "PUBLISH counts subscribers on its own node only."
```

```quiz
id: lim-sharded
question: "What does sharded pub/sub change?"
options:
  - "Messages are stored"
  - text: "A channel maps to a slot, and its messages stay within that slot's shard; SSUBSCRIBE and SPUBLISH go to that shard"
    correct: true
  - "Messages go to every node faster"
  - "Patterns become possible"
explain: "Sent to another shard, they get MOVED."
```

```quiz
id: lim-search
question: "A search index is created through one node of a three-shard cluster. What does FT.SEARCH sent to any node return?"
options:
  - "Only the documents on that node"
  - text: "Documents from every shard: the node sends the query to all of them and merges the results"
    correct: true
  - "An error: search needs a single server"
  - "Only documents in slot 0"
explain: "FT.CREATE itself reached every shard."
```

```task
id: lim-partial
title: Keep the healthy slots serving
goal: |
  Three primaries without replicas run on 7000 to 7002, and `user:3`, on 7000, is set. Configure 7000 and 7001 so that if 7002 fails, they keep serving the keys in their own slots.
setup: |
  rlab stop > /dev/null 2>&1
  rlab cluster 3 --cluster-node-timeout 3000 > /dev/null
  redis-cli -c -p 7000 SET user:3 u3 > /dev/null
hints:
  - "`cluster-require-full-coverage` decides it."
checks:
  - name: 7000 and 7001 don't require full coverage
    run: "for p in 7000 7001; do redis-cli -p $p CONFIG GET cluster-require-full-coverage | tail -1; done | paste -sd ' '"
    expect: no no
solution: |
  for p in 7000 7001; do redis-cli -p $p CONFIG SET cluster-require-full-coverage no; done
```

```task
id: lim-shard-channel
title: A sharded channel
goal: |
  A three-primary cluster runs on 7000 to 7002. A sharded subscriber is listening on the channel `orders:eu`, on the node that serves it, and writes what it receives to `~/got.txt`. Publish the message `paid` to it, as a sharded message.
setup: |
  rlab stop > /dev/null 2>&1
  rlab cluster 3 > /dev/null
  rm -f ~/got.txt
  s=$(redis-cli -p 7000 CLUSTER KEYSLOT orders:eu)
  o=$(redis-cli -p 7000 CLUSTER NODES | awk -v s=$s '{ for (i = 9; i <= NF; i++) { n = split($i, r, "-"); if (s >= r[1] && s <= r[n]) print substr($2, 11, 4) } }')
  (setsid timeout 600 redis-cli -p $o SSUBSCRIBE orders:eu < /dev/null > /home/learner/got.txt 2>&1 &)
  i=0; until [ "$(redis-cli -p $o PUBSUB SHARDNUMSUB orders:eu | tail -1)" = 1 ] || [ $i -ge 50 ]; do sleep 0.1; i=$((i+1)); done
hints:
  - "`SPUBLISH` must reach a node of the channel's shard: `redis-cli -c` follows the redirect."
checks:
  - name: the subscriber received paid
    run: grep -c -x paid ~/got.txt
    expect: "1"
    within: 5
solution: |
  redis-cli -c -p 7000 SPUBLISH orders:eu paid
```
