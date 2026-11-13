---
id: sharded-pub-sub
title: Sharded pub/sub
summary: "Scale pub/sub in a cluster with shard channels: SPUBLISH, SSUBSCRIBE and SUNSUBSCRIBE route a channel to the one shard that owns its hash slot instead of broadcasting every message to every node. Shard channels are a separate namespace from ordinary ones; list them with PUBSUB SHARDCHANNELS and PUBSUB SHARDNUMSUB."
minutes: 20
objectives:
  - Explain why ordinary pub/sub scales poorly in a cluster
  - Publish and subscribe on shard channels with `SPUBLISH`, `SSUBSCRIBE` and `SUNSUBSCRIBE`
  - Show that shard channels and ordinary channels are separate
  - List shard channels with `PUBSUB SHARDCHANNELS` and `PUBSUB SHARDNUMSUB`
sources:
  - title: "Sharded Pub/Sub"
    url: https://redis.io/docs/latest/develop/pubsub/
  - title: "SPUBLISH"
    url: https://redis.io/docs/latest/commands/spublish/
  - title: "SSUBSCRIBE"
    url: https://redis.io/docs/latest/commands/ssubscribe/
---

## Broadcast does not scale

In a cluster, an ordinary `PUBLISH` on any node is forwarded to **every** node, because a subscriber might be connected to any of them. With many nodes and busy channels, the cluster spends its network on messages most nodes do not need. **Sharded pub/sub** (7.0) fixes this by treating a channel like a key: it hashes the channel name to a slot, and only the shard that owns the slot handles it. Publishers and subscribers connect to that shard, and other nodes never see the traffic. The cluster module shows it across nodes; on one server the commands work the same way.

## SPUBLISH and SSUBSCRIBE

`SSUBSCRIBE` and `SPUBLISH` are the sharded forms of `SUBSCRIBE` and `PUBLISH`; messages arrive as `smessage`:

```console runnable
$ (timeout 3 redis-cli SSUBSCRIBE room:42 < /dev/null > ssub.out 2>&1 &); until [ "$(redis-cli PUBSUB SHARDNUMSUB room:42 | tail -1)" = 1 ]; do sleep 0.1; done

$ redis-cli SPUBLISH room:42 'hello room'
(integer) 1

$ redis-cli PUBLISH room:42 'plain publish'
(integer) 0

$ sleep 3; cat ssub.out
ssubscribe
room:42
1
smessage
room:42
hello room
```

An ordinary `PUBLISH` to `room:42` reached nobody: shard channels and ordinary channels are separate namespaces with the same names. Use one family or the other for a channel, on both sides.

Since shard channels are placed by hash slot, hash tags work as for keys: `room:{42}:chat` and `room:{42}:typing` land on the same shard, so one connection can subscribe to both. A client may `SSUBSCRIBE` several channels in one command only if they share a slot.

## SUNSUBSCRIBE and introspection

`SUNSUBSCRIBE [channel...]` leaves shard channels. `PUBSUB SHARDCHANNELS [pattern]` and `PUBSUB SHARDNUMSUB channel...` mirror their ordinary counterparts, for the node they are sent to:

```console runnable
$ { echo SSUBSCRIBE room:7; sleep 0.6; echo SUNSUBSCRIBE room:7; sleep 0.2; } | timeout 2 redis-cli --raw > room7.out & until [ "$(redis-cli PUBSUB SHARDNUMSUB room:7 | tail -1)" = 1 ]; do sleep 0.1; done; redis-cli PUBSUB SHARDCHANNELS; redis-cli PUBSUB SHARDNUMSUB room:7 room:8; wait
1) "room:7"
1) "room:7"
2) (integer) 1
3) "room:8"
4) (integer) 0

$ cat room7.out
ssubscribe
room:7
1
sunsubscribe
room:7
0
```

The listing came while the background session was subscribed; then it left with `SUNSUBSCRIBE`, its count dropping to 0. There are no sharded patterns: a pattern could match channels on any shard.

```mistakes
- **Mixing PUBLISH and SSUBSCRIBE.** They are separate namespaces; nothing arrives.
- **Using ordinary pub/sub for heavy traffic in a big cluster.** Every message visits every node.
- **Subscribing to shard channels from different slots in one SSUBSCRIBE.** They must share a slot.
- **Looking for a sharded PSUBSCRIBE.** There is none.
```

## Practice

```quiz
id: sh-why
question: Why does sharded pub/sub scale better in a cluster?
options:
  - It compresses messages
  - text: Each channel lives on the shard that owns its slot, so messages are not broadcast to every node
    correct: true
  - It stores messages
  - It uses UDP
explain: Ordinary PUBLISH goes to every node.
```

```quiz
id: sh-namespace
question: A client SSUBSCRIBEs to x. Another runs PUBLISH x hi. What does the first receive?
options:
  - smessage hi
  - message hi
  - text: Nothing
    correct: true
  - An error
explain: Shard and ordinary channels are separate.
```

```task
id: sh-room
title: A sharded room
goal: |
  In one command line, subscribe in the background for 3 seconds to the shard channel `game:{7}:moves`, writing to `~/lab/moves.out`; wait until it is registered; publish `e4` to it with the sharded publish command; and wait for the subscriber to finish.
setup: |
  mkdir -p /home/learner/lab
  rm -f /home/learner/lab/moves.out
hints:
  - "`(timeout 3 redis-cli SSUBSCRIBE 'game:{7}:moves' < /dev/null > ~/lab/moves.out &)`"
  - "`until [ \"$(redis-cli PUBSUB SHARDNUMSUB 'game:{7}:moves' | tail -1)\" = 1 ]; do sleep 0.1; done; redis-cli SPUBLISH 'game:{7}:moves' e4; sleep 3`"
checks:
  - name: an smessage arrived
    run: grep -A2 -x smessage /home/learner/lab/moves.out | tail -1
    expect: e4
solution: |
  (timeout 3 redis-cli SSUBSCRIBE 'game:{7}:moves' < /dev/null > ~/lab/moves.out &); until [ "$(redis-cli PUBSUB SHARDNUMSUB 'game:{7}:moves' | tail -1)" = 1 ]; do sleep 0.1; done; redis-cli SPUBLISH 'game:{7}:moves' e4; sleep 3
```
