---
id: deadlocks
title: Deadlocks
summary: "Reproduce a deadlock by taking two locks in opposite orders on two threads, catch the hang with a bounded timeout, read the cycle from gdb, and prevent it for good by always locking in one fixed order."
minutes: 18
objectives:
  - Reproduce a deadlock from two threads taking two locks in opposite orders
  - Bound the hang with a timeout, and read the cycle from a debugger attached to the stuck process
  - Prevent it by imposing a single global lock order on all threads
sources:
  - title: "man 3 pthread_mutex_lock"
    url: https://man7.org/linux/man-pages/man3/pthread_mutex_lock.3p.html
  - title: "man 7 pthreads"
    url: https://man7.org/linux/man-pages/man7/pthreads.7.html
  - title: "cppreference: mtx_lock"
    url: https://en.cppreference.com/w/c/thread/mtx_lock
resources:
  - title: "man 3 pthread_mutex_trylock"
    url: https://man7.org/linux/man-pages/man3/pthread_mutex_trylock.3p.html
    kind: reference
    note: The back-off alternative to a lock order, for when a fixed order is not possible.
---

A transfer between two accounts has to hold both their locks at once, so no one sees money
leave one account before it lands in the other. One thread moves money from account A to B,
and another moves it from B to A. The first locks A then B, and the second, following the same
"lock the source, then the destination" rule, locks B then A. Now picture both getting their
first lock and reaching for the second. Thread one holds A and waits for B, and thread two
holds B and waits for A. Neither will ever let go. That is a *deadlock*, a cycle of threads
each waiting for a lock another holds, and it is the second great hazard of locking, after
the data race.

## Reproduce it

In `deadlock.c`, two threads each run many transfers in opposite directions, locking
whichever account is the source first:

```c
#include <pthread.h>
#include <stdio.h>

struct account { pthread_mutex_t m; long balance; };
static struct account a = { PTHREAD_MUTEX_INITIALIZER, 1000 };
static struct account b = { PTHREAD_MUTEX_INITIALIZER, 1000 };

static void transfer(struct account *first, struct account *second, long amount) {
    pthread_mutex_lock(&first->m);
    pthread_mutex_lock(&second->m);
    first->balance  -= amount;
    second->balance += amount;
    pthread_mutex_unlock(&second->m);
    pthread_mutex_unlock(&first->m);
}

static void *a_to_b(void *arg) {
    (void)arg;
    for (int i = 0; i < 100000; i++) transfer(&a, &b, 1);   /* locks a, then b */
    return NULL;
}
static void *b_to_a(void *arg) {
    (void)arg;
    for (int i = 0; i < 100000; i++) transfer(&b, &a, 1);   /* locks b, then a */
    return NULL;
}

int main(void) {
    pthread_t t1, t2;
    pthread_create(&t1, NULL, a_to_b, NULL);
    pthread_create(&t2, NULL, b_to_a, NULL);
    pthread_join(t1, NULL);
    pthread_join(t2, NULL);
    printf("done: a=%ld b=%ld\n", a.balance, b.balance);
    return 0;
}
```

The program never reaches its `printf`. There is no need to wait forever to find that out.
`timeout` kills it after a few seconds, and an exit status of 124 means the timeout fired, the
signature of a hang:

```console
$ gcc -std=c23 -Wall -Wextra deadlock.c -o deadlock -lpthread
$ timeout 3 ./deadlock
$ echo "exit $?"
exit 124
$ timeout 3 ./deadlock
$ echo "exit $?"
exit 124
```

It does not deadlock on the first transfer, and it does not need to. Across a hundred thousand
rounds, the two threads eventually interleave so that each grabs its first lock before the
other grabs its second, and then they are stuck. A deadlock that happens one time in ten
thousand is still a deadlock, and in production it is the 3 a.m. hang that a restart "fixes"
until the next time. Timing decides everything. `taskset -c 0` pins the program to one CPU,
and `-c 0` names CPU 0:

```console
$ taskset -c 0 ./deadlock
done: a=1000 b=1000
```

On one CPU the two threads take turns, and each usually runs its whole loop inside its time
slice, so their transfers rarely overlap. Pinned, the program finished 20 runs out of 20, and
on all four CPUs it hung 30 runs out of 30. The bug is the same in both. A run that finishes
proves nothing about a lock order.

A hung process is still alive, so you can attach a debugger and ask each thread where it is
waiting. Build with `-g` so the frames carry line numbers, start the program in the
background, and give gdb its process ID with `-p`. `thread apply all bt` prints every
thread's stack, and `-batch` makes gdb detach and exit afterwards:

```console
$ gcc -std=c23 -g -Wall -Wextra deadlock.c -o deadlock -lpthread
$ ./deadlock & sleep 1; gdb -q -batch -p $! -ex 'thread apply all bt'
[New LWP 54272]
[New LWP 54271]
[Thread debugging using libthread_db enabled]
Using host libthread_db library "/usr/lib/aarch64-linux-gnu/libthread_db.so.1".
__syscall_cancel_arch () at ../sysdeps/unix/sysv/linux/aarch64/syscall_cancel.S:50

warning: 50	../sysdeps/unix/sysv/linux/aarch64/syscall_cancel.S: No such file or directory

Thread 3 (Thread 0xffffbc9ff1a0 (LWP 54271) "deadlock"):
#0  futex_wait (futex_word=0xaaaaaf8d0048 <b>, expected=2, private=0) at ../sysdeps/nptl/futex-internal.h:126
#1  __GI___lll_lock_wait (futex=futex@entry=0xaaaaaf8d0048 <b>, private=private@entry=0) at ./nptl/lowlevellock.c:49
#2  0x0000ffffbca8f7d8 [PAC] in lll_mutex_lock_optimized (mutex=0xaaaaaf8d0048 <b>) at ./nptl/pthread_mutex_lock.c:48
#3  ___pthread_mutex_lock (mutex=0xaaaaaf8d0048 <b>) at ./nptl/pthread_mutex_lock.c:87
#4  0x0000aaaaaf8b09cc [PAC] in transfer (first=0xaaaaaf8d0010 <a>, second=0xaaaaaf8d0048 <b>, amount=1) at deadlock.c:10
#5  0x0000aaaaaf8b0a44 in a_to_b (arg=0x0) at deadlock.c:19
…

Thread 2 (Thread 0xffffbc1ef1a0 (LWP 54272) "deadlock"):
#0  futex_wait (futex_word=0xaaaaaf8d0010 <a>, expected=2, private=0) at ../sysdeps/nptl/futex-internal.h:126
#1  __GI___lll_lock_wait (futex=futex@entry=0xaaaaaf8d0010 <a>, private=private@entry=0) at ./nptl/lowlevellock.c:49
#2  0x0000ffffbca8f7d8 [PAC] in lll_mutex_lock_optimized (mutex=0xaaaaaf8d0010 <a>) at ./nptl/pthread_mutex_lock.c:48
#3  ___pthread_mutex_lock (mutex=0xaaaaaf8d0010 <a>) at ./nptl/pthread_mutex_lock.c:87
#4  0x0000aaaaaf8b09cc [PAC] in transfer (first=0xaaaaaf8d0048 <b>, second=0xaaaaaf8d0010 <a>, amount=1) at deadlock.c:10
#5  0x0000aaaaaf8b0a9c in b_to_a (arg=0x0) at deadlock.c:24
…

Thread 1 (Thread 0xffffbcc0df40 (LWP 54269) "deadlock"):
#0  __syscall_cancel_arch () at ../sysdeps/unix/sysv/linux/aarch64/syscall_cancel.S:50
…
#6  0x0000aaaaaf8b0b2c [PAC] in main () at deadlock.c:32
[Inferior 1 (process 54269) detached]
$ kill $!
```

The cut lines are the two thread start frames under each worker and the five futex frames
inside `pthread_join` under `main`. Read the two workers side by side. Thread 3 is in
`a_to_b`, inside `transfer(first=<a>, second=<b>)`, stuck at line 10, the lock of `second`,
waiting on the mutex at `<b>`. Thread 2 is in `b_to_a`, inside `transfer(first=<b>,
second=<a>)`, stuck at the same line, waiting on `<a>`. Each holds the lock the other wants,
which is the cycle, named in the debugger's own words. `main` is at line 32, waiting in
`pthread_join` for a thread that will never end. `futex_wait` is the kernel call a blocked
glibc mutex sleeps in. The addresses change on every run, and `[PAC]` marks a return address
signed by Arm's pointer authentication, which this Arm machine uses and an x86-64 one does
not.

## Prevent it with a lock order

The cycle needs two threads to take the same two locks in opposite orders. Remove that, and
the cycle cannot form. The fix is a rule every thread obeys, to always acquire locks in one
fixed global order, regardless of what the operation is doing. Order the accounts by a stable
key, here an `id`, and always lock the lower ID first, as `ordered.c` does:

```c
#include <pthread.h>
#include <stdio.h>

struct account { int id; pthread_mutex_t m; long balance; };
static struct account a = { 0, PTHREAD_MUTEX_INITIALIZER, 1000 };
static struct account b = { 1, PTHREAD_MUTEX_INITIALIZER, 1000 };

static void transfer(struct account *from, struct account *to, long amount) {
    struct account *first  = from->id < to->id ? from : to;   /* lower id first, always */
    struct account *second = from->id < to->id ? to : from;
    pthread_mutex_lock(&first->m);
    pthread_mutex_lock(&second->m);
    from->balance -= amount;
    to->balance   += amount;
    pthread_mutex_unlock(&second->m);
    pthread_mutex_unlock(&first->m);
}

static void *a_to_b(void *arg) {
    (void)arg;
    for (int i = 0; i < 100000; i++) transfer(&a, &b, 1);
    return NULL;
}
static void *b_to_a(void *arg) {
    (void)arg;
    for (int i = 0; i < 100000; i++) transfer(&b, &a, 1);
    return NULL;
}

int main(void) {
    pthread_t t1, t2;
    pthread_create(&t1, NULL, a_to_b, NULL);
    pthread_create(&t2, NULL, b_to_a, NULL);
    pthread_join(t1, NULL);
    pthread_join(t2, NULL);
    printf("done: a=%ld b=%ld\n", a.balance, b.balance);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra ordered.c -o ordered -lpthread
$ timeout 3 ./ordered
done: a=1000 b=1000
$ echo "exit $?"
exit 0
```

Now both directions lock account 0 before account 1, so two threads can never hold one and
reach for the other in a cycle. Whichever thread gets account 0 first will get account 1 too,
and the other waits for account 0 at the very start, holding nothing. The program finishes
every time, and both balances end at 1000, because each thread moved 100000 units the other
moved back, and the transfer is still atomic under the two locks. The direction of the
transfer and the order the locks are taken are now two separate things, and that separation
is the fix.

When no single order is possible, the fallback is `pthread_mutex_trylock`. Take the first
lock, try the second, and if the try fails, drop the first and start over. A fixed order is
simpler and has no retry loop, so prefer it whenever the locks can be ranked.

```quiz
id: deadlock-cycle
question: What combination is required for this two-lock deadlock to occur?
options:
  - text: Two threads take the same two locks in opposite orders, so each ends up holding one and waiting for the other.
    correct: true
    why: That circular wait is the deadlock. Break the opposite ordering and the cycle cannot form.
  - text: One thread never releases a mutex it took.
    why: That is a different bug. Here every lock is released, but two threads wait on each other first.
  - text: Too many threads contend for a single mutex.
    why: Heavy contention on one lock is slow, not a deadlock, and a deadlock needs a cycle over at least two locks.
  - text: A mutex is locked twice by the same thread.
    why: That is self-deadlock with a non-recursive mutex, a separate case. Here two threads and two locks form the cycle.
explain: "A circular wait over two locks taken in opposite orders is the deadlock. A single global lock order removes the opposite ordering and so the cycle."
```

```quiz
id: timeout-124
question: "A program that may hang is run as `timeout 3 ./prog`, and `echo $?` prints 124. What does that mean?"
options:
  - text: The program did not finish within 3 seconds, so timeout killed it, and 124 is the status timeout uses for that.
    correct: true
    why: timeout returns 124 when it has to terminate the command for exceeding the limit.
  - text: The program exited normally with status 124.
    why: timeout passes a finished program's own status through, but a program that may hang and shows 124 almost always ran out of time. 124 is the status timeout reserves for its own kill.
  - text: The program crashed with a segmentation fault.
    why: timeout passes a crash through as 128 plus the signal, 139 for SIGSEGV, and 124 means the timeout fired.
  - text: The compile failed.
    why: Compilation already succeeded, and 124 is a run-time timeout, used here to bound a suspected hang.
explain: "Bounding a possible hang with timeout turns 'waits forever' into a clear failure, exit 124, that a check can detect."
```

## Build it yourself

