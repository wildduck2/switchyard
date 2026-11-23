---
id: thread-pool
title: A thread pool
summary: "Build a pool of worker threads that drain a shared work queue, fed by a mutex and a condition variable, and shut it down so every submitted task runs and every thread is joined."
minutes: 24
objectives:
  - Build a work queue guarded by a mutex and a condition variable
  - Drain it with a fixed set of worker threads that block when idle
  - Shut the pool down so all queued work runs and every worker is joined, with no leak
sources:
  - title: "man 3 pthread_cond_wait"
    url: https://man7.org/linux/man-pages/man3/pthread_cond_wait.3p.html
  - title: "man 3 pthread_create"
    url: https://man7.org/linux/man-pages/man3/pthread_create.3p.html
  - title: "man 7 pthreads"
    url: https://man7.org/linux/man-pages/man7/pthreads.7.html
resources:
  - title: "cppreference: cnd_broadcast"
    url: https://en.cppreference.com/w/c/thread/cnd_broadcast
    kind: reference
    note: The C11 equivalent of pthread_cond_broadcast, the call that wakes every worker at shutdown.
---

Spawning a thread per task is wasteful when tasks are small and many, because creation and
joining cost more than the work. A *thread pool* starts a small, fixed number of worker
threads once and feeds them a stream of tasks through a shared *work queue*. This is the
capstone of the module, and it uses everything in it, a mutex to guard the queue, a condition
variable so idle workers sleep instead of spinning, and a careful shutdown so no task is
dropped and no thread is left running. Get the shutdown wrong and you either lose work or
hang.

## The queue, the workers, and submit

The queue is a linked list of tasks, each a function pointer and an argument. A worker locks
the queue, waits on a condition variable while it is empty and the pool is running, takes one
task, unlocks, and runs it. Submitting pushes a task and wakes one worker with a signal.

```c
struct task { void (*fn)(void *); void *arg; struct task *next; };

struct pool {
    pthread_mutex_t m;
    pthread_cond_t  work;
    struct task *head, *tail;
    bool done;
    pthread_t worker[WORKERS];
};

static void *worker_loop(void *arg) {
    struct pool *p = arg;
    for (;;) {
        pthread_mutex_lock(&p->m);
        while (p->head == NULL && !p->done)      /* wait for work or shutdown */
            pthread_cond_wait(&p->work, &p->m);
        if (p->head == NULL && p->done) {        /* drained and told to stop */
            pthread_mutex_unlock(&p->m);
            break;
        }
        struct task *t = p->head;                /* take one task */
        p->head = t->next;
        if (p->head == NULL) p->tail = NULL;
        pthread_mutex_unlock(&p->m);
        t->fn(t->arg);                           /* run it outside the lock */
        free(t);
    }
    return NULL;
}

static void pool_submit(struct pool *p, void (*fn)(void *), void *arg) {
    struct task *t = malloc(sizeof *t);
    t->fn = fn; t->arg = arg; t->next = NULL;
    pthread_mutex_lock(&p->m);
    if (p->tail) p->tail->next = t; else p->head = t;
    p->tail = t;
    pthread_cond_signal(&p->work);               /* wake one idle worker */
    pthread_mutex_unlock(&p->m);
}
```

The worker's wait condition is the predicate loop from the condition-variables lesson,
`while (empty && running)`. Its exit condition is the key to shutdown. A worker stops only
when the queue is empty and `done` is set. That ordering, drain first and only then stop, is
what keeps the pool from dropping queued work.

## Shutdown that runs everything

Shutting down is not just "stop the workers". It must let the workers finish the queue, wake
every worker so none sleeps through the shutdown, and join them all so no thread outlives the
pool. Setting `done`, broadcasting, and joining does exactly that:

```c
static void pool_shutdown(struct pool *p) {
    pthread_mutex_lock(&p->m);
    p->done = true;
    pthread_cond_broadcast(&p->work);            /* wake every worker to see done */
    pthread_mutex_unlock(&p->m);
    for (int i = 0; i < WORKERS; i++)
        pthread_join(p->worker[i], NULL);        /* every worker drains, then joins */
    pthread_mutex_destroy(&p->m);
    pthread_cond_destroy(&p->work);
}
```

Put the pieces together with the includes, a `pool_start` that sets the pool up and starts the
workers, a task that adds its argument to a shared total under its own mutex, and a `main` that
submits a hundred thousand of them and then shuts down, and you have `pool.c`:

```c
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

#define WORKERS 4
#define TASKS   100000

struct task { void (*fn)(void *); void *arg; struct task *next; };

struct pool {
    pthread_mutex_t m;
    pthread_cond_t  work;
    struct task *head, *tail;
    bool done;
    pthread_t worker[WORKERS];
};

static void *worker_loop(void *arg) {
    struct pool *p = arg;
    for (;;) {
        pthread_mutex_lock(&p->m);
        while (p->head == NULL && !p->done)      /* wait for work or shutdown */
            pthread_cond_wait(&p->work, &p->m);
        if (p->head == NULL && p->done) {        /* drained and told to stop */
            pthread_mutex_unlock(&p->m);
            break;
        }
        struct task *t = p->head;                /* take one task */
        p->head = t->next;
        if (p->head == NULL) p->tail = NULL;
        pthread_mutex_unlock(&p->m);
        t->fn(t->arg);                           /* run it outside the lock */
        free(t);
    }
    return NULL;
}

static void pool_submit(struct pool *p, void (*fn)(void *), void *arg) {
    struct task *t = malloc(sizeof *t);
    t->fn = fn; t->arg = arg; t->next = NULL;
    pthread_mutex_lock(&p->m);
    if (p->tail) p->tail->next = t; else p->head = t;
    p->tail = t;
    pthread_cond_signal(&p->work);               /* wake one idle worker */
    pthread_mutex_unlock(&p->m);
}

static void pool_start(struct pool *p) {
    pthread_mutex_init(&p->m, NULL);
    pthread_cond_init(&p->work, NULL);
    p->head = p->tail = NULL;
    p->done = false;
    for (int i = 0; i < WORKERS; i++)
        pthread_create(&p->worker[i], NULL, worker_loop, p);
}

static void pool_shutdown(struct pool *p) {
    pthread_mutex_lock(&p->m);
    p->done = true;
    pthread_cond_broadcast(&p->work);            /* wake every worker to see done */
    pthread_mutex_unlock(&p->m);
    for (int i = 0; i < WORKERS; i++)
        pthread_join(p->worker[i], NULL);        /* every worker drains, then joins */
    pthread_mutex_destroy(&p->m);
    pthread_cond_destroy(&p->work);
}

static long total = 0;
static pthread_mutex_t total_lock = PTHREAD_MUTEX_INITIALIZER;

static void add(void *arg) {                     /* one task: add its argument to total */
    pthread_mutex_lock(&total_lock);
    total += (intptr_t)arg;
    pthread_mutex_unlock(&total_lock);
}

int main(void) {
    struct pool p;
    pool_start(&p);
    for (intptr_t i = 1; i <= TASKS; i++)
        pool_submit(&p, add, (void *)i);
    pool_shutdown(&p);
    printf("total = %ld (expected %ld)\n", total, (long)TASKS * (TASKS + 1) / 2);
    return 0;
}
```

It reaches the exact sum every time, because every task runs:

```console
$ gcc -std=c23 -Wall -Wextra pool.c -o pool -lpthread
$ ./pool
total = 5000050000 (expected 5000050000)
$ ./pool
total = 5000050000 (expected 5000050000)
```

Shutdown uses `broadcast`, not `signal`, because any worker asleep at that moment must wake to
notice `done`, and a single `signal` wakes only one of them. The Mistakes box below shows what
happens to the rest. Joining every worker, and destroying the mutex and condition variable
only after, is what makes the pool clean. Built with AddressSanitizer, whose leak checker runs
at exit and reports any `malloc`ed task node that was never freed, it prints nothing beyond
the total:

```console
$ gcc -std=c23 -g -fsanitize=address -Wall -Wextra pool.c -o pool-asan
$ ./pool-asan
total = 5000050000 (expected 5000050000)
$ echo "exit $?"
exit 0
```

```quiz
id: pool-exit-condition
question: On what condition should a pool worker exit its loop?
options:
  - text: When the queue is empty and the pool has been told to shut down, so it drains all queued work first.
    correct: true
    why: Draining before stopping is what guarantees every submitted task runs.
  - text: As soon as the shutdown flag is set, whatever is still in the queue.
    why: That drops queued tasks that no worker has taken yet, so it must drain first.
  - text: When it has run one task, so each worker handles exactly one.
    why: A pool worker loops to handle many tasks, and exiting after one defeats the purpose.
  - text: When pthread_cond_wait returns, since that means shutdown.
    why: A return can be a new task or a spurious wakeup, so the loop must test the predicate again.
explain: "Exit only on empty-and-done. Checking done alone drops work still sitting in the queue."
```

```quiz
id: pool-shutdown-broadcast
question: Why does pool_shutdown use pthread_cond_broadcast rather than pthread_cond_signal?
options:
  - text: Every idle worker is waiting on the same condition variable, and all of them must wake to see `done` and exit, but signal would wake only one.
    correct: true
    why: With one signal, the other idle workers stay asleep and their joins block forever.
  - text: Broadcast delivers the tasks faster than signal.
    why: Neither call delivers tasks. They wake waiting threads, and shutdown must wake all of them.
  - text: Signal cannot be used during shutdown.
    why: Signal is legal, but it is not enough here, because all workers must wake, not one.
  - text: Broadcast frees the condition variable automatically.
    why: You still destroy the condition variable yourself after joining, and broadcast only wakes waiters.
explain: "At shutdown all workers must wake and observe done. Broadcast wakes them all, and a lone signal would leave some asleep and their joins would hang."
```

