---
id: sigaction
title: "sigaction"
summary: "Install a handler with sigaction, control the mask that blocks signals while it runs, and use SA_RESTART to decide whether an interrupted system call fails or resumes."
minutes: 18
objectives:
  - Install a handler with sigaction and name its three fields
  - Block other signals during a handler with sa_mask
  - Choose whether an interrupted system call restarts with SA_RESTART
sources:
  - title: "sigaction(2) manual page"
    url: https://man7.org/linux/man-pages/man2/sigaction.2.html
  - title: "The Linux Programming Interface"
    url: https://man7.org/tlpi/
  - title: "signal(2) manual page"
    url: https://man7.org/linux/man-pages/man2/signal.2.html
resources:
  - title: "Modern C, 3rd edition"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
    kind: book
    note: Its signals section on why sigaction is preferred over the standard signal call.
---

The last lesson installed a handler and moved on. This one stops on the call that did it,
because the handler is only as correct as the way it was installed. There are two ways to set
a handler, the old `signal` and the modern `sigaction`. They look similar, but `signal`'s
exact behaviour was left loose by history. On some systems it reset the disposition to the
default the moment the handler ran, on others it did not, and whether an interrupted system
call resumed was equally unspecified. `sigaction` was added to pin all of that down.
Everything the rest of the module relies on, blocking, restarting and extra information, is a
field in the struct it takes, so learning the struct is learning what a handler can be told to
do.

## The struct

`sigaction` takes a signal, a pointer to a `struct sigaction` describing the new
disposition, and a pointer to one it fills with the old disposition, or `nullptr` when you do
not want it back. The struct has three fields that matter here. This is a simplified view,
because glibc's real definition also holds `sa_sigaction` in a union with `sa_handler`:

```c
struct sigaction {
    void     (*sa_handler)(int);    // the handler, or SIG_IGN / SIG_DFL
    sigset_t   sa_mask;             // extra signals blocked while it runs
    int        sa_flags;            // options, OR'd together
};
```

`sa_handler` is the function, exactly as in the last lesson. `sa_mask` is a *signal set*, a
bitmask of signals, and names signals to block for the duration of the handler so that they
cannot interrupt it. `sa_flags` is a set of option bits. You build a signal set with
`sigemptyset` to clear it and `sigaddset` to add one signal, and you must initialise `sa_mask`
even when you want it empty, because leaving it as whatever was on the stack would block a
random assortment of signals. The `{0}` initialiser plus `sigemptyset` is the habit that keeps
that correct:

```c
struct sigaction sa = {0};
sa.sa_handler = on_sigint;
sigemptyset(&sa.sa_mask);           // no extra signals blocked in the handler
sa.sa_flags = 0;
sigaction(SIGINT, &sa, nullptr);
```

## sa_mask blocks signals during the handler

While a handler runs, the signal it handles is automatically blocked, so the same signal
cannot re-enter its own handler. `sa_mask` adds other signals to that block. In this `main.c`
a `SIGUSR1` handler names `SIGUSR2` in its mask and then raises `SIGUSR2` from inside itself.
Because `SIGUSR2` is blocked for the length of the handler, its delivery waits until the
handler returns:

```c
#define _POSIX_C_SOURCE 200809L
#include <signal.h>
#include <unistd.h>

#define SAY(s) write(STDOUT_FILENO, s, sizeof(s) - 1)

static void on_usr2(int sig) {
    (void)sig;
    SAY("  usr2 handler\n");
}

static void on_usr1(int sig) {
    (void)sig;
    SAY("enter usr1 handler\n");
    raise(SIGUSR2);                  // blocked by sa_mask; delivery deferred
    SAY("leave usr1 handler\n");
}

int main(void) {
    struct sigaction s2 = {0};
    s2.sa_handler = on_usr2;
    sigemptyset(&s2.sa_mask);
    sigaction(SIGUSR2, &s2, nullptr);

    struct sigaction s1 = {0};
    s1.sa_handler = on_usr1;
    sigemptyset(&s1.sa_mask);
    sigaddset(&s1.sa_mask, SIGUSR2); // block SIGUSR2 while on_usr1 runs
    sigaction(SIGUSR1, &s1, nullptr);

    raise(SIGUSR1);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
enter usr1 handler
leave usr1 handler
  usr2 handler
```

