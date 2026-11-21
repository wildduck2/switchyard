---
id: once-and-tls
title: pthread_once and thread-local storage
summary: "Run an initializer exactly once no matter how many threads reach it with pthread_once, and give each thread its own private copy of a variable with thread_local storage."
minutes: 18
objectives:
  - Initialize shared state exactly once across threads with pthread_once
  - Give each thread its own copy of a variable with thread_local
  - Know when to reach for pthread_key_create instead
sources:
  - title: "man 3 pthread_once"
    url: https://man7.org/linux/man-pages/man3/pthread_once.3p.html
  - title: "man 3 pthread_key_create"
    url: https://man7.org/linux/man-pages/man3/pthread_key_create.3p.html
  - title: "cppreference: _Thread_local"
    url: https://en.cppreference.com/w/c/language/storage_duration
resources:
  - title: "cppreference: call_once"
    url: https://en.cppreference.com/w/c/thread/call_once
    kind: reference
    note: The C11 <threads.h> equivalent of pthread_once, for contrast.
---

Two threads reach a lazily built lookup table at the same moment, and both decide to build it.
A plain `if (!ready) { build(); ready = 1; }` races, because both can see `ready` as false, and
the table is built twice, or read while half-built. And sometimes you want the opposite of
sharing, a variable each thread owns privately, like a per-thread error code or scratch
buffer, with no lock because no one else can touch it. There is a primitive for each.
`pthread_once` runs an initializer exactly once across all threads, and `thread_local` gives
every thread its own independent copy of a variable.

## pthread_once: run it exactly once

Declare a `pthread_once_t` initialized to `PTHREAD_ONCE_INIT`, and call
`pthread_once(&flag, init_fn)` from any thread that needs the initialization done. The first
thread to arrive runs `init_fn`, and every other thread blocks until that run finishes, then
returns without running it again. After any call returns, the initialization is complete. This
is `once.c`:

```c
#include <stdio.h>
#include <pthread.h>

#define NT 8

static int table[256];
static int builds = 0;                 /* how many times the table was built */
static pthread_once_t once = PTHREAD_ONCE_INIT;

static void build_table(void) {
    for (int i = 0; i < 256; i++) table[i] = i * i;
    builds++;                           /* runs inside the once-init: no lock needed */
}

static void *worker(void *arg) {
    (void)arg;
    pthread_once(&once, build_table);   /* first caller runs it; the rest wait, then skip */
    return NULL;
}

int main(void) {
    pthread_t th[NT];
    for (int t = 0; t < NT; t++) pthread_create(&th[t], NULL, worker, NULL);
    for (int t = 0; t < NT; t++) pthread_join(th[t], NULL);
    printf("builds = %d, table[16] = %d\n", builds, table[16]);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra once.c -o once -lpthread
$ ./once
builds = 1, table[16] = 256
$ ./once
builds = 1, table[16] = 256
```

Eight threads call `pthread_once`, and `builds` is `1`, so the initializer ran exactly once.
Because `pthread_once` guarantees a single run with no concurrent callers inside `init_fn`, the
`builds++` line needs no lock, and neither does the table fill. This is the right tool for
lazy, thread-safe, one-time setup, and it is clearer and safer than a hand-rolled flag. The C11
`<threads.h>` spelling is `call_once` with a `once_flag`, the same idea with different names.

## thread_local: a private copy per thread

Mark a variable `thread_local`, and each thread gets its own independent instance, created
when the thread starts and gone when it ends. In C23 `thread_local` is a keyword and needs no
header. C11 spelled it `_Thread_local`, with `thread_local` as a macro from `<threads.h>`, so
under `-std=c17` this file fails to compile until you include that header. No two threads
share the variable, so no lock is ever needed to touch it. `tls.c` gives each thread a
different amount of work:

```c
#include <stdio.h>
#include <pthread.h>

#define NT 4

static thread_local long calls = 0;    /* one independent copy per thread, a C23 keyword */

static void *worker(void *arg) {
    int id = *(int *)arg;
    for (int i = 0; i < 1000 + id; i++) calls++;   /* only this thread's copy moves */
    printf("thread %d saw calls = %ld\n", id, calls);
    return NULL;
}

int main(void) {
    pthread_t th[NT];
    int ids[NT];
    for (int t = 0; t < NT; t++) {
        ids[t] = t;
        pthread_create(&th[t], NULL, worker, &ids[t]);
    }
    for (int t = 0; t < NT; t++) pthread_join(th[t], NULL);
    printf("main's own copy: calls = %ld\n", calls);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra tls.c -o tls -lpthread
$ ./tls
thread 0 saw calls = 1000
thread 3 saw calls = 1003
thread 2 saw calls = 1002
thread 1 saw calls = 1001
main's own copy: calls = 0
```

Each thread incremented `calls` a different number of times, and each saw only its own copy,
so thread 2 ends at 1002 whatever the others did, and `main`, which never touched its copy,
still sees 0. The lines print in whatever order the threads reach the `printf`, so the order
varies between runs, but the values do not. A shared `static long calls` here would be a data
race needing a mutex, and `thread_local` sidesteps the sharing entirely. Use it for state that
is naturally per-thread, such as an error code like `errno`, which glibc itself keeps per
thread, a reusable buffer, or a random-number-generator seed.

```note When thread_local is not enough
A `thread_local` variable has a fixed type and a constant initializer, and C runs no cleanup
you control when the thread ends. When you need per-thread storage created at run time, or a
*destructor* to run on each thread's own value when that thread exits, to free a buffer or
close a handle, use a *key*. Call `pthread_key_create(&key, destructor)` once, then
`pthread_setspecific(key, ptr)` and `pthread_getspecific(key)` per thread. The destructor runs
for every thread that set a non-null value, as the thread ends.
```

