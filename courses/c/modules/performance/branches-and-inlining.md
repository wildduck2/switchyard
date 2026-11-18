---
id: branches-and-inlining
title: Branches and inlining
summary: "Count the branch mispredictions of a loop over random data against the same loop over sorted data, make the branch disappear, and watch inlining remove a call and open the loop to vectorization."
minutes: 20
objectives:
  - Explain why a data-dependent branch is cheap when predictable and costly when not, and read cachegrind's mispredict counts
  - Replace an unpredictable branch with branch-free arithmetic and prove it by counting
  - Show with cy-asm that a call was inlined, and measure what inlining saved
sources:
  - title: "Valgrind manual: Cachegrind branch-sim"
    url: https://valgrind.org/docs/manual/cg-manual.html
  - title: "GCC: optimize options (-finline-functions, -fif-conversion)"
    url: https://gcc.gnu.org/onlinedocs/gcc/Optimize-Options.html
  - title: "cppreference: inline function specifier"
    url: https://en.cppreference.com/w/c/language/inline
resources:
  - title: "Branch prediction, Agner Fog's microarchitecture manual"
    url: https://www.agner.org/optimize/microarchitecture.pdf
    kind: reference
    note: How real predictors learn patterns, and what a mispredict costs on each CPU generation.
  - title: "GCC: __builtin_expect"
    url: https://gcc.gnu.org/onlinedocs/gcc/Other-Builtins.html
    kind: docs
    note: The hint that tells the compiler which way a branch usually goes.
---

Last lesson was about where a load comes from. This one is about the other thing a modern
core is built around guessing: where the next instruction comes from. A CPU runs many
instructions at once in a pipeline, so by the time it has finished deciding a conditional
jump it has already started on whatever it guessed came next. Guess right and the jump
costs almost nothing. Guess wrong and the work in flight is thrown away and the pipeline
refills, which costs a few dozen cycles. The guess is made by a **branch predictor** that
learns from history, so what decides your speed is not the branch but whether its
outcome is predictable.

## A branch over random data and over sorted data

The loop below adds up every byte at or above 128. The branch is `v[i] >= 128`. The call
inside it, `add_big`, is kept as a real function so the compiler cannot simply fold the
branch away:

```c
static long total;

__attribute__((noinline)) void add_big(int x) { total += x; }

__attribute__((noinline)) void scan(const unsigned char *v, int n) {
    for (int i = 0; i < n; i++) {
        if (v[i] >= 128)
            add_big(v[i]);
    }
}
```

The program fills 20,000 bytes from a fixed generator, so it is the same on every run, and
runs `scan` on the data as it is, or after sorting it with `qsort`. Cachegrind has a
branch model: `--branch-sim=yes` counts each conditional branch (**Bc**) and each one its
simulated predictor guessed wrong (**Bcm**):

```console
$ gcc -std=c23 -O2 -g branch.c -o branch
$ ./branch random
1910084
$ valgrind --tool=cachegrind --branch-sim=yes --cachegrind-out-file=cg.random.out ./branch random
$ cg_annotate --show=Ir,Bc,Bcm --no-show-percs cg.random.out | grep -E 'file:function|  scan$'
  Ir_____ Bc____ Bcm__  file:function
  130,004 40,001 9,988    scan
```

Now the same loop over the sorted bytes. The answer is identical:

```console
$ ./branch sorted
1910084
$ valgrind --tool=cachegrind --branch-sim=yes --cachegrind-out-file=cg.sorted.out ./branch sorted
$ cg_annotate --show=Ir,Bc,Bcm --no-show-percs cg.sorted.out | grep -E 'file:function|  scan$'
  Ir_______ Bc_______ Bcm____  file:function
    130,004    40,001      12    scan
```

Same instructions (130,004), same number of branches (40,001), same total. The random
data mispredicts 9,988 times, about half of the 20,000 data-dependent branches, because a
coin-flip cannot be learned. The sorted data mispredicts 12 times: the branch is false for
the first half and true for the second, and the predictor gets it right all but a handful
of times. Sorting changed nothing about *what* the loop computes and changed the cost
completely.

Cachegrind's predictor is a simple model, not your chip's. A real predictor is much
cleverer and would learn some patterns this one cannot, and a mispredict has a cost no
instruction counter shows. The direction and the order of magnitude of the effect are
what the model gets right, and they are enough to choose a design.

