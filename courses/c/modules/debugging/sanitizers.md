---
id: sanitizers
title: The sanitizers
summary: "Build a program with its mistakes wired to explode: UBSan for undefined operations, TSan for data races, MSan for uninitialized reads, alongside the ASan and LeakSanitizer you already met, and read the report each one prints."
minutes: 20
objectives:
  - Build with UBSan, TSan and MSan, and read the report each prints
  - Say which sanitizer catches which bug class, and which cannot run together
  - Know why the graders use ASan, UBSan and valgrind but not MSan
sources:
  - title: "UndefinedBehaviorSanitizer documentation"
    url: https://clang.llvm.org/docs/UndefinedBehaviorSanitizer.html
  - title: "ThreadSanitizer documentation"
    url: https://clang.llvm.org/docs/ThreadSanitizer.html
  - title: "GCC: Program instrumentation options"
    url: https://gcc.gnu.org/onlinedocs/gcc/Instrumentation-Options.html
resources:
  - title: "MemorySanitizer documentation"
    url: https://clang.llvm.org/docs/MemorySanitizer.html
    kind: reference
    note: The uninitialized-read detector, and why it needs an instrumented standard library.
  - title: "AddressSanitizer documentation"
    url: https://clang.llvm.org/docs/AddressSanitizer.html
    kind: reference
    note: The memory-error detector the graders build on, met first in the memory module.
---

A *sanitizer* is extra code the compiler builds into your program so that a specific class
of bug, instead of silently corrupting a result, stops the program or reports itself
precisely, with the kind of error, the address and the stack trace. You met two in
[[memory-and-lifetimes]], AddressSanitizer for out-of-bounds accesses and use after free,
and LeakSanitizer, built into it, for leaks. This lesson completes the set. There is one
sanitizer per class of bug, each a compiler flag, and the skill is the same for all of
them. Read the report's first words, then follow its stack traces to the line. You turn one
on by compiling and linking with `-fsanitize=<name>`, and `-g` for line numbers.

The runs below come from the sandbox on an Apple silicon Mac, so the addresses are Arm64
ones. Each program is saved as `main.c` in a directory called `san`.

## UBSan: undefined operations

Some C operations are neither out-of-bounds accesses nor uses after free. They are simply
undefined, such as signed integer overflow, shifting by too many bits or dereferencing a
misaligned pointer. These compute a garbage value or get silently optimized away, with no
crash to point at. *UndefinedBehaviorSanitizer*, or UBSan, `-fsanitize=undefined`, makes
each one report itself:

```c
#include <stdio.h>
#include <limits.h>

int main(void) {
    int shift = 40;
    int x = INT_MAX;
    int y = x + 1;                 /* signed overflow: undefined */
    printf("%d %d\n", y, 1 << shift);   /* shift past the width: undefined */
    return 0;
}
```

```console
$ gcc -g -fsanitize=undefined main.c -o prog && ./prog
main.c:7:9: runtime error: signed integer overflow: 2147483647 + 1 cannot be represented in type 'int'
main.c:8:28: runtime error: shift exponent 40 is too large for 32-bit type 'int'
-2147483648 256
```

Each line names the file, the position and the exact rule broken. Unlike ASan, UBSan by
default reports and keeps going, which is why the garbage results still print afterward.
Clang finds the same two problems and adds a `SUMMARY` line for each. It reports the
overflow at column 15, the `+` operator, where GCC pointed at the variable `y` in column 9:

```console
$ clang -g -fsanitize=undefined main.c -o prog && ./prog
main.c:7:15: runtime error: signed integer overflow: 2147483647 + 1 cannot be represented in type 'int'
SUMMARY: UndefinedBehaviorSanitizer: undefined-behavior main.c:7:15
main.c:8:28: runtime error: shift exponent 40 is too large for 32-bit type 'int'
SUMMARY: UndefinedBehaviorSanitizer: undefined-behavior main.c:8:28
-2147483648 256
```

ASan and UBSan work together, as `-fsanitize=address,undefined`, and that pair is what the
course's `cy-test` grader builds with, so a test that trips either one fails.

