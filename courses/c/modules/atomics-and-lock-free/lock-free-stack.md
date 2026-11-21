---
id: lock-free-stack
title: "A lock-free stack"
summary: "Push and pop a shared stack with compare-and-swap loops and no lock, check that no node is lost under contention, and watch the ABA problem corrupt it and a tag stop it."
minutes: 24
objectives:
  - "Write push and pop for a Treiber stack with compare-exchange retry loops"
  - "Check a concurrent structure by counting the final multiset instead of timing"
  - "Explain the ABA problem and prevent it with a tagged head"
sources:
  - title: "N3220: 7.17.7.4 The atomic_compare_exchange generic functions"
    url: https://www.open-std.org/jtc1/sc22/wg14/www/docs/n3220.pdf
  - title: "cppreference: atomic_compare_exchange (C)"
    url: https://en.cppreference.com/w/c/atomic/atomic_compare_exchange
  - title: "Clang: ThreadSanitizer"
    url: https://clang.llvm.org/docs/ThreadSanitizer.html
resources:
  - title: "Treiber, Systems Programming: Coping with Parallelism (1986)"
    url: https://dominoweb.draco.res.ibm.com/58319a2ed2b1078985257003004617ef.html
    kind: article
    note: The report that introduced the lock-free stack this lesson builds.
  - title: "cppreference: Memory model and data races"
    url: https://en.cppreference.com/w/c/language/memory_model
    kind: reference
    note: The vocabulary for why the orders on the compare-exchange matter.
---

A work queue shared by a pool of threads is usually a list guarded by a mutex, and the mutex is
the bottleneck: one thread inside, the rest queued up, and a preempted holder stalling them all.
A *lock-free* structure removes the lock. Threads never wait for each other. Each retries an
atomic update until it wins, so at any moment some thread is making progress. The simplest
lock-free structure is a stack, and building it teaches the one instruction every lock-free
algorithm is made from, *compare-and-swap*.

## Compare-and-swap

`atomic_compare_exchange_weak(&obj, &expected, desired)` does this as one indivisible step. If
`obj` equals `expected`, it stores `desired` and returns true. Otherwise it copies the current
value of `obj` into `expected` and returns false. On x86-64 it is the `lock cmpxchg`
instruction, which [[c-and-assembly]] taught you to read, and the hardware compares and swaps
while holding the cache line. Every update follows one pattern. Read the current value, compute
the new one from it, and try to install the new one only if nothing changed since the read. If
something did change, the compare fails, `expected` now holds the fresh value, and you recompute
and retry. `cas.c` wraps the strong form in a function:

```c
#include <stdatomic.h>
#include <stdbool.h>

bool cas(atomic_int *obj, int *expected, int desired) {
    return atomic_compare_exchange_strong(obj, expected, desired);
}
```

```console
$ cy-asm cas.c | grep -A9 '^cas:'
cas:                                    # @cas
# %bb.0:
	mov	eax, dword ptr [rsi]
	lock		cmpxchg	dword ptr [rdi], edx
	sete	cl
	je	.LBB0_2
# %bb.1:
	mov	dword ptr [rsi], eax
.LBB0_2:
	mov	eax, ecx
```

The compiled `atomic_compare_exchange_strong` loads `expected` into `eax`, runs `lock cmpxchg`
against the object, and on a mismatch copies the observed value back to `expected`, the `mov`
at `%bb.1`. That is the contract above, in a handful of instructions. GCC building for Arm calls
`__aarch64_cas4_acq_rel` instead, the same kind of support-library helper as the atomic add, and
it uses the single LSE `cas` instruction on a core that has one.

The `weak` form is allowed to fail spuriously on machines built on load-linked and
store-conditional pairs, such as RISC-V and Arm cores without LSE, which is fine inside a retry
loop and slightly faster there. `strong` never fails spuriously and suits a single attempt. The
`_explicit` forms take two orders, one used on success and one on failure.

## The stack

