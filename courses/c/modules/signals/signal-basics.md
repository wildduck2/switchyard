---
id: signal-basics
title: "Signals and dispositions"
summary: "A signal is an asynchronous notification the kernel delivers to a process. Set what happens when one arrives, and learn the default actions behind Ctrl-C and a segfault."
minutes: 16
objectives:
  - Describe a signal and name the common ones with their default actions
  - Set a disposition with sigaction, or ignore a signal with SIG_IGN
  - Send a signal to yourself with raise and read a flag a handler sets
sources:
  - title: "signal(7) manual page"
    url: https://man7.org/linux/man-pages/man7/signal.7.html
  - title: "The Linux Programming Interface"
    url: https://man7.org/tlpi/
  - title: "C reference: program support utilities"
    url: https://en.cppreference.com/w/c/program
resources:
  - title: "sigaction(2) manual page"
    url: https://man7.org/linux/man-pages/man2/sigaction.2.html
    kind: reference
    note: The full field and flag reference for the call the next lesson builds on.
---

Press <kbd>Ctrl</kbd>+<kbd>C</kbd> and a running program stops. Nothing in its code called
`exit`. The terminal turned the keystroke into a *signal*, an asynchronous notification the
kernel delivers to a process, and the process died because it had not arranged to do anything
else. A signal is how the system interrupts your program from the outside, for a user asking
it to quit, a child process finishing, a write to a closed pipe or an illegal memory access
the CPU trapped. This module is about taking control of that mechanism instead of being at its
mercy. This first lesson is the vocabulary, what a signal is, the handful you will meet, and
the three things you can tell the kernel to do when one arrives.

## What a signal is

A signal is a small integer with a name. The kernel, or another process, *raises* it against
your process, and at the next safe moment your program is interrupted to deal with it. It
carries no data beyond its number. `SIGINT` is 2, `SIGKILL` is 9 and `SIGSEGV` is 11. The names
live in `<signal.h>`, and you always use the name, never the bare number, because the numbers
are not identical across systems.

Signals are asynchronous, so one can arrive between any two machine instructions, not only
where your code is looking. That single fact is the source of everything delicate in this
module. A function the main program was halfway through can be suspended, a handler run, and
the function resumed, so the handler and the main line can touch the same memory at an
arbitrary point. Later lessons are about keeping that safe, and here, hold onto the idea that
delivery is out of your hands.

These are the ones worth knowing by name, with their numbers on Linux:

```text
SIGINT   2   Ctrl-C from the terminal: please stop
SIGQUIT  3   Ctrl-\ from the terminal: stop and dump core
SIGKILL  9   unconditional kill; cannot be caught or ignored
SIGSEGV 11   invalid memory access (the segfault)
SIGPIPE 13   wrote to a pipe with no reader
SIGTERM 15   the polite "terminate" that kill sends by default
SIGCHLD 17   a child process stopped or finished
SIGUSR1 10   free for your program to use as it likes
SIGSTOP 19   suspend the process; cannot be caught or ignored
SIGCONT 18   resume a suspended process
```

## Dispositions and default actions

What happens when a signal arrives is its *disposition*, a per-process setting you control.
There are three choices. The signal can run its *default action*, the built-in behaviour the
kernel applies when you have said nothing. It can be ignored, thrown away as if it never came.
Or it can run a *signal handler*, a function of yours the kernel calls.

The default action is not the same for every signal. Each one starts with one of these:

```text
Term   terminate the process              (SIGINT, SIGTERM, SIGPIPE, SIGALRM)
Core   terminate and write a core dump    (SIGQUIT, SIGSEGV, SIGABRT)
Ign    ignore the signal                  (SIGCHLD, SIGURG)
Stop   suspend the process                (SIGSTOP, SIGTSTP)
Cont   resume if stopped                  (SIGCONT)
```

So `SIGINT`'s default is `Term`, which is why an unprepared program dies on
<kbd>Ctrl</kbd>+<kbd>C</kbd>, while `SIGCHLD`'s default is `Ign`, which is why a program that
never waits for its children is not interrupted when they finish. You can watch the default
action by sending a process a signal it does not handle. `raise` sends a signal to the calling
process itself, as in this `main.c`:

```c
#include <signal.h>
#include <stdio.h>

int main(void) {
    printf("about to raise SIGTERM\n");
    fflush(stdout);
    raise(SIGTERM);            // default action for SIGTERM is Term
    printf("this line never runs\n");
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
about to raise SIGTERM
zsh: terminated  ./prog
$ echo "shell saw exit status $?"
shell saw exit status 143
```

The second `printf` never ran, because the default action terminated the process on the spot.
`zsh: terminated` is the shell reporting how the program died, and `143` is `128 + 15`, the
shell's convention for "killed by signal 15", which is `SIGTERM`. Bash prints `Terminated`
instead. A program that exits because of a signal does not return an ordinary exit code,
exactly as the children killed by a signal did in the [[processes]] module.