## TSan: data races

When two threads touch the same memory and at least one writes, with nothing ordering them,
the result is a *data race*, which is undefined and invisible in most test runs, because
the timing has to line up. *ThreadSanitizer*, or TSan, `-fsanitize=thread`, watches every
memory access and the synchronization between threads, and reports a race the first time
it can happen:

```c
#include <stdio.h>
#include <pthread.h>

static int counter = 0;

static void *bump(void *arg) {
    (void)arg;
    for (int i = 0; i < 100000; i++) counter++;   /* unsynchronized */
    return NULL;
}

int main(void) {
    pthread_t a, b;
    pthread_create(&a, NULL, bump, NULL);
    pthread_create(&b, NULL, bump, NULL);
    pthread_join(a, NULL);
    pthread_join(b, NULL);
    printf("counter = %d\n", counter);
    return 0;
}
```

```console
$ gcc -g -fsanitize=thread main.c -o prog -lpthread && ./prog
==================
WARNING: ThreadSanitizer: data race (pid=21900)
  Read of size 4 at 0xaaaac99b0014 by thread T2:
    #0 bump /home/learner/san/main.c:8 (prog+0xb5c) (BuildId: 67b507d46ef91be826d3b28af4d8993f9122b90e)

  Previous write of size 4 at 0xaaaac99b0014 by thread T1:
    #0 bump /home/learner/san/main.c:8 (prog+0xb78) (BuildId: 67b507d46ef91be826d3b28af4d8993f9122b90e)

  Location is global 'counter' of size 4 at 0xaaaac99b0014 (prog+0x20014)

  Thread T2 (tid=21903, running) created by main thread at:
    #0 pthread_create ../../../../src/libsanitizer/tsan/tsan_interceptors_posix.cpp:1078 (libtsan.so.2+0x5e83c) (BuildId: 92f14145646a32a217effb45501763763addc1bd)
    #1 main /home/learner/san/main.c:15 (prog+0xc2c) (BuildId: 67b507d46ef91be826d3b28af4d8993f9122b90e)

  Thread T1 (tid=21902, running) created by main thread at:
    #0 pthread_create ../../../../src/libsanitizer/tsan/tsan_interceptors_posix.cpp:1078 (libtsan.so.2+0x5e83c) (BuildId: 92f14145646a32a217effb45501763763addc1bd)
    #1 main /home/learner/san/main.c:14 (prog+0xc10) (BuildId: 67b507d46ef91be826d3b28af4d8993f9122b90e)

SUMMARY: ThreadSanitizer: data race /home/learner/san/main.c:8 in bump
==================
…
ThreadSanitizer: reported 2 warnings
counter = 200000
```

The report pairs the two accesses that raced, a read by thread `T2` and a previous write by
thread `T1`, both at `counter++` on line 8, and it names the object, `global 'counter'`.
It also says where each thread was created, at lines 14 and 15. The second warning, cut
here, is the same race seen as two writes. TSan's report does not depend on luck. The total
came out right this time, 200000, yet the race was still reported, and the program exits
with status 66 instead of 0 to make the failure visible. The fix is to order the accesses,
with a mutex or an atomic, which the concurrency modules cover. TSan runs in this sandbox
because the node is privileged, and in a more restricted container it often cannot
start.

## MSan: reading uninitialized memory

*MemorySanitizer*, or MSan, `-fsanitize=memory`, catches the use of memory that was never
written, the same class of bug valgrind finds, but at a speed close to ASan's. It is
available only in Clang:

```c
#include <stdio.h>

int main(void) {
    int buf[4];                    /* never written */
    int total = 0;
    for (int i = 0; i < 4; i++) total += buf[i];   /* read before set */
    printf("%d\n", total);
    return 0;
}
```

