---
id: exit-and-threads
title: exit, atexit and threads
summary: "Register cleanup with atexit and know how exit, quick_exit and _Exit differ, then use <threads.h> for a portable thread and a mutex, and see why the counter needs the lock."
minutes: 20
objectives:
  - Register cleanup handlers with atexit and predict their LIFO order
  - Distinguish exit, quick_exit and _Exit by which handlers and buffers they run
  - Create and join threads with <threads.h>, and protect shared state with a mutex
sources:
  - title: "cppreference: atexit"
    url: https://en.cppreference.com/w/c/program/atexit
  - title: "cppreference: Concurrency support <threads.h>"
    url: https://en.cppreference.com/w/c/thread
  - title: "N3220 (C23 working draft): 7.26 Threads <threads.h>"
    url: https://www.open-std.org/jtc1/sc22/wg14/www/docs/n3220.pdf
resources:
  - title: "cppreference: quick_exit"
    url: https://en.cppreference.com/w/c/program/quick_exit
    kind: reference
    note: The exit variants and what each one runs, including at_quick_exit and _Exit.
  - title: "cppreference: mtx_lock"
    url: https://en.cppreference.com/w/c/thread/mtx_lock
    kind: reference
    note: The C mutex operations, with the mtx_plain, mtx_timed and mtx_recursive kinds.
---

A program that opens a log, takes a lock and buffers writes has to undo all of that when it
ends, and it can end from many places. The standard library turns "run this on the way out"
into a registry, `atexit`, and gives you several doors out that run different amounts of
cleanup. Then there is the other direction, doing more than one thing at once. C11 added a
small, portable threading interface in `<threads.h>`, optional for implementations but
provided by glibc since version 2.28, and with it comes the oldest concurrency bug, two
threads touching one variable. This lesson covers leaving a program cleanly and sharing data
between threads safely.

## atexit runs handlers last-registered-first

`atexit(f)` adds `f` to a list of functions to run when the program exits normally. The
order is LIFO, last in, first out, so the handler you registered last runs first. That
matches how resources nest, because the thing you acquired last is usually the thing you must
release first. `atexit.c` registers three:

```c
#include <stdio.h>
#include <stdlib.h>

static void close_log(void)   { puts("close_log"); }
static void flush_cache(void) { puts("flush_cache"); }
static void release_lock(void){ puts("release_lock"); }

int main(void) {
    atexit(close_log);         /* registered first, runs last */
    atexit(flush_cache);
    atexit(release_lock);      /* registered last, runs first */
    puts("main returning");
    return 0;                  /* the three handlers run now, in reverse order */
}
```

```console
$ gcc -std=c23 -Wall -Wextra atexit.c -o atexit
$ ./atexit
main returning
release_lock
flush_cache
close_log
```

`main` returning, or any call to `exit`, triggers the handlers in reverse order of
registration, so `release_lock` runs before `flush_cache`, which runs before `close_log`.
Returning from `main` is defined to be equivalent to calling `exit` with the returned value,
which is why the handlers run at all.

## Three ways out

Three functions end a program, and they differ in what they run on the way.

- `exit` runs the `atexit` handlers, flushes and closes the stdio streams, then ends. This is
  the normal, tidy exit.
- `quick_exit` runs a separate list registered with `at_quick_exit`, then ends through
  `_Exit`, without flushing stdio on glibc. It is for a fast shutdown that still needs a
  little cleanup.
- `_Exit` runs no handlers of either kind and, on glibc, does not flush stdio. It ends
  immediately. It is what a child process uses after `fork` to avoid running the parent's
  handlers twice, as the processes module shows.

`exits.c` takes the door to use as its argument:

```c
#include <stdio.h>
#include <stdlib.h>

/* Handlers print to stderr, which is unbuffered, so their output is not lost. */
static void at_normal(void) { fprintf(stderr, "at_normal ran (atexit)\n"); }
static void at_quick(void)  { fprintf(stderr, "at_quick ran (at_quick_exit)\n"); }

int main(int argc, char **argv) {
    (void)argc;
    atexit(at_normal);
    at_quick_exit(at_quick);
    fprintf(stderr, "calling %s\n", argv[1]);
    if (argv[1][0] == 'e') exit(0);         /* runs atexit handlers */
    if (argv[1][0] == 'q') quick_exit(0);   /* runs at_quick_exit handlers */
    _Exit(0);                               /* runs neither */
}
```

```console
$ gcc -std=c23 -Wall -Wextra exits.c -o exits
$ ./exits exit
calling exit
at_normal ran (atexit)
$ ./exits quick
calling quick
at_quick ran (at_quick_exit)
$ ./exits _Exit
calling _Exit
```

