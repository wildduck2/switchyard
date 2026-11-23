---
id: profiling
title: Profiling
summary: "Find the hot function with callgrind before changing any code, tell self cost from inclusive cost, fix the one line that matters, and see where the sampling profiler perf fits."
minutes: 20
objectives:
  - Profile a program with callgrind and read self cost, inclusive cost and per-line costs
  - Locate a hot spot, fix it, and prove the fix with an instruction count
  - Say what perf measures that callgrind does not, and when to use each
sources:
  - title: "Valgrind manual: Callgrind, a call-graph generating cache and branch prediction profiler"
    url: https://valgrind.org/docs/manual/cl-manual.html
  - title: "Valgrind manual: callgrind_annotate"
    url: https://valgrind.org/docs/manual/cl-manual.html#cl-manual.callgrind_annotate-options
  - title: "perf wiki: tutorial"
    url: https://perfwiki.github.io/main/tutorial/
resources:
  - title: "KCachegrind and QCachegrind"
    url: https://kcachegrind.github.io/html/Home.html
    kind: tool
    note: A graphical browser for callgrind output files, when you want the call graph as a picture.
  - title: "strlen(3)"
    url: https://man7.org/linux/man-pages/man3/strlen.3.html
    kind: reference
    note: The function whose repeated call turns a linear loop into a quadratic one in this lesson.
---

Every lesson so far changed code to reduce a count. The question that comes first in
real work is which code. Optimizing the wrong function is the commonest way to spend a day
and gain nothing, and programmers are famously bad at guessing where their program spends
its time. A *profiler* answers it with a measurement. This lesson uses *callgrind*,
which counts the instructions a program runs, attributes every one to a function and a
source line, and records who called whom. Because it counts instead of sampling, its
answer is the same every run, which is why this course can grade with it.

## A program with a slow spot

A small report builder joins 100 lines of 79 characters into one buffer, upper-cases it and
checksums it. The three functions are in `report.c`:

```c
#include <string.h>
#include "report.h"

unsigned checksum(const char *s) {
    unsigned h = 5381;
    for (; *s; s++)
        h = h * 33 + (unsigned char)*s;
    return h;
}

void upcase(char *s) {
    for (size_t i = 0; i < strlen(s); i++)
        if (s[i] >= 'a' && s[i] <= 'z')
            s[i] -= 32;
}

void join(char *out, char lines[][80], int n) {
    size_t at = 0;
    for (int i = 0; i < n; i++) {
        size_t len = strlen(lines[i]);
        memcpy(out + at, lines[i], len);
        at += len;
    }
    out[at] = '\0';
}
```

`main.c` builds the 100 lines, calls `join` and `upcase` once, and runs `checksum` on each
line and on the whole text. It works, and `cy-count` says what it costs. These captures
come from an Arm host:

```console
$ cy-count .
12305664
$ ./prog
1488369802 3804015381
```

Twelve million instructions to process eight thousand characters is a lot, about 1,500 per
character. Which of the three functions is to blame? You could read the code and
guess. Measure instead.

## Running callgrind

Compile with `-g`, so the profiler can name source lines, and run under `valgrind
--tool=callgrind`. It writes its data to the file you name and prints a total when the
program ends:

```console
$ gcc -std=c23 -O2 -g report.c main.c -o prog
$ valgrind --tool=callgrind --callgrind-out-file=cg.out ./prog
==119144== Callgrind, a call-graph generating cache profiler
==119144== Copyright (C) 2002-2017, and GNU GPL'd, by Josef Weidendorfer et al.
==119144== Using Valgrind-3.26.0 and LibVEX; rerun with -h for copyright info
==119144== Command: ./prog
==119144==
==119144== For interactive control, run 'callgrind_control -h'.
1488369802 3804015381
==119144==
==119144== Events    : Ir
==119144== Collected : 12308508
==119144==
==119144== I   refs:      12,308,508
```

Every line valgrind writes starts with its process id between `==` signs. The first six
are its banner, the line without a prefix is the program's own output, and the last four
are the summary. `Ir` is instructions executed. The total is within a few thousand of
`cy-count`'s, since the two tools start counting at slightly different points. The file
`cg.out` is not meant to be read directly. `callgrind_annotate` turns it into a report. By
default it shows the *self cost* of each function, the instructions executed inside that
function's own code, not counting what it called.

```console
$ callgrind_annotate cg.out | sed -n '/file:function/,/^$/p' | head -7
Ir                   file:function
--------------------------------------------------------------------------------
11,943,006 (97.03%)  ./string/../sysdeps/aarch64/multiarch/strlen_asimd.S:__strlen_asimd [/usr/lib/aarch64-linux-gnu/libc.so.6]
   126,416 ( 1.03%)  report.c:upcase [/home/learner/lab/performance/profile/prog]
    63,821 ( 0.52%)  main.c:main [/home/learner/lab/performance/profile/prog]
    63,705 ( 0.52%)  report.c:checksum [/home/learner/lab/performance/profile/prog]
```

