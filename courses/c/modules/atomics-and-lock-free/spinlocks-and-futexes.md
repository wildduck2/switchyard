---
id: spinlocks-and-futexes
title: "Spinlocks and futexes"
summary: "Build a spinlock from atomic_flag with acquire and release, then a blocking lock on a futex that spins in user space and sleeps in the kernel only when it has to."
minutes: 22
objectives:
  - "Build a correct spinlock from atomic_flag, with acquire on lock and release on unlock"
  - "Explain why a spinlock wastes time when the holder is descheduled"
  - "Build a blocking mutex on a futex, using the fast path without a system call"
sources:
  - title: "man 2 futex"
    url: https://man7.org/linux/man-pages/man2/futex.2.html
  - title: "man 7 futex"
    url: https://man7.org/linux/man-pages/man7/futex.7.html
  - title: "cppreference: atomic_flag (C)"
    url: https://en.cppreference.com/w/c/atomic/atomic_flag
resources:
  - title: "Ulrich Drepper: Futexes Are Tricky"
    url: https://www.akkadia.org/drepper/futex.pdf
    kind: article
    note: The paper the three-state mutex in this lesson comes from, with the mistakes that came before it.
  - title: "Linux kernel: futex2 and the futex interface"
    url: https://docs.kernel.org/userspace-api/futex2.html
    kind: reference
    note: The newer futex system calls, for when the one-address wait is not enough.
---

A mutex from [[threads-and-synchronization]] hides a decision: when a thread finds the lock
taken, does it sit and keep trying, or does it go to sleep and let the scheduler wake it later?
The first is a *spinlock*, the second a *blocking lock*, and a real mutex is a mix of both.
You now have everything needed to build each one from atomics, and building them shows what a
`pthread_mutex_t` is doing underneath.

## A spinlock from atomic_flag

A spinlock is one atomic flag. To lock it, a thread atomically sets the flag and looks at what
it was. If it was already set, someone else holds the lock and the thread tries again. To
unlock, the holder clears the flag. `atomic_flag` is the type for exactly this, and
`atomic_flag_test_and_set` is the one operation that sets the flag and returns the old value in
a single step. Here it is in `spin.c`:

```c
#include <stdio.h>
#include <stdatomic.h>
#include <pthread.h>

#define NT 4
#define PER 200000

typedef struct { atomic_flag held; } spinlock;
#define SPINLOCK_INIT { ATOMIC_FLAG_INIT }

static void spin_lock(spinlock *l) {
    while (atomic_flag_test_and_set_explicit(&l->held, memory_order_acquire)) { }
}
static void spin_unlock(spinlock *l) {
    atomic_flag_clear_explicit(&l->held, memory_order_release);
}

static spinlock lock = SPINLOCK_INIT;
static long total;                      /* plain long, guarded by the lock */

static void *work(void *arg) {
    (void)arg;
    for (int i = 0; i < PER; i++) {
        spin_lock(&lock);
        total++;
        spin_unlock(&lock);
    }
    return NULL;
}

int main(void) {
    pthread_t th[NT];
    for (int t = 0; t < NT; t++) pthread_create(&th[t], NULL, work, NULL);
    for (int t = 0; t < NT; t++) pthread_join(th[t], NULL);
    printf("total = %ld (expected %d)\n", total, NT * PER);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra spin.c -o spin -lpthread
$ ./spin
total = 800000 (expected 800000)
$ ./spin
total = 800000 (expected 800000)
```

`total` is a plain `long`, not atomic, and it is exact, because the lock makes it safe. That
safety rests entirely on the orders. Acquire on the successful `test_and_set` means whatever the
previous holder wrote before it unlocked is visible now. Release on the `clear` means this
holder's writes are published to the next one. Together they are the happens-before edge between one
critical section and the next, the same pairing as the last lesson, with the flag as the
mailbox. Look at what the compiler made of the loop. The `sed` prints from the loop's label to
the first unlock:

```console
$ cy-asm spin.c | sed -n '/^\.LBB1_1:/,/byte ptr \[rip + lock\], 0/p'
.LBB1_1:                                # =>This Loop Header: Depth=1
                                        #     Child Loop BB1_3 Depth 2
	mov	cl, 1
	xchg	byte ptr [rip + lock], cl
	test	cl, 1
	jne	.LBB1_1
# %bb.2:                                #   in Loop: Header=BB1_1 Depth=1
	inc	qword ptr [rip + total]
	mov	byte ptr [rip + lock], 0
```

