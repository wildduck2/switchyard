---
id: memory-hierarchy
title: The memory hierarchy
summary: "Why the order you touch memory matters more than the instructions you run, shown by a cache simulator that counts the misses for the same loop walked two ways."
minutes: 18
objectives:
  - Explain a cache line and why sequential access is cheap and strided access is not
  - Read a cachegrind report for instruction counts and D1 read misses
  - Fix a loop that walks a table against its layout and prove it with a miss count
sources:
  - title: "What Every Programmer Should Know About Memory, Ulrich Drepper"
    url: https://people.freebsd.org/~lstewart/articles/cpumemory.pdf
  - title: "Valgrind manual: Cachegrind, a high-precision tracing profiler"
    url: https://valgrind.org/docs/manual/cg-manual.html
  - title: "Modern C, 3rd edition: performance and the optimizer"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
resources:
  - title: "cg_annotate: reading cachegrind output"
    url: https://valgrind.org/docs/manual/cg-manual.html#cg-manual.annotate
    kind: reference
    note: What each event column means and how the per-function report is built.
  - title: "Latency numbers every programmer should know"
    url: https://gist.github.com/jboner/2841832
    kind: article
    note: The orders of magnitude between a register, a cache and main memory.
---

The last few modules taught you to read what the compiler emits. This
module is about making that output fast, and it starts with the surprising fact that
for most programs the number of instructions is not the bottleneck. The bottleneck is
waiting for memory. A modern core can retire several instructions per clock cycle, but
a load that has to go all the way to main memory costs on the order of a few hundred
cycles. A loop that does the same work in a different memory order can be several times
slower without executing a single extra instruction. This lesson shows why, and gives
you a tool that counts it exactly.

A note on numbers before we start: this module never grades speed. Wall time on a shared
machine is noise. Everything is measured by counting events in a simulator, which gives
the same answer every run. The totals printed in this module come from an Arm host. An
x86-64 host runs different instructions, so it prints different totals, but the same
effects show up, and the graders compare ratios against baselines, never raw totals.

## Memory is a hierarchy

A CPU does not read main memory a byte at a time. Between the registers and main memory
sit small, fast stores called *caches*, each holding recently used data so the next
access can skip the trip:

```text
 registers      a few hundred bytes      ~ 1 cycle
    |
 L1 cache       32-48 KiB per core       ~ 4 cycles
    |
 L2 cache       256 KiB - 2 MiB          ~ 12-15 cycles
    |
 L3 cache       several MiB, shared      ~ 40 cycles
    |
 main memory    gigabytes                ~ 200+ cycles
```

The sizes and cycle counts are typical orders of magnitude, not promises. They vary by
chip, and the point is the ratio. Each level is roughly a few times bigger and several
times slower than the one above it. A program is fast when most of its loads are answered
by the top rows.

The unit of transfer between levels is the *cache line*, a 64-byte aligned block. When
you read one `int`, the hardware fetches the whole 64-byte line containing it, so the
next 15 `int`s beside it are already in L1. A load that finds its line in the cache is a
*hit*, and one that does not is a *miss* and has to ask the next level down.

Two habits of real programs make this work. With *spatial locality*, after touching an
address you are likely to touch its neighbours, so fetching a whole line pays off. With
*temporal locality*, an address touched now is likely to be touched again soon, so
keeping it in the cache pays off. Code that has neither, such as hopping across memory
in large strides, defeats the cache, and every access becomes a miss.

## Seeing it, two ways to sum a table

C stores a two-dimensional array in *row-major order*. `grid[r][c]` and `grid[r][c+1]`
are adjacent, and the last cell of row 0 is followed by the first cell of row 1. A 512 by
512 table of `int` is one megabyte, far bigger than L1. `grid.c` has two functions that
sum the same table. One walks along the rows, and the other walks down the columns.