Each line is a count, its share of the total, the source file and function, and the binary
the function lives in. One entry has 97 percent of the instructions, and it is not a
function you wrote. It is the C library's `strlen`. The C library carries several versions
of it and picks one for the CPU when the program loads, so the name says which. Here it is
`__strlen_asimd`, written with Arm's SIMD instructions, and on an x86-64 machine with AVX2
it would be `__strlen_avx2`. That is a typical first result and it is easy to misread. Your
own functions each have about one percent of the total or less, so by self cost the
program looks healthy. The cost is in a library routine, and the question is who is
calling it.

## Self cost and inclusive cost

*Inclusive cost* counts a function's own instructions plus everything it called. Ask for it
with `--inclusive=yes` and look only at the functions in our binary:

```console
$ callgrind_annotate --inclusive=yes cg.out | grep 'prog\]'
12,206,731 (99.17%)  ???:(below main) [/home/learner/lab/performance/profile/prog]
12,204,188 (99.15%)  main.c:main [/home/learner/lab/performance/profile/prog]
12,064,827 (98.02%)  report.c:upcase [/home/learner/lab/performance/profile/prog]
```

`(below main)` is the C library's startup code that calls `main`. `main` includes
everything below it, which is why it is near 99 percent and tells you little. The
informative line is `upcase`. 98 percent of the whole program runs inside `upcase` and its
callees, while its own instructions are 1 percent. Nearly all of that is `strlen`, called
from `upcase`. Reading the two reports together is the skill. A function with a small self
cost and a large inclusive cost is not itself slow. It calls something that is, or calls
something too often.

`checksum` is missing from this list. `callgrind_annotate` stops listing once the functions
it has shown cover 99 percent of the total, and `--threshold=100` lists them all.

The last step is to find the line. With `-g` the report annotates source lines. Search it
for the call:

```console
$ callgrind_annotate cg.out | grep -B1 -A3 'strlen(s)'
      4 ( 0.00%)  void upcase(char *s) {
126,412 ( 1.03%)      for (size_t i = 0; i < strlen(s); i++)
11,938,411 (96.99%)  => ./string/../sysdeps/aarch64/multiarch/strlen_asimd.S:__strlen_asimd (7,901x)
      .                   if (s[i] >= 'a' && s[i] <= 'z')
      .                       s[i] -= 32;
```

The `=>` line is a call made from the loop's condition, `7,901x`, once for every character
of the 7,900-character string plus the last check, and it costs 11,938,411 instructions in
total. The `.` on the two body lines means no instructions were charged to them. The
optimizer merged the test and the subtraction into code that the debug information files
under the `for` line, a common blur in an optimized build. `strlen` has to walk the whole
string to find its end, so a loop whose condition calls it does work proportional to the
length, once per iteration. A loop that looks linear is quadratic. The compiler cannot
hoist the call out. The loop writes through `s`, and a `char *` may alias any memory, so it
must assume the writes could change where the string ends. That is the aliasing rule from
[[undefined-behavior-and-the-optimizer]], working against you.

## Fix one thing, then measure again

Compute the length once, before the loop:

```c
void upcase(char *s) {
    for (size_t i = 0, n = strlen(s); i < n; i++)
        if (s[i] >= 'a' && s[i] <= 'z')
            s[i] -= 32;
}
```

```console
$ cy-count .
321364
$ ./prog
1488369802 3804015381
```

The output is identical, and the instruction count fell from 12,305,664 to 321,364, a
factor of about 38, from changing one line that the profile pointed to. Run callgrind again
and the picture is new. `upcase` is still first, now at 25 percent of a much smaller total,
then `main` and `checksum` at 20 percent each. There is no remaining single hot spot, which
is a good place to stop. The rule that keeps profiling honest is to fix one thing, then
measure again, because the second-hottest thing was invisible behind the first.

```quiz
id: self-vs-inclusive
question: "A profile shows `render` with 1 percent self cost and 80 percent inclusive cost. What does that tell you?"
options:
  - text: "render's own code is cheap. Most of the time is spent in the functions it calls, or in how often it calls them."
    correct: true
    why: "Inclusive minus self is the cost of everything below it. Look at what render calls to find the real hot spot."
  - text: "render itself is the hot spot and should be rewritten."
    why: "Its own instructions are 1 percent. Rewriting its body would change almost nothing."
  - text: "render is never called."
    why: "A function with no calls has no inclusive cost beyond its self cost."
  - text: "The profile is wrong, because inclusive cannot exceed self."
    why: "Inclusive includes self and the callees, so it is always at least as large as self."
explain: "Self cost is the function's own instructions. Inclusive cost adds everything it calls. A small self and large inclusive means the time is below it, so descend into its callees."
```

