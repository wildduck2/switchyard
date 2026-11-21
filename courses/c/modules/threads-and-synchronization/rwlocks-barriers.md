---
id: rwlocks-barriers
title: Read-write locks and barriers
summary: "Let many readers share data with a read-write lock when writes are rare, and line threads up at a barrier between phases of a computation, including the one thread the barrier elects to do the merge."
minutes: 20
objectives:
  - Share read-mostly state with a pthread_rwlock, and know why it beats a plain mutex there
  - Synchronize threads between phases with a pthread_barrier
  - Use the barrier's serial-thread return value to elect one thread for the merge step
sources:
  - title: "man 3 pthread_rwlock_rdlock"
    url: https://man7.org/linux/man-pages/man3/pthread_rwlock_rdlock.3p.html
  - title: "man 3 pthread_barrier_wait"
    url: https://man7.org/linux/man-pages/man3/pthread_barrier_wait.3p.html
  - title: "man 7 feature_test_macros"
    url: https://man7.org/linux/man-pages/man7/feature_test_macros.7.html
resources:
  - title: "man 3 pthread_rwlock_init"
    url: https://man7.org/linux/man-pages/man3/pthread_rwlock_init.3p.html
    kind: reference
    note: Initializing and destroying a read-write lock, and the reader/writer preference attribute.
---

A plain mutex admits exactly one thread, whether it means to read or to write. But a routing
table that a thousand threads read and one thread rarely updates does not need readers
excluded from each other, because two threads reading the same memory, with nobody writing,
is always safe. Serializing those readers behind one mutex throws away most of the
parallelism. Two other pthreads tools fit cases a mutex handles badly. A *read-write lock*
admits many readers at once while a writer gets exclusive access, and a *barrier* holds every
thread at a line until all of them arrive.

```note A feature test macro is required
`pthread_rwlock_t` and `pthread_barrier_t` are POSIX, not ISO C, so under `-std=c23` glibc's
headers hide them unless you ask for the POSIX names with a *feature test macro*. Put
`#define _POSIX_C_SOURCE 200809L` as the very first line of the file, before any `#include`,
or compile with `-D_POSIX_C_SOURCE=200809L`. Without it you get
`unknown type name 'pthread_rwlock_t'`. A plain `pthread_mutex_t` and `pthread_cond_t` need no
such macro.
```

## A read-write lock

A read-write lock has three operations, `pthread_rwlock_rdlock` for a reader,
`pthread_rwlock_wrlock` for a writer, and one `pthread_rwlock_unlock` for both. Any number of
readers may hold the lock at once, and a writer waits until every reader has left and then
holds it alone. In `rw.c`, eight readers hammer a shared `route_version` while one writer bumps
it ten times:

```c
#define _POSIX_C_SOURCE 200809L
#include <stdio.h>
#include <pthread.h>

static long route_version = 0;      /* shared config; many readers, rare writer */
static pthread_rwlock_t lock = PTHREAD_RWLOCK_INITIALIZER;

static void *reader(void *arg) {
    (void)arg;
    long local = 0;
    for (int i = 0; i < 200000; i++) {
        pthread_rwlock_rdlock(&lock);   /* many readers hold this at once */
        local += route_version;
        pthread_rwlock_unlock(&lock);
    }
    return NULL;
}

static void *writer(void *arg) {
    (void)arg;
    for (int i = 0; i < 10; i++) {
        pthread_rwlock_wrlock(&lock);   /* exclusive: no reader is inside */
        route_version++;
        pthread_rwlock_unlock(&lock);
    }
    return NULL;
}

