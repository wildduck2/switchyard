---
id: lto-and-pgo
title: LTO and PGO
summary: "Let the optimizer see the whole program at link time and learn from a real run, and measure both with instruction counts: a call across files disappears under LTO, and a profile steers the layout of the hot path."
minutes: 18
objectives:
  - Explain why a call across two source files is not inlined without link-time optimization, and turn LTO on with a cflags file
  - Run the three steps of profile-guided optimization and read what it changed
  - Choose between source-level fixes and build-flag fixes and say what each costs
sources:
  - title: "GCC: optimize options (-flto)"
    url: https://gcc.gnu.org/onlinedocs/gcc/Optimize-Options.html
  - title: "GCC: instrumentation options (-fprofile-generate, -fprofile-use)"
    url: https://gcc.gnu.org/onlinedocs/gcc/Instrumentation-Options.html
  - title: "Clang: ThinLTO"
    url: https://clang.llvm.org/docs/ThinLTO.html
resources:
  - title: "GCC link-time optimization"
    url: https://gcc.gnu.org/onlinedocs/gccint/LTO.html
    kind: reference
    note: How the compiler stores its intermediate form in the object file and optimizes at link time.
  - title: "Clang: profile-guided optimization"
    url: https://clang.llvm.org/docs/UsersManual.html#profile-guided-optimization
    kind: docs
    note: The same workflow with Clang's instrumentation flags and llvm-profdata.
---

The last lesson ended with a function the compiler could not inline because its body was
in another file. Splitting a program across files is how every real C project is
organized, and it has a cost. The compiler optimizes one file at a time and treats each
call into another file as a black box. This lesson shows two ways to give the optimizer
what it is missing, the whole program and a real run, and measures both by counting
instructions. Both are build changes, a flag and not a rewrite.

## The problem, calls across files

A hash function called once per byte is the standard hot spot. The task at the end of
this lesson starts from it, split the way real code is, with the step in its own file and
a loop in `main.c`. `fnv.h` declares the step:

```c
#ifndef FNV_H
#define FNV_H

#include <stdint.h>

uint32_t fnv_step(uint32_t h, unsigned char byte);

#endif
```

`fnv.c` defines it:

```c
#include "fnv.h"

uint32_t fnv_step(uint32_t h, unsigned char byte) {
    return (h ^ byte) * 16777619u;
}
```

And `main.c` hashes a 4 KiB buffer fifty times:

```c
#include <stdio.h>
#include "fnv.h"

int main(void) {
    unsigned char buf[4096];
    for (int i = 0; i < 4096; i++)
        buf[i] = (unsigned char)(i * 7);

    uint32_t h = 2166136261u;
    for (int pass = 0; pass < 50; pass++)
        for (int i = 0; i < 4096; i++)
            h = fnv_step(h, buf[i]);
    printf("%08x\n", h);
    return 0;
}
```

`cy-count` builds the folder at `-O2` into `./prog` and prints the instructions executed,
exactly the number cachegrind reports. When `main.c` is compiled it sees only the
declaration of `fnv_step`, so the call stays, and runs 204,800 times. These captures come
from an Arm host:

```console
$ cy-count .
2158458
$ ./prog
127cfdc5
$ objdump -d --no-show-raw-insn prog | grep fnv_step
 7d4:	bl	980 <fnv_step>
0000000000000980 <fnv_step>:
```

The first line is the call inside `main`. `bl`, branch with link, is Arm's call
instruction, and on x86-64 the same line says `call`. The second is the start of the
function itself. The call is in the loop, so each trip pays for the call, the return and
the moves around them, and the multiply it was written for is a small part of that.

## Link-time optimization

*LTO*, link-time optimization, moves optimization from the compile step to the link step
so the compiler can see every file at once. With `-flto`, the compiler does not turn
`fnv.c` into machine code when it compiles it. It saves its intermediate form in the
object file, and the real code generation, including inlining across files, happens when
everything is linked.

You can see the object file is not what it was. `objdump -h` lists an object's sections,
and the second column is each one's size in hex. Compiled normally, `fnv.o` has 0x18
bytes of code, the six Arm instructions of `fnv_step`. Compiled with `-flto`, its code
section is empty and the function lives in special sections for the link step to read:

```console
$ gcc -std=c23 -O2 -c fnv.c -o fnv.o && objdump -h fnv.o | grep -E ' \.text '
  0 .text         00000018  0000000000000000  0000000000000000  00000040  2**5
$ gcc -std=c23 -O2 -flto -c fnv.c -o fnv.o && objdump -h fnv.o | grep -E ' \.text '
  0 .text         00000000  0000000000000000  0000000000000000  00000040  2**0
$ objdump -h fnv.o | grep -c 'gnu\.lto_'
15
$ objdump -h fnv.o | grep lto_fnv_step
 11 .gnu.lto_fnv_step.0.6a3c11ff24fb3fb8 0000011d  0000000000000000  0000000000000000  00000116  2**0
```

Fifteen `.gnu.lto_` sections hold GCC's own form of the file. The one named after the
function holds its body, 0x11d bytes of it, and the others hold the declarations, the
symbol table and the summaries the link step uses to decide what to inline. The hex tail
on each name is random per compile.

The course's `cy-*` graders read extra compiler flags from a one-line file called `cflags`
in the project folder. Writing `-flto` there turns LTO on for `cy-count`, which compiles
and links in one command:

```console
$ echo "-flto" > cflags
$ cy-count .
1134454
$ ./prog
127cfdc5
$ objdump -d --no-show-raw-insn prog | grep -c fnv_step
0
```

The answer is the same, `127cfdc5`. The count fell from 2,158,458 to 1,134,454, to 53
percent of what it was. With the body visible, the compiler inlined `fnv_step` into the
loop and kept the running hash in a register. Not only is the call gone, the function is
gone too, because nothing calls it any more and LTO knows no other file can. In a real
build you give `-flto` to every compile step and to the link step, which a `Makefile` does
by putting it in both `CFLAGS` and `LDFLAGS`. Clang has a lighter variant, ThinLTO
(`-flto=thin`), which scales to very large programs by optimizing in parallel from
summaries.

The price of LTO is build time and memory, since the whole program is optimized at once,
and a build whose behavior now depends on what the linker sees, which makes some bugs
harder to bisect. Use it for release builds of code with many small cross-file calls.

```quiz
id: why-lto-helps
question: "`main.c` calls `fnv_step`, defined in `fnv.c`. Why does adding `-flto` remove the call?"
options:
  - text: "The compiler optimizes at link time, when it can see `fnv_step`'s body and inline it into the caller."
    correct: true
    why: "LTO defers code generation to the link step, where both translation units are visible together."
  - text: "-flto makes every function `static inline`."
    why: "It changes nothing in the source. It lets the optimizer see across translation units, then decides what to inline by its usual rules."
  - text: "-flto makes the CPU run function calls faster."
    why: "The call is removed from the program, not sped up."
  - text: "-flto merges all the .c files into one source file before parsing."
    why: "Each file is still compiled separately. What is deferred is code generation, using the saved intermediate form."
explain: "Without LTO each .c file is compiled alone, so a call into another file is opaque. With -flto the object files carry an intermediate form, and the link step optimizes the whole program, including cross-file inlining."
```

## Profile-guided optimization

Inlining and layout decisions are guesses about which paths are hot. *PGO*,
profile-guided optimization, replaces the guess with a measurement. You build an
instrumented program, run it on a representative input so it records what happened, then
rebuild using that record. It is three steps.

Here is a small dispatcher. A stream of packets is classified by size and sent through a
table of handlers, and about 97 percent of packets are small. Save it as `main.c` in a
folder of its own, such as `~/lab/performance/pgo`, where the captures below ran:

```c
#include <stdio.h>

#define N 200000

enum { SMALL, MEDIUM, HUGE };

static long handled[3];

static void on_small(int n) { handled[SMALL] += n; }
static void on_medium(int n) { handled[MEDIUM] += n * 2; }
static void on_huge(int n) { handled[HUGE] += n * 3; }

static void (*const handlers[3])(int) = { on_small, on_medium, on_huge };

static int classify(unsigned len) {
    if (len < 1500)
        return SMALL;
    if (len < 9000)
        return MEDIUM;
    return HUGE;
}

int main(void) {
    unsigned s = 1;
    for (int i = 0; i < N; i++) {
        s = s * 1103515245u + 12345u;
        unsigned r = (s >> 16) % 100;
        unsigned len = r < 97 ? (s >> 8) % 1400 : (r < 99 ? 5000 : 20000);
        handlers[classify(len)](1);
    }
    printf("%ld %ld %ld\n", handled[0], handled[1], handled[2]);
    return 0;
}
```

The plain build, measured by cachegrind:

```console
$ gcc -std=c23 -O2 main.c -o prog
$ ./prog
194072 7922 5901
$ valgrind --tool=cachegrind --cachegrind-out-file=/dev/null ./prog 2>&1 | grep 'I refs'
==112502== I refs:        3,752,915
```

