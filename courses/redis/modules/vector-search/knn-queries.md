---
id: knn-queries
title: KNN and range queries
summary: "Query vectors with FT.SEARCH: KNN finds the k nearest, with the distance returned under a name and sorted; a filter before the arrow restricts the candidates; HYBRID_POLICY and BATCH_SIZE choose how filter and graph combine; VECTOR_RANGE finds every vector within a distance. All need dialect 2 and the query vector in PARAMS."
minutes: 35
objectives:
  - Write a KNN query, name its distance with `AS`, and sort by it
  - Pass the query vector with `PARAMS` and `redis-cli -X`
  - Filter the candidates with any query before `=>`, and choose `HYBRID_POLICY`
  - Find every vector within a distance with `VECTOR_RANGE` and `$YIELD_DISTANCE_AS`
  - Compare an approximate HNSW answer with an exact FLAT one
sources:
  - title: "Vector search queries"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/query/vector-search/
  - title: "Vectors: querying"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/vectors/
  - title: "Search tutorial: vector search"
    url: https://redis.io/docs/latest/develop/get-started/search-tutorial/vector-search/
---

## Setup

The index from the last lesson, and the vector of `doc:9`, an article on fresh pasta, as the query:

```console runnable
$ redis-cli FT.CREATE docs ON HASH PREFIX 1 doc: SCHEMA title TEXT topic TAG year NUMERIC SORTABLE embedding VECTOR HNSW 6 TYPE FLOAT32 DIM 384 DISTANCE_METRIC COSINE
OK

$ until [ "$(redis-cli FT.INFO docs | grep -A1 '^percent_indexed$' | tail -1)" = 1 ]; do sleep 0.1; done

$ redis-cli --raw HGET doc:9 embedding | head -c 1536 > v9.bin
```

## KNN

A KNN query, "k nearest neighbours", is written `filter=>[KNN k @field $param AS name]`. `*` as the filter means all documents. The vector goes in `PARAMS`; `redis-cli -X BLOB` puts the file's bytes into the argument written `BLOB`:

```console runnable
$ redis-cli -X BLOB FT.SEARCH docs '*=>[KNN 3 @embedding $vec AS dist]' PARAMS 2 vec BLOB SORTBY dist RETURN 2 title dist DIALECT 2 < v9.bin
1) (integer) 3
2) "doc:9"
3) 1) "dist"
   2) "0"
   3) "title"
   4) "How to bake fresh pasta for a weeknight dinner"
4) "doc:897"
5) 1) "dist"
   2) "0.00531089305878"
   3) "title"
   4) "How to bake fresh pasta for a weeknight dinner"
6) "doc:401"
7) 1) "dist"
   2) "0.0929772853851"
   3) "title"
   4) "How to ferment fresh pasta for a weeknight dinner"
```

`doc:9` is nearest to itself, at distance 0. The next is another article with the same title, and then one that ferments instead of bakes. `AS dist` names the distance so it can be returned and sorted on; without `AS` it is called `__embedding_score`. `SORTBY dist` orders by nearness, since the default order is the text score, which a pure vector query does not have. Vector queries need `DIALECT 2`; under dialect 1 the `=>[` is a syntax error.

## Filtered KNN

Any query can stand before `=>`, and the k nearest are then chosen among the documents it matches. "Nearest to this pasta article, among cycling articles":

```console runnable
$ redis-cli -X BLOB FT.SEARCH docs '@topic:{cycling}=>[KNN 3 @embedding $vec AS dist]' PARAMS 2 vec BLOB SORTBY dist RETURN 2 title dist DIALECT 2 < v9.bin
1) (integer) 3
2) "doc:1474"
3) 1) "dist"
   2) "0.556540489197"
   3) "title"
   4) "How to clean a flat tyre in the rain"
4) "doc:1346"
5) 1) "dist"
   2) "0.56401693821"
   3) "title"
   4) "How to clean a flat tyre at home"
6) "doc:1530"
7) 1) "dist"
   2) "0.565726459026"
   3) "title"
   4) "How to clean a flat tyre in the rain"
```

The distances are much larger: nothing about cycling is close to pasta, but these are the closest. A filter combines words, tags, ranges and geo as in any query, which is the strength of vectors in a search engine.

`HYBRID_POLICY` chooses how the filter and the graph work together. `ADHOC_BF` computes the distance for every document the filter matched, exact and fast when the filter is narrow. `BATCHES` walks the graph and keeps the results that pass the filter, fetching `BATCH_SIZE` at a time, faster when the filter is broad. By default the engine picks from its estimate of the filter's size:

```console runnable
$ redis-cli -X BLOB FT.SEARCH docs '(@topic:{cooking})=>[KNN 3 @embedding $vec HYBRID_POLICY ADHOC_BF AS dist]' PARAMS 2 vec BLOB SORTBY dist RETURN 1 dist DIALECT 2 < v9.bin
1) (integer) 3
2) "doc:9"
3) 1) "dist"
   2) "0"
4) "doc:897"
5) 1) "dist"
   2) "0.00531089305878"
6) "doc:401"
7) 1) "dist"
   2) "0.0929772853851"
```

Parameters of a KNN go inside the brackets: `EF_RUNTIME` for HNSW, `HYBRID_POLICY` and `BATCH_SIZE` for filters.

## Range queries

`@field:[VECTOR_RANGE radius $param]` finds every vector within a distance, however many. The `$YIELD_DISTANCE_AS` attribute names the distance:

```console runnable
$ redis-cli -X BLOB FT.SEARCH docs '@embedding:[VECTOR_RANGE 0.15 $vec]=>{$YIELD_DISTANCE_AS: dist}' PARAMS 2 vec BLOB SORTBY dist LIMIT 0 3 RETURN 2 title dist DIALECT 2 < v9.bin
1) (integer) 10
2) "doc:9"
3) 1) "dist"
   2) "0"
   3) "title"
   4) "How to bake fresh pasta for a weeknight dinner"
4) "doc:897"
5) 1) "dist"
   2) "0.00531089305878"
   3) "title"
   4) "How to bake fresh pasta for a weeknight dinner"
6) "doc:401"
7) 1) "dist"
   2) "0.0929772853851"
   3) "title"
   4) "How to ferment fresh pasta for a weeknight dinner"

$ redis-cli -X BLOB FT.SEARCH docs '@topic:{cooking} @embedding:[VECTOR_RANGE 0.3 $vec]' PARAMS 2 vec BLOB LIMIT 0 0 DIALECT 2 < v9.bin
1) (integer) 47
```

Ten articles lie within 0.15 of the query. A range is a plain query term, so it combines with others with a space, as the second query does. Use KNN for "the best few", and a range for "everything similar enough", such as finding near-duplicates. `$EPSILON` in the attributes widens the search boundary of an HNSW range query for better recall.

## Approximate and exact

HNSW is approximate: it may miss a true neighbour. A FLAT index over the same vectors is exact, which makes it the reference to check against:

```console runnable
$ redis-cli FT.CREATE docsexact ON HASH PREFIX 1 doc: SCHEMA embedding VECTOR FLAT 6 TYPE FLOAT32 DIM 384 DISTANCE_METRIC COSINE
OK

$ until [ "$(redis-cli FT.INFO docsexact | grep -A1 '^percent_indexed$' | tail -1)" = 1 ]; do sleep 0.1; done

$ for i in docs docsexact; do redis-cli -X BLOB FT.SEARCH $i '*=>[KNN 10 @embedding $vec AS d]' PARAMS 2 vec BLOB SORTBY d NOCONTENT DIALECT 2 < v9.bin | sort | tr '\n' ' '; echo; done
10 doc:1009 doc:1401 doc:1705 doc:1729 doc:1953 doc:249 doc:401 doc:473 doc:897 doc:9 
10 doc:1009 doc:1401 doc:1705 doc:1729 doc:1953 doc:249 doc:401 doc:473 doc:897 doc:9 
```

On 2,000 vectors HNSW found the same ten as the exact search. On millions it may not, and the next lesson tunes how often it does.

```mistakes
- **Leaving out DIALECT 2.** Vector syntax does not parse in dialect 1.
- **Forgetting SORTBY on the distance.** Results otherwise come in text-score order.
- **Passing the vector as text.** It must be packed bytes of the field's TYPE, through PARAMS.
- **Using KNN to find "everything similar".** KNN returns exactly k; use VECTOR_RANGE.
```

## Practice

```quiz
id: kq-default
question: A KNN query has no AS. What is the distance field called for @embedding?
options:
  - dist
  - text: __embedding_score
    correct: true
  - score
  - It is not returned
explain: AS gives it a name of your choice.
```

```quiz
id: kq-filter
question: What does '@topic:{cycling}=>[KNN 3 @embedding $vec]' return?
options:
  - The 3 nearest documents, then those in cycling
  - text: The 3 nearest documents among those in cycling
    correct: true
  - All cycling documents
  - 3 cycling documents at random
explain: The filter picks the candidates.
```

