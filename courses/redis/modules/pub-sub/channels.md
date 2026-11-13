---
id: channels
title: Channels, PUBLISH and SUBSCRIBE
summary: "Send messages to whoever is listening: SUBSCRIBE puts a connection into listening mode on channels, PUBLISH delivers a message to every current subscriber and returns how many got it, UNSUBSCRIBE leaves. Read the message format, see what a subscribed connection may still send under RESP2 and RESP3, and look at live channels with PUBSUB CHANNELS and PUBSUB NUMSUB."
minutes: 30
objectives:
  - Subscribe to channels with `SUBSCRIBE`, and read subscribe and message replies
  - Publish with `PUBLISH`, and read its count of receivers
  - Leave channels with `UNSUBSCRIBE`
  - Know which commands a subscribed connection may send, in RESP2 and RESP3
  - List active channels and their subscribers with `PUBSUB CHANNELS` and `PUBSUB NUMSUB`
sources:
  - title: "Redis Pub/Sub"
    url: https://redis.io/docs/latest/develop/pubsub/
  - title: "SUBSCRIBE"
    url: https://redis.io/docs/latest/commands/subscribe/
  - title: "PUBLISH"
    url: https://redis.io/docs/latest/commands/publish/
---

## Publish and subscribe

**Pub/sub** decouples senders from receivers: a publisher sends a message to a named **channel**, and Redis passes it at once to every client subscribed to that channel. The publisher does not know who listens, and nothing is stored: a message nobody is subscribed to is dropped. It suits live notifications, chat, cache invalidation signals and fan-out to many workers.

A subscriber is a connection that waits. In a terminal, `redis-cli SUBSCRIBE` waits until you press Ctrl-C; here it runs in the background under `timeout`, writing what it receives to a file, with its input from `/dev/null` so it does not read the terminal (a subscribed `redis-cli` listens for keystrokes). The publisher waits until Redis reports the subscriber, rather than guessing with a sleep:

```console runnable
$ (timeout 3 redis-cli SUBSCRIBE news alerts < /dev/null > sub.out 2>&1 &); until [ "$(redis-cli PUBSUB NUMSUB alerts | tail -1)" = 1 ]; do sleep 0.1; done

$ redis-cli PUBLISH news "Redis 8.10 is out"
(integer) 1

$ redis-cli PUBLISH alerts "disk at 90%"
(integer) 1

$ redis-cli PUBLISH sports "nobody listens"
(integer) 0

$ sleep 3; cat sub.out
subscribe
news
1
subscribe
alerts
2
message
news
Redis 8.10 is out
message
alerts
disk at 90%
```

`PUBLISH channel message` returns how many subscribers received the message; 0 means it went nowhere. The subscriber first got one `subscribe` reply per channel, with the number of channels it now listens to, then one `message` reply per message: the word `message`, the channel and the payload. Payloads are binary-safe strings of any size, usually JSON.

## A subscribed connection

Once subscribed, a RESP2 connection is a receiver: besides more `SUBSCRIBE`, it may only send `UNSUBSCRIBE`, the pattern and sharded variants, `PING`, `RESET` and `QUIT`:

```console runnable
$ { echo SUBSCRIBE a b; sleep 0.3; echo GET x; echo UNSUBSCRIBE a; echo PING; sleep 0.3; echo UNSUBSCRIBE; sleep 0.3; } | timeout 3 redis-cli
1) "subscribe"
2) "a"
3) (integer) 1
1) "subscribe"
2) "b"
3) (integer) 2
(error) ERR Can't execute 'get': only (P|S)SUBSCRIBE / (P|S)UNSUBSCRIBE / PING / QUIT / RESET are allowed in this context
1) "unsubscribe"
2) "a"
3) (integer) 1
1) "pong"
2) ""
1) "unsubscribe"
2) "b"
3) (integer) 0
```

`UNSUBSCRIBE` with channels leaves those; without, it leaves all. When the count reaches 0 the connection is an ordinary one again. A `PING` in subscribed mode answers in the subscription format, which lets a client check a quiet connection is alive.

