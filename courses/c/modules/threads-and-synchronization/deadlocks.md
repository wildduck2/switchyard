---
id: deadlocks
title: Deadlocks
summary: "Reproduce a deadlock by taking two locks in opposite orders on two threads, watch it hang under a bounded timeout, and prevent it for good by always locking in one fixed order."
minutes: 18
objectives:
  - Reproduce a deadlock from two threads taking two locks in opposite orders
  - Recognize the hang, and bound it with a timeout instead of waiting forever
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
leave one account before it lands in the other. One thread moves money from account A to B;
another moves it from B to A. The first locks A then B; the second, following the same
"lock the source, then the destination" rule, locks B then A. Now picture both getting their
first lock and reaching for the second. Thread one holds A and waits for B; thread two holds
B and waits for A. Neither will ever let go. That is a **deadlock**: a cycle of threads each
waiting for a lock another holds, and it is the second great hazard of locking, after the
data race.

## Reproduce it

Here are the two threads, each running many transfers in opposite directions, locking
whichever account is the source first:

```c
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
```

With `main` starting both and joining them, the program does not finish. We never wait
forever to find that out: `timeout` kills it after a few seconds, and an exit status of 124
is "the timeout fired", the signature of a hang:

```console
$ gcc -std=c23 -Wall -Wextra deadlock.c -o deadlock -lpthread
$ timeout 3 ./deadlock
$ echo "exit $?"
exit 124
$ timeout 3 ./deadlock
$ echo "exit $?"
exit 124
```

It does not deadlock on the first transfer, but it does not need to: across a hundred
thousand rounds, the two threads eventually interleave so that each grabs its first lock
before the other grabs its second, and then they are stuck. A deadlock that happens one time
in ten thousand is still a deadlock, and in production it is the 3 a.m. hang that a restart
"fixes" until the next time. (You cannot attach a debugger to inspect it here: the sandbox
blocks `ptrace` attach, which is why we reproduce the hang under a bounded `timeout` rather
than poking at a stuck process.)

## Prevent it with a lock order

The cycle needs two threads to take the same two locks in opposite orders. Remove that and
the cycle cannot form. The fix is a rule every thread obeys: **always acquire locks in one
fixed global order**, regardless of what the operation is doing. Order the accounts by a
stable key (here an `id`), and always lock the lower id first:

```c
struct account { int id; pthread_mutex_t m; long balance; };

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
```

```console
$ gcc -std=c23 -Wall -Wextra ordered.c -o ordered -lpthread
$ timeout 3 ./ordered
done: a=1000 b=1000
$ echo "exit $?"
exit 0
```

Now both directions lock account 0 before account 1, so two threads can never hold one and
reach for the other in a cycle: whichever thread gets account 0 first will get account 1 too,
and the other waits for account 0 at the very start, holding nothing. The program finishes
every time, and the two balances still sum to 2000, because the transfer is still atomic
under the two locks. The direction of the transfer and the order the locks are taken are now
two separate things, which is the whole trick.

When a single order is genuinely impossible, the fallback is
`pthread_mutex_trylock`: take the first lock, *try* the second, and if the try fails, drop
the first and start over. A fixed order is simpler and has no retry loop, so prefer it
whenever the locks can be ranked.

```quiz
id: deadlock-cycle
question: What combination is required for this two-lock deadlock to occur?
options:
  - text: Two threads take the same two locks in opposite orders, so each ends up holding one and waiting for the other.
    correct: true
    why: That circular wait is the deadlock; break the opposite ordering and the cycle cannot form.
  - text: One thread forgets to unlock a mutex.
    why: That is a different bug; here every lock is released, but two threads wait on each other first.
  - text: Too many threads contend for a single mutex.
    why: Heavy contention on one lock is slow, not a deadlock; a deadlock needs a cycle over at least two locks.
  - text: A mutex is locked twice by the same thread.
    why: That is self-deadlock with a non-recursive mutex, a separate case; here two threads and two locks form the cycle.
explain: "A circular wait over two locks taken in opposite orders is the deadlock. A single global lock order removes the opposite ordering and so the cycle."
```

```quiz
id: timeout-124
question: "A program that may hang is run as `timeout 3 ./prog`, and `echo $?` prints 124. What does that mean?"
options:
  - text: The program did not finish within 3 seconds, so timeout killed it; 124 is timeout's "the limit fired" status.
    correct: true
    why: timeout returns 124 when it has to terminate the command for exceeding the limit.
  - text: The program exited normally with status 124.
    why: 124 is timeout's own signal that it killed the command, not the program's chosen exit code.
  - text: The program crashed with a segmentation fault.
    why: A fatal signal shows as 128+signal (139 for SIGSEGV); 124 specifically means the timeout fired.
  - text: The compile failed.
    why: Compilation already succeeded; 124 is a run-time timeout, used here to bound a suspected hang.
explain: "Bounding a possible hang with timeout turns 'waits forever' into a clear failure (exit 124) a check can detect."
```

## Build it yourself

```task
id: lock-order
title: Stop the transfer from deadlocking
goal: |
  In `~/lab/threads-and-synchronization/bank`, fix `transfer()` in `bank.c`. `bank_stress`
  sets two accounts to 1000 each and runs many 1-unit transfers from account 0 to 1 on one
  thread and from 1 to 0 on another, at the same time, then returns the total balance (which
  must be 2000). The starter locks the source account first and the destination second, so
  the two directions take the locks in opposite orders and the program deadlocks: the check
  hangs instead of finishing. Make every transfer take the two locks in the same fixed order,
  so it can never deadlock and always returns 2000.
hints:
  - "Order the accounts by their `id` and always lock the lower id first, whichever way the money is moving."
  - "Pick `first` and `second` with `from->id < to->id ? ... : ...`, lock `first` then `second`, and keep the balance updates on `from` and `to` as they are."
  - "The transfer direction and the lock order are independent: do not tie the lock order to which account is the source."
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
A tempting "fix" is to shrink the window by unlocking the first lock before taking the
second:

```c
pthread_mutex_lock(&first->m);
first->balance -= amount;
pthread_mutex_unlock(&first->m);     /* now nothing protects the pair together */
pthread_mutex_lock(&second->m);
second->balance += amount;
pthread_mutex_unlock(&second->m);
```

It cannot deadlock, but it is wrong: between the two critical sections the money has left one
account and not yet reached the other, so another thread can observe a total that is short by
`amount`. The operation needs both locks held *at once* to stay atomic. The real fix keeps
both locks but imposes one global order on them, so the transfer is both atomic and
deadlock-free.
````
