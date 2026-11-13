---
id: hybrid-search
title: Hybrid search
summary: "Combine a full-text query and a vector similarity query in one command with FT.HYBRID (8.4): each side ranks its own results, and the engine fuses the two lists with Reciprocal Rank Fusion or a weighted linear sum. Tune the vector side with KNN and FILTER, the fusion with COMBINE, and shape the reply with LOAD, LIMIT and YIELD_SCORE_AS."
minutes: 30
objectives:
  - Explain why combining text and vector search gives better results than either
  - Run `FT.HYBRID` with a `SEARCH` clause and a `VSIM` clause, passing the vector with `PARAMS`
  - Read the reply's `total_results`, `results`, `warnings` and `execution_time`
  - Fuse with `COMBINE RRF` or `COMBINE LINEAR`, and read the per-side scores with `YIELD_SCORE_AS`
  - Narrow the vector side with `KNN` and `FILTER`
sources:
  - title: "FT.HYBRID"
    url: https://redis.io/docs/latest/commands/ft.hybrid/
---

## Two kinds of match

Full-text search finds documents that contain the words: precise, but blind to meaning, so "how to cook noodles" misses an article about pasta. Vector search finds documents whose embedding is close to the query's: it catches meaning, but can rank a vaguely related article above one that names the exact thing. **Hybrid search** runs both and merges the lists, so a document that does well on either, and best on both, rises to the top. `FT.HYBRID` (8.4) does it in one command.

The lab's `doc:` hashes carry 384-number embeddings. An index over the text and the vector:

```console runnable
$ redis-cli FT.CREATE docs ON HASH PREFIX 1 doc: SCHEMA title TEXT body TEXT topic TAG year NUMERIC SORTABLE embedding VECTOR HNSW 6 TYPE FLOAT32 DIM 384 DISTANCE_METRIC COSINE
OK

$ until [ "$(redis-cli FT.INFO docs | grep -A1 '^percent_indexed$' | tail -1)" = 1 ]; do sleep 0.1; done
```

A real application turns the user's query into a vector with the same model that made the documents' vectors. Here the vector of `doc:9`, an article about fresh pasta, stands in for "something like this", saved to a file:

```console runnable
$ redis-cli HGET doc:9 title
"How to bake fresh pasta for a weeknight dinner"

$ redis-cli --raw HGET doc:9 embedding | head -c 1536 > v9.bin; wc -c v9.bin
1536 v9.bin
```

384 numbers of 4 bytes are 1,536 bytes; `head -c` drops the newline `--raw` adds.

## FT.HYBRID

`FT.HYBRID index SEARCH query VSIM @field $param ... PARAMS ...` takes a text query and a vector query. The vector is binary, so it goes in as a parameter; `redis-cli -X BLOB` reads standard input into the argument written `BLOB`:

```console runnable
$ redis-cli -X BLOB FT.HYBRID docs SEARCH 'pasta' VSIM @embedding '$vec' LOAD 2 @title @topic LIMIT 0 3 PARAMS 2 vec BLOB < v9.bin
1) total_results
2) (integer) 29
3) results
4) 1) 1) "title"
      2) "How to ferment fresh pasta for a weeknight dinner"
      3) "topic"
      4) "cooking"
   2) 1) "title"
      2) "How to bake fresh pasta for a crowd"
      3) "topic"
      4) "cooking"
   3) 1) "title"
      2) "How to bake fresh pasta for a weeknight dinner"
      3) "topic"
      4) "cooking"
5) warnings
6) (empty array)
7) execution_time
8) "1.203917"
```

The reply is a map: `total_results` counts the merged list, `results` holds the rows `LOAD` asked for, `warnings` reports problems such as a timeout, and `execution_time` is in milliseconds. `LIMIT` pages as elsewhere. `FT.HYBRID` takes no `DIALECT`; it always parses with the engine's default dialect setting.

## Fusion

Each side produces a ranked list, and `COMBINE` merges them:

- `RRF`, **Reciprocal Rank Fusion**, the default, scores each document by `1 / (CONSTANT + rank)` on each list and adds them. It looks only at ranks, so it needs no tuning of the two kinds of score against each other. `CONSTANT` (60 by default) softens the advantage of the very top ranks, and `WINDOW` sets how many results from each side take part.
- `LINEAR` adds the two normalized scores with weights: `ALPHA` for the text side and `BETA` for the vector side.

`YIELD_SCORE_AS name` on a side, or on `COMBINE`, adds that score to each row:

```console runnable
$ redis-cli -X BLOB FT.HYBRID docs SEARCH 'chicken' YIELD_SCORE_AS text_score VSIM @embedding '$vec' YIELD_SCORE_AS vec_score COMBINE LINEAR 4 ALPHA 0.7 BETA 0.3 YIELD_SCORE_AS score LOAD 1 @title LIMIT 0 3 PARAMS 2 vec BLOB < v9.bin
1) total_results
2) (integer) 30
3) results
4) 1) 1) "text_score"
      2) "5.54379036926"
      3) "title"
      4) "How to bake roast chicken on a budget"
      5) "score"
      6) "3.88065325849"
   2) 1) "text_score"
      2) "5.54379036926"
      3) "title"
      4) "How to grill roast chicken on a budget"
      5) "score"
      6) "3.88065325849"
   3) 1) "text_score"
      2) "5.54379036926"
      3) "title"
      4) "How to braise roast chicken on a budget"
      5) "score"
      6) "3.88065325849"
5) warnings
6) (empty array)
7) execution_time
8) "0.618959"
```