Under RESP3 the restriction goes: messages arrive as **push** replies, a separate type, so a client can run ordinary commands on the same connection and still tell their replies from messages ([[redis-cli]] showed `-3`). Most client libraries still keep a dedicated connection for subscriptions.

## PUBSUB CHANNELS and NUMSUB

`PUBSUB CHANNELS [pattern]` lists channels with at least one subscriber, and `PUBSUB NUMSUB channel...` counts subscribers per channel:

```console runnable
$ (timeout 3 redis-cli SUBSCRIBE orders invoices < /dev/null > /dev/null &); (timeout 3 redis-cli SUBSCRIBE orders < /dev/null > /dev/null &); until [ "$(redis-cli PUBSUB NUMSUB orders | tail -1)" = 2 ]; do sleep 0.1; done

$ redis-cli PUBSUB CHANNELS
1) "invoices"
2) "orders"

$ redis-cli PUBSUB CHANNELS 'inv*'
1) "invoices"

$ redis-cli PUBSUB NUMSUB orders invoices nobody
1) "orders"
2) (integer) 2
3) "invoices"
4) (integer) 1
5) "nobody"
6) (integer) 0

$ sleep 3; redis-cli PUBSUB CHANNELS
(empty array)
```

Channels exist only while someone listens: once the two subscribers timed out, the list was empty. There is nothing to create or delete. The order of `PUBSUB CHANNELS` is not defined. Pattern subscriptions and sharded channels have commands of their own, in the next two lessons.

Channels are independent of keys and databases: a channel named `user:1` has nothing to do with the key `user:1`, and a message published on database 0 reaches subscribers connected to any database.

```mistakes
- **Publishing before anyone subscribes.** The message is dropped; PUBLISH returns 0.
- **Sending ordinary commands on a RESP2 subscribed connection.** Use a second connection, or RESP3.
- **Waiting a fixed time for a subscriber.** Poll PUBSUB NUMSUB until it is there.
- **Expecting channels to be per database.** They are global to the server.
```

## Practice

```quiz
id: ch-zero
question: PUBLISH returns 0. What happened to the message?
options:
  - It was queued for later
  - text: Nobody was subscribed, so it was dropped
    correct: true
  - It failed
  - It went to a pattern subscriber
explain: Pub/sub stores nothing.
```

```quiz
id: ch-mode
question: A RESP2 connection has subscribed. Which command can it still send?
options:
  - GET
  - text: PING
    correct: true
  - PUBLISH
  - SET
explain: Only subscription commands, PING, RESET and QUIT.
```

```task
id: ch-listen
title: Listen and publish
goal: |
  In one command line, subscribe to the channel `deploys` in the background for 3 seconds, writing what arrives to `~/lab/deploys.out`; wait until the subscription is registered; publish `v1.2 live` to `deploys`; and wait for the subscriber to finish.
setup: |
  mkdir -p /home/learner/lab
  rm -f /home/learner/lab/deploys.out
hints:
  - "`(timeout 3 redis-cli SUBSCRIBE deploys < /dev/null > ~/lab/deploys.out &)`"
  - "`until [ \"$(redis-cli PUBSUB NUMSUB deploys | tail -1)\" = 1 ]; do sleep 0.1; done; redis-cli PUBLISH deploys 'v1.2 live'; sleep 3`"
checks:
  - name: the message arrived
    run: grep -c -x 'v1.2 live' /home/learner/lab/deploys.out
    expect: "1"
  - name: it came on deploys
    run: grep -A1 -x message /home/learner/lab/deploys.out | sed -n 2p
    expect: deploys
solution: |
  (timeout 3 redis-cli SUBSCRIBE deploys < /dev/null > ~/lab/deploys.out &); until [ "$(redis-cli PUBSUB NUMSUB deploys | tail -1)" = 1 ]; do sleep 0.1; done; redis-cli PUBLISH deploys 'v1.2 live'; sleep 3
```