int main(void) {
    pthread_t r[8], w;
    for (int i = 0; i < 8; i++) pthread_create(&r[i], NULL, reader, NULL);
    pthread_create(&w, NULL, writer, NULL);
    for (int i = 0; i < 8; i++) pthread_join(r[i], NULL);
    pthread_join(w, NULL);
    printf("final version = %ld\n", route_version);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra rw.c -o rw -lpthread
$ ./rw
final version = 10
$ ./rw
final version = 10
```

The writer's ten increments all land, `final version = 10`, because a writer holds the lock
exclusively, so no reader sees `route_version` mid-change. The readers, meanwhile, never block
each other. When no writer is active, all eight run concurrently, and that is the point of a
read-write lock. If writes were as common as reads, a read-write lock would be slower than a
plain mutex, because it does more bookkeeping, and writers can be starved by a steady stream
of readers, so reach for it only when reads dominate.

## A barrier

A *barrier* is a meeting point for a fixed number of threads. You create it with a count,
`pthread_barrier_init(&b, NULL, N)`, and every thread that calls `pthread_barrier_wait` blocks
there until `N` threads have arrived, and then all of them are released together. It is
exactly what a phased computation needs, because no thread may start phase two until every
thread has finished phase one.

`pthread_barrier_wait` has one more trick. It returns the special value
`PTHREAD_BARRIER_SERIAL_THREAD` to exactly one of the waiting threads, and `0` to all the
others. That one thread is the natural choice to do a single-threaded step after the phase,
such as merging the partial results, while the rest go on. In `bar.c`, four threads each sum a
slice in phase one, meet at the barrier, and thread 0 reduces the partials in phase two:

```c
#define _POSIX_C_SOURCE 200809L
#include <stdio.h>
#include <pthread.h>

#define NT 4

struct arg { int id; };
static long data[4000];
static long partial[NT];
static long total = 0;
static pthread_barrier_t gate;

static void *phase(void *a) {
    int t = ((struct arg *)a)->id;
    long s = 0;                              /* phase 1: sum my slice */
    for (int i = t * 1000; i < (t + 1) * 1000; i++) s += data[i];
    partial[t] = s;
    pthread_barrier_wait(&gate);             /* everyone finishes phase 1 here */
    if (t == 0) {                            /* phase 2: one thread reduces */
        for (int k = 0; k < NT; k++) total += partial[k];
    }
    return NULL;
}

int main(void) {
    for (int i = 0; i < 4000; i++) data[i] = i + 1;
    pthread_barrier_init(&gate, NULL, NT);
    pthread_t th[NT];
    struct arg args[NT];
    for (int t = 0; t < NT; t++) {
        args[t].id = t;
        pthread_create(&th[t], NULL, phase, &args[t]);
    }
    for (int t = 0; t < NT; t++) pthread_join(th[t], NULL);
    pthread_barrier_destroy(&gate);
    printf("total = %ld (expected %ld)\n", total, 4000L * 4001 / 2);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra bar.c -o bar -lpthread
$ ./bar
total = 8002000 (expected 8002000)
$ ./bar
total = 8002000 (expected 8002000)
```

The data is 1 to 4000, so the total is 4000 × 4001 / 2, 8002000. The barrier is what makes
this correct. Without it, the reducing thread could read `partial[k]` for a thread that has not
written it yet, and the total would be wrong and vary from run to run. Picking the reducer by
thread ID, `t == 0`, works here, and the task below uses the more general
`PTHREAD_BARRIER_SERIAL_THREAD`, which names exactly one thread no matter how they were
created. The barrier's count must equal the number of threads that will wait on it. Initialize
it with too large a count, and every thread blocks forever, waiting for an arrival that never
comes.

```quiz
id: rwlock-when
question: When does a read-write lock beat a plain mutex for shared state?
options:
  - text: When reads vastly outnumber writes, so many readers can hold the lock at once and only the rare writer is exclusive.
    correct: true
    why: Readers do not exclude each other, so a read-mostly workload runs far more in parallel than under one mutex.
  - text: Always, because a read-write lock is a faster drop-in replacement for any mutex.
    why: With frequent writes it is slower than a mutex, and writers can be starved by readers.
  - text: When several threads must all write the same variable at once.
    why: Writers are still exclusive, so concurrent writes are serialized just as under a mutex.
  - text: When you want to avoid taking a lock on the read path entirely.
    why: Readers still take the lock, in shared mode, so it is not lock-free.
explain: "A read-write lock admits readers together and makes writers exclusive. It pays off only when reads dominate, and otherwise a plain mutex is simpler and faster."
```

```quiz
id: barrier-serial
question: What does pthread_barrier_wait return?
options:
  - text: "`PTHREAD_BARRIER_SERIAL_THREAD` to exactly one of the released threads, and 0 to all the others."
    correct: true
    why: The one special return picks a single thread for a serial step after the barrier.
  - text: The number of threads still waiting at the barrier.
    why: By the time it returns, all threads have arrived and been released, and it does not report a count.
  - text: "`PTHREAD_BARRIER_SERIAL_THREAD` to every thread that waited."
    why: Exactly one thread gets that value and the rest get 0, which is how you elect one.
  - text: An error code, since the thread was blocked.
    why: Blocking at a barrier is normal, not an error, and the return value elects the serial thread.
explain: "Use the serial-thread return value to run a single-threaded step, such as merging partial results, without a separate election."
```

## Build it yourself

```task
id: barrier-reduce
title: Elect one thread to merge
goal: |
  In `~/lab/threads-and-synchronization/phases`, fix `barrier_reduce()` in `phases.c`. Each
  thread sums its slice into `partial[id]` in phase one, the threads meet at a barrier, and
  then the one thread the barrier elects adds the partials into the total in phase two and
  counts itself as the sole leader. The starter elects the reducer with `ret == 0`, which is
  true for every thread except the elected one, so every non-elected thread adds the full
  set of partials into the total and claims leadership. The total comes out several times too
  large and `*leaders` is far more than one. Elect the single serial thread instead.
hints:
  - "`pthread_barrier_wait` returns `PTHREAD_BARRIER_SERIAL_THREAD` to exactly one thread and `0` to the rest. You want the one, not the rest."
  - "Change the test from `ret == 0` to `ret == PTHREAD_BARRIER_SERIAL_THREAD`."
  - "With the right thread elected, exactly one thread runs the merge, so the total is the real sum and `*leaders` is 1."
folder: /home/learner/lab/threads-and-synchronization/phases
setup: |
  mkdir -p /home/learner/lab/threads-and-synchronization/phases
  cd /home/learner/lab/threads-and-synchronization/phases
  [ -f ldflags ] || printf -- '-lpthread\n' > ldflags
  [ -f cflags ] || printf -- '-D_POSIX_C_SOURCE=200809L\n' > cflags   # expose pthread_barrier
  [ -f phases.h ] || cat > phases.h <<'H'
  /* Phase 1: each of `threads` threads sums its slice of `data` into a partial. They meet at
     a barrier. Then exactly one thread (the one the barrier elects) reduces the partials into
     the total, which is returned. *leaders is set to how many threads believed they were
     elected (it should be 1). */
  long barrier_reduce(const long *data, int n, int threads, int *leaders);
  H
  [ -f phases.c ] || cat > phases.c <<'C'
  #include <pthread.h>
  #include "phases.h"

  struct ph { const long *data; int from, to, id, nt; long *partial;
              pthread_barrier_t *gate; long *result; int *leaders; pthread_mutex_t *mx; };

  static void *run(void *arg) {
      struct ph *p = arg;
      long s = 0;
      for (int i = p->from; i < p->to; i++) s += p->data[i];
      p->partial[p->id] = s;
      int ret = pthread_barrier_wait(p->gate);
      if (ret == 0) {                 /* BUG: this is every thread but the elected one */
          pthread_mutex_lock(p->mx);
          (*p->leaders)++;
          for (int k = 0; k < p->nt; k++) *p->result += p->partial[k];
          pthread_mutex_unlock(p->mx);
      }
      return NULL;
  }

  long barrier_reduce(const long *data, int n, int threads, int *leaders) {
      long partial[64] = {0};
      long result = 0;
      *leaders = 0;
      pthread_mutex_t mx = PTHREAD_MUTEX_INITIALIZER;
      pthread_barrier_t gate;
      pthread_barrier_init(&gate, NULL, threads);
      pthread_t th[64];
      struct ph p[64];
      for (int t = 0; t < threads; t++) {
          p[t] = (struct ph){ data, t*n/threads, (t+1)*n/threads, t, threads,
                              partial, &gate, &result, leaders, &mx };
          pthread_create(&th[t], NULL, run, &p[t]);
      }
      for (int t = 0; t < threads; t++) pthread_join(th[t], NULL);
      pthread_barrier_destroy(&gate);
      return result;
  }
  C
  [ -f main.c ] || cat > main.c <<'M'
  #include <stdio.h>
  #include "phases.h"
  int main(void) {
      static long a[4000]; for (int i = 0; i < 4000; i++) a[i] = i + 1;
      int lead;
      long t = barrier_reduce(a, 4000, 4, &lead);
      printf("%ld %d\n", t, lead);
      return 0;
  }
  M
checks:
  - name: exactly one thread reduces, and the total is the real sum
    run: |
      cy-test /home/learner/lab/threads-and-synchronization/phases <<'T'
      #include <cy/assert.h>
      #include "phases.h"
      CY_TEST(reduce_once) {
          static long a[40000]; long want = 0;
          for (int i = 0; i < 40000; i++) { a[i] = i + 1; want += a[i]; }
          int lead;
          CY_ASSERT_EQ(barrier_reduce(a, 40000, 8, &lead), want);
          CY_ASSERT_EQ(lead, 1);
          CY_ASSERT_EQ(barrier_reduce(a, 40000, 4, &lead), want);
          CY_ASSERT_EQ(lead, 1);
          CY_ASSERT_EQ(barrier_reduce(a, 40000, 1, &lead), want);
          CY_ASSERT_EQ(lead, 1);
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/threads-and-synchronization/phases
  cat > phases.c <<'C'
  #include <pthread.h>
  #include "phases.h"

  struct ph { const long *data; int from, to, id, nt; long *partial;
              pthread_barrier_t *gate; long *result; int *leaders; pthread_mutex_t *mx; };

  static void *run(void *arg) {
      struct ph *p = arg;
      long s = 0;
      for (int i = p->from; i < p->to; i++) s += p->data[i];
      p->partial[p->id] = s;
      int ret = pthread_barrier_wait(p->gate);
      if (ret == PTHREAD_BARRIER_SERIAL_THREAD) {   /* exactly one thread reduces */
          pthread_mutex_lock(p->mx);
          (*p->leaders)++;
          for (int k = 0; k < p->nt; k++) *p->result += p->partial[k];
          pthread_mutex_unlock(p->mx);
      }
      return NULL;
  }

  long barrier_reduce(const long *data, int n, int threads, int *leaders) {
      long partial[64] = {0};
      long result = 0;
      *leaders = 0;
      pthread_mutex_t mx = PTHREAD_MUTEX_INITIALIZER;
      pthread_barrier_t gate;
      pthread_barrier_init(&gate, NULL, threads);
      pthread_t th[64];
      struct ph p[64];
      for (int t = 0; t < threads; t++) {
          p[t] = (struct ph){ data, t*n/threads, (t+1)*n/threads, t, threads,
                              partial, &gate, &result, leaders, &mx };
          pthread_create(&th[t], NULL, run, &p[t]);
      }
      for (int t = 0; t < threads; t++) pthread_join(th[t], NULL);
      pthread_barrier_destroy(&gate);
      return result;
  }
  C
  cy-build .
```

````mistakes
Leaving the feature test macro off is the first wall you hit with these two primitives.
`nomacro.c` is `rw.c` without its first line:

```console
$ gcc -std=c23 -Wall -Wextra nomacro.c -o nm -lpthread
nomacro.c:5:8: error: unknown type name 'pthread_rwlock_t'; did you mean 'pthread_cond_t'?
    5 | static pthread_rwlock_t lock = PTHREAD_RWLOCK_INITIALIZER;
      |        ^~~~~~~~~~~~~~~~
      |        pthread_cond_t
nomacro.c:5:32: error: 'PTHREAD_RWLOCK_INITIALIZER' undeclared here (not in a function); did you mean 'PTHREAD_COND_INITIALIZER'?
    5 | static pthread_rwlock_t lock = PTHREAD_RWLOCK_INITIALIZER;
      |                                ^~~~~~~~~~~~~~~~~~~~~~~~~~
      |                                PTHREAD_COND_INITIALIZER
…
```

The cut lines are the further errors for each `pthread_rwlock_*` call. It is not that the
library lacks the type. `-std=c23` hides the POSIX names until you ask for them with
`#define _POSIX_C_SOURCE 200809L` before the includes, or `-D_POSIX_C_SOURCE=200809L` on the
command line, and GCC's suggestion of `pthread_cond_t` is a guess at a typo, not the fix. The
second trap is the barrier count, which must be the exact number of threads that call
`pthread_barrier_wait`. Initialize it with one more than that, and every thread blocks forever,
waiting for an arrival that never comes. Initialize it with fewer, and a group is released
before the phase is really done.
````
