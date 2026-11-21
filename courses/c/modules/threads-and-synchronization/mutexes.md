---
id: mutexes
title: Mutexes
summary: "Guard shared state with a pthread_mutex so one thread touches it at a time, and keep the locked region as small as correctness allows."
minutes: 18
objectives:
  - Protect shared state with a pthread_mutex, locked and unlocked around the critical section
  - Explain why an unsynchronized read-modify-write loses updates
  - Keep the critical section small, by doing private work outside the lock
sources:
  - title: "man 3 pthread_mutex_lock"
    url: https://man7.org/linux/man-pages/man3/pthread_mutex_lock.3p.html
  - title: "man 3 pthread_mutex_init"
    url: https://man7.org/linux/man-pages/man3/pthread_mutex_init.3p.html
  - title: "cppreference: mtx_lock"
    url: https://en.cppreference.com/w/c/thread/mtx_lock
resources:
  - title: "pthreads(7)"
    url: https://man7.org/linux/man-pages/man7/pthreads.7.html
    kind: reference
    note: Where mutexes sit among the other synchronization primitives.
---

Two request handlers both want to bump a hit counter. The line `hits++` looks atomic, but the
machine does three things for it, load `hits`, add one, and store it back. Put two threads on
that line and their loads and stores interleave, so one thread's store lands on top of the
other's and an increment vanishes. Shared mutable state needs a gate that admits one thread
at a time. That gate is a *mutex*, short for mutual exclusion, a `pthread_mutex_t`, and the
stretch of code it guards is the *critical section*.

## The race, made visible

In `race.c`, four threads each add a million to one shared `hits`, with no lock. The expected
total is four million. It is never four million:

```c
#include <stdio.h>
#include <pthread.h>

#define NT  4
#define PER 1000000

static long hits = 0;

static void *bump(void *arg) {
    (void)arg;
    for (int i = 0; i < PER; i++) hits++;   /* unsynchronized: a data race */
    return NULL;
}

int main(void) {
    pthread_t th[NT];
    for (int t = 0; t < NT; t++) pthread_create(&th[t], NULL, bump, NULL);
    for (int t = 0; t < NT; t++) pthread_join(th[t], NULL);
    printf("hits = %ld (expected %d)\n", hits, NT * PER);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra race.c -o race -lpthread
$ ./race
hits = 1287766 (expected 4000000)
$ ./race
hits = 1773027 (expected 4000000)
$ ./race
hits = 1556825 (expected 4000000)
```

Most of the increments are lost, and the exact loss changes every run, because it depends on
how the loads and stores happened to interleave this time. A wrong answer that varies is the
signature of a *data race*, two threads accessing the same memory at the same time, at least
one of them writing, with nothing ordering them. In C a data race is undefined behaviour, so
the lost updates are only the most visible symptom.

## The mutex closes it

A mutex has two operations, `pthread_mutex_lock` and `pthread_mutex_unlock`. A thread that
calls `lock` on a mutex another thread holds blocks until that thread calls `unlock`. So the
code between the two calls runs with no other thread inside it. Declare the mutex and
initialize it in one step with `PTHREAD_MUTEX_INITIALIZER` for a `static` or global one, and
wrap the increment, as `safe.c` does:

```c
#include <stdio.h>
#include <pthread.h>

#define NT  4
#define PER 1000000

static long hits = 0;
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;

static void *bump(void *arg) {
    (void)arg;
    for (int i = 0; i < PER; i++) {
        pthread_mutex_lock(&lock);
        hits++;                         /* the critical section: one thread at a time */
        pthread_mutex_unlock(&lock);
    }
    return NULL;
}

int main(void) {
    pthread_t th[NT];
    for (int t = 0; t < NT; t++) pthread_create(&th[t], NULL, bump, NULL);
    for (int t = 0; t < NT; t++) pthread_join(th[t], NULL);
    printf("hits = %ld (expected %d)\n", hits, NT * PER);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra safe.c -o safe -lpthread
$ ./safe
hits = 4000000 (expected 4000000)
$ ./safe
hits = 4000000 (expected 4000000)
```

Now `hits++` is indivisible. While one thread holds the lock, every other thread that wants it
waits, so one thread's load, add and store never interleave with another's. The answer is
exactly four million on every run, and a deterministic answer is what makes it possible for a
test to grade the program at all. Clang builds the same source the same way, and since glibc
2.34 it links without `-lpthread`:

```console
$ clang -std=c23 -Wall -Wextra safe.c -o safe && ./safe
hits = 4000000 (expected 4000000)
```

