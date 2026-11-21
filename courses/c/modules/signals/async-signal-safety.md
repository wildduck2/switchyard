---
id: async-signal-safety
title: "Async-signal safety"
summary: "A handler can interrupt your program anywhere, so it may call only async-signal-safe functions and share data only through a volatile sig_atomic_t flag."
minutes: 17
objectives:
  - Explain why a handler may call only async-signal-safe functions
  - Use write instead of printf to produce output from a handler
  - Share state with a volatile sig_atomic_t flag and say why both qualifiers matter
sources:
  - title: "signal-safety(7) manual page"
    url: https://man7.org/linux/man-pages/man7/signal-safety.7.html
  - title: "The Linux Programming Interface"
    url: https://man7.org/tlpi/
  - title: "C reference: atomic and volatile sig_atomic_t"
    url: https://en.cppreference.com/w/c/program
resources:
  - title: "SEI CERT C: SIG30-C, call only asynchronous-safe functions within signal handlers"
    url: https://wiki.sei.cmu.edu/confluence/display/c/SIG30-C.+Call+only+asynchronous-safe+functions+within+signal+handlers
    kind: reference
    note: The rule and its exceptions, with examples of what goes wrong.
---

A signal arrives between two instructions you did not choose. Your program could be anywhere,
halfway through `malloc`, holding the lock `printf` takes to serialise output, or in the middle
of updating a linked list. The handler runs on the same thread, borrowing the stack, and then
the interrupted code resumes expecting the world untouched. This is *reentrancy*, where the
handler re-enters code the main line was already inside. If the handler calls a function that
was not written to survive being entered twice, it corrupts the data that function was midway
through, and the bug appears once in ten thousand runs where no debugger can hold it. The
defence is a short list of rules, and they are strict because the failure is so rare and so
total.

## The async-signal-safe list

A function is *async-signal-safe* when it is safe to call from a signal handler. It touches
no global state a caller could be midway through updating, and takes no lock a caller could
already hold. POSIX publishes the exact list, and the Linux manual page `signal-safety(7)`
repeats it. The ones you will want are on it:

```text
safe to call in a handler:   write  read  _exit  signal  sigaction
                             sigprocmask  kill  raise  waitpid  (and ~180 more)

NOT safe:                     printf  fprintf  sprintf  malloc  free
                             exit  (runs atexit handlers)  most of <stdio.h>
```

The dangerous ones are the familiar ones. `printf` is unsafe because it holds a lock and
writes into a shared buffer, so a handler that calls `printf` while the main line is also in
`printf` can deadlock on that lock or interleave into one garbled line. `malloc` and `free`
keep a global heap structure that is briefly inconsistent during a call, and a handler
allocating while the main line allocates can leave the heap corrupt. `exit` is unsafe because
it runs the program's `atexit` handlers and flushes `stdio`, which is arbitrary work. Its blunt
cousin `_exit` ends the process immediately without any of that, and it is safe.

## Output from a handler: write, not printf

When a handler must say something, it uses `write`, the raw system call, which takes a file
descriptor, a buffer and a length, and is async-signal-safe. Descriptor 1 is standard output.
The length of a string literal is known at compile time, so a tiny macro avoids computing it
at run time, as in this `main.c`:

```c
#define _POSIX_C_SOURCE 200809L
#include <stdio.h>
#include <signal.h>
#include <unistd.h>

#define SAY(s) write(STDOUT_FILENO, s, sizeof(s) - 1)

static volatile sig_atomic_t got_sigint = 0;

static void on_sigint(int sig) {
    (void)sig;
    SAY("[handler] caught SIGINT\n");   // write() is async-signal-safe
    got_sigint = 1;                     // and set the flag for main
}

int main(void) {
    struct sigaction sa = {0};
    sa.sa_handler = on_sigint;
    sigemptyset(&sa.sa_mask);
    sa.sa_flags = SA_RESTART;
    sigaction(SIGINT, &sa, nullptr);

    printf("working\n");
    fflush(stdout);                     // flush stdio before the signal
    raise(SIGINT);
    printf("flag seen in main: got_sigint=%d\n", (int)got_sigint);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
working
[handler] caught SIGINT
flag seen in main: got_sigint=1
```

