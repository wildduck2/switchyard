---
id: inspecting-streams
title: Inspecting streams and groups
summary: "XINFO GROUPS, XINFO CONSUMERS and XINFO STREAM FULL show everything a stream and its groups know: each group's position, entries read and lag, each consumer's pending count, idle and inactive times, and the full PEL. Read them to tell a slow group from a stuck consumer."
minutes: 30
objectives:
  - Read a group's `last-delivered-id`, `entries-read`, `pending` and `lag` with `XINFO GROUPS`
  - Read each consumer's `pending`, `idle` and `inactive` with `XINFO CONSUMERS`
  - Read the whole stream, groups and PELs with `XINFO STREAM FULL`, bounded with `COUNT`
  - Tell a group that is behind from a consumer that is stuck
sources:
  - title: "XINFO GROUPS"
    url: https://redis.io/docs/latest/commands/xinfo-groups/
  - title: "XINFO CONSUMERS"
    url: https://redis.io/docs/latest/commands/xinfo-consumers/
  - title: "XINFO STREAM"
    url: https://redis.io/docs/latest/commands/xinfo-stream/
---

## A stream with work in flight

```console runnable
$ for i in $(seq 1 10); do redis-cli XADD work $i-0 job j$i > /dev/null; done

$ redis-cli XGROUP CREATE work fast 0
OK

$ redis-cli XGROUP CREATE work slow 0
OK

$ redis-cli XREADGROUP GROUP fast a COUNT 10 STREAMS work '>' > /dev/null

$ redis-cli XACK work fast 1-0 2-0 3-0 4-0 5-0 6-0 7-0 8-0
(integer) 8

$ redis-cli XREADGROUP GROUP slow b COUNT 3 STREAMS work '>' > /dev/null
```

## XINFO GROUPS

```console runnable
$ redis-cli XINFO GROUPS work
1)  1) "name"
    2) "fast"
    3) "consumers"
    4) (integer) 1
    5) "pending"
    6) (integer) 2
    7) "last-delivered-id"
    8) "10-0"
    9) "entries-read"
   10) (integer) 10
   11) "lag"
   12) (integer) 0
2)  1) "name"
    2) "slow"
    3) "consumers"
    4) (integer) 1
    5) "pending"
    6) (integer) 3
    7) "last-delivered-id"
    8) "3-0"
    9) "entries-read"
   10) (integer) 3
   11) "lag"
   12) (integer) 7
```

For each group:

- **`consumers`**: how many consumers it has.
- **`pending`**: entries delivered and not acknowledged. `fast` has 2, `slow` 3.
- **`last-delivered-id`**: how far the group has handed out entries.
- **`entries-read`**: how many entries the group has read.
- **`lag`**: entries in the stream the group has not delivered yet. `fast` 0, `slow` 7. A growing lag means the group's consumers cannot keep up.

## XINFO CONSUMERS

```console runnable
$ redis-cli XINFO CONSUMERS work slow
1) 1) "name"
   2) "b"
   3) "pending"
   4) (integer) 3
   5) "idle"
   6) (integer) 8
   7) "inactive"
   8) (integer) 8
```

For each consumer:

- **`pending`**: entries it holds.
- **`idle`**: milliseconds since its last attempted interaction, any read or claim.
- **`inactive`** (7.2): milliseconds since its last **successful** interaction, a read that returned entries or a claim. A consumer that keeps polling an empty stream has a small idle and a growing inactive; a consumer that crashed has both growing.

A high `lag` with healthy consumers says "add workers". A consumer with pending entries and a growing `idle` says "this one is stuck", and its entries need claiming.

## XINFO STREAM FULL

`XINFO STREAM key FULL [COUNT n]` returns everything: the stream's fields, its entries, and for each group its consumers and full PEL. `COUNT` limits the entries and PEL items it returns, 10 by default, and `COUNT 0` returns all, which on a big stream is a big reply:

```console runnable
$ redis-cli XINFO STREAM work FULL COUNT 2 | head -40
length
10
radix-tree-keys
1
radix-tree-nodes
1
last-generated-id
10-0
max-deleted-entry-id
0-0
entries-added
10
recorded-first-entry-id
1-0
idmp-duration
100
idmp-maxsize
100
pids-tracked
0
iids-tracked
0
iids-added
0
iids-duplicates
0
entries
1-0
job
j1
2-0
job
j2
groups
name
fast
last-delivered-id
10-0
entries-read
10
```

It is the one-call snapshot for debugging a group; for monitoring, the cheaper `XINFO GROUPS` is enough.

```mistakes
- **Reading pending as lag.** Pending is delivered and unacknowledged; lag is not delivered yet.
- **Reading a small idle as healthy.** A consumer polling an empty stream has a small idle; check inactive.
- **Running XINFO STREAM FULL COUNT 0 on a large stream.** It returns every entry and PEL item.
```

## Practice

```quiz
id: is-lag
question: A group's lag keeps growing while its consumers are all active. What does it mean?
options:
  - A consumer crashed
  - text: The consumers cannot keep up with new entries; add more
    correct: true
  - Entries are being deleted
  - The group was created with $
explain: Lag is entries not yet delivered.
```

```quiz
id: is-inactive
question: What does XINFO CONSUMERS' inactive field measure?
options:
  - Time since the consumer was created
  - text: Time since its last successful read or claim
    correct: true
  - Time since its last acknowledgement
  - Its pending count
explain: Idle counts any attempt; inactive counts only successful ones.
```

```task
id: is-report
title: A health report
goal: |
  The stream `pipe` has the group `etl`. Write its `pending` and `lag`, on two lines, to `~/lab/etl.txt`.
setup: |
  mkdir -p /home/learner/lab
  redis-cli DEL pipe >/dev/null
  for i in 1 2 3 4 5 6; do redis-cli XADD pipe $i-0 r $i >/dev/null; done
  redis-cli XGROUP CREATE pipe etl 0 >/dev/null
  redis-cli XREADGROUP GROUP etl c1 COUNT 4 STREAMS pipe '>' >/dev/null
  redis-cli XACK pipe etl 1-0 >/dev/null
hints:
  - "`redis-cli --raw XINFO GROUPS pipe | grep -A1 -x pending | tail -1`"
checks:
  - name: etl.txt says 3 then 2
    run: cat /home/learner/lab/etl.txt
    expect: |
      3
      2
solution: |
  redis-cli --raw XINFO GROUPS pipe | grep -A1 -x pending | tail -1 > ~/lab/etl.txt
  redis-cli --raw XINFO GROUPS pipe | grep -A1 -x lag | tail -1 >> ~/lab/etl.txt
```