A mutex not initialized statically is set up with `pthread_mutex_init(&m, NULL)` and torn
down with `pthread_mutex_destroy(&m)` when no thread will use it again. The static
initializer above needs no `init` and no `destroy`.

## Keep the critical section small

The lock serializes everything inside it, and while one thread holds it, the others are
stalled. So the critical section should hold only the work that must be exclusive, and nothing
else. The classic mistake is locking a whole loop:

```c
pthread_mutex_lock(&lock);
for (int i = 0; i < PER; i++) hits++;    /* correct, but no longer concurrent */
pthread_mutex_unlock(&lock);
```

That gets the right number, but one thread now holds the lock for its entire loop while the
others wait their turn, so the threads run one after another. The better pattern, when it
applies, is to do the bulk of the work on private data with no lock at all, then take the lock
once to merge the private result into the shared one. For a histogram, each thread tallies
into its own local array, then adds that array into the shared counts under a single lock:

```c
static void *tally(void *arg) {
    struct work *w = arg;
    long local[NBUCKET] = {0};
    for (int i = w->from; i < w->to; i++) local[w->tokens[i] % NBUCKET]++;  /* no lock */
    pthread_mutex_lock(&lock);
    for (int b = 0; b < NBUCKET; b++) w->counts[b] += local[b];             /* one merge */
    pthread_mutex_unlock(&lock);
    return NULL;
}
```

The long counting loop runs fully in parallel, and the lock is held only for the short merge.
Less time under the lock means more real concurrency, and the result is still exact.

```quiz
id: why-race-loses
question: Without a lock, four threads each add 1,000,000 to a shared `long`. Why is the total usually well below 4,000,000?
options:
  - text: "`x++` is load, add, store, and threads interleave those steps, so one thread's store overwrites another's and increments are lost."
    correct: true
    why: The read-modify-write is three steps, and nothing orders them across threads, so updates clobber each other.
  - text: A `long` cannot hold 4,000,000, so it overflows.
    why: 4,000,000 fits easily in a long. The shortfall is lost updates, not overflow.
  - text: Each thread gets its own copy of the counter, and only one copy is printed.
    why: The counter is shared, and all threads write the same object, which is exactly the problem.
  - text: The threads run in an undefined order, so some never execute their loop.
    why: Every thread runs its full loop. The increments are performed but overwrite each other.
explain: "A data race on a read-modify-write loses updates. The mutex makes the three steps indivisible, giving the exact total every run."
```

```quiz
id: critical-section-size
question: Locking the entire counting loop instead of just the shared update gives the right answer. What is wrong with it?
options:
  - text: It serializes the loop, so the threads run one after another instead of in parallel.
    correct: true
    why: Holding the lock across the loop means only one thread works at a time, and the concurrency is gone.
  - text: It produces a wrong total, because the loop is not atomic.
    why: It is correct, and the cost is performance, not correctness.
  - text: It deadlocks, because the lock is held too long.
    why: A single lock held and released cannot deadlock by itself. It blocks the others while held.
  - text: It leaks the mutex, because unlock runs only once.
    why: One lock and one unlock are balanced, and nothing leaks.
explain: "Keep the critical section to what must be exclusive. Do private work outside the lock, then merge under a short lock."
```

## Build it yourself