```c
#include <stdio.h>
#include <string.h>

#define N 512

static int grid[N][N];

__attribute__((noinline)) long sum_rows(void) {
    long total = 0;
    for (int r = 0; r < N; r++)
        for (int c = 0; c < N; c++)
            total += grid[r][c];
    return total;
}

__attribute__((noinline)) long sum_cols(void) {
    long total = 0;
    for (int c = 0; c < N; c++)
        for (int r = 0; r < N; r++)
            total += grid[r][c];
    return total;
}

int main(int argc, char **argv) {
    memset(grid, 1, sizeof grid);
    long total = (argc > 1 && strcmp(argv[1], "cols") == 0) ? sum_cols() : sum_rows();
    printf("%ld\n", total);
    return 0;
}
```

The `__attribute__((noinline))` is a GCC and Clang extension that keeps each function as a
real function, so the profiler can report them separately. The two loops add the same
262,144 numbers and give the same answer:

```console
$ gcc -std=c23 -O2 -g grid.c -o grid
$ ./grid rows
4415293751296
$ ./grid cols
4415293751296
```

Now count what each one does to the cache. **Cachegrind** is a Valgrind tool that runs
your program on a simulated CPU and counts every instruction and every cache event.
`--cache-sim=yes` turns the cache model on, and `--I1`, `--D1` and `--LL` pin the simulated
caches, 32 KiB for each first-level cache and 8 MiB for the last level, so the cache model
is the same on every machine. Pinning all three also stops valgrind warning that it cannot
detect the host's caches, which it does on an Arm host. `-q` keeps valgrind's own banner
and summary quiet, so the run prints only the program's output, and `cg_annotate` reads
the counts back from the output file. `grep` keeps the column headings and the lines for
`sum_`. The report lists each function twice, once indented under its file and once,
after a `>`, with its file named:

```console
$ valgrind -q --tool=cachegrind --cache-sim=yes --I1=32768,8,64 --D1=32768,8,64 --LL=8388608,16,64 --cachegrind-out-file=cg.rows.out ./grid rows
4415293751296
$ cg_annotate --show=Ir,Dr,D1mr --no-show-percs cg.rows.out | grep -E 'file:function|  sum_'
  Ir_____ Dr____ D1mr__  file:function
  332,806 65,536 16,385    sum_rows
> 332,806 65,536 16,385  sum_rows:/home/learner/memory-hierarchy/grid.c
```

And the column walk:

```console
$ valgrind -q --tool=cachegrind --cache-sim=yes --I1=32768,8,64 --D1=32768,8,64 --LL=8388608,16,64 --cachegrind-out-file=cg.cols.out ./grid cols
4415293751296
$ cg_annotate --show=Ir,Dr,D1mr --no-show-percs cg.cols.out | grep -E 'file:function|  sum_'
  Ir_____ Dr____ D1mr__  file:function
  393,867 65,536 65,536    sum_cols
> 393,867 65,536 65,536  sum_cols:/home/learner/memory-hierarchy/grid.c
```

Read the three columns. *Ir* is instructions executed, *Dr* is data reads, and
*D1mr* is data reads that missed the L1 data cache. The column walk runs about a fifth
more instructions, and the number of reads is identical. The misses are not.
`sum_rows` misses 16,385 times and `sum_cols` misses 65,536 times, four times as many, on
the same work.

In the row walk, each 64-byte line holds sixteen consecutive `int`s, so one miss brings in
the next fifteen for free. The compiler also read four `int`s per load, which is why the
read count is 65,536 and not 262,144. It did the same in the column walk, working down
four neighbouring columns at once, but there consecutive loads are 2,048 bytes apart, a
whole row. Each one lands on a different line, and by the time the loop comes back for
the next four columns, the line has been pushed out of the cache. Every read misses.

```text
row walk:   [c0 c1 c2 ... c15][c16 ... c31] ...   one line, then the next
col walk:   grid[0][0]  ......  grid[1][0]  ......  grid[2][0]
            |<-- 2048 bytes -->|<-- 2048 bytes -->|   a new line every step
```

The fix costs nothing: make the inner loop the one that moves through adjacent memory. In
C that is the last index. When you write a nested loop over an array, the innermost loop
should vary the rightmost subscript.

## What you can and cannot trust the counts for

