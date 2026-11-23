---
id: spsc-queue
title: "An SPSC queue"
summary: "Build a wait-free single-producer single-consumer ring buffer with two atomic indices and the right orders, then extend it to many producers with an MPSC linked queue."
minutes: 24
objectives:
  - "Build an SPSC ring where each index has exactly one writer and the orders pair up"
  - "Check a queue by counting that K items arrive in order, not by timing"
  - "Describe how an MPSC queue lets many producers append to one consumer"
sources:
  - title: "cppreference: memory_order (C)"
    url: https://en.cppreference.com/w/c/atomic/memory_order
  - title: "N3220: 7.17.3 Order and consistency"
    url: https://www.open-std.org/jtc1/sc22/wg14/www/docs/n3220.pdf
  - title: "Clang: ThreadSanitizer"
    url: https://clang.llvm.org/docs/ThreadSanitizer.html
resources:
  - title: "1024cores: Intrusive MPSC node-based queue"
    url: https://www.1024cores.net/home/lock-free-algorithms/queues/intrusive-mpsc-node-based-queue
    kind: article
    note: Dmitry Vyukov's queue, the one the second half of this lesson follows.
  - title: "Linux kernel: circular buffers"
    url: https://docs.kernel.org/core-api/circular-buffers.html
    kind: reference
    note: The same single-producer single-consumer ring, as the kernel documents its orders.
---

A network driver hands packets to a worker thread, and exactly one thread produces and exactly
one consumes. That restriction is a gift. A stack needs a compare-and-swap loop because any
thread can both push and pop. A queue with one producer and one consumer can be built so that
each shared variable is written by one thread only, and then no compare-and-swap is needed at
all, with no retry loop, no contention, and every operation finishing in a fixed number of
steps. That is *wait-free*, the strongest progress guarantee, and it is the queue behind most audio engines,
logging rings and driver-to-thread hand-offs.

## The ring

A *ring buffer* is a fixed array used as a circle. Two counters track it, `head`, where the
consumer reads next, and `tail`, where the producer writes next. Both only ever increase, and the
slot a counter names is the counter modulo the capacity. Making the capacity a power of two turns
the modulo into a mask, `count & (CAP - 1)`. The queue is empty when `head == tail` and full when
`tail - head == CAP`, and unsigned subtraction keeps that right even when the counters wrap.

The whole design is in who writes what. The producer writes `tail` and the slots. The consumer
writes `head`. Each reads the other's counter to know how much room or data there is. Here is
the top of `spsc.c`:

```c
#include <stdio.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <pthread.h>

#define CAP 1024                         /* a power of two, so index = count & (CAP - 1) */
#define K   1000000

struct ring {
    alignas(64) atomic_size_t head;      /* next slot to read, written only by the consumer */
    alignas(64) atomic_size_t tail;      /* next slot to write, written only by the producer */
    alignas(64) long buf[CAP];
};
static struct ring q;

static bool ring_push(struct ring *r, long v) {
    size_t t = atomic_load_explicit(&r->tail, memory_order_relaxed);
    size_t h = atomic_load_explicit(&r->head, memory_order_acquire);
    if (t - h == CAP) return false;                      /* full */
    r->buf[t & (CAP - 1)] = v;
    atomic_store_explicit(&r->tail, t + 1, memory_order_release);
    return true;
}

static bool ring_pop(struct ring *r, long *v) {
    size_t h = atomic_load_explicit(&r->head, memory_order_relaxed);
    size_t t = atomic_load_explicit(&r->tail, memory_order_acquire);
    if (h == t) return false;                            /* empty */
    *v = r->buf[h & (CAP - 1)];
    atomic_store_explicit(&r->head, h + 1, memory_order_release);
    return true;
}
```

Read `ring_push` slowly. The producer loads its own `tail` with relaxed, because nobody else
writes it. It loads `head` with acquire. That pairs with the consumer's release store of `head`,
and it means the consumer has finished reading a slot before the producer overwrites it. It
writes the value into the slot, then stores `tail + 1` with release, which publishes the slot's
contents. `ring_pop` is the mirror, relaxed on its own `head`, acquire on `tail` so it sees the
slot the producer published, then a release store of `head` handing the slot back. Two
release and acquire pairs, one per direction, are the entire synchronization.