Lock is an `xchg`, which sets the flag and gets the old one, and a branch back while the old
value was 1. The protected `inc` is a plain instruction with no `lock` prefix, because inside
the critical section the lock itself provides the exclusion. Unlock is a plain `mov` of 0, which
is all a release store costs on x86. Clang unrolled the loop by two, so the same seven
instructions follow once more under `.LBB1_3` before the loop counter moves on by 2.

## Why spinning is dangerous

The spin loop burns a core doing nothing useful. That is a good trade only when the lock is held
for a few instructions and every thread that wants it is running on its own core, because the
wait is shorter than a sleep and wake-up would be. It is a terrible one when the holder is
descheduled. The operating system takes the holder off its core in the middle of the critical
section, and every other thread spins at full speed, accomplishing nothing, until the holder is
scheduled again. On a machine with more runnable threads than cores this is common. A spinlock
also gives no fairness, so a thread can lose every race to the same neighbor. Two rules follow.
Never do anything slow while holding one, no system call, no allocation and no I/O, and use it
only where the critical section is a handful of instructions. A hot spin loop should also use the
x86 `pause` hint, or `yield` on Arm, so the core is polite to its hyperthread, but that is a
tuning detail, not part of correctness.

## A lock that sleeps: the futex

To block, a thread needs the kernel's help. Linux provides it as the *futex*, "fast userspace
mutex", a system call, `futex(2)`, that works on an ordinary 32-bit integer in your own memory.
`FUTEX_WAIT` says "put me to sleep, but only if this address still holds the value I expect",
and `FUTEX_WAKE` says "wake up to n threads sleeping on this address". The check in WAIT is
done atomically by the kernel, so there is no gap between deciding to sleep and sleeping where a
wake-up could be lost. The kernel is involved only for the slow case, and an uncontended lock
and unlock never leave user space.

glibc does not export a wrapper, so you call `syscall` yourself. The lock in `futex.c` has
three states in one atomic integer, `0` free, `1` held with nobody waiting, and `2` held with
someone possibly asleep. That third state is what lets the unlock skip the wake system call when nobody
is waiting.

```c
#define _GNU_SOURCE
#include <stdio.h>
#include <stdatomic.h>
#include <pthread.h>
#include <unistd.h>
#include <sys/syscall.h>
#include <linux/futex.h>

#define NT 4
#define PER 200000

/* 0 = free, 1 = held, 2 = held and someone is asleep on it */
typedef struct { atomic_int state; } fmutex;

static void futex_wait(atomic_int *addr, int expect) {
    syscall(SYS_futex, addr, FUTEX_WAIT_PRIVATE, expect, NULL, NULL, 0);
}
static void futex_wake(atomic_int *addr, int n) {
    syscall(SYS_futex, addr, FUTEX_WAKE_PRIVATE, n, NULL, NULL, 0);
}

static void fm_lock(fmutex *m) {
    int c = 0;
    if (atomic_compare_exchange_strong_explicit(&m->state, &c, 1,
            memory_order_acquire, memory_order_relaxed))
        return;                                         /* fast path: no syscall */
    if (c != 2) c = atomic_exchange_explicit(&m->state, 2, memory_order_acquire);
    while (c != 0) {
        futex_wait(&m->state, 2);                       /* sleep while it reads 2 */
        c = atomic_exchange_explicit(&m->state, 2, memory_order_acquire);
    }
}

static void fm_unlock(fmutex *m) {
    if (atomic_exchange_explicit(&m->state, 0, memory_order_release) == 2)
        futex_wake(&m->state, 1);
}

static fmutex lock;
static long total;

static void *work(void *arg) {
    (void)arg;
    for (int i = 0; i < PER; i++) {
        fm_lock(&lock);
        total++;
        fm_unlock(&lock);
    }
    return NULL;
}

int main(void) {
    pthread_t th[NT];
    for (int t = 0; t < NT; t++) pthread_create(&th[t], NULL, work, NULL);
    for (int t = 0; t < NT; t++) pthread_join(th[t], NULL);
    printf("total = %ld (expected %d)\n", total, NT * PER);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra futex.c -o futex -lpthread
$ ./futex
total = 800000 (expected 800000)
$ ./futex
total = 800000 (expected 800000)
```

