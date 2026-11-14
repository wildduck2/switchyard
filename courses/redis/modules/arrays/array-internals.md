---
id: array-internals
title: How arrays are stored
summary: "An array is a sliced-array: a directory of fixed-size slices, each stored densely or sparsely depending on how full it is. Read the layout with ARINFO and ARINFO FULL, see what array-slice-size and the sparse thresholds control, and measure a sparse array's memory."
minutes: 25
objectives:
  - Name the `sliced-array` encoding and its slices and directory
  - Read `ARINFO` and `ARINFO FULL`
  - Explain dense and sparse slices, and the settings that choose between them
  - Measure a sparse array against a dense one
sources:
  - title: "ARINFO"
    url: https://redis.io/docs/latest/commands/arinfo/
  - title: "Redis arrays"
    url: https://redis.io/docs/latest/develop/data-types/arrays/
---

## Slices

An array is split into **slices** of `array-slice-size` positions, 4096 by default. A **directory** points at the slices that exist, so a range with no values has no slice at all, and an index lookup is two steps: the directory entry, then the position in the slice.

```console runnable
$ redis-cli ARSET a 0 x y z
(integer) 3

$ redis-cli OBJECT ENCODING a
"sliced-array"

$ redis-cli ARINFO a
 1) "count"
 2) (integer) 3
 3) "len"
 4) (integer) 3
 5) "next-insert-index"
 6) (integer) 0
 7) "slices"
 8) (integer) 1
 9) "directory-size"
10) (integer) 1
11) "super-dir-entries"
12) (integer) 0
13) "slice-size"
14) (integer) 4096

$ redis-cli CONFIG GET 'array-*'
1) "array-sparse-kmin"
2) "5"
3) "array-sparse-kmax"
4) "10"
5) "array-slice-size"
6) "4096"
```

`ARINFO` reports the count of values, the length, the insertion cursor (`next-insert-index`), the number of slices and the directory's size. The encoding is `sliced-array`.

## Dense and sparse slices

A slice with many values is stored **dense**, as an array of positions. One with few values is stored **sparse**, as index-value pairs, so an array with values at 0 and 10,000,000 does not pay for the gap. `array-sparse-kmin` and `array-sparse-kmax` set when a slice switches between the two forms. `ARINFO FULL` counts each kind:

```console runnable
$ for i in $(seq 0 4095); do echo "ARSET full $i v"; done | redis-cli --pipe > /dev/null

$ redis-cli ARSET sparse 0 v
(integer) 1

$ redis-cli ARSET sparse 9999999 v
(integer) 1

$ redis-cli ARINFO full FULL
 1) "count"
 2) (integer) 4096
 3) "len"
 4) (integer) 4096
 5) "next-insert-index"
 6) (integer) 0
 7) "slices"
 8) (integer) 1
 9) "directory-size"
10) (integer) 1
11) "super-dir-entries"
12) (integer) 0
13) "slice-size"
14) (integer) 4096
15) "dense-slices"
16) (integer) 1
17) "sparse-slices"
18) (integer) 0
19) "avg-dense-size"
20) "4096"
21) "avg-dense-fill"
22) "1"
23) "avg-sparse-size"
24) "0"

$ redis-cli ARINFO sparse FULL
 1) "count"
 2) (integer) 2
 3) "len"
 4) (integer) 10000000
 5) "next-insert-index"
 6) (integer) 0
 7) "slices"
 8) (integer) 2
 9) "directory-size"
10) (integer) 4
11) "super-dir-entries"
12) (integer) 2
13) "slice-size"
14) (integer) 4096
15) "dense-slices"
16) (integer) 0
17) "sparse-slices"
18) (integer) 2
19) "avg-dense-size"
20) "0"
21) "avg-dense-fill"
22) "0"
23) "avg-sparse-size"
24) "4"

$ redis-cli MEMORY USAGE full
(integer) 41071

$ redis-cli MEMORY USAGE sparse
(integer) 33129
```

`full` is one dense slice of 4096 values, about 41 KB. `sparse` has a length of ten million but only two slices, both sparse, and takes about 33 KB: no cost for its ten million empty positions, but a directory spanning that far has a fixed cost of its own, its `super-dir-entries`. A handful of values near index 0 would cost a few hundred bytes. `ARINFO` is O(1), and `ARINFO FULL` walks the slices, O(N) in their number.

```mistakes
- **Assuming a long array costs memory for its length.** Only slices with values exist, and sparse ones store only their values; only the directory grows with the highest index.
- **Running ARINFO FULL on a huge array in a hot path.** It walks every slice.
- **Tuning array-slice-size without measuring.** The default suits most data; changing it changes every array.
```

## Practice

```quiz
id: ai-sparse
question: An array has values only at 0 and 10,000,000. Roughly what does it cost?
options:
  - 10 million positions of memory
  - text: Tens of kilobytes, for two sparse slices and the directory that spans them
    correct: true
  - 4 KB
  - It cannot be stored
explain: Empty ranges have no slices; the directory reaching index 10,000,000 has a fixed cost.
```

```task
id: ai-info
title: Read the layout
goal: |
  Write the number of slices `ARINFO` reports for the array `layout` to `~/lab/slices.txt`, as a bare number.
setup: |
  mkdir -p /home/learner/lab
  redis-cli DEL layout >/dev/null
  redis-cli ARMSET layout 0 a 5000 b 9000 c >/dev/null
hints:
  - "`redis-cli --raw ARINFO layout` prints field names and values on alternate lines; `grep -A1 -x slices | tail -1`."
checks:
  - name: slices.txt says 3
    run: cat /home/learner/lab/slices.txt
    expect: "3"
solution: |
  redis-cli --raw ARINFO layout | grep -A1 -x slices | tail -1 > ~/lab/slices.txt
```