## Build it yourself

```task
id: pool-drain
title: Drain the queue on shutdown
goal: |
  In `~/lab/threads-and-synchronization/pool`, fix the worker loop in `pool.c`. `run_jobs`
  queues `njobs` tasks, each adding 1 to a shared total, starts the pool, then shuts it down,
  and returns the total, which must equal `njobs`, because a correct pool runs every queued
  task before its workers stop. The starter's worker exits as soon as the shutdown flag is
  set, even with tasks still in the queue, so most jobs are dropped, and their task nodes are
  never run or freed, which also leaks. Make a worker exit only once the queue is empty and
  the pool is done.
hints:
  - "The exit test is `p->head == NULL && p->done`, not `p->done` alone. Drain first, stop second."
  - "Keep the unlock on the exit path, then `break` out of the loop, or the next worker blocks on a mutex nobody holds a key to."
  - "Once the condition is right, every queued task runs, the total equals `njobs`, and no task node is leaked."
folder: /home/learner/lab/threads-and-synchronization/pool
setup: |
  mkdir -p /home/learner/lab/threads-and-synchronization/pool
  cd /home/learner/lab/threads-and-synchronization/pool
  [ -f ldflags ] || printf -- '-lpthread\n' > ldflags
  [ -f pool.h ] || cat > pool.h <<'H'
  /* Queue `njobs` jobs that each add 1 to a shared total, start a pool of worker threads,
     shut it down (running every queued job), and return the total, which must be njobs. */
  long run_jobs(int njobs);
  H
  [ -f pool.c ] || cat > pool.c <<'C'
  #include <stdlib.h>
  #include <pthread.h>
  #include "pool.h"

  #define WORKERS 4

  struct task { void (*fn)(void *); void *arg; struct task *next; };
  struct pool {
      pthread_mutex_t m; pthread_cond_t work;
      struct task *head, *tail; bool done;
      pthread_t worker[WORKERS];
  };

  static void *worker_loop(void *arg) {
      struct pool *p = arg;
      for (;;) {
          pthread_mutex_lock(&p->m);
          while (p->head == NULL && !p->done) pthread_cond_wait(&p->work, &p->m);
          if (p->done) {                     /* BUG: drops tasks still in the queue */
              pthread_mutex_unlock(&p->m);
              break;
          }
          struct task *t = p->head;
          p->head = t->next;
          if (p->head == NULL) p->tail = NULL;
          pthread_mutex_unlock(&p->m);
          t->fn(t->arg);
          free(t);
      }
      return NULL;
  }

  static void pool_init(struct pool *p) {
      pthread_mutex_init(&p->m, NULL); pthread_cond_init(&p->work, NULL);
      p->head = p->tail = NULL; p->done = false;
  }
  static void pool_start(struct pool *p) {
      for (int i = 0; i < WORKERS; i++) pthread_create(&p->worker[i], NULL, worker_loop, p);
  }
  static void pool_submit(struct pool *p, void (*fn)(void *), void *arg) {
      struct task *t = malloc(sizeof *t); t->fn = fn; t->arg = arg; t->next = NULL;
      pthread_mutex_lock(&p->m);
      if (p->tail) p->tail->next = t; else p->head = t;
      p->tail = t;
      pthread_cond_signal(&p->work);
      pthread_mutex_unlock(&p->m);
  }
  static void pool_shutdown(struct pool *p) {
      pthread_mutex_lock(&p->m); p->done = true; pthread_cond_broadcast(&p->work);
      pthread_mutex_unlock(&p->m);
      for (int i = 0; i < WORKERS; i++) pthread_join(p->worker[i], NULL);
      pthread_mutex_destroy(&p->m); pthread_cond_destroy(&p->work);
  }

  static long total;
  static pthread_mutex_t tl = PTHREAD_MUTEX_INITIALIZER;
  static void add_one(void *arg) { (void)arg; pthread_mutex_lock(&tl); total++; pthread_mutex_unlock(&tl); }

  long run_jobs(int njobs) {
      total = 0;
      struct pool p; pool_init(&p);
      for (int i = 0; i < njobs; i++) pool_submit(&p, add_one, NULL);
      pool_start(&p);
      pool_shutdown(&p);
      return total;
  }
  C
  [ -f main.c ] || cat > main.c <<'M'
  #include <stdio.h>
  #include "pool.h"
  int main(void) { printf("total = %ld\n", run_jobs(100000)); return 0; }
  M
checks:
  - name: every queued job runs and nothing leaks
    run: |
      cy-test /home/learner/lab/threads-and-synchronization/pool <<'T'
      #include <cy/assert.h>
      #include "pool.h"
      CY_TEST(drains_all) {
          CY_ASSERT_EQ(run_jobs(100000), 100000);
          CY_ASSERT_EQ(run_jobs(1), 1);
          CY_ASSERT_EQ(run_jobs(0), 0);
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/threads-and-synchronization/pool
  cat > pool.c <<'C'
  #include <stdlib.h>
  #include <pthread.h>
  #include "pool.h"

  #define WORKERS 4

  struct task { void (*fn)(void *); void *arg; struct task *next; };
  struct pool {
      pthread_mutex_t m; pthread_cond_t work;
      struct task *head, *tail; bool done;
      pthread_t worker[WORKERS];
  };

  static void *worker_loop(void *arg) {
      struct pool *p = arg;
      for (;;) {
          pthread_mutex_lock(&p->m);
          while (p->head == NULL && !p->done) pthread_cond_wait(&p->work, &p->m);
          if (p->head == NULL && p->done) {   /* drain first, stop only when empty */
              pthread_mutex_unlock(&p->m);
              break;
          }
          struct task *t = p->head;
          p->head = t->next;
          if (p->head == NULL) p->tail = NULL;
          pthread_mutex_unlock(&p->m);
          t->fn(t->arg);
          free(t);
      }
      return NULL;
  }

  static void pool_init(struct pool *p) {
      pthread_mutex_init(&p->m, NULL); pthread_cond_init(&p->work, NULL);
      p->head = p->tail = NULL; p->done = false;
  }
  static void pool_start(struct pool *p) {
      for (int i = 0; i < WORKERS; i++) pthread_create(&p->worker[i], NULL, worker_loop, p);
  }
  static void pool_submit(struct pool *p, void (*fn)(void *), void *arg) {
      struct task *t = malloc(sizeof *t); t->fn = fn; t->arg = arg; t->next = NULL;
      pthread_mutex_lock(&p->m);
      if (p->tail) p->tail->next = t; else p->head = t;
      p->tail = t;
      pthread_cond_signal(&p->work);
      pthread_mutex_unlock(&p->m);
  }
  static void pool_shutdown(struct pool *p) {
      pthread_mutex_lock(&p->m); p->done = true; pthread_cond_broadcast(&p->work);
      pthread_mutex_unlock(&p->m);
      for (int i = 0; i < WORKERS; i++) pthread_join(p->worker[i], NULL);
      pthread_mutex_destroy(&p->m); pthread_cond_destroy(&p->work);
  }

  static long total;
  static pthread_mutex_t tl = PTHREAD_MUTEX_INITIALIZER;
  static void add_one(void *arg) { (void)arg; pthread_mutex_lock(&tl); total++; pthread_mutex_unlock(&tl); }

  long run_jobs(int njobs) {
      total = 0;
      struct pool p; pool_init(&p);
      for (int i = 0; i < njobs; i++) pool_submit(&p, add_one, NULL);
      pool_start(&p);
      pool_shutdown(&p);
      return total;
  }
  C
  cy-build .
```