A *Treiber stack* is a singly linked list whose head is one atomic pointer. Push puts the new
node in front of the head, and pop takes the head off. Here is the top of `stack.c`:

```c
#include <stdio.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <pthread.h>

#define NT 4
#define PER 50000

struct node { struct node *next; long value; };
static _Atomic(struct node *) head;

static void push(struct node *n) {
    struct node *old = atomic_load_explicit(&head, memory_order_relaxed);
    do {
        n->next = old;
    } while (!atomic_compare_exchange_weak_explicit(&head, &old, n,
                 memory_order_release, memory_order_relaxed));
}

static struct node *pop(void) {
    struct node *old = atomic_load_explicit(&head, memory_order_acquire);
    while (old && !atomic_compare_exchange_weak_explicit(&head, &old, old->next,
                      memory_order_acquire, memory_order_acquire)) { }
    return old;
}
```

`push` points the new node at the head it saw, then tries to swing `head` from that value to the
new node. If another thread pushed or popped in between, the compare fails, the failed call
reloads `old` with the new head, and the loop re-points `n->next` and tries again. `pop` reads the
head and tries to swing it to `old->next`, and an empty stack returns `NULL`. The release on a
successful push publishes the node's fields, and the acquire on the head load in pop is what
makes those fields visible to the popper.

To test it, the harness uses one fixed array of nodes so that nothing is freed while others may
still be reading it, a problem two lessons away. Each of four threads pushes a node of its own,
pops one node, any thread's, and records what it got. Afterwards the main thread drains what is
left. A correct stack loses nothing and duplicates nothing, so the check is a count. The rest of
`stack.c` is the harness:

```c
static struct node pool[NT * PER];      /* every node is used once, never freed or reused */
static long popped[NT][PER];
static long npopped[NT];

static void *work(void *arg) {
    long t = (long)arg;
    for (long i = 0; i < PER; i++) {
        pool[t * PER + i].value = t * PER + i;
        push(&pool[t * PER + i]);
        struct node *n = pop();
        if (n) popped[t][npopped[t]++] = n->value;
    }
    return NULL;
}

int main(void) {
    pthread_t th[NT];
    for (long t = 0; t < NT; t++) pthread_create(&th[t], NULL, work, (void *)t);
    for (long t = 0; t < NT; t++) pthread_join(th[t], NULL);

    static unsigned char seen[NT * PER];
    long got = 0;
    for (int t = 0; t < NT; t++)
        for (long i = 0; i < npopped[t]; i++) { seen[popped[t][i]]++; got++; }
    for (struct node *n; (n = pop()); ) { seen[n->value]++; got++; }

    long lost = 0, dup = 0;
    for (long v = 0; v < NT * PER; v++) { if (seen[v] == 0) lost++; if (seen[v] > 1) dup++; }
    printf("pushed=%d recovered=%ld lost=%ld duplicated=%ld\n", NT * PER, got, lost, dup);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra stack.c -o stack -lpthread
$ ./stack
pushed=200000 recovered=200000 lost=0 duplicated=0
$ ./stack
pushed=200000 recovered=200000 lost=0 duplicated=0
$ ./stack
pushed=200000 recovered=200000 lost=0 duplicated=0
```

Every one of the 200,000 nodes comes back exactly once, however the four threads interleave. The
check never looks at order or timing, only at the final multiset of values, which is the
property that cannot depend on scheduling. ThreadSanitizer and AddressSanitizer both stay quiet
on this program.

## The ABA problem

The compare-and-swap checks that the head is the same value as before, which is weaker than
"nothing happened in between". Suppose thread 1 begins a pop. It reads `head == A` and
`A->next == B`, and is descheduled before its compare-and-swap. Meanwhile thread 2 pops `A`, pops
`B` and frees it, then pushes `A` back. When thread 1 resumes, the head is `A` again, the
compare succeeds, and it installs `B`, a node that is no longer in the stack, as the head. The
value went A, then something else, then A again, and the compare could not see it. This is the
*ABA problem*. You can replay it deterministically with no threads at all, by performing thread
2's steps by hand between thread 1's read and its swap. `aba.c` has the same push and pop over
three static nodes, and `show` prints the stack from the head down:

```c
#include <stdio.h>
#include <stdatomic.h>

struct node { struct node *next; int value; };
static _Atomic(struct node *) head;
static struct node A = { 0, 'A' }, B = { 0, 'B' }, C = { 0, 'C' };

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

static void show(const char *label) {
    printf("%-22s", label);
    for (struct node *n = atomic_load(&head); n; n = n->next) printf("%c ", n->value);
    printf("\n");
}

int main(void) {
    A.next = &B; B.next = &C;
    atomic_store(&head, &A);
    show("start:");

    /* thread 1 begins a pop and is then descheduled */
    struct node *old = atomic_load(&head);       /* A */
    struct node *next = old->next;               /* B */

    /* thread 2 runs: pop A, pop B and free it, push A back */
    pop(); struct node *b = pop(); b->value = '!'; b->next = 0;
    push(&A);
    show("after thread 2:");

    /* thread 1 resumes: head is still A, so the compare-and-swap succeeds */
    int ok = atomic_compare_exchange_strong(&head, &old, next);
    printf("thread 1 CAS(A -> B): %s\n", ok ? "succeeded" : "failed");
    show("after thread 1:");
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra aba.c -o aba && ./aba
start:                A B C 
after thread 2:       A C 
thread 1 CAS(A -> B): succeeded
after thread 1:       ! 
```

The stack held `A B C`. After thread 2 it is `A C`, and thread 1's stale swap succeeds and makes
the head the dead node `B`, its value overwritten with `!` to stand for freed memory. `C` is
lost, and the stack now points at garbage. The cure is to make the compare see the history, not
just the value. Pair the pointer with a *tag*, a counter that increments on every change, and
compare both. Then A with tag 1 and A with tag 3 are different values. In `tagged.c` the head is
one 64-bit atomic holding a 32-bit tag and a 32-bit index into a node array, so a single compare
checks both:

```c
#include <stdio.h>
#include <stdint.h>
#include <stdatomic.h>

/* Nodes live in an array and link by index. Index 0 means "no node". */
struct node { uint32_t next; int value; };
enum { A = 1, B = 2, C = 3 };
static struct node nodes[4] = { [A] = { 0, 'A' }, [B] = { 0, 'B' }, [C] = { 0, 'C' } };

/* The head is one 64-bit word: the tag in the high 32 bits, the index in the low 32. */
static _Atomic uint64_t head;

static uint64_t pack(uint32_t tag, uint32_t index) { return (uint64_t)tag << 32 | index; }
static uint32_t index_of(uint64_t h) { return (uint32_t)h; }
static uint32_t tag_of(uint64_t h) { return (uint32_t)(h >> 32); }

static void push(uint32_t n) {
    uint64_t old = atomic_load(&head);
    do {
        nodes[n].next = index_of(old);
    } while (!atomic_compare_exchange_weak(&head, &old, pack(tag_of(old) + 1, n)));
}

static uint32_t pop(void) {
    uint64_t old = atomic_load(&head);
    while (index_of(old) &&
           !atomic_compare_exchange_weak(&head, &old,
                                         pack(tag_of(old) + 1, nodes[index_of(old)].next))) { }
    return index_of(old);
}

static void show(const char *label) {
    printf("%-22s", label);
    for (uint32_t i = index_of(atomic_load(&head)); i; i = nodes[i].next)
        printf("%c ", nodes[i].value);
    printf("\n");
}

int main(void) {
    nodes[A].next = B; nodes[B].next = C;
    atomic_store(&head, pack(0, A));
    show("start:");

    /* thread 1 begins a pop and is then descheduled */
    uint64_t old = atomic_load(&head);           /* A, tag 0 */
    uint32_t next = nodes[index_of(old)].next;   /* B */

    /* thread 2 runs: pop A, pop B and free it, push A back */
    pop(); uint32_t b = pop(); nodes[b].value = '!'; nodes[b].next = 0;
    push(A);
    show("after thread 2:");

    /* thread 1 resumes: the head is A again, but with tag 3 */
    int ok = atomic_compare_exchange_strong(&head, &old, pack(tag_of(old) + 1, next));
    printf("thread 1 CAS(A -> B): %s\n", ok ? "succeeded" : "failed");
    show("after thread 1:");
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra tagged.c -o tagged && ./tagged
start:                A B C 
after thread 2:       A C 
thread 1 CAS(A -> B): failed
after thread 1:       A C 
```

