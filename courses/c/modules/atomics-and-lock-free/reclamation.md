---
id: reclamation
title: "Memory reclamation"
summary: "Free the nodes of a lock-free structure safely with hazard pointers, understand the epoch alternative, and keep hot atomics on separate cache lines to avoid false sharing."
minutes: 26
objectives:
  - "Explain why a lock-free pop cannot simply free the node it removed"
  - "Protect a node with a hazard pointer and free retired nodes only when none is protected"
  - "Pad hot atomics onto separate cache lines with alignas to avoid false sharing"
sources:
  - title: "AddressSanitizer"
    url: https://clang.llvm.org/docs/AddressSanitizer.html
  - title: "N3220: 6.7.6.2 Alignment specifiers"
    url: https://www.open-std.org/jtc1/sc22/wg14/www/docs/n3220.pdf
  - title: "man 3 getconf"
    url: https://man7.org/linux/man-pages/man1/getconf.1.html
resources:
  - title: "Michael: Hazard Pointers, safe memory reclamation for lock-free objects"
    url: https://www.cs.otago.ac.nz/cosc440/readings/hazard-pointers.pdf
    kind: article
    note: The paper that introduced hazard pointers, short and readable.
  - title: "Linux kernel: RCU concepts"
    url: https://docs.kernel.org/RCU/rcu.html
    kind: reference
    note: The kernel's production answer to the same problem, built on the epoch idea.
---

The lock-free stack of the last lesson never freed a node. Its test used a fixed array precisely to
avoid the question this lesson answers. A real queue or stack allocates nodes with `malloc` and
has to give them back, and that is where lock-free code is hardest. There is no lock to say "I am
done with this node", and another thread may be holding a stale pointer to it at this very
instant. Freeing too early is a use-after-free, and never freeing is a leak. This lesson shows the
bug, then the two standard cures.

## Why you cannot free in pop

In the Treiber stack, `pop` reads `old->next` before its compare-and-swap decides whether it won.
If another thread pops and frees `old` in that window, the first thread reads freed memory.
`uaf.c` is the stack with the obvious and wrong `free(pop())`:

```c
#include <stdio.h>
#include <stdlib.h>
#include <stdatomic.h>
#include <pthread.h>

#define NT 4
#define PER 50000

struct node { struct node *next; long value; };
static _Atomic(struct node *) head;

static void push(struct node *n) {
    struct node *old = atomic_load(&head);
    do {
        n->next = old;
    } while (!atomic_compare_exchange_weak(&head, &old, n));
}

static struct node *pop(void) {
    struct node *old = atomic_load(&head);
    while (old && !atomic_compare_exchange_weak(&head, &old, old->next)) { }
    return old;
}

static void *work(void *arg) {
    (void)arg;
    for (long i = 0; i < PER; i++) {
        struct node *n = malloc(sizeof *n);
        n->value = i;
        push(n);
        free(pop());                             /* frees at once: another thread may still read it */
    }
    return NULL;
}

int main(void) {
    pthread_t th[NT];
    for (int t = 0; t < NT; t++) pthread_create(&th[t], NULL, work, NULL);
    for (int t = 0; t < NT; t++) pthread_join(th[t], NULL);
    printf("done\n");
    return 0;
}
```

AddressSanitizer catches it, naming the read, the free, and the allocation. On the Arm host it
reported on every one of several runs, though a race this narrow is not promised to:

```console
$ gcc -std=c23 -g -fsanitize=address uaf.c -o uaf -lpthread
$ ./uaf 2>&1 | head -24
=================================================================
==126526==ERROR: AddressSanitizer: heap-use-after-free on address 0xfc1f91bf8170 at pc 0xaaaaaaea13ac bp 0xfbff8f7fe6c0 sp 0xfbff8f7fe6b0
READ of size 8 at 0xfc1f91bf8170 thread T1
    #0 0xaaaaaaea13a8 in pop /home/learner/reclamation/uaf.c:21
    #1 0xaaaaaaea1554 in work /home/learner/reclamation/uaf.c:31
    #2 0xffff92bb2408 in asan_thread_start ../../../../src/libsanitizer/asan/asan_interceptors.cpp:246
    #3 0xffff92a0c244 in start_thread nptl/pthread_create.c:454
    #4 0xffff92a76b98 in thread_start ../sysdeps/unix/sysv/linux/aarch64/clone3.S:75

0xfc1f91bf8170 is located 0 bytes inside of 16-byte region [0xfc1f91bf8170,0xfc1f91bf8180)
freed by thread T2 here:
    #0 0xffff92c46244 in free ../../../../src/libsanitizer/asan/asan_malloc_linux.cpp:51
    #1 0xaaaaaaea1558 in work /home/learner/reclamation/uaf.c:31
    #2 0xffff92bb2408 in asan_thread_start ../../../../src/libsanitizer/asan/asan_interceptors.cpp:246
    #3 0xffff92a0c244 in start_thread nptl/pthread_create.c:454
    #4 0xffff92a76b98 in thread_start ../sysdeps/unix/sysv/linux/aarch64/clone3.S:75

previously allocated by thread T4 here:
    #0 0xffff92c47354 in malloc ../../../../src/libsanitizer/asan/asan_malloc_linux.cpp:67
    #1 0xaaaaaaea1514 in work /home/learner/reclamation/uaf.c:28
    #2 0xffff92bb2408 in asan_thread_start ../../../../src/libsanitizer/asan/asan_interceptors.cpp:246
    #3 0xffff92a0c244 in start_thread nptl/pthread_create.c:454
    #4 0xffff92a76b98 in thread_start ../sysdeps/unix/sysv/linux/aarch64/clone3.S:75
```

`head -24` keeps the three stacks and cuts the thread-creation details after them. Line 21 is
`old->next` in `pop`, thread T1 reading a 16-byte node that thread T2 freed at line 31. Even
without the sanitizer the free is unsafe twice over. The stale reader may crash, and `malloc` may
hand the same address back to a new push, which is the ABA problem again, now with real memory
reuse. The fix is to separate removing a node from the structure from freeing it, and to free
only once nobody can still be reading it. This is *safe memory reclamation*.

## Hazard pointers

A *hazard pointer* is a published promise, "I am about to dereference this node, so do not free
it." Each thread owns a slot in a shared array of atomic pointers. Before reading through a node,
a thread writes the node's address into its slot, then re-checks that the node is still the head.
If it is not, it may already be freed, so the thread starts over. A popper does not free the node
it removed. It puts it on a private *retired list*. When the list grows, the thread *scans*. It
reads every hazard slot and frees only the retired nodes that no slot names.

`hp.c` starts like `uaf.c`, with a scan threshold and a count of freed nodes added:

```c
#include <stdio.h>
#include <stdlib.h>
#include <stdatomic.h>
#include <pthread.h>

#define NT 4
#define PER 50000
#define SCAN_AT 64                       /* scan once this many nodes are retired */

struct node { struct node *next; long value; };
static _Atomic(struct node *) head;
static atomic_long freed;                /* nodes a scan has freed, for the report */

static void push(struct node *n) {
    struct node *old = atomic_load(&head);
    do {
        n->next = old;
    } while (!atomic_compare_exchange_weak(&head, &old, n));
}

```

Then come the hazard slots, the new `pop`, and the scan:

```c
static _Atomic(struct node *) hazard[NT];        /* one published "I am reading this" slot per thread */
static struct node *retired[NT][SCAN_AT + 1];
static int nretired[NT];

static struct node *pop(int t) {
    struct node *old, *next;
    for (;;) {
        old = atomic_load(&head);
        if (!old) { atomic_store(&hazard[t], NULL); return NULL; }
        atomic_store(&hazard[t], old);           /* announce, then re-check it is still the head */
        if (atomic_load(&head) != old) continue;
        next = old->next;                        /* safe: nobody frees a node a hazard names */
        if (atomic_compare_exchange_weak(&head, &old, next)) break;
    }
    atomic_store_explicit(&hazard[t], NULL, memory_order_release);
    return old;
}

static void scan(int t) {
    int keep = 0;
    for (int i = 0; i < nretired[t]; i++) {
        struct node *n = retired[t][i];
        int busy = 0;
        for (int h = 0; h < NT; h++) if (atomic_load(&hazard[h]) == n) busy = 1;
        if (busy) retired[t][keep++] = n;        /* someone may still be reading it: try later */
        else { free(n); atomic_fetch_add(&freed, 1); }
    }
    nretired[t] = keep;
}

static void retire(int t, struct node *n) {
    retired[t][nretired[t]++] = n;
    if (nretired[t] >= SCAN_AT) scan(t);
}
```

