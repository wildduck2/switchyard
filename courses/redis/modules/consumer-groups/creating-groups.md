---
id: creating-groups
title: Creating consumer groups
summary: "A consumer group lets several workers share one stream, each entry delivered to one of them, with the group remembering what it has handed out. Create groups with XGROUP CREATE from the start, from now or from an ID, move them with SETID, add and remove consumers, and destroy them."
minutes: 30
objectives:
  - Explain what a consumer group adds to a stream
  - Create a group with `XGROUP CREATE`, from `0`, from `$` or from an ID, with `MKSTREAM` and `ENTRIESREAD`
  - Move a group's position with `XGROUP SETID`
  - Create and delete consumers with `XGROUP CREATECONSUMER` and `DELCONSUMER`, and remove a group with `XGROUP DESTROY`
  - List a stream's groups with `XINFO GROUPS`
sources:
  - title: "Redis streams: consumer groups"
    url: https://redis.io/docs/latest/develop/data-types/streams/
  - title: "XGROUP CREATE"
    url: https://redis.io/docs/latest/commands/xgroup-create/
  - title: "XGROUP SETID"
    url: https://redis.io/docs/latest/commands/xgroup-setid/
---

## Sharing a stream

With `XREAD`, every reader gets every entry. A **consumer group** changes that: the group is a named reader of the stream, its **consumers** are the workers in it, and each new entry is delivered to **one** consumer of the group. The group remembers:

- its **last-delivered ID**, so new reads continue where the group left off;
- a **pending entries list** (PEL) of entries delivered but not yet acknowledged, with who has each, which the next lessons use to recover from crashed workers.

A stream can have many groups, and each gets every entry: one group for emailing, another for analytics, each sharing the work among its own consumers.

## XGROUP CREATE

`XGROUP CREATE key group id` creates a group whose last-delivered ID is `id`:

```console runnable
$ redis-cli XGROUP CREATE stream:orders billing 0
OK

$ redis-cli XGROUP CREATE stream:orders shipping '$'
OK

$ redis-cli XGROUP CREATE stream:orders billing 0
(error) BUSYGROUP Consumer Group name already exists
```

- **`0`**: the group starts before the first entry, so it will be delivered the whole stream, 1,000 orders.
- **`$`**: the group starts at the current end, and only sees entries added from now.
- An explicit ID starts the group just after it.

Creating a group that exists fails with `BUSYGROUP`. The stream must exist, unless `MKSTREAM` creates it empty:

```console runnable
$ redis-cli XGROUP CREATE jobs:new workers '$' MKSTREAM
OK

$ redis-cli TYPE jobs:new
stream
```

`ENTRIESREAD n` (7.0) tells the group how many entries it has already read, so its **lag**, the number of entries not yet delivered, is right from the start. Without it Redis works it out when it can.

## XGROUP SETID

`XGROUP SETID key group id` moves a group's last-delivered ID, to replay entries or to skip them:

```console runnable
$ redis-cli XGROUP SETID stream:orders billing 1767226590000-0
OK

$ redis-cli XINFO GROUPS stream:orders
1)  1) "name"
    2) "billing"
    3) "consumers"
    4) (integer) 0
    5) "pending"
    6) (integer) 0
    7) "last-delivered-id"
    8) "1767226590000-0"
    9) "entries-read"
   10) (nil)
   11) "lag"
   12) (nil)
2)  1) "name"
    2) "shipping"
    3) "consumers"
    4) (integer) 0
    5) "pending"
    6) (integer) 0
    7) "last-delivered-id"
    8) "1767226599000-0"
    9) "entries-read"
   10) (nil)
   11) "lag"
   12) (integer) 0
```

`billing` will now be delivered only the last nine orders. `XINFO GROUPS` lists each group with its consumers, pending count, last-delivered ID, entries read and lag. `shipping`, created at the end, has a lag of 0. `billing`'s entries read and lag are nil: after `SETID` to an arbitrary ID, Redis cannot know how many entries the group has read, unless `ENTRIESREAD` tells it. It works the lag out again as the group reads on.

## Consumers

A consumer is created the first time it reads with `XREADGROUP`, which the next lesson does. `XGROUP CREATECONSUMER` creates one explicitly, and `XGROUP DELCONSUMER` deletes one, returning how many pending entries it held, which are **dropped** from the PEL:

```console runnable
$ redis-cli XGROUP CREATECONSUMER stream:orders billing worker-1
(integer) 1

$ redis-cli XGROUP DELCONSUMER stream:orders billing worker-1
(integer) 0

$ redis-cli XGROUP DESTROY jobs:new workers
(integer) 1
```

`XGROUP DESTROY` removes a group and its PEL. Before deleting a consumer that still has pending entries, claim them for another, which the claiming lesson covers, or they are never processed.

```mistakes
- **Creating a group with $ and expecting the existing entries.** $ starts at the end; use 0 to process the backlog.
- **Treating BUSYGROUP as a failure at start-up.** It means the group exists; workers can ignore it.
- **Deleting a consumer with pending entries.** They are dropped from the PEL; claim them first.
- **Expecting one group's consumers to share entries with another group.** Each group gets every entry.
```

## Practice

```quiz
id: cg-dollar
question: A group is created with $ on a stream of 500 entries. How many of them will it deliver?
options:
  - '500'
  - text: 'None; only entries added after it was created'
    correct: true
  - The last one
  - '1'
explain: $ is the current end; 0 would deliver all 500.
```

```quiz
id: cg-two-groups
question: A stream has groups A and B, each with two consumers. One entry is added. How many consumers receive it?
options:
  - '4'
  - '1'
  - text: '2: one consumer in each group'
    correct: true
  - '0'
explain: Every group gets every entry; within a group, one consumer gets it.
```

```task
id: cg-create
title: Two groups
goal: |
  On the stream `events`, create the group `audit` that will be delivered every existing entry, and the group `alerts` that will only see new entries.
setup: |
  redis-cli DEL events >/dev/null
  for i in 1 2 3; do redis-cli XADD events $i-0 n $i >/dev/null; done
hints:
  - '`XGROUP CREATE events audit 0` and `XGROUP CREATE events alerts $`.'
checks:
  - name: audit lags by 3 and alerts by 0
    run: redis-cli --raw XINFO GROUPS events | grep -A1 -x lag | grep -vx -e lag -e -- | tr '\n' ' '
    expect: 0 3
solution: |
  redis-cli XGROUP CREATE events audit 0
  redis-cli XGROUP CREATE events alerts '$'
```
