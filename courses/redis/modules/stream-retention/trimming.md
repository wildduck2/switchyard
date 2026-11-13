---
id: trimming
title: Trimming a stream
summary: "Streams grow until something trims them. Cap one by length with MAXLEN or by age with MINID, on every XADD or with XTRIM, exactly with = or cheaply with ~, bounded with LIMIT. See why ~ is the right default, and what XSETID, the internal command that moves a stream's last ID, is for."
minutes: 30
objectives:
  - Trim by count with `MAXLEN` and by ID, and so by age, with `MINID`
  - Trim on every append with `XADD ... MAXLEN` or `MINID`, or separately with `XTRIM`
  - Choose exact `=` or approximate `~` trimming, and bound the work with `LIMIT`
  - Say what happens to consumer groups' pending entries when entries are trimmed
  - Say what `XSETID` does and who uses it
sources:
  - title: "XTRIM"
    url: https://redis.io/docs/latest/commands/xtrim/
  - title: "XSETID"
    url: https://redis.io/docs/latest/commands/xsetid/
---

## MAXLEN and MINID

`XTRIM key MAXLEN n` keeps the newest n entries; `XTRIM key MINID id` removes every entry with an ID lower than `id`. Each returns how many entries it removed:

```console runnable
$ for i in $(seq 1 20); do redis-cli XADD log $i-0 n $i > /dev/null; done

$ redis-cli XTRIM log MAXLEN = 15
(integer) 5

$ redis-cli XTRIM log MINID = 10-0
(integer) 4

$ redis-cli XRANGE log - + COUNT 1 | head -1
10-0
```

Because IDs are times, `MINID` is retention by age: keep the last 24 hours is `MINID` of now minus 86,400,000 ms. `MAXLEN` is retention by size.

## On every append

The same options on `XADD` trim as part of the append, which keeps a stream bounded with no separate job:

```console runnable
$ for i in $(seq 21 40); do redis-cli XADD log MAXLEN = 10 $i-0 n $i > /dev/null; done

$ redis-cli XLEN log
(integer) 10
```

## ~ : approximately

`=` trims exactly, which can mean editing inside a listpack node. `~` trims only **whole nodes**, so it may keep a few more entries than asked, and it is much cheaper:

```console runnable
$ for i in $(seq 1 1000); do echo "XADD big * n $i"; done | redis-cli --pipe > /dev/null

$ redis-cli XTRIM big MAXLEN '~' 150
(integer) 800

$ redis-cli XLEN big
(integer) 200
```

It removed 800 entries in whole nodes of 100 and left 200: removing one more node would have gone under 150. For retention, "about 150" is what you mean anyway, and `~` is the recommended form: `XADD key MAXLEN ~ 100000 * ...`.

`LIMIT n` caps how many entries one trim may remove, with `~` only, so a stream that has grown far past its limit is cut down over several appends rather than in one long command.

## Trimming and consumer groups

Trimming removes entries even if a group has not delivered or acknowledged them. Their IDs may stay in a PEL, pointing at nothing, until `XAUTOCLAIM` clears them, as the claiming lesson showed. Trim with a margin above what your consumers can lag, or use the `ACKED` policy of the deletion-policies lesson, which trims only what every group has acknowledged.

## XSETID

`XSETID key last-id [ENTRIESADDED n] [MAXDELETEDID id]` sets a stream's last-generated ID and its counters. It is how replication and the AOF rewrite record a stream whose newest entries were deleted, so new IDs still never repeat. It is marked internal; an application would use it only to make a new stream's IDs start above some value:

```console runnable
$ redis-cli XSETID log 1000-0
OK

$ redis-cli XADD log '*' n next
"1794567750596-0"
```

The next generated ID is above `1000-0`, as it must be; here the clock is far above it anyway.

```mistakes
- **Never trimming.** A stream grows until memory runs out; trim on XADD.
- **Using = everywhere.** ~ is far cheaper and the extra entries are harmless.
- **Expecting ~ to trim to exactly n.** It keeps whole nodes, so a few more remain.
- **Trimming below what consumers have processed.** Unprocessed entries are lost; trim with a margin or with ACKED.
```

## Practice

```quiz
id: tr-minid
question: How do you keep only the entries from the last hour?
options:
  - XTRIM s MAXLEN 3600
  - text: XTRIM s MINID with the current time in ms minus 3,600,000
    correct: true
  - EXPIRE s 3600
  - XDEL s with old IDs
explain: IDs are times, so MINID is retention by age.
```

```quiz
id: tr-approx
question: Why prefer MAXLEN ~ to MAXLEN =?
options:
  - It is exact
  - text: It removes whole nodes only, which is much cheaper; a few extra entries remain
    correct: true
  - It keeps more history
  - = is deprecated
explain: Approximate trimming avoids editing inside nodes.
```

```task
id: tr-cap
title: A capped event log
goal: |
  Append the entries `1-0` to `50-0` to the stream `clicks`, each with the field `n`, so that the stream never holds more than 20 entries exactly. It must end with entries `31-0` to `50-0`.
setup: |
  redis-cli DEL clicks >/dev/null
hints:
  - '`XADD clicks MAXLEN = 20 $i-0 n $i` in a loop.'
checks:
  - name: 20 entries, from 31-0 to 50-0
    run: redis-cli --raw XLEN clicks; redis-cli --raw XRANGE clicks - + COUNT 1 | head -1; redis-cli --raw XREVRANGE clicks + - COUNT 1 | head -1
    expect: |
      20
      31-0
      50-0
solution: |
  for i in $(seq 1 50); do redis-cli XADD clicks MAXLEN = 20 $i-0 n $i; done
```
