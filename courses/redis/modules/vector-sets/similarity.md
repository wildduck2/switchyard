---
id: similarity
title: Similarity search with VSIM
summary: "Find the elements nearest a query with VSIM: query by an element's name, by numbers or by packed bytes, read similarity scores from 1 down to 0, return more or fewer with COUNT, keep only close ones with EPSILON, search harder with EF, and check results against an exact scan with TRUTH."
minutes: 25
objectives:
  - Query by element with `VSIM ... ELE`, by numbers with `VALUES` and by bytes with `FP32`
  - Read `WITHSCORES` similarities, and relate them to cosine distance
  - Control the result size with `COUNT` and a similarity floor with `EPSILON`
  - Trade speed for recall with `EF`, and compare with an exact scan using `TRUTH`
  - See the effect of quantization on scores
sources:
  - title: "VSIM"
    url: https://redis.io/docs/latest/commands/vsim/
  - title: "Vector sets"
    url: https://redis.io/docs/latest/develop/data-types/vector-sets/
---

## Setup

The compass and the 200 articles of the last lesson, in int8 and in full floats:

```console runnable
$ for p in 'east 1 0' 'north 0 1' 'west -1 0' 'northeast 0.7 0.7'; do set -- $p; redis-cli VADD compass VALUES 2 $2 $3 $1 > /dev/null; done

$ for i in $(seq 1 200); do redis-cli --raw HGET doc:$i embedding | head -c 1536 > e.bin; redis-cli -X BLOB VADD arts FP32 BLOB doc:$i < e.bin > /dev/null; redis-cli -X BLOB VADD arts_f32 FP32 BLOB doc:$i NOQUANT < e.bin > /dev/null; redis-cli -X BLOB VADD arts_bin FP32 BLOB doc:$i BIN < e.bin > /dev/null; done
```

## VSIM

`VSIM key VALUES dim number...` returns the elements nearest a vector, nearest first; `WITHSCORES` adds each similarity:

```console runnable
$ redis-cli VSIM compass VALUES 2 1 0.1 WITHSCORES
1) "east"
2) "0.9975186006631702"
3) "northeast"
4) "0.8878096714615822"
5) "north"
6) "0.5509271025657654"
7) "west"
8) "0.002481400966644287"
```

The score is a **similarity**, from 1 (same direction) to 0 (opposite), not a distance: it is 1 minus half the cosine distance. `north`, at right angles, scores 0.5. `ELE name` uses an element's own vector as the query, "more like this one":

```console runnable
$ redis-cli VSIM arts ELE doc:9 WITHSCORES COUNT 3
1) "doc:9"
2) "0.9997977363236714"
3) "doc:25"
4) "0.9231070205569267"
5) "doc:121"
6) "0.8680359572172165"

$ redis-cli HGET doc:25 title
"How to braise fresh pasta for a weeknight dinner"
```

The element itself comes first, at 0.9998 rather than 1: `arts` keeps its vectors as int8, as the last lesson chose, and the rounding moves even an element's score against itself. `COUNT n` sets how many come back, 10 by default. `FP32 blob` queries with packed bytes, the form an application uses with a fresh embedding:

```console runnable
$ redis-cli --raw HGET doc:9 embedding | head -c 1536 > q.bin

$ redis-cli -X BLOB VSIM arts FP32 BLOB COUNT 2 WITHSCORES < q.bin
1) "doc:9"
2) "0.999595650122501"
3) "doc:25"
4) "0.9229359701275826"
```

## Quantization in the scores

The same query on the three sets of the last lesson:

```console runnable
$ for k in arts_f32 arts arts_bin; do echo "$k: $(redis-cli VSIM $k ELE doc:9 WITHSCORES COUNT 3 | tr '\n' ' ')"; done
arts_f32: doc:9 1 doc:25 0.9233081042766571 doc:121 0.8686720728874207 
arts: doc:9 0.9997977363236714 doc:25 0.9231070205569267 doc:121 0.8680359572172165 
arts_bin: doc:9 1 doc:25 0.8177083283662796 doc:121 0.7291666567325592 
```