Each door runs its own list and no other. The handlers here print to `stderr` on purpose.
`quick_exit` and `_Exit` do not flush stdio, so a `printf` left in a buffer when they are
called is lost. That buffering detail catches people out, and it is why the choice between
`exit` and `_Exit` is never cosmetic.

## A thread and a mutex

`<threads.h>` gives a `thrd_t` that you start with `thrd_create`, passing a function of type
`int (*)(void *)` and one argument, and you wait for it with `thrd_join`. Shared state touched
by more than one thread needs a `mtx_t`, a mutex, locked around the *critical section* so that
only one thread is inside at a time. In `safe.c`, two threads each increment a shared counter
a million times, under the lock:

```c
#include <stdio.h>
#include <threads.h>

#define PER 1000000

static long counter = 0;
static mtx_t lock;

static int worker(void *arg) {
    (void)arg;
    for (int i = 0; i < PER; i++) {
        mtx_lock(&lock);
        counter++;                 /* the critical section: one thread at a time */
        mtx_unlock(&lock);
    }
    return 0;
}

int main(void) {
    mtx_init(&lock, mtx_plain);
    thrd_t a, b;
    thrd_create(&a, worker, nullptr);
    thrd_create(&b, worker, nullptr);
    thrd_join(a, nullptr);         /* wait for both: no hanging, no leak */
    thrd_join(b, nullptr);
    mtx_destroy(&lock);
    printf("counter = %ld (expected %d)\n", counter, 2 * PER);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra safe.c -o safe
$ ./safe
counter = 2000000 (expected 2000000)
$ ./safe
counter = 2000000 (expected 2000000)
```

Every run gives exactly 2000000. Joining both threads before reading `counter` is what makes
the program well behaved. It does not read the shared value while a thread is still writing
it, and it does not leave a thread running. A program that reads `counter` without joining
races with the writers, and it can exit while a thread is mid-write.

## Why the lock is not optional

Drop the `mtx_lock` and `mtx_unlock` pair, and the single line `counter++` becomes a bug.
`counter++` is not one step. It is a load, an add and a store. With two threads interleaving
those steps, one thread's store overwrites the other's, and increments vanish. This is a
*data race*, and its signature is a wrong answer that differs on each run. Take the lock out
of `safe.c` and you get `race.c`:

```c
#include <stdio.h>
#include <threads.h>

#define PER 1000000

static long counter = 0;

static int worker(void *arg) {
    (void)arg;
    for (int i = 0; i < PER; i++) counter++;   /* unsynchronized: a data race */
    return 0;
}

int main(void) {
    thrd_t a, b;
    thrd_create(&a, worker, nullptr);
    thrd_create(&b, worker, nullptr);
    thrd_join(a, nullptr);
    thrd_join(b, nullptr);
    printf("counter = %ld (expected %d)\n", counter, 2 * PER);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra race.c -o race
$ ./race
counter = 1254383 (expected 2000000)
$ ./race
counter = 1181265 (expected 2000000)
$ ./race
counter = 1052085 (expected 2000000)
```

Hundreds of thousands of increments are lost, and the exact loss changes every run, because
it depends on the timing of the interleave. The mutex closes the race by making
`counter++` indivisible. While one thread holds the lock, the other waits, so the three steps
never interleave. The deterministic 2000000 is the proof the race is gone, which is also how a
test can grade it.

```note Annex K is not here
C11's optional Annex K added "safe" functions like `strcpy_s` and `fopen_s`, guarded by the
macro `__STDC_LIB_EXT1__`. Almost no implementation outside Windows provides it, and glibc
does not. `__STDC_LIB_EXT1__` is undefined here, so `#ifdef __STDC_LIB_EXT1__` is false, and
a call to `strcpy_s` does not even compile. `<string.h>` declares no such function, and GCC
14 and later treat an implicit declaration as an error. Annex K is widely considered a dead
end. Write portable bounds-checked code with the ordinary functions, such as `memcpy` with a
length or `snprintf`, instead of reaching for it.
```

## Check yourself

```quiz
id: atexit-order
question: "A program calls `atexit(a); atexit(b); atexit(c);` then returns from main. In what order do the handlers run?"
options:
  - text: "c, then b, then a."
    correct: true
    why: atexit handlers run last-registered-first, so c, registered last, runs first and a runs last.
  - text: "a, then b, then c."
    why: That is registration order, and atexit runs them in reverse, LIFO.
  - text: Only c, the most recent registration.
    why: All registered handlers run, not just the last one.
  - text: The order is unspecified.
    why: The order is specified as the reverse of registration, so nested resources unwind correctly.