## Make the branch disappear

A branch you cannot make predictable can sometimes be replaced by arithmetic. The
comparison `v[i] >= 128` is `1` or `0`; negating it gives all ones or all zeros, and
`and`ing that with the value keeps it or zeroes it. There is no jump left to guess:

```c
__attribute__((noinline)) void scan_mask(const unsigned char *v, int n) {
    for (int i = 0; i < n; i++)
        total += v[i] & -(v[i] >= 128);
}
```

```console
$ ./branch mask
1910084
$ valgrind --tool=cachegrind --branch-sim=yes --cachegrind-out-file=cg.mask.out ./branch mask
$ cg_annotate --show=Ir,Bc,Bcm --no-show-percs cg.mask.out | grep -E 'file:function|  scan_mask$'
  Ir_____ Bc____ Bcm  file:function
   71,285  1,253  11    scan_mask
```

The result is the same, the branch count dropped from 40,001 to 1,253, and mispredicts
from 9,988 to 11. The instruction count also fell, from 130,004 plus `add_big`'s 39,984 to
71,285, because with no branch to guard the loop body the compiler could process several
bytes per iteration. This is called **branch-free** code, and it is a trade: it always does
the work for every element, so it wins when the branch is unpredictable and can lose when
the branch is almost always the same way and the work it skips is expensive.

The compiler does this on its own when it can. It converts a branch around a cheap
assignment into a conditional move, and a loop over such a body can be vectorized. It
holds back when the branch guards something it may not execute unconditionally. Here is
the plain-looking version, with the sum added straight to the global:

```c
__attribute__((noinline)) void scan_plain(const unsigned char *v, int n) {
    for (int i = 0; i < n; i++) {
        if (v[i] >= 128)
            total += v[i];
    }
}
```

```console
$ valgrind --tool=cachegrind --branch-sim=yes --cachegrind-out-file=cg.plain.out ./branch plain
$ cg_annotate --show=Ir,Bc,Bcm --no-show-percs cg.plain.out | grep -E 'file:function|  scan_plain$'
  Ir_____ Bc____ Bcm___  file:function
  140,006 40,002 10,004    scan_plain
```

GCC kept the branch: 10,004 mispredicts. The store to `total` only happens on one side,
and making it unconditional would add a write to a global that the source never performs.
Do not assume the optimizer found the branch-free form for you. Count.

```quiz
id: sorted-fewer-mispredicts
question: "Summing the bytes `>= 128` over 20,000 random bytes mispredicts about 10,000 times, but over the same bytes sorted it mispredicts about a dozen times. What changed?"
options:
  - text: "The branch outcomes became a long run of false then a long run of true, which the predictor learns."
    correct: true
    why: "A predictor wins on repetition. Sorted data makes the branch constant for long stretches, so almost every guess is right."
  - text: "Sorting reduced the number of instructions the loop executes."
    why: "The instruction count was identical, 130,004 in both. Only predictability changed."
  - text: "Sorting moved the data into a faster cache level."
    why: "That would change cache misses, not branch mispredictions, and the loop reads the same bytes in the same order either way."
  - text: "The compiler vectorized the sorted loop."
    why: "The compiled code is the same for both runs; only the input data differs."
explain: "Branch cost follows predictability, not the branch itself. Random outcomes are a coin flip, so about half the guesses are wrong. Sorted outcomes are two long runs, so nearly all are right."
```

```quiz
id: when-branch-free
question: "A loop's branch is true about 99.9 percent of the time and the work it guards is expensive. Is a branch-free rewrite that always does the work likely to help?"
options:
  - text: "No: the branch is predictable, so it is nearly free, and the rewrite would do the expensive work for every element."
    correct: true
    why: "Branch-free code pays for the work unconditionally. That is a win only when the branch is hard to predict and the work is cheap."
  - text: "Yes: branch-free code is always faster."
    why: "It trades a possible mispredict for doing every element's work. That trade can lose."
  - text: "Yes: a branch costs the same however predictable it is."
    why: "A predictable branch costs almost nothing, which is the whole point of the predictor."
  - text: "Neither version can be measured."
    why: "Both can be counted with the branch simulator and the instruction count."
explain: "Remove a branch only when it is unpredictable. A predictable branch is nearly free, and skipping expensive work on the rare path is worth more than avoiding the jump."
```

