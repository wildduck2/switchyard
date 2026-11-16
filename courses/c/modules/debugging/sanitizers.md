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

A **sanitizer** is instrumentation the compiler weaves into your program so that a
specific class of bug, instead of silently corrupting a result, stops the program and
prints a precise report: the kind of error, the address, and the stack trace. You met two
in [[memory-and-lifetimes]]: AddressSanitizer for out-of-bounds and use-after-free, and
LeakSanitizer (built into it) for leaks. This lesson completes the set. There is one
sanitizer per bug class, each a compiler flag, and the skill is the same for all of them:
read the report's first word, then follow its stack traces to the line. You turn one on
by compiling and linking with `-fsanitize=<name>` and `-g` for line numbers.

## UBSan: undefined operations

Some C operations are not out-of-bounds or use-after-free, they are simply *undefined*:
signed integer overflow, shifting by too many bits, dereferencing a misaligned pointer.
These compute a garbage value or get silently optimized away, with no crash to point at.
**UndefinedBehaviorSanitizer** (UBSan), `-fsanitize=undefined`, makes each one announce
itself:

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
main.c:6:9: runtime error: signed integer overflow: 2147483647 + 1 cannot be represented in type 'int'
main.c:7:28: runtime error: shift exponent 40 is too large for 32-bit type 'int'
-2147483648 256
```

Each line names the file, the position, and the exact rule broken. Unlike ASan, UBSan by
default reports and keeps going, which is why the garbage results still print after.
Clang finds the same two problems and adds a `SUMMARY` line for each, and reports the
overflow at a different column because it points at the operator rather than the operand:

```console
$ clang -g -fsanitize=undefined main.c -o prog && ./prog
main.c:6:15: runtime error: signed integer overflow: 2147483647 + 1 cannot be represented in type 'int'
SUMMARY: UndefinedBehaviorSanitizer: undefined-behavior main.c:6:15
main.c:7:28: runtime error: shift exponent 40 is too large for 32-bit type 'int'
SUMMARY: UndefinedBehaviorSanitizer: undefined-behavior main.c:7:28
```

ASan and UBSan work together, `-fsanitize=address,undefined`, and that pairing is what the
course's `cy-test` grader builds with, so a test that trips either one fails.

## TSan: data races

When two threads touch the same memory and at least one writes, with nothing ordering
them, the result is a **data race**: undefined, and invisible in most test runs because
the timing has to line up. **ThreadSanitizer** (TSan), `-fsanitize=thread`, watches every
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
WARNING: ThreadSanitizer: data race (pid=13463)
  Read of size 4 at 0x5619bd58e014 by thread T2:
    #0 bump /home/learner/cap/ts/main.c:6 (prog+0x129d)

  Previous write of size 4 at 0x5619bd58e014 by thread T1:
    #0 bump /home/learner/cap/ts/main.c:6 (prog+0x12b5)

  Location is global 'counter' of size 4 at 0x5619bd58e014 (prog+0x4014)

SUMMARY: ThreadSanitizer: data race /home/learner/cap/ts/main.c:6 in bump
```

The report pairs the two accesses that raced: a read by thread `T2` and a previous write
by thread `T1`, both at `counter++` on line 6, and it names the object (`global
'counter'`). The fix is to order the accesses, with a mutex or an atomic, which the
concurrency modules cover. TSan runs in this sandbox because the node is privileged; on a
locked-down container it often cannot start.

## MSan: reading uninitialized memory

**MemorySanitizer** (MSan), `-fsanitize=memory`, catches a read of memory that was never
written, the same class valgrind finds, but at ASan-like speed. It is **Clang only**:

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
==13486==WARNING: MemorySanitizer: use-of-uninitialized-value
    #0 0x5570bd4de79e in main /home/learner/cap/ms/main.c:6:5