Instruction counts and miss counts are the course's currency because they are
deterministic. They are a model, not a stopwatch. Cachegrind simulates a simple cache and
does not model the hardware prefetcher, which notices a sequential stream and loads ahead
of you, or the cost of a miss that overlaps with other work. A real machine therefore
shows a smaller gap than the model for patterns the prefetcher can follow and a larger one
for patterns it cannot. The direction and the rough size of the effect are reliable. Use
the counts to choose between two versions, and do not quote them as seconds.

```quiz
id: why-rows-win
question: Two loops read every element of the same 512 by 512 int table, one along rows and one down columns, and execute a similar number of instructions. Why does the column loop miss the L1 cache far more?
options:
  - text: Consecutive column reads are a full row apart, so each lands on a different cache line that is evicted before its neighbours are used.
    correct: true
    why: Row-major storage puts a row's elements side by side. Reading down a column touches one new line per step.
  - text: The column loop executes more instructions per element.
    why: The column walk runs about a fifth more instructions, which cannot explain four times the misses. The difference is where the reads land.
  - text: Column reads are stored in a different part of memory.
    why: It is the same array, and only the order of access changed.
  - text: C stores two-dimensional arrays in column-major order.
    why: C is row-major. In a column-major language the opposite loop would be the fast one.
explain: A cache line holds sixteen adjacent ints. Walking along a row uses all sixteen from each fetch, while walking down a column uses only a few and moves on, so nearly every read misses.
```

```quiz
id: cold-misses
question: "A function sums an `int a[1024]` once, front to back, starting with a cold cache and 64-byte lines. About how many D1 read misses does the simulator report for the array?"
options:
  - text: "About 64, because the array is 4096 bytes, which is 64 lines, and each line misses once."
    correct: true
    why: 1024 ints of 4 bytes is 4096 bytes, or 64 lines. The first read of each line misses and the other fifteen hit.
  - text: "1024, because every read misses."
    why: That would be true for a stride of a whole line or more. Sequential reads share each line.
  - text: "1, because the whole array arrives in one fetch."
    why: A fetch brings in one 64-byte line.
  - text: "0, because the compiler removes the reads."
    why: A cold cache must load every line the program touches at least once.
explain: "Misses on a sequential first pass equal the number of lines touched, 4096 / 64 = 64. After that, every other read in a line is a hit."
```

## Make a loop cache-friendly

The task folder starts with a stub. `ref/grid.c` holds the shipped baseline, which walks
the table column by column and is the slow version you just measured. Your job is to write `grid_sum` so it reads the same
`n` by `n` table in row order, and prove it with the simulator.

