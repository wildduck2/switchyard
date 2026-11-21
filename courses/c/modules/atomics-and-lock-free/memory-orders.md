---
id: memory-orders
title: "Memory orders"
summary: "Publish plain data through an atomic flag with release and acquire, know when relaxed is enough and when seq_cst is needed, and read happens-before as the rule that makes it correct."
minutes: 22
objectives:
  - "Publish data from one thread to another with a release store and an acquire load"
  - "Choose relaxed, acquire, release or seq_cst for an operation and say why"
  - "Explain happens-before as the relation that makes a plain read see a plain write"
sources:
  - title: "N3220: 5.1.2.4 Multi-threaded executions and data races"
    url: https://www.open-std.org/jtc1/sc22/wg14/www/docs/n3220.pdf
  - title: "cppreference: memory_order (C)"
    url: https://en.cppreference.com/w/c/atomic/memory_order
  - title: "Clang: ThreadSanitizer"
    url: https://clang.llvm.org/docs/ThreadSanitizer.html
resources:
  - title: "Preshing on Programming: Acquire and release semantics"
    url: https://preshing.com/20120913/acquire-and-release-semantics/
    kind: article
    note: The clearest picture of why release and acquire pair up.
  - title: "cppreference: atomic_thread_fence (C)"
    url: https://en.cppreference.com/w/c/atomic/atomic_thread_fence
    kind: reference
    note: The standalone fence, for when you cannot put the order on the operation itself.
---

A packet parser fills in a header struct, then raises a flag so a worker thread knows the header
is ready. Two stores, in that order, and the worker checks the flag before it reads the header.
That looks safe, and on a single thread it is. Across two threads it is only safe if something
guarantees the worker cannot see the flag raised while the header is still stale. The last
lesson made one variable atomic. This one is about *ordering*: when a write to one variable
becomes visible relative to a write to another. Every atomic operation takes an optional
*memory order* that says how much ordering it carries, and picking it is the central skill of
lock-free code.

## Why order is a question at all

Three things reorder your code. The compiler moves loads and stores that do not depend on each
other. The processor executes and retires them out of order, and keeps recent stores in a
*store buffer* before they reach the cache. And each core sees the other cores' stores at its
own pace. None of this is visible to one thread, which always sees its own writes in program
order. It is visible the moment a second thread watches.

C11 describes the rules in terms of *happens-before*. If operation A happens-before operation
B, then everything A did is visible to B, including plain writes. With no happens-before between
a write and a read of the same ordinary variable, the program has a data race and no defined
behavior. Within one thread, program order gives it. Between threads, you build it with atomics.
A store that *synchronizes with* a load that reads its value creates the edge.

## Release and acquire

The pair that does this is a *release store* and an *acquire load* of the same atomic
variable. Everything the thread wrote before the release store is visible to a thread whose
acquire load reads that stored value and sees the flag set. Release means "publish what I did
so far", and acquire means "now I may look at it". `mp.c` is a producer and a consumer handing
100,000 messages through one slot of plain, non-atomic data, using two flags as a hand-off:

```c
#include <stdio.h>
#include <stdatomic.h>
#include <pthread.h>

#define ROUNDS 100000

struct msg { long seq; long body; };

static struct msg slot;                 /* plain data, published by the flag */
static atomic_int ready;
static atomic_int taken;

static void *producer(void *arg) {
    (void)arg;
    for (long r = 1; r <= ROUNDS; r++) {
        while (atomic_load_explicit(&taken, memory_order_acquire) != r - 1) { }
        slot.seq = r;
        slot.body = r * 3;
        atomic_store_explicit(&ready, (int)r, memory_order_release);
    }
    return NULL;
}

static void *consumer(void *arg) {
    long *bad = arg;
    for (long r = 1; r <= ROUNDS; r++) {
        while (atomic_load_explicit(&ready, memory_order_acquire) != r) { }
        if (slot.seq != r || slot.body != r * 3) (*bad)++;
        atomic_store_explicit(&taken, (int)r, memory_order_release);
    }
    return NULL;
}

int main(void) {
    long bad = 0;
    pthread_t p, c;
    pthread_create(&p, NULL, producer, NULL);
    pthread_create(&c, NULL, consumer, &bad);
    pthread_join(p, NULL);
    pthread_join(c, NULL);
    printf("rounds=%d torn=%ld\n", ROUNDS, bad);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra mp.c -o mp -lpthread
$ ./mp
rounds=100000 torn=0
$ ./mp
rounds=100000 torn=0
```