```quiz
id: once-runs-once
question: Eight threads each call `pthread_once(&flag, init)` on the same flag. How many times does `init` run?
options:
  - text: Exactly once. The first thread runs it while the others wait, and after that every call returns without running it.
    correct: true
    why: That is pthread_once's contract, one run, no concurrent callers inside init, and all later calls skip it.
  - text: Eight times, once per thread.
    why: pthread_once exists so that init runs a single time regardless of how many threads call it.
  - text: Once per thread that wins a race, so usually one or two times.
    why: There is no race. pthread_once serializes the callers and guarantees exactly one run.
  - text: Zero times unless you also lock a mutex around it.
    why: pthread_once needs no external lock, because it does the synchronization itself.
explain: "pthread_once is the correct tool for one-time lazy init, a single run, done safely, without a hand-written flag that can race."
```

```quiz
id: thread-local-copies
question: A variable is declared `static thread_local long calls = 0;` and four threads each increment it. What is true?
options:
  - text: Each thread has its own copy, so the increments never race and need no lock.
    correct: true
    why: thread_local gives every thread an independent instance, and no sharing means no data race.
  - text: All four threads share one `calls`, so the increments race unless locked.
    why: That describes a plain static, and thread_local gives each thread a separate copy.
  - text: Only the main thread gets a copy, and the others see 0.
    why: Every thread, including ones created later, gets its own initialized copy.
  - text: The copies are shared but the compiler inserts a lock automatically.
    why: There is no shared object and no inserted lock. The copies are separate.
explain: "thread_local turns a would-be shared variable into one-per-thread storage, which removes the race instead of guarding it."
```

## Build it yourself

```task
id: once-table
title: Build the table exactly once
goal: |
  In `~/lab/threads-and-synchronization/once`, fix `square_of()` in `table.c`. It returns
  `i*i` from a table, and `build_count()` reports how many times the table has been built.
  The starter rebuilds the whole table on every single call, so under many threads and many
  calls `build_count()` is large. Make the table build exactly once, no matter how many
  threads call `square_of`, so that `build_count()` is `1` and every lookup is still correct.
hints:
  - "Declare a `static pthread_once_t once = PTHREAD_ONCE_INIT;` and call `pthread_once(&once, build_table)` at the top of `square_of`, in place of the direct `build_table()` call."
  - "`pthread_once` runs the initializer for the first caller and makes every other caller wait and then skip it, so `builds++` runs once with no lock."
  - "Do not add a mutex, because pthread_once already does the synchronization."
folder: /home/learner/lab/threads-and-synchronization/once
setup: |
  mkdir -p /home/learner/lab/threads-and-synchronization/once
  cd /home/learner/lab/threads-and-synchronization/once
  [ -f ldflags ] || printf -- '-lpthread\n' > ldflags
  [ -f table.h ] || cat > table.h <<'H'
  int square_of(int i);   /* returns i*i from a table built on first use */
  int build_count(void);  /* how many times the table has been built */
  H
  [ -f table.c ] || cat > table.c <<'C'
  #include "table.h"

  static int table[256];
  static int builds = 0;

  static void build_table(void) {
      for (int i = 0; i < 256; i++) table[i] = i * i;
      builds++;
  }

  int square_of(int i) {
      build_table();                      /* BUG: rebuilds the whole table on every call */
      return table[i];
  }

  int build_count(void) { return builds; }
  C
  [ -f main.c ] || cat > main.c <<'M'
  #include <stdio.h>
  #include "table.h"
  int main(void) {
      int v = square_of(16);
      printf("square_of(16) = %d, builds = %d\n", v, build_count());
      return 0;
  }
  M
checks:
  - name: the table is built once and every lookup is correct
    run: |
      cy-test /home/learner/lab/threads-and-synchronization/once <<'T'
      #include <cy/assert.h>
      #include <pthread.h>
      #include "table.h"
      static void *w(void *a) {
          (void)a;
          long s = 0;
          for (int i = 0; i < 256; i++) s += square_of(i);   /* hammer it from each thread */
          return (void *)s;
      }
      CY_TEST(built_once) {
          pthread_t th[8];
          for (int t = 0; t < 8; t++) pthread_create(&th[t], NULL, w, NULL);
          for (int t = 0; t < 8; t++) pthread_join(th[t], NULL);
          for (int i = 0; i < 256; i++) CY_ASSERT_EQ(square_of(i), i * i);
          CY_ASSERT_EQ(build_count(), 1);
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/threads-and-synchronization/once
  cat > table.c <<'C'
  #include <pthread.h>
  #include "table.h"

  static int table[256];
  static int builds = 0;
  static pthread_once_t once = PTHREAD_ONCE_INIT;

  static void build_table(void) {
      for (int i = 0; i < 256; i++) table[i] = i * i;
      builds++;
  }

  int square_of(int i) {
      pthread_once(&once, build_table);   /* first caller builds; the rest wait, then skip */
      return table[i];
  }

  int build_count(void) { return builds; }
  C
  cy-build .
```

````mistakes
The hand-rolled version of pthread_once is a data race, even though it looks careful:

```c
static int ready = 0;
int square_of(int i) {
    if (!ready) {          /* two threads can both see 0 here */
        build_table();     /* ... and both build, or one reads a half-built table */
        ready = 1;
    }
    return table[i];
}
```

Two threads can both read `ready` as `0` before either sets it, so the table is built twice,
or one thread reads it while the other is still filling it. Adding a mutex around the whole
check would fix it, but it costs a lock on every call forever. `pthread_once` is exactly this
pattern done right, and in glibc the fast path after the first run is a single atomic check
with no lock. Reach for it instead of writing the flag yourself.
````
