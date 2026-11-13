---
id: cuckoo-filters
title: Cuckoo filters
summary: "Use a cuckoo filter when items must be removable: it stores short fingerprints in buckets, so CF.DEL can take one out and CF.COUNT can count copies. Create with CF.RESERVE and its BUCKETSIZE, MAXITERATIONS and EXPANSION, add with CF.ADD, CF.ADDNX, CF.INSERT and CF.INSERTNX, test with CF.EXISTS and CF.MEXISTS, inspect with CF.INFO, tidy with CF.COMPACT, and measure the error like a Bloom filter's."
minutes: 25
objectives:
  - Explain how a cuckoo filter differs from a Bloom filter, and when to choose it
  - Create one with `CF.RESERVE` and its options
  - Add with `CF.ADD`, `CF.ADDNX`, `CF.INSERT` and `CF.INSERTNX`, and test with `CF.EXISTS` and `CF.MEXISTS`
  - Remove with `CF.DEL`, count with `CF.COUNT`, and tidy with `CF.COMPACT`
  - Read `CF.INFO`, and measure the false-positive rate
sources:
  - title: "Cuckoo filter"
    url: https://redis.io/docs/latest/develop/data-types/probabilistic/cuckoo-filter/
  - title: "CF.RESERVE"
    url: https://redis.io/docs/latest/commands/cf.reserve/
---

## Fingerprints in buckets

A **cuckoo filter** keeps a short **fingerprint** of each item in a table of buckets, at one of two positions computed from the item. When both are full, it moves an existing fingerprint to its other position, the way a cuckoo pushes eggs out of a nest, and retries. Because each fingerprint is stored, it can be found and removed again, which a Bloom filter cannot do. The price: two different items with the same fingerprint at the same positions look the same, so false positives remain, and removing an item that was never added can remove another's fingerprint.

Choose a cuckoo filter for sets that shrink as well as grow: active sessions, items in a cart, jobs in progress.

## CF.RESERVE and adding

`CF.RESERVE key capacity [BUCKETSIZE n] [MAXITERATIONS n] [EXPANSION n]` creates a filter. `BUCKETSIZE` (2 by default) is how many fingerprints share a bucket: bigger fills more fully and errs more often. `MAXITERATIONS` (20) caps the moves before a sub-filter is added, and `EXPANSION` (1) sizes the next one:

```console runnable
$ redis-cli CF.RESERVE carts 1000
OK

$ redis-cli CF.ADD carts sku:1
(integer) 1

$ redis-cli CF.ADD carts sku:1
(integer) 1

$ redis-cli CF.COUNT carts sku:1
(integer) 2

$ redis-cli CF.ADDNX carts sku:1
(integer) 0

$ redis-cli CF.ADDNX carts sku:2
(integer) 1
```

`CF.ADD` always adds a fingerprint, so adding twice stores two copies and `CF.COUNT` says 2. `CF.ADDNX` adds only if the item does not already test positive, which keeps one copy per item but costs a lookup.

## Testing and removing

```console runnable
$ redis-cli CF.MEXISTS carts sku:1 sku:2 sku:3
1) (integer) 1
2) (integer) 1
3) (integer) 0

$ redis-cli CF.DEL carts sku:1
(integer) 1

$ redis-cli CF.COUNT carts sku:1
(integer) 1

$ redis-cli CF.DEL carts sku:1
(integer) 1

$ redis-cli CF.EXISTS carts sku:1
(integer) 0
```

Each `CF.DEL` removes one copy. Only delete items you know were added: deleting a false positive removes another item's fingerprint and gives it a false negative.

`CF.INSERT key [CAPACITY n] [NOCREATE] ITEMS item...` adds several, creating the filter if needed, and `CF.INSERTNX` is the same with `ADDNX`'s rule:

```console runnable
$ redis-cli CF.INSERT sessions CAPACITY 100 ITEMS s1 s2
1) (integer) 1
2) (integer) 1

$ redis-cli CF.INSERTNX sessions ITEMS s1 s3
1) (integer) 0
2) (integer) 1
```

## CF.INFO and CF.COMPACT

