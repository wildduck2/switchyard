---
id: delivery-guarantees
title: Delivery guarantees
summary: "Pub/sub delivers at most once: a subscriber that is not connected misses messages for good, and one that reads too slowly is disconnected when its output buffer passes client-output-buffer-limit. See both happen, then choose between pub/sub, streams and lists for a given use case."
minutes: 25
objectives:
  - Explain at-most-once delivery, and show a subscriber missing messages
  - Show a slow subscriber disconnected by `client-output-buffer-limit`
  - Read the disconnection in `INFO stats` and the server log
  - Choose between pub/sub, streams and lists
sources:
  - title: "Redis Pub/Sub: delivery semantics"
    url: https://redis.io/docs/latest/develop/pubsub/
  - title: "Pub/sub use cases"
    url: https://redis.io/docs/latest/develop/use-cases/pub-sub/
  - title: "Client output buffer limits"
    url: https://redis.io/docs/latest/develop/reference/clients/
---

## At most once

Redis keeps nothing for pub/sub. A message goes to the subscribers connected at that instant and is then forgotten. A subscriber that connects late, drops for a second, or restarts never sees what was sent meanwhile. That is **at-most-once** delivery: each message arrives once or not at all.

```console runnable
$ redis-cli PUBLISH chat 'before anyone listens'
(integer) 0

$ (timeout 2 redis-cli SUBSCRIBE chat < /dev/null > chat.out &); until [ "$(redis-cli PUBSUB NUMSUB chat | tail -1)" = 1 ]; do sleep 0.1; done; redis-cli PUBLISH chat 'while listening'
(integer) 1

$ sleep 2; redis-cli PUBLISH chat 'after the subscriber left'
(integer) 0

$ grep -A2 -x message chat.out
message
chat
while listening
```

Only the middle message arrived, and the other two are gone. For a live typing indicator or a "refresh the page" signal that is fine; for an order or a payment it is not.

## Slow subscribers

Redis does not slow down for a subscriber that reads slowly. Messages queue in that client's output buffer, and when the buffer passes `client-output-buffer-limit` for the `pubsub` class (32 MB hard, or 8 MB for 60 seconds, by default), Redis disconnects the client to protect its own memory. The limit is lowered to 1 MB here; the subscriber's output goes into `sleep`, which never reads it, and 30 MB of messages follow:

```console runnable
$ redis-cli CONFIG SET client-output-buffer-limit 'pubsub 1mb 0 0'
OK

$ (timeout 8 redis-cli SUBSCRIBE big < /dev/null | sleep 8 &); until [ "$(redis-cli PUBSUB NUMSUB big | tail -1)" = 1 ]; do sleep 0.1; done

$ v=$(head -c 10000 /dev/zero | tr '\0' x); seq 1 3000 | awk -v v="$v" '{printf "*3\r\n$7\r\nPUBLISH\r\n$3\r\nbig\r\n$%d\r\n%s\r\n", length(v), v}' | redis-cli --pipe | tail -1
errors: 0, replies: 3000

$ redis-cli PUBSUB NUMSUB big
1) "big"
2) (integer) 0

$ redis-cli INFO stats | grep output_buffer_limit_disconnections
client_output_buffer_limit_disconnections:1

$ grep 'output buffer' /var/log/redis/redis-server.log | tail -1 | cut -c1-120
694571:M 13 Nov 2026 13:50:22.670 # Client id=19 addr=127.0.0.1:41384 laddr=127.0.0.1:6379 fd=24 name= age=0 idle=0 flag

$ redis-cli CONFIG SET client-output-buffer-limit 'pubsub 33554432 8388608 60'
OK
```

The subscriber was dropped, counted in `INFO`, and logged. It lost every message after its buffer filled, without being told which.

## Choosing a tool

| Need | Use |
|---|---|
| Live updates, OK to miss some, many listeners | pub/sub |
| Every consumer must get every message, even after a restart | a stream with consumer groups ([[consumer-groups]]) |
| A work queue, each job to one worker | a list with `BLMOVE` ([[lists]]) or a stream |
| Know when a key changes | keyspace notifications, the next module, which ride on pub/sub |

A common pattern combines them: the data goes into a stream for durability, and a short pub/sub message tells live listeners to look. The docs' [pub/sub use cases](https://redis.io/docs/latest/develop/use-cases/pub-sub/) page walks through examples of each.

```mistakes
- **Using pub/sub for messages that must not be lost.** A disconnected subscriber misses them forever.
- **Raising client-output-buffer-limit to fix a slow subscriber.** It only delays the disconnect and costs memory.
- **Assuming a reconnecting client catches up.** Pub/sub has no history.
```

## Practice

```quiz
id: dg-missed
question: A subscriber restarts and is offline for 5 seconds. What happens to messages sent then?
options:
  - They are queued
  - text: They are lost for that subscriber
    correct: true
  - They are delivered on reconnect
  - They go to another subscriber
explain: Pub/sub is at most once.
```

```quiz
id: dg-slow
question: What does Redis do with a subscriber that reads too slowly?
options:
  - Slows the publisher down
  - Writes the backlog to disk
  - text: Disconnects it when its output buffer passes the pubsub limit
    correct: true
  - Drops messages for everyone
explain: Redis protects its own memory.
```

```task
id: dg-limit
title: Tighten the pubsub limit
goal: |
  Set the output buffer limit for pub/sub clients to a hard limit of 4 MB, a soft limit of 1 MB held for 10 seconds, leaving the other client classes as they are.
setup: |
  redis-cli CONFIG SET client-output-buffer-limit 'pubsub 33554432 8388608 60' >/dev/null
hints:
  - "`redis-cli CONFIG SET client-output-buffer-limit 'pubsub 4mb 1mb 10'`"
checks:
  - name: the pubsub class is 4mb 1mb 10
    run: redis-cli CONFIG GET client-output-buffer-limit | tail -1 | grep -o 'pubsub [0-9]* [0-9]* [0-9]*'
    expect: pubsub 4194304 1048576 10
  - name: the normal class is unchanged
    run: redis-cli CONFIG GET client-output-buffer-limit | tail -1 | grep -o 'normal [0-9]* [0-9]* [0-9]*'
    expect: normal 0 0 0
solution: |
  redis-cli CONFIG SET client-output-buffer-limit 'pubsub 4mb 1mb 10'
```