The publish-then-recheck in `pop` is the heart. After announcing `old` in `hazard[t]`, the thread
reloads `head`. If it still equals `old`, then `old` was in the stack after the announcement, so
any thread that later removes and retires it will, on its scan, see the hazard and keep it. The
store of the hazard and the reload of `head` are both seq_cst, because the argument needs the
store to be globally ordered before the reload, and a release store is not enough here.

The harness runs four threads that each `malloc` a node, push it, pop one, record its value, and
`retire` it. Afterwards the main thread drains the stack and frees everything left, including
the nodes still on the retired lists. It checks the same count as before, and runs under both
sanitizers, whose leak and use-after-free detectors are the proof that nothing was freed early
and nothing was lost:

```c
static long popped[NT][PER];
static long npopped[NT];

static void *work(void *arg) {
    int t = (int)(long)arg;
    for (long i = 0; i < PER; i++) {
        struct node *n = malloc(sizeof *n);
        n->value = t * PER + i;
        push(n);
        struct node *got = pop(t);
        if (got) { popped[t][npopped[t]++] = got->value; retire(t, got); }
    }
    return NULL;
}

int main(void) {
    pthread_t th[NT];
    for (long t = 0; t < NT; t++) pthread_create(&th[t], NULL, work, (void *)t);
    for (int t = 0; t < NT; t++) pthread_join(th[t], NULL);

    static unsigned char seen[NT * PER];
    long got = 0;
    for (int t = 0; t < NT; t++)
        for (long i = 0; i < npopped[t]; i++) { seen[popped[t][i]]++; got++; }
    for (struct node *n; (n = pop(0)); ) { seen[n->value]++; got++; free(n); }
    for (int t = 0; t < NT; t++)                 /* every thread is joined: free what is left */
        for (int i = 0; i < nretired[t]; i++) free(retired[t][i]);

    long lost = 0, dup = 0;
    for (long v = 0; v < NT * PER; v++) { if (seen[v] == 0) lost++; if (seen[v] > 1) dup++; }
    printf("pushed=%d recovered=%ld lost=%ld duplicated=%ld scan_freed_some=%d\n",
           NT * PER, got, lost, dup, atomic_load(&freed) > 0);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra -g -fsanitize=address,undefined hp.c -o hp -lpthread
$ ./hp
pushed=200000 recovered=200000 lost=0 duplicated=0 scan_freed_some=1
$ ./hp
pushed=200000 recovered=200000 lost=0 duplicated=0 scan_freed_some=1
```

Every node came back once, the scan really did free memory along the way, `scan_freed_some=1`,
and AddressSanitizer reported nothing, no use-after-free and, with leak detection on, no leak.
Hazard pointers have a cost, one extra store and load per access and a scan that reads every
thread's slot. They bound the memory held back, though, however long a thread stalls.

## Epochs

The other standard scheme is *epoch-based reclamation*. There is one global *epoch* counter.
A thread announces the epoch it entered at when it begins a structure operation and marks itself
idle when it finishes. A removed node is retired along with the epoch it was removed in, and it
may be freed once every active thread has moved past that epoch, because then no thread can still
hold a pointer obtained before the removal. Epochs make the fast path cheaper than hazard
pointers, since a read costs one announcement per operation and not one per node, and they are
the idea behind the Linux kernel's RCU. The price is that one thread stalled inside an operation
stops all reclamation, so memory can pile up. Choose hazard pointers when a bounded memory
footprint matters and epochs when read speed does. The third option, a garbage collector, is not
available in C.

## False sharing

The second hazard in this lesson is a performance one, and it hits the best lock-free designs.
The processor moves memory between cores in cache lines, 64 bytes on this machine:

```console
$ getconf LEVEL1_DCACHE_LINESIZE
64
```