Step one builds with `-fprofile-generate`, which adds counters to every branch and call.
Step two runs it, and on exit the program writes the counters to a `.gcda` file. Step
three rebuilds with `-fprofile-use`, which reads them:

```console
$ gcc -std=c23 -O2 -fprofile-generate main.c -o prog
$ ./prog
194072 7922 5901
$ ls *.gcda
prog-main.gcda
$ gcc -std=c23 -O2 -fprofile-use main.c -o prog
$ valgrind --tool=cachegrind --cachegrind-out-file=/dev/null ./prog 2>&1 | grep 'I refs'
==112598== I refs:        2,363,427
```

The output is the same, and the count dropped from 3,752,915 to 2,363,427, to 63 percent.
The number between the `==` signs is valgrind's process id and changes every run. Ask GCC
what it did with the profile and it says so:

```console
$ gcc -std=c23 -O2 -fprofile-use -fopt-info-optimized main.c -o prog 2>&1 | head -7
main.c:31:5: optimized:   Inlining printf/8 into main/19 (always_inline).
main.c:29:18: optimized:  Inlining classify/18 into main/19.
main.c:29:9: optimized: Indirect call -> direct call _3 => on_small (will resolve by ipa-profile)
main.c:29:9: optimized: Indirect call -> direct call _3 => on_medium (will resolve by ipa-profile)
main.c:29:9: optimized: Indirect call -> direct call _3 => on_huge (will resolve by ipa-profile)
main.c:29:9: optimized:  Inlined on_small/21 into main/19 which now has time 2900694.000000 and size 34, net change of +1.
main.c:25:23: optimized: loop unrolled 3 times (header execution count 200000)
```

The `printf` line comes from Ubuntu's `_FORTIFY_SOURCE` and happens in every `-O2` build.
The rest is the profile at work. It showed which handlers the call through `handlers[...]`
reaches, so GCC turned the indirect call into direct calls to each one, then inlined
`on_small`, the target of about 97 percent of the calls, into the loop. The last line says
it unrolled the loop, which it does for a loop the profile proves hot. In the finished
loop, the common packet is a load, an add and a store to `handled[SMALL]`, with no call at
all. Nothing in the source says 97 percent. That number lives in the input data, which
only a run can reveal.

PGO has two limits worth stating. A profile is only as good as the run that made it. If
the training input is not like production, the compiler optimizes the wrong path, which can
make things slower than no profile. And the profile is tied to the source. After you edit
the code the old profile no longer matches, so the workflow has to be a build step you
rerun. Clang does the same job with `-fprofile-instr-generate` and `-fprofile-instr-use`,
plus an `llvm-profdata merge` step between them.

```quiz
id: pgo-steps
question: "Which sequence is the PGO workflow with GCC?"
options:
  - text: "Build with -fprofile-generate, run on representative input, rebuild with -fprofile-use."
    correct: true
    why: "The instrumented run records which branches and calls are hot, and the final build reads that record."
  - text: "Build once with -fprofile-use and let the compiler guess the profile."
    why: "-fprofile-use reads a profile file. Without a previous instrumented run there is nothing to read."
  - text: "Build with -fprofile-use first, then run it to produce the profile."
    why: "The order is reversed. -fprofile-generate makes the instrumented binary, and -fprofile-use consumes its output."
  - text: "Run valgrind on the program and give its output to the compiler."
    why: "Valgrind output is not a compiler profile. GCC reads the .gcda files its own instrumented build wrote."
explain: "PGO is generate, run, use. The instrumented binary writes .gcda files when it exits, and the final build reads them to decide inlining and layout."
```

```quiz
id: pgo-trace
question: "A build runs `gcc -O2 -fprofile-generate a.c -o app`, then `./app`, then `gcc -O2 -fprofile-use a.c -o app2`. Is the profile used?"
options:
  - text: "No. The profile file is named after the output, `app-a.gcda`, and the last build looks for `app2-a.gcda`, so GCC warns it found no data."
    correct: true
    why: "Reusing the same -o name for the generate and use builds is what makes the files line up."
  - text: "Yes, because GCC finds any .gcda in the directory."
    why: "It looks for the file by the output name. A different -o means a different expected name."
  - text: "Yes, because -fprofile-use is recorded in the executable app."
    why: "The profile lives in the .gcda file, not the executable."
  - text: "No, because -fprofile-use cannot be used with -O2."
    why: "It works with -O2. The problem is the missing data file for app2."
explain: "GCC names the profile after the output file. Using a different -o for the second build means it looks for a file that was never written, so it builds without a profile."
```