The producer writes `slot` and then does `atomic_store_explicit(&ready, r, memory_order_release)`.
The consumer spins on `atomic_load_explicit(&ready, memory_order_acquire)`. When it reads the
value `r` it has synchronized with that store, so the writes to `slot` happen-before its read of
`slot`, and `torn` counts zero. The `taken` flag runs the same pairing backwards. The consumer's
release tells the producer it has finished reading, so the producer may overwrite the slot. Two
release/acquire edges, one in each direction, make the plain `slot` safe to share. The spin
loops are bounded by the other thread making progress, and both threads are joined.

## The orders

C11 has five, in increasing strength:

- `memory_order_relaxed` makes the operation atomic and nothing else, with no ordering
  against other variables. It is right for a statistics counter whose value nobody uses to
  decide anything.
- `memory_order_acquire` goes on a load. Later reads and writes in this thread cannot move
  before it.
- `memory_order_release` goes on a store. Earlier reads and writes cannot move after it.
- `memory_order_acq_rel` is both, for a read-modify-write such as `atomic_exchange`.
- `memory_order_seq_cst` is acquire and release plus one global order that every thread
  agrees on for all seq_cst operations. This is the default, so `atomic_store(&x, 1)` with no
  `_explicit` is seq_cst.

`memory_order_consume` exists in the standard but compilers treat it as acquire, so do not use
it. The `_explicit` functions take the order as the last argument, and a compare-exchange takes
two, one for success and one for failure. The standalone `atomic_thread_fence(order)` applies an order
without an operation, for code that wants to order a batch of plain accesses.

## What each order costs, in instructions

On x86-64 the hardware already orders most accesses, since loads are not reordered with loads
and stores not with stores, so release and acquire are free and only seq_cst costs. See it in
the assembly of `ord.c`:

```c
#include <stdatomic.h>

void pub_seq(atomic_int *f)  { atomic_store(f, 1); }
void pub_rel(atomic_int *f)  { atomic_store_explicit(f, 1, memory_order_release); }
int  see_acq(atomic_int *f)  { return atomic_load_explicit(f, memory_order_acquire); }
int  see_seq(atomic_int *f)  { return atomic_load(f); }
void bump_rlx(atomic_int *f) { atomic_fetch_add_explicit(f, 1, memory_order_relaxed); }
```

```console
$ cy-asm ord.c | grep -v "^#\|^\.L\|-- End\|note.GNU"
pub_seq:                                # @pub_seq
	mov	eax, 1
	xchg	dword ptr [rdi], eax
	ret
pub_rel:                                # @pub_rel
	mov	dword ptr [rdi], 1
	ret
see_acq:                                # @see_acq
	mov	eax, dword ptr [rdi]
	ret
see_seq:                                # @see_seq
	mov	eax, dword ptr [rdi]
	ret
bump_rlx:                               # @bump_rlx
	lock		inc	dword ptr [rdi]
	ret
```

The release store is a plain `mov`. The seq_cst store is an `xchg`, which carries an implicit
`lock` and drains the store buffer, so it is the expensive one. Both loads are a plain `mov`. And
even the relaxed `fetch_add` is a `lock inc`, because atomicity is not optional on any order.

Do not read "free on x86" as "the order does not matter". Arm keeps far fewer accesses in
order, so the order shows up in the instructions. Here is the same file built by GCC on an Arm
host:

```console
$ gcc -std=c23 -O2 -c ord.c -o ord.o && objdump -d --no-show-raw-insn ord.o | grep -E '>:|stlr|ldar|ldadd'
0000000000000000 <pub_seq>:
   4:	stlr	w1, [x0]
000000000000000c <pub_rel>:
  10:	stlr	w1, [x0]
0000000000000020 <see_acq>:
  20:	ldar	w0, [x0]
0000000000000028 <see_seq>:
  28:	ldar	w0, [x0]
0000000000000030 <bump_rlx>:
  40:	bl	0 <__aarch64_ldadd4_relax>
```

`stlr` is a store-release and `ldar` a load-acquire, instructions that carry the ordering
themselves. A relaxed store or load would be a plain `str` or `ldr`, which the core may reorder
with the accesses around it. On Arm the seq_cst forms cost nothing over release and acquire,
because `stlr` and `ldar` are already kept in order with each other, and the relaxed add goes
through the same support-library helper as in the last lesson, in its `_relax` form. Each
target pays for the order in a different place, and the compiler may reorder around anything
you did not order on every target. The program is correct against the C11 rules, not against
the CPU you happen to test on. This is why you pick the weakest order that is proven correct
for the pairing you built, and why you check it with a tool, not by running it.

## When you need seq_cst

Release and acquire order a store and the load that reads it, a pairwise edge. They say
nothing about how two independent flags written by two threads are seen by a third.
Dekker-style mutual exclusion is the classic case. Each thread stores its own flag then loads
the other's, and correctness needs the stores to be globally ordered before the loads, which
only seq_cst gives. On x86-64 it is the one that emits the `xchg` above. Use seq_cst when you reason about several
atomic variables together and cannot name a single release/acquire pair. Use the default until
you can prove a weaker order and need the speed.

```quiz
id: release-acquire-pair
question: "A producer writes plain fields, then does a release store of `ready = 1`. A consumer does an acquire load of `ready` and reads 1. What is guaranteed?"
options:
  - text: "The producer's earlier plain writes are visible to the consumer's later reads."
    correct: true
    why: "The release store synchronizes with the acquire load that read it, giving happens-before."
  - text: "Nothing about the plain fields, only that `ready` is 1."
    why: "That is the relaxed guarantee. Release and acquire extend it to everything before the release."
  - text: "The consumer sees the fields only if they are declared atomic too."
    why: "The flag carries the ordering for plain data, so the fields need not be atomic."
  - text: "The consumer is guaranteed to run after the producer finishes the whole loop."
    why: "It orders one store and one load, not the lifetimes of the threads."
explain: "A release store and an acquire load that reads its value create a happens-before edge, so plain writes before the store are visible after the load."
```

```quiz
id: relaxed-flag
question: "Which use of `memory_order_relaxed` is correct?"
options:
  - text: "Counting processed packets in an `atomic_long` that is only read after every thread has been joined."
    correct: true
    why: "No decision depends on its order, and join provides the happens-before for the final read."
  - text: "Setting a `ready` flag after filling a plain buffer, so another thread can read the buffer."
    why: "Relaxed orders nothing else, so the buffer write may be invisible when the flag is seen."
  - text: "Releasing a spinlock so the next owner sees the protected data."
    why: "The unlock must be a release so the critical section's writes publish to the next acquirer."
  - text: "Reading a pointer to a node and then dereferencing it."
    why: "The node's fields need an acquire on the pointer load to be visible."
explain: "Relaxed is atomic with no ordering. Use it only where no other data is published or consumed through the value."
```