## Task: remove the unpredictable branch

The task folder sums the bytes of a buffer that are `128` or more, as the lesson did. `tally.c`
is a stub, and `ref/tally.c` holds the branchy version, with `add_big` behind the branch,
that you just measured.

```task
id: branch-free
title: Sum the large bytes without a branch
goal: |
  In `~/lab/performance/tally`, `tally.c` stubs `tally_big` to return `0`. Write it so it
  returns the sum of every byte in `v[0..n)` that is `128` or more, **with no branch in the
  loop body**: use the mask trick from the lesson.

  The second check runs your program and the branchy baseline in `ref/` under cachegrind's
  branch simulator and requires yours to mispredict less than half as often.
hints:
  - "`v[i] >= 128` is `1` or `0`. Negate it to get all ones or all zeros, and `&` it with `v[i]`."
  - "Accumulate in a `long`; the loop is `total += v[i] & -(v[i] >= 128);`."
  - "`cy-count .` builds `./prog`; `valgrind --tool=cachegrind --branch-sim=yes --cachegrind-out-file=/dev/null ./prog` prints `Mispredicts`."
folder: /home/learner/lab/performance/tally
setup: |
  d=/home/learner/lab/performance/tally
  mkdir -p $d/ref
  [ -f $d/tally.h ] || cat > $d/tally.h <<'C'
  #ifndef TALLY_H
  #define TALLY_H

  /* The sum of the bytes in v[0..n) that are 128 or more. */
  long tally_big(const unsigned char *v, int n);

  #endif
  C
  [ -f $d/tally.c ] || cat > $d/tally.c <<'C'
  #include "tally.h"

  long tally_big(const unsigned char *v, int n) {
      (void)v;
      (void)n;
      return 0;
  }
  C
  [ -f $d/main.c ] || cat > $d/main.c <<'C'
  #include <stdio.h>
  #include "tally.h"

  #define N 20000

  int main(void) {
      static unsigned char v[N];
      unsigned s = 12345;
      for (int i = 0; i < N; i++) {
          s = s * 1103515245u + 12345u;
          v[i] = (s >> 16) & 255;
      }
      printf("%ld\n", tally_big(v, N));
      return 0;
  }
  C
  [ -f $d/ref/tally.h ] || cp $d/tally.h $d/ref/tally.h
  [ -f $d/ref/main.c ] || cp $d/main.c $d/ref/main.c
  [ -f $d/ref/tally.c ] || cat > $d/ref/tally.c <<'C'
  #include "tally.h"

  static long total;

  __attribute__((noinline)) static void add_big(int x) { total += x; }

  long tally_big(const unsigned char *v, int n) {
      total = 0;
      for (int i = 0; i < n; i++) {
          if (v[i] >= 128)
              add_big(v[i]);
      }
      return total;
  }
  C
checks:
  - name: the tally is right
    run: |
      cy-test /home/learner/lab/performance/tally <<'C'
      #include <cy/assert.h>
      #include "tally.h"
      CY_TEST(mixed) { unsigned char v[5] = {1, 128, 200, 127, 255}; CY_ASSERT_EQ(tally_big(v, 5), 583); }
      CY_TEST(none) { unsigned char v[3] = {0, 5, 127}; CY_ASSERT_EQ(tally_big(v, 3), 0); }
      C
    expect: ok
  - name: it mispredicts far less
    run: |
      @include shared/cg.sh
      d=/home/learner/lab/performance/tally
      out=$(cy-run $d)
      [ "$out" = "1910084" ] || { echo "wrong tally: $out"; exit 0; }
      cy-count $d >/dev/null
      gcc -std=c23 -O2 -g $d/ref/tally.c $d/ref/main.c -o $d/ref/prog
      a=$(bcm $d/prog)
      b=$(bcm $d/ref/prog)
      [ -n "$a" ] && [ $((a * 2)) -lt "$b" ] && echo ok || echo "mispredicts: $a, baseline: $b"
    expect: ok
solution: |
  cd /home/learner/lab/performance/tally
  cat > tally.c <<'C'
  #include "tally.h"

  long tally_big(const unsigned char *v, int n) {
      long total = 0;
      for (int i = 0; i < n; i++)
          total += v[i] & -(v[i] >= 128);
      return total;
  }
  C
  cy-count .
```

