---
id: count-min-sketch
title: Count-Min Sketch
summary: "Estimate how often each item appears in a stream, in fixed memory, with a Count-Min Sketch: sized by error and probability with CMS.INITBYPROB or by width and depth with CMS.INITBYDIM, counted with CMS.INCRBY, read with CMS.QUERY and CMS.INFO, and combined with CMS.MERGE. Estimates never undercount; measure how much they overcount against exact counts of the lab's title words."
minutes: 30
objectives:
  - Explain how a Count-Min Sketch counts, and why it can only overcount
  - Size a sketch with `CMS.INITBYPROB` or `CMS.INITBYDIM`
  - Count with `CMS.INCRBY` and estimate with `CMS.QUERY`
  - Measure overcounting against exact counts, on a wide and a narrow sketch
  - Merge sketches with `CMS.MERGE` and `WEIGHTS`, and read `CMS.INFO`
sources:
  - title: "Count-min sketch"
    url: https://redis.io/docs/latest/develop/data-types/probabilistic/count-min-sketch/
  - title: "CMS.INITBYPROB"
    url: https://redis.io/docs/latest/commands/cms.initbyprob/
---

## Counting without storing items

How many times has each search term been typed today? A hash of counters ([[hashes]]) answers exactly, with one field per distinct term, which grows without limit. A **Count-Min Sketch** is a fixed grid of counters, `depth` rows of `width` columns. Each row has its own hash function; adding an item increments one counter per row; estimating an item reads its counter in every row and takes the **minimum**. Other items that hash to the same counters only add to them, so an estimate is never below the true count, and taking the minimum over several rows keeps the excess small.

## Sizing

`CMS.INITBYPROB key error probability` sizes the grid so that an estimate exceeds the true count by more than `error` times the total of all counts with at most `probability`. `CMS.INITBYDIM key width depth` sets the grid directly:

```console runnable
$ redis-cli CMS.INITBYPROB words 0.001 0.01
OK

$ redis-cli CMS.INFO words
1) width
2) (integer) 2000
3) depth
4) (integer) 7
5) count
6) (integer) 0

$ redis-cli CMS.INITBYDIM tiny 20 2
OK
```

A 0.1% error gives 2,000 columns, and a 1% probability 7 rows: 14,000 counters, whatever the stream.

## Counting the lab's title words

The 2,000 article titles hold 16,556 words. `redis-cli` reads commands from standard input, so one pipe fetches every title:

```console runnable
$ seq 1 2000 | sed 's/.*/HGET doc:& title/' | redis-cli --raw | tr ' ' '\n' | tr 'A-Z' 'a-z' > words.txt; wc -l < words.txt
16556

$ sort words.txt | uniq -c | awk '{print $2, $1}' > counts.txt; wc -l < counts.txt
156
```

`counts.txt` holds the exact count of each of the 156 distinct words. `CMS.INCRBY key item increment [item increment ...]` adds counts, here every word's total at once:

```console runnable
$ xargs -n 400 redis-cli CMS.INCRBY words < counts.txt > /dev/null; xargs -n 400 redis-cli CMS.INCRBY tiny < counts.txt > /dev/null

$ redis-cli CMS.QUERY words pasta chicken piano nosuch
1) (integer) 47
2) (integer) 60
3) (integer) 40
4) (integer) 0

$ redis-cli CMS.QUERY tiny pasta chicken piano nosuch
1) (integer) 537
2) (integer) 436
3) (integer) 1042
4) (integer) 302

$ grep -E '^(pasta|chicken|piano) ' counts.txt
chicken 60
pasta 47
piano 40
```

The wide sketch is exact here: 156 words in 2,000 columns rarely share a counter. The tiny one, 20 columns for 156 words, overcounts badly. Over every word:

```console runnable
$ for k in words tiny; do cut -d' ' -f1 counts.txt | xargs -n 300 redis-cli CMS.QUERY $k | paste -d' ' counts.txt - | awk -v k=$k '{d = $3 - $2; if (d < 0) under++; if (d > max) max = d; sum += d} END {print k, "max over", max + 0, "mean over", sum / NR, "under", under + 0}'; done
words max over 0 mean over 0 under 0
tiny max over 2351 mean over 463.128 under 0
```

No estimate was ever under the true count. Size the sketch from the stream's total, not its distinct items: the error bound is a fraction of the total count.

## CMS.MERGE

`CMS.MERGE destination numkeys source... [WEIGHTS weight...]` adds sketches of the same size into an existing destination, optionally weighted, to combine counts kept per server or per hour:

```console runnable
$ redis-cli CMS.INITBYDIM extra 2000 7
OK

$ redis-cli CMS.INCRBY extra pasta 10
1) (integer) 10

$ redis-cli CMS.INITBYDIM total 2000 7
OK

$ redis-cli CMS.MERGE total 2 words extra WEIGHTS 1 2
OK

$ redis-cli CMS.QUERY total pasta
1) (integer) 67
```

47 from the titles plus twice 10. `CMS.INFO`'s `count` is the total of all increments.

```mistakes
- **Reading estimates as exact.** They can be higher than the truth, never lower.
- **Sizing for distinct items.** The error is relative to the total count; size for the stream.
- **Merging sketches of different sizes.** Width and depth must match.
- **Expecting to list the counted items.** A sketch stores counters, not items; pair it with Top-K.
```

## Practice

```quiz
id: cms-direction
question: A Count-Min Sketch estimates 120 for an item. What do you know?
options:
  - The true count is 120
  - text: The true count is at most 120
    correct: true
  - The true count is at least 120
  - Nothing
explain: Collisions only add.
```

```quiz
id: cms-width
question: Estimates overcount too much. What do you change?
options:
  - Lower the depth
  - text: Increase the width (or lower the error in CMS.INITBYPROB)
    correct: true
  - Use WEIGHTS
  - Merge it with itself
explain: More columns mean fewer collisions.
```

```task
id: cms-topics
title: Count topics
goal: |
  Create a Count-Min Sketch `topics` with a width of 100 and a depth of 4, and count the `topic` of every article, `doc:1` to `doc:2000`. Then write the estimate for `music`, as `CMS.QUERY` prints it with `--raw`, to `~/lab/music.txt`.
setup: |
  mkdir -p /home/learner/lab
  redis-cli DEL topics >/dev/null
hints:
  - "`seq 1 2000 | sed 's/.*/HGET doc:& topic/' | redis-cli --raw | sort | uniq -c | awk '{print $2, $1}' | xargs redis-cli CMS.INCRBY topics`"
checks:
  - name: the sketch is 100 by 4 and counted 2000
    run: redis-cli CMS.INFO topics | sed -n '2p;4p;6p' | tr '\n' ' '
    expect: "100 4 2000 "
  - name: the estimate is at least the true 250
    run: n=$(cat /home/learner/lab/music.txt); [ "$n" -ge 250 ] && echo ok || echo "$n"
    expect: ok
solution: |
  redis-cli CMS.INITBYDIM topics 100 4
  seq 1 2000 | sed 's/.*/HGET doc:& topic/' | redis-cli --raw | sort | uniq -c | awk '{print $2, $1}' | xargs redis-cli CMS.INCRBY topics
  redis-cli --raw CMS.QUERY topics music > ~/lab/music.txt
```
