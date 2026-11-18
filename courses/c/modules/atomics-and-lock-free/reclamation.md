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
has to give them back, and that is where lock-free code is hardest: there is no lock to say "I am
done with this node", and another thread may be holding a stale pointer to it at this very
instant. Freeing too early is a use-after-free; never freeing is a leak. This lesson shows the
bug, then the two standard cures.

## Why you cannot free in pop

In the Treiber stack, `pop` reads `old->next` *before* its compare-and-swap decides whether it won.
If another thread pops and frees `old` in that window, the first thread reads freed memory. Here
is the stack with the obvious (wrong) `free(pop())`:

```c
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
```

AddressSanitizer catches it on the first run, naming the read, the free, and the allocation:

```console
$ gcc -std=c23 -g -fsanitize=address uaf.c -o uaf -lpthread
$ ./uaf 2>&1 | head -24
=================================================================
==81721==ERROR: AddressSanitizer: heap-use-after-free on address 0x7b48103eb490 at pc 0x55a3e06f571b bp 0x7b280cffcc50 sp 0x7b280cffcc40
READ of size 8 at 0x7b48103eb490 thread T3
    #0 0x55a3e06f571a in pop /home/learner/cap/i/uaf.c:19
    #1 0x55a3e06f5894 in work /home/learner/cap/i/uaf.c:29
    #2 0x7f2811565a80 in asan_thread_start ../../../../src/libsanitizer/asan/asan_interceptors.cpp:246
    #3 0x7f2811384df9 in start_thread nptl/pthread_create.c:454
    #4 0x7f28114185cb in __clone3 ../sysdeps/unix/sysv/linux/x86_64/clone3.S:78

0x7b48103eb490 is located 0 bytes inside of 16-byte region [0x7b48103eb490,0x7b48103eb4a0)
freed by thread T2 here:
    #0 0x7f281162c3ff in free ../../../../src/libsanitizer/asan/asan_malloc_linux.cpp:51
    #1 0x55a3e06f589c in work /home/learner/cap/i/uaf.c:29
    #2 0x7f2811565a80 in asan_thread_start ../../../../src/libsanitizer/asan/asan_interceptors.cpp:246
    #3 0x7f2811384df9 in start_thread nptl/pthread_create.c:454

previously allocated by thread T2 here:
    #0 0x7f281162d60f in malloc ../../../../src/libsanitizer/asan/asan_malloc_linux.cpp:67
    #1 0x55a3e06f584e in work /home/learner/cap/i/uaf.c:26
    #2 0x7f2811565a80 in asan_thread_start ../../../../src/libsanitizer/asan/asan_interceptors.cpp:246
    #3 0x7f2811384df9 in start_thread nptl/pthread_create.c:454

Thread T3 created by T0 here:
    #0 0x7f2811623f80 in pthread_create ../../../../src/libsanitizer/asan/asan_interceptors.cpp:257
```

Line 19 is `old->next` in `pop`, thread T3 reading a 16-byte node that thread T2 freed at line 29. Even
without the sanitizer the free is unsafe twice over: the stale reader may crash, and `malloc` may
hand the same address back to a new push, which is the ABA problem again, now with real memory
reuse. The fix is to separate *removing* a node from the structure from *freeing* it, and to free
only once nobody can still be reading it. This is **safe memory reclamation**.

## Hazard pointers

A **hazard pointer** is a published promise: "I am about to dereference this node; do not free
it." Each thread owns a slot in a shared array of atomic pointers. Before reading through a node,
a thread writes the node's address into its slot, then re-checks that the node is still the head
(if it is not, it may already be freed, so start over). A popper does not free the node it
removed; it puts it on a private **retired list**. When the list grows, the thread **scans**:
it reads every hazard slot and frees only the retired nodes that no slot names.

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
reloads `head`: if it still equals `old`, then `old` was in the stack *after* the announcement, so
any thread that later removes and retires it will, on its scan, see the hazard and keep it. The
store of the hazard and the reload of `head` are both seq_cst, because the argument needs the
store to be globally ordered before the reload; a release store is not enough here.

The harness runs four threads that each `malloc` a node, push it, pop one, record its value, and
`retire` it; afterwards the main thread drains the stack and frees everything left. It checks the
same count as before, and runs under both sanitizers, whose leak and use-after-free detectors
are the proof that nothing was freed early and nothing was lost:

```console
$ gcc -std=c23 -Wall -Wextra -g -fsanitize=address,undefined hp.c -o hp -lpthread
$ ./hp
pushed=200000 recovered=200000 lost=0 duplicated=0 scan_freed_some=1
$ ./hp
pushed=200000 recovered=200000 lost=0 duplicated=0 scan_freed_some=1
```

Every node came back once, the scan really did free memory along the way (`scan_freed_some=1`),
and AddressSanitizer reported nothing: no use-after-free, and with leak detection on, no leak.
Hazard pointers have a cost: one extra store and load per access, and a scan that reads every
thread's slot. They bound the memory held back, though, however long a thread stalls.

## Epochs