explain: "atexit is a stack. The last handler registered is the first to run, matching how acquired resources nest."
```

```quiz
id: trace-race
question: "Two threads each run `for (i=0;i<1000000;i++) counter++;` on a shared `counter` with no lock, then main joins both and prints it. What is printed?"
options:
  - text: "Some value at or below 2000000 that differs from run to run."
    correct: true
    why: The unsynchronized increments race, so stores overwrite each other and the lost count varies each run.
  - text: "Exactly 2000000 every time."
    why: Without a lock, counter++ is not atomic, so increments are lost and the total falls short.
  - text: "Exactly 1000000 every time."
    why: The loss is not fixed. It depends on timing and varies from run to run.
  - text: The program fails to compile.
    why: It compiles and runs. The bug is a data race at run time.
explain: "counter++ is a load, an add and a store, and two threads interleave those steps and lose increments. A mutex around it makes the result the deterministic 2000000."
```

## Build it yourself

```task
id: race-free-counter
title: Make the counter deterministic
goal: |
  In `~/lab/the-standard-library/counter`, finish `count_up()` in `counter.c`. It must
  start two threads with `<threads.h>`, each incrementing a shared counter `per_thread`
  times, join both, and return the total, which must be exactly `2 * per_thread` every
  time. The starter increments without a lock, so it races and returns too little. Add a
  mutex around the increment so the result is deterministic.
hints:
  - "Give the file a `static mtx_t lock;`, `mtx_init` it in `count_up`, and `mtx_destroy` it after joining."
  - "Wrap `counter++` in `mtx_lock(&lock); ...; mtx_unlock(&lock);` so only one thread is inside at a time."
  - "`thrd_join(a, nullptr)` each thread before reading the counter, so you do not read it mid-write."
folder: /home/learner/lab/the-standard-library/counter
setup: |
  mkdir -p /home/learner/lab/the-standard-library/counter
  cd /home/learner/lab/the-standard-library/counter
  [ -f counter.h ] || cat > counter.h <<'H'
  long count_up(int per_thread);
  H
  [ -f counter.c ] || cat > counter.c <<'C'
  #include <threads.h>
  #include "counter.h"

  static long counter;

  /* BUG: counter++ with no lock is a data race; increments are lost. */
  static int worker(void *arg) {
      int per = *(int *)arg;
      for (int i = 0; i < per; i++) counter++;
      return 0;
  }

  long count_up(int per_thread) {
      counter = 0;
      thrd_t a, b;
      thrd_create(&a, worker, &per_thread);
      thrd_create(&b, worker, &per_thread);
      thrd_join(a, nullptr);
      thrd_join(b, nullptr);
      return counter;
  }
  C
  [ -f main.c ] || cat > main.c <<'M'
  #include <stdio.h>
  #include "counter.h"
  int main(void) {
      printf("%ld\n", count_up(1000000));
      return 0;
  }
  M
checks:
  - name: the total is exactly twice the per-thread count, deterministically
    run: |
      cy-test /home/learner/lab/the-standard-library/counter <<'T'
      #include <cy/assert.h>
      #include "counter.h"
      CY_TEST(deterministic_total) {
          CY_ASSERT_EQ(count_up(500000), 1000000);
          CY_ASSERT_EQ(count_up(500000), 1000000);   /* same answer twice: no race */
          CY_ASSERT_EQ(count_up(1), 2);
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/the-standard-library/counter
  cat > counter.c <<'C'
  #include <threads.h>
  #include "counter.h"

  static long counter;
  static mtx_t lock;

  static int worker(void *arg) {
      int per = *(int *)arg;
      for (int i = 0; i < per; i++) {
          mtx_lock(&lock);
          counter++;
          mtx_unlock(&lock);
      }
      return 0;
  }

  long count_up(int per_thread) {
      counter = 0;
      mtx_init(&lock, mtx_plain);
      thrd_t a, b;
      thrd_create(&a, worker, &per_thread);
      thrd_create(&b, worker, &per_thread);
      thrd_join(a, nullptr);
      thrd_join(b, nullptr);
      mtx_destroy(&lock);
      return counter;
  }
  C
  cy-build .
```

````mistakes
A common first fix is to lock the entire loop instead of the increment:

```c
mtx_lock(&lock);
for (int i = 0; i < per; i++) counter++;
mtx_unlock(&lock);
```

This gives the right number, but it is no longer concurrent. One thread holds the lock for
its entire loop while the other waits, so the two threads run one after the other. Keep the
critical section as small as correctness allows, here the single `counter++`, so that the
threads overlap everywhere else. In a real program the work outside the lock is what you want
to overlap, since this loop does nothing else. The opposite mistake is forgetting
`thrd_join`. The program may then read `counter` while a thread is still writing it, which is
a data race, or exit with a thread still running. Always join every thread you create.
````