```task
id: shared-histogram
title: A correct shared histogram
goal: |
  In `~/lab/threads-and-synchronization/freq`, finish `histogram()` in `freq.c`. It counts
  how many tokens fall in each of `NBUCKET` buckets, where a token's bucket is its value
  modulo `NBUCKET`, spreading the stream across `threads` worker threads. All threads update one
  shared `counts` array, so the starter races and loses counts. Make the final `counts`
  exact for any input, every run.
hints:
  - "The simplest fix wraps the shared `counts[b]++` in `pthread_mutex_lock` and `pthread_mutex_unlock` so that only one thread updates a bucket at a time."
  - "Better, give each thread a private `long local[NBUCKET]` it fills with no lock, then take the lock once to add `local` into the shared `counts`. The long loop runs in parallel, and the lock is held only for the short merge."
  - "A `static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;` needs no init and no destroy."
folder: /home/learner/lab/threads-and-synchronization/freq
setup: |
  mkdir -p /home/learner/lab/threads-and-synchronization/freq
  cd /home/learner/lab/threads-and-synchronization/freq
  [ -f ldflags ] || printf -- '-lpthread\n' > ldflags
  [ -f freq.h ] || cat > freq.h <<'H'
  #define NBUCKET 8
  /* Count how many tokens fall in each bucket (token value mod NBUCKET), using `threads`
     worker threads over disjoint slices of the stream. counts[] has NBUCKET entries. */
  void histogram(const int *tokens, int n, int threads, long counts[NBUCKET]);
  H
  [ -f freq.c ] || cat > freq.c <<'C'
  #include <pthread.h>
  #include "freq.h"

  struct work { const int *tokens; int from, to; long *counts; };

  /* BUG: every thread increments the shared counts with no lock, so updates are lost. */
  static void *tally(void *arg) {
      struct work *w = arg;
      for (int i = w->from; i < w->to; i++)
          w->counts[w->tokens[i] % NBUCKET]++;
      return NULL;
  }

  void histogram(const int *tokens, int n, int threads, long counts[NBUCKET]) {
      for (int b = 0; b < NBUCKET; b++) counts[b] = 0;
      pthread_t th[64];
      struct work w[64];
      for (int t = 0; t < threads; t++) {
          w[t] = (struct work){ tokens, t * n / threads, (t + 1) * n / threads, counts };
          pthread_create(&th[t], NULL, tally, &w[t]);
      }
      for (int t = 0; t < threads; t++) pthread_join(th[t], NULL);
  }
  C
  [ -f main.c ] || cat > main.c <<'M'
  #include <stdio.h>
  #include "freq.h"
  int main(void) {
      static int toks[80000];
      for (int i = 0; i < 80000; i++) toks[i] = i;
      long c[NBUCKET];
      histogram(toks, 80000, 4, c);
      for (int b = 0; b < NBUCKET; b++) printf("%ld ", c[b]);
      printf("\n");
      return 0;
  }
  M
checks:
  - name: the histogram is exact under contention, for several thread counts
    run: |
      cy-test /home/learner/lab/threads-and-synchronization/freq <<'T'
      #include <cy/assert.h>
      #include "freq.h"
      CY_TEST(exact_hist) {
          static int toks[400000];
          long want[NBUCKET] = {0};
          for (int i = 0; i < 400000; i++) { toks[i] = i * 7 + 3; want[toks[i] % NBUCKET]++; }
          long c[NBUCKET];
          histogram(toks, 400000, 4, c);
          for (int b = 0; b < NBUCKET; b++) CY_ASSERT_EQ(c[b], want[b]);
          histogram(toks, 400000, 8, c);
          for (int b = 0; b < NBUCKET; b++) CY_ASSERT_EQ(c[b], want[b]);
          histogram(toks, 400000, 1, c);
          for (int b = 0; b < NBUCKET; b++) CY_ASSERT_EQ(c[b], want[b]);
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/threads-and-synchronization/freq
  cat > freq.c <<'C'
  #include <pthread.h>
  #include "freq.h"

  static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;

  struct work { const int *tokens; int from, to; long *counts; };

  static void *tally(void *arg) {
      struct work *w = arg;
      long local[NBUCKET] = {0};
      for (int i = w->from; i < w->to; i++) local[w->tokens[i] % NBUCKET]++;
      pthread_mutex_lock(&lock);
      for (int b = 0; b < NBUCKET; b++) w->counts[b] += local[b];
      pthread_mutex_unlock(&lock);
      return NULL;
  }

  void histogram(const int *tokens, int n, int threads, long counts[NBUCKET]) {
      for (int b = 0; b < NBUCKET; b++) counts[b] = 0;
      pthread_t th[64];
      struct work w[64];
      for (int t = 0; t < threads; t++) {
          w[t] = (struct work){ tokens, t * n / threads, (t + 1) * n / threads, counts };
          pthread_create(&th[t], NULL, tally, &w[t]);
      }
      for (int t = 0; t < threads; t++) pthread_join(th[t], NULL);
  }
  C
  cy-build .
```

````mistakes
Forgetting to unlock on an early return holds the lock forever, and the next thread that wants
it blocks until the program is killed:

```c
pthread_mutex_lock(&lock);
if (bucket < 0) return;         /* returns while still holding the lock */
counts[bucket]++;
pthread_mutex_unlock(&lock);
```

Every path out of the critical section must unlock. The simplest way to be sure is to keep the
critical section a single straight run of statements, with no `return`, `break`, `continue` or
`goto` jumping out of the middle. Lock, do the exclusive work, unlock. If the logic needs an
early exit, unlock before each one, or compute the condition before taking the lock.
````