The order is what matters. `on_usr1` runs start to finish, `enter` then `leave`, and only then
does `on_usr2` run. The `raise(SIGUSR2)` in the middle did not nest a second handler inside the
first, because `sa_mask` had `SIGUSR2` blocked for the length of `on_usr1`. The signal stayed
pending until the handler returned and the block lifted. The `SAY` macro writes a string
literal with `write`, whose length `sizeof(s) - 1` is known at compile time, and the next
lesson explains why a handler uses `write` and not `printf`. `sa_mask` is how you make a
handler atomic with respect to the signals that would corrupt it. Name them, and they wait
outside the door until it is done.

## SA_RESTART and interrupted system calls

This is the flag you will reach for most. When a signal is delivered while the process is
blocked inside a slow system call, such as a `read` waiting for input, the kernel runs the
handler and then has a choice. It can fail the call with the error `EINTR`, "interrupted
system call", or restart it as if nothing happened. `sa_flags` decides. Without `SA_RESTART`,
the call fails and you must cope with `EINTR`, and with it, the kernel restarts the call for
you.

This `main.c` blocks in `read` on an empty pipe. A one-second `alarm` schedules `SIGALRM`, and
its handler writes one byte into the pipe. Whether the `read` sees that byte or fails with
`EINTR` depends entirely on the flag, which the program takes from its argument:

```c
#define _POSIX_C_SOURCE 200809L
#include <stdio.h>
#include <string.h>
#include <errno.h>
#include <signal.h>
#include <unistd.h>

static int pipefd[2];

static void on_alarm(int sig) {
    (void)sig;
    char byte = 'A';
    write(pipefd[1], &byte, 1);   // feed the blocked read
}

int main(int argc, char **argv) {
    int restart = (argc > 1 && strcmp(argv[1], "restart") == 0);
    pipe(pipefd);

    struct sigaction sa = {0};
    sa.sa_handler = on_alarm;
    sigemptyset(&sa.sa_mask);
    sa.sa_flags = restart ? SA_RESTART : 0;
    sigaction(SIGALRM, &sa, nullptr);

    alarm(1);                     // SIGALRM in one second, while read blocks
    char buf;
    ssize_t n = read(pipefd[0], &buf, 1);
    if (n < 0)
        printf("read returned -1, errno=%s\n", strerror(errno));
    else
        printf("read returned %zd byte, got '%c'\n", n, buf);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
read returned -1, errno=Interrupted system call
$ ./prog restart
read returned 1 byte, got 'A'
```

Same code, same signal, opposite outcome. Without the flag, `SIGALRM` interrupts the `read`,
which returns `-1` with `errno` set to `EINTR` even though the handler had just put a byte in
the pipe. The byte is still there, but the `read` gave up before looking again. With
`SA_RESTART`, the kernel ran the `read` again after the handler, and the second attempt found
the byte. Not every call is restartable even with the flag. Some, like `poll`, always return
`EINTR`, so robust code often still checks for `EINTR` and loops. But `SA_RESTART` removes the
surprise from the common calls, and a handler that only sets a flag almost always wants it.

Two more flags are worth naming. `SA_SIGINFO` changes the handler's signature to receive a
`siginfo_t` with details such as the sending process, and you then set `sa.sa_sigaction`
instead of `sa.sa_handler`. `SA_NOCLDSTOP`, used with `SIGCHLD`, asks not to be notified
merely because a child stopped, only when one ends, which the reaping lesson uses.

```quiz
id: sigaction-fields
question: What does the `sa_mask` field of a `struct sigaction` control?
options:
  - text: The extra signals blocked for the duration of the handler, on top of the handled signal itself.
    correct: true
    why: "`sa_mask` names signals to block while the handler runs, so they cannot interrupt it."
  - text: Which signals the handler is installed for.
    why: The first argument to `sigaction` names the signal, and `sa_mask` is about blocking during the handler.
  - text: The exit status the process returns when the signal fires.
    why: "`sa_mask` has nothing to do with exit status. It is a set of signals to block."
  - text: Whether the signal is ignored or handled.
    why: That is `sa_handler`, set to `SIG_IGN` or `SIG_DFL` or a function, not `sa_mask`.
explain: "`sa_mask` is a signal set blocked while the handler runs, in addition to the handled signal, which is always blocked automatically. Name there any signal whose handler would corrupt this one."
```