```quiz
id: kq-range
question: You need every product image within distance 0.1 of a query image. Which query?
options:
  - KNN 0.1
  - text: VECTOR_RANGE 0.1
    correct: true
  - KNN 100 with a FILTER
  - EF_RUNTIME 0.1
explain: A range returns however many are that close.
```

```task
id: kq-music
title: Nearest in music
goal: |
  Using an index `docs` over the `doc:` hashes (create it as in this lesson), write the keys of the 5 `music` articles nearest to the vector of `doc:6`, nearest first, as `FT.SEARCH ... NOCONTENT` prints them with `--raw`, to `~/lab/music.txt`.
setup: |
  mkdir -p /home/learner/lab
  redis-cli FT.DROPINDEX docs >/dev/null 2>&1
hints:
  - "`redis-cli --raw HGET doc:6 embedding | head -c 1536 > v6.bin`"
  - "`redis-cli --raw -X BLOB FT.SEARCH docs '@topic:{music}=>[KNN 5 @embedding $vec AS d]' PARAMS 2 vec BLOB SORTBY d NOCONTENT DIALECT 2 < v6.bin`"
checks:
  - name: five music articles
    run: tail -n +2 /home/learner/lab/music.txt | while read k; do redis-cli HGET "$k" topic; done | sort | uniq -c | tr -s ' '
    expect: " 5 music"
  - name: the nearest has doc:6's own vector
    # doc:910 is a copy of doc:6, the same text and so the same vector: the two tie at distance 0
    run: '[ "$(redis-cli --raw HGET "$(sed -n 2p /home/learner/lab/music.txt)" embedding | md5sum)" = "$(redis-cli --raw HGET doc:6 embedding | md5sum)" ] && sed -n 2,3p /home/learner/lab/music.txt | sort | paste -sd " " -'
    expect: "doc:6 doc:910"
solution: |
  redis-cli FT.CREATE docs ON HASH PREFIX 1 doc: SCHEMA title TEXT topic TAG year NUMERIC SORTABLE embedding VECTOR HNSW 6 TYPE FLOAT32 DIM 384 DISTANCE_METRIC COSINE
  until [ "$(redis-cli FT.INFO docs | grep -A1 '^percent_indexed$' | tail -1)" = 1 ]; do sleep 0.1; done
  redis-cli --raw HGET doc:6 embedding | head -c 1536 > v6.bin
  redis-cli --raw -X BLOB FT.SEARCH docs '@topic:{music}=>[KNN 5 @embedding $vec AS d]' PARAMS 2 vec BLOB SORTBY d NOCONTENT DIALECT 2 < v6.bin > ~/lab/music.txt
```

```task
id: kq-dupes
title: Near-duplicates
goal: |
  Using an index `docs` over the `doc:` hashes with the embedding as an HNSW cosine vector (create it if needed), count the articles within cosine distance 0.05 of `doc:9`'s vector, and write the count, as `FT.SEARCH ... LIMIT 0 0` prints it, to `~/lab/dupes.txt`.
setup: |
  mkdir -p /home/learner/lab
  redis-cli FT.DROPINDEX docs >/dev/null 2>&1
hints:
  - "`'@embedding:[VECTOR_RANGE 0.05 $vec]'`"
checks:
  - name: dupes.txt holds the count
    run: redis-cli --raw HGET doc:9 embedding | head -c 1536 > /tmp/kq9.bin; test "$(cat /home/learner/lab/dupes.txt)" = "$(redis-cli -X BLOB FT.SEARCH docs '@embedding:[VECTOR_RANGE 0.05 $v]' PARAMS 2 v BLOB LIMIT 0 0 DIALECT 2 < /tmp/kq9.bin)" && echo match
    expect: match
solution: |
  redis-cli FT.CREATE docs ON HASH PREFIX 1 doc: SCHEMA title TEXT topic TAG year NUMERIC SORTABLE embedding VECTOR HNSW 6 TYPE FLOAT32 DIM 384 DISTANCE_METRIC COSINE
  until [ "$(redis-cli FT.INFO docs | grep -A1 '^percent_indexed$' | tail -1)" = 1 ]; do sleep 0.1; done
  redis-cli --raw HGET doc:9 embedding | head -c 1536 > v9.bin
  redis-cli -X BLOB FT.SEARCH docs '@embedding:[VECTOR_RANGE 0.05 $vec]' PARAMS 2 vec BLOB LIMIT 0 0 DIALECT 2 < v9.bin > ~/lab/dupes.txt
```