A core that writes a line must own it exclusively, so a write invalidates every other core's copy.
*False sharing* is when two threads write two different variables that happen to sit on the
same line. The variables are independent, but the line bounces between the cores on every
write. `fs.c` compares two atomic counters packed together with the same counters each on its
own line with `alignas(64)`, and two threads each increment their own counter 20 million times:

```c
#define _POSIX_C_SOURCE 200809L         /* for clock_gettime under -std=c23 */
#include <stdio.h>
#include <stddef.h>
#include <stdatomic.h>
#include <pthread.h>
#include <time.h>

#define N 20000000

struct shared { atomic_long a; atomic_long b; };
struct padded { alignas(64) atomic_long a; alignas(64) atomic_long b; };

static struct shared s;
static struct padded p;

static void *bump(void *arg) {
    atomic_long *c = arg;
    for (long i = 0; i < N; i++) atomic_fetch_add_explicit(c, 1, memory_order_relaxed);
    return NULL;
}

/* Run two threads, one per counter, and return the wall time in milliseconds. */
static long run(atomic_long *x, atomic_long *y) {
    struct timespec t0, t1;
    pthread_t a, b;
    clock_gettime(CLOCK_MONOTONIC, &t0);
    pthread_create(&a, NULL, bump, x);
    pthread_create(&b, NULL, bump, y);
    pthread_join(a, NULL);
    pthread_join(b, NULL);
    clock_gettime(CLOCK_MONOTONIC, &t1);
    return (t1.tv_sec - t0.tv_sec) * 1000 + (t1.tv_nsec - t0.tv_nsec) / 1000000;
}

int main(void) {
    printf("shared: offsetof(b) = %zu, sizeof = %zu\n", offsetof(struct shared, b), sizeof(struct shared));
    printf("padded: offsetof(b) = %zu, sizeof = %zu\n", offsetof(struct padded, b), sizeof(struct padded));
    long ms = run(&s.a, &s.b);
    printf("same line:      %ld + %ld, %ld ms\n", atomic_load(&s.a), atomic_load(&s.b), ms);
    ms = run(&p.a, &p.b);
    printf("separate lines: %ld + %ld, %ld ms\n", atomic_load(&p.a), atomic_load(&p.b), ms);
    return 0;
}
```

```console
$ gcc -std=c23 -O2 -Wall -Wextra fs.c -o fs -lpthread
$ ./fs
shared: offsetof(b) = 8, sizeof = 16
padded: offsetof(b) = 64, sizeof = 128
same line:      20000000 + 20000000, 228 ms
separate lines: 20000000 + 20000000, 32 ms
```

The counts are identical and exact, and the unpadded pair simply takes several times as long.
The ratio is hardware-dependent, and it moved between four and seven times across runs on the
Arm host here, which is why nothing in this course grades on time. In `struct shared` the two
counters are 8 bytes apart, so the same line. In `struct padded` they are
64 apart, one line each, and `sizeof` grew to 128 because each member is aligned to its own
line. That is the trade, memory for freedom from false sharing, spent only on the few variables
that different threads write often, such as the SPSC ring's `head` and `tail`.

You cannot see this with the course's instruction counter, and it is worth knowing why. Folders
`k1` and `k2` hold the same smaller program as `main.c`, with `-lpthread` in an `ldflags` file,
and `k2` also has `-DPAD` in its `cflags` file:

```c
#include <stdio.h>
#include <stdatomic.h>
#include <pthread.h>

#define N 200000

#ifdef PAD
struct pair { alignas(64) atomic_long a; alignas(64) atomic_long b; };
#else
struct pair { atomic_long a; atomic_long b; };
#endif

static struct pair c;

static void *bump(void *arg) {
    atomic_long *x = arg;
    for (long i = 0; i < N; i++) atomic_fetch_add_explicit(x, 1, memory_order_relaxed);
    return NULL;
}

int main(void) {
    pthread_t a, b;
    pthread_create(&a, NULL, bump, &c.a);
    pthread_create(&b, NULL, bump, &c.b);
    pthread_join(a, NULL);
    pthread_join(b, NULL);
    printf("%ld %ld, sizeof(struct pair) = %zu\n", atomic_load(&c.a), atomic_load(&c.b), sizeof(struct pair));
    return 0;
}
```