With 70% weight on the text, articles about chicken lead even though the vector came from a pasta article. These rows have no `vec_score`: the vector side did not return them, so they scored on the text alone. Shift the weights toward `BETA` and the pasta articles climb back.

## The vector side

`KNN count K k` sets how many nearest neighbours the vector side returns (`count` counts the words that follow, as elsewhere), and `FILTER query` narrows the vector side to documents matching a query:

```console runnable
$ redis-cli -X BLOB FT.HYBRID docs SEARCH '@topic:{cooking}' VSIM @embedding '$vec' KNN 2 K 5 FILTER '@year:[2024 +inf]' LOAD 2 @title @year LIMIT 0 4 PARAMS 2 vec BLOB < v9.bin
1) total_results
2) (integer) 25
3) results
4) 1) 1) "title"
      2) "How to ferment fresh pasta for a weeknight dinner"
      3) "year"
      4) "2018"
   2) 1) "title"
      2) "How to bake fresh pasta for a weeknight dinner"
      3) "year"
      4) "2025"
   3) 1) "title"
      2) "How to braise sourdough bread without an oven"
      3) "year"
      4) "2021"
   4) 1) "title"
      2) "How to ferment fresh pasta for a weeknight dinner"
      3) "year"
      4) "2026"
5) warnings
6) (empty array)
7) execution_time
8) "0.639958"
```

The filter applies to the vector side only; the text side has its own query. A document that matches the text query can come back from that side alone. Put a condition in both when it must hold for every result.

The vector search module covers the vector side in depth: the algorithms, distance metrics, `RANGE` queries and their tuning.

```mistakes
- **Comparing raw text and vector scores.** They live on different scales; let RRF or LINEAR's normalization combine them.
- **Expecting VSIM's FILTER to filter the whole result.** It narrows the vector side only.
- **Passing DIALECT to FT.HYBRID.** It refuses it; it uses the engine's default dialect.
- **Building the query vector with a different model.** Query and documents must share the model and dimension.
```

## Practice

```quiz
id: hy-why
question: Why combine text and vector search?
options:
  - Vector search cannot rank
  - text: Text matches exact words and vectors match meaning; together they rank better than either
    correct: true
  - Text search is too slow
  - It halves memory
explain: A document strong on both sides rises.
```

```quiz
id: hy-rrf
question: What does Reciprocal Rank Fusion add up for each document?
options:
  - Its raw scores
  - text: 1 / (constant + rank) from each list it appears in
    correct: true
  - Its distance and its BM25
  - The number of matched words
explain: It uses ranks only, so the scales do not matter.
```

```task
id: hy-cycling
title: Hybrid search for brakes
goal: |
  Using an index `docs` over the `doc:` hashes with the embedding as an HNSW FLOAT32 vector of 384 dimensions with cosine distance, run a hybrid search for the text `brakes` and the vector of `doc:2`, and write the titles of the top 3 results, as `FT.HYBRID ... LOAD 1 @title LIMIT 0 3` prints them with `--raw`, to `~/lab/hybrid.txt`.
setup: |
  mkdir -p /home/learner/lab
  redis-cli FT.DROPINDEX docs >/dev/null 2>&1
  redis-cli FT.CREATE docs ON HASH PREFIX 1 doc: SCHEMA title TEXT body TEXT topic TAG year NUMERIC SORTABLE embedding VECTOR HNSW 6 TYPE FLOAT32 DIM 384 DISTANCE_METRIC COSINE >/dev/null
  i=0; until [ "$(redis-cli FT.INFO docs | grep -A1 '^percent_indexed$' | tail -1)" = 1 ] || [ $i -ge 300 ]; do sleep 0.1; i=$((i+1)); done
hints:
  - "`redis-cli --raw HGET doc:2 embedding | head -c 1536 > ~/v2.bin`"
  - "`redis-cli --raw -X BLOB FT.HYBRID docs SEARCH brakes VSIM @embedding '$vec' LOAD 1 @title LIMIT 0 3 PARAMS 2 vec BLOB < ~/v2.bin`"
checks:
  - name: three titles
    run: grep -x -c title /home/learner/lab/hybrid.txt
    expect: "3"
  - name: the results are about brakes
    run: grep -c -i brake /home/learner/lab/hybrid.txt | awk '$1 >= 2 {print "yes"}'
    expect: "yes"
solution: |
  redis-cli --raw HGET doc:2 embedding | head -c 1536 > ~/v2.bin
  redis-cli --raw -X BLOB FT.HYBRID docs SEARCH brakes VSIM @embedding '$vec' LOAD 1 @title LIMIT 0 3 PARAMS 2 vec BLOB < ~/v2.bin > ~/lab/hybrid.txt
```