```quiz
id: sa-restart-trace
question: "A handler is installed with `sa_flags = 0` (no `SA_RESTART`). A signal arrives while the process is blocked in `read`. The handler returns normally. What does `read` do?"
options:
  - text: "Returns -1 with errno set to EINTR, and the program must handle the interruption."
    correct: true
    why: Without SA_RESTART, a slow call interrupted by a handled signal fails with EINTR.
  - text: Restarts automatically and returns the data once it arrives.
    why: That is the SA_RESTART behaviour, and without the flag the call fails with EINTR.
  - text: Returns 0, signalling end of file.
    why: "0 means end of file, a different condition, and an interrupted read returns -1 with EINTR."
  - text: Blocks forever, because the handler consumed the wake-up.
    why: The call returns promptly with -1 and EINTR, and it does not hang.
explain: Without SA_RESTART, a system call interrupted by a delivered signal returns -1 and sets errno to EINTR. With the flag, the kernel restarts the call instead.
```

## Make the read survive the signal

```task
id: restart-read
title: Keep a read alive across a signal with SA_RESTART
goal: |
  `~/lab/signals/restart` has a program that blocks in `read` on a pipe while a
  one-second `alarm` fires `SIGALRM`, whose handler writes a byte into the pipe. As shipped it
  installs the handler with `sa_flags = 0`, so the `read` fails and it prints a failure line.
  Change the installation so that the `read` restarts and the program prints exactly:

  ```
  read survived, got 'A'
  ```
hints:
  - "The only change is the handler's `sa_flags`."
  - "`SA_RESTART` tells the kernel to restart an interrupted system call."
  - "Leave the handler and the pipe alone, because the flag is the whole fix."
folder: /home/learner/lab/signals/restart
setup: |
  mkdir -p /home/learner/lab/signals/restart
  cd /home/learner/lab/signals/restart
  [ -f main.c ] || cat > main.c <<'C'
  #define _POSIX_C_SOURCE 200809L
  #include <stdio.h>
  #include <errno.h>
  #include <string.h>
  #include <signal.h>
  #include <unistd.h>

  static int pipefd[2];
  static void on_alarm(int sig) { (void)sig; char b = 'A'; write(pipefd[1], &b, 1); }

  int main(void) {
      pipe(pipefd);
      struct sigaction sa = {0};
      sa.sa_handler = on_alarm;
      sigemptyset(&sa.sa_mask);
      sa.sa_flags = 0;               /* TODO: make the read restart */
      sigaction(SIGALRM, &sa, nullptr);
      alarm(1);
      char buf;
      ssize_t n = read(pipefd[0], &buf, 1);
      if (n < 0) printf("read failed: %s\n", strerror(errno));
      else printf("read survived, got '%c'\n", buf);
      return 0;
  }
  C
checks:
  - name: the read restarts and reads the byte
    run: cy-run /home/learner/lab/signals/restart
    expect: "read survived, got 'A'"
solution: |
  cd /home/learner/lab/signals/restart
  cat > main.c <<'C'
  #define _POSIX_C_SOURCE 200809L
  #include <stdio.h>
  #include <errno.h>
  #include <string.h>
  #include <signal.h>
  #include <unistd.h>

  static int pipefd[2];
  static void on_alarm(int sig) { (void)sig; char b = 'A'; write(pipefd[1], &b, 1); }

  int main(void) {
      pipe(pipefd);
      struct sigaction sa = {0};
      sa.sa_handler = on_alarm;
      sigemptyset(&sa.sa_mask);
      sa.sa_flags = SA_RESTART;
      sigaction(SIGALRM, &sa, nullptr);
      alarm(1);
      char buf;
      ssize_t n = read(pipefd[0], &buf, 1);
      if (n < 0) printf("read failed: %s\n", strerror(errno));
      else printf("read survived, got '%c'\n", buf);
      return 0;
  }
  C
  cy-build .
```

````mistakes
The bug behind this lesson is a `read`, a `recv` or a `wait` that fails for no reason the
caller can see, intermittently, only when a signal happened to land during it. The task's
starter program, before your fix, shows it exactly:

```console
$ cy-run ~/lab/signals/restart
read failed: Interrupted system call
```

A programmer who assumes `read` either returns data or blocks forever never checks for
`EINTR`, treats the `-1` as a fatal error, and ships code that breaks the first time a
`SIGCHLD` or a window-resize `SIGWINCH` arrives mid-read. Either install your handlers with
`SA_RESTART`, or wrap the call in a loop that retries on `EINTR`. Do not pretend a signal
cannot arrive during a blocking call, because that is precisely when it does.
````