The handler wrote its line with `write` and set `got_sigint`, and `main` read the flag
afterward. The `fflush(stdout)` before the `raise` matters. `printf` buffers, and mixing
buffered `stdio` output with the handler's unbuffered `write` would otherwise put them out of
order. Flushing empties the buffer so that the two do not collide. Even so, the real rule is
the one the handler follows. The main line does the `printf`, and the handler does only
`write`. Build this at `-O2` on Ubuntu, and GCC also warns that `write`'s return value is
ignored, because the default `_FORTIFY_SOURCE` marks it `warn_unused_result`. A handler has
nowhere useful to report a failed `write`, so casting the call to `(void)` is not enough to
silence it, and the honest fix is to store the result in a variable you then ignore.

## The flag: volatile sig_atomic_t

The flag `got_sigint` has a deliberate type, `volatile sig_atomic_t`, and both parts earn their
place. `sig_atomic_t` is an integer type the standard guarantees can be read or written in one
uninterruptible step, so a signal can never land in the middle of the access and leave
half-written bits. A plain `int` is usually atomic in practice, but not promised to be, and
`sig_atomic_t` is the promise.

`volatile` tells the compiler the variable can change behind its back, outside the visible
flow of the code, so it must load it from memory every time instead of keeping it in a
register. Leave `volatile` off, and an optimiser is free to assume that a loop that never
writes the flag never sees it change, and to hoist the check out of the loop. The loop then
spins forever on a stale value even after the handler sets the real one. This is not
hypothetical. It is what GCC does at `-O2`, and the Mistakes box below shows the program
hanging because of it. The two qualifiers answer two different questions. `sig_atomic_t` makes
the access indivisible, and `volatile` makes it visible.

A handler, then, does two things and no more. It may `write`, and it sets a
`volatile sig_atomic_t` flag. Everything else, the decision, the output and the cleanup,
belongs to the main line, which reads the flag when it is ready.

```quiz
id: why-write-not-printf
question: Why must a signal handler use `write` rather than `printf` to produce output?
options:
  - text: "`printf` is not async-signal-safe: it holds a lock and uses a shared buffer, so a handler interrupting it can deadlock or corrupt output."
    correct: true
    why: write is a raw async-signal-safe system call, and printf's lock and buffer are exactly what reentrancy breaks.
  - text: "`printf` cannot print inside a handler at all, because the compiler forbids it."
    why: It compiles and often appears to work. The danger is intermittent corruption and deadlock at run time.
  - text: "`write` is faster, which handlers require."
    why: Speed is not the issue, safety under reentrancy is, and write is chosen because it is async-signal-safe.
  - text: "`printf` needs a FILE* that handlers do not have."
    why: "`stdout` is available. The problem is that `printf` is not safe to re-enter."
explain: "`printf` takes a lock and writes a shared buffer. A handler that interrupts the main line mid-`printf` and calls `printf` can deadlock on that lock or garble the buffer. `write` is on the async-signal-safe list."
```

```quiz
id: volatile-trace
question: "A global `int done = 0;` is set by a handler, and `main` loops `while (!done) { }`. Built with `gcc -O2`, the program never exits even after the signal fires. Why?"
options:
  - text: "`done` is not `volatile`, so the optimiser cached it in a register and the loop never reloads the updated value."
    correct: true
    why: Without volatile the compiler may hoist the load out of the loop, spinning on a stale value forever.
  - text: The handler never ran.
    why: The handler ran and set memory, but the loop never reads it again because the load was optimised away.
  - text: "`SIGKILL` cannot be caught, so the flag stayed 0."
    why: The scenario is an ordinary catchable signal. The flag was set, but the loop did not observe it.
  - text: "`-O2` disables signal handlers."
    why: Optimisation does not disable handlers. It legally kept a non-volatile variable in a register.
explain: Without `volatile`, the compiler may assume a variable a loop never writes cannot change and read it once into a register. Declaring the flag `volatile sig_atomic_t` forces a reload each turn.
```

## A reentrancy-safe counter