int8 kept the scores to about three decimal places and the same order. `BIN` kept the order here but squashed the scores, since one bit per number says much less about each vector; on harder data it reorders neighbours too.

## EPSILON, EF and TRUTH

`EPSILON d` drops results whose similarity score is below `1 - d`; with it, `COUNT` is an upper limit, not a promise:

```console runnable
$ redis-cli VSIM compass VALUES 2 1 0 WITHSCORES EPSILON 0.4
1) "east"
2) "0.9999999907449819"
3) "northeast"
4) "0.8535533845424652"
```

With a floor of 0.6, `north` at 0.5 and `west` at 0 were dropped. `EF n` sets how many candidates the graph search keeps, as `EF_RUNTIME` does in the query engine: higher finds true neighbours more reliably and costs time. `TRUTH` skips the graph and scans every element, exact and slow, which makes it the reference for measuring recall:

```console runnable
$ diff <(redis-cli VSIM arts ELE doc:120 COUNT 10) <(redis-cli VSIM arts ELE doc:120 COUNT 10 TRUTH) && echo same
same
```

`NOTHREAD` runs the search in the main thread instead of a background one, which only pays for very fast searches on tiny sets.

```mistakes
- **Reading the score as a distance.** Higher is closer; 1 is identical, 0 opposite.
- **Expecting COUNT results with EPSILON.** EPSILON drops results that are not close enough.
- **Using TRUTH in production.** It scans every element; use it to measure recall.
- **Querying with ELE for an element that is not there.** It is an error.
```

## Practice

```quiz
id: sim-score
question: VSIM WITHSCORES gives 0.5 for an element. What is its angle to the query?
options:
  - The same direction
  - text: A right angle
    correct: true
  - Opposite
  - 45 degrees
explain: 1 is the same direction, 0.5 a right angle, 0 opposite.
```

```quiz
id: sim-truth
question: What does TRUTH do in VSIM?
options:
  - Returns exact scores from a cache
  - text: Scans every element instead of walking the graph
    correct: true
  - Verifies the set's integrity
  - Disables quantization
explain: Exact and slow; use it to measure recall.
```

```task
id: sim-like
title: More like this
goal: |
  Build a vector set `arts` from the embeddings of `doc:1` to `doc:100`, each named by its key. Then write the 5 elements most similar to `doc:6`, most similar first, without scores, as `VSIM` prints them with `--raw`, to `~/lab/like.txt`.
setup: |
  mkdir -p /home/learner/lab
  redis-cli DEL arts >/dev/null
hints:
  - "`for i in $(seq 1 100); do redis-cli --raw HGET doc:$i embedding | head -c 1536 > e.bin; redis-cli -X BLOB VADD arts FP32 BLOB doc:$i < e.bin > /dev/null; done`"
  - "`redis-cli --raw VSIM arts ELE doc:6 COUNT 5 > ~/lab/like.txt`"
checks:
  - name: five elements, doc:6 first
    run: echo "$(wc -l < /home/learner/lab/like.txt | tr -d ' ') $(head -1 /home/learner/lab/like.txt)"
    expect: "5 doc:6"
  - name: they match the exact nearest
    run: test "$(cat /home/learner/lab/like.txt)" = "$(redis-cli --raw VSIM arts ELE doc:6 COUNT 5 TRUTH)" && echo match
    expect: match
solution: |
  for i in $(seq 1 100); do redis-cli --raw HGET doc:$i embedding | head -c 1536 > e.bin; redis-cli -X BLOB VADD arts FP32 BLOB doc:$i < e.bin > /dev/null; done
  redis-cli --raw VSIM arts ELE doc:6 COUNT 5 > ~/lab/like.txt
```
