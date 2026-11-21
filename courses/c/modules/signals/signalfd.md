---
id: signalfd
title: "signalfd and the self-pipe"
summary: "Turn a signal into a readable file descriptor so an event loop can wait on it: the portable self-pipe trick, and Linux's signalfd that needs no handler at all."
minutes: 18
objectives:
  - Explain why an event loop wants signals as a readable file descriptor
  - Deliver signals to a loop with the self-pipe trick
  - Read signals as events from a signalfd without a handler
sources:
  - title: "signalfd(2) manual page"
    url: https://man7.org/linux/man-pages/man2/signalfd.2.html
  - title: "The Linux Programming Interface"
    url: https://man7.org/tlpi/
  - title: "pipe(2) manual page"
    url: https://man7.org/linux/man-pages/man2/pipe.2.html
resources:
  - title: "signal-safety(7) manual page"
    url: https://man7.org/linux/man-pages/man7/signal-safety.7.html
    kind: reference
    note: Confirms write is async-signal-safe, which is what makes the self-pipe handler legal.
---

A handler is an interruption. It fires on its own schedule, in the middle of whatever the
program was doing, and all it may safely do is set a flag or write a byte. A real program is
usually built the other way around, as an *event loop* that waits for file descriptors to
become readable, such as a socket with data or input on a terminal, and handles each in turn on
its own terms. Signals do not fit that shape, because they arrive as interruptions, not as a
readable descriptor the loop can wait on alongside the others. This lesson closes that gap two
ways. The self-pipe trick turns a signal into bytes on a pipe the loop can read, and
`signalfd` is Linux's purpose-built version that skips the handler entirely. Either way the
point is the same. A signal becomes a file descriptor, and a file descriptor is something an
event loop already knows how to wait on.

## The self-pipe trick

The idea is small. Make a pipe. The handler's only job is to `write` one byte into the write
end, which is async-signal-safe and so legal in a handler. The read end becomes an ordinary
readable file descriptor, and when a byte appears, a signal happened. An event loop waits on
that read end the way it waits on any other input, and reads the byte to learn of the signal,
as in this `main.c`:

```c
#define _POSIX_C_SOURCE 200809L
#include <stdio.h>
#include <signal.h>
#include <unistd.h>
#include <fcntl.h>

static int pfd[2];

static void on_sig(int sig) {
    char c = (char)sig;
    write(pfd[1], &c, 1);                     // the whole handler
}

int main(void) {
    pipe(pfd);
    fcntl(pfd[1], F_SETFL, O_NONBLOCK);       // never block the handler

    struct sigaction sa = {0};
    sa.sa_handler = on_sig;
    sigemptyset(&sa.sa_mask);
    sa.sa_flags = SA_RESTART;
    sigaction(SIGUSR1, &sa, nullptr);
    sigaction(SIGUSR2, &sa, nullptr);

    raise(SIGUSR1);
    raise(SIGUSR2);

    for (int i = 0; i < 2; i++) {
        unsigned char c;
        read(pfd[0], &c, 1);                  // what an event loop would wait on
        printf("event: signal %d\n", c);
    }
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
event: signal 10
event: signal 12
```

`SIGUSR1` is 10 and `SIGUSR2` is 12, and the loop read them back as two events in the order
they were raised. The handler passed the signal number through the pipe by writing it as the
byte, so the loop learns which signal fired, not merely that one did. Two details make this
safe in production. The write end is set `O_NONBLOCK`, so if the pipe ever fills, the
handler's `write` fails instead of blocking inside a handler, and in real code both ends get
`O_CLOEXEC` so that an `exec`ed child does not inherit them. The read end is the descriptor
you would hand to `select`, `poll` or `epoll`, from the event-loop module, to wait on signals
and sockets together.

## signalfd: a signal is already a descriptor

Linux offers the destination directly. `signalfd` creates a file descriptor that becomes
readable when a signal in a given set is pending, and reading it yields a fixed
`struct signalfd_siginfo` describing the signal, with no handler involved. There is one firm
rule. You must block those signals first, so that the kernel holds them for the descriptor
instead of running their default action or a handler. `signalfd` is a Linux extension, so its
source opens with `#define _GNU_SOURCE`, the macro for interfaces beyond POSIX:

```c
#define _GNU_SOURCE
#include <stdio.h>
#include <signal.h>
#include <sys/signalfd.h>
#include <unistd.h>

int main(void) {
    sigset_t mask;
    sigemptyset(&mask);
    sigaddset(&mask, SIGINT);
    sigaddset(&mask, SIGUSR1);
    sigprocmask(SIG_BLOCK, &mask, nullptr);   // block, or they act normally

    int sfd = signalfd(-1, &mask, 0);

    raise(SIGINT);
    raise(SIGUSR1);

    for (int i = 0; i < 2; i++) {
        struct signalfd_siginfo si;
        read(sfd, &si, sizeof si);            // a plain readable fd
        printf("event: signal %u\n", si.ssi_signo);
    }
    close(sfd);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
event: signal 2
event: signal 10
```

No handler, no flag and no `write` in an interrupt. The signals were blocked, so instead of
being delivered they became readable data on `sfd`, and the loop read each as a
`signalfd_siginfo` whose `ssi_signo` is the signal number. `SIGINT` is 2 and `SIGUSR1` is 10,
and the kernel reports several pending standard signals lowest number first. The struct
carries more than the number, including the sending PID and user ID, which a handler would need
`SA_SIGINFO` to see. `signalfd` is the cleaner tool when you have it, and the self-pipe is the
portable fallback for systems without it. Both end in the same place, a signal you can wait
for as a file descriptor.

