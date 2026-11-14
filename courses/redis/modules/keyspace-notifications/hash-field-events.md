---
id: hash-field-events
title: Hash field events
summary: "Learn which fields of a hash changed, not just that the hash did: 8.8's subkey notifications publish field-level events on four channel families, chosen with the S, T, I and V flags, including hexpired when a field's own TTL passes. Read each family's channel and payload format, and pick the one that fits a listener."
minutes: 25
objectives:
  - Explain what key-level hash events cannot tell a listener
  - Enable field-level events with the `S`, `T`, `I` and `V` flags
  - Read the channel and payload of each family, including the length-prefixed field lists
  - Watch a field expire with `hexpired`
  - Choose the family that fits a listener
sources:
  - title: "Subkey notifications"
    url: https://redis.io/docs/latest/develop/pubsub/subkeyspace-notifications/
  - title: "Keyspace notifications"
    url: https://redis.io/docs/latest/develop/pubsub/keyspace-notifications/
---

## Which fields?

With `h` notifications on, `HSET user:900 plan pro` publishes `hset` for `user:900`. A listener caching only some fields cannot tell whether the field it cares about changed, so it has to reread the hash. And since hash fields can carry their own TTLs ([[hashes]]), an `hexpired` event that names only the key says little.

**Subkey notifications** (8.8) name the fields. Four flags choose four channel families, each a different way to subscribe:

| Flag | Channel | Message |
|---|---|---|
| `S` | `__subkeyspace@db__:key` | `event\|fields` |
| `T` | `__subkeyevent@db__:event` | `key\|fields` |
| `I` | `__subkeyspaceitem@db__:key` + newline + field | `event` |
| `V` | `__subkeyspaceevent@db__:event\|key` | `fields` |

Field lists are written `length:name`, separated by commas, so names can hold any character; keys in `T` messages are written the same way. They also need the class flag `h`, which covers hash commands and hash field expiry alike.

## All four families

```console runnable
$ redis-cli CONFIG SET notify-keyspace-events STIVhx
OK

$ (timeout 3 redis-cli --raw PSUBSCRIBE '__sub*' < /dev/null > sub.out &); until [ "$(redis-cli PUBSUB NUMPAT)" = 1 ]; do sleep 0.1; done

$ redis-cli HSET user:900 name Ada plan pro > /dev/null; redis-cli HDEL user:900 plan > /dev/null

$ sleep 3; grep -v -x -e pmessage -e '__sub\*' -e psubscribe -e 1 sub.out
__subkeyspace@0__:user:900
hset|4:name,4:plan
__subkeyevent@0__:hset
8:user:900|4:name,4:plan
__subkeyspaceitem@0__:user:900
name
hset
__subkeyspaceitem@0__:user:900
plan
hset
__subkeyspaceevent@0__:hset|user:900
4:name,4:plan
__subkeyspace@0__:user:900
hdel|4:plan
__subkeyevent@0__:hdel
8:user:900|4:plan
__subkeyspaceitem@0__:user:900
plan
hdel
__subkeyspaceevent@0__:hdel|user:900
4:plan
```

Reading the `HSET` events:

- `S`: on the key's own channel, `hset|4:name,4:plan`, the event and both fields.
- `T`: on the event's channel, `8:user:900|4:name,4:plan`, the key and the fields.
- `I`: one message per field, on a channel naming the key and the field, with a newline between them; the message is just `hset`.
- `V`: on a channel naming both the event and the key, `4:name,4:plan`.

The `HDEL` produced the same four for the one field, `plan`.

## A field expires

A field with its own TTL produces `hexpired` with the field named, here through the `S` family only:

```console runnable
$ redis-cli CONFIG SET notify-keyspace-events Sh
OK

$ (timeout 3 redis-cli --raw SUBSCRIBE __subkeyspace@0__:user:900 < /dev/null > field.out &); until [ "$(redis-cli PUBSUB NUMSUB __subkeyspace@0__:user:900 | tail -1)" = 1 ]; do sleep 0.1; done

$ redis-cli HSET user:900 otp 123456 > /dev/null; redis-cli HPEXPIRE user:900 100 FIELDS 1 otp > /dev/null; sleep 0.5; redis-cli HGET user:900 otp
(nil)

$ sleep 3; grep '|' field.out
hset|3:otp
hexpire|3:otp
hexpired|3:otp

$ redis-cli CONFIG SET notify-keyspace-events ''
OK
```

The field's life is all there: set, given a TTL, expired. `hexpired` belongs to the hash class `h`, not to the key-expiry class `x`, so `Sx` alone would publish nothing here. A one-time password stored as a field can now announce its own expiry.

## Choosing a family

- One listener per hash, wanting all its changes: **S**, subscribe to `__subkeyspace@0__:<key>`.
- One listener for an event across all hashes, such as every `hexpired`: **T**, `__subkeyevent@0__:hexpired`.
- A listener interested in one field of one hash: **I**, a channel per field, which `PSUBSCRIBE` can match.
- A listener for one event on one hash: **V**, `__subkeyspaceevent@0__:hset|<key>`.

Enable only the families you subscribe to: each one is another publish on every matching write. The limits of the previous lesson apply unchanged: at most once, per node.

```mistakes
- **Enabling S without h.** The family chooses channels; the class flag chooses events, and hexpired is in h, not x.
- **Splitting field lists on commas.** Names are length-prefixed and may contain commas; parse by length.
- **Enabling all four families when one is used.** Each adds a publish per write.
```

## Practice

```quiz
id: hf-why
question: What does a subkey event add over an h keyspace event?
options:
  - Delivery guarantees
  - text: The names of the fields that changed
    correct: true
  - The old values
  - Persistence
explain: Key-level events only name the key.
```

```quiz
id: hf-format
question: What does 4:name,4:plan mean in a subkey message?
options:
  - Four fields
  - text: The fields name and plan, each prefixed by its length
    correct: true
  - Positions in the hash
  - TTLs
explain: Length prefixes let names hold any character.
```

```task
id: hf-otp
title: Announce expiring codes
goal: |
  Enable subkey-keyevent notifications for hash events, so that every expired hash field in any hash is published on `__subkeyevent@0__:hexpired`. Then, in one command line, subscribe in the background for 3 seconds to that channel, writing to `~/lab/otp.out`; wait until subscribed; give the hash `codes` a field `u1` with a 100 ms TTL; and wait for the subscriber to finish.
setup: |
  mkdir -p /home/learner/lab
  rm -f /home/learner/lab/otp.out
  redis-cli DEL codes >/dev/null
  redis-cli CONFIG SET notify-keyspace-events '' >/dev/null
hints:
  - "`redis-cli CONFIG SET notify-keyspace-events Th`"
  - "`redis-cli HSET codes u1 4242; redis-cli HPEXPIRE codes 100 FIELDS 1 u1`"
checks:
  - name: the expiry named the hash and field
    run: grep -c -x '5:codes|2:u1' /home/learner/lab/otp.out
    expect: "1"
solution: |
  redis-cli CONFIG SET notify-keyspace-events Th
  (timeout 3 redis-cli SUBSCRIBE __subkeyevent@0__:hexpired < /dev/null > ~/lab/otp.out &); until [ "$(redis-cli PUBSUB NUMSUB __subkeyevent@0__:hexpired | tail -1)" = 1 ]; do sleep 0.1; done; redis-cli HSET codes u1 4242; redis-cli HPEXPIRE codes 100 FIELDS 1 u1; sleep 3
```