```task
id: lock-order
title: Stop the transfer from deadlocking
goal: |
  In `~/lab/threads-and-synchronization/bank`, fix `transfer()` in `bank.c`. `bank_stress`
  sets two accounts to 1000 each and runs many 1-unit transfers from account 0 to 1 on one
  thread and from 1 to 0 on another, at the same time, then returns the total balance, which
  must be 2000. The starter locks the source account first and the destination second, so
  the two directions take the locks in opposite orders and the program deadlocks, and the
  check hangs instead of finishing. Make every transfer take the two locks in the same fixed
  order, so it can never deadlock and always returns 2000.
hints:
  - "Order the accounts by their `id` and always lock the lower ID first, whichever way the money is moving."
  - "Pick `first` and `second` with `from->id < to->id ? ... : ...`, lock `first` then `second`, and keep the balance updates on `from` and `to` as they are."
  - "The transfer direction and the lock order are independent, so do not tie the lock order to which account is the source."
folder: /home/learner/lab/threads-and-synchronization/bank
setup: |
  mkdir -p /home/learner/lab/threads-and-synchronization/bank
  cd /home/learner/lab/threads-and-synchronization/bank
  [ -f ldflags ] || printf -- '-lpthread\n' > ldflags
  [ -f bank.h ] || cat > bank.h <<'H'
  /* Set two accounts to 1000 each, then run `rounds` transfers of 1 unit from account 0 to 1
     on one thread and from 1 to 0 on another, concurrently. Returns the total balance across
     both accounts afterward, which must always be 2000. */
  long bank_stress(int rounds);
  H
  [ -f bank.c ] || cat > bank.c <<'C'
  #include <pthread.h>
  #include "bank.h"

  struct account { int id; pthread_mutex_t m; long balance; };
  static struct account acct[2];

  /* BUG: locks the source first and the destination second, so the two directions take the
     two locks in opposite orders and can deadlock. */
  static void transfer(struct account *from, struct account *to, long amount) {
      struct account *first = from, *second = to;
      pthread_mutex_lock(&first->m);
      pthread_mutex_lock(&second->m);
      from->balance -= amount;
      to->balance   += amount;
      pthread_mutex_unlock(&second->m);
      pthread_mutex_unlock(&first->m);
  }

  struct job { int from, to, rounds; };
  static void *run(void *arg) {
      struct job *j = arg;
      for (int i = 0; i < j->rounds; i++) transfer(&acct[j->from], &acct[j->to], 1);
      return NULL;
  }

  long bank_stress(int rounds) {
      for (int i = 0; i < 2; i++) {
          acct[i].id = i; acct[i].balance = 1000;
          pthread_mutex_init(&acct[i].m, NULL);
      }
      pthread_t t1, t2;
      struct job j1 = {0, 1, rounds}, j2 = {1, 0, rounds};
      pthread_create(&t1, NULL, run, &j1);
      pthread_create(&t2, NULL, run, &j2);
      pthread_join(t1, NULL);
      pthread_join(t2, NULL);
      for (int i = 0; i < 2; i++) pthread_mutex_destroy(&acct[i].m);
      return acct[0].balance + acct[1].balance;
  }
  C
  [ -f main.c ] || cat > main.c <<'M'
  #include <stdio.h>
  #include "bank.h"
  int main(void) { printf("total = %ld\n", bank_stress(100000)); return 0; }
  M
checks:
  - name: the stress run finishes and conserves the total
    run: |
      timeout 30 cy-test /home/learner/lab/threads-and-synchronization/bank <<'T'
      #include <cy/assert.h>
      #include "bank.h"
      CY_TEST(no_deadlock) {
          CY_ASSERT_EQ(bank_stress(100000), 2000);
          CY_ASSERT_EQ(bank_stress(200000), 2000);
          CY_ASSERT_EQ(bank_stress(1), 2000);
      }
      T
    expect: ok
    timeout: 40
solution: |
  cd /home/learner/lab/threads-and-synchronization/bank
  cat > bank.c <<'C'
  #include <pthread.h>
  #include "bank.h"

  struct account { int id; pthread_mutex_t m; long balance; };
  static struct account acct[2];

  static void transfer(struct account *from, struct account *to, long amount) {
      struct account *first  = from->id < to->id ? from : to;   /* lower id first, always */
      struct account *second = from->id < to->id ? to : from;
      pthread_mutex_lock(&first->m);
      pthread_mutex_lock(&second->m);
      from->balance -= amount;
      to->balance   += amount;
      pthread_mutex_unlock(&second->m);
      pthread_mutex_unlock(&first->m);
  }

  struct job { int from, to, rounds; };
  static void *run(void *arg) {
      struct job *j = arg;
      for (int i = 0; i < j->rounds; i++) transfer(&acct[j->from], &acct[j->to], 1);
      return NULL;
  }

  long bank_stress(int rounds) {
      for (int i = 0; i < 2; i++) {
          acct[i].id = i; acct[i].balance = 1000;
          pthread_mutex_init(&acct[i].m, NULL);
      }
      pthread_t t1, t2;
      struct job j1 = {0, 1, rounds}, j2 = {1, 0, rounds};
      pthread_create(&t1, NULL, run, &j1);
      pthread_create(&t2, NULL, run, &j2);
      pthread_join(t1, NULL);
      pthread_join(t2, NULL);
      for (int i = 0; i < 2; i++) pthread_mutex_destroy(&acct[i].m);
      return acct[0].balance + acct[1].balance;
  }
  C
  cy-build .
```

````mistakes
A tempting "fix" is to shrink the window by releasing the first lock before taking the
second:

```c
pthread_mutex_lock(&first->m);
first->balance -= amount;
pthread_mutex_unlock(&first->m);     /* now nothing protects the pair together */
pthread_mutex_lock(&second->m);
second->balance += amount;
pthread_mutex_unlock(&second->m);
```

It cannot deadlock, but it is wrong. Between the two critical sections the money has left one
account and not yet reached the other, so another thread can observe a total that is short by
`amount`. The operation needs both locks held at once to stay atomic. The real fix keeps both
locks but imposes one global order on them, so the transfer is both atomic and
deadlock-free.
````