Same steps, but each pop and push bumped the tag, so the stale swap compares tag 0 against tag
3 and fails, and thread 1 would re-read and retry. On a 64-bit machine you can also pack a tag
into the unused high bits of a pointer, or use a 16-byte compare-exchange. The lesson after next
shows the other way out, never freeing a node while someone might hold a stale pointer to it.

```quiz
id: cas-failure
question: "`atomic_compare_exchange_weak(&head, &old, n, ...)` returns false. What is now true?"
options:
  - text: "`old` holds the head's current value, and `head` is unchanged."
    correct: true
    why: "A failed compare-exchange reloads the expected variable so the retry loop can recompute from fresh state."
  - text: "`head` was set to `n` anyway, and `old` is unchanged."
    why: "A failed compare-exchange stores nothing."
  - text: "`old` is unchanged, so the loop must reload it by hand."
    why: "The function writes the current value into `old` for you."
  - text: "The program has undefined behavior."
    why: "A failed compare-exchange is the normal retry case, not an error."
explain: "On failure the call writes the observed value into the expected variable and leaves the object alone, which is why the retry loop needs no explicit reload."
```

```quiz
id: aba-trace
question: "Thread 1 reads head `A` and `A->next == B`, then pauses. Thread 2 pops `A`, pops `B`, frees `B`, and pushes `A` back. Thread 1 now runs `CAS(&head, A, B)`. What happens on an untagged stack?"
options:
  - text: "The compare-exchange succeeds and the head becomes the freed node `B`."
    correct: true
    why: "The head equals A again, so the compare passes. It cannot tell that anything happened in between."
  - text: "It fails, because the head changed while thread 1 was paused."
    why: "The head was changed and then restored, and the compare sees only the final value A."
  - text: "It fails, because `B` was freed."
    why: "The hardware compares one word. It knows nothing about B's lifetime."
  - text: "It is a compile error."
    why: "It compiles fine. This is a run-time logic bug."
explain: "In ABA the value returned to A, so the compare passes while the structure underneath changed. A tag in the compared word makes the two A's differ."
```

```quiz
id: wait-vs-lock-free
question: "A thread's push loop can retry forever if other threads keep winning. Is the stack lock free, wait free, or neither?"
options:
  - text: "Lock free. Some thread always finishes, but an individual thread can starve."
    correct: true
    why: "A failed compare means another thread's compare succeeded, so the system as a whole makes progress."
  - text: "Wait free, since no thread ever blocks on a lock."
    why: "Wait free requires every thread to finish in a bounded number of steps, and a retry loop has no bound."
  - text: "Neither, since it retries."
    why: "Retrying only after another thread's success is exactly the lock-free guarantee."
  - text: "Both, because compare-exchange is atomic."
    why: "Atomicity of one instruction does not make the whole retry loop wait free."
explain: "Lock free means the system always progresses, and wait free means every thread does. A compare-exchange retry loop is lock free, not wait free."
```

## Build it yourself

The starter stack uses atomic loads and stores but no compare-exchange. Each call is atomic, and
two threads can still pop the same node.

