---
id: accuracy-and-representation
title: Accuracy and how it is stored
summary: "Inside a HyperLogLog: 16,384 registers, a sparse form for small counts and a dense 12 KB form for large ones, switched at hll-sparse-max-bytes. Measure the error yourself over many counts, inspect a sketch with PFDEBUG, and know PFSELFTEST is a test of the server."
minutes: 30
objectives:
  - Explain registers and why the error is about 0.81%
  - Tell the sparse and dense representations apart, and watch the switch
  - Read `hll-sparse-max-bytes` and what raising it trades
  - Measure the estimate's error against exact counts
  - Inspect a sketch with `PFDEBUG`, and say what `PFSELFTEST` is for
sources:
  - title: "HyperLogLog"
    url: https://redis.io/docs/latest/develop/data-types/probabilistic/hyperloglogs/
  - title: "PFDEBUG"
    url: https://redis.io/docs/latest/commands/pfdebug/
  - title: "PFSELFTEST"
    url: https://redis.io/docs/latest/commands/pfselftest/
---

## Registers

A HyperLogLog hashes each item to 64 bits. The first 14 bits choose one of 2^14 = 16,384 **registers**; the rest are scanned for the run of leading zeros, and the register keeps the longest run it has seen. A long run of zeros is rare, so its length says roughly how many distinct hashes went into that register. The estimate combines all 16,384 registers, and with that many, the standard error is 1.04 / sqrt(16384), about 0.81%. Each register is 6 bits, so the full sketch is 16,384 × 6 bits = 12 KB, plus a small header.

## Sparse and dense

Most registers are empty while a count is small, so Redis starts with a **sparse** form that stores runs of empty registers compactly, and switches to the **dense** 12 KB array when the sparse form passes `hll-sparse-max-bytes`:

```console runnable
$ redis-cli PFADD small a b c
(integer) 1

$ redis-cli PFDEBUG ENCODING small
sparse

$ redis-cli STRLEN small
(integer) 27

$ for i in $(seq 1 3000); do echo "PFADD small e$i"; done | redis-cli --pipe > /dev/null

$ redis-cli PFDEBUG ENCODING small
dense

$ redis-cli STRLEN small
(integer) 12304

$ redis-cli CONFIG GET hll-sparse-max-bytes
1) "hll-sparse-max-bytes"
2) "3000"
```

Three items took 27 bytes; three thousand switched it to dense, 12,304 bytes. The switch goes one way. Raising `hll-sparse-max-bytes` keeps sketches sparse longer and smaller, at the cost of slower adds, because the sparse form has to be rewritten on many changes; the default 3000 suits most uses, and values over 16000 make no sense since the dense form is smaller.

`PFDEBUG` is the debugging command for all this: `ENCODING` names the form, `GETREG` lists the registers, `DECODE` shows the sparse opcodes and `TODENSE` forces the switch. The docs mark it internal; it exists so tests and curious engineers can look inside.

## Measuring the error

The 0.81% is a standard error: most estimates fall within about 1% of the truth, some further. Measure it on counts you know:

```console runnable
$ for n in 1000 10000 50000; do redis-cli DEL e > /dev/null; for i in $(seq 1 $n); do echo "PFADD e x$i"; done | redis-cli --pipe > /dev/null; c=$(redis-cli PFCOUNT e | grep -o '[0-9]*'); awk -v n=$n -v c=$c 'BEGIN { printf "%d -> %d (%+.2f%%)\n", n, c, (c - n) * 100 / n }'; done
1000 -> 1001 (+0.10%)
10000 -> 10068 (+0.68%)
50000 -> 49911 (-0.18%)
```

Each estimate lands within a percent or so of the true count, above or below. Checks that test a HyperLogLog therefore assert a bound, never an exact number past small counts.

## PFSELFTEST

`PFSELFTEST` runs the server's own HyperLogLog test suite: it builds sketches, checks the registers and the error, and answers `OK`. It takes a few hundred milliseconds of the server's one thread, so it is for checking a build, not for production:

```console runnable
$ rlab server 6405
server 6405

$ redis-cli -p 6405 PFSELFTEST
OK
```

## What it stores is a string

A HyperLogLog is a string with a header that starts `HYLL`, which is why `TYPE` says `string`. `GET` returns the raw sketch, and `SET` with a valid sketch restores one, which is how sketches are copied between servers. Writing other bytes into it makes the PF commands refuse the key:

```console runnable
$ redis-cli GETRANGE small 0 3
"HYLL"

$ redis-cli SET notahll hello
OK

$ redis-cli PFCOUNT notahll
(error) WRONGTYPE Key is not a valid HyperLogLog string value.
```

```mistakes
- **Asserting an exact PFCOUNT for large counts.** The estimate is within about 1%; check a bound.
- **Raising hll-sparse-max-bytes past 16000.** The dense form is smaller than that.
- **Running PFSELFTEST on a busy production server.** It blocks for hundreds of milliseconds.
- **Writing to a HyperLogLog key with SET.** Unless it is a valid sketch, the PF commands refuse it.
```

## Practice

```quiz
id: acc-dense
question: How big is a dense HyperLogLog?
options:
  - '1 KB'
  - text: 'About 12 KB'
    correct: true
  - '64 KB'
  - 'It grows with the count'
explain: 16,384 registers of 6 bits.
```

```quiz
id: acc-check
question: A test adds 50,000 distinct items to a HyperLogLog. What should it assert?
options:
  - PFCOUNT equals 50,000
  - text: PFCOUNT is within a small percentage of 50,000
    correct: true
  - PFCOUNT is above 50,000
  - Nothing can be asserted
explain: The estimate has a standard error of 0.81%.
```

```task
id: acc-bound
title: Within one percent
goal: |
  Add the 20,000 distinct items `i1` to `i20000` to the HyperLogLog `acc:test` in one `redis-cli --pipe` run, and write its estimate to `~/lab/estimate.txt`.
setup: |
  mkdir -p /home/learner/lab
  redis-cli DEL acc:test >/dev/null
hints:
  - "`for i in $(seq 1 20000); do echo \"PFADD acc:test i$i\"; done | redis-cli --pipe`"
checks:
  - name: the estimate is within 2% of 20000
    run: |
      c=$(cat /home/learner/lab/estimate.txt); [ "$c" -ge 19600 ] && [ "$c" -le 20400 ] && echo close || echo "estimate is $c"
    expect: close
  - name: the sketch is dense
    run: redis-cli --raw PFDEBUG ENCODING acc:test
    expect: dense
solution: |
  for i in $(seq 1 20000); do echo "PFADD acc:test i$i"; done | redis-cli --pipe
  redis-cli --raw PFCOUNT acc:test > ~/lab/estimate.txt
```