## Ignoring a signal

The simplest disposition to set is "ignore". The constant `SIG_IGN` names it, and the older,
simpler-looking `signal` call sets it. `signal` is part of standard C, so it needs no
feature-test macro:

```c
#include <signal.h>
#include <stdio.h>

int main(void) {
    signal(SIGINT, SIG_IGN);      // disposition: throw SIGINT away
    raise(SIGINT);                // nothing happens
    printf("still running; SIGINT was ignored\n");

    signal(SIGINT, SIG_DFL);      // SIG_DFL puts the default back
    printf("disposition restored to the default\n");
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
still running; SIGINT was ignored
disposition restored to the default
```

With `SIGINT` set to `SIG_IGN`, the `raise(SIGINT)` did nothing at all, because delivery found
the disposition "ignore" and discarded the signal. `SIG_DFL` is the matching constant for "the
default action", so the second `signal` call hands `SIGINT` back its original `Term`
behaviour. Two signals refuse every disposition but the default. `SIGKILL` and `SIGSTOP` can be
neither caught nor ignored, so there is always a way to kill or stop a process that it cannot
block.

## A first handler

The interesting disposition is a handler. Instead of `signal`, this module uses `sigaction`,
the modern call with well-defined behaviour, which the next lesson takes apart in full. It
needs the POSIX declarations, so each source that uses it opens with
`#define _POSIX_C_SOURCE 200809L` before the includes, the same feature-test macro the
[[processes]] module used for `setenv`. A handler is a `void` function taking the signal
number. The one correct thing for it to do, almost always, is set a flag that the main
program checks:

```c
#define _POSIX_C_SOURCE 200809L
#include <stdio.h>
#include <signal.h>

static volatile sig_atomic_t stop = 0;

static void on_sigint(int sig) {
    (void)sig;
    stop = 1;                      // the whole job of the handler
}

int main(void) {
    struct sigaction sa = {0};
    sa.sa_handler = on_sigint;
    sigemptyset(&sa.sa_mask);
    sa.sa_flags = 0;
    sigaction(SIGINT, &sa, nullptr);

    long ticks = 0;
    while (!stop) {
        ticks++;
        if (ticks == 3)
            raise(SIGINT);         // stands in for the user pressing Ctrl-C
    }
    printf("main loop ran %ld times, then the handler set stop\n", ticks);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
main loop ran 3 times, then the handler set stop
```

The loop runs, and on the third turn `raise(SIGINT)` delivers the signal. The kernel suspends
the loop, calls `on_sigint`, which sets `stop` to 1, and returns to the loop, whose next
condition check sees the flag and ends. The handler did not print and did not exit. It set one
variable, and the main line did the rest. That division of labour, where the handler flips a
flag and the main loop reacts, is the backbone of correct signal code, and the next three
lessons are about why the flag has the strange type `volatile sig_atomic_t` and why the handler
must do so little. For now, read `volatile sig_atomic_t` as "a variable it is safe to set in a
handler and read in `main`".

A real program would reach this handler from an actual <kbd>Ctrl</kbd>+<kbd>C</kbd>. The
lesson uses `raise` so that it, and its graders, terminate on their own instead of waiting for
a key that never comes. To send a signal to a different process you use `kill(pid, sig)`,
despite its alarming name. `kill(pid, SIGTERM)` asks process `pid` to terminate, and
`kill(pid, SIGUSR1)` sends it your own user signal.

```quiz
id: disposition-choices
question: What are the three dispositions a signal can have?
options:
  - text: Run the default action, be ignored, or run a handler you installed.
    correct: true
    why: Those are exactly the three, and the disposition is per-process and yours to set.
  - text: Blocked, pending, or delivered.
    why: Those describe a signal's delivery state, covered later, not its disposition.
  - text: Synchronous, asynchronous, or real-time.
    why: Those classify kinds of signals, not what happens when one is delivered.
  - text: Caught, thrown, or rethrown.
    why: That is exception vocabulary from other languages, and signals are not exceptions.
explain: "A signal's disposition is one of three things, the default action, ignore or a handler function. SIG_DFL and SIG_IGN name the first two."
```

```quiz
id: default-action-trace
question: "A program sets no disposition and calls `raise(SIGQUIT)`. `SIGQUIT`'s default action is `Core`. What happens?"
options:
  - text: The process terminates and may write a core dump, and code after the raise does not run.
    correct: true
    why: "`Core` terminates the process like `Term` and also dumps core when the core size limit allows it, so execution does not continue past the raise."
  - text: The raise returns and the next line runs, because no handler was installed.
    why: With no handler, the default action runs, and `SIGQUIT`'s default terminates the process.
  - text: Nothing happens, because SIGQUIT is ignored by default.
    why: "`SIGQUIT`'s default is `Core`, not `Ign`, and `SIGCHLD` is the one ignored by default."
  - text: The compiler rejects raise(SIGQUIT) as undefined behaviour.
    why: "`raise` is valid standard C, and the behaviour at run time is the signal's default action."
explain: "With no handler and no ignore, a signal runs its default action. `SIGQUIT`'s is `Core`, which terminates the process and dumps core, so the line after the raise is never reached."
```