```task
id: safe-counter
title: Count signals with a handler that is safe to re-enter
goal: |
  In `~/lab/signals/safe`, finish `catch_n` in `safe.c`, declared in `safe.h`. It
  installs a `SIGUSR1` handler, raises `SIGUSR1` `k` times, and returns how many the
  handler counted, so `catch_n(5)` returns 5. The shared counter must be declared
  `volatile sig_atomic_t`, the type that is safe to touch from a handler, and the
  handler must do nothing but increment it.
hints:
  - "Declare the counter at file scope as `volatile sig_atomic_t count`."
  - "Reset `count` to 0 at the top of `catch_n` so that repeated calls are independent."
  - "Install with `sigaction`, then `for (int i = 0; i < k; i++) raise(SIGUSR1);`."
folder: /home/learner/lab/signals/safe
setup: |
  mkdir -p /home/learner/lab/signals/safe
  cd /home/learner/lab/signals/safe
  [ -f safe.h ] || cat > safe.h <<'H'
  #ifndef SAFE_H
  #define SAFE_H
  int catch_n(int k);   /* install a SIGUSR1 handler, raise it k times, return the count */
  #endif
  H
  [ -f safe.c ] || cat > safe.c <<'C'
  #define _POSIX_C_SOURCE 200809L
  #include <signal.h>
  #include "safe.h"

  int catch_n(int k) {
      (void)k;
      return 0;   /* TODO: count k deliveries of SIGUSR1 with a handler-safe flag */
  }
  C
  [ -f main.c ] || cat > main.c <<'C'
  #include <stdio.h>
  #include "safe.h"

  int main(void) {
      printf("%d\n", catch_n(5));
      return 0;
  }
  C
checks:
  - name: the counter sees every SIGUSR1
    run: |
      cy-test /home/learner/lab/signals/safe <<'T'
      #include <cy/assert.h>
      #include "safe.h"
      CY_TEST(counts_five) { CY_ASSERT_EQ(catch_n(5), 5); }
      CY_TEST(counts_again) { CY_ASSERT_EQ(catch_n(9), 9); }
      T
    expect: ok
  - name: the shared flag is a volatile sig_atomic_t
    run: grep -c 'volatile sig_atomic_t' /home/learner/lab/signals/safe/safe.c
    expect: "1"
solution: |
  cd /home/learner/lab/signals/safe
  cat > safe.c <<'C'
  #define _POSIX_C_SOURCE 200809L
  #include <signal.h>
  #include "safe.h"

  static volatile sig_atomic_t count = 0;

  static void on_sigusr1(int sig) {
      (void)sig;
      count++;
  }

  int catch_n(int k) {
      count = 0;
      struct sigaction sa = {0};
      sa.sa_handler = on_sigusr1;
      sigemptyset(&sa.sa_mask);
      sa.sa_flags = SA_RESTART;
      sigaction(SIGUSR1, &sa, nullptr);
      for (int i = 0; i < k; i++)
          raise(SIGUSR1);
      return (int)count;
  }
  C
  cy-build .
```

````mistakes
Drop the `volatile`, and the program is correct at `-O0` and broken at `-O2`, which is the
worst way for a bug to behave. It passes every test you run by hand and fails in the optimised
build you ship. In `stale.c`, a plain `int done` is set by an alarm handler while `main` loops
on it:

```c
#define _POSIX_C_SOURCE 200809L
#include <signal.h>
#include <stdio.h>
#include <unistd.h>

static int done = 0;                   /* wrong: neither volatile nor sig_atomic_t */

static void on_alarm(int sig) {
    (void)sig;
    done = 1;
}

int main(void) {
    struct sigaction sa = {0};
    sa.sa_handler = on_alarm;
    sigemptyset(&sa.sa_mask);
    sigaction(SIGALRM, &sa, nullptr);
    alarm(1);                          /* SIGALRM in one second */
    while (!done) { }                  /* at -O2 this reads done only once */
    printf("done\n");
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra stale.c -o stale
$ timeout 3 ./stale
done
$ gcc -std=c23 -O2 -Wall -Wextra stale.c -o stale
$ timeout 3 ./stale
$ echo "exit=$?"
exit=124
```

At `-O0` the alarm fires after a second and the loop ends. At `-O2` the program hangs, and exit
124 is `timeout` killing a process that never finished. The assembly shows why. This is the
Arm64 output, filtered to the lines that touch `done`:

```console
$ gcc -std=c23 -O2 -S -o - stale.c | grep -E 'lo12:.LANCHOR0\]|cbz|^\.L5:|b\s+\.L5'
	str	w1, [x0, #:lo12:.LANCHOR0]
	ldr	w0, [x0, #:lo12:.LANCHOR0]
	cbz	w0, .L5
.L5:
	b	.L5
```

The `str` is the handler storing 1. In `main`, the `ldr` reads `done` once, `cbz` jumps to
`.L5` when it is 0, and `.L5` is a branch to itself, forever. The loop never reads `done` again.
The same program with `static volatile sig_atomic_t done` prints `done` and exits after the
second. The compiler did nothing wrong. It optimised a variable you promised was ordinary, and
the fix is to stop promising that, with `volatile`.
````
