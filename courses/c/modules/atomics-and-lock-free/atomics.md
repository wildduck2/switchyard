---
id: atomics
title: "C11 atomics"
summary: "Replace a racy shared counter with atomic_long and atomic_fetch_add, see the lock-prefixed instruction it becomes, and learn which operations are atomic and which only look it."
minutes: 20
objectives:
  - "Make a shared counter exact with an atomic type and an atomic read-modify-write"
  - "Read the lock-prefixed instruction an atomic operation compiles to"
  - "Tell one atomic operation apart from two atomic operations in a row"
sources:
  - title: "N3220: 7.17 Atomics <stdatomic.h>"
    url: https://www.open-std.org/jtc1/sc22/wg14/www/docs/n3220.pdf
  - title: "cppreference: Atomic operations library (C)"
    url: https://en.cppreference.com/w/c/atomic
  - title: "Clang: ThreadSanitizer"
    url: https://clang.llvm.org/docs/ThreadSanitizer.html
resources:
  - title: "GCC: __atomic built-ins"
    url: https://gcc.gnu.org/onlinedocs/gcc/_005f_005fatomic-Builtins.html
    kind: reference
    note: The compiler's own atomic primitives, which the <stdatomic.h> macros expand to.
---

Four worker threads each count the packets they classify and add them to one shared total.
[[threads-and-synchronization]] fixed that with a mutex: correct, but every increment takes a
lock, and a thread that holds the lock and gets descheduled stops all the others. For a single
number there is something cheaper. The processor can add to memory as one indivisible step, and
C11 gives you a way to ask for it: **atomics**. This module is about what atomics guarantee, what
they cost, and the data structures you can build when you trust them.

## The race, once more

Here is the failure first, so the fix has something to fix. Four threads each add 1 to one `long`
a million times.

```c
#include <stdio.h>
#include <pthread.h>

#define NT 4
#define PER 1000000

static long hits;                       /* shared, plain */

static void *count(void *arg) {
    (void)arg;
    for (int i = 0; i < PER; i++) hits++;
    return NULL;
}

int main(void) {
    pthread_t th[NT];
    for (int t = 0; t < NT; t++) pthread_create(&th[t], NULL, count, NULL);
    for (int t = 0; t < NT; t++) pthread_join(th[t], NULL);
    printf("hits = %ld (expected %d)\n", hits, NT * PER);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra race.c -o race -lpthread
$ ./race
hits = 1667382 (expected 4000000)
$ ./race
hits = 1576861 (expected 4000000)
$ ./race
hits = 1736774 (expected 4000000)
```

More than half the increments vanished, and the answer changes every run. `hits++` is three
steps (load, add, store) and two threads can both load the same value, both add one, and both
store the same result: one increment is lost. In C this is also **undefined behavior**: two
threads touching one object, at least one writing, with no synchronization is a **data race**,
and the standard gives a program with a data race no meaning at all.

## An atomic type

An **atomic object** is one whose reads and writes happen as indivisible operations: no other
thread can observe it half-written or slip between the steps of an update. `<stdatomic.h>` gives
a typedef for each integer type, such as `atomic_int`, `atomic_long` and `atomic_bool`, and the
`_Atomic(T)` qualifier for any type. You operate on them through functions that take a pointer.
The one that fixes the counter is **`atomic_fetch_add`**: it adds to the object and returns the
value it held before, as a single step.

```c
#include <stdio.h>
#include <stdatomic.h>
#include <pthread.h>

#define NT 4
#define PER 1000000

static atomic_long hits;

static void *count(void *arg) {
    (void)arg;
    for (int i = 0; i < PER; i++) atomic_fetch_add(&hits, 1);
    return NULL;
}

int main(void) {
    pthread_t th[NT];
    for (int t = 0; t < NT; t++) pthread_create(&th[t], NULL, count, NULL);
    for (int t = 0; t < NT; t++) pthread_join(th[t], NULL);
    printf("hits = %ld (expected %d)\n", atomic_load(&hits), NT * PER);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra atom.c -o atom -lpthread
$ ./atom
hits = 4000000 (expected 4000000)
$ ./atom
hits = 4000000 (expected 4000000)
$ ./atom
hits = 4000000 (expected 4000000)
```