```console
$ clang -g -fsanitize=memory main.c -o prog && ./prog
==21911==WARNING: MemorySanitizer: use-of-uninitialized-value
    #0 0xaaaae60fa05c in main /home/learner/san/main.c:7:5
    #1 0xffff99eb2f18 in __libc_start_call_main csu/../sysdeps/nptl/libc_start_call_main.h:59:16
    #2 0xffff99eb3058 in __libc_start_main csu/../csu/libc-start.c:360:3
    #3 0xaaaae605d7ac in _start (/home/learner/san/prog+0x3d7ac) (BuildId: cb4802610cefb3811c5b0417b7077828d442bb20)

SUMMARY: MemorySanitizer: use-of-uninitialized-value /home/learner/san/main.c:7:5 in main
Exiting
```

MSan reports where the undefined value is used, the call to `printf` on line 7, not where
it was read on line 6, and it stops the program there, so `printf` never runs. There is a
catch that keeps MSan out of the graders. To avoid false alarms it must see every byte's
history, including inside the libraries the program uses, so the Clang documentation asks
for all of them, even the C library, to be built with MSan too. With ordinary libraries, a
value that passes through uninstrumented code can be reported as uninitialized even when
it is fine. So treat MSan as a Clang-only tool for programs whose libraries you build
yourself, and rely on valgrind, which needs no rebuilt libraries, for uninitialized reads
in this course.

## One sanitizer per bug class

```text
 bug class                      tool            flag
 -----------------------------  --------------  ----------------------------
 out-of-bounds, use-after-free  ASan            -fsanitize=address
 leak (no pointer survives)     LSan            (inside -fsanitize=address)
 undefined operation            UBSan           -fsanitize=undefined
 data race between threads      TSan            -fsanitize=thread
 read of uninitialized memory   MSan (Clang)    -fsanitize=memory
 uninitialized reads + leaks    valgrind        (no rebuild; run under it)
```

ASan and UBSan combine freely and are the course default. The three heavy memory
sanitizers, ASan, TSan and MSan, each lay out memory their own way, so you can run only one
of them at a time, and if you ask for two the compiler refuses. Between ASan with UBSan for
memory and undefined behaviour, and valgrind for uninitialized reads, the graders cover the
bugs this course meets.

## Check yourself

```quiz
id: which-sanitizer-race
question: A program's two threads increment the same global with no lock, and the total comes out wrong only sometimes. Which sanitizer names the bug?
options:
  - text: "ThreadSanitizer, `-fsanitize=thread`, which reports a data race between the two accesses."
    correct: true
    why: TSan tracks the ordering between threads and flags the unsynchronized read and write.
  - text: "AddressSanitizer, as a heap-buffer-overflow."
    why: There is no out-of-bounds access. The bug is unsynchronized sharing, which ASan does not track.
  - text: "UBSan, as signed overflow."
    why: The arithmetic is fine. The problem is the race, which is TSan's job.
  - text: "LeakSanitizer."
    why: Nothing leaks, and the memory is a global touched by two threads.
explain: "A data race, two threads accessing one object with at least one write and no ordering, is exactly what ThreadSanitizer detects. The other tools watch different classes of bug."
```

```quiz
id: ubsan-keeps-going
question: "Under UBSan a program prints `runtime error: signed integer overflow …` and then prints a result anyway. Why does it not stop like an ASan crash?"
options:
  - text: UBSan by default reports the undefined operation and continues, and the operation still produced some value, which then prints.
    correct: true
    why: UBSan's default is to report and continue, unlike ASan, which halts on a memory error.
  - text: The overflow was fine after all, so the program was right to continue.
    why: Signed overflow is undefined, and UBSan flagged a real bug and chose to continue.
  - text: The report came from a previous run still buffered.
    why: It is from this run, printed the moment the overflow executed.
  - text: UBSan only warns at compile time, so run time is unaffected.
    why: UBSan adds checks that run with the program, and the message appears as the operation executes.
explain: "UBSan defaults to reporting and continuing, so you may see several reports and the garbage values they produced. ASan, by contrast, halts at the first memory error."
```

