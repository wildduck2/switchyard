---
id: enabling-notifications
title: Keyspace and keyevent notifications
summary: "Have Redis tell you when keys change: notify-keyspace-events turns on events by class, and Redis publishes them on pub/sub channels, __keyspace@db__:key carrying the event and __keyevent@db__:event carrying the key. See every flag, the classes left out of A, how expired events are timed by deletion rather than by the TTL, and what notifications cannot promise."
minutes: 35
objectives:
  - Enable notifications with `notify-keyspace-events` and read its flags
  - Tell keyspace channels from keyevent channels, and subscribe to each
  - 'Know which classes `A` leaves out: new key, key-miss, overwritten and type-changed'
  - Explain when an expired event fires, and show it with active expiry turned off
  - 'Know the limits: at-most-once, per node, and a cost on every write'
sources:
  - title: "Keyspace notifications"
    url: https://redis.io/docs/latest/develop/pubsub/keyspace-notifications/
  - title: "redis.conf: event notification"
    url: https://raw.githubusercontent.com/redis/redis/8.10.3/redis.conf
---

## Events on pub/sub

**Keyspace notifications** turn writes into pub/sub messages ([[pub-sub]]): a cache can learn that a key changed, a job runner that a lock expired, a dashboard that a counter moved. They are off by default, because every write then also publishes:

```console runnable
$ redis-cli CONFIG GET notify-keyspace-events
1) "notify-keyspace-events"
2) ""
```

Each event goes to two kinds of channel. On `__keyspace@<db>__:<key>` the message is the event name: "what happened to this key". On `__keyevent@<db>__:<event>` the message is the key name: "which keys had this happen". `K` turns on the first, `E` the second, and other letters choose the event classes. `A` means all the common classes:

```console runnable
$ redis-cli CONFIG SET notify-keyspace-events KEA
OK

$ (timeout 3 redis-cli PSUBSCRIBE '__key*__:*' < /dev/null > ev.out &); until [ "$(redis-cli PUBSUB NUMPAT)" = 1 ]; do sleep 0.1; done

$ redis-cli SET k1 v > /dev/null; redis-cli EXPIRE k1 100 > /dev/null; redis-cli LPUSH queue job > /dev/null; redis-cli DEL k1 > /dev/null

$ sleep 3; grep -A3 -x pmessage ev.out | grep -v -e '^--$' -e '^pmessage$' -e '^__key\*__:\*$' | paste - -
__keyspace@0__:k1	set
__keyevent@0__:set	k1
__keyspace@0__:k1	expire
__keyevent@0__:expire	k1
__keyspace@0__:queue	lpush
__keyevent@0__:lpush	queue
__keyspace@0__:k1	del
__keyevent@0__:del	k1
```

Every command produced one message on each family. The event name is usually the command's name in lower case.

## The flags

| Flag | Events |
|---|---|
| `K` | publish on `__keyspace@db__:key` |
| `E` | publish on `__keyevent@db__:event` |
| `g` | generic: `del`, `expire`, `rename_from`, `rename_to`, `copy_to`, `persist`... |
| `$` `l` `s` `h` `z` `t` `a` | string, list, set, hash, sorted set, stream and array commands |
| `x` | `expired`: a key was deleted because its TTL passed |
| `e` | `evicted`: a key was deleted to stay under `maxmemory` |
| `d` | module key types |
| `n` | `new`: a key was created |
| `m` | `keymiss`: a read found no key |
| `o` | `overwritten`: a key's value was replaced |
| `c` | `type_changed`: a key's type changed |
| `S` `T` `I` `V` | hash field events, in the next lesson |
| `A` | alias for `g$lshzxetad` |

`A` leaves out `n`, `m`, `o` and `c` because they fire on almost every command; ask for them by name. Without `K` or `E` nothing is published at all, whatever else is set. An unknown letter is refused, and the server lists the valid ones:

```console runnable
$ redis-cli CONFIG SET notify-keyspace-events Q
(error) ERR CONFIG SET failed (possibly related to argument 'notify-keyspace-events') - Invalid event class character. Use 'Ag$lshzxeKEtmdnocaSTIV'.
```

## Expired events

The most used setting is `Ex` and the channel `__keyevent@0__:expired`, for "tell me when keys expire". The event fires when Redis **deletes** the key, not at the moment its TTL passes. Redis deletes expired keys two ways ([[expiry]]): lazily, when a client touches one, and actively, by sampling keys with TTLs in the background several times a second. With active expiry turned off (a debugging switch), an expired key that nobody touches is never deleted, and its event never fires:

```console runnable
$ redis-cli CONFIG SET notify-keyspace-events Ex
OK

$ redis-cli DEBUG SET-ACTIVE-EXPIRE 0
OK

$ (timeout 4 redis-cli --raw SUBSCRIBE __keyevent@0__:expired < /dev/null > expired.out &); until [ "$(redis-cli PUBSUB NUMSUB __keyevent@0__:expired | tail -1)" = 1 ]; do sleep 0.1; done

$ redis-cli SET lazy v PX 100 > /dev/null; sleep 1; echo "events after 1 s: $(grep -c -x lazy expired.out)"
events after 1 s: 0

$ redis-cli GET lazy; sleep 0.2; echo "events after the GET: $(grep -c -x lazy expired.out)"
(nil)
events after the GET: 1

$ redis-cli DEBUG SET-ACTIVE-EXPIRE 1
OK
```

With active expiry on, as in production, a key is usually deleted soon after its TTL, but a database with many expiring keys can lag. Never rely on an expired event for exact timing. `evicted` events (`e`) fire only when `maxmemory` forces deletions.

## What notifications cannot promise

- **At most once.** They are pub/sub messages: a listener that is disconnected misses them, with no history to catch up from.
- **Per node.** In a cluster each node publishes events only for its own keys, so a listener must subscribe on every primary.
- **Not free.** Each enabled class adds a publish to matching writes. Enable only the classes you consume.

For changes that must not be lost, write them to a stream ([[streams]]) as part of the same write.

```console runnable
$ redis-cli CONFIG SET notify-keyspace-events ''
OK
```

```mistakes
- **Setting only class letters, without K or E.** Nothing is published.
- **Expecting new-key or key-miss events from A.** n, m, o and c must be named.
- **Using expired events as a precise timer.** They fire on deletion, which can lag the TTL.
- **Subscribing on one node of a cluster.** Each node publishes only its own keys.
- **Relying on notifications for durability.** A disconnected listener misses them.
```

## Practice

```quiz
id: en-families
question: Which channel carries the key name as its message?
options:
  - __keyspace@0__:mykey
  - text: __keyevent@0__:del
    correct: true
  - __key@0__:del
  - __keyspace@0__:del
explain: keyspace channels name the key and carry the event.
```

```quiz
id: en-expired
question: When does Redis publish an expired event?
options:
  - At the exact moment the TTL passes
  - text: When it deletes the key, lazily on access or in its background sampling
    correct: true
  - When the key is next written
  - Never
explain: Deletion, not the TTL, triggers it.
```

```quiz
id: en-new
question: notify-keyspace-events is KEA. Do you get new-key events?
options:
  - Yes
  - text: No; n is not part of A
    correct: true
  - Only for strings
  - Only on keyevent channels
explain: n, m, o and c must be named.
```

```task
id: en-expiries
title: Watch for expiries
goal: |
  Turn on keyevent notifications for expired keys only. Then, in one command line, subscribe in the background for 3 seconds to the expired channel of database 0, writing to `~/lab/expired.out`; wait until subscribed; set `session:9` with a 100 ms TTL; and wait for the subscriber to finish.
setup: |
  mkdir -p /home/learner/lab
  rm -f /home/learner/lab/expired.out
  redis-cli CONFIG SET notify-keyspace-events '' >/dev/null
hints:
  - "`redis-cli CONFIG SET notify-keyspace-events Ex`"
  - "`(timeout 3 redis-cli SUBSCRIBE __keyevent@0__:expired < /dev/null > ~/lab/expired.out &); until [ \"$(redis-cli PUBSUB NUMSUB __keyevent@0__:expired | tail -1)\" = 1 ]; do sleep 0.1; done; redis-cli SET session:9 x PX 100; sleep 3`"
checks:
  - name: notifications are Ex
    run: redis-cli CONFIG GET notify-keyspace-events | tail -1 | grep -o . | sort | tr -d '\n'
    expect: Ex
  - name: the expiry was announced
    run: grep -c -x session:9 /home/learner/lab/expired.out
    expect: "1"
solution: |
  redis-cli CONFIG SET notify-keyspace-events Ex
  (timeout 3 redis-cli SUBSCRIBE __keyevent@0__:expired < /dev/null > ~/lab/expired.out &); until [ "$(redis-cli PUBSUB NUMSUB __keyevent@0__:expired | tail -1)" = 1 ]; do sleep 0.1; done; redis-cli SET session:9 x PX 100; sleep 3
```