```quiz
id: self-pipe-why
question: In the self-pipe trick, why is it safe for the handler to write to the pipe when it could not safely call `printf`?
options:
  - text: "`write` is async-signal-safe, so it is legal in a handler, and `printf` is not."
    correct: true
    why: The self-pipe works precisely because write is on the async-signal-safe list and printf is not.
  - text: The pipe has its own lock that printf lacks.
    why: It is not about an extra lock. write does not take the stdio lock or buffer that make printf unsafe.
  - text: Writing a single byte is always safe regardless of the function.
    why: Safety comes from `write` being async-signal-safe, not from the size, and one byte through printf would still be unsafe.
  - text: The handler runs with signals blocked, making any call safe.
    why: Blocking the handled signal does not make unsafe functions safe. Only async-signal-safe functions may be called.
explain: The handler may call only async-signal-safe functions. `write` is one, and `printf` is not. The self-pipe moves the real work to the main loop, which reads the byte and may use `printf` freely.
```

```quiz
id: signalfd-block-trace
question: "A program creates a `signalfd` for `SIGINT` but forgets to block `SIGINT` first, then raises it. What happens?"
options:
  - text: "`SIGINT` runs its default action and terminates the process, and the signalfd is never read."
    correct: true
    why: Unblocked, the signal is delivered normally, with its default Term action, instead of being held for the descriptor.
  - text: The signalfd becomes readable as intended, because signalfd blocks the signal itself.
    why: "`signalfd` does not block signals for you. You must block them with sigprocmask, or they act normally."
  - text: "`signalfd` returns -1 because the signal is unblocked."
    why: Creation succeeds. The problem shows at delivery, when the unblocked signal runs its default action.
  - text: The raise is ignored because a signalfd exists for SIGINT.
    why: A signalfd does not change the disposition, and only blocking routes the signal to the descriptor.
explain: "`signalfd` reads signals that are blocked and therefore pending. If you do not block them, they are delivered normally, here terminating the process on `SIGINT`'s default action."
```

## Turn signals into events

```task
id: self-pipe-events
title: Count signals as events through a self-pipe
goal: |
  In `~/lab/signals/events`, write `main.c` that sets up a self-pipe, installs a
  `SIGUSR1` handler whose only action is to `write` one byte to the pipe, raises
  `SIGUSR1` three times, then reads every byte waiting on the pipe's read end and
  prints exactly:

  ```
  events: 3
  ```

  Make the read end non-blocking so the draining loop stops when the pipe is empty.
hints:
  - "Call `pipe(pfd)`, then `fcntl(pfd[0], F_SETFL, O_NONBLOCK)` on the read end."
  - "The handler is just `char c = 1; write(pfd[1], &c, 1);`."
  - "Count with `while (read(pfd[0], &c, 1) == 1) events++;` after the three raises."
folder: /home/learner/lab/signals/events
setup: |
  mkdir -p /home/learner/lab/signals/events
  cd /home/learner/lab/signals/events
  [ -f main.c ] || cat > main.c <<'C'
  #define _POSIX_C_SOURCE 200809L
  #include <stdio.h>
  #include <signal.h>
  #include <unistd.h>
  #include <fcntl.h>

  int main(void) {
      /* TODO: self-pipe + SIGUSR1 handler that writes a byte; raise 3x; count events */
      printf("events: 0\n");
      return 0;
  }
  C
checks:
  - name: three raises become three events
    run: cy-run /home/learner/lab/signals/events
    expect: "events: 3"
solution: |
  cd /home/learner/lab/signals/events
  cat > main.c <<'C'
  #define _POSIX_C_SOURCE 200809L
  #include <stdio.h>
  #include <signal.h>
  #include <unistd.h>
  #include <fcntl.h>

  static int pfd[2];

  static void on_sig(int sig) {
      (void)sig;
      char c = 1;
      write(pfd[1], &c, 1);
  }

  int main(void) {
      pipe(pfd);
      fcntl(pfd[0], F_SETFL, O_NONBLOCK);

      struct sigaction sa = {0};
      sa.sa_handler = on_sig;
      sigemptyset(&sa.sa_mask);
      sa.sa_flags = SA_RESTART;
      sigaction(SIGUSR1, &sa, nullptr);

      for (int i = 0; i < 3; i++)
          raise(SIGUSR1);

      int events = 0;
      char c;
      while (read(pfd[0], &c, 1) == 1)
          events++;
      printf("events: %d\n", events);
      return 0;
  }
  C
  cy-build .
```

````mistakes
`signalfd` reads only signals that are blocked. Forget the `sigprocmask`, and the signal is
delivered the ordinary way while your descriptor waits for data that never comes. `noblock.c`
makes that mistake:

```c
#define _GNU_SOURCE
#include <stdio.h>
#include <signal.h>
#include <sys/signalfd.h>
#include <unistd.h>

int main(void) {
    sigset_t mask;
    sigemptyset(&mask);
    sigaddset(&mask, SIGINT);
    int sfd = signalfd(-1, &mask, 0);   // forgot to block SIGINT
    printf("about to raise SIGINT\n");
    fflush(stdout);
    raise(SIGINT);                      // default action still runs: Term
    struct signalfd_siginfo si;
    read(sfd, &si, sizeof si);          // never reached
    printf("event: signal %u\n", si.ssi_signo);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra noblock.c -o noblock
$ ./noblock
about to raise SIGINT
$ echo "exit=$?"
exit=130
```

The program died on `SIGINT`'s default action before it could read `sfd`, and exit 130 is
`128 + 2`, killed by signal 2. zsh prints no message for a death by `SIGINT`, because it is the
normal result of <kbd>Ctrl</kbd>+<kbd>C</kbd>. `signalfd` does not change a signal's
disposition and does not block it for you. Block the set with `sigprocmask` first, every time,
or the descriptor is an open file nothing will ever write to.
````