```quiz
id: why-strlen-quadratic
question: "`for (size_t i = 0; i < strlen(s); i++)` over an 8,000-character string takes millions of instructions. What is the fix, and why does the compiler not make it?"
options:
  - text: "Call strlen once before the loop. The compiler cannot hoist it because the loop writes through s, which could change where the string ends."
    correct: true
    why: "strlen scans the whole string on each call, so the condition makes the loop quadratic. Writes through a char pointer may alias the string, so the compiler must keep the call."
  - text: "Use -O3. The optimizer always hoists strlen."
    why: "It cannot when the loop body writes through the same pointer, so a higher optimization level does not help."
  - text: "Replace strlen with sizeof."
    why: "sizeof on a pointer gives the pointer's size, not the string's length."
  - text: "Nothing is slow here, because strlen is a constant-time operation."
    why: "strlen reads every character up to the terminator. The profile shows it dominating the count."
explain: "Hoist the length into a variable. The compiler leaves strlen in the condition because stores through a char pointer can alias the string, so it cannot prove the length is unchanged."
```

## Where perf fits

Callgrind counts exactly, on a simulated machine, and is slow, running the program at
many times its normal duration. *perf* is the opposite tool. It asks the CPU's own hardware
counters, and it *samples*, interrupting the real program many times a second and
recording where it was. It adds almost no slowdown, sees the real cache, branch predictor
and prefetcher, and profiles whole systems. The price is that its numbers vary from run to
run, which is why the course never grades on it.

`perf` needs access to the hardware's performance counters. The sandbox has no `perf`
installed, and its kernel offers only software event sources, with no hardware counters
behind them, so there is nothing to run here. The Linux course runs it in a virtual machine
that does. The commands you would use there are these, shown as reading and not as
something to type into this sandbox:

```sh
perf stat -e instructions,cycles,cache-misses,branch-misses ./prog
perf record -g ./prog
perf report
```

`perf stat` prints totals for the whole run, including *IPC*, instructions per cycle, which
a memory-bound program shows as low. `perf record -g` samples with call stacks, and `perf
report` ranks the functions by how many samples landed in them, the same self-versus-
inclusive reading you just did.

Use them together. Callgrind is the one for questions that need an exact, repeatable answer
about instructions and the simulated cache: which function, which line, did my change
reduce the count. perf is the one for questions about the real machine, such as how many
cycles, how much stall and what the whole system is doing.

```checklist
id: perf-in-the-vm
title: Know where perf fits
intro: These steps are for the Linux course's virtual machine, where hardware counters are available. Tick each one once you can explain it.
items:
  - id: stat
    text: "Explain what `perf stat -e instructions,cycles ./prog` reports and why a low instructions-per-cycle figure points at memory stalls."
  - id: record
    text: "Explain how `perf record -g` samples a running program and what `perf report` ranks."
  - id: why-not
    text: "Say why this sandbox cannot run perf (no hardware performance counters in the container) and why the course grades with callgrind and cachegrind counts instead."
  - id: choose
    text: "Choose between the two: callgrind for an exact, repeatable instruction count and per-line cost, perf for real cycles and whole-system sampling."
```

## Task: find the hot spot and fix it

The folder holds the report program with its slow `upcase`. First profile it, name the
function that owns the cost in a file, then fix the loop.

