---
id: bloom-filters
title: Bloom filters
summary: "Answer \"have I seen this?\" in a fixed, small amount of memory with a Bloom filter: no false negatives, a false-positive rate you choose. Size one with BF.RESERVE, add and test with BF.ADD, BF.MADD, BF.EXISTS and BF.MEXISTS, create and add in one step with BF.INSERT, measure the real error rate against an exact answer, watch a filter scale, and copy one chunk by chunk with BF.SCANDUMP and BF.LOADCHUNK."
minutes: 35
objectives:
  - Explain what a Bloom filter answers, and why it can say "maybe" but never a wrong "no"
  - Size a filter with `BF.RESERVE` from a capacity and an error rate
  - Add and test with `BF.ADD`, `BF.MADD`, `BF.EXISTS`, `BF.MEXISTS` and `BF.INSERT`
  - Measure the false-positive rate against an exact answer
  - Read `BF.INFO`, `BF.CARD` and `BF.DEBUG`, and see scaling with `EXPANSION` and `NONSCALING`
  - Copy a filter with `BF.SCANDUMP` and `BF.LOADCHUNK`
sources:
  - title: "Probabilistic data types"
    url: https://redis.io/docs/latest/develop/data-types/probabilistic/
  - title: "Bloom filter"
    url: https://redis.io/docs/latest/develop/data-types/probabilistic/bloom-filter/
  - title: "Probabilistic configuration"
    url: https://redis.io/docs/latest/develop/data-types/probabilistic/configuration/
  - title: "BF.RESERVE"
    url: https://redis.io/docs/latest/commands/bf.reserve/
---

## Trading certainty for memory

A set ([[sets]]) answers "is this a member?" exactly, and stores every member. For ten million usernames that is hundreds of megabytes. Many questions tolerate a small error in one direction: "has this user seen this article?", "is this URL already crawled?", "might this username be taken, so check the database?". The **probabilistic** types answer such questions in a fixed, small amount of memory by accepting a known error. [[hyperloglog]] counted distinct items that way; this module covers the rest.

A **Bloom filter** is an array of bits and several hash functions. Adding an item sets the bits its hashes point to. Testing an item checks those bits: if any is 0 the item was never added, a certain **no**; if all are 1 it **may** have been added, because other items could have set the same bits. So a Bloom filter has no false negatives and a tunable rate of false positives, and items cannot be removed or listed.

## BF.RESERVE

`BF.RESERVE key error_rate capacity` creates a filter sized for `capacity` items at a false-positive rate of `error_rate`:

```console runnable
$ redis-cli BF.RESERVE seen 0.01 10000
OK

$ redis-cli BF.INFO seen
 1) Capacity
 2) (integer) 10000
 3) Size
 4) (integer) 13888
 5) Number of filters
 6) (integer) 1
 7) Number of items inserted
 8) (integer) 0
 9) Expansion rate
10) (integer) 2
```

About 14 KB for 10,000 items at 1%: under 1.4 bytes an item, whatever the items' length. A set of the same strings would take hundreds of KB.

## Adding and testing

`BF.ADD` adds one item and `BF.MADD` several; each returns 1 if the item was new to the filter and 0 if it may have been there. `BF.EXISTS` and `BF.MEXISTS` test:

```console runnable
$ seq 1 10000 | sed 's/^/user:/' | xargs -n 1000 redis-cli BF.MADD seen > /dev/null

$ redis-cli BF.EXISTS seen user:42
(integer) 1

$ redis-cli BF.MEXISTS seen user:42 user:99999 user:123456
1) (integer) 1
2) (integer) 0
3) (integer) 0

$ redis-cli BF.CARD seen
(integer) 9994
```

`BF.CARD` counts the adds that returned 1. It is 9,994, not 10,000: six new users hashed to bits that were all already set, so the filter wrongly said "maybe seen". Those were false positives at insert time.

## Measuring the error

The users `user:10001` to `user:20000` were never added, so every 1 for them is a false positive:

```console runnable
$ seq 10001 20000 | sed 's/^/user:/' | xargs -n 1000 redis-cli BF.MEXISTS seen | grep -c '^1$'
53
```

53 out of 10,000 is 0.53%, inside the 1% asked for. The rate holds while the filter stays within its capacity, and climbs as it fills past it.

## BF.INSERT

`BF.INSERT key [CAPACITY n] [ERROR r] [EXPANSION n] [NOCREATE] [NONSCALING] ITEMS item...` creates the filter if needed and adds in one call. `NOCREATE` fails instead of creating:

```console runnable
$ redis-cli BF.INSERT tags CAPACITY 100 ERROR 0.001 ITEMS red green blue
1) (integer) 1
2) (integer) 1
3) (integer) 1

$ redis-cli BF.INSERT nosuch NOCREATE ITEMS a
(error) ERR not found
```

`BF.ADD` on a missing key creates a filter with the defaults, `bf-error-rate` 0.01 and `bf-initial-size` 100, which are server settings read with `CONFIG GET bf-*`.

## Scaling

A filter that reaches its capacity adds a new, larger sub-filter, `EXPANSION` times bigger (2 by default), with a tighter error rate, so the overall rate stays near the target. Each test then checks every sub-filter, so it gets a little slower and bigger. `NONSCALING` refuses to grow instead:

```console runnable
$ redis-cli BF.RESERVE grows 0.01 100
OK

$ seq 1 1000 | xargs -n 1000 redis-cli BF.MADD grows > /dev/null; redis-cli BF.INFO grows FILTERS
1) (integer) 4

$ redis-cli BF.DEBUG grows
1) "size:993"
2) "bytes:144 bits:1152 hashes:8 hashwidth:64 capacity:100 size:100 ratio:0.005"
3) "bytes:312 bits:2496 hashes:9 hashwidth:64 capacity:200 size:200 ratio:0.0025"
4) "bytes:696 bits:5568 hashes:10 hashwidth:64 capacity:400 size:400 ratio:0.00125"
5) "bytes:1536 bits:12288 hashes:11 hashwidth:64 capacity:800 size:293 ratio:0.000625"

$ redis-cli BF.RESERVE fixed 0.01 100 NONSCALING
OK

$ seq 1 200 | xargs redis-cli BF.MADD fixed | sort | uniq -c
      1 
    100 1
      1 ERR non scaling filter is full
```

`BF.DEBUG` shows each sub-filter's bits, hash count, capacity and error ratio, and `CF.DEBUG` does the same for a cuckoo filter, next lesson. Size a filter for its real load up front, so it rarely scales.

## Copying with SCANDUMP and LOADCHUNK

A big filter is copied in chunks: `BF.SCANDUMP key iterator` returns the next iterator and a chunk of bytes, starting at 0 and ending when the iterator comes back 0, and `BF.LOADCHUNK key iterator data` writes each chunk into another key. The chunks are binary; `--no-raw` prints them quoted, and `redis-cli` reading a command from standard input decodes the quoting again:

```console runnable
$ it=0; while :; do out=$(redis-cli --no-raw BF.SCANDUMP seen $it); it=$(printf '%s\n' "$out" | sed -n '1s/^1) (integer) //p'); [ "$it" = 0 ] && break; printf 'BF.LOADCHUNK copy %s %s\n' "$it" "$(printf '%s\n' "$out" | sed -n '2s/^2) //p')" | redis-cli > /dev/null; done

$ redis-cli BF.MEXISTS copy user:42 user:99999
1) (integer) 1
2) (integer) 0
```

`DUMP` and `RESTORE` copy a filter in one piece too; `SCANDUMP` exists for filters too big for one command. `CF.SCANDUMP` and `CF.LOADCHUNK` do the same for cuckoo filters.

```mistakes
- **Expecting to delete from a Bloom filter.** It cannot; use a cuckoo filter.
- **Reading "1" from BF.EXISTS as "yes".** It means "maybe"; check the source of truth when it matters.
- **Undersizing the capacity.** The filter scales, costing speed and memory; size it for the real load.
- **Reading BF.CARD as an exact count.** Adds that collided are not counted.
```

## Practice

```quiz
id: bf-no
question: BF.EXISTS returns 0. What do you know?
options:
  - The item was probably not added
  - text: The item was certainly never added
    correct: true
  - The filter is empty
  - The filter is full
explain: A Bloom filter has no false negatives.
```

```quiz
id: bf-size
question: What decides a Bloom filter's memory?
options:
  - The length of the items
  - text: The capacity and the error rate
    correct: true
  - The number of tests
  - The key name
explain: Items are hashed, never stored.
```

```task
id: bf-emails
title: A filter of emails
goal: |
  Create a Bloom filter `emails` for 1,000 items at a 0.1% error rate, and add the `email` of every `user:` hash, `user:1` to `user:200`.
setup: redis-cli DEL emails >/dev/null
hints:
  - "`redis-cli BF.RESERVE emails 0.001 1000`"
  - "`seq 1 200 | sed 's/.*/HGET user:& email/' | redis-cli --raw | xargs redis-cli BF.MADD emails`"
checks:
  - name: sized for 1000 items
    run: redis-cli BF.INFO emails CAPACITY
    expect: "1000"
  - name: every user's email tests positive
    run: seq 1 200 | sed 's/.*/HGET user:& email/' | redis-cli --raw | xargs redis-cli BF.MEXISTS emails | sort -u
    expect: "1"
solution: |
  redis-cli BF.RESERVE emails 0.001 1000
  seq 1 200 | sed 's/.*/HGET user:& email/' | redis-cli --raw | xargs redis-cli BF.MADD emails
```

```task
id: bf-measure
title: Measure the error
goal: |
  The Bloom filter `crawled` holds `url:1` to `url:5000`, sized for 5,000 at 2%. Count how many of `url:5001` to `url:15000`, which were never added, test positive, and write the count to `~/lab/fp.txt`.
setup: |
  mkdir -p /home/learner/lab
  redis-cli DEL crawled >/dev/null
  redis-cli BF.RESERVE crawled 0.02 5000 >/dev/null
  seq 1 5000 | sed 's/^/url:/' | xargs -n 1000 redis-cli BF.MADD crawled >/dev/null
hints:
  - "`seq 5001 15000 | sed 's/^/url:/' | xargs -n 1000 redis-cli BF.MEXISTS crawled | grep -c '^1$' > ~/lab/fp.txt`"
checks:
  - name: fp.txt matches the filter
    run: test "$(cat /home/learner/lab/fp.txt)" = "$(seq 5001 15000 | sed 's/^/url:/' | xargs -n 500 redis-cli BF.MEXISTS crawled | grep -c '^1$')" && echo match
    expect: match
  - name: the rate is within the 2% target
    run: n=$(cat /home/learner/lab/fp.txt); [ "$n" -le 200 ] && echo within || echo "$n"
    expect: within
solution: |
  seq 5001 15000 | sed 's/^/url:/' | xargs -n 1000 redis-cli BF.MEXISTS crawled | grep -c '^1$' > ~/lab/fp.txt
```
