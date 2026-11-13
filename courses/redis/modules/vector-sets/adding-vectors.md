---
id: adding-vectors
title: Vector sets and VADD
summary: "Meet the vector set (8.0), a data type that holds named vectors in an HNSW graph inside one key, the way a sorted set holds scored members. Add vectors with VADD from numbers or packed float32 bytes, choose the quantization (int8 by default, NOQUANT or BIN), shrink dimensions with REDUCE, and set the graph's M and EF."
minutes: 30
objectives:
  - Explain what a vector set is, and how it differs from a vector index over hashes
  - Add vectors with `VADD ... VALUES` and with `VADD ... FP32`
  - Choose quantization with `NOQUANT`, the default int8, or `BIN`, and compare their memory and precision
  - Project vectors to fewer dimensions with `REDUCE`
  - Set `M` and `EF` when the set is created, and add in parallel with `CAS`
sources:
  - title: "Vector sets"
    url: https://redis.io/docs/latest/develop/data-types/vector-sets/
  - title: "VADD"
    url: https://redis.io/docs/latest/commands/vadd/
---

## A vector set

A **vector set** (8.0) is a key that holds elements, each a string name with a vector, organized as an HNSW graph so the nearest ones can be found quickly. It is to vectors what a sorted set ([[sorted-sets]]) is to scores: a native type, created by its first write and deleted when emptied, with commands of its own that start with `V`.

The query engine's vector indexes ([[vector-search]]) index fields of hashes and JSON documents and combine them with text, tags and ranges. A vector set is simpler: one key, one graph, elements that are just names, small JSON attributes for filtering, and no schema or index to manage.

`VADD key VALUES dim number... element` adds an element from a list of numbers. Four directions on a plane:

```console runnable
$ redis-cli VADD compass VALUES 2 1 0 east
(integer) 1

$ redis-cli VADD compass VALUES 2 0 1 north
(integer) 1

$ redis-cli VADD compass VALUES 2 -1 0 west
(integer) 1

$ redis-cli VADD compass VALUES 2 0.7 0.7 northeast
(integer) 1

$ redis-cli VADD compass VALUES 2 1 0 east
(integer) 0

$ redis-cli TYPE compass
vectorset

$ redis-cli VADD compass VALUES 3 1 0 0 up
(error) ERR Vector dimension mismatch - got 3 but set has 2
```

`VADD` returns 1 for a new element and 0 when the element existed and its vector was updated. The first vector fixes the set's dimension; every later one must match.

## Real vectors from bytes

Real embeddings have hundreds of numbers, and `FP32 blob` takes them as packed 32-bit floats, the same bytes the lab's `doc:` hashes store ([[vector-search]] explained them). `redis-cli -X BLOB` puts a file's bytes into the argument written `BLOB`. This loads the first 200 articles, named by their keys:

```console runnable
$ for i in $(seq 1 200); do redis-cli --raw HGET doc:$i embedding | head -c 1536 > e.bin; redis-cli -X BLOB VADD arts FP32 BLOB doc:$i < e.bin > /dev/null; done

$ redis-cli VCARD arts
(integer) 200

$ redis-cli VDIM arts
(integer) 384
```

A vector set compares by cosine similarity and normalizes vectors as they are added, so only their direction counts.

## Quantization

Each element is stored **quantized** by default: every number becomes an 8-bit integer instead of a 32-bit float, a quarter of the memory for a small loss of precision. Two flags after the element name change that for a new set: `NOQUANT` keeps full 32-bit floats, and `BIN` keeps one bit per number, its sign:

```console runnable
$ for i in $(seq 1 200); do redis-cli --raw HGET doc:$i embedding | head -c 1536 > e.bin; redis-cli -X BLOB VADD arts_f32 FP32 BLOB doc:$i NOQUANT < e.bin > /dev/null; redis-cli -X BLOB VADD arts_bin FP32 BLOB doc:$i BIN < e.bin > /dev/null; done

$ for k in arts_f32 arts arts_bin; do echo "$k $(redis-cli MEMORY USAGE $k) bytes"; done
arts_f32 447405 bytes
arts 216997 bytes
arts_bin 149805 bytes
```

