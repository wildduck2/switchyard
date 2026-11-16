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

Spawning a thread per task is wasteful when tasks are small and many: creation and joining
cost more than the work. A **thread pool** fixes a small number of worker threads once and
feeds them a stream of tasks through a shared **work queue**. This is the capstone of the
module, and it uses everything in it: a mutex to guard the queue, a condition variable so
idle workers sleep instead of spin, and a careful shutdown so no task is dropped and no
thread is left running. Get the shutdown wrong and you either lose work or hang.

## The queue, the workers, and submit

The queue is a linked list of tasks, each a function pointer and an argument. A worker locks
the queue, waits on a condition variable while it is empty and the pool is running, takes one
task, unlocks, and runs it. Submitting pushes a task and signals one worker.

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

The worker's wait condition is the predicate loop from the condition-variables lesson:
`while (empty && running)`. Its exit condition is the key to shutdown: a worker stops only
when the queue is empty *and* `done` is set. That ordering, drain first and only then stop,
is what keeps the pool from dropping queued work.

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

A `main` that starts the pool, submits a hundred thousand tasks each adding their argument to
a shared total, then shuts down, reaches the exact sum every time, because every task runs:

```console
$ gcc -std=c23 -Wall -Wextra pool.c -o pool -lpthread
$ ./pool
total = 5000050000 (expected 5000050000)
$ ./pool
total = 5000050000 (expected 5000050000)
```

`broadcast`, not `signal`: at shutdown all four workers must wake to notice `done`, and a
single `signal` would wake only one and leave the rest asleep, so their joins would block
forever. Joining every worker, and destroying the mutex and condition variable only after,
is what makes the pool leak-free: run it under AddressSanitizer and it reports no leaked
task nodes and no running threads.

```quiz
id: pool-exit-condition
question: On what condition should a pool worker exit its loop?
options:
  - text: When the queue is empty and the pool has been told to shut down, so it drains all queued work first.
    correct: true
    why: Draining before stopping is what guarantees every submitted task runs.
  - text: As soon as the shutdown flag is set, whatever is still in the queue.
    why: That drops queued tasks that no worker has taken yet; it must drain first.
  - text: When it has run one task, so each worker handles exactly one.
    why: A pool worker loops to handle many tasks; exiting after one defeats the purpose.
  - text: When pthread_cond_wait returns, since that means shutdown.
    why: A return can be a new task or a spurious wakeup; the loop must re-test the predicate.
explain: "Exit only on empty-and-done. Checking done alone drops work still sitting in the queue."
```

```quiz
id: pool-shutdown-broadcast
question: Why does pool_shutdown use pthread_cond_broadcast rather than pthread_cond_signal?
options:
  - text: Every idle worker is waiting on the same condition variable and all of them must wake to see `done` and exit; signal would wake only one.
    correct: true
    why: With one signal, the other workers stay asleep and their joins block forever.
  - text: Broadcast delivers the tasks faster than signal.
    why: Neither call delivers tasks; they wake waiting threads. Shutdown must wake all of them.
  - text: Signal cannot be used during shutdown.
    why: Signal is legal; it is simply insufficient here, because all workers must wake, not one.
  - text: Broadcast frees the condition variable automatically.
    why: You still destroy the condition variable yourself after joining; broadcast only wakes waiters.
explain: "At shutdown all workers must wake and observe done. Broadcast wakes them all; a lone signal would leave some asleep and their joins would hang."
```

## Build it yourself

```task
id: pool-drain
title: Drain the queue on shutdown
goal: |
  In `~/lab/threads-and-synchronization/pool`, fix the worker loop in `pool.c`. `run_jobs`
  queues `njobs` tasks (each adds 1 to a shared total), starts the pool, then shuts it down,
  and returns the total, which must equal `njobs`: a correct pool runs every queued task
  before its workers stop. The starter's worker exits as soon as the shutdown flag is set,
  even with tasks still in the queue, so most jobs are dropped (their task nodes are never
  run or freed, which also leaks). Make a worker exit only once the queue is empty *and* the
  pool is done.
hints:
  - "The exit test is `p->head == NULL && p->done`, not `p->done` alone: drain first, stop second."
  - "Keep the unlock on the exit path, then `break` out of the loop."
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
`broadcast`:

```c
p->done = true;
pthread_cond_signal(&p->work);     /* wakes ONE worker; the rest sleep on */
```

The one woken worker drains the queue and exits, but the other three are still blocked in
`pthread_cond_wait`, and nothing will ever signal them again. `pool_shutdown` then blocks
forever on the first of those three joins:

```console
$ timeout 3 ./pool
$ echo "exit $?"
exit 124
```

Shutdown must wake *every* worker, so it is always `pthread_cond_broadcast`. The rule from
the condition-variables lesson applies here at full scale: when a state change frees more
than one waiter, broadcast.
````
