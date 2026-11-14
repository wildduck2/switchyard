---
id: inspecting-vector-sets
title: Inspecting and maintaining vector sets
summary: "Look inside a vector set: count elements with VCARD, read the dimension with VDIM, the stored vector with VEMB, the settings with VINFO and an element's graph neighbours with VLINKS; test membership with VISMEMBER, sample with VRANDMEMBER, walk names in order with VRANGE, and remove with VREM. Then weigh memory, speed and scale, and choose between vector sets and the query engine."
minutes: 35
objectives:
  - Read a set's size, dimension and settings with `VCARD`, `VDIM` and `VINFO`
  - Read a stored vector with `VEMB`, raw or decoded, and an element's links with `VLINKS`
  - Test, sample, list and remove elements with `VISMEMBER`, `VRANDMEMBER`, `VRANGE` and `VREM`
  - Estimate memory and plan for speed and scale
  - Choose between a vector set and a query engine vector index
sources:
  - title: "Vector sets"
    url: https://redis.io/docs/latest/develop/data-types/vector-sets/
  - title: "Vector set memory"
    url: https://redis.io/docs/latest/develop/data-types/vector-sets/memory/
  - title: "Vector set performance"
    url: https://redis.io/docs/latest/develop/data-types/vector-sets/performance/
  - title: "Scaling vector sets"
    url: https://redis.io/docs/latest/develop/data-types/vector-sets/scalability/
  - title: "Troubleshooting vector sets"
    url: https://redis.io/docs/latest/develop/data-types/vector-sets/troubleshooting/
---

## Setup

```console runnable
$ for p in 'east 1 0' 'north 0 1' 'west -1 0' 'northeast 0.7 0.7'; do set -- $p; redis-cli VADD compass VALUES 2 $2 $3 $1 > /dev/null; done

$ for i in $(seq 1 200); do redis-cli --raw HGET doc:$i embedding | head -c 1536 > e.bin; redis-cli -X BLOB VADD arts FP32 BLOB doc:$i < e.bin > /dev/null; done
```

## VCARD, VDIM and VINFO

```console runnable
$ redis-cli VCARD arts
(integer) 200

$ redis-cli VDIM arts
(integer) 384

$ redis-cli VINFO arts
 1) quant-type
 2) int8
 3) hnsw-m
 4) (integer) 16
 5) vector-dim
 6) (integer) 384
 7) projection-input-dim
 8) (integer) 0
 9) size
10) (integer) 200
11) max-level
12) (integer) 4
13) attributes-count
14) (integer) 0
15) vset-uid
16) (integer) 1
17) hnsw-max-node-uid
18) (integer) 200
```

`VINFO` shows the quantization, `M`, the dimension, the input dimension when `REDUCE` projects (0 when it does not), the number of graph layers above the base, and how many elements carry attributes.

## VEMB

`VEMB key element` returns the stored vector, decoded back to numbers. It is the normalized, quantized vector, so it differs slightly from what was added; `RAW` returns the internal form instead:

```console runnable
$ redis-cli VEMB compass northeast
1) "0.699999988079071"
2) "0.699999988079071"

$ redis-cli VEMB compass northeast RAW
1) int8
2) "\x7f\x7f"
3) "0.9899494647979736"
4) "0.7071067690849304"
```

The raw reply is the quantization, the bytes, the vector's length before normalizing, and the quantization range. `VEMB` of an element that is not there returns nil.

## VLINKS

`VLINKS key element [WITHSCORES]` lists the element's neighbours in the graph, one list per layer it lives on, from the top layer down to the base:

```console runnable
$ redis-cli VLINKS compass east WITHSCORES
1) 1) "west"
   2) "0"
2) 1) "north"
   2) "0.5"
   3) "west"
   4) "0"
   5) "northeast"
   6) "0.8535534143447876"
```

On a real set the base layer holds up to `2 x M` links per element. `VLINKS` shows how the graph connects, which helps when an element is never returned: an element with few links is hard to reach.

## Membership, samples and ranges

```console runnable
$ redis-cli VISMEMBER arts doc:9
(integer) 1

$ redis-cli VISMEMBER arts doc:999
(integer) 0

$ redis-cli VRANDMEMBER arts 3
1) "doc:99"
2) "doc:31"
3) "doc:13"

$ redis-cli VRANDMEMBER compass -6
1) "west"
2) "north"
3) "northeast"
4) "northeast"
5) "north"
6) "northeast"

$ redis-cli VRANGE compass - + 10
1) "east"
2) "north"
3) "northeast"
4) "west"

$ redis-cli VRANGE compass '(north' + 10
1) "northeast"
2) "west"
```

`VRANDMEMBER` returns distinct random elements for a positive count and allows repeats for a negative one, like `SRANDMEMBER`. `VRANGE key start end count` walks the element names in byte order, `-` and `+` for the ends and `[` or `(` for an inclusive or exclusive start, like `ZRANGE ... BYLEX` in [[sorted-sets]]; with the last name returned as the next start, it pages through a set of any size.

## VREM

```console runnable
$ redis-cli VREM compass west
(integer) 1

$ redis-cli VREM compass west
(integer) 0

$ redis-cli VCARD compass
(integer) 3
```

Removing an element unlinks it and repairs its neighbours' links. Removing the last element deletes the key.

## Memory, speed and scale