Exactly 4,000,000, every run, with no lock anywhere. The family has one function per kind of
update, all returning the old value: `atomic_fetch_add`, `atomic_fetch_sub`, `atomic_fetch_or`,
`atomic_fetch_and`, `atomic_fetch_xor`. Alongside them are `atomic_load`, `atomic_store`,
`atomic_exchange` (store a new value, return the old one) and
`atomic_compare_exchange_strong`, which the lock-free stack lesson builds on. For a type that
is not an integer there is **`atomic_flag`**, a single boolean the standard guarantees is
always lock free, which the spinlock lesson uses.

## What the hardware does

An atomic operation is not magic; it is an instruction. `cy-asm` compiles a file and prints the
x86-64 assembly (in Intel syntax, as [[c-and-assembly]] showed), so you can compare a plain
increment with an atomic one:

```c
#include <stdatomic.h>

long plain_bump(long *p)         { return (*p)++; }
long atomic_bump(atomic_long *p) { return atomic_fetch_add(p, 1); }
void atomic_inc(atomic_long *p)  { atomic_fetch_add(p, 1); }
```

```console
$ cy-asm add.c | grep -v '^#\|^\.L\|-- End\|note.GNU'
plain_bump:                             # @plain_bump
	mov	rax, qword ptr [rdi]
	lea	rcx, [rax + 1]
	mov	qword ptr [rdi], rcx
	ret
atomic_bump:                            # @atomic_bump
	mov	eax, 1
	lock		xadd	qword ptr [rdi], rax
	ret
atomic_inc:                             # @atomic_inc
	lock		inc	qword ptr [rdi]
	ret
```

`plain_bump` is the three steps spelled out: a `mov` to load, a `lea` to add, a `mov` to store.
`atomic_bump` is one instruction, `xadd` (exchange and add), with a **`lock` prefix**: the
prefix tells the core to hold the cache line exclusively for the whole read-modify-write, so no
other core can touch it in between. When you throw the return value away the compiler picks the
shorter `lock inc`. That is the whole trick: the hardware does the indivisible part, and C
exposes it as a function. The instruction is not free (it waits for the line and for earlier
stores to drain), which is why a counter that every thread hammers is still a bottleneck, just a
cheaper one than a mutex.

## Atomic does not mean lock free

Whether an atomic type is a single instruction depends on its size. The macros
`ATOMIC_LONG_LOCK_FREE` and friends say so at compile time (`2` means always), and
`atomic_is_lock_free` asks at run time:

```console
$ gcc -std=c23 -Wall -Wextra info.c -o info
/usr/bin/x86_64-linux-gnu-ld.bfd: /tmp/ccAwWyvQ.o: in function `main':
info.c:(.text+0x73): undefined reference to `__atomic_is_lock_free'
collect2: error: ld returned 1 exit status
$ gcc -std=c23 -Wall -Wextra info.c -o info -latomic
$ ./info
ATOMIC_LONG_LOCK_FREE   = 2
ATOMIC_POINTER_LOCK_FREE = 2
atomic_long lock free:   1
32-byte struct lock free: 0
```

An 8-byte `atomic_long` is one instruction. An `_Atomic` 32-byte struct is still correct, but no
instruction can do it, so the compiler calls into **libatomic**, which guards it with a hidden
lock: the link error is the compiler telling you it needed that library. Atomic gives you
correctness for any type; **lock free** gives you the speed, and only for sizes the hardware
supports, typically up to 8 bytes, or 16 with a wide instruction.

## Two atomic operations are not one

The most common atomics mistake is not forgetting them; it is using them in pairs. This loop
does the increment as a separate load and store, both atomic:

```c
for (int i = 0; i < PER; i++) atomic_store(&hits, atomic_load(&hits) + 1);
```

```console
$ ./split
hits = 2153353 (expected 4000000)
$ ./split
hits = 2526138 (expected 4000000)
```