## Inlining

A function call has a price: arguments are moved into registers, the call and return
jump, and the callee's prologue and epilogue run. For a function as small as `clamp`,
that overhead outweighs the work. The compiler's remedy is **inlining**: paste the
callee's body into the caller, so the call vanishes.

Inlining is also an enabler. Once the body is in the caller the optimizer sees both
together, can fold constants, and can vectorize a loop that used to contain a call it
could not see through.

The two files below are a header declaring `clamp` and a source file defining it. The
caller loops over 4,096 ints, clamping each into `[-100, 100]`, a hundred times:

```c
/* clamp.h */
int clamp(int x, int lo, int hi);

/* clamp.c */
int clamp(int x, int lo, int hi) {
    if (x < lo)
        return lo;
    if (x > hi)
        return hi;
    return x;
}
```

`cy-asm` compiles one file at `-O2`, and it sees only `main.c`, not `clamp.c`. The call
cannot be inlined, because the body is in another translation unit:

```console
$ cy-asm main.c | grep call
	call	clamp@PLT
	call	printf@PLT
$ cy-count .
6732214
```

Now move the definition into the header as `static inline`, the form [[program-structure-and-linkage]]
recommended, and delete `clamp.c`:

```c
/* clamp.h */
static inline int clamp(int x, int lo, int hi) {
    if (x < lo)
        return lo;
    if (x > hi)
        return hi;
    return x;
}
```

```console
$ cy-asm main.c | grep call
	call	printf@PLT
$ cy-count .
2123936
$ cy-asm main.c | grep -E 'pcmpgtd|pand|por' | head -4
	pcmpgtd	xmm6, xmm0
	pand	xmm4, xmm6
	pandn	xmm6, xmm0
	por	xmm6, xmm4
```

The call to `clamp` is gone, and the total dropped from 6,732,214 to 2,123,936 instructions,
less than a third. The packed compare and select instructions at the end are the loop
vectorized: with the body visible, the optimizer turned the two `if`s into SIMD compares
and masks and clamped several ints per instruction. It could never do that around an
opaque call.

Inlining is the compiler's decision, not a command. At `-O0` nothing is inlined:

```console
$ cy-asm main.c -O0 | grep call
	call	clamp
	call	printf@PLT
```

and `__attribute__((noinline))` forces the call back even at `-O2`, which is also how the
`scan` function above kept `add_big` as a real call. The cost of inlining is code size: a
large function pasted into many callers makes the program bigger and can push hot code out
of the instruction cache. That is why the compiler inlines small bodies freely and large
ones rarely, and why you let it decide and check with `cy-asm`.

```quiz
id: why-cannot-inline
question: "`main.c` calls `clamp`, which is declared in `clamp.h` and defined in `clamp.c`. At -O2, compiling `main.c` alone, why does the compiler emit a call?"
options:
  - text: "It cannot see the body of clamp, which lives in another translation unit, so it cannot paste it in."
    correct: true
    why: "Each .c file is compiled separately. Inlining needs the callee's body, so a definition in a header (or LTO, next lesson) is required."
  - text: "-O2 never inlines anything."
    why: "-O2 inlines small functions readily; the call stays here only because the body is not visible."
  - text: "clamp is too large to inline."
    why: "It is tiny. Size is not the obstacle; visibility is."
  - text: "Functions with if statements cannot be inlined."
    why: "Branches inside the callee do not prevent inlining."
explain: "The compiler works one translation unit at a time. With only a declaration in view it must emit a call; putting a static inline definition in the header makes the body visible."
```

## Task: let clamp inline

The task folder is the project above: a `clamp.h` that only declares `clamp`, a `clamp.c` that
defines it, and a `main.c` that calls it in a loop. `ref/` holds a copy of that starting
point to measure against.