Follow `fm_lock`. First one compare-exchange tries to take a free lock, `0` to `1`, and if it
works the thread is done without a system call. If not, the thread marks the lock `2`, "held,
and there is a waiter, so unlock must wake someone", with an exchange, and if that exchange
returned `0` the lock was free after all and it now owns it. Otherwise it calls `futex_wait(&m->state, 2)`,
which sleeps only if the word still reads `2`, and loops. `fm_unlock` sets the word to `0` with a
release exchange and calls `futex_wake` only if it displaced a `2`. A lock taken without
contention costs two atomic instructions and no kernel entry, which is why pthread mutexes are
fast in the common case. The lock is correct only if the orders are, and both programs run
clean under `-fsanitize=thread`, with no warning and the exact total, which is the check that
counts.

```quiz
id: spin-vs-sleep
question: "Eight runnable threads share four cores and one holds a spinlock when the scheduler preempts it. What happens to the others?"
options:
  - text: "Those running keep spinning on their cores, doing no useful work, until the holder runs again."
    correct: true
    why: "A spinlock cannot tell the holder is not running, and the waiters burn their time slices."
  - text: "The kernel notices the lock and puts the waiters to sleep."
    why: "The kernel knows nothing about a spinlock. It is just a flag in memory."
  - text: "The lock is released automatically when the holder is preempted."
    why: "Preemption does not release anything, and the flag stays set."
  - text: "The waiters see an error and fall back to a mutex."
    why: "atomic_flag operations never fail. There is no fallback."
explain: "A spinlock holds the waiters' cores hostage while the holder is off-core. That is why spinlocks suit only very short critical sections."
```

```quiz
id: why-three-states
question: "Why does the futex mutex use a third state, `2`, instead of just 0 and 1?"
options:
  - text: "So unlock can skip the wake system call when no thread is asleep, keeping the uncontended path syscall-free."
    correct: true
    why: "Unlock only calls futex_wake if it finds 2. With 0 and 1 alone it would have to wake every time."
  - text: "Because a futex word must hold a value greater than 1."
    why: "Any 32-bit value works, and the third state is an optimization."
  - text: "To count how many threads hold the lock."
    why: "It is a mutex: at most one holder, and the state does not count waiters."
  - text: "To let two threads hold the lock at once."
    why: "State 2 still means one holder. It records that someone is waiting."
explain: "State 2 means held with a possible waiter. Unlock wakes only when it sees it, so the common case costs no system call."
```

```quiz
id: trace-futex-wait
question: "A thread calls `futex_wait(&m->state, 2)` but another thread unlocked a moment before, so the word now reads 0. What does FUTEX_WAIT do?"
options:
  - text: "It returns at once without sleeping, because the word no longer equals the expected value."
    correct: true
    why: "The kernel compares the word to the expected value atomically. A mismatch means do not sleep."
  - text: "It sleeps forever, because the wake-up already happened."
    why: "That lost wake-up is exactly what the atomic compare inside the kernel prevents."
  - text: "It crashes with an invalid address."
    why: "The address is valid. A stale expected value is just a fast return."
  - text: "It sleeps until some later FUTEX_WAKE."
    why: "It only sleeps if the word still equals the expected value."
explain: "FUTEX_WAIT sleeps only while the word equals the value you saw. The kernel's atomic compare closes the gap in which a wake-up could be lost."
```

## Build it yourself

The task is the spinlock above, from scratch. The starter's lock and unlock do nothing, so a
protected counter loses updates.