```console runnable
$ redis-cli CF.INFO carts
 1) Size
 2) (integer) 1080
 3) Number of buckets
 4) (integer) 512
 5) Number of filters
 6) (integer) 1
 7) Number of items inserted
 8) (integer) 1
 9) Number of items deleted
10) (integer) 2
11) Bucket size
12) (integer) 2
13) Expansion rate
14) (integer) 1
15) Max iterations
16) (integer) 20
```

`CF.INFO` reports the size, buckets, sub-filters, inserts and deletes. After many deletes across several sub-filters, `CF.COMPACT` moves fingerprints out of later sub-filters into free slots of earlier ones, so fewer have to be checked:

```console runnable
$ redis-cli CF.COMPACT carts
OK
```

`CF.SCANDUMP` and `CF.LOADCHUNK` copy a cuckoo filter chunk by chunk, with the same loop as the Bloom filter's:

```console runnable
$ it=0; while :; do out=$(redis-cli --no-raw CF.SCANDUMP carts $it); it=$(printf '%s\n' "$out" | sed -n '1s/^1) (integer) //p'); [ "$it" = 0 ] && break; printf 'CF.LOADCHUNK cartcopy %s %s\n' "$it" "$(printf '%s\n' "$out" | sed -n '2s/^2) //p')" | redis-cli > /dev/null; done

$ redis-cli CF.MEXISTS cartcopy sku:1 sku:2
1) (integer) 0
2) (integer) 1
```

The defaults for new filters are the `cf-*` server settings (`cf-bucket-size`, `cf-initial-size`, `cf-max-iterations`, `cf-expansion-factor`, `cf-max-expansions`), read with `CONFIG GET cf-*`.

## Measuring the error

The same test as for Bloom filters: add 10,000 items, test 10,000 others:

```console runnable
$ redis-cli CF.RESERVE seen 10000
OK

$ seq 1 10000 | sed 's/^/user:/' | xargs -n 1000 redis-cli CF.INSERT seen ITEMS > /dev/null

$ seq 10001 20000 | sed 's/^/user:/' | xargs -n 1000 redis-cli CF.MEXISTS seen | grep -c '^1$'
94

$ redis-cli MEMORY USAGE seen
(integer) 16464
```

A cuckoo filter's error rate follows from its fingerprint size and bucket size, not a parameter you set. Here it came out under 1%, in about 16 KB against the Bloom filter's 14 KB, and it grows with `BUCKETSIZE`. Pick Bloom when you need to set the error rate, and cuckoo when deletion matters.

```mistakes
- **Deleting an item that was never added.** It may remove another item's fingerprint.
- **Using CF.ADD for set membership.** It stores a copy per call; use CF.ADDNX for one copy.
- **Expecting the Bloom filter's error rate.** A cuckoo filter's rate comes from its layout.
```

## Practice

```quiz
id: cf-why
question: Why choose a cuckoo filter over a Bloom filter?
options:
  - Lower error rate
  - text: Items can be deleted
    correct: true
  - It lists its items
  - No false positives
explain: It stores fingerprints, which can be removed.
```

```quiz
id: cf-count
question: CF.ADD runs three times for item x. What does CF.COUNT return?
options:
  - '1'
  - text: '3'
    correct: true
  - '0'
  - An error
explain: Each CF.ADD stores a fingerprint; CF.ADDNX would store one.
```

```task
id: cf-active
title: Active sessions
goal: |
  The cuckoo filter `active` holds the sessions `s1` to `s5`. Sessions `s2` and `s4` ended: remove them, then add `s6` only if it is not there already.
setup: |
  redis-cli DEL active >/dev/null
  redis-cli CF.INSERT active CAPACITY 100 ITEMS s1 s2 s3 s4 s5 >/dev/null
hints:
  - "`redis-cli CF.DEL active s2`"
  - "`redis-cli CF.ADDNX active s6`"
checks:
  - name: s2 and s4 are gone, the rest remain
    run: redis-cli CF.MEXISTS active s1 s2 s3 s4 s5 s6 | tr '\n' ' '
    expect: "1 0 1 0 1 1 "
solution: |
  redis-cli CF.DEL active s2
  redis-cli CF.DEL active s4
  redis-cli CF.ADDNX active s6
```