## Make the build do the work

The task is the hash project above. You will not change a line of C. The only edit is the
build configuration, and the check proves it worked by counting.

```task
id: lto-hash
title: Turn on LTO with a cflags file
goal: |
  In `~/lab/performance/hash`, `main.c` calls `fnv_step` from `fnv.c` once per byte, and
  `cy-count` reports a little over 2 million instructions. Do not edit any `.c` or `.h`
  file.
  Add a file called `cflags` containing `-flto`, so the build lets the compiler inline
  across the two files.

  The first check requires the `fnv_step` call to be gone from the linked program.
  The second runs the program and requires the same hash, and an instruction count under
  70 percent of the baseline copy in `ref/`.
hints:
  - "`cy-count` reads extra compiler flags from a file named `cflags` in the project folder."
  - "`echo -flto > cflags` writes it, and `cy-count .` then shows the new total."
  - "`objdump -d --no-show-raw-insn prog | grep fnv_step` shows any call to `fnv_step` left in the program `cy-count` built."
folder: /home/learner/lab/performance/hash
setup: |
  d=/home/learner/lab/performance/hash
  mkdir -p $d/ref
  [ -f $d/fnv.h ] || cat > $d/fnv.h <<'C'
  #ifndef FNV_H
  #define FNV_H

  #include <stdint.h>

  uint32_t fnv_step(uint32_t h, unsigned char byte);

  #endif
  C
  [ -f $d/fnv.c ] || cat > $d/fnv.c <<'C'
  #include "fnv.h"

  uint32_t fnv_step(uint32_t h, unsigned char byte) {
      return (h ^ byte) * 16777619u;
  }
  C
  [ -f $d/main.c ] || cat > $d/main.c <<'C'
  #include <stdio.h>
  #include "fnv.h"

  int main(void) {
      unsigned char buf[4096];
      for (int i = 0; i < 4096; i++)
          buf[i] = (unsigned char)(i * 7);

      uint32_t h = 2166136261u;
      for (int pass = 0; pass < 50; pass++)
          for (int i = 0; i < 4096; i++)
              h = fnv_step(h, buf[i]);
      printf("%08x\n", h);
      return 0;
  }
  C
  for f in fnv.h fnv.c main.c; do [ -f $d/ref/$f ] || cp $d/$f $d/ref/$f; done
checks:
  - name: the call to fnv_step is gone from the program
    run: |
      d=/home/learner/lab/performance/hash
      cy-count $d >/dev/null
      objdump -d --no-show-raw-insn $d/prog | grep -c '<fnv_step>$'
    expect: "0"
  - name: same hash, far fewer instructions
    run: |
      d=/home/learner/lab/performance/hash
      out=$(cy-run $d)
      [ "$out" = "127cfdc5" ] || { echo "wrong hash: $out"; exit 0; }
      a=$(cy-count $d)
      b=$(cy-count $d/ref)
      [ $((a * 10)) -lt $((b * 7)) ] && echo ok || echo "instructions: $a, baseline: $b"
    expect: ok
solution: |
  cd /home/learner/lab/performance/hash
  echo "-flto" > cflags
  cy-count .
```

````mistakes
Mistyping the flag in `cflags`. The grader reads the file as compiler flags, and a flag
the compiler does not know stops the build:

```console
$ echo "-flot" > cflags
$ cy-count .
build failed: error
```

The message is short because `cy-count` hides the compiler's output. Run the compiler
yourself to see which flag it rejects:

```console
$ gcc -std=c23 -O2 -flot fnv.c main.c
gcc: error: unrecognized command-line option '-flot'; did you mean '-flto'?
```

Reusing a different output name between the generate and use builds of PGO. GCC names the
profile after the output, so the second build looks for a file that does not exist and
tells you so:

```console
$ gcc -std=c23 -O2 -fprofile-use main.c -o tuned
main.c: In function 'main':
main.c:33:1: warning: '/home/learner/lab/performance/pgo/tuned-main.gcda' profile count data file not found [-Wmissing-profile]
   33 | }
      | ^
```

The build still succeeds, which is what makes this easy to miss. You get a program built
with no profile at all. Keep `-o prog` the same in both builds, or give `-fprofile-use`
an explicit path.

Training on the wrong input. A profile from a run where most packets are huge would make
the compiler favour the huge path, and the real traffic, mostly small, would run the
slower code. Profile with the workload you ship.
````
