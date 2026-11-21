---
id: masks
title: "Masks and sigsuspend"
summary: "Block signals with sigprocmask to protect a critical section, see that blocked standard signals do not queue, and wait for one atomically with sigsuspend."
minutes: 18
objectives:
  - Block and unblock signals with sigprocmask and inspect pending ones
  - Explain why blocked standard signals collapse to a single pending delivery
  - Wait for a signal without a race using sigsuspend
sources:
  - title: "sigprocmask(2) manual page"
    url: https://man7.org/linux/man-pages/man2/sigprocmask.2.html
  - title: "sigsuspend(2) manual page"
    url: https://man7.org/linux/man-pages/man2/sigsuspend.2.html
  - title: "The Linux Programming Interface"
    url: https://man7.org/tlpi/
resources:
  - title: "signal(7) manual page"
    url: https://man7.org/linux/man-pages/man7/signal.7.html
    kind: reference
    note: The section on blocking, pending signals, and why standard signals do not queue.
---

A handler that sets a flag is fine when the flag is one word. But a program often has a
stretch of code that updates several pieces of shared state together, such as a linked list,
or a counter and its matching index, and a signal landing in the middle of that would leave
the data half-updated for the handler, or for the main line when it resumes. For that you need
to keep the signal out entirely for a few lines, then let it in. That is *blocking*. A signal
whose number is in the process's *signal mask* is held, not delivered, until it leaves the
mask. This lesson is about the mask, how to set it around a critical section, what happens to
a signal while it waits outside, and how to block and then wait for one without a gap a signal
can slip through.

## Blocked, pending, delivered

A signal moves through states. It is *pending* once raised and not yet delivered. If its
number is in the mask, it stays pending, and the moment it leaves the mask, it is delivered
and its disposition runs. So blocking does not throw a signal away, as `SIG_IGN` does. It
defers it.

You change the mask with `sigprocmask`, which takes how to change it, the set of signals to
apply and a place to store the old mask. The "how" is one of `SIG_BLOCK`, which adds these to
the mask, `SIG_UNBLOCK`, which removes them, or `SIG_SETMASK`, which replaces the mask with
this set. Saving the old mask and restoring it with `SIG_SETMASK` is the clean way to leave a
critical section exactly as you found it. `sigpending` fills a set with the signals currently
waiting, so you can see one held back, as this `main.c` does:

```c
#define _POSIX_C_SOURCE 200809L
#include <stdio.h>
#include <signal.h>

static volatile sig_atomic_t hits = 0;
static void on_sigint(int s) { (void)s; hits++; }

int main(void) {
    struct sigaction sa = {0};
    sa.sa_handler = on_sigint;
    sigemptyset(&sa.sa_mask);
    sigaction(SIGINT, &sa, nullptr);

    sigset_t block, old;
    sigemptyset(&block);
    sigaddset(&block, SIGINT);
    sigprocmask(SIG_BLOCK, &block, &old);         // enter the critical section

    printf("critical section: hits=%d\n", (int)hits);
    raise(SIGINT);                                // delivery is deferred
    printf("still critical:   hits=%d\n", (int)hits);

    sigset_t pending;
    sigpending(&pending);
    printf("SIGINT pending?   %d\n", sigismember(&pending, SIGINT));

    sigprocmask(SIG_SETMASK, &old, nullptr);      // leave: SIGINT delivered now
    printf("after unblock:    hits=%d\n", (int)hits);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
critical section: hits=0
still critical:   hits=0
SIGINT pending?   1
after unblock:    hits=1
```

Inside the blocked region the `raise(SIGINT)` did not run the handler. `hits` stayed 0 across
both prints, and `sigpending` confirmed `SIGINT` was waiting. The handler ran only at
`sigprocmask(SIG_SETMASK, ...)`, the instant the mask dropped, and `hits` became 1. That is the
shape of a protected critical section. Block, do the delicate work, unblock, and the deferred
signal is handled afterward on ground you control.

## Standard signals do not queue

