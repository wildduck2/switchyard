---
id: stream-internals
title: How streams are stored
summary: "A stream is a radix tree of listpack nodes: entries are packed many to a node, keyed by ID, with the field names stored once per node when entries share them. Read the layout in XINFO STREAM, see what stream-node-max-bytes and stream-node-max-entries control, and measure what an entry costs."
minutes: 25
objectives:
  - Explain the radix tree of listpack nodes behind a stream
  - Say why entries with the same fields are cheap
  - Read `radix-tree-keys`, `radix-tree-nodes`, `entries-added` and the other fields of `XINFO STREAM`
  - Read `stream-node-max-bytes` and `stream-node-max-entries`
sources:
  - title: "Redis streams: performance"
    url: https://redis.io/docs/latest/develop/data-types/streams/
  - title: "XINFO STREAM"
    url: https://redis.io/docs/latest/commands/xinfo-stream/
---

## Radix tree and listpacks

Entries are stored in **listpack nodes**, each holding many entries packed together, and the nodes hang off a **radix tree** keyed by the ID of each node's first entry. Finding an entry by ID is a walk down the tree to its node, then a scan within the node: O(log N) to find a position, which is why `XRANGE` from any ID is fast.

Each node stores the field names of its first entry once, as a **master entry**. Later entries with the same field names, in the same order, store only a flag and their values. A stream whose entries all have the same shape, as most do, pays for the field names once per node rather than once per entry.

```console runnable
$ redis-cli XINFO STREAM stream:orders | head -14
length
1000
radix-tree-keys
12
radix-tree-nodes
14
last-generated-id
1767226599000-0
max-deleted-entry-id
0-0
entries-added
1000
recorded-first-entry-id
1767225600000-0

$ redis-cli MEMORY USAGE stream:orders
(integer) 49259

$ redis-cli CONFIG GET 'stream-node-*'
1) "stream-node-max-bytes"
2) "4096"
3) "stream-node-max-entries"
4) "100"
```

The order stream's 1,000 entries sit in 12 listpack nodes, `radix-tree-keys`, under 14 nodes of the radix tree itself, and the whole stream is about 49 bytes per entry for five fields. Twelve nodes, not ten: each node filled its 4096 bytes before its 100th entry. `stream-node-max-entries` (100) and `stream-node-max-bytes` (4096) cap a node: whichever is reached first starts a new one. Bigger nodes save memory and cost more to scan within, and the defaults suit most streams.

## The rest of XINFO STREAM

- **`last-generated-id`**: the last ID handed out, which stays even if that entry is deleted, so IDs never repeat.
- **`max-deleted-entry-id`**: the highest ID deleted, and **`entries-added`**: every entry ever added, deletions included. Consumer groups use them to compute lag.
- **`recorded-first-entry-id`**, **`first-entry`** and **`last-entry`**: the ends of the stream.
- **`groups`**: the number of consumer groups; the next module reads `XINFO STREAM ... FULL`.

## Mixed shapes

Entries with different field sets do not share the master entry, and each stores its own names:

```console runnable
$ for i in $(seq 1 100); do echo "XADD same * a 1 b 2"; done | redis-cli --pipe > /dev/null

$ for i in $(seq 1 100); do echo "XADD mixed * a$i 1 b$i 2"; done | redis-cli --pipe > /dev/null

$ redis-cli MEMORY USAGE same
(integer) 1476

$ redis-cli MEMORY USAGE mixed
(integer) 2653
```

The same 100 entries with their own field names took 2,653 bytes against 1,476. Keep a stream's entries the same shape where you can: same fields, same order.

```mistakes
- **Using different field names in every entry.** Each entry then stores its own names; keep the shape fixed.
- **Raising stream-node-max-entries a lot.** Scans within each node get longer.
- **Reading XLEN as entries ever added.** XLEN counts present entries; entries-added counts all.
```

## Practice

```quiz
id: si-master
question: Why do stream entries with the same field names cost less memory?
options:
  - They are compressed
  - text: Each node stores the field names once, and matching entries store only their values
    correct: true
  - They share IDs
  - They are stored in a hash
explain: The node's master entry holds the names.
```

```quiz
id: si-node
question: When does a stream start a new listpack node?
options:
  - Every second
  - text: When the current node reaches stream-node-max-entries or stream-node-max-bytes
    correct: true
  - For each producer
  - On every XADD
explain: 100 entries or 4096 bytes by default, whichever comes first.
```

```task
id: si-info
title: Read the layout
goal: |
  Write the number of listpack nodes (`radix-tree-keys`) and the `entries-added` of `stream:orders`, on two lines, to `~/lab/layout.txt`.
setup: mkdir -p /home/learner/lab
hints:
  - "`redis-cli --raw XINFO STREAM stream:orders | grep -A1 -x radix-tree-keys | tail -1`"
checks:
  - name: layout.txt has the two figures
    run: cat /home/learner/lab/layout.txt
    expect: |
      12
      1000
solution: |
  redis-cli --raw XINFO STREAM stream:orders | grep -A1 -x radix-tree-keys | tail -1 > ~/lab/layout.txt
  redis-cli --raw XINFO STREAM stream:orders | grep -A1 -x entries-added | tail -1 >> ~/lab/layout.txt
```
