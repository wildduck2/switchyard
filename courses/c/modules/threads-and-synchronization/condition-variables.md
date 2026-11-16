---
id: condition-variables
title: Condition variables
summary: "Make a thread wait until a condition holds with a condition variable, always checked in a predicate loop, and build a bounded producer/consumer that moves exactly as many items as the producer sends."
minutes: 22
objectives:
  - Wait for a condition with pthread_cond_wait, holding the mutex that guards the predicate
  - Always re-check the predicate in a while loop, never a single if
  - Signal or broadcast after changing the predicate, and give the wait a termination condition
sources:
  - title: "man 3 pthread_cond_wait"
    url: https://man7.org/linux/man-pages/man3/pthread_cond_wait.3p.html
  - title: "man 3 pthread_cond_signal"
    url: https://man7.org/linux/man-pages/man3/pthread_cond_signal.3p.html
  - title: "cppreference: cnd_wait"
    url: https://en.cppreference.com/w/c/thread/cnd_wait
resources:
  - title: "pthreads(7)"
    url: https://man7.org/linux/man-pages/man7/pthreads.7.html
    kind: reference
    note: The condition-variable calls alongside the mutex calls they always travel with.
---

A mutex lets one thread touch shared state at a time, but it cannot make a thread *wait for
something to become true*: a consumer that finds an empty queue should sleep until there is
work, not spin burning the CPU asking "is there anything yet?". The tool for "sleep until a
condition holds" is a **condition variable**, a `pthread_cond_t`. It is always paired with a
mutex: the mutex guards the shared state the condition is about, and the condition variable
is where threads wait for that state to change.

## wait, signal, and the mutex they share

Three calls do the work. **`pthread_cond_wait(&cv, &m)`** atomically unlocks `m` and puts
the thread to sleep; when it is woken it re-locks `m` before returning, so the thread is back
inside the critical section. **`pthread_cond_signal(&cv)`** wakes one waiter;
**`pthread_cond_broadcast(&cv)`** wakes all of them. You call `wait` only while holding the
mutex, and you call `signal` or `broadcast` after changing the state the waiters care about.

The one rule that makes all of this correct: **wait inside a loop that re-checks the
predicate**, never a bare `if`. Here is why. This program sets a flag and signals, *then*
starts the thread that waits on a plain `wait` with no loop:

```c
static bool ready = false;
static pthread_mutex_t m = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t cv = PTHREAD_COND_INITIALIZER;

static void *waiter(void *arg) {
    (void)arg;
    pthread_mutex_lock(&m);
    pthread_cond_wait(&cv, &m);     /* BUG: waits even if ready is already set */
    pthread_mutex_unlock(&m);
    puts("waiter woke up");
    return NULL;
}

int main(void) {
    pthread_mutex_lock(&m);
    ready = true;
    pthread_cond_signal(&cv);       /* signal sent before any thread is waiting */
    pthread_mutex_unlock(&m);

    pthread_t t;
    pthread_create(&t, NULL, waiter, NULL);
    pthread_join(t, NULL);          /* never returns: the wakeup was lost */
    puts("done");
    return 0;
}
```

The signal fired before the waiter ever called `wait`, so it woke nobody: a condition
variable has no memory. The waiter then sleeps for a wakeup that already happened and will
never come again. The program hangs, which we catch with a bounded `timeout` (exit status
124 is "the timeout fired"):

```console
$ gcc -std=c23 -Wall -Wextra lost.c -o lost -lpthread
$ timeout 2 ./lost
$ echo "exit $?"
exit 124
```

The fix is to check the predicate first, and keep checking it after every wakeup, with a
`while` loop. If the condition is already true, the thread never waits at all:

```c
    pthread_mutex_lock(&m);
    while (!ready)                  /* check the predicate first, and after each wakeup */
        pthread_cond_wait(&cv, &m);
    pthread_mutex_unlock(&m);
```

```console
$ gcc -std=c23 -Wall -Wextra found.c -o found -lpthread
$ timeout 2 ./found
waiter woke up
done
$ echo "exit $?"
exit 0
```

The loop also handles a **spurious wakeup**: `pthread_cond_wait` is permitted to return
without any signal, so even a lone waiter must re-test its predicate rather than assume a
return means the condition holds. The rule is absolute: the thing you wait on is a boolean
predicate over shared state, and you wait in a `while` loop on that predicate.