```task
id: inline-clamp
title: Make the clamp call disappear
goal: |
  In `~/lab/performance/clamp`, the loop in `main.c` calls `clamp` from another file.
  Change the project so `clamp` is **inlined** at `-O2`: define it in `clamp.h` as
  `static inline` and delete the now-unused `clamp.c`.

  Checks: `cy-asm main.c` must show no call to `clamp`, the program must still print
  the same total, and `cy-count` must come in under half of the baseline in `ref/`.
hints:
  - "A `static inline` function can live in a header: move the body of `clamp` from `clamp.c` into `clamp.h`."
  - "Delete `clamp.c`, or leave it with nothing in it but the include."
  - "`cy-asm main.c | grep call` shows what is still called; `cy-count .` gives the instruction total."
folder: /home/learner/lab/performance/clamp
setup: |
  d=/home/learner/lab/performance/clamp
  mkdir -p $d/ref
  [ -f $d/clamp.h ] || cat > $d/clamp.h <<'C'
  #ifndef CLAMP_H
  #define CLAMP_H

  int clamp(int x, int lo, int hi);

  #endif
  C
  [ -f $d/clamp.c ] || cat > $d/clamp.c <<'C'
  #include "clamp.h"

  int clamp(int x, int lo, int hi) {
      if (x < lo)
          return lo;
      if (x > hi)
          return hi;
      return x;
  }
  C
  [ -f $d/main.c ] || cat > $d/main.c <<'C'
  #include <stdio.h>
  #include "clamp.h"

  #define N 4096

  int main(void) {
      static int v[N];
      unsigned s = 7;
      for (int i = 0; i < N; i++) {
          s = s * 1103515245u + 12345u;
          v[i] = (int)((s >> 16) % 2000) - 1000;
      }
      long total = 0;
      for (int pass = 0; pass < 100; pass++)
          for (int i = 0; i < N; i++)
              total += clamp(v[i], -100, 100);
      printf("%ld\n", total);
      return 0;
  }
  C
  [ -f $d/ref/clamp.h ] || cp $d/clamp.h $d/ref/clamp.h
  [ -f $d/ref/clamp.c ] || cp $d/clamp.c $d/ref/clamp.c
  [ -f $d/ref/main.c ] || cp $d/main.c $d/ref/main.c
checks:
  - name: main.c no longer calls clamp
    run: cy-asm /home/learner/lab/performance/clamp/main.c | grep -c 'call.*clamp'
    expect: "0"
  - name: it is still right, and cheaper
    run: |
      d=/home/learner/lab/performance/clamp
      out=$(cy-run $d)
      [ "$out" = "-925200" ] || { echo "wrong total: $out"; exit 0; }
      a=$(cy-count $d)
      b=$(cy-count $d/ref)
      [ $((a * 2)) -lt "$b" ] && echo ok || echo "instructions: $a, baseline: $b"
    expect: ok
solution: |
  cd /home/learner/lab/performance/clamp
  cat > clamp.h <<'C'
  #ifndef CLAMP_H
  #define CLAMP_H

  static inline int clamp(int x, int lo, int hi) {
      if (x < lo)
          return lo;
      if (x > hi)
          return hi;
      return x;
  }

  #endif
  C
  rm -f clamp.c
  cy-count .
```

````mistakes
Plain `inline` without `static`. In C, an `inline` definition in a header is only a
candidate for inlining; it still needs one external definition. At `-O0`, where nothing
is inlined, the link fails:

```console
$ gcc -std=c23 -O0 main.c -o prog
/usr/bin/x86_64-linux-gnu-ld.bfd: /tmp/cceNMkdv.o: in function `main':
main.c:(.text+0xb7): undefined reference to `clamp'
collect2: error: ld returned 1 exit status
```

Clang reports the same missing symbol:

```console
$ clang -std=c23 -O0 main.c -o prog
/usr/bin/x86_64-linux-gnu-ld.bfd: /tmp/main-9beeb5.o: in function `main':
main.c:(.text+0xa1): undefined reference to `clamp'
clang: error: linker command failed with exit code 1 (use -v to see invocation)
```

At `-O2` the same file links, because every call was inlined and no reference remained, so
the bug hides until someone builds without optimization. Write `static inline`.

Judging a branch on sorted test data. Sorted or repeating input makes almost any branch
look free, as the 12 mispredicts above showed. Test with the data your program will see.

Removing a branch from a loop where it was already predictable. The branch-free form
always runs the guarded work, so on a branch that is nearly always one way it only adds
instructions. Count both versions before you commit to the rewrite.
````
