---
id: adding-entries
title: Adding entries
summary: "A stream is an append-only log of entries, each a small map of fields with a time-based ID. Append with XADD and its ID forms, count with XLEN, refuse to create a stream with NOMKSTREAM, and since 8.6 make appends idempotent with IDMP and IDMPAUTO so a producer's retry never writes an entry twice."
minutes: 40
objectives:
  - Append entries with `XADD`, and read the parts of an entry ID
  - Use the ID forms `*`, an explicit ID and `ms-*`, and the rule that IDs only grow
  - Count entries with `XLEN`, and avoid creating a stream with `NOMKSTREAM`
  - Make appends idempotent with `IDMP` and `IDMPAUTO`, and configure them with `XCFGSET`
  - Say what `XIDMPRECORD` is for
sources:
  - title: "Redis streams"
    url: https://redis.io/docs/latest/develop/data-types/streams/
  - title: "Stream idempotency"
    url: https://redis.io/docs/latest/develop/data-types/streams/idempotency/
  - title: "XADD"
    url: https://redis.io/docs/latest/commands/xadd/
  - title: "XCFGSET"
    url: https://redis.io/docs/latest/commands/xcfgset/
---

## A log of entries

A **stream** is an append-only sequence of entries. Each entry has an **ID** and a set of field-value pairs, like a small hash. Entries are never changed in place, only appended and eventually trimmed, and many consumers can read the same stream, each at its own position. That makes streams the type for event logs, activity feeds, sensor data and job queues that need acknowledgement ([streams](https://redis.io/docs/latest/develop/data-types/streams/)).

```console runnable
$ redis-cli XADD sensor:7 '*' temp 21.5 hum 40
"1794567225742-0"

$ redis-cli XADD sensor:7 '*' temp 21.7 hum 41
"1794567225744-0"

$ redis-cli XLEN sensor:7
(integer) 2

$ redis-cli XLEN stream:orders
(integer) 1000
```

`XADD key * field value ...` appends an entry and returns its ID. The `*` asks the server to generate it, and it needs quotes in the shell. `XLEN` counts entries in O(1); the lab's order stream has 1,000.

## The ID

An ID is two numbers, `milliseconds-sequence`: the server's clock in Unix milliseconds when the entry was added, and a sequence number for entries added in the same millisecond. IDs always grow: an entry's ID is greater than every ID before it, so the stream is ordered by time, and an ID tells you roughly when its entry was written.

If the clock goes backwards, the server keeps using the last millisecond and raises the sequence, so the rule holds.

You can give the ID yourself, as long as it is greater than the last:

```console runnable
$ redis-cli XADD manual 1-1 a 1
"1-1"

$ redis-cli XADD manual 1-2 a 2
"1-2"

$ redis-cli XADD manual 1-2 a 3
(error) ERR The ID specified in XADD is equal or smaller than the target stream top item

$ redis-cli XADD manual '2-*' a 4
"2-0"

$ redis-cli XADD manual 0-1 a 5
(error) ERR The ID specified in XADD is equal or smaller than the target stream top item
```

`2-*` fixes the milliseconds and lets the server choose the sequence (7.0). An ID equal to or smaller than the last is refused, and `0-0` is never valid. Explicit IDs are for copying a stream from elsewhere with its original IDs; normal producers use `*`.

## NOMKSTREAM

`XADD` creates the stream if it does not exist. `NOMKSTREAM` refuses instead and returns nil, so a producer cannot recreate a stream that was deliberately deleted:

```console runnable
$ redis-cli XADD gone NOMKSTREAM '*' x 1
(nil)

$ redis-cli EXISTS gone
(integer) 0
```

`XADD` also takes trimming options, `MAXLEN` and `MINID`, and the deletion-policy options `KEEPREF`, `DELREF` and `ACKED`, which the retention module covers.

## Idempotent appends (8.6)

A producer that sends `XADD` and loses the connection before the reply does not know whether the entry was written. Retrying may write it twice. Redis 8.6 added **idempotent appends**: the producer tags each entry, and the stream remembers recent tags, so a retry with the same tag returns the original ID instead of adding a duplicate ([idempotency](https://redis.io/docs/latest/develop/data-types/streams/idempotency/)).

- **`IDMP producer-id message-id`**: the producer names itself and the message.
- **`IDMPAUTO producer-id`**: the server derives the message ID from the entry's content.

```console runnable
$ redis-cli XADD payments IDMP checkout-1 pay-901 '*' amount 25
"1794567225760-0"

$ redis-cli XADD payments IDMP checkout-1 pay-901 '*' amount 25
"1794567225760-0"

$ redis-cli XADD payments IDMPAUTO checkout-2 '*' amount 40
"1794567225763-0"

$ redis-cli XADD payments IDMPAUTO checkout-2 '*' amount 40
"1794567225763-0"

$ redis-cli XLEN payments
(integer) 2
```

Each retry returned the ID of the entry already written, and the stream holds two entries, not four. The stream keeps tags for a limited time and number, set per stream with `XCFGSET`:

```console runnable
$ redis-cli XCFGSET payments IDMP-DURATION 300 IDMP-MAXSIZE 10000
OK

$ redis-cli XINFO STREAM payments | grep -A1 -E '^(idmp-duration|idmp-maxsize|iids-added|iids-duplicates)$'
idmp-duration
300
idmp-maxsize
10000
--
iids-added
2
iids-duplicates
2
```

`IDMP-DURATION` is how many seconds a tag is remembered, `IDMP-MAXSIZE` how many tags per producer. `iids-duplicates` counts the retries that were caught. A retry after the duration has passed is treated as new, so the window must be longer than a producer's retry period.

`XIDMPRECORD` (8.6.2) is an internal command that records a tag on an existing entry. The server uses it when replicating and when rewriting the AOF, so the tags survive; applications do not call it.

```mistakes
- **Forgetting to quote `*` in the shell.** It expands to file names.
- **Giving explicit IDs that can go backwards.** XADD refuses IDs not greater than the last.
- **Retrying XADD blindly after a lost reply.** It can duplicate the entry. Use IDMP or IDMPAUTO.
- **Setting IDMP-DURATION shorter than the retry window.** A late retry is not recognised.
- **Expecting entries to be editable.** Streams are append-only; write a new entry.
```

## Practice

```quiz
id: sa-id
question: What is the first part of an entry ID such as 1794567125836-0?
options:
  - A random number
  - text: The server time in Unix milliseconds when the entry was added
    correct: true
  - The entry's position
  - The producer's ID
explain: The second part is a sequence within that millisecond.
```

```quiz
id: sa-idmp
question: A producer sends XADD s IDMP p1 m7 * a 1 twice. What does the second call do?
options:
  - Adds a second entry
  - text: Returns the first entry's ID and adds nothing
    correct: true
  - Fails with an error
  - Replaces the first entry
explain: The stream remembers the tag p1/m7.
```

```task
id: sa-produce
title: Produce events
goal: |
  Append three entries to the stream `audit`, each with the fields `user` and `action`: `u1 login`, `u2 login`, `u1 logout`, with server-generated IDs. Then try to append to `audit:old`, which must not be created.
setup: |
  redis-cli DEL audit audit:old >/dev/null
hints:
  - "`XADD audit '*' user u1 action login`"
  - '`NOMKSTREAM` refuses to create a missing stream.'
checks:
  - name: audit has three entries, the last u1 logout
    run: redis-cli --raw XLEN audit; redis-cli --raw XREVRANGE audit + - COUNT 1 | tail -4
    expect: |
      3
      user
      u1
      action
      logout
  - name: audit:old does not exist
    run: redis-cli --raw EXISTS audit:old
    expect: "0"
solution: |
  redis-cli XADD audit '*' user u1 action login
  redis-cli XADD audit '*' user u2 action login
  redis-cli XADD audit '*' user u1 action logout
  redis-cli XADD audit:old NOMKSTREAM '*' user u3 action login
```

```task
id: sa-idempotent
title: A safe retry
goal: |
  The producer `shop-7` sends the order `ord-55` to the stream `orders:in` with the fields `sku` = `A1` and `qty` = `2`, and its connection drops, so it sends it again. Make both sends idempotent with `IDMP`, so the stream ends with one entry.
setup: |
  redis-cli DEL orders:in >/dev/null
hints:
  - "`XADD orders:in IDMP shop-7 ord-55 '*' sku A1 qty 2`, twice."
checks:
  - name: one entry
    run: redis-cli --raw XLEN orders:in
    expect: "1"
  - name: the stream caught a duplicate
    run: redis-cli --raw XINFO STREAM orders:in | grep -A1 -x iids-duplicates | tail -1
    expect: "1"
solution: |
  redis-cli XADD orders:in IDMP shop-7 ord-55 '*' sku A1 qty 2
  redis-cli XADD orders:in IDMP shop-7 ord-55 '*' sku A1 qty 2
```
