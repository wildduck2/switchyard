---
id: sort
title: SORT and SORT_RO
summary: "SORT orders a list, set or sorted set by value or by an external key, with LIMIT, ALPHA, DESC, BY and GET, and STORE to save the result. Learn the patterns it enables, its cost, why SORT_RO exists, and why BY and GET break in a cluster."
minutes: 30
objectives:
  - Sort a list or set numerically and with `ALPHA`, `DESC` and `LIMIT`
  - Sort by an external key with `BY`, including a hash field with `->`
  - Fetch related values with `GET`, including `#` for the element itself
  - Save the result with `STORE`, and run the read-only form `SORT_RO`
  - Say what SORT costs and why `BY` and `GET` do not work in a cluster
sources:
  - title: "SORT"
    url: https://redis.io/docs/latest/commands/sort/
  - title: "SORT_RO"
    url: https://redis.io/docs/latest/commands/sort_ro/
---

## Sorting values

`SORT` returns the elements of a list, set or sorted set in order. By default it compares them as numbers:

```console runnable
$ redis-cli RPUSH nums 10 3 77 25
(integer) 4

$ redis-cli SORT nums
1) "3"
2) "10"
3) "25"
4) "77"

$ redis-cli SORT nums DESC LIMIT 0 2
1) "77"
2) "25"

$ redis-cli SADD names carol alice bob
(integer) 3

$ redis-cli SORT names
(error) ERR One or more scores can't be converted into double

$ redis-cli SORT names ALPHA
1) "alice"
2) "bob"
3) "carol"
```

`DESC` reverses, and `LIMIT offset count` keeps a window. Sorting words without `ALPHA` fails with `One or more scores can't be converted into double`; `ALPHA` sorts them as strings.

## Sorting by another key

`BY pattern` sorts the elements by the values of other keys, with `*` replaced by each element. With `->field`, the other key is a hash field. The lab's products are hashes, so sort some product IDs by their price:

```console runnable
$ redis-cli SADD picks 1 2 3 4 5
(integer) 5

$ redis-cli SORT picks BY 'product:*->price'
1) "4"
2) "2"
3) "1"
4) "5"
5) "3"

$ redis-cli SORT picks BY 'product:*->price' GET '#' GET 'product:*->name' GET 'product:*->price'
 1) "4"
 2) "Umbrella lightweight cargo bike"
 3) "551.93"
 4) "2"
 5) "Globex lightweight monitor arm"
 6) "862.92"
 7) "1"
 8) "Tyrell quiet ergonomic chair"
 9) "891.33"
10) "5"
11) "Northwind compact rice cooker"
12) "1495.66"
13) "3"
14) "Stark classic wireless headphones"
15) "1928.09"
```

The patterns are in single quotes because the shell would read `>` as a redirect and `*` as a file glob. `GET pattern` returns another key's value for each element instead of the element; `#` returns the element itself. Several `GET`s return a flat list, one group per element: here the ID, the name and the price, cheapest first. `BY nosort` skips sorting, which is useful with `GET` alone to fetch related values in one call.

## STORE and SORT_RO

`STORE key` saves the result as a list instead of returning it:

```console runnable
$ redis-cli SORT picks BY 'product:*->price' STORE picks:by-price
(integer) 5

$ redis-cli LRANGE picks:by-price 0 -1
1) "4"
2) "2"
3) "1"
4) "5"
5) "3"
```

Because `STORE` writes, `SORT` is flagged as a write command, and a read-only replica refuses it even without `STORE`. `SORT_RO` (7.0) is the same command without `STORE`, flagged read-only, so it runs on replicas:

```console runnable
$ redis-cli SORT_RO picks BY 'product:*->price' LIMIT 0 2
1) "4"
2) "2"
```

## Cost and limits

`SORT` is O(N + M log M): N elements read, M sorted. On a set of a million elements, that is a slow command that blocks the server. A sorted set kept up to date as data changes, read with `ZRANGE`, is almost always better than sorting on every read, which the sorted-sets module shows.

In a cluster, `BY` and `GET` patterns name other keys that may live on other nodes, so they are refused unless every key involved is in the same slot. Most applications that started with `SORT ... BY` move to sorted sets or to the query engine's `SORTBY`.

```mistakes
- **Sorting words without `ALPHA`.** SORT compares as numbers by default and fails on text.
- **Running `SORT` on a replica.** It is a write command; use `SORT_RO`.
- **Sorting a large collection on every request.** Keep a sorted set instead.
- **Using `BY` and `GET` in a cluster.** The other keys may be on other nodes.
```

## Practice

```quiz
id: sort-alpha
question: SORT names fails on a set of words. What fixes it?
options:
  - DESC
  - text: ALPHA
    correct: true
  - BY nosort
  - LIMIT 0 -1
explain: Without ALPHA, SORT parses each element as a number.
```

```quiz
id: sort-ro
question: Why does SORT_RO exist?
options:
  - It is faster than SORT
  - text: SORT can STORE and is flagged as a write, so replicas refuse it; SORT_RO is read-only
    correct: true
  - It sorts in reverse
  - It works in a cluster
explain: SORT_RO is SORT without STORE.
```

```task
id: sort-task
title: The two dearest products
goal: |
  The set `shortlist` holds product IDs. Store the names of the two most expensive, dearest first, as the list `shortlist:top2`.
setup: |
  redis-cli DEL shortlist shortlist:top2 >/dev/null
  redis-cli SADD shortlist 11 12 13 14 15 16 >/dev/null
hints:
  - "`BY 'product:*->price' DESC LIMIT 0 2 GET 'product:*->name' STORE shortlist:top2`"
checks:
  - name: shortlist:top2 holds the two dearest names in order
    run: |
      exp=$(for i in 11 12 13 14 15 16; do echo "$(redis-cli --raw HGET product:$i price) $(redis-cli --raw HGET product:$i name)"; done | sort -rn | head -2 | cut -d' ' -f2-)
      test "$(redis-cli --raw LRANGE shortlist:top2 0 -1)" = "$exp" && echo right
    expect: right
solution: |
  redis-cli SORT shortlist BY 'product:*->price' DESC LIMIT 0 2 GET 'product:*->name' STORE shortlist:top2
  redis-cli LRANGE shortlist:top2 0 -1
```
