---
id: t-digest
title: t-digest
summary: "Estimate percentiles of a stream, the p50, p90 and p99 of latencies or prices, in fixed memory with a t-digest: TDIGEST.CREATE with COMPRESSION, TDIGEST.ADD, then TDIGEST.QUANTILE, TDIGEST.CDF, TDIGEST.RANK and TDIGEST.REVRANK, TDIGEST.BYRANK and TDIGEST.BYREVRANK, TDIGEST.MIN, TDIGEST.MAX and TDIGEST.TRIMMED_MEAN; combine with TDIGEST.MERGE, start over with TDIGEST.RESET, and check every answer against exact values from the lab's prices."
minutes: 30
objectives:
  - Explain what a t-digest keeps, and why it is most accurate at the tails
  - Create one with `TDIGEST.CREATE` and `COMPRESSION`, and add values with `TDIGEST.ADD`
  - Read percentiles with `TDIGEST.QUANTILE` and the reverse with `TDIGEST.CDF`
  - Use `TDIGEST.RANK`, `TDIGEST.REVRANK`, `TDIGEST.BYRANK`, `TDIGEST.BYREVRANK`, `TDIGEST.MIN`, `TDIGEST.MAX` and `TDIGEST.TRIMMED_MEAN`
  - Combine digests with `TDIGEST.MERGE`, clear one with `TDIGEST.RESET`, and read `TDIGEST.INFO`
sources:
  - title: "t-digest"
    url: https://redis.io/docs/latest/develop/data-types/probabilistic/t-digest/
  - title: "TDIGEST.QUANTILE"
    url: https://redis.io/docs/latest/commands/tdigest.quantile/
---

## Percentiles in fixed memory

"What is our p99 latency?" needs every latency sorted, or a summary that keeps enough to answer. A **t-digest** keeps a few hundred weighted **centroids**, small clusters of nearby values, with smaller clusters near the extremes and bigger ones in the middle. That makes it most accurate where percentiles are usually asked, at the tails, and lets digests from many servers be merged.

`TDIGEST.CREATE key [COMPRESSION n]` creates one. `COMPRESSION` (100 by default) bounds the number of centroids: higher is more accurate and bigger.

```console runnable
$ redis-cli TDIGEST.CREATE prices COMPRESSION 100
OK

$ seq 1 500 | sed 's/.*/HGET product:& price/' | redis-cli --raw > prices.txt; xargs redis-cli TDIGEST.ADD prices < prices.txt
OK

$ redis-cli TDIGEST.INFO prices
 1) Compression
 2) (integer) 100
 3) Capacity
 4) (integer) 610
 5) Merged nodes
 6) (integer) 0
 7) Unmerged nodes
 8) (integer) 500
 9) Merged weight
10) (integer) 0
11) Unmerged weight
12) (integer) 500
13) Observations
14) (integer) 500
15) Total compressions
16) (integer) 0
17) Memory usage
18) (integer) 9840
```

`TDIGEST.ADD key value...` adds observations. The 500 product prices went into 39 centroids, under 10 KB, and a million prices would take no more.

## Quantiles and the CDF

`TDIGEST.QUANTILE key fraction...` estimates the value below which that fraction of observations falls. `TDIGEST.CDF key value...` goes the other way, the fraction below a value:

```console runnable
$ redis-cli TDIGEST.QUANTILE prices 0.5 0.9 0.99
1) "1182.7568784047687"
2) "2272.7049184149178"
3) "2474.52"

$ sort -n prices.txt | awk '{v[NR] = $1} END {print "exact p50", v[int(NR * 0.5)], "p90", v[int(NR * 0.9)], "p99", v[int(NR * 0.99)]}'
exact p50 1174.52 p90 2266.67 p99 2472.19

$ redis-cli TDIGEST.CDF prices 100 1000 2000
1) "0.03735887044990797"
2) "0.421960001304204"
3) "0.8027564640050245"

$ awk '$1 < 100 {a++} $1 < 1000 {b++} $1 < 2000 {c++} END {print a / NR, b / NR, c / NR}' prices.txt
0.036 0.424 0.804
```

Each estimate is within about 0.5% of the exact value, and the p99 closest of all.

## Ranks

`TDIGEST.RANK key value...` estimates how many observations are below a value, `TDIGEST.REVRANK` how many above. `TDIGEST.BYRANK key rank...` returns the value at a rank, counting from 0 at the smallest, and `TDIGEST.BYREVRANK` from the largest:

```console runnable
$ redis-cli TDIGEST.RANK prices 100 1000
1) (integer) 19
2) (integer) 211

$ redis-cli TDIGEST.REVRANK prices 2000
1) (integer) 99

$ redis-cli TDIGEST.BYRANK prices 0 250 499 500
1) "12.93"
2) "1182.7568784047687"
3) "2498.47"
4) "inf"

$ redis-cli TDIGEST.BYREVRANK prices 0 1
1) "2498.47"
2) "2491.43"
```

A rank past the end returns `inf`. `TDIGEST.MIN` and `TDIGEST.MAX` are exact, since the digest keeps the extremes:

```console runnable
$ echo "$(redis-cli TDIGEST.MIN prices) $(redis-cli TDIGEST.MAX prices)"
12.93 2498.47
```

## Trimmed mean

`TDIGEST.TRIMMED_MEAN key low high` averages the observations between two quantiles, ignoring outliers at both ends:

```console runnable
$ redis-cli TDIGEST.TRIMMED_MEAN prices 0.1 0.9
"1241.5231058823529"

$ sort -n prices.txt | awk '{v[NR] = $1} END {for (i = 51; i <= 450; i++) s += v[i]; print s / 400}'
1241.34
```

## Merging and resetting

`TDIGEST.MERGE destination numkeys source... [COMPRESSION n] [OVERRIDE]` combines digests, for percentiles across servers or hours. `OVERRIDE` replaces the destination instead of merging into it. `TDIGEST.RESET` empties a digest:

```console runnable
$ redis-cli TDIGEST.CREATE luxury
OK

$ redis-cli TDIGEST.ADD luxury 5000 6000
OK

$ redis-cli TDIGEST.MERGE all 2 prices luxury
OK

$ redis-cli TDIGEST.MAX all
"6000"

$ redis-cli TDIGEST.RESET luxury
OK

$ redis-cli TDIGEST.MAX luxury
"nan"
```

```mistakes
- **Averaging percentiles from several servers.** The mean of p99s is not the p99; merge the digests.
- **Expecting exact percentiles.** They are estimates; MIN and MAX are exact.
- **Lowering COMPRESSION to save memory without measuring.** It costs accuracy, most in the middle.
- **Reading BYRANK past the last rank.** It returns inf.
```

## Practice

```quiz
id: td-merge
question: Each of 4 servers keeps a t-digest of latencies. How do you get the overall p99?
options:
  - Average the four p99s
  - Take the largest p99
  - text: Merge the digests and ask the merged one
    correct: true
  - Add the four p99s
explain: Percentiles do not average.
```

```quiz
id: td-cdf
question: What does TDIGEST.CDF key 1000 return?
options:
  - The value at the 1000th rank
  - text: The estimated fraction of observations below 1000
    correct: true
  - The 1000th percentile
  - The count above 1000
explain: QUANTILE is its inverse.
```

```task
id: td-ratings
title: Rating percentiles
goal: |
  Create a t-digest `ratings` and add the `rating` of every product, `product:1` to `product:500`. Then write its p25, p50 and p75, as `TDIGEST.QUANTILE` prints them with `--raw`, to `~/lab/ratings.txt`.
setup: |
  mkdir -p /home/learner/lab
  redis-cli DEL ratings >/dev/null
hints:
  - "`seq 1 500 | sed 's/.*/HGET product:& rating/' | redis-cli --raw | xargs redis-cli TDIGEST.ADD ratings`"
checks:
  - name: 500 observations
    run: redis-cli TDIGEST.INFO ratings | grep -A1 -x Observations | tail -1
    expect: "500"
  - name: three rising quantiles
    run: 'awk ''NR > 1 && $1 < p {bad = 1} {p = $1; n++} END {print (n == 3 && !bad) ? "ok" : "bad"}'' /home/learner/lab/ratings.txt'
    expect: ok
  - name: the median is near the exact one
    run: 'm=$(seq 1 500 | sed ''s/.*/HGET product:& rating/'' | redis-cli --raw | sort -n | sed -n 250p); awk -v m=$m ''NR == 2 {d = $1 - m; if (d < 0) d = -d; print (d <= 0.2) ? "near" : $1 " vs " m}'' /home/learner/lab/ratings.txt'
    expect: near
solution: |
  redis-cli TDIGEST.CREATE ratings
  seq 1 500 | sed 's/.*/HGET product:& rating/' | redis-cli --raw | xargs redis-cli TDIGEST.ADD ratings
  redis-cli --raw TDIGEST.QUANTILE ratings 0.25 0.5 0.75 > ~/lab/ratings.txt
```
