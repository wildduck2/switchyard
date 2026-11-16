---
id: sigchld
title: "Reaping on SIGCHLD"
summary: "A child that finishes sends SIGCHLD. Reap every finished child in the handler with a WNOHANG waitpid loop, because the signal does not queue and several children can collapse into one delivery."
minutes: 18
objectives:
  - Reap children asynchronously in a SIGCHLD handler instead of blocking in wait
  - Drain every finished child with a WNOHANG waitpid loop
  - Save and restore errno in a handler that calls waitpid
sources:
  - title: "wait(2) manual page"
    url: https://man7.org/linux/man-pages/man2/wait.2.html
  - title: "signal(7) manual page"
    url: https://man7.org/linux/man-pages/man7/signal.7.html
  - title: "The Linux Programming Interface"
    url: https://man7.org/tlpi/
resources:
  - title: "sigaction(2) manual page"
    url: https://man7.org/linux/man-pages/man2/sigaction.2.html
    kind: reference
    note: The SA_NOCLDSTOP and SA_NOCLDWAIT flags for SIGCHLD behaviour.
---

In the [[processes]] module a parent reaped its children by calling `wait`, which
blocks until a child finishes. That is fine when reaping is all the parent has to do,
but a server or a shell has its own work: it cannot sit in `wait` while a dozen
children run. The event that a child has finished arrives as a signal, **`SIGCHLD`**,
sent to the parent every time a child ends. Handle it, and the parent reaps children as
a side task whenever one dies, never blocking its main loop. This lesson is that
pattern, and the one subtlety that makes the naive version leak zombies: `SIGCHLD` does
not queue, so one handler call may stand for several dead children.

## SIGCHLD and the reaping handler

`SIGCHLD`'s default action is to be ignored, which is why a program that never waits is
not interrupted when its children finish, they just pile up as the zombies you met
before. Install a handler and you get told instead. Inside the handler you reap with
`waitpid`, but with the **`WNOHANG`** flag, which makes `waitpid` return `0` at once
instead of blocking when no more children are waiting to be collected. You call it in a
loop: reap child after child until `waitpid` reports there are none left.

```c
#define _POSIX_C_SOURCE 200809L
#include <stdio.h>
#include <errno.h>
#include <signal.h>
#include <sys/wait.h>
#include <unistd.h>

#define N 4
static volatile sig_atomic_t reaped = 0;

static void on_sigchld(int sig) {
    (void)sig;
    int saved = errno;                     // waitpid may change errno
    while (waitpid(-1, nullptr, WNOHANG) > 0)
        reaped++;                          // reap every finished child
    errno = saved;
}

int main(void) {
    struct sigaction sa = {0};
    sa.sa_handler = on_sigchld;
    sigemptyset(&sa.sa_mask);
    sa.sa_flags = SA_RESTART;
    sigaction(SIGCHLD, &sa, nullptr);

    sigset_t block, old;
    sigemptyset(&block);
    sigaddset(&block, SIGCHLD);
    sigprocmask(SIG_BLOCK, &block, &old);

    for (int i = 0; i < N; i++) {
        pid_t pid = fork();
        if (pid == 0) _exit(0);            // child finishes at once
    }

    while (reaped < N)
        sigsuspend(&old);                  // wait for the SIGCHLD deliveries
    sigprocmask(SIG_SETMASK, &old, nullptr);

    printf("reaped %d children\n", (int)reaped);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
reaped 4 children
```

Three pieces work together here. The handler drains with a `WNOHANG` loop, so one call
can reap many children. The parent blocks `SIGCHLD` before forking, so no child can
finish and signal before the loop is ready, the same lost-wakeup care as the last
lesson, and then `sigsuspend` waits for the deliveries. And the handler saves and
restores `errno`: `waitpid` sets `errno` on its final `-1`, and because the handler can
interrupt the main line anywhere, it must leave `errno` exactly as it found it or the
main line will read a `waitpid` error where it expected its own.

## Why the loop is not optional

The `while` around `waitpid` is the whole lesson, and it follows directly from the
previous one: `SIGCHLD` is a standard signal, so it does not queue. If three children
finish at nearly the same moment, or while `SIGCHLD` is blocked, their three signals
collapse into one pending `SIGCHLD`, and the handler runs once. A handler that reaps
only a single child per call will reap one and leave the other two as zombies, forever,
because no second signal is coming. The `WNOHANG` loop reaps until there is nothing
left, so it is correct no matter how many children one delivery represents. `WNOHANG`
is what makes the loop safe to end: the call that finds no waiting child returns `0`,
not a block, so the loop stops instead of hanging.

The flag `SA_NOCLDSTOP` in the handler's installation is worth knowing here: without
it, `SIGCHLD` is also sent when a child is merely *stopped* (by `SIGSTOP`), not only
when it ends. A reaper that only cares about finished children sets `SA_NOCLDSTOP` to
avoid being woken for stops it will not act on.

```quiz
id: wnohang-purpose
question: Why does a SIGCHLD handler call `waitpid` with `WNOHANG` in a loop rather than once?
options:
  - text: SIGCHLD does not queue, so one delivery can represent several finished children; the loop reaps them all without blocking.
    correct: true
    why: WNOHANG returns 0 when no child is waiting, so the loop drains every zombie and then stops.
  - text: "`WNOHANG` makes `waitpid` faster, and the loop retries on error."
    why: The reason is coalesced deliveries, not speed; the loop drains all children one delivery may stand for.
  - text: Without the loop, `waitpid` would block the handler forever.
    why: A plain blocking `waitpid` could block, but the real need is to reap multiple children per delivery.
  - text: The loop is only needed when children exit with different statuses.
    why: It is needed whenever two or more children can finish per delivery, regardless of status.
explain: Standard signals do not queue, so simultaneous child deaths collapse to one SIGCHLD. A `WNOHANG` loop reaps every waiting child in that single handler run; reaping once leaves the rest as zombies.
```

