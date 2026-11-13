---
id: vector-fields
title: Vectors and vector fields
summary: "Understand embeddings, the lists of numbers that place texts near others with similar meaning, and the 2,000 the lab ships. Store them in hashes as packed bytes or in JSON as arrays, and index them with a VECTOR field: choose the algorithm (FLAT, HNSW, SVS-VAMANA), the element type, the dimension and the distance metric (L2, IP, COSINE)."
minutes: 35
objectives:
  - Explain what an embedding is and what makes two embeddings close
  - Store a vector in a hash as packed float32 bytes, and in JSON as an array
  - Declare a `VECTOR` field with an algorithm, `TYPE`, `DIM` and `DISTANCE_METRIC`
  - Choose between the `L2`, `IP` and `COSINE` metrics
  - Read a vector index's settings and memory in `FT.INFO`, and spot a dimension mismatch
sources:
  - title: "Vectors"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/vectors/
  - title: "Redis for AI"
    url: https://redis.io/docs/latest/develop/ai/
  - title: "When to choose Redis for AI"
    url: https://redis.io/docs/latest/develop/ai/when-to-choose-redis/
  - title: "Redis in AI: get started"
    url: https://redis.io/docs/latest/develop/get-started/redis-in-ai/
---

## Embeddings

An **embedding** is a list of numbers a machine-learning model computes for a piece of text, an image or a sound. The model is trained so that things with similar meaning get similar lists: "how to cook noodles" and "boiling pasta" land close together, and "tuning disc brakes" lands far away. Each number is a coordinate, so an embedding is a point in a space of hundreds of dimensions, and "similar" becomes "near".

**Vector search** finds the stored points nearest a query point. It powers semantic search, recommendations ("more like this"), deduplication, and retrieval for language models, where a question's embedding fetches the passages that answer it ([[search-features]]'s hybrid search combined it with words).

The lab's 2,000 `doc:` articles each carry one, computed from the title and body by the open model **all-MiniLM-L6-v2**, which makes 384 numbers per text:

```console runnable
$ redis-cli HSTRLEN doc:9 embedding
(integer) 1536

$ redis-cli --raw HGET doc:9 embedding | head -c 16 | od -A n -t f4
     0.020879017     -0.06921812      0.07070851   0.00093037396
```

384 numbers of 4 bytes each, little-endian 32-bit floats, packed one after another: 1,536 bytes. `od -t f4` decodes the first four. The client parts of this course compute embeddings for new text; here the shipped ones are enough.

## Storing vectors

A hash stores a vector as one binary field, the packed bytes above. Every client library has a helper to pack an array of floats, and `redis-cli -x` reads one from a file:

```console runnable
$ redis-cli --raw HGET doc:9 embedding | head -c 1536 > v9.bin

$ redis-cli -x HSET mydoc:1 title 'A copy of doc 9' embedding < v9.bin
(integer) 2

$ redis-cli HSTRLEN mydoc:1 embedding
(integer) 1536
```

`head -c` cuts the newline `--raw` adds, and `-x` fills the last argument from standard input. A JSON document stores a vector as a plain array of numbers, which is easier to read and write but bigger in the document ([[search-indexes]] indexed one).

## The VECTOR field

`VECTOR algorithm count attributes...` declares the field. `count` is the number of attribute words that follow:

```console runnable
$ redis-cli FT.CREATE docs ON HASH PREFIX 1 doc: SCHEMA title TEXT topic TAG year NUMERIC SORTABLE embedding VECTOR HNSW 6 TYPE FLOAT32 DIM 384 DISTANCE_METRIC COSINE
OK

$ until [ "$(redis-cli FT.INFO docs | grep -A1 '^percent_indexed$' | tail -1)" = 1 ]; do sleep 0.1; done

$ redis-cli FT.INFO docs | grep -A1 -E '^(algorithm|data_type|dim|distance_metric|M|ef_construction|ef_runtime|vector_index_sz_mb)$'
algorithm
HNSW
data_type
FLOAT32
dim
384
distance_metric
COSINE
M
16
ef_construction
200
ef_runtime
10
--
vector_index_sz_mb
3.5946617126464844
```

- **Algorithm.** `FLAT` compares the query with every vector: exact, and slower as the set grows. `HNSW` builds a graph and walks it: approximate, and fast on millions. `SVS-VAMANA` (8.2) is another graph, with optional compression. The tuning lesson covers both graphs.
- **`TYPE`** is the element type: `FLOAT32` (most models), `FLOAT64`, the half-size `FLOAT16` and `BFLOAT16`, or the one-byte `INT8` and `UINT8` for models that output quantized vectors. It must match the bytes you store.
- **`DIM`** is the number of elements, 384 here. It must match the model.
- **`DISTANCE_METRIC`** is how nearness is measured, next.

`FT.INFO` also shows the HNSW defaults that were filled in, `M` 16, `EF_CONSTRUCTION` 200 and `EF_RUNTIME` 10, and the vector index's memory.

## Distance metrics

- **`L2`**: the straight-line (Euclidean) distance between the points. 0 means identical.
- **`IP`**: the inner product, the sum of the products of matching elements; larger is closer. Redis reports `1 - IP` as the distance so that smaller is always closer.
- **`COSINE`**: one minus the cosine of the angle between the vectors, so 0 is the same direction and 2 the opposite. It ignores length, comparing only direction.