````mistakes
A subtler shutdown bug keeps the correct `empty && done` exit but uses `signal` instead of
`broadcast`. `poolsig.c` is `pool.c` with that one line in `pool_shutdown` changed:

```c
    pthread_cond_signal(&p->work);               /* wrong: wakes only one worker */
```

The nasty part is that the busy pool still passes, every run:

```console
$ gcc -std=c23 -Wall -Wextra poolsig.c -o poolsig
$ timeout 3 ./poolsig
total = 5000050000 (expected 5000050000)
$ echo "exit $?"
exit 0
```

With a hundred thousand tasks queued, all four workers are busy when `done` is set. None of
them is asleep, so none needs waking. Each one drains, finds the queue empty and `done` set,
and exits without ever calling `wait` again. Now make the pool idle at shutdown.
`poolidle.c` is `poolsig.c` with `TASKS` set to 10 and a `sleep(1)` from `<unistd.h>` just
before `pool_shutdown(&p)`, so the workers finish the ten tasks and fall asleep first:

```console
$ gcc -std=c23 -Wall -Wextra poolidle.c -o poolidle
$ timeout 3 ./poolidle
$ echo "exit $?"
exit 124
```

All four workers were asleep in `pthread_cond_wait`. The one signal woke one of them, it saw
`done` and exited, and the other three sleep on, because nothing will ever signal them again.
`pool_shutdown` blocks forever on the first of their joins, so the program never even prints
its total. A test that only runs a busy pool never sees this bug. Shutdown must wake every
worker, so it is always `pthread_cond_broadcast`. The rule from the condition-variables lesson
applies here at full scale. When a state change frees more than one waiter, broadcast.
````