```quiz
id: msan-why-not-graded
question: Why do the graders use valgrind rather than MemorySanitizer to catch uninitialized reads?
options:
  - text: MSan needs the whole program, including its libraries, built with MSan, or it can report fine values as uninitialized, while valgrind needs no rebuilt libraries.
    correct: true
    why: Values that pass through uninstrumented library code can get flagged, so MSan is impractical with the system's ordinary libraries.
  - text: MSan cannot detect uninitialized reads at all.
    why: It can, and well. The obstacle is that it needs instrumented libraries to avoid false reports.
  - text: valgrind is faster than MSan.
    why: MSan is faster, and the reason is the need for instrumented libraries, not speed.
  - text: MSan works only on data races.
    why: That is TSan, and MSan targets uninitialized reads.
explain: "MSan must track whether every byte is defined, including inside libraries, so it needs them built with it. With ordinary libraries it can raise false reports, which is why the course relies on valgrind for uninitialized reads."
```

## Build it yourself

```task
id: clean-under-asan
title: Make a checksum clean under the sanitizers
goal: |
  `~/lab/debugging/checksum` sums the bytes of a packet, but `checksum` in `checksum.c`
  reads one byte past the array. `cy-run` happens to print the right total, so the bug
  hides, but `cy-test` builds with ASan and UBSan and the read is caught. Fix the loop
  bound so the function reads only the `n` bytes it was given, and `cy-test` reports `ok`.
hints:
  - "A loop with `i <= n` makes `n + 1` iterations, reading `data[n]`, one past the last valid index."
  - "Indices `0` to `n - 1` are the valid ones, so the condition should be `i < n`."
folder: /home/learner/lab/debugging/checksum
setup: |
  mkdir -p /home/learner/lab/debugging/checksum
  [ -f /home/learner/lab/debugging/checksum/checksum.h ] || cat > /home/learner/lab/debugging/checksum/checksum.h <<'H'
  #ifndef CHECKSUM_H
  #define CHECKSUM_H
  #include <stddef.h>
  unsigned checksum(const unsigned char *data, size_t n);
  #endif
  H
  [ -f /home/learner/lab/debugging/checksum/main.c ] || cat > /home/learner/lab/debugging/checksum/main.c <<'M'
  #include <stdio.h>
  #include "checksum.h"
  int main(void) {
      unsigned char pkt[4] = { 10, 20, 30, 40 };
      printf("sum = %u\n", checksum(pkt, 4));
      return 0;
  }
  M
  [ -f /home/learner/lab/debugging/checksum/checksum.c ] || cat > /home/learner/lab/debugging/checksum/checksum.c <<'C'
  #include "checksum.h"

  unsigned checksum(const unsigned char *data, size_t n) {
      unsigned s = 0;
      for (size_t i = 0; i <= n; i++)   /* bug: <= reads data[n], one past */
          s += data[i];
      return s;
  }
  C
checks:
  - name: the checksum is clean under ASan and UBSan
    run: |
      cy-test /home/learner/lab/debugging/checksum <<'T'
      #include <cy/assert.h>
      #include "checksum.h"
      CY_TEST(sums) {
          unsigned char pkt[4] = { 10, 20, 30, 40 };
          CY_ASSERT_EQ(checksum(pkt, 4), 100u);
          unsigned char one[1] = { 7 };
          CY_ASSERT_EQ(checksum(one, 1), 7u);
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/debugging/checksum
  cat > checksum.c <<'C'
  #include "checksum.h"

  unsigned checksum(const unsigned char *data, size_t n) {
      unsigned s = 0;
      for (size_t i = 0; i < n; i++)
          s += data[i];
      return s;
  }
  C
  cy-build .
```

````mistakes
The three heavy memory sanitizers cannot share a build, because each lays out memory its
own way. Ask for two, and the compiler stops before it starts. GCC says:

```console
$ gcc -g -fsanitize=address,thread main.c -o prog
cc1: error: '-fsanitize=thread' is incompatible with '-fsanitize=address'
```

Clang says the same thing in its own words:

```console
$ clang -g -fsanitize=address,thread main.c -o prog
clang: error: invalid argument '-fsanitize=address' not allowed with '-fsanitize=thread'
```

Run one at a time, ASan with UBSan for a pass over memory and undefined behaviour, then TSan
for a pass over threading. UBSan is the exception. It adds checks without changing the
memory layout, so it can join any of them.
````