SUMMARY: MemorySanitizer: use-of-uninitialized-value /home/learner/cap/ms/main.c:6:5 in main
```

There is a catch that keeps MSan out of the graders: to avoid false alarms it must see
*every* byte's history, including inside the C library, so a correct run needs a
standard library built with MSan too. With the ordinary system libc, a value that passes
through a library function gets reported as uninitialized even when it is fine. So treat
MSan as a Clang-only tool you reach for on a self-built stdlib, and rely on valgrind,
which needs no instrumented libc, for uninitialized reads in this course.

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
sanitizers, ASan, TSan and MSan, each rewrite memory layout their own way, so you can run
only one of them at a time: ask for two and the compiler refuses. Between ASan+UBSan for
memory and undefined behaviour and valgrind for uninitialized reads, the graders cover the
bugs this course meets.

## Check yourself

```quiz
id: which-sanitizer-race
question: A program's two threads increment the same global with no lock, and the total comes out wrong only sometimes. Which sanitizer names the bug?
options:
  - text: "ThreadSanitizer (`-fsanitize=thread`), which reports a data race between the two accesses."
    correct: true
    why: TSan tracks inter-thread ordering and flags the unsynchronized read and write.
  - text: "AddressSanitizer, as a heap-buffer-overflow."
    why: There is no out-of-bounds access; the bug is unsynchronized sharing, which ASan does not track.
  - text: "UBSan, as signed overflow."
    why: The arithmetic is fine; the problem is the race, which is TSan's domain.
  - text: "LeakSanitizer."
    why: Nothing leaks; the memory is a global touched by two threads.
explain: "A data race, two threads accessing one object with at least one write and no ordering, is exactly what ThreadSanitizer detects. The other tools watch different bug classes."
```

```quiz
id: ubsan-keeps-going
question: "Under UBSan a program prints `runtime error: signed integer overflow …` and then prints a result anyway. Why does it not stop like an ASan crash?"
options:
  - text: UBSan by default reports the undefined operation and continues; the operation still produced some value, which then prints.
    correct: true
    why: UBSan's default is report-and-continue, unlike ASan which halts on a memory error.
  - text: The overflow was actually fine, so the program was right to continue.
    why: Signed overflow is undefined; UBSan flagged a real bug and merely chose to continue.
  - text: The report came from a previous run still buffered.
    why: It is from this run, printed the moment the overflow executed.
  - text: UBSan only warns at compile time, so run time is unaffected.
    why: UBSan instruments run time; the message is produced as the operation executes.
explain: "UBSan defaults to reporting and continuing, so you may see several reports and the garbage values they produced. ASan, by contrast, halts at the first memory error."
```

```quiz
id: msan-why-not-graded
question: Why do the graders use valgrind rather than MemorySanitizer to catch uninitialized reads?
options:
  - text: MSan needs the whole program, including the C library, built with MSan, or it falsely reports fine values as uninitialized; valgrind needs no instrumented libc.
    correct: true
    why: Without an instrumented stdlib, values that pass through libc get flagged, so MSan is impractical on the system libc.
  - text: MSan cannot detect uninitialized reads at all.
    why: It can, and well; the obstacle is that it needs an instrumented standard library to avoid false positives.
  - text: valgrind is faster than MSan.
    why: MSan is faster; the reason is the instrumented-libc requirement, not speed.
  - text: MSan works only on data races.
    why: That is TSan; MSan targets uninitialized reads.
explain: "MSan must track every byte's definedness, including inside libc, so it needs a standard library built with it. On the ordinary system libc it raises false positives, which is why the course relies on valgrind for uninitialized reads."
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
  - "Indices `0` to `n - 1` are the valid ones; the condition should be `i < n`."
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
own way. Ask for two and the compiler stops before it even starts:

```console
$ gcc -g -fsanitize=address,thread main.c -o prog
cc1: error: '-fsanitize=thread' is incompatible with '-fsanitize=address'
```

Run one at a time: ASan (with UBSan) for a memory or undefined-behaviour pass, then TSan
for a threading pass. UBSan is the exception, it adds checks without changing memory
layout, so it rides along with any of them.
````