```quiz
id: trace-orders-x86
question: "A program publishes data through a relaxed flag and passes every test on an x86 laptop. Is it correct?"
options:
  - text: "Not necessarily. It has a data race under the C11 rules, and the compiler or an Arm core may reorder what x86 happened to keep in order."
    correct: true
    why: "Passing on one CPU is evidence, not proof. The standard's rules are what is portable."
  - text: "Yes, because x86 runs the exact order written."
    why: "x86 orders loads and stores more strongly, but the compiler is free to reorder before the CPU sees anything."
  - text: "Yes, because relaxed means the strongest order on x86."
    why: "Relaxed is the weakest order on every machine."
  - text: "No, it cannot run at all because relaxed stores are rejected."
    why: "It compiles and runs. The bug is the missing happens-before."
explain: "Correctness is against the language's memory model. A sanitizer, or an argument from the happens-before edges, is the proof, and a passing run is not."
```

## Build it yourself

A one-slot mailbox hands four plain `long` values from a sender thread to a receiver thread. The
starter marks every flag operation `memory_order_relaxed`, so nothing makes the payload visible.

```task
id: mailbox
title: Publish a payload with release and acquire
goal: |
  In `~/lab/atomics-and-lock-free/mailbox`, `mailbox.c` implements `mb_send` and `mb_recv`
  over a one-slot mailbox. The payload is four plain `long`s, and the atomic `full` flag says
  whether it holds a message. Every flag operation is `memory_order_relaxed`, which publishes
  nothing. Give each operation the order that makes the payload safe to read, a release store
  where the data is handed over, an acquire load where it is taken, and no relaxed order left.
hints:
  - "The sender spins until `full` is 0, writes the payload, then stores 1. That store is the release."
  - "The receiver spins until `full` is 1, copies the payload, then stores 0. The load that sees 1 is the acquire, and the final store is a release so the sender may reuse the slot."
  - "`atomic_load_explicit(&m->full, memory_order_acquire)` and `atomic_store_explicit(&m->full, 1, memory_order_release)`."
folder: /home/learner/lab/atomics-and-lock-free/mailbox
setup: |
  mkdir -p /home/learner/lab/atomics-and-lock-free/mailbox
  cd /home/learner/lab/atomics-and-lock-free/mailbox
  [ -f ldflags ] || printf -- '-lpthread\n' > ldflags
  [ -f mailbox.h ] || cat > mailbox.h <<'H'
  #include <stdatomic.h>
  /* A one-slot mailbox. Zero-initialise it: full == 0 means empty. */
  struct mailbox { long payload[4]; atomic_int full; };
  void mb_send(struct mailbox *m, const long v[4]);
  void mb_recv(struct mailbox *m, long out[4]);
  H
  [ -f mailbox.c ] || cat > mailbox.c <<'C'
  #include "mailbox.h"

  /* BUG: relaxed on every flag operation orders nothing. */
  void mb_send(struct mailbox *m, const long v[4]) {
      while (atomic_load_explicit(&m->full, memory_order_relaxed)) { }
      for (int i = 0; i < 4; i++) m->payload[i] = v[i];
      atomic_store_explicit(&m->full, 1, memory_order_relaxed);
  }

  void mb_recv(struct mailbox *m, long out[4]) {
      while (!atomic_load_explicit(&m->full, memory_order_relaxed)) { }
      for (int i = 0; i < 4; i++) out[i] = m->payload[i];
      atomic_store_explicit(&m->full, 0, memory_order_relaxed);
  }
  C
  [ -f main.c ] || cat > main.c <<'M'
  #include <stdio.h>
  #include "mailbox.h"
  int main(void) {
      struct mailbox m = {0};
      long out[4], in[4] = {1, 2, 3, 4};
      mb_send(&m, in);
      mb_recv(&m, out);
      printf("%ld %ld %ld %ld\n", out[0], out[1], out[2], out[3]);
      return 0;
  }
  M
checks:
  - name: every message arrives whole and in order
    run: |
      timeout 120 cy-test /home/learner/lab/atomics-and-lock-free/mailbox <<'T'
      #include <pthread.h>
      #include <cy/assert.h>
      #include "mailbox.h"
      #define ROUNDS 100000
      static struct mailbox box;
      static void *sender(void *arg) {
          (void)arg;
          for (long r = 1; r <= ROUNDS; r++) {
              long v[4] = { r, r * 2, r * 3, r * 4 };
              mb_send(&box, v);
          }
          return NULL;
      }
      CY_TEST(whole_messages) {
          pthread_t t;
          long bad = 0;
          pthread_create(&t, NULL, sender, NULL);
          for (long r = 1; r <= ROUNDS; r++) {
              long v[4];
              mb_recv(&box, v);
              if (v[0] != r || v[1] != r * 2 || v[2] != r * 3 || v[3] != r * 4) bad++;
          }
          pthread_join(t, NULL);
          CY_ASSERT_EQ(bad, 0);
      }
      T
    expect: ok
  - name: no relaxed order is left on the flag
    run: 'cd /home/learner/lab/atomics-and-lock-free/mailbox && grep -c memory_order_relaxed mailbox.c; true'
    expect: "0"
solution: |
  cd /home/learner/lab/atomics-and-lock-free/mailbox
  cat > mailbox.c <<'C'
  #include "mailbox.h"

  void mb_send(struct mailbox *m, const long v[4]) {
      while (atomic_load_explicit(&m->full, memory_order_acquire)) { }
      for (int i = 0; i < 4; i++) m->payload[i] = v[i];
      atomic_store_explicit(&m->full, 1, memory_order_release);
  }

  void mb_recv(struct mailbox *m, long out[4]) {
      while (!atomic_load_explicit(&m->full, memory_order_acquire)) { }
      for (int i = 0; i < 4; i++) out[i] = m->payload[i];
      atomic_store_explicit(&m->full, 0, memory_order_release);
  }
  C
  cy-build .
  cy-run .
```