```task
id: lfstack
title: A stack that loses no node
goal: |
  In `~/lab/atomics-and-lock-free/stack`, `lfstack.c` implements `lfs_push` and `lfs_pop` with a
  separate atomic load and store, so under contention two threads can pop the same node or a push
  can vanish. Rewrite both as compare-exchange retry loops. After any number of threads pushing
  and popping, every node pushed must come back exactly once.
hints:
  - "Push loads the head, sets `n->next` to it, and `atomic_compare_exchange_weak`s the head from that value to `n`, looping until it succeeds."
  - "Pop loads the head, and while it is non-NULL tries to swing the head from `old` to `old->next` with a compare-exchange. A failure reloads `old` for you."
  - "Use release on a successful push and acquire when pop reads the head."
folder: /home/learner/lab/atomics-and-lock-free/stack
setup: |
  mkdir -p /home/learner/lab/atomics-and-lock-free/stack
  cd /home/learner/lab/atomics-and-lock-free/stack
  [ -f ldflags ] || printf -- '-lpthread\n' > ldflags
  [ -f lfstack.h ] || cat > lfstack.h <<'H'
  #include <stdatomic.h>
  /* A lock-free stack of caller-owned nodes. Zero-initialise the stack. */
  struct lfnode { struct lfnode *next; long value; };
  struct lfstack { _Atomic(struct lfnode *) head; };
  void lfs_push(struct lfstack *s, struct lfnode *n);
  struct lfnode *lfs_pop(struct lfstack *s);   /* NULL when empty */
  H
  [ -f lfstack.c ] || cat > lfstack.c <<'C'
  #include "lfstack.h"

  /* BUG: each step is atomic but the pair is not; threads overwrite each other. */
  void lfs_push(struct lfstack *s, struct lfnode *n) {
      n->next = atomic_load(&s->head);
      atomic_store(&s->head, n);
  }

  struct lfnode *lfs_pop(struct lfstack *s) {
      struct lfnode *old = atomic_load(&s->head);
      if (old) atomic_store(&s->head, old->next);
      return old;
  }
  C
  [ -f main.c ] || cat > main.c <<'M'
  #include <stdio.h>
  #include "lfstack.h"
  int main(void) {
      struct lfstack s = {0};
      struct lfnode a = {0, 1}, b = {0, 2};
      lfs_push(&s, &a);
      lfs_push(&s, &b);
      printf("%ld %ld\n", lfs_pop(&s)->value, lfs_pop(&s)->value);
      return 0;
  }
  M
checks:
  - name: it pops in last-in first-out order and reports empty
    run: |
      cy-test /home/learner/lab/atomics-and-lock-free/stack <<'T'
      #include <cy/assert.h>
      #include "lfstack.h"
      CY_TEST(lifo) {
          struct lfstack s = {0};
          struct lfnode n[3] = { {0, 1}, {0, 2}, {0, 3} };
          CY_ASSERT(lfs_pop(&s) == NULL);
          for (int i = 0; i < 3; i++) lfs_push(&s, &n[i]);
          CY_ASSERT_EQ(lfs_pop(&s)->value, 3);
          CY_ASSERT_EQ(lfs_pop(&s)->value, 2);
          CY_ASSERT_EQ(lfs_pop(&s)->value, 1);
          CY_ASSERT(lfs_pop(&s) == NULL);
      }
      T
    expect: ok
  - name: no node is lost or duplicated under six threads
    run: |
      timeout 120 cy-test /home/learner/lab/atomics-and-lock-free/stack <<'T'
      #include <pthread.h>
      #include <cy/assert.h>
      #include "lfstack.h"
      #define NT 6
      #define PER 30000
      static struct lfstack st;
      static struct lfnode pool[NT * PER];
      static long popped[NT][PER];
      static long npopped[NT];
      static unsigned char seen[NT * PER];
      static void *work(void *arg) {
          long t = (long)arg;
          for (long i = 0; i < PER; i++) {
              pool[t * PER + i].value = t * PER + i;
              lfs_push(&st, &pool[t * PER + i]);
              struct lfnode *n = lfs_pop(&st);
              if (n && npopped[t] < PER) popped[t][npopped[t]++] = n->value;
          }
          return NULL;
      }
      CY_TEST(multiset_is_exact) {
          pthread_t th[NT];
          for (long t = 0; t < NT; t++) pthread_create(&th[t], NULL, work, (void *)t);
          for (int t = 0; t < NT; t++) pthread_join(th[t], NULL);
          long got = 0;
          for (int t = 0; t < NT; t++)
              for (long i = 0; i < npopped[t]; i++) { seen[popped[t][i]]++; got++; }
          struct lfnode *n;
          for (long guard = 0; guard <= NT * PER && (n = lfs_pop(&st)); guard++) { seen[n->value]++; got++; }
          long bad = 0;
          for (long v = 0; v < NT * PER; v++) if (seen[v] != 1) bad++;
          CY_ASSERT_EQ(got, NT * PER);
          CY_ASSERT_EQ(bad, 0);
      }
      T
    expect: ok
  - name: it uses compare-exchange
    run: 'cd /home/learner/lab/atomics-and-lock-free/stack && grep -c atomic_compare_exchange lfstack.c; true'
    match: '[2-9]|[1-9][0-9]+'
solution: |
  cd /home/learner/lab/atomics-and-lock-free/stack
  cat > lfstack.c <<'C'
  #include "lfstack.h"

  void lfs_push(struct lfstack *s, struct lfnode *n) {
      struct lfnode *old = atomic_load_explicit(&s->head, memory_order_relaxed);
      do {
          n->next = old;
      } while (!atomic_compare_exchange_weak_explicit(&s->head, &old, n,
                   memory_order_release, memory_order_relaxed));
  }

  struct lfnode *lfs_pop(struct lfstack *s) {
      struct lfnode *old = atomic_load_explicit(&s->head, memory_order_acquire);
      while (old && !atomic_compare_exchange_weak_explicit(&s->head, &old, old->next,
                        memory_order_acquire, memory_order_acquire)) { }
      return old;
  }
  C
  cy-build .
  cy-run .
```