```console
$ cd k1 && cy-count . && ./prog
4115613
200000 200000, sizeof(struct pair) = 16
$ cd ../k2 && cy-count . && ./prog
4115622
200000 200000, sizeof(struct pair) = 128
```

The `sizeof` line proves the second build is padded, and the counts differ by nine instructions
out of four million, the extra digits `printf` writes. The two layouts run the same
instructions. The cost is not instructions but ownership of a line moving between cores, which
the instruction counter, running the threads one at a time, cannot see. The layout is what
you can check deterministically, so the task below grades the padding itself.

```quiz
id: reclaim-why
question: "Why can a lock-free `pop` not just `free` the node it removed?"
options:
  - text: "Another thread may have read the pointer already and be about to dereference it, so freeing now is a use-after-free."
    correct: true
    why: "No lock stops a concurrent reader, so the node must outlive every stale pointer."
  - text: "`free` is not thread-safe in C."
    why: "malloc and free are thread-safe. The problem is a stale pointer to a freed node."
  - text: "Compare-and-swap forbids freeing memory."
    why: "The compare-exchange is unrelated to the allocator."
  - text: "The node is still in the stack after a successful pop."
    why: "A successful pop removes it. The danger is other threads still reading it."
explain: "Removing a node from the structure is not the same as being safe to free it. Reclamation schemes wait until no thread can still hold a pointer to it."
```

```quiz
id: hazard-trace
question: "Thread A has published node N in its hazard slot. Thread B pops N and retires it, then runs a scan. What happens to N?"
options:
  - text: "It stays on B's retired list, because a hazard slot names it, and B frees it on a later scan once A clears the slot."
    correct: true
    why: "A scan frees only nodes that no hazard slot names."
  - text: "B frees it at once, since B removed it."
    why: "Removing is not freeing, and A may still be reading N."
  - text: "A is stopped, because the node was retired."
    why: "Reclamation never blocks readers. It delays the free."
  - text: "N is leaked forever."
    why: "It is freed once A's slot no longer names it."
explain: "The hazard slot is A's promise. B's scan sees it, keeps N, and tries again later, so A's read stays safe."
```

```quiz
id: false-sharing-which
question: "Which struct is more likely to suffer false sharing when thread 1 only writes `a` and thread 2 only writes `b`?"
options:
  - text: "`struct { atomic_long a; atomic_long b; };`, the two counters share one 64-byte line."
    correct: true
    why: "Independent variables on one line make the line bounce between the two cores."
  - text: "`struct { alignas(64) atomic_long a; alignas(64) atomic_long b; };`"
    why: "Each member starts on its own line, so the writes do not interfere."
  - text: "Neither, because different variables never share a cache line."
    why: "Cache lines are 64 bytes, and adjacent small variables share them."
  - text: "Both equally, because the threads write the same object."
    why: "They write different members, and padding separates them onto different lines."
explain: "False sharing needs unrelated hot variables on one line. alignas(64) puts each on its own."
```

## Build it yourself

A per-thread statistics block holds one counter per worker. The starter packs the counters
together, so every worker's increment invalidates its neighbors' line.

