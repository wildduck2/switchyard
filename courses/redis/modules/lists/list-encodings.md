---
id: list-encodings
title: How lists are stored
summary: "A small list is one compact listpack; a large one is a quicklist, a linked list of listpacks. Watch a list convert as it grows, read the list-max-listpack-size setting in its two forms, and see how list-compress-depth compresses the middle of a long list to save memory."
minutes: 25
objectives:
  - Name the two list encodings and when each is used
  - Watch a list convert from `listpack` to `quicklist` as it grows, and back as it shrinks
  - Read `list-max-listpack-size`, positive as a count and negative as a byte size
  - Say what `list-compress-depth` compresses and what it costs
  - Explain why the ends of a list are O(1) and the middle is not
sources:
  - title: "Redis lists: performance"
    url: https://redis.io/docs/latest/develop/data-types/lists/
  - title: "OBJECT ENCODING"
    url: https://redis.io/docs/latest/commands/object-encoding/
---

## Listpack and quicklist

A list has two encodings:

- **`listpack`**: one contiguous block of memory with the elements packed one after another, each with its length. Tiny overhead, cache-friendly, and O(N) to change in the middle, which for a small list does not matter.
- **`quicklist`**: a doubly linked list whose nodes are listpacks. The ends are a pointer away, so pushing and popping at either end stay O(1) however long the list grows, and each node keeps the compactness of a listpack.

```console runnable
$ redis-cli RPUSH small a b c
(integer) 3

$ redis-cli OBJECT ENCODING small
"listpack"

$ for i in $(seq 1 600); do echo "RPUSH big element-number-$i"; done | redis-cli --pipe > /dev/null

$ redis-cli OBJECT ENCODING big
"quicklist"
```

## When it converts

`list-max-listpack-size` decides both when a listpack becomes a quicklist and how big each quicklist node may be. It takes two kinds of value:

- **Positive**: the most elements per listpack.
- **Negative**: the most bytes: -1 is 4 KB, -2 is 8 KB (the default), -3 16 KB, -4 32 KB, -5 64 KB.

```console runnable
$ redis-cli CONFIG GET list-max-listpack-size
1) "list-max-listpack-size"
2) "-2"

$ redis-cli MEMORY USAGE small
(integer) 40

$ redis-cli MEMORY USAGE big
(integer) 12056
```

With the default -2, a list stays a listpack until it passes 8 KB. The 600 elements of about 20 bytes each passed it, where 200 of them, under 4 KB, would not have. A list converts back to a listpack when it shrinks well below the limit, so the encoding follows the size both ways.

Convert one deliberately by changing the limit on a server of your own:

```console runnable
$ rlab server 6400
server 6400

$ redis-cli -p 6400 CONFIG SET list-max-listpack-size 4
OK

$ redis-cli -p 6400 RPUSH l 1 2 3 4
(integer) 4

$ redis-cli -p 6400 OBJECT ENCODING l
"listpack"

$ redis-cli -p 6400 RPUSH l 5
(integer) 5

$ redis-cli -p 6400 OBJECT ENCODING l
"quicklist"

$ redis-cli -p 6400 RPOP l 3
1) "5"
2) "4"
3) "3"

$ redis-cli -p 6400 OBJECT ENCODING l
"listpack"
```

At four elements it is a listpack; the fifth made it a quicklist; popping back to two returned it to a listpack.

## Compressing the middle

`list-compress-depth` compresses the inner nodes of a quicklist with LZF, leaving that many nodes uncompressed at each end:

```console runnable
$ redis-cli CONFIG GET list-compress-depth
1) "list-compress-depth"
2) "0"
```

0, the default, compresses nothing. With 1, everything except the head and tail nodes is compressed, which for a long list of repetitive data can halve its memory. Pushing and popping touch only the end nodes, so they stay fast; reading the middle costs a decompression. It suits long logs that are written at the ends and rarely read in the middle.

## Why the ends are cheap

Pushing or popping at either end touches one end node of the quicklist, or the end of a listpack: O(1). `LINDEX` and `LSET` in the middle walk node by node from the nearer end, skipping whole nodes by their counts, and then within one listpack: O(N), with a small constant. That is the reason for every piece of advice in this module: use the ends, and use another type for lookups by position or value.

```mistakes
- **Reading `list-max-listpack-size -2` as two elements.** Negative values are byte sizes: -2 is 8 KB.
- **Expecting a list to stay a quicklist once converted.** It converts back when it shrinks.
- **Turning on compression for lists read in the middle.** Each read decompresses a node.
- **Using a list for random access.** Every middle access walks the list.
```

## Practice

```quiz
id: le-negative
question: What does list-max-listpack-size -2 mean?
options:
  - At most two elements per node
  - text: At most 8 KB per listpack node
    correct: true
  - Compression level 2
  - No limit
explain: Negative values are byte sizes from -1 (4 KB) to -5 (64 KB).
```

```quiz
id: le-compress
question: With list-compress-depth 1, which quicklist nodes stay uncompressed?
options:
  - None
  - text: The head node and the tail node
    correct: true
  - Only the head node
  - All of them
explain: The depth is the number of nodes left uncompressed at each end.
```

```task
id: le-convert
title: Force a conversion
goal: |
  On a server of your own on port 6450, set `list-max-listpack-size` to `3`, and build a list `demo` that is a `quicklist`, with as few elements as that takes.
setup: |
  mkdir -p /home/learner/lab/r6450
  if ! redis-cli -p 6450 PING >/dev/null 2>&1; then
    redis-server --port 6450 --daemonize yes --dir /home/learner/lab/r6450 --save "" --appendonly no --logfile /home/learner/lab/r6450/log --pidfile /home/learner/lab/r6450/pid
    i=0; until redis-cli -p 6450 PING >/dev/null 2>&1 || [ $i -ge 50 ]; do i=$((i+1)); sleep 0.1; done
  fi
  redis-cli -p 6450 DEL demo >/dev/null
hints:
  - 'With a limit of 3, the fourth element converts it.'
checks:
  - name: the limit is 3
    run: redis-cli -p 6450 --raw CONFIG GET list-max-listpack-size | tail -1
    expect: "3"
  - name: demo is a quicklist of four elements
    run: redis-cli -p 6450 --raw OBJECT ENCODING demo; redis-cli -p 6450 --raw LLEN demo
    expect: |
      quicklist
      4
solution: |
  redis-cli -p 6450 CONFIG SET list-max-listpack-size 3
  redis-cli -p 6450 RPUSH demo 1 2 3 4
```