```task
id: row-order
title: Walk the table along its rows
goal: |
  In `~/lab/performance/grid`, `grid.c` stubs `grid_sum` to return `0`. The table is
  `n * n` ints in one flat array, row-major, so element `(r, c)` is `g[r * n + c]`.

  Write `grid_sum` so it returns the sum of every cell, with the inner loop moving
  through adjacent memory. `ref/` holds the baseline that walks column by column. The
  second check builds both, runs them under cachegrind's cache model, and requires your
  version to take less than a quarter of the baseline's D1 read misses.

  Run `cy-count .` to see your instruction total, and try the cachegrind commands from
  the lesson on `./prog` and `ref/prog`.
hints:
  - "Two nested loops, `r` outside and `c` inside, adding `g[r * n + c]`."
  - "If the outer loop is over columns, the inner loop strides by `n` ints every step."
  - "`cy-count .` builds `./prog`, then `valgrind --tool=cachegrind --cache-sim=yes --cachegrind-out-file=/dev/null ./prog` prints the miss totals."
folder: /home/learner/lab/performance/grid
setup: |
  d=/home/learner/lab/performance/grid
  mkdir -p $d/ref
  [ -f $d/grid.h ] || cat > $d/grid.h <<'C'
  #ifndef GRID_H
  #define GRID_H

  /* The sum of an n by n table of ints stored row by row. */
  long grid_sum(const int *g, int n);

  #endif
  C
  [ -f $d/grid.c ] || cat > $d/grid.c <<'C'
  #include "grid.h"

  long grid_sum(const int *g, int n) {
      (void)g;
      (void)n;
      return 0;
  }
  C
  [ -f $d/main.c ] || cat > $d/main.c <<'C'
  #include <stdio.h>
  #include "grid.h"

  #define N 512

  static int cells[N * N];

  int main(void) {
      for (int i = 0; i < N * N; i++)
          cells[i] = i % 7;
      printf("%ld\n", grid_sum(cells, N));
      return 0;
  }
  C
  [ -f $d/ref/grid.h ] || cp $d/grid.h $d/ref/grid.h
  [ -f $d/ref/main.c ] || cp $d/main.c $d/ref/main.c
  [ -f $d/ref/grid.c ] || cat > $d/ref/grid.c <<'C'
  #include "grid.h"

  long grid_sum(const int *g, int n) {
      long total = 0;
      for (int c = 0; c < n; c++)
          for (int r = 0; r < n; r++)
              total += g[r * n + c];
      return total;
  }
  C
checks:
  - name: the sum is right
    run: |
      cy-test /home/learner/lab/performance/grid <<'C'
      #include <cy/assert.h>
      #include "grid.h"
      CY_TEST(three) { int g[9] = {1, 2, 3, 4, 5, 6, 7, 8, 9}; CY_ASSERT_EQ(grid_sum(g, 3), 45); }
      CY_TEST(one) { int g[1] = {7}; CY_ASSERT_EQ(grid_sum(g, 1), 7); }
      C
    expect: ok
  - name: it reads in row order
    run: |
      @include shared/cg.sh
      d=/home/learner/lab/performance/grid
      out=$(cy-run $d)
      [ "$out" = "786429" ] || { echo "wrong sum: $out"; exit 0; }
      cy-count $d >/dev/null
      gcc -std=c23 -O2 -g $d/ref/grid.c $d/ref/main.c -o $d/ref/prog
      a=$(d1mr $d/prog)
      b=$(d1mr $d/ref/prog)
      [ -n "$a" ] && [ $((a * 4)) -lt "$b" ] && echo ok || echo "D1 read misses: $a, baseline: $b"
    expect: ok
solution: |
  cd /home/learner/lab/performance/grid
  cat > grid.c <<'C'
  #include "grid.h"

  long grid_sum(const int *g, int n) {
      long total = 0;
      for (int r = 0; r < n; r++)
          for (int c = 0; c < n; c++)
              total += g[r * n + c];
      return total;
  }
  C
  cy-count .
```

````mistakes
Three mistakes make a measurement lie.

Forgetting `--cache-sim=yes`. Cachegrind counts instructions by default and only models
the cache when asked, so the miss lines you came for are absent:

```console
$ valgrind --tool=cachegrind --cachegrind-out-file=/dev/null ./grid cols
==109280== Cachegrind, a high-precision tracing profiler
==109280== Copyright (C) 2002-2024, and GNU GPL'd, by Nicholas Nethercote et al.
==109280== Using Valgrind-3.26.0 and LibVEX; rerun with -h for copyright info
==109280== Command: ./grid cols
==109280== 
4415293751296
==109280== 
==109280== I refs:        580,054
```

There is an instruction total for the whole program and nothing else. Add
`--cache-sim=yes`.

Measuring an `-O0` build. At `-O0` every variable lives on the stack, so the same row walk
reports far more work. The misses on the table are the same, but the instruction and read
counts are about thirteen and twenty-four times larger, which hides what you came to see:

```console
$ gcc -std=c23 -O0 -g grid.c -o grid0
$ valgrind -q --tool=cachegrind --cache-sim=yes --I1=32768,8,64 --D1=32768,8,64 --LL=8388608,16,64 --cachegrind-out-file=cg0.out ./grid0 rows
4415293751296
$ cg_annotate --show=Ir,Dr,D1mr --no-show-percs cg0.out | grep -E 'file:function|  sum_'
  Ir_______ Dr_______ D1mr__  file:function
  4,462,090 1,574,402 16,385    sum_rows
> 4,462,090 1,574,402 16,385  sum_rows:/home/learner/memory-hierarchy/grid.c
```

Measure the optimized build you intend to ship, as `cy-count` does.

Swapping the loops and calling it done without a count. The compiler can sometimes
interchange a loop nest on its own, and sometimes cannot because it cannot prove the
accesses are independent. Neither your guess nor mine settles it, and the miss count does.
````