````mistakes
The relaxed flag is the mistake this lesson exists to prevent, and it is the hardest to see
because it usually works. Make `mp_relaxed.c` from the producer and consumer above by
changing every `memory_order_release` and `memory_order_acquire` to `memory_order_relaxed`:

```console
$ sed 's/memory_order_release/memory_order_relaxed/g; s/memory_order_acquire/memory_order_relaxed/g' mp.c > mp_relaxed.c
$ gcc -std=c23 -Wall -Wextra mp_relaxed.c -o mpr -lpthread
$ ./mpr
rounds=100000 torn=0
```

It still prints `torn=0`, on the Arm host here and on an x86-64 machine. ThreadSanitizer, which
reasons about happens-before and not about what the CPU did this time, reports the race anyway:

```console
$ gcc -std=c23 -g -O1 -fsanitize=thread mp_relaxed.c -o mpr_t -lpthread
$ ./mpr_t 2>&1 | head -12 | sed "s/ (BuildId: [0-9a-f]*)//"
==================
WARNING: ThreadSanitizer: data race (pid=123358)
  Read of size 8 at 0xaaaab66e0020 by thread T2:
    #0 consumer /home/learner/memory-orders/mp_relaxed.c:28 (mpr_t+0xc44)

  Previous write of size 8 at 0xaaaab66e0020 by thread T1:
    #0 producer /home/learner/memory-orders/mp_relaxed.c:17 (mpr_t+0xcf0)

  Location is global 'slot' of size 16 at 0xaaaab66e0020 (mpr_t+0x20020)

  Thread T2 (tid=123363, running) created by main thread at:
    #0 pthread_create ../../../../src/libsanitizer/tsan/tsan_interceptors_posix.cpp:1078 (libtsan.so.2+0x5e83c)
```

The race is on `slot`, the plain data, not on the flag. The flag operations are atomic and
fine, but with relaxed ordering they create no happens-before edge, so the write to `slot` on
line 17 and the read of it on line 28 are unordered. Restore release on the store and acquire
on the load and the report disappears. Run the sanitizer on every lock-free program you write.
It is the only tool that sees this class of bug on a machine that hides it.
````