```task
id: padded-stats
title: Give each counter its own cache line
goal: |
  In `~/lab/atomics-and-lock-free/stats`, `stats.h` declares `struct slot`, one thread's counter,
  and a `struct stats` with `NSLOT` of them. The slots are packed 8 bytes apart, so they share
  cache lines. Change `struct slot` so each one is aligned to and fills its own 64-byte line,
  without changing the functions. The counts must stay exact under concurrent updates.
hints:
  - "Put `alignas(64)` on the counter member so the struct's alignment and size are 64."
  - "Then `sizeof(struct slot)` is 64 and consecutive slots are 64 bytes apart."
  - "In C23 `alignas` is a keyword, so no header is needed."
folder: /home/learner/lab/atomics-and-lock-free/stats
setup: |
  mkdir -p /home/learner/lab/atomics-and-lock-free/stats
  cd /home/learner/lab/atomics-and-lock-free/stats
  [ -f ldflags ] || printf -- '-lpthread\n' > ldflags
  [ -f stats.h ] || cat > stats.h <<'H'
  #include <stdatomic.h>
  #define NSLOT 4
  /* One worker's counter. Workers write their own slot all the time. */
  struct slot { atomic_long n; };
  struct stats { struct slot s[NSLOT]; };
  void stats_add(struct stats *st, int slot, long n);
  long stats_get(struct stats *st, int slot);
  H
  [ -f stats.c ] || cat > stats.c <<'C'
  #include "stats.h"

  void stats_add(struct stats *st, int slot, long n) {
      atomic_fetch_add_explicit(&st->s[slot].n, n, memory_order_relaxed);
  }
  long stats_get(struct stats *st, int slot) {
      return atomic_load_explicit(&st->s[slot].n, memory_order_relaxed);
  }
  C
  [ -f main.c ] || cat > main.c <<'M'
  #include <stdio.h>
  #include "stats.h"
  int main(void) {
      static struct stats st;
      stats_add(&st, 0, 5);
      printf("slot 0 = %ld, one slot is %zu bytes\n", stats_get(&st, 0), sizeof(struct slot));
      return 0;
  }
  M
checks:
  - name: each slot is aligned to and fills its own cache line
    run: |
      cy-test /home/learner/lab/atomics-and-lock-free/stats <<'T'
      #include <stddef.h>
      #include <cy/assert.h>
      #include "stats.h"
      CY_TEST(one_line_per_slot) {
          static struct stats st;
          CY_ASSERT(alignof(struct slot) >= 64);
          CY_ASSERT(sizeof(struct slot) >= 64);
          for (int i = 1; i < NSLOT; i++)
              CY_ASSERT((char *)&st.s[i] - (char *)&st.s[i - 1] >= 64);
      }
      T
    expect: ok
  - name: the counts are still exact with four writers
    run: |
      timeout 120 cy-test /home/learner/lab/atomics-and-lock-free/stats <<'T'
      #include <pthread.h>
      #include <cy/assert.h>
      #include "stats.h"
      static struct stats st;
      static void *work(void *arg) {
          int me = (int)(long)arg;
          for (int i = 0; i < 200000; i++) stats_add(&st, me, 1);
          return NULL;
      }
      CY_TEST(exact_counts) {
          pthread_t th[NSLOT];
          for (long t = 0; t < NSLOT; t++) pthread_create(&th[t], NULL, work, (void *)t);
          for (int t = 0; t < NSLOT; t++) pthread_join(th[t], NULL);
          for (int t = 0; t < NSLOT; t++) CY_ASSERT_EQ(stats_get(&st, t), 200000);
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/atomics-and-lock-free/stats
  cat > stats.h <<'H'
  #include <stdatomic.h>
  #define NSLOT 4
  /* One worker's counter, padded to its own 64-byte cache line. */
  struct slot { alignas(64) atomic_long n; };
  struct stats { struct slot s[NSLOT]; };
  void stats_add(struct stats *st, int slot, long n);
  long stats_get(struct stats *st, int slot);
  H
  cy-build .
  cy-run .
```

````mistakes
The first reclamation mistake is freeing a node the moment it is popped. Everything works in a
single-threaded test and in most threaded ones, because the window is tiny, and then it fails in
production under load with a corrupted list. AddressSanitizer turns the window into a report
whenever the threads collide, as in the lesson above:

```console
$ ./uaf 2>&1 | head -4
=================================================================
==126980==ERROR: AddressSanitizer: heap-use-after-free on address 0xfc1f8d83f0d0 at pc 0xaaaac04613ac bp 0xfbff8a3de6c0 sp 0xfbff8a3de6b0
READ of size 8 at 0xfc1f8d83f0d0 thread T3
    #0 0xaaaac04613a8 in pop /home/learner/reclamation/uaf.c:21
```

The line to read is the first frame. `pop` at line 21, the `old->next` read, is the stale access,
and the `freed by` section further down names the `free` at line 31 that raced it. Build every
lock-free structure that frees memory under `-fsanitize=address` and run it with several threads
long enough to collide. A clean run proves little, and a report is a certainty. Retire the node and free it
only after a scan finds no hazard, never at the pop.
````