`MEMORY USAGE` reports a set's size. Per element it is roughly the vector (dimension bytes with int8, four times that with `NOQUANT`, an eighth with `BIN`), the links (about `M x 2` neighbour pointers on the base layer, more on upper layers), the name and any attributes. The docs' [memory](https://redis.io/docs/latest/develop/data-types/vector-sets/memory/) page gives the arithmetic. For 384 dimensions in int8 the vector is 384 bytes, about a third of each element:

```console runnable
$ echo "$(( $(redis-cli MEMORY USAGE arts) / $(redis-cli VCARD arts) )) bytes per element"
1084 bytes per element
```

Searches run on background threads and scale with cores; insertions are the expensive part and `VADD ... CAS` spreads them. A single set lives on one node, so in a cluster a very large collection is split over several keys by the application, each queried and the results merged; the [scalability](https://redis.io/docs/latest/develop/data-types/vector-sets/scalability/) page describes the pattern. When a query returns too few or wrong results, the [troubleshooting](https://redis.io/docs/latest/develop/data-types/vector-sets/troubleshooting/) page's first checks are the ones this module taught: compare with `TRUTH`, raise `EF` or `FILTER-EF`, and check quantization.

## Vector sets or the query engine?

| | Vector set | Query engine vector index |
|---|---|---|
| Data | one key holding names and vectors | fields of hashes or JSON documents |
| Setup | none, created by `VADD` | `FT.CREATE` with a schema |
| Filters | JSON attributes, an expression language | full query language: text, tags, ranges, geo |
| Text search | no | yes, and hybrid with `FT.HYBRID` |
| Algorithms | HNSW, with int8, binary or no quantization | FLAT, HNSW, SVS-VAMANA |
| Cluster | one key per node; shard by hand | one index across all shards |

Pick a vector set for a self-contained "more like this" or a semantic cache, where the vectors are the data. Pick the query engine when the vectors belong to documents you also search by text and fields.

```mistakes
- **Expecting VEMB to return the exact vector added.** It is normalized and quantized.
- **Reading VRANGE as a similarity range.** It orders element names, not vectors.
- **Putting a huge collection in one key on a cluster.** Split it across keys and merge results.
- **Choosing a vector set when you need text search.** That is the query engine's job.
```

## Practice

```quiz
id: iv-vemb
question: Why does VEMB return 0.6999 for a stored 0.7?
options:
  - A bug
  - text: The vector was normalized and quantized when stored
    correct: true
  - VEMB rounds
  - It returns a neighbour's vector
explain: NOQUANT keeps more precision.
```

```quiz
id: iv-vrange
question: What does VRANGE set - + 100 return?
options:
  - The 100 most similar elements
  - text: Up to 100 element names in byte order
    correct: true
  - Elements with scores in a range
  - 100 random elements
explain: It pages through names.
```

```quiz
id: iv-choose
question: An app searches products by text, price range and image similarity together. Which fits?
options:
  - A vector set
  - text: The query engine with a vector field
    correct: true
  - A sorted set
  - A stream
explain: Text and ranges with vectors is the query engine's strength.
```

```task
id: iv-clean
title: Clean up a set
goal: |
  The vector set `pts` has elements named `p:1` to `p:6`. Remove `p:2` and `p:5`, then write every remaining element name in byte order, as `VRANGE pts - + 10` prints them with `--raw`, to `~/lab/pts.txt`.
setup: |
  mkdir -p /home/learner/lab
  redis-cli DEL pts >/dev/null
  for i in 1 2 3 4 5 6; do redis-cli VADD pts VALUES 2 $i 1 p:$i >/dev/null; done
hints:
  - "`redis-cli VREM pts p:2`"
checks:
  - name: four elements left
    run: redis-cli VCARD pts
    expect: "4"
  - name: pts.txt lists them in order
    run: cat /home/learner/lab/pts.txt
    expect: |
      p:1
      p:3
      p:4
      p:6
solution: |
  redis-cli VREM pts p:2
  redis-cli VREM pts p:5
  redis-cli --raw VRANGE pts - + 10 > ~/lab/pts.txt
```

```task
id: iv-info
title: Read the settings
goal: |
  Build a vector set `fine` with the embeddings of `doc:1` and `doc:2`, stored without quantization and with `M` 24. Then write the set's quantization type and `M`, as two lines `f32` and `24`, from `VINFO` with `--raw`, to `~/lab/fine.txt`.
setup: |
  mkdir -p /home/learner/lab
  redis-cli DEL fine >/dev/null
hints:
  - "`redis-cli -X BLOB VADD fine FP32 BLOB doc:1 NOQUANT M 24 < e.bin`"
  - "`redis-cli --raw VINFO fine | sed -n '2p;4p'`"
checks:
  - name: the set is f32 with M 24
    run: redis-cli --raw VINFO fine | sed -n '2p;4p' | tr '\n' ' '
    expect: "f32 24 "
  - name: fine.txt holds them
    run: tr '\n' ' ' < /home/learner/lab/fine.txt
    expect: "f32 24 "
solution: |
  for i in 1 2; do redis-cli --raw HGET doc:$i embedding | head -c 1536 > e.bin; redis-cli -X BLOB VADD fine FP32 BLOB doc:$i NOQUANT M 24 < e.bin; done
  redis-cli --raw VINFO fine | sed -n '2p;4p' > ~/lab/fine.txt
```