```quiz
id: errno-save-trace
question: Why does the SIGCHLD handler save `errno` on entry and restore it on exit?
options:
  - text: The handler can interrupt the main line between a call and its errno check; waitpid may overwrite errno, corrupting that check.
    correct: true
    why: A handler runs on the same thread at an arbitrary point, so it must leave errno exactly as it found it.
  - text: "`errno` is undefined inside a handler unless saved."
    why: "`errno` is readable; the issue is that `waitpid` changes it and the interrupted main line would see the wrong value."
  - text: Saving errno makes waitpid async-signal-safe.
    why: "`waitpid` is already async-signal-safe; saving errno protects the interrupted code, not waitpid."
  - text: It silences a compiler warning about errno.
    why: There is no such warning; the save is for correctness across the interruption.
explain: A handler interrupts the main line anywhere, including between a failing call and its `errno` test. Since `waitpid` sets `errno`, the handler restores the previous value so the main line's check is not corrupted.
```

## Build a reaper

```task
id: reaper
title: Reap every child in one SIGCHLD handler
goal: |
  In `~/lab/signals/reaper`, finish `spawn_and_reap` in `reap.c` (declared in
  `reap.h`). It installs a `SIGCHLD` handler that reaps with a `WNOHANG` `waitpid`
  loop, forks `n` children that each `_exit(0)`, waits until all are reaped, and
  returns the count, so `spawn_and_reap(4)` returns 4 and leaves no zombie. `cy-test`
  checks it for several sizes.
hints:
  - "Block `SIGCHLD` before forking, then `sigsuspend` until the count reaches `n`."
  - "In the handler: `while (waitpid(-1, nullptr, WNOHANG) > 0) reaped++;`."
  - "Reset `reaped` to 0 at the top so repeated calls are independent."
folder: /home/learner/lab/signals/reaper
setup: |
  mkdir -p /home/learner/lab/signals/reaper
  cd /home/learner/lab/signals/reaper
  [ -f reap.h ] || cat > reap.h <<'H'
  #ifndef REAP_H
  #define REAP_H
  int spawn_and_reap(int n);   /* fork n children, reap all via a SIGCHLD handler, return count */
  #endif
  H
  [ -f reap.c ] || cat > reap.c <<'C'
  #define _POSIX_C_SOURCE 200809L
  #include <signal.h>
  #include <sys/wait.h>
  #include <unistd.h>
  #include "reap.h"

  int spawn_and_reap(int n) {
      (void)n;
      return 0;   /* TODO: fork n children, reap all in a SIGCHLD handler, return count */
  }
  C
  [ -f main.c ] || cat > main.c <<'C'
  #include <stdio.h>
  #include "reap.h"

  int main(void) {
      printf("%d\n", spawn_and_reap(4));
      return 0;
  }
  C
checks:
  - name: it reaps every child
    run: |
      cy-test /home/learner/lab/signals/reaper <<'T'
      #include <cy/assert.h>
      #include "reap.h"
      CY_TEST(reaps_four) { CY_ASSERT_EQ(spawn_and_reap(4), 4); }
      CY_TEST(reaps_ten) { CY_ASSERT_EQ(spawn_and_reap(10), 10); }
      T
    expect: ok
solution: |
  cd /home/learner/lab/signals/reaper
  cat > reap.c <<'C'
  #define _POSIX_C_SOURCE 200809L
  #include <errno.h>
  #include <signal.h>
  #include <sys/wait.h>
  #include <unistd.h>
  #include "reap.h"

  static volatile sig_atomic_t reaped = 0;

  static void on_sigchld(int sig) {
      (void)sig;
      int saved = errno;
      while (waitpid(-1, nullptr, WNOHANG) > 0)
          reaped++;
      errno = saved;
  }

  int spawn_and_reap(int n) {
      reaped = 0;
      struct sigaction sa = {0};
      sa.sa_handler = on_sigchld;
      sigemptyset(&sa.sa_mask);
      sa.sa_flags = SA_RESTART;
      sigaction(SIGCHLD, &sa, nullptr);

      sigset_t block, old;
      sigemptyset(&block);
      sigaddset(&block, SIGCHLD);
      sigprocmask(SIG_BLOCK, &block, &old);

      for (int i = 0; i < n; i++) {
          pid_t pid = fork();
          if (pid == 0) _exit(0);
      }
      while (reaped < n)
          sigsuspend(&old);
      sigprocmask(SIG_SETMASK, &old, nullptr);
      return (int)reaped;
  }
  C
  cy-build .
```

````mistakes
Reap one child per handler call and the program looks right until several children die
together. This version reaps a single child and increments a counter, with no loop:

```c
static void on_sigchld(int sig) {
    (void)sig;
    waitpid(-1, nullptr, WNOHANG);   // reaps at most one: the bug
    reaped++;
}
```

Fork four children while `SIGCHLD` is blocked so they all finish and pile up, then
unblock. The collapsed single delivery runs the handler once:

```console
$ ./prog
handler reaped 1, 3 zombies were left
```

One child collected, three zombies stranded with no further signal to clean them up.
The fix is the `WNOHANG` loop: drain until `waitpid` returns `0`. Count the reaps
inside the loop, not once per handler call, because a handler call is not one child.
````