The `alignas(64)` puts each hot field on its own cache line, and why that matters is the last
lesson of the module. The rest of `spsc.c` runs a producer pushing `0 .. K-1` against a consumer
in `main`:

```c
static void *producer(void *arg) {
    (void)arg;
    for (long i = 0; i < K; i++)
        while (!ring_push(&q, i)) { }
    return NULL;
}

int main(void) {
    pthread_t p;
    pthread_create(&p, NULL, producer, NULL);

    long got = 0, bad = 0, v;
    while (got < K) {
        if (!ring_pop(&q, &v)) continue;
        if (v != got) bad++;
        got++;
    }
    pthread_join(p, NULL);
    printf("received=%ld out_of_order=%ld empty_now=%d\n", got, bad, !ring_pop(&q, &v));
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra spsc.c -o spsc -lpthread
$ ./spsc
received=1000000 out_of_order=0 empty_now=1
$ ./spsc
received=1000000 out_of_order=0 empty_now=1
```

Exactly one million items arrive, in order, and the ring ends empty. That is the property to
test, how many got through and whether the sequence was intact. The speed of the run is not a
property, because it depends on the machine and the scheduler. Both threads spin when the ring is
full or empty, bounded by the other making progress, and the producer is joined.

Because no thread ever contends for a shared write, the compiled code needs no atomic
read-modify-write. Count the lock-prefixed or exchange instructions in the whole program:

```console
$ cy-asm spsc.c | grep -c "lock\|xchg"
0
```

Zero. On x86-64 every release store and acquire load is a plain `mov`, and the ring contains no
`fetch_add` or compare-exchange. On Arm they are the `stlr` and `ldar` from the memory orders
lesson, still with no read-modify-write. It is wait-free because there is nothing to retry.

## Many producers: MPSC

When several threads must feed one consumer, there is no way to keep a single-writer `tail`, so
the producers need one atomic operation on the shared end. The classic *MPSC* queue, multiple
producer and single consumer, is a linked list where producers append and only the consumer
removes. Each producer swaps itself into the tail with an `atomic_exchange`, which returns the
node that was there before, and then links that previous node to itself. Here is `mpsc.c` up to
its harness:

```c
#include <stdio.h>
#include <stdatomic.h>
#include <pthread.h>

#define NP  3
#define PER 100000

struct node { _Atomic(struct node *) next; long value; };

struct mpsc {
    _Atomic(struct node *) tail;         /* producers swap themselves in here */
    struct node *head;                   /* consumer only: the last node it consumed */
    struct node stub;
};

static void mpsc_push(struct mpsc *m, struct node *n) {
    atomic_store_explicit(&n->next, NULL, memory_order_relaxed);
    struct node *prev = atomic_exchange_explicit(&m->tail, n, memory_order_acq_rel);
    atomic_store_explicit(&prev->next, n, memory_order_release);   /* link after the swap */
}

static struct node *mpsc_pop(struct mpsc *m) {
    struct node *next = atomic_load_explicit(&m->head->next, memory_order_acquire);
    if (!next) return NULL;              /* empty, or a producer is between its two steps */
    m->head = next;
    return next;                         /* next becomes the new stub; read its value now */
}
```

The exchange is the single point where producers are ordered against each other. Whichever
swaps first goes first, and a producer never retries. There is a short window between a
producer's exchange and its link store where the list looks cut. The consumer just sees `NULL`
for that moment and tries again, so it never reads a half-linked node. The consumer keeps a
*stub*, a dummy node, so the list is never truly empty, and each node it pops becomes the new
stub. The harness runs three producers of 100,000 items against one consumer, and checks the
total and that each producer's own items arrive in order. The queue does not promise any order
between producers. Each value encodes its producer and its position, `p * PER + i`:

```c
static struct mpsc q;
static struct node pool[NP][PER];       /* every node is used once, never freed or reused */

static void *producer(void *arg) {
    long p = (long)arg;
    for (long i = 0; i < PER; i++) {
        pool[p][i].value = p * PER + i;
        mpsc_push(&q, &pool[p][i]);
    }
    return NULL;
}

int main(void) {
    q.head = &q.stub;
    atomic_store(&q.tail, &q.stub);
    pthread_t th[NP];
    for (long p = 0; p < NP; p++) pthread_create(&th[p], NULL, producer, (void *)p);

    long got = 0, bad = 0, want[NP] = {0};
    while (got < NP * PER) {
        struct node *n = mpsc_pop(&q);
        if (!n) continue;
        long p = n->value / PER, i = n->value % PER;
        if (i != want[p]) bad++;
        want[p] = i + 1;
        got++;
    }
    for (int p = 0; p < NP; p++) pthread_join(th[p], NULL);
    printf("received=%ld per_producer_out_of_order=%ld\n", got, bad);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra mpsc.c -o mpsc -lpthread
$ ./mpsc
received=300000 per_producer_out_of_order=0
$ ./mpsc
received=300000 per_producer_out_of_order=0
```

All 300,000 arrive and every producer's stream stays in order, and both programs also run clean
under `-fsanitize=thread`. This push is wait-free, one exchange and one store, while the
consumer's pop is not strictly wait-free, since it can transiently see an empty queue. Freeing popped nodes is the problem of the next lesson, which is
why this harness uses a fixed pool of nodes.

```quiz
id: spsc-writers
question: "Why does the SPSC ring need no compare-and-swap?"
options:
  - text: "Each index has exactly one writer: only the producer writes `tail`, only the consumer writes `head`."
    correct: true
    why: "With one writer per variable nothing can overwrite a concurrent update, so a plain release store suffices."
  - text: "Because the capacity is a power of two."
    why: "The power of two only makes the modulo a mask. It does not remove contention."
  - text: "Because the indices are declared `volatile`."
    why: "volatile gives no atomicity or ordering between threads, and atomics do."
  - text: "Because both threads run on the same core."
    why: "The design assumes two cores running at once. Same-core is not a requirement."
explain: "One writer per shared variable removes write-write contention, so the queue needs only release and acquire loads and stores and is wait-free."
```

```quiz
id: spsc-full
question: "A ring has `CAP = 8`, `head = 5`, `tail = 13`. What is its state, and what does `ring_push` return?"
options:
  - text: "Full, because `tail - head == 8`, so `ring_push` returns false."
    correct: true
    why: "The counters only grow, and the distance between them is the number of items, here the capacity."
  - text: "Empty, because 13 mod 8 equals 5."
    why: "Empty is head == tail as counters, not as slot indices, and here 8 items are queued."
  - text: "Half full, because 13 - 5 is 8 out of 16."
    why: "The capacity is 8, so 8 items means full."
  - text: "Undefined, because tail has passed head."
    why: "The counters are meant to run ahead, and unsigned subtraction keeps the distance correct."
explain: "head and tail count total pops and pushes, so tail - head is the number queued, and 8 equal to CAP means full."
```

```quiz
id: spsc-orders
question: "In `ring_push`, why is the load of `head` an acquire?"
options:
  - text: "It pairs with the consumer's release store of `head`, so the consumer has finished reading a slot before the producer overwrites it."
    correct: true
    why: "The release/acquire edge orders the consumer's read of the slot before the producer's write to it."
  - text: "To make the load atomic, which relaxed would not."
    why: "A relaxed load is atomic too. Acquire adds ordering."
  - text: "Because loads must always be acquire."
    why: "The producer's load of its own `tail` is correctly relaxed."
  - text: "To stop the consumer from reading `tail`."
    why: "Acquire does not block other threads. It orders this thread's later accesses."
explain: "The producer must not reuse a slot until the consumer is done with it. Acquire on `head` pairs with the consumer's release on `head` to guarantee that."
```

## Build it yourself