## A bounded producer and consumer

Put it together. A producer sends `K` items through a buffer that holds at most `CAP` at
once; a consumer takes them. The producer waits while the buffer is full; the consumer waits
while it is empty. Each side signals the other after it changes the count. The producer sets
a `done` flag and broadcasts when it has sent the last item, which is the consumer's
**termination condition**, the thing that lets its wait loop end instead of blocking
forever.

```c
#define CAP 4            /* the bounded buffer holds at most 4 items */
#define K   100000       /* the producer sends exactly this many */

static int buf[CAP];
static int count = 0, head = 0, tail = 0;
static bool done = false;
static pthread_mutex_t m = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t not_full  = PTHREAD_COND_INITIALIZER;
static pthread_cond_t not_empty = PTHREAD_COND_INITIALIZER;

static void *producer(void *arg) {
    (void)arg;
    for (int i = 1; i <= K; i++) {
        pthread_mutex_lock(&m);
        while (count == CAP)                 /* wait while full: a predicate loop */
            pthread_cond_wait(&not_full, &m);
        buf[tail] = i;
        tail = (tail + 1) % CAP;
        count++;
        pthread_cond_signal(&not_empty);
        pthread_mutex_unlock(&m);
    }
    pthread_mutex_lock(&m);
    done = true;                             /* no more items will arrive */
    pthread_cond_broadcast(&not_empty);
    pthread_mutex_unlock(&m);
    return NULL;
}

static void *consumer(void *arg) {
    long *sum = arg;
    *sum = 0;
    for (;;) {
        pthread_mutex_lock(&m);
        while (count == 0 && !done)          /* wait while empty and not done */
            pthread_cond_wait(&not_empty, &m);
        if (count == 0 && done) {            /* drained and no more coming: stop */
            pthread_mutex_unlock(&m);
            break;
        }
        int item = buf[head];
        head = (head + 1) % CAP;
        count--;
        pthread_cond_signal(&not_full);
        pthread_mutex_unlock(&m);
        *sum += item;                        /* process outside the lock */
    }
    return NULL;
}
```

With `main` creating both, joining both, and printing the consumed sum, the sum is the same
every run, because exactly `K` items cross the buffer:

```console
$ gcc -std=c23 -Wall -Wextra pc.c -o pc -lpthread
$ ./pc
consumed sum = 5000050000 (expected 5000050000)
$ ./pc
consumed sum = 5000050000 (expected 5000050000)
```

Two predicates, two condition variables: `not_full` for "there is room" and `not_empty` for
"there is an item". Each is waited on in a `while`, and each is signaled after the count it
depends on changes. The `done` flag plus the `count == 0 && done` test is what makes the
consumer stop: without it, the consumer drains the buffer and then waits on `not_empty`
forever.

```quiz
id: why-while-not-if
question: Why must pthread_cond_wait be called in a while loop that re-checks the predicate, not after a single if?
options:
  - text: The thread can wake without the condition being true (a spurious wakeup, or another thread got there first), so it must re-test before proceeding.
    correct: true
    why: wait may return spuriously, and with several waiters another may consume the state first; only a re-check is safe.
  - text: A while loop makes pthread_cond_wait faster than an if.
    why: The construct does not change the call's speed; it changes correctness.
  - text: pthread_cond_wait cannot appear inside an if statement.
    why: It can appear anywhere; the point is that a single check is not enough.
  - text: The while loop is only needed when there is exactly one waiter.
    why: It is needed with any number of waiters, and even one, because of spurious wakeups.
explain: "wait can return without a matching signal, and another thread may consume the condition first. Re-check the predicate in a loop every time."
```

```quiz
id: trace-lost-wakeup
question: "A program sets `ready = true` and calls `pthread_cond_signal` while holding the mutex, then creates a thread that locks the mutex and calls `pthread_cond_wait` with no surrounding loop. What happens?"
options:
  - text: The new thread blocks forever, because the signal fired before it waited and was lost.
    correct: true
    why: A condition variable keeps no memory of a signal; waiting after it was sent misses it entirely.
  - text: The new thread returns immediately, because the earlier signal is remembered.
    why: Signals are not queued; one sent with no waiter is simply gone.
  - text: The program crashes with a sanitizer error.
    why: It is a lost-wakeup hang, not a memory error; nothing is detected, it just never finishes.
  - text: The behavior is the same with or without a loop around the wait.
    why: A while loop on the predicate would see ready is already true and never wait, avoiding the hang.
explain: "The lost wakeup is exactly why you test the predicate before waiting: `while (!ready) pthread_cond_wait(...)` never sleeps when ready is already set."
```