There is no data race here and no undefined behavior, yet the total is wrong. Each call is
atomic, but nothing keeps another thread from running *between* the load and the store, so both
threads read the same value and write the same result. The race moved from the memory access to
the logic. The rule: a read-modify-write has to be one atomic operation, and the library has one
for each common update. When none fits, `atomic_compare_exchange_strong` builds any update out
of a retry loop, which is exactly what two lessons from now does.

```quiz
id: atomic-pair
question: "A thread runs `atomic_store(&n, atomic_load(&n) + 1)` and so do three others, a million times each. What is the outcome?"
options:
  - text: "No data race and no undefined behavior, but the total is usually below the expected sum."
    correct: true
    why: "Each call is atomic, but another thread can run between the load and the store, so increments are lost."
  - text: "Exactly the expected sum, because every access is atomic."
    why: "Atomic accesses prevent torn values, not a gap between two separate operations."
  - text: "Undefined behavior, because the object is accessed from several threads."
    why: "Atomic accesses are exempt from the data-race rule; the bug is in the logic."
  - text: "A compile error, because the load and the store may not appear together."
    why: "It compiles cleanly; the compiler cannot know it is a lost-update pattern."
explain: "Atomic operations are indivisible one at a time. A read-modify-write must be a single operation such as atomic_fetch_add, or a compare-exchange loop."
```

```quiz
id: lock-prefix
question: "What does the `lock` prefix on `lock xadd qword ptr [rdi], rax` do?"
options:
  - text: "It makes the core own the cache line for the whole read-modify-write, so no other core can interleave."
    correct: true
    why: "That exclusive ownership is what turns three steps into one indivisible one."
  - text: "It takes a mutex from the operating system around the instruction."
    why: "There is no kernel involvement; the lock is in the hardware."
  - text: "It disables interrupts for every core until the instruction finishes."
    why: "Only the one cache line is held; other cores keep running."
  - text: "It marks the memory read-only for the other threads."
    why: "Other cores are not blocked from the whole page, only briefly from that line."
explain: "The prefix is hardware ownership of the cache line for one instruction. It is the atomicity, with no operating-system lock involved."
```

```quiz
id: trace-fetch-add
question: "`atomic_int n = 5; int a = atomic_fetch_add(&n, 3); int b = atomic_load(&n);` What are `a` and `b`?"
options:
  - text: "a is 5 and b is 8."
    correct: true
    why: "The fetch functions return the value held before the update; the load then sees the new 8."
  - text: "a is 8 and b is 8."
    why: "fetch_add returns the old value, not the new one."
  - text: "a is 5 and b is 5."
    why: "The add took effect; the later load sees 8."
  - text: "It is undefined, because n is read twice."
    why: "Two atomic operations on one object are well defined."
explain: "atomic_fetch_add returns what the object held before. A single thread sees 5 then 8."
```

## Build it yourself

The task is the module's running example: a packet counter shared by worker threads. The starter
keeps the total in a plain `long`, so it loses updates under contention.