There is a sharp corner here. The standard signals, `SIGINT`, `SIGUSR1`, `SIGCHLD` and the
rest numbered below 32, are not counted. If a blocked signal is raised more than once while it
waits, it is still one pending signal, and the handler runs once when it is unblocked. Pending
is a single bit per signal, not a tally. Raise a blocked `SIGUSR1` three times and you get one
delivery, not three. This is why you can never learn how many of a standard signal happened by
counting handler calls alone, and why the reaping lesson must drain every finished child in
one handler run instead of trusting one call per child. The real-time signals, `SIGRTMIN` and
up, do queue, but they are a specialist tool this course leaves aside.

## Waiting without a race: sigsuspend

Often you block a signal, do some setup, and then want to wait until it arrives. The obvious
code is wrong:

```c
sigprocmask(SIG_BLOCK, &block, &old);   // block SIGALRM
/* ... set things up ... */
sigprocmask(SIG_SETMASK, &old, nullptr); // unblock
pause();                                 // wait for the signal
```

Between the unblock and the `pause`, the signal can arrive, run its handler and be gone. Then
`pause` waits for a signal that already came, and the program hangs forever. This is a *lost
wakeup*, where the event you were about to wait for happened in the gap. `sigsuspend` closes
the gap. It replaces the mask with the set you give it and waits, in one atomic step, then
restores the old mask when a signal has been handled. You keep the signal blocked right up to
the moment you wait, and `sigsuspend` does the unblocking and the waiting together, as in this
`main.c`:

```c
#define _POSIX_C_SOURCE 200809L
#include <stdio.h>
#include <signal.h>
#include <unistd.h>

static volatile sig_atomic_t fired = 0;
static void on_alarm(int s) { (void)s; fired = 1; }

int main(void) {
    struct sigaction sa = {0};
    sa.sa_handler = on_alarm;
    sigemptyset(&sa.sa_mask);
    sigaction(SIGALRM, &sa, nullptr);

    sigset_t block, old;
    sigemptyset(&block);
    sigaddset(&block, SIGALRM);
    sigprocmask(SIG_BLOCK, &block, &old);     // block first: no lost wakeup

    alarm(1);
    printf("waiting for SIGALRM\n");
    while (!fired)
        sigsuspend(&old);                     // atomically unblock + wait
    printf("woke up: fired=%d\n", (int)fired);

    sigprocmask(SIG_SETMASK, &old, nullptr);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
waiting for SIGALRM
woke up: fired=1
```

`SIGALRM` is blocked before `alarm` is even set, so it cannot be delivered early. Inside the
loop, `sigsuspend(&old)` unblocks it, because the `old` mask does not contain it, and waits in
the same step. When `SIGALRM` fires, the handler sets `fired`, `sigsuspend` returns, and the
loop condition ends it. The `while` around `sigsuspend` is not decoration. A different,
unrelated signal could wake `sigsuspend`, so you check your own condition again and wait again
if it is not yet true.

```quiz
id: blocked-not-ignored
question: A signal is blocked by the process mask and then raised. What happens to it?
options:
  - text: It becomes pending and is delivered once the signal is unblocked.
    correct: true
    why: Blocking defers delivery, and the signal waits as pending until it is unblocked.
  - text: It is discarded, exactly as if the disposition were SIG_IGN.
    why: Blocking is not ignoring. The signal is held, not thrown away, and arrives on unblock.
  - text: It is delivered immediately, because raise bypasses the mask.
    why: "`raise` respects the mask, and a blocked signal stays pending until unblocked."
  - text: The process is terminated for raising a blocked signal.
    why: Raising a blocked signal is normal and safe, and it waits as pending.
explain: A blocked signal is pending until the mask clears, then delivered. That is the difference from ignoring, which drops it entirely.
```

```quiz
id: no-queue-trace
question: "A handler counts `SIGUSR1`. The program blocks `SIGUSR1`, calls `raise(SIGUSR1)` three times, then unblocks. How many times does the handler run?"
options:
  - text: Once, because a blocked standard signal collapses to a single pending delivery.
    correct: true
    why: Standard signals are not queued, so several raises while blocked leave one pending.
  - text: Three times, once per raise.
    why: Standard signals do not queue. The three raises leave one pending signal, so the handler runs once.
  - text: Zero times, because the raises were blocked.
    why: Blocking defers and does not drop, so the one pending signal is delivered on unblock, running the handler once.
  - text: The count could be anything.
    why: It is well defined, exactly one delivery, because pending is a single bit per standard signal.
explain: "Standard signals, those below `SIGRTMIN`, do not queue. Three raises of a blocked `SIGUSR1` set one pending bit, so the handler runs exactly once when the mask clears."
```