Use what the model was trained for; its documentation says. Text models such as MiniLM are compared with cosine. For vectors normalized to length 1, cosine and inner product rank identically, and IP is a little cheaper.

## A dimension mismatch

A vector whose length does not match `DIM` cannot be indexed, and, as with any type error, the write succeeds and the document is left out:

```console runnable
$ redis-cli FT.CREATE wrongdim ON HASH PREFIX 1 doc: SCHEMA embedding VECTOR FLAT 6 TYPE FLOAT32 DIM 128 DISTANCE_METRIC L2
OK

$ until [ "$(redis-cli FT.INFO wrongdim | grep -A1 '^percent_indexed$' | tail -1)" = 1 ]; do sleep 0.1; done

$ redis-cli FT.INFO wrongdim | grep -A1 -E '^(num_docs|hash_indexing_failures)$'
num_docs
0
--
hash_indexing_failures
2000
```

Every one of the 2,000 documents failed. Changing the embedding model changes the dimension and the space, so all vectors must be recomputed and the index rebuilt, under an alias as in [[search-indexes]].

## When Redis fits

Redis keeps vectors in memory next to the rest of the application's data, so it answers vector queries in milliseconds and can filter them by tags, numbers and text in the same query. That suits semantic search, caches of model answers and recommendations on live data. The docs' [when to choose Redis](https://redis.io/docs/latest/develop/ai/when-to-choose-redis/) page sets out the trade: very large collections that do not fit in memory, or that are rarely queried, may suit a disk-based store better.

```mistakes
- **Storing floats as text.** A hash vector is packed binary of the declared TYPE, not "0.1,0.2,...".
- **Mixing models.** Vectors from two models live in different spaces; one index, one model.
- **Choosing the metric by habit.** Use the one the model was trained with.
- **Ignoring hash_indexing_failures.** A wrong DIM skips every document silently.
```

## Practice

```quiz
id: vf-bytes
question: A model makes 768 float32 numbers per text. How many bytes is one vector in a hash?
options:
  - '768'
  - '1536'
  - text: '3072'
    correct: true
  - '6144'
explain: 768 times 4 bytes.
```

```quiz
id: vf-cosine
question: Two vectors point the same way but one is twice as long. What is their cosine distance?
options:
  - text: '0'
    correct: true
  - '1'
  - '2'
  - 'It depends on the length'
explain: Cosine compares direction only.
```

```quiz
id: vf-flat
question: What does a FLAT vector index trade for exact results?
options:
  - Memory
  - text: Speed on large sets, since it compares the query with every vector
    correct: true
  - Filtering
  - Nothing
explain: HNSW is approximate and much faster at scale.
```

```task
id: vf-exact
title: An exact index
goal: |
  Create an index named `exact` over the `doc:` hashes with `embedding` as a FLAT vector of 384 FLOAT32 elements compared by cosine, and `topic` as a TAG. It must hold all 2,000 articles.
hints:
  - "`redis-cli FT.CREATE exact ON HASH PREFIX 1 doc: SCHEMA topic TAG embedding VECTOR FLAT 6 TYPE FLOAT32 DIM 384 DISTANCE_METRIC COSINE`"
checks:
  - name: the index holds 2000 documents
    run: i=0; until [ "$(redis-cli FT.INFO exact 2>/dev/null | grep -A1 '^percent_indexed$' | tail -1)" = 1 ] || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done; redis-cli FT.INFO exact | grep -A1 '^num_docs$' | tail -1
    expect: "2000"
  - name: the vector field is FLAT and cosine
    run: redis-cli FT.INFO exact | grep -A1 -E '^(algorithm|distance_metric)$' | grep -v -e '^--$' -e algorithm -e distance_metric | tr '\n' ' '
    expect: "FLAT COSINE "
solution: |
  redis-cli FT.CREATE exact ON HASH PREFIX 1 doc: SCHEMA topic TAG embedding VECTOR FLAT 6 TYPE FLOAT32 DIM 384 DISTANCE_METRIC COSINE
```

```task
id: vf-store
title: Store a vector
goal: |
  Copy the embedding of `doc:2` into a new hash `mine:1`, in a field named `embedding`, beside a field `title` with the value `copied`. The stored vector must be exactly 1,536 bytes.
setup: redis-cli DEL mine:1 >/dev/null
hints:
  - "`redis-cli --raw HGET doc:2 embedding | head -c 1536 > v2.bin`"
  - "`redis-cli -x HSET mine:1 title copied embedding < v2.bin`"
checks:
  - name: the vector is 1536 bytes
    run: redis-cli HSTRLEN mine:1 embedding
    expect: "1536"
  - name: it is the same vector
    run: test "$(redis-cli --raw HGET mine:1 embedding | od -A n -t x1 | head -3)" = "$(redis-cli --raw HGET doc:2 embedding | od -A n -t x1 | head -3)" && echo same
    expect: same
solution: |
  redis-cli --raw HGET doc:2 embedding | head -c 1536 > v2.bin
  redis-cli -x HSET mine:1 title copied embedding < v2.bin
```