The starter ring has a finished `spsc_push` and an empty `spsc_pop`. Complete the consumer side
with the orders that pair with the producer's.

```task
id: spsc
title: Finish the SPSC ring
goal: |
  In `~/lab/atomics-and-lock-free/ring`, `spsc.c` has `spsc_push` done and `spsc_pop` returning
  false. Write `spsc_pop` so a consumer thread receives every pushed value exactly once and in
  order. The consumer owns `head`, so read it relaxed, read `tail` with acquire, copy the slot,
  then store `head + 1` with release.
hints:
  - "Empty is `h == t`. Return false without touching the slot."
  - "The slot is `r->buf[h & (SPSC_CAP - 1)]`. Copy it out before you publish the new head."
  - "`atomic_store_explicit(&r->head, h + 1, memory_order_release);` hands the slot back to the producer."
folder: /home/learner/lab/atomics-and-lock-free/ring
setup: |
  mkdir -p /home/learner/lab/atomics-and-lock-free/ring
  cd /home/learner/lab/atomics-and-lock-free/ring
  [ -f ldflags ] || printf -- '-lpthread\n' > ldflags
  [ -f spsc.h ] || cat > spsc.h <<'H'
  #include <stddef.h>
  #include <stdatomic.h>
  #include <stdbool.h>
  #define SPSC_CAP 8                       /* a power of two */
  /* Single producer, single consumer. Zero-initialise it. */
  struct spsc {
      atomic_size_t head;                  /* written only by the consumer */
      atomic_size_t tail;                  /* written only by the producer */
      long buf[SPSC_CAP];
  };
  bool spsc_push(struct spsc *r, long v);  /* false when full */
  bool spsc_pop(struct spsc *r, long *v);  /* false when empty */
  H
  [ -f spsc.c ] || cat > spsc.c <<'C'
  #include "spsc.h"

  bool spsc_push(struct spsc *r, long v) {
      size_t t = atomic_load_explicit(&r->tail, memory_order_relaxed);
      size_t h = atomic_load_explicit(&r->head, memory_order_acquire);
      if (t - h == SPSC_CAP) return false;
      r->buf[t & (SPSC_CAP - 1)] = v;
      atomic_store_explicit(&r->tail, t + 1, memory_order_release);
      return true;
  }

  /* TODO: the consumer side. */
  bool spsc_pop(struct spsc *r, long *v) { (void)r; (void)v; return false; }
  C
  [ -f main.c ] || cat > main.c <<'M'
  #include <stdio.h>
  #include "spsc.h"
  int main(void) {
      struct spsc r = {0};
      long v = 0;
      spsc_push(&r, 7);
      printf("pop ok=%d value=%ld\n", spsc_pop(&r, &v), v);
      return 0;
  }
  M
checks:
  - name: it is a FIFO that reports full and empty and survives wrap-around
    run: |
      cy-test /home/learner/lab/atomics-and-lock-free/ring <<'T'
      #include <cy/assert.h>
      #include "spsc.h"
      CY_TEST(fifo_full_empty) {
          struct spsc r = {0};
          long v = -1;
          CY_ASSERT(!spsc_pop(&r, &v));
          for (long i = 0; i < SPSC_CAP; i++) CY_ASSERT(spsc_push(&r, i));
          CY_ASSERT(!spsc_push(&r, 99));
          for (long i = 0; i < SPSC_CAP; i++) { CY_ASSERT(spsc_pop(&r, &v)); CY_ASSERT_EQ(v, i); }
          CY_ASSERT(!spsc_pop(&r, &v));
      }
      CY_TEST(wraps_around) {
          struct spsc r = {0};
          long v;
          for (long i = 0; i < 50 * SPSC_CAP; i++) {
              CY_ASSERT(spsc_push(&r, i));
              CY_ASSERT(spsc_pop(&r, &v));
              CY_ASSERT_EQ(v, i);
          }
      }
      T
    expect: ok
  - name: a consumer thread receives every item in order
    run: |
      timeout 120 cy-test /home/learner/lab/atomics-and-lock-free/ring <<'T'
      #include <pthread.h>
      #include <cy/assert.h>
      #include "spsc.h"
      #define K 400000
      static struct spsc q;
      static void *producer(void *arg) {
          (void)arg;
          for (long i = 0; i < K; i++) while (!spsc_push(&q, i)) { }
          return NULL;
      }
      CY_TEST(k_items_in_order) {
          pthread_t p;
          long got = 0, bad = 0, v;
          pthread_create(&p, NULL, producer, NULL);
          while (got < K) {
              if (!spsc_pop(&q, &v)) continue;
              if (v != got) bad++;
              got++;
          }
          pthread_join(p, NULL);
          CY_ASSERT_EQ(got, K);
          CY_ASSERT_EQ(bad, 0);
          CY_ASSERT(!spsc_pop(&q, &v));
      }
      T
    expect: ok
  - name: the producer and consumer each use acquire and release
    run: 'cd /home/learner/lab/atomics-and-lock-free/ring && grep -cE "memory_order_(acquire|release)" spsc.c; true'
    match: '[4-9]|[1-9][0-9]+'
solution: |
  cd /home/learner/lab/atomics-and-lock-free/ring
  cat > spsc.c <<'C'
  #include "spsc.h"

  bool spsc_push(struct spsc *r, long v) {
      size_t t = atomic_load_explicit(&r->tail, memory_order_relaxed);
      size_t h = atomic_load_explicit(&r->head, memory_order_acquire);
      if (t - h == SPSC_CAP) return false;
      r->buf[t & (SPSC_CAP - 1)] = v;
      atomic_store_explicit(&r->tail, t + 1, memory_order_release);
      return true;
  }

  bool spsc_pop(struct spsc *r, long *v) {
      size_t h = atomic_load_explicit(&r->head, memory_order_relaxed);
      size_t t = atomic_load_explicit(&r->tail, memory_order_acquire);
      if (h == t) return false;
      *v = r->buf[h & (SPSC_CAP - 1)];
      atomic_store_explicit(&r->head, h + 1, memory_order_release);
      return true;
  }
  C
  cy-build .
  cy-run .
```