The other standard scheme is **epoch-based reclamation**. There is one global **epoch** counter.
A thread announces the epoch it entered at when it begins a structure operation and marks itself
idle when it finishes. A removed node is retired along with the epoch it was removed in, and it
may be freed once every active thread has moved past that epoch, because then no thread can still
hold a pointer obtained before the removal. Epochs make the fast path cheaper than hazard
pointers, since a read costs one announcement per operation and not one per node, and they are
the idea behind the Linux kernel's RCU. The price is that one thread stalled inside an operation
stops *all* reclamation, so memory can pile up. Choose hazard pointers when a bounded memory
footprint matters and epochs when read speed does; the third option, a garbage collector, is not
available in C.

## False sharing

The second hazard in this lesson is a performance one, and it hits the best lock-free designs.
The processor moves memory between cores in **cache lines**, 64 bytes on this machine:

```console
$ getconf LEVEL1_DCACHE_LINESIZE
64
```

A core that writes a line must own it exclusively, so a write invalidates every other core's copy.
**False sharing** is when two threads write two *different* variables that happen to sit on the
same line: the variables are independent, but the line bounces between the cores on every write.
Two atomic counters packed together, versus the same counters each on its own line with
`alignas(64)`:

```c
struct shared { atomic_long a; atomic_long b; };
struct padded { alignas(64) atomic_long a; alignas(64) atomic_long b; };
```

Two threads each increment their own counter 20 million times:

```console
$ gcc -std=c23 -O2 -Wall -Wextra fs.c -o fs -lpthread
$ ./fs
shared: offsetof(b) = 8, sizeof = 16
padded: offsetof(b) = 64, sizeof = 128
same line:      20000000 + 20000000, 257 ms
separate lines: 20000000 + 20000000, 91 ms
```

The counts are identical and exact; the unpadded pair simply takes nearly three times as long,
on this machine (the ratio is hardware-dependent, which is why nothing here grades on time). In
`struct shared` the two counters are 8 bytes apart, so the same line. In `struct padded` they are
64 apart, one line each, and `sizeof` doubled because each member is aligned to its own line.
That is the trade: memory for freedom from false sharing, spent only on the few variables that
different threads write often, such as the SPSC ring's `head` and `tail`.

You cannot see this with the course's instruction counter, and it is worth knowing why. Two builds
of a smaller version, one unpadded and one with `-DPAD` added to the project's `cflags` file:

```console
$ cd k1 && cy-count .
4128323
$ cd ../k2 && cy-count .
4128420
```

The counts differ by 97 instructions out of four million: the two layouts run the same
instructions. The cost is not instructions but ownership of a line moving between cores, which
the instruction counter, running the threads one at a time, cannot see. The layout is what
you can check deterministically, so the task below grades the padding itself.

```quiz
id: reclaim-why
question: "Why can a lock-free `pop` not just `free` the node it removed?"
options:
  - text: "Another thread may have read the pointer already and be about to dereference it; freeing now is a use-after-free."
    correct: true
    why: "No lock stops a concurrent reader; the node must outlive every stale pointer."
  - text: "`free` is not thread-safe in C."
    why: "malloc and free are thread-safe; the problem is a stale pointer to a freed node."
  - text: "Compare-and-swap forbids freeing memory."
    why: "The compare-exchange is unrelated to the allocator."
  - text: "The node is still in the stack after a successful pop."
    why: "A successful pop removes it; the danger is other threads still reading it."
explain: "Removing a node from the structure is not the same as being safe to free it. Reclamation schemes wait until no thread can still hold a pointer to it."
```

```quiz
id: hazard-trace
question: "Thread A has published node N in its hazard slot. Thread B pops N and retires it, then runs a scan. What happens to N?"
options:
  - text: "It stays on B's retired list, because a hazard slot names it; B frees it on a later scan once A clears the slot."
    correct: true
    why: "A scan frees only nodes that no hazard slot names."
  - text: "B frees it at once, since B removed it."
    why: "Removing is not freeing; A may still be reading N."
  - text: "A is stopped, because the node was retired."
    why: "Reclamation never blocks readers; it delays the free."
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
  - text: "Neither; different variables never share a cache line."
    why: "Cache lines are 64 bytes; adjacent small variables share them."
  - text: "Both equally, because the threads write the same object."
    why: "They write different members; padding separates them onto different lines."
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
  - "In C23 `alignas` is a keyword; no header is needed."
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
production under load with a corrupted list. AddressSanitizer turns the window into a deterministic
report, as in the lesson above:

```console
$ ./uaf 2>&1 | head -4
=================================================================
==81721==ERROR: AddressSanitizer: heap-use-after-free on address 0x7b48103eb490 at pc 0x55a3e06f571b bp 0x7b280cffcc50 sp 0x7b280cffcc40
READ of size 8 at 0x7b48103eb490 thread T3
    #0 0x55a3e06f571a in pop /home/learner/cap/i/uaf.c:19
```

The line to read is the first frame: `pop` at line 19, the `old->next` read, is the stale access, and
the `freed by` section further down names the `free` at line 29 that raced it. Build every
lock-free structure that frees memory under `-fsanitize=address` and run it with several threads
long enough to collide; a clean run proves little, a report is a certainty. Retire the node and free it
only after a scan finds no hazard, never at the pop.
````