## Count your own signals

```task
id: count-sigusr1
title: Install a handler that counts SIGUSR1
goal: |
  In `~/lab/signals/counter`, write `main.c` that installs a handler for `SIGUSR1`
  with `sigaction`, then raises `SIGUSR1` five times and prints exactly:

  ```
  caught 5
  ```

  The handler must only increment a `volatile sig_atomic_t` counter, and `main` prints it
  after the five `raise` calls. Build and run it with `cy-run`.
hints:
  - "Open the file with `#define _POSIX_C_SOURCE 200809L` so that `sigaction` is declared."
  - "The handler takes an `int` and returns `void`, and it increments a file-scope `volatile sig_atomic_t`."
  - "A `for` loop of five `raise(SIGUSR1);` calls, then `printf(\"caught %d\\n\", (int)count);`."
folder: /home/learner/lab/signals/counter
setup: |
  mkdir -p /home/learner/lab/signals/counter
  cd /home/learner/lab/signals/counter
  [ -f main.c ] || cat > main.c <<'C'
  #define _POSIX_C_SOURCE 200809L
  #include <stdio.h>
  #include <signal.h>

  int main(void) {
      /* TODO: install a SIGUSR1 handler that counts, raise it 5 times,
         then print: caught 5 */
      printf("caught 0\n");
      return 0;
  }
  C
checks:
  - name: it counts five SIGUSR1 deliveries
    run: cy-run /home/learner/lab/signals/counter
    expect: "caught 5"
solution: |
  cd /home/learner/lab/signals/counter
  cat > main.c <<'C'
  #define _POSIX_C_SOURCE 200809L
  #include <stdio.h>
  #include <signal.h>

  static volatile sig_atomic_t count = 0;

  static void on_sigusr1(int sig) {
      (void)sig;
      count++;
  }

  int main(void) {
      struct sigaction sa = {0};
      sa.sa_handler = on_sigusr1;
      sigemptyset(&sa.sa_mask);
      sa.sa_flags = SA_RESTART;
      sigaction(SIGUSR1, &sa, nullptr);

      for (int i = 0; i < 5; i++)
          raise(SIGUSR1);

      printf("caught %d\n", (int)count);
      return 0;
  }
  C
  cy-build .
```

````mistakes
The handler's type is exact, a `void` return and one `int` parameter. Write it to take no
arguments, and the assignment to `sa_handler` does not even compile, because the field is a
pointer to a function of an `int`. `badhandler.c` makes that mistake:

```c
#define _POSIX_C_SOURCE 200809L
#include <signal.h>

static void on_sigint(void) { }   /* wrong: no int parameter */

int main(void) {
    struct sigaction sa = {0};
    sa.sa_handler = on_sigint;     // incompatible pointer type
    sigemptyset(&sa.sa_mask);
    sigaction(SIGINT, &sa, nullptr);
    return 0;
}
```

GCC spells it out, with notes that point at both declarations:

```console
$ gcc -std=c23 -Wall -Wextra badhandler.c -o prog
badhandler.c: In function 'main':
badhandler.c:8:19: error: assignment to '__sighandler_t' {aka 'void (*)(int)'} from incompatible pointer type 'void (*)(void)' [-Wincompatible-pointer-types]
    8 |     sa.sa_handler = on_sigint;     // incompatible pointer type
      |                   ^
badhandler.c:4:13: note: 'on_sigint' declared here
    4 | static void on_sigint(void) { }   /* wrong: no int parameter */
      |             ^~~~~~~~~
In file included from badhandler.c:2:
/usr/include/signal.h:72:16: note: '__sighandler_t' declared here
   72 | typedef void (*__sighandler_t) (int);
      |                ^~~~~~~~~~~~~~
```

Since GCC 14 this is an error by default, not a warning. Clang rejects the same line, naming
the diagnostic differently and showing both types:

```console
$ clang -std=c23 -Wall -Wextra badhandler.c -o prog
badhandler.c:8:19: error: incompatible function pointer types assigning to '__sighandler_t' (aka 'void (*)(int)') from 'void (void)' [-Wincompatible-function-pointer-types]
    8 |     sa.sa_handler = on_sigint;     // incompatible pointer type
      |                   ^ ~~~~~~~~~
1 error generated.
```

Give the handler the signature `void on_sigint(int sig)`, even when you ignore the number with
`(void)sig;`. The kernel always passes the signal, so a handler that serves several signals
can switch on it.
````