## Protect a critical section

```task
id: block-and-collect
title: Block a signal, then see it arrive once
goal: |
  In `~/lab/signals/collect`, finish `collect_blocked` in `collect.c`, declared in
  `collect.h`. It installs a `SIGUSR1` handler that increments a counter, blocks
  `SIGUSR1` with `sigprocmask`, raises it three times inside that blocked critical
  section, then unblocks and returns the count. Because a blocked standard signal does
  not queue, the answer is `1`. `cy-test` checks it.
hints:
  - "Block with `sigaddset(&block, SIGUSR1)` then `sigprocmask(SIG_BLOCK, &block, &old)`."
  - "Raise three times while blocked, then `sigprocmask(SIG_SETMASK, &old, nullptr)`."
  - "Reset the counter to 0 at the top so that repeated calls are independent."
folder: /home/learner/lab/signals/collect
setup: |
  mkdir -p /home/learner/lab/signals/collect
  cd /home/learner/lab/signals/collect
  [ -f collect.h ] || cat > collect.h <<'H'
  #ifndef COLLECT_H
  #define COLLECT_H
  int collect_blocked(void);   /* block SIGUSR1, raise it 3x while blocked, unblock, return count */
  #endif
  H
  [ -f collect.c ] || cat > collect.c <<'C'
  #define _POSIX_C_SOURCE 200809L
  #include <signal.h>
  #include "collect.h"

  int collect_blocked(void) {
      return -1;   /* TODO: install a handler, block SIGUSR1, raise 3x, unblock, return count */
  }
  C
  [ -f main.c ] || cat > main.c <<'C'
  #include <stdio.h>
  #include "collect.h"

  int main(void) {
      printf("%d\n", collect_blocked());
      return 0;
  }
  C
checks:
  - name: three blocked raises deliver one signal
    run: |
      cy-test /home/learner/lab/signals/collect <<'T'
      #include <cy/assert.h>
      #include "collect.h"
      CY_TEST(collapses) { CY_ASSERT_EQ(collect_blocked(), 1); }
      T
    expect: ok
solution: |
  cd /home/learner/lab/signals/collect
  cat > collect.c <<'C'
  #define _POSIX_C_SOURCE 200809L
  #include <signal.h>
  #include "collect.h"

  static volatile sig_atomic_t count = 0;
  static void on_usr1(int s) { (void)s; count++; }

  int collect_blocked(void) {
      count = 0;
      struct sigaction sa = {0};
      sa.sa_handler = on_usr1;
      sigemptyset(&sa.sa_mask);
      sigaction(SIGUSR1, &sa, nullptr);

      sigset_t block, old;
      sigemptyset(&block);
      sigaddset(&block, SIGUSR1);
      sigprocmask(SIG_BLOCK, &block, &old);

      for (int i = 0; i < 3; i++)
          raise(SIGUSR1);

      sigprocmask(SIG_SETMASK, &old, nullptr);
      return (int)count;
  }
  C
  cy-build .
```

````mistakes
The lost-wakeup race is easy to write and maddening to find, because it hangs only when the
timing lines up. You can force the hang to see it. `lostwake.c` delivers the signal before
`pause`, so `pause` waits for one that already came and never returns:

```c
#include <signal.h>
#include <unistd.h>

static volatile sig_atomic_t fired = 0;
static void on_usr1(int s) { (void)s; fired = 1; }

int main(void) {
    signal(SIGUSR1, on_usr1);
    raise(SIGUSR1);   // the signal arrives HERE, before we pause
    pause();          // waits for a signal that already came: hangs
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra lostwake.c -o lostwake
$ timeout 2 ./lostwake
$ echo "exit=$?"
exit=124
```

Exit 124 is `timeout` killing the stuck process. The handler did run and set `fired`, but the
program had already moved on to `pause`. The buggy shape is "check a flag, then `pause`",
because the signal fits in the gap between the two. `sigsuspend` exists precisely to remove
that gap, by unblocking and waiting as one atomic step. Reach for `pause` only when no decision
precedes the wait, and the moment a condition guards it, use `sigsuspend` with the signal
blocked.
````