````mistakes
An SPSC ring with relaxed indices delivers every item in order on a laptop, and is still a
data race, because nothing orders the producer's write of a slot before the consumer's read of
it. Replace every `memory_order_release` and `memory_order_acquire` in the lesson's ring with
`memory_order_relaxed` and ThreadSanitizer says so:

```console
$ sed 's/memory_order_release/memory_order_relaxed/g; s/memory_order_acquire/memory_order_relaxed/g' spsc.c > spsc_bad.c
$ gcc -std=c23 -g -O1 -fsanitize=thread spsc_bad.c -o spsc_bad_t -lpthread
$ ./spsc_bad_t 2>&1 | head -11 | sed "s/ (BuildId: [0-9a-f]*)//"
==================
WARNING: ThreadSanitizer: data race (pid=125511)
  Read of size 8 at 0xaaaad54d0100 by main thread:
    #0 ring_pop /home/learner/spsc-queue/spsc_bad.c:29 (spsc_bad_t+0xcac)
    #1 main /home/learner/spsc-queue/spsc_bad.c:47 (spsc_bad_t+0xd68)

  Previous write of size 8 at 0xaaaad54d0100 by thread T1:
    #0 ring_push /home/learner/spsc-queue/spsc_bad.c:20 (spsc_bad_t+0xc18)
    #1 producer /home/learner/spsc-queue/spsc_bad.c:37 (spsc_bad_t+0xc18)

  Location is global 'q' of size 8320 at 0xaaaad54d0080 (spsc_bad_t+0x20100)
```

The write is `r->buf[t & (CAP - 1)] = v` in `ring_push`, line 20, and the read is
`*v = r->buf[...]` in `ring_pop`, line 29. The race is on the slot itself, not the indices. The release store
of `tail` is what makes the slot visible to the consumer, and the acquire load of `tail` is what
lets the consumer see it. With the pair removed, the program passes its count and fails the
sanitizer, which is the difference between a ring that worked today and one that is correct.
````