````mistakes
A stack whose compare-exchanges are correct but whose orders are all `memory_order_relaxed`
still passes a count of the nodes. It is wrong because the compare-exchange publishes the
pointer and nothing else. The pusher's write of `n->next` is not ordered before the popper's
read of it. ThreadSanitizer sees the missing edge. This is the lesson's stack with the push's
release and the pop's acquires changed to relaxed:

```console
$ sed 's/memory_order_release/memory_order_relaxed/; s/memory_order_acquire/memory_order_relaxed/g' stack.c > stack_bad.c
$ gcc -std=c23 -g -O1 -fsanitize=thread stack_bad.c -o stack_bad_t -lpthread
$ ./stack_bad_t 2>&1 | head -14 | sed "s/ (BuildId: [0-9a-f]*)//"
==================
WARNING: ThreadSanitizer: data race (pid=124645)
  Read of size 8 at 0xaaaac18a9dd0 by thread T2:
    #0 pop /home/learner/lock-free-stack/stack_bad.c:22 (stack_bad_t+0xcd0)
    #1 work /home/learner/lock-free-stack/stack_bad.c:36 (stack_bad_t+0xe30)

  Previous write of size 8 at 0xaaaac18a9dd0 by thread T1:
    #0 push /home/learner/lock-free-stack/stack_bad.c:15 (stack_bad_t+0xe0c)
    #1 work /home/learner/lock-free-stack/stack_bad.c:35 (stack_bad_t+0xe0c)

  Location is global 'pool' of size 3200000 at 0xaaaac18a7780 (stack_bad_t+0x1d9dd0)

  Thread T2 (tid=124650, running) created by main thread at:
    #0 pthread_create ../../../../src/libsanitizer/tsan/tsan_interceptors_posix.cpp:1078 (libtsan.so.2+0x5e83c)
```

The read at line 22 is `old->next` in `pop`, and the write at line 15 is `n->next = old` in
`push`. Two threads, one node, and no happens-before. The release on the successful push and
the acquire on the head load are what order them. Count the final nodes and run the
sanitizer. The count proves nothing was lost, and the sanitizer proves the stack is sound.
````