## Build it yourself

```task
id: bounded-queue
title: Move every item through a bounded queue
goal: |
  In `~/lab/threads-and-synchronization/queue`, fix `move_items()` in `queue.c`. It runs a
  producer that enqueues `items[0..n)` into a bounded queue of capacity `cap`, and a consumer
  that drains the queue, and returns how many items the consumer took (writing their total
  through `sum`). The producer's loop is correct, but it never tells the consumer it has
  finished, so after the last item is drained the consumer waits on `not_empty` forever and
  the program hangs. Add the termination signal so the consumer stops once the queue is empty
  and the producer is done.
hints:
  - "After the producer's loop, lock the mutex, set `q->done = true`, broadcast `not_empty`, and unlock."
  - "The consumer already stops on `count == 0 && done`; it just never sees `done` become true until you set it."
  - "Broadcast, not signal: if more than one consumer could be waiting, all of them need to wake and see `done`."
folder: /home/learner/lab/threads-and-synchronization/queue
setup: |
  mkdir -p /home/learner/lab/threads-and-synchronization/queue
  cd /home/learner/lab/threads-and-synchronization/queue
  [ -f ldflags ] || printf -- '-lpthread\n' > ldflags
  [ -f queue.h ] || cat > queue.h <<'H'
  /* Spawn a producer that enqueues items[0..n) into a bounded queue of capacity cap, and a
     consumer that drains it. Return the number of items consumed; *sum gets their total. */
  long move_items(const int *items, int n, int cap, long *sum);
  H
  [ -f queue.c ] || cat > queue.c <<'C'
  #include <pthread.h>
  #include <stdlib.h>
  #include "queue.h"

  struct q {
      int *buf; int cap, count, head, tail; bool done;
      pthread_mutex_t m; pthread_cond_t not_full, not_empty;
      const int *items; int n; long consumed; long sum;
  };

  static void *producer(void *arg) {
      struct q *q = arg;
      for (int i = 0; i < q->n; i++) {
          pthread_mutex_lock(&q->m);
          while (q->count == q->cap) pthread_cond_wait(&q->not_full, &q->m);
          q->buf[q->tail] = q->items[i];
          q->tail = (q->tail + 1) % q->cap;
          q->count++;
          pthread_cond_signal(&q->not_empty);
          pthread_mutex_unlock(&q->m);
      }
      /* BUG: never sets done / broadcasts, so the consumer waits forever at the end. */
      return NULL;
  }

  static void *consumer(void *arg) {
      struct q *q = arg;
      for (;;) {
          pthread_mutex_lock(&q->m);
          while (q->count == 0 && !q->done) pthread_cond_wait(&q->not_empty, &q->m);
          if (q->count == 0 && q->done) { pthread_mutex_unlock(&q->m); break; }
          int item = q->buf[q->head];
          q->head = (q->head + 1) % q->cap;
          q->count--;
          pthread_cond_signal(&q->not_full);
          pthread_mutex_unlock(&q->m);
          q->consumed++;
          q->sum += item;
      }
      return NULL;
  }

  long move_items(const int *items, int n, int cap, long *sum) {
      struct q q = {0};
      q.buf = malloc((size_t)cap * sizeof *q.buf);
      q.cap = cap; q.items = items; q.n = n;
      pthread_mutex_init(&q.m, NULL);
      pthread_cond_init(&q.not_full, NULL);
      pthread_cond_init(&q.not_empty, NULL);
      pthread_t p, c;
      pthread_create(&p, NULL, producer, &q);
      pthread_create(&c, NULL, consumer, &q);
      pthread_join(p, NULL);
      pthread_join(c, NULL);
      pthread_mutex_destroy(&q.m);
      pthread_cond_destroy(&q.not_full);
      pthread_cond_destroy(&q.not_empty);
      free(q.buf);
      *sum = q.sum;
      return q.consumed;
  }
  C
  [ -f main.c ] || cat > main.c <<'M'
  #include <stdio.h>
  #include "queue.h"
  int main(void) {
      int items[10]; for (int i = 0; i < 10; i++) items[i] = i + 1;
      long sum;
      long c = move_items(items, 10, 4, &sum);
      printf("%ld %ld\n", c, sum);
      return 0;
  }
  M
checks:
  - name: the consumer takes every item and the run terminates
    run: |
      timeout 30 cy-test /home/learner/lab/threads-and-synchronization/queue <<'T'
      #include <cy/assert.h>
      #include "queue.h"
      CY_TEST(moves_all) {
          int items[1000]; long want = 0;
          for (int i = 0; i < 1000; i++) { items[i] = i + 1; want += items[i]; }
          long sum; long c = move_items(items, 1000, 4, &sum);
          CY_ASSERT_EQ(c, 1000);
          CY_ASSERT_EQ(sum, want);
          long s2; long c2 = move_items(items, 1000, 1, &s2);
          CY_ASSERT_EQ(c2, 1000);
          CY_ASSERT_EQ(s2, want);
      }
      T
    expect: ok
    timeout: 40
solution: |
  cd /home/learner/lab/threads-and-synchronization/queue
  cat > queue.c <<'C'
  #include <pthread.h>
  #include <stdlib.h>
  #include "queue.h"

  struct q {
      int *buf; int cap, count, head, tail; bool done;
      pthread_mutex_t m; pthread_cond_t not_full, not_empty;
      const int *items; int n; long consumed; long sum;
  };

  static void *producer(void *arg) {
      struct q *q = arg;
      for (int i = 0; i < q->n; i++) {
          pthread_mutex_lock(&q->m);
          while (q->count == q->cap) pthread_cond_wait(&q->not_full, &q->m);
          q->buf[q->tail] = q->items[i];
          q->tail = (q->tail + 1) % q->cap;
          q->count++;
          pthread_cond_signal(&q->not_empty);
          pthread_mutex_unlock(&q->m);
      }
      pthread_mutex_lock(&q->m);
      q->done = true;
      pthread_cond_broadcast(&q->not_empty);
      pthread_mutex_unlock(&q->m);
      return NULL;
  }

  static void *consumer(void *arg) {
      struct q *q = arg;
      for (;;) {
          pthread_mutex_lock(&q->m);
          while (q->count == 0 && !q->done) pthread_cond_wait(&q->not_empty, &q->m);
          if (q->count == 0 && q->done) { pthread_mutex_unlock(&q->m); break; }
          int item = q->buf[q->head];
          q->head = (q->head + 1) % q->cap;
          q->count--;
          pthread_cond_signal(&q->not_full);
          pthread_mutex_unlock(&q->m);
          q->consumed++;
          q->sum += item;
      }
      return NULL;
  }

  long move_items(const int *items, int n, int cap, long *sum) {
      struct q q = {0};
      q.buf = malloc((size_t)cap * sizeof *q.buf);
      q.cap = cap; q.items = items; q.n = n;
      pthread_mutex_init(&q.m, NULL);
      pthread_cond_init(&q.not_full, NULL);
      pthread_cond_init(&q.not_empty, NULL);
      pthread_t p, c;
      pthread_create(&p, NULL, producer, &q);
      pthread_create(&c, NULL, consumer, &q);
      pthread_join(p, NULL);
      pthread_join(c, NULL);
      pthread_mutex_destroy(&q.m);
      pthread_cond_destroy(&q.not_full);
      pthread_cond_destroy(&q.not_empty);
      free(q.buf);
      *sum = q.sum;
      return q.consumed;
  }
  C
  cy-build .
```

````mistakes
Signaling without holding the mutex, or signaling before you change the predicate, is how
wakeups get lost:

```c
count++;
pthread_mutex_unlock(&m);
pthread_cond_signal(&not_empty);   /* risky: unlocked, and after the state is visible */
```

Keep the change to the predicate and the signal together inside the critical section:
`count++;` then `pthread_cond_signal(&not_empty);` then `unlock`. And whenever more than one
thread could be waiting on a change that frees them all, such as a `done` flag, use
`pthread_cond_broadcast`, not `pthread_cond_signal`: `signal` wakes one waiter, and the
others would sleep on forever.
````