```task
id: spinlock
title: Build a spinlock
goal: |
  In `~/lab/atomics-and-lock-free/spin`, `spinlock.c` defines `spin_lock` and `spin_unlock` over
  a `struct spinlock` holding an `atomic_flag`, but both are empty. Implement them so that a plain
  counter updated only under the lock is exact for any number of threads. Take the lock with
  `atomic_flag_test_and_set_explicit` and acquire, release it with `atomic_flag_clear_explicit`
  and release.
hints:
  - "Lock: `while (atomic_flag_test_and_set_explicit(&l->held, memory_order_acquire)) { }`."
  - "Unlock: `atomic_flag_clear_explicit(&l->held, memory_order_release);`."
  - "The struct is zero-initialised in the test, which is the clear state for `atomic_flag`."
folder: /home/learner/lab/atomics-and-lock-free/spin
setup: |
  mkdir -p /home/learner/lab/atomics-and-lock-free/spin
  cd /home/learner/lab/atomics-and-lock-free/spin
  [ -f ldflags ] || printf -- '-lpthread\n' > ldflags
  [ -f spinlock.h ] || cat > spinlock.h <<'H'
  #include <stdatomic.h>
  /* A spinlock: a flag that is clear when the lock is free. */
  struct spinlock { atomic_flag held; };
  void spin_lock(struct spinlock *l);
  void spin_unlock(struct spinlock *l);
  H
  [ -f spinlock.c ] || cat > spinlock.c <<'C'
  #include "spinlock.h"

  /* TODO: take the flag with acquire, give it back with release. */
  void spin_lock(struct spinlock *l) { (void)l; }
  void spin_unlock(struct spinlock *l) { (void)l; }
  C
  [ -f main.c ] || cat > main.c <<'M'
  #include <stdio.h>
  #include "spinlock.h"
  int main(void) {
      struct spinlock l = {0};
      long n = 0;
      spin_lock(&l);
      n++;
      spin_unlock(&l);
      printf("n = %ld\n", n);
      return 0;
  }
  M
checks:
  - name: a lock-guarded plain counter is exact under six threads
    run: |
      timeout 120 cy-test /home/learner/lab/atomics-and-lock-free/spin <<'T'
      #include <pthread.h>
      #include <cy/assert.h>
      #include "spinlock.h"
      static struct spinlock lk;
      static long total;
      static void *work(void *arg) {
          (void)arg;
          for (int i = 0; i < 100000; i++) {
              spin_lock(&lk);
              total++;
              spin_unlock(&lk);
          }
          return NULL;
      }
      CY_TEST(exact_under_lock) {
          pthread_t th[6];
          for (int t = 0; t < 6; t++) pthread_create(&th[t], NULL, work, NULL);
          for (int t = 0; t < 6; t++) pthread_join(th[t], NULL);
          CY_ASSERT_EQ(total, 600000);
      }
      CY_TEST(lock_is_reusable) {
          struct spinlock l = {0};
          for (int i = 0; i < 10; i++) { spin_lock(&l); spin_unlock(&l); }
          CY_ASSERT(1);
      }
      T
    expect: ok
  - name: the lock uses an atomic read-modify-write on the flag
    run: 'cd /home/learner/lab/atomics-and-lock-free/spin && grep -cE "atomic_flag_test_and_set|atomic_exchange|atomic_compare_exchange" spinlock.c; true'
    match: '[1-9][0-9]*'
solution: |
  cd /home/learner/lab/atomics-and-lock-free/spin
  cat > spinlock.c <<'C'
  #include "spinlock.h"

  void spin_lock(struct spinlock *l) {
      while (atomic_flag_test_and_set_explicit(&l->held, memory_order_acquire)) { }
  }
  void spin_unlock(struct spinlock *l) {
      atomic_flag_clear_explicit(&l->held, memory_order_release);
  }
  C
  cy-build .
  cy-run .
```

````mistakes
A spinlock whose lock and unlock use `memory_order_relaxed` still excludes: only one thread
wins the flag at a time. It does not order the protected data, so the next holder may not see
the last holder's writes. The total can even come out right and the program is still wrong,
which is why ThreadSanitizer is the check. Here the two orders in the lesson's spinlock are
changed to relaxed:

```console
$ sed 's/memory_order_acquire/memory_order_relaxed/; s/memory_order_release/memory_order_relaxed/' spin.c > spin_bad.c
$ gcc -std=c23 -g -O1 -fsanitize=thread spin_bad.c -o spin_bad_t -lpthread
$ ./spin_bad_t 2>&1 | head -12 | sed "s/ (BuildId: [0-9a-f]*)//"
==================
WARNING: ThreadSanitizer: data race (pid=124044)
  Read of size 8 at 0xaaaaaebb0020 by thread T2:
    #0 work /home/learner/spinlocks-and-futexes/spin_bad.c:25 (spin_bad_t+0xbf8)

  Previous write of size 8 at 0xaaaaaebb0020 by thread T1:
    #0 work /home/learner/spinlocks-and-futexes/spin_bad.c:25 (spin_bad_t+0xc08)

  Location is global 'total' of size 8 at 0xaaaaaebb0020 (spin_bad_t+0x20020)

  Thread T2 (tid=124049, running) created by main thread at:
    #0 pthread_create ../../../../src/libsanitizer/tsan/tsan_interceptors_posix.cpp:1078 (libtsan.so.2+0x5e83c)
```

`total` at line 25 is the protected counter, and two threads touched it with no happens-before
between them, because the unlock was not a release and the lock was not an acquire. Acquire on
lock and release on unlock are not an optimization to relax. They are the half of a lock that
orders the data it protects.
````