```task
id: atomic-counter
title: A packet counter that never loses a count
goal: |
  In `~/lab/atomics-and-lock-free/counter`, `counter.c` keeps a running total in a plain
  `long`, so concurrent `counter_add` calls lose counts. Make it exact: the total after any
  number of threads each adding any amounts must equal the sum of everything added. Use an
  atomic type and one atomic read-modify-write, and no lock.
hints:
  - "Declare the total as `static atomic_long total;` and include `<stdatomic.h>`."
  - "`counter_add` is one call: `atomic_fetch_add(&total, n);`. `counter_get` is an `atomic_load`."
  - "`counter_reset` can use `atomic_store(&total, 0)`."
folder: /home/learner/lab/atomics-and-lock-free/counter
setup: |
  mkdir -p /home/learner/lab/atomics-and-lock-free/counter
  cd /home/learner/lab/atomics-and-lock-free/counter
  [ -f ldflags ] || printf -- '-lpthread\n' > ldflags
  [ -f counter.h ] || cat > counter.h <<'H'
  /* A packet counter shared by worker threads. */
  void counter_reset(void);
  void counter_add(long n);
  long counter_get(void);
  H
  [ -f counter.c ] || cat > counter.c <<'C'
  #include "counter.h"

  /* BUG: a plain long; concurrent adds lose updates. */
  static long total;

  void counter_reset(void) { total = 0; }
  void counter_add(long n) { total += n; }
  long counter_get(void) { return total; }
  C
  [ -f main.c ] || cat > main.c <<'M'
  #include <stdio.h>
  #include "counter.h"
  int main(void) {
      counter_reset();
      for (int i = 1; i <= 10; i++) counter_add(i);
      printf("total = %ld\n", counter_get());
      return 0;
  }
  M
checks:
  - name: the total is exact under eight competing threads
    run: |
      timeout 120 cy-test /home/learner/lab/atomics-and-lock-free/counter <<'T'
      #include <pthread.h>
      #include <cy/assert.h>
      #include "counter.h"
      static void *adder(void *arg) {
          long step = (long)arg;
          for (int i = 0; i < 300000; i++) counter_add(step);
          return NULL;
      }
      CY_TEST(exact_total) {
          pthread_t th[8];
          long want = 0;
          counter_reset();
          for (long t = 0; t < 8; t++) {
              want += 300000 * (t + 1);
              pthread_create(&th[t], NULL, adder, (void *)(t + 1));
          }
          for (int t = 0; t < 8; t++) pthread_join(th[t], NULL);
          CY_ASSERT_EQ(counter_get(), want);
      }
      CY_TEST(reset_clears) {
          counter_reset();
          counter_add(5);
          counter_add(7);
          CY_ASSERT_EQ(counter_get(), 12);
          counter_reset();
          CY_ASSERT_EQ(counter_get(), 0);
      }
      T
    expect: ok
  - name: the total is an atomic type, not a lock
    run: 'cd /home/learner/lab/atomics-and-lock-free/counter && grep -cE "atomic_long|_Atomic" counter.c; grep -c pthread_mutex counter.c; true'
    match: '[1-9][0-9]*\s+0'
solution: |
  cd /home/learner/lab/atomics-and-lock-free/counter
  cat > counter.c <<'C'
  #include <stdatomic.h>
  #include "counter.h"

  static atomic_long total;

  void counter_reset(void) { atomic_store(&total, 0); }
  void counter_add(long n) { atomic_fetch_add(&total, n); }
  long counter_get(void) { return atomic_load(&total); }
  C
  cy-build .
  cy-run .
```

````mistakes
Leaving a shared counter plain and trusting that "it is just an int" is the bug, and the
ThreadSanitizer finds it without waiting for a lost update. Build the racy program with
`-fsanitize=thread` and run it:

```console
$ gcc -std=c23 -g -O1 -fsanitize=thread race.c -o race_t -lpthread
$ ./race_t 2>&1 | head -14 | sed "s/ (BuildId: [0-9a-f]*)//"
==================
WARNING: ThreadSanitizer: data race (pid=79735)
  Write of size 8 at 0x555b42d37018 by thread T1:
    #0 count /home/learner/cap/a/race.c:11 (race_t+0x1297)

  Previous read of size 8 at 0x555b42d37018 by thread T2:
    #0 count /home/learner/cap/a/race.c:11 (race_t+0x126a)

  Location is global 'hits' of size 8 at 0x555b42d37018 (race_t+0x4018)

  Thread T1 (tid=79739, running) created by main thread at:
    #0 pthread_create ../../../../src/libsanitizer/tsan/tsan_interceptors_posix.cpp:1078 (libtsan.so.2+0x5cb02)
    #1 main /home/learner/cap/a/race.c:17 (race_t+0x12f9)
```

It names the object (`hits`), the two conflicting accesses (a write and a read on one line) and
the threads. Change `hits` to `atomic_long` and use `atomic_fetch_add`, and the same run prints
`hits = 4000000` and no warning. The sanitizer is why you can use it on real code: a race that
loses an update one run in a thousand is reported on the first.
````
