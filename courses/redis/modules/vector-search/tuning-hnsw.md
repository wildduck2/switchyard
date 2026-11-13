---
id: tuning-hnsw
title: Tuning HNSW and SVS-VAMANA
summary: "See how an HNSW graph finds neighbours by hopping down its layers, then tune it: M and EF_CONSTRUCTION decide how well the graph is built and how much memory it takes, EF_RUNTIME and EPSILON how hard a query searches. Measure recall against an exact FLAT index, and meet SVS-VAMANA, the other graph, with compression that stores each element in 8 or 4 bits."
minutes: 35
objectives:
  - Explain how HNSW layers make an approximate search fast
  - Set `M` and `EF_CONSTRUCTION` at index time, and `EF_RUNTIME` and `EPSILON` per query
  - Measure recall against a FLAT index
  - Create an `SVS-VAMANA` index with `COMPRESSION`, and compare its memory
  - Use `INITIAL_CAP` and `BLOCK_SIZE` sensibly
sources:
  - title: "Vector index parameters"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/vectors/
  - title: "SVS compression"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/vectors/svs-compression/
---

## How HNSW searches

HNSW, Hierarchical Navigable Small World, keeps every vector in a graph where each one links to some of its nearest neighbours. It also keeps sparser copies of the graph on top: each layer up holds a random fraction of the vectors below, with longer links.

```figure hnsw-layers
A search enters at the top, hops towards the query while each hop gets closer, drops a layer, and repeats until it settles on the full layer 0.
```

The top layers move the search across the whole space in a few hops, and the bottom layer refines it locally, so a query touches a few hundred vectors out of millions. The price is that the walk can stop at a vector that is near but not the nearest: the result is approximate.

## Build-time settings

Two settings decide the graph, and can only be set when the index is created:

- **`M`** (default 16) is how many links each vector keeps per layer (twice that on layer 0). More links find neighbours more reliably and cost memory.
- **`EF_CONSTRUCTION`** (default 200) is how many candidates are considered when linking a new vector. Higher builds a better graph, more slowly.

```console runnable
$ redis-cli FT.CREATE hnsw16 ON HASH PREFIX 1 doc: SCHEMA embedding VECTOR HNSW 6 TYPE FLOAT32 DIM 384 DISTANCE_METRIC COSINE
OK

$ redis-cli FT.CREATE hnsw32 ON HASH PREFIX 1 doc: SCHEMA embedding VECTOR HNSW 10 TYPE FLOAT32 DIM 384 DISTANCE_METRIC COSINE M 32 EF_CONSTRUCTION 400
OK

$ redis-cli FT.CREATE flat ON HASH PREFIX 1 doc: SCHEMA embedding VECTOR FLAT 6 TYPE FLOAT32 DIM 384 DISTANCE_METRIC COSINE
OK

$ for i in hnsw16 hnsw32 flat; do until [ "$(redis-cli FT.INFO $i | grep -A1 '^percent_indexed$' | tail -1)" = 1 ]; do sleep 0.1; done; echo "$i $(redis-cli FT.INFO $i | grep -A1 '^vector_index_sz_mb$' | tail -1) MB"; done
hnsw16 3.592926025390625 MB
hnsw32 3.8356475830078125 MB
flat 3.0939407348632813 MB
```

The vectors themselves take 2,000 x 1,536 bytes, about 2.9 MB, which is most of the FLAT index. The graph's links come on top, and doubling `M` grows them.

## Query-time settings

- **`EF_RUNTIME`** (default 10) is how many candidates a KNN query keeps while it walks layer 0. Raise it for better recall, at the cost of time; it must be at least `k` to return `k` results reliably.
- **`EPSILON`** (default 0.01) widens the boundary of a range query in the same way.

Both can be set per index at creation or per query inside the brackets: `=>[KNN 10 @embedding $vec EF_RUNTIME 100]`.

## Measuring recall

**Recall** is the share of the true nearest neighbours a search returns. Compare the HNSW answer with the FLAT one for several queries:

```console runnable
$ for d in 9 2 500 1200 1999; do redis-cli --raw HGET doc:$d embedding | head -c 1536 > q.bin; for i in hnsw16 flat; do redis-cli --raw -X BLOB FT.SEARCH $i '*=>[KNN 10 @embedding $vec]' PARAMS 2 vec BLOB NOCONTENT DIALECT 2 < q.bin | tail -n +2 | sort > $i.txt; done; echo "doc:$d $(comm -12 hnsw16.txt flat.txt | wc -l)/10"; done
doc:9 10/10
doc:2 10/10
doc:500 10/10
doc:1200 10/10
doc:1999 10/10
```

The HNSW queries ran with the default `EF_RUNTIME` of 10, and on this small set found all ten every time. Measure it on your real data and queries before launch: recall drops as the set grows and as `EF_RUNTIME` falls, and the right `EF_RUNTIME` is the lowest that keeps recall where the application needs it.

## SVS-VAMANA

`SVS-VAMANA` (8.2) is a graph index from Intel's Scalable Vector Search library: a single-layer graph built with the Vamana algorithm. Its main draw is **compression**: `COMPRESSION LVQ8` stores each element in 8 bits instead of 32, and other options go to 4 bits, or reduce dimensions too with LeanVec:

```console runnable
$ redis-cli FT.CREATE svs ON HASH PREFIX 1 doc: SCHEMA embedding VECTOR SVS-VAMANA 6 TYPE FLOAT32 DIM 384 DISTANCE_METRIC COSINE
OK

$ redis-cli FT.CREATE svs8 ON HASH PREFIX 1 doc: SCHEMA embedding VECTOR SVS-VAMANA 8 TYPE FLOAT32 DIM 384 DISTANCE_METRIC COSINE COMPRESSION LVQ8
OK

$ for i in svs svs8; do until [ "$(redis-cli FT.INFO $i | grep -A1 '^percent_indexed$' | tail -1)" = 1 ]; do sleep 0.1; done; echo "$i $(redis-cli FT.INFO $i | grep -A1 '^vector_index_sz_mb$' | tail -1) MB"; done
svs 5.539642333984375 MB
svs8 3.0951995849609375 MB

$ redis-cli --raw HGET doc:9 embedding | head -c 1536 > v9.bin; redis-cli -X BLOB FT.SEARCH svs8 '*=>[KNN 3 @embedding $vec AS d]' PARAMS 2 vec BLOB SORTBY d RETURN 1 d DIALECT 2 < v9.bin
1) (integer) 3
2) "doc:9"
3) 1) "d"
   2) "0"
4) "doc:897"
5) 1) "d"
   2) "0.00611990690231"
6) "doc:1729"
7) 1) "d"
   2) "0.0964230298996"
```

The compressed index is much smaller, and here its top three match the exact ones. Its own tuning settings are `GRAPH_MAX_DEGREE`, `CONSTRUCTION_WINDOW_SIZE` and `SEARCH_WINDOW_SIZE`, the counterparts of `M`, `EF_CONSTRUCTION` and `EF_RUNTIME`. The compressed formats are fastest on Intel CPUs with the right instructions; the [SVS compression](https://redis.io/docs/latest/develop/ai/search-and-query/vectors/svs-compression/) page lists which to pick for which model and hardware.

## Capacity

`INITIAL_CAP` pre-sizes an index for the number of vectors you expect, which avoids growing it in steps during a bulk load. `BLOCK_SIZE` (FLAT) sets how many vectors are added per growth step. Both only change how memory is allocated, not results.

## Choosing

- Up to tens of thousands of vectors, or when results must be exact: **FLAT**.
- Larger sets with memory to spare: **HNSW**, defaults first, then `EF_RUNTIME` for recall.
- Large sets where memory is the limit: **SVS-VAMANA** with compression, or a smaller `TYPE` such as `FLOAT16`.

```mistakes
- **Expecting to change M later.** It is fixed at creation; build a new index under an alias.
- **Setting EF_RUNTIME below k.** The search may return fewer than k good results.
- **Tuning without a ground truth.** Compare against a FLAT index to know your recall.
- **Assuming compression is free.** Fewer bits can reorder close neighbours; measure recall.
- **Passing EF_RUNTIME to a FLAT index.** It is an HNSW parameter, and the query fails.
```

## Practice

```quiz
id: th-layers
question: Why does HNSW keep sparse layers above the full graph?
options:
  - To store backups
  - text: To cross the space in a few long hops before refining nearby
    correct: true
  - To hold deleted vectors
  - To sort the results
explain: The top layers make the search logarithmic.
```

```quiz
id: th-ef
question: Recall is too low on a live HNSW index. What do you try first?
options:
  - Rebuild with a larger DIM
  - text: Raise EF_RUNTIME in the query
    correct: true
  - Switch to IP
  - Lower M
explain: It needs no rebuild; M and EF_CONSTRUCTION do.
```

```task
id: th-fast
title: A high-recall index
goal: |
  Create an index named `hnswhq` over the `doc:` hashes with `embedding` as an HNSW FLOAT32 vector of 384 elements with cosine distance, with `M` 24, `EF_CONSTRUCTION` 300 and a default `EF_RUNTIME` of 50.
hints:
  - "The attribute count is 12: six names and six values."
checks:
  - name: the index holds 2000 documents
    run: i=0; until [ "$(redis-cli FT.INFO hnswhq 2>/dev/null | grep -A1 '^percent_indexed$' | tail -1)" = 1 ] || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done; redis-cli FT.INFO hnswhq | grep -A1 '^num_docs$' | tail -1
    expect: "2000"
  - name: the graph settings are set
    run: redis-cli FT.INFO hnswhq | grep -A1 -E '^(M|ef_construction|ef_runtime)$' | grep -v -e '^--$' -e '^M$' -e ef_ | tr '\n' ' '
    expect: "24 300 50 "
solution: |
  redis-cli FT.CREATE hnswhq ON HASH PREFIX 1 doc: SCHEMA embedding VECTOR HNSW 12 TYPE FLOAT32 DIM 384 DISTANCE_METRIC COSINE M 24 EF_CONSTRUCTION 300 EF_RUNTIME 50
```