```task
id: hot-spot
title: Profile it, name it, fix it
goal: |
  In `~/lab/performance/profile`, run callgrind on `./prog` (build it with `cy-count .`
  or `gcc -std=c23 -O2 -g *.c -o prog`) and look at the inclusive costs.

  1. Write the name of your own function with the largest inclusive cost, not `main`,
     into a file called `hot.txt`, on a single line.
  2. Fix that function so the program prints the same output but runs at least five
     times fewer instructions than the baseline copy in `ref/`.
hints:
  - "`valgrind --tool=callgrind --callgrind-out-file=cg.out ./prog` then `callgrind_annotate --inclusive=yes cg.out | grep 'prog\\]'`."
  - "The hot function calls something expensive from its loop condition."
  - "`echo upcase > hot.txt` writes the file once you know the name. Then compute the length once before the loop."
folder: /home/learner/lab/performance/profile
setup: |
  d=/home/learner/lab/performance/profile
  mkdir -p $d/ref
  [ -f $d/report.h ] || cat > $d/report.h <<'C'
  #ifndef REPORT_H
  #define REPORT_H

  unsigned checksum(const char *s);
  void upcase(char *s);
  void join(char *out, char lines[][80], int n);

  #endif
  C
  [ -f $d/report.c ] || cat > $d/report.c <<'C'
  #include <string.h>
  #include "report.h"

  unsigned checksum(const char *s) {
      unsigned h = 5381;
      for (; *s; s++)
          h = h * 33 + (unsigned char)*s;
      return h;
  }

  void upcase(char *s) {
      for (size_t i = 0; i < strlen(s); i++)
          if (s[i] >= 'a' && s[i] <= 'z')
              s[i] -= 32;
  }

  void join(char *out, char lines[][80], int n) {
      size_t at = 0;
      for (int i = 0; i < n; i++) {
          size_t len = strlen(lines[i]);
          memcpy(out + at, lines[i], len);
          at += len;
      }
      out[at] = '\0';
  }
  C
  [ -f $d/main.c ] || cat > $d/main.c <<'C'
  #include <stdio.h>
  #include "report.h"

  #define LINES 100

  int main(void) {
      static char lines[LINES][80];
      for (int n = 0; n < LINES; n++) {
          for (int i = 0; i < 79; i++)
              lines[n][i] = (char)('a' + (n * 7 + i) % 26);
          lines[n][79] = '\0';
      }

      static char all[LINES * 80];
      join(all, lines, LINES);
      upcase(all);

      unsigned h = 0;
      for (int n = 0; n < LINES; n++)
          h ^= checksum(lines[n]);
      printf("%u %u\n", h, checksum(all));
      return 0;
  }
  C
  for f in report.h report.c main.c; do [ -f $d/ref/$f ] || cp $d/$f $d/ref/$f; done
checks:
  - name: hot.txt names the right function
    run: cat /home/learner/lab/performance/profile/hot.txt
    expect: upcase
  - name: it runs at least five times fewer instructions
    run: |
      d=/home/learner/lab/performance/profile
      out=$(cy-run $d)
      [ "$out" = "1488369802 3804015381" ] || { echo "wrong output: $out"; exit 0; }
      a=$(cy-count $d)
      b=$(cy-count $d/ref)
      [ $((a * 5)) -lt "$b" ] && echo ok || echo "instructions: $a, baseline: $b"
    expect: ok
solution: |
  cd /home/learner/lab/performance/profile
  echo upcase > hot.txt
  cat > report.c <<'C'
  #include <string.h>
  #include "report.h"

  unsigned checksum(const char *s) {
      unsigned h = 5381;
      for (; *s; s++)
          h = h * 33 + (unsigned char)*s;
      return h;
  }

  void upcase(char *s) {
      for (size_t i = 0, n = strlen(s); i < n; i++)
          if (s[i] >= 'a' && s[i] <= 'z')
              s[i] -= 32;
  }

  void join(char *out, char lines[][80], int n) {
      size_t at = 0;
      for (int i = 0; i < n; i++) {
          size_t len = strlen(lines[i]);
          memcpy(out + at, lines[i], len);
          at += len;
      }
      out[at] = '\0';
  }
  C
  cy-count .
```

````mistakes
Profiling an unoptimized build. At `-O0` the report is dominated by stack loads and
stores that the real build never executes, and it can point at the wrong function. Profile
what you ship, at `-O2`, with `-g` added so lines are named.

Forgetting `-g`. Without debug information callgrind still ranks functions, but it
cannot name their files or show lines. The file column turns to `???` and a search for a
source line finds nothing:

```console
$ gcc -std=c23 -O2 report.c main.c -o prog
$ valgrind -q --tool=callgrind --callgrind-out-file=cg3.out ./prog > /dev/null
$ callgrind_annotate cg3.out | grep -c 'strlen(s)'
0
$ callgrind_annotate cg3.out | sed -n '/file:function/,/^$/p' | head -5
Ir                   file:function
--------------------------------------------------------------------------------
11,943,006 (97.04%)  ./string/../sysdeps/aarch64/multiarch/strlen_asimd.S:__strlen_asimd [/usr/lib/aarch64-linux-gnu/libc.so.6]
   127,030 ( 1.03%)  ???:upcase [/home/learner/lab/performance/profile/prog]
    63,821 ( 0.52%)  ???:main [/home/learner/lab/performance/profile/prog]
```

`-q` keeps valgrind's banner and summary quiet, and `> /dev/null` drops the program's own
line, so the run prints nothing. The C library still has its file names, because its debug
information comes from the system's own packages.

Stopping at self cost. The flat report put `strlen` first and left your own functions at
about one percent each. The answer was one level up, in `upcase`'s inclusive cost. Always read
both.

Optimizing before measuring. The first guess is usually `checksum`, the function with the
loop that looks like real work, and it is half a percent of the total. Rewriting it would
have cost an afternoon and changed nothing you could count.
````
