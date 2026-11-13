---
id: reading-ranges
title: Reading ranges
summary: "Read a stream by ID with XRANGE and backwards with XREVRANGE: the special IDs - and +, incomplete IDs that mean a whole millisecond, exclusive ranges with (, and paging through a long stream with COUNT. Turn time ranges into ID ranges."
minutes: 30
objectives:
  - Read entries with `XRANGE` and `XREVRANGE`, using `-` and `+`
  - Use incomplete IDs to read by time
  - Page through a stream with `COUNT` and exclusive `(` IDs
  - Read the latest entries with `XREVRANGE ... COUNT`
sources:
  - title: "XRANGE"
    url: https://redis.io/docs/latest/commands/xrange/
  - title: "XREVRANGE"
    url: https://redis.io/docs/latest/commands/xrevrange/
---

## XRANGE

`XRANGE key start end [COUNT n]` returns entries with IDs from `start` to `end`, both inclusive, oldest first. `-` is the smallest possible ID and `+` the largest:

```console runnable
$ redis-cli XRANGE stream:orders - + COUNT 2
1) 1) "1767225600000-0"
   2)  1) "order"
       2) "10000"
       3) "user"
       4) "user:175"
       5) "product"
       6) "product:457"
       7) "qty"
       8) "1"
       9) "status"
      10) "shipped"
2) 1) "1767225601000-0"
   2)  1) "order"
       2) "10001"
       3) "user"
       4) "user:19"
       5) "product"
       6) "product:393"
       7) "qty"
       8) "2"
       9) "status"
      10) "cancelled"
```

Each entry is its ID and its field-value pairs. The lab's orders have IDs from 1767225600000-0, the first second of 2026, one second apart.

## Ranges by time

Because IDs start with milliseconds, a time range is an ID range. An **incomplete** ID with no sequence means the whole millisecond: as a start it is `ms-0`, as an end it is `ms-<max>`:

```console runnable
$ redis-cli XRANGE stream:orders 1767225605000 1767225607000
1) 1) "1767225605000-0"
   2)  1) "order"
       2) "10005"
       3) "user"
       4) "user:18"
       5) "product"
       6) "product:71"
       7) "qty"
       8) "4"
       9) "status"
      10) "created"
2) 1) "1767225606000-0"
   2)  1) "order"
       2) "10006"
       3) "user"
       4) "user:168"
       5) "product"
       6) "product:218"
       7) "qty"
       8) "2"
       9) "status"
      10) "delivered"
3) 1) "1767225607000-0"
   2)  1) "order"
       2) "10007"
       3) "user"
       4) "user:32"
       5) "product"
       6) "product:490"
       7) "qty"
       8) "3"
       9) "status"
      10) "shipped"

$ redis-cli XRANGE stream:orders 1767225605000 1767225607000 COUNT 1
1) 1) "1767225605000-0"
   2)  1) "order"
       2) "10005"
       3) "user"
       4) "user:18"
       5) "product"
       6) "product:71"
       7) "qty"
       8) "4"
       9) "status"
      10) "created"
```

Orders from 00:00:05 to 00:00:07 UTC on 1 January 2026: three entries.

## Paging

`COUNT` limits a page; to get the next, start just after the last ID read. A `(` before an ID makes the start exclusive (6.2):

```console runnable
$ redis-cli XRANGE stream:orders - + COUNT 3 | grep -E '^[0-9]+-[0-9]+$'
1767225600000-0
1767225601000-0
1767225602000-0

$ redis-cli XRANGE stream:orders '(1767225602000-0' + COUNT 3 | grep -E '^[0-9]+-[0-9]+$'
1767225603000-0
1767225604000-0
1767225605000-0
```

Each page is O(log N + M): finding the start is logarithmic, then M entries are returned. Paging through a million-entry stream in pages of 100 is cheap; `XRANGE - +` without `COUNT` on it is not.

## XREVRANGE

`XREVRANGE key end start` reads backwards, newest first. Note the order: end comes first:

```console runnable
$ redis-cli XREVRANGE stream:orders + - COUNT 1
1) 1) "1767226599000-0"
   2)  1) "order"
       2) "10999"
       3) "user"
       4) "user:47"
       5) "product"
       6) "product:451"
       7) "qty"
       8) "4"
       9) "status"
      10) "created"

$ redis-cli XREVRANGE stream:orders + 1767226595000 | grep -cE '^[0-9]+-'
5
```

`XREVRANGE + - COUNT 1` is the standard way to read the latest entry.

```mistakes
- **Reading XRANGE - + on a big stream.** Page with COUNT.
- **Starting the next page at the last ID read, inclusive.** It returns that entry again; use ( or the next ID.
- **Giving XREVRANGE start before end.** It takes end first.
- **Forgetting that IDs are milliseconds.** A time range in seconds needs three more zeros.
```

## Practice

```quiz
id: rr-latest
question: How do you read the newest entry of a stream?
options:
  - XRANGE s - + COUNT 1
  - text: XREVRANGE s + - COUNT 1
    correct: true
  - XLEN s
  - XREAD s
explain: XRANGE - + COUNT 1 returns the oldest.
```

```quiz
id: rr-incomplete
question: What does the end ID 1767225607000 mean in XRANGE?
options:
  - Exactly 1767225607000-0
  - text: Every entry in that millisecond, up to its highest sequence
    correct: true
  - The 1767225607000th entry
  - Nothing; IDs need a sequence
explain: An incomplete end covers the whole millisecond.
```

```task
id: rr-window
title: A minute of orders
goal: |
  Write the number of orders in `stream:orders` with IDs from 1767225660000 to 1767225719999, the second minute of 2026, to `~/lab/minute.txt`.
setup: mkdir -p /home/learner/lab
hints:
  - "`redis-cli --raw XRANGE stream:orders 1767225660000 1767225719999 | grep -cE '^[0-9]+-[0-9]+$'`"
checks:
  - name: minute.txt says 60
    run: cat /home/learner/lab/minute.txt
    expect: "60"
solution: |
  redis-cli --raw XRANGE stream:orders 1767225660000 1767225719999 | grep -cE '^[0-9]+-[0-9]+$' > ~/lab/minute.txt
```