int8 took about half the memory of full floats here (the graph's links are the same size in both), and `BIN` less again. The cost shows in the similarity scores, which the next lesson compares. int8 is the right default for most embeddings; `BIN` suits very large sets where a rough first pass is enough.

## REDUCE

`REDUCE dim`, before the vector, projects every vector to fewer dimensions with a random projection fixed when the set is created. It saves memory and time at a further cost in precision:

```console runnable
$ for i in $(seq 1 50); do redis-cli --raw HGET doc:$i embedding | head -c 1536 > e.bin; redis-cli -X BLOB VADD arts64 REDUCE 64 FP32 BLOB doc:$i < e.bin > /dev/null; done

$ redis-cli VDIM arts64
(integer) 64
```

Queries pass the full 384 numbers; the set projects them the same way.

## Graph settings and CAS

`M` (default 16) is the number of links per node and `EF` the effort spent linking a new element, as in HNSW indexes ([[vector-search]]'s tuning lesson). `M` is fixed by the first `VADD`; a later one that asks for another value fails:

```console runnable
$ redis-cli VADD grid VALUES 2 1 1 a M 32 EF 400
(integer) 1

$ redis-cli VADD grid VALUES 2 2 2 b M 16
(error) ERR asked M value mismatch with existing vector set
```

Linking a new element into the graph is the slow part of `VADD`. `CAS` lets Redis do the search for neighbours on a background thread and then check-and-set the result into the graph, so many clients can add in parallel without blocking the server while each search runs.

`SETATTR json` attaches attributes for filtering in the same call, which the attributes lesson covers.

```mistakes
- **Mixing dimensions in one set.** The first vector fixes the dimension.
- **Putting NOQUANT or BIN before the element.** Flags such as NOQUANT, BIN, CAS, EF, M and SETATTR come after the element name; REDUCE comes before the vector.
- **Expecting VADD to return 1 on an update.** It returns 0 when the element already existed.
- **Changing M later.** It is fixed by the first VADD.
```

## Practice

```quiz
id: av-default
question: How are a vector set's numbers stored by default?
options:
  - As 32-bit floats
  - text: As 8-bit integers (int8 quantization)
    correct: true
  - As one bit each
  - As text
explain: NOQUANT keeps floats; BIN keeps bits.
```

```quiz
id: av-update
question: VADD set VALUES 2 3 4 a returns 0. What happened?
options:
  - It failed
  - text: Element a existed, and its vector was updated
    correct: true
  - The set is full
  - The dimension is wrong
explain: 1 means a new element.
```

```task
id: av-colors
title: Colors as vectors
goal: |
  Build a vector set `colors` of three-dimensional vectors, one per color, from red, green and blue amounts: `red` is 1 0 0, `green` is 0 1 0, `blue` is 0 0 1 and `purple` is 0.5 0 0.5. Keep the numbers as full floats, without quantization.
setup: redis-cli DEL colors >/dev/null
hints:
  - "`redis-cli VADD colors VALUES 3 1 0 0 red NOQUANT`"
checks:
  - name: four colors of three dimensions
    run: echo "$(redis-cli VCARD colors) $(redis-cli VDIM colors)"
    expect: "4 3"
  - name: the vectors are not quantized
    run: redis-cli VINFO colors | sed -n 2p
    expect: f32
solution: |
  redis-cli VADD colors VALUES 3 1 0 0 red NOQUANT
  redis-cli VADD colors VALUES 3 0 1 0 green NOQUANT
  redis-cli VADD colors VALUES 3 0 0 1 blue NOQUANT
  redis-cli VADD colors VALUES 3 0.5 0 0.5 purple NOQUANT
```

```task
id: av-load
title: Load articles
goal: |
  Build a vector set `cooking` holding the embeddings of `doc:1`, `doc:9` and `doc:17`, each named by its key, from the packed float32 bytes in their `embedding` fields.
setup: redis-cli DEL cooking >/dev/null
hints:
  - "`redis-cli --raw HGET doc:1 embedding | head -c 1536 > e.bin`"
  - "`redis-cli -X BLOB VADD cooking FP32 BLOB doc:1 < e.bin`"
checks:
  - name: three elements of 384 dimensions
    run: echo "$(redis-cli VCARD cooking) $(redis-cli VDIM cooking)"
    expect: "3 384"
  - name: doc:9 is in the set
    run: redis-cli VISMEMBER cooking doc:9
    expect: "1"
solution: |
  for i in 1 9 17; do redis-cli --raw HGET doc:$i embedding | head -c 1536 > e.bin; redis-cli -X BLOB VADD cooking FP32 BLOB doc:$i < e.bin; done
```
