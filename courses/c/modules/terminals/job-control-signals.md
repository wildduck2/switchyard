---
id: job-control-signals
title: "The controlling terminal"
summary: "How a terminal routes Ctrl-C and Ctrl-Z: the controlling terminal, the session, process groups, and the foreground group that keyboard signals are sent to. The job-control signals a shell uses to stop and resume programs, as concepts the shell project builds on."
minutes: 18
objectives:
  - Describe the controlling terminal, a session and process groups
  - Explain why a keyboard signal reaches only the foreground process group
  - Read the foreground group with tcgetpgrp and your own with getpgrp
  - Name the job-control signals and which ones a program cannot catch
sources:
  - title: "tcsetpgrp(3) manual page"
    url: https://man7.org/linux/man-pages/man3/tcsetpgrp.3.html
  - title: "setpgid(2) manual page"
    url: https://man7.org/linux/man-pages/man2/setpgid.2.html
resources:
  - title: "The Linux Programming Interface, process groups, sessions and job control"
    url: https://man7.org/tlpi/
    kind: book
    note: The definitive chapter on sessions, the controlling terminal and job control.
  - title: "credentials(7) manual page"
    url: https://man7.org/linux/man-pages/man7/credentials.7.html
    kind: reference
    note: How process IDs, process group IDs and session IDs relate.
---

Press Ctrl-C, and the program running in your shell dies, but the shell itself lives on. Press
Ctrl-Z, and the program freezes, the prompt returns, and `fg` thaws it later. Those keystrokes
are not sent to one process by name, because the terminal has no idea which program is "the
one running". The kernel routes them by a structure it keeps around every terminal, a
session, its process groups, and the single group that currently owns the terminal. This
lesson is about that structure. It is mostly concepts, because the payoff is the shell
project, which builds its job control directly on them.

## Sessions, groups and the foreground

Three things describe where a process stands. Its *process group* is a set of related
processes, identified by a process group ID, and every stage of a shell pipeline shares one.
Its *session* is a larger set, usually everything started from one login or one terminal
window, with one session leader, the shell. And a session may have a *controlling terminal*,
the terminal the shell is attached to. The arrangement looks like this:

```text
  session (the terminal window)
    controlling terminal: /dev/pts/0
    |
    +-- foreground process group  <-- gets Ctrl-C, Ctrl-Z from the keyboard
    |     the program you are running now
    |
    +-- background process group(s)
          jobs started with &, or stopped with Ctrl-Z
```

Exactly one process group is the *foreground process group* at a time, the one allowed to
read the keyboard and receive the signals the terminal generates from it. When you press
Ctrl-C, the kernel sends `SIGINT` to every process in the foreground group and no others, which
is why the program dies and the shell, in a different group, does not. The shell changes which
group is in the foreground as you run and suspend jobs, so the signals follow whatever is in
front of you.

## Reading the arrangement

A process can see where it stands. `getpgrp` returns its own process group ID, `tcgetpgrp`
returns the foreground group of a terminal, and `ctermid` gives a name for the controlling
terminal. If your group is the terminal's foreground group, you are the program in front.
This `main.c` checks:

```c
#define _POSIX_C_SOURCE 200809L
#include <stdio.h>
#include <unistd.h>

int main(void) {
    pid_t pg = getpgrp();
    pid_t fg = tcgetpgrp(STDIN_FILENO);
    char name[L_ctermid];
    ctermid(name);
    printf("controlling terminal: %s\n", name);
    if (fg == -1)
        printf("stdin is not a controlling terminal\n");
    else if (pg == fg)
        printf("this process group is in the foreground\n");
    else
        printf("this process group is in the background\n");
    return 0;
}
```

Run in the foreground of a terminal, it reports itself in front, and piping its output
changes nothing, because `cat` joins the same foreground group and standard input is still
the terminal:

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
controlling terminal: /dev/tty
this process group is in the foreground
$ ./prog | cat
controlling terminal: /dev/tty
this process group is in the foreground
```

Run with its input coming from a pipe instead of the terminal, and `tcgetpgrp` has no terminal
to ask and returns -1:

```console
$ echo | ./prog
controlling terminal: /dev/tty
stdin is not a controlling terminal
```

`ctermid` still prints `/dev/tty`, because that name is a fixed alias the kernel maps to
whatever your controlling terminal is. It reports the path, not whether descriptor 0 is that
terminal. The `tcgetpgrp` call is the real test, and on a pipe it fails, because a pipe is not a
terminal and has no foreground group.

## Where the compilers differ

`ctermid` and `L_ctermid` are POSIX, declared only when you ask for POSIX with a feature macro
such as `#define _POSIX_C_SOURCE 200809L` before the includes. Leave it out under `-std=c23`,
as `noposix.c` does, and both compilers lose the names, in their own words:

```c
#include <stdio.h>
#include <unistd.h>

int main(void) {
    char name[L_ctermid];
    ctermid(name);
    printf("controlling terminal: %s\n", name);
    return 0;
}
```

GCC:

```console
$ gcc -std=c23 -Wall -Wextra noposix.c -o prog
noposix.c: In function 'main':
noposix.c:5:15: error: 'L_ctermid' undeclared (first use in this function)
    5 |     char name[L_ctermid];
      |               ^~~~~~~~~
noposix.c:5:15: note: each undeclared identifier is reported only once for each function it appears in
noposix.c:6:5: error: implicit declaration of function 'ctermid' [-Wimplicit-function-declaration]
    6 |     ctermid(name);
      |     ^~~~~~~
noposix.c:5:10: warning: unused variable 'name' [-Wunused-variable]
    5 |     char name[L_ctermid];
      |          ^~~~
```

Clang reports both as undeclared identifiers:

```console
$ clang -std=c23 -Wall -Wextra noposix.c -o prog
noposix.c:5:15: error: use of undeclared identifier 'L_ctermid'
    5 |     char name[L_ctermid];
      |               ^~~~~~~~~
noposix.c:6:5: error: use of undeclared identifier 'ctermid'
    6 |     ctermid(name);
      |     ^~~~~~~
2 errors generated.
```

`-std=c23` asks for standard C only, which hides the POSIX names, and the feature-test macro
turns them back on. This is the same reason the earlier systems lessons opened with a
`#define` line before their includes.

## The job-control signals

The terminal and the shell steer programs with a small set of signals. Most you can catch and
handle, as the signals module did, and two you cannot. `SIGTTOU` is only sent for an ordinary
write when the terminal's `TOSTOP` flag is set, which it is not by default, though changing the
terminal's settings from the background always triggers it.

```text
  SIGINT   Ctrl-C    ask the foreground group to quit        catchable
  SIGQUIT  Ctrl-\    quit and dump core                      catchable
  SIGTSTP  Ctrl-Z    suspend (stop) the foreground group     catchable
  SIGCONT            resume a stopped process                 catchable
  SIGTTIN            a background process tried to read       catchable
  SIGTTOU            a background process tried to write      catchable
  SIGSTOP            unconditional stop                       cannot be caught
  SIGKILL            unconditional kill                       cannot be caught
```

`SIGTSTP` is the interesting one. It is what Ctrl-Z sends, and unlike `SIGSTOP` it is
catchable, so a program can run cleanup, such as leaving raw mode or moving the cursor to the
bottom, before it suspends. `tstp.c` catches `SIGTSTP`, notes it, and keeps running instead of
stopping:

```c
#define _POSIX_C_SOURCE 200809L
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <termios.h>
#include <unistd.h>

static volatile sig_atomic_t got_tstp = 0;
static void on_tstp(int sig) { (void)sig; got_tstp = 1; }

static struct termios orig;
static void restore(void) { tcsetattr(STDIN_FILENO, TCSAFLUSH, &orig); }

int main(void) {
    tcgetattr(STDIN_FILENO, &orig);
    atexit(restore);
    struct termios raw = orig;
    raw.c_lflag &= ~(ECHO | ICANON);     /* ISIG stays on, so Ctrl-Z still sends SIGTSTP */
    tcsetattr(STDIN_FILENO, TCSAFLUSH, &raw);

    struct sigaction sa = {0};
    sa.sa_handler = on_tstp;
    sigemptyset(&sa.sa_mask);
    sigaction(SIGTSTP, &sa, nullptr);

    printf("Ctrl-Z to test, q quits\n");
    fflush(stdout);
    char c;
    for (;;) {
        ssize_t n = read(STDIN_FILENO, &c, 1);
        if (got_tstp) {
            got_tstp = 0;
            printf("caught SIGTSTP, staying in the foreground\n");
            fflush(stdout);
        }
        if (n == 0) break;                   /* end of input */
        if (n == 1 && c == 'q') break;
    }
    return 0;
}
```

Typed with the keys `a`, Ctrl-Z, then `q`, it prints:

```console
$ gcc -std=c23 -Wall -Wextra tstp.c -o tstp
$ ./tstp
Ctrl-Z to test, q quits
caught SIGTSTP, staying in the foreground
```

The Ctrl-Z did not freeze the program, because its handler ran instead. Raw mode cleared
`ICANON` and `ECHO` but left `ISIG`, so the terminal still turned Ctrl-Z into a signal, and the
`a` was read silently. A real editor uses this moment to restore the terminal, then raises
`SIGTSTP` again with the default action to suspend, and installs a `SIGCONT` handler to redraw
and enter raw mode again when `fg` brings it back. `SIGTTIN` and `SIGTTOU` are the terminal's
way of keeping background jobs from fighting over it. A background process that tries to read
the terminal is stopped with `SIGTTIN` until it is brought to the foreground.

This is the whole foundation of a job-control shell. When the shell runs a pipeline, it puts
the pipeline in its own process group with `setpgid`, hands that group the terminal with
`tcsetpgrp`, and waits. On Ctrl-Z the group stops, the shell takes the terminal back with
`tcsetpgrp`, and prints its prompt. `fg` reverses it. The shell project, [[project-shell]], is
where you write that loop, and this lesson is the model it assumes.

```quiz
id: which-group-gets-sigint
question: "You run a program in your shell and press Ctrl-C. The program's process group and the shell's are different. Who receives `SIGINT`?"
options:
  - text: "Every process in the foreground process group, which is the program's, not the shell's."
    correct: true
    why: The kernel sends a keyboard signal to the foreground group only, and the shell is in another group.
  - text: "The shell, which then decides whether to forward it to the program."
    why: The kernel delivers the signal directly to the foreground group, and the shell is not an intermediary.
  - text: "Every process attached to the terminal, shell included."
    why: Only the foreground group receives it, which is why the shell survives Ctrl-C.
  - text: "Only the single most recently started process."
    why: It goes to the whole foreground group, every process in it, not one process.
explain: "The kernel turns Ctrl-C into `SIGINT` for the foreground process group. The shell put the program in front, so the program's group gets it and the shell's does not."
```

```quiz
id: sigstop-vs-sigtstp
question: "An editor wants to restore the terminal to its normal mode before it is suspended by Ctrl-Z. Which signal lets it do that, and why?"
options:
  - text: "`SIGTSTP`, because it is catchable, so a handler can run cleanup before suspending."
    correct: true
    why: Ctrl-Z sends SIGTSTP, which a program may catch to clean up and then stop itself.
  - text: "`SIGSTOP`, by installing a handler that runs first."
    why: SIGSTOP cannot be caught or handled, and installing a handler for it fails.
  - text: "`SIGCONT`, which fires just before the stop."
    why: SIGCONT fires on resume, not before the stop. It is where you redraw, not where you clean up.
  - text: "Neither, because a program cannot run any code between Ctrl-Z and suspension."
    why: It can, by catching SIGTSTP, which is what Ctrl-Z sends.
explain: "Ctrl-Z sends `SIGTSTP`, which is catchable. The editor handles it, restores the terminal, then re-raises it with the default action to suspend. `SIGSTOP` is the uncatchable one."
```

## Report whether you are in front

```task
id: foreground
title: Tell foreground from background
goal: |
  `~/lab/terminals/foreground` ships a stub that always prints `background`. Rewrite
  `main.c` to decide for real: compare your own process group from `getpgrp()` with the
  terminal's foreground group from `tcgetpgrp(STDIN_FILENO)`. Print exactly `foreground`
  when they are equal and `background` otherwise. Run in the foreground of a terminal, as
  the check runs it, the output must be:

  ```
  foreground
  ```
hints:
  - "Define `_POSIX_C_SOURCE 200809L` before the includes so `getpgrp` and `tcgetpgrp` are declared."
  - "`getpgrp()` is your group, and `tcgetpgrp(STDIN_FILENO)` is the terminal's foreground group."
  - "Print `foreground` when the two ids are equal, `background` when they are not."
folder: /home/learner/lab/terminals/foreground
setup: |
  mkdir -p /home/learner/lab/terminals/foreground
  cd /home/learner/lab/terminals/foreground
  [ -f main.c ] || cat > main.c <<'C'
  #include <stdio.h>

  int main(void) {
      /* TODO: compare getpgrp() with tcgetpgrp(STDIN_FILENO) */
      printf("background\n");
      return 0;
  }
  C
checks:
  - name: it reports being in the foreground group
    run: cy-tty /home/learner/lab/terminals/foreground ""
    expect: "foreground"
solution: |
  cd /home/learner/lab/terminals/foreground
  cat > main.c <<'C'
  #define _POSIX_C_SOURCE 200809L
  #include <stdio.h>
  #include <unistd.h>

  int main(void) {
      if (getpgrp() == tcgetpgrp(STDIN_FILENO))
          printf("foreground\n");
      else
          printf("background\n");
      return 0;
  }
  C
  cy-build .
```

````mistakes
The mistake that teaches the most here is trying to catch the stop signal that cannot be
caught. `SIGTSTP`, Ctrl-Z, is catchable, so people reach for `SIGSTOP` expecting the same, and
the kernel refuses, as `sigstop.c` shows:

```c
#define _POSIX_C_SOURCE 200809L
#include <signal.h>
#include <stdio.h>

static void on_stop(int sig) { (void)sig; }

int main(void) {
    struct sigaction sa = {0};
    sa.sa_handler = on_stop;
    sigemptyset(&sa.sa_mask);
    if (sigaction(SIGSTOP, &sa, nullptr) == -1)   /* returns -1 */
        perror("sigaction SIGSTOP");
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra sigstop.c -o sigstop
$ ./sigstop
sigaction SIGSTOP: Invalid argument
```

`SIGSTOP` and `SIGKILL` are deliberately uncatchable and unblockable. They are the two signals
that always work, so a stuck or hostile program can still be stopped or killed. A program that
wants a say in being suspended handles `SIGTSTP`, the one Ctrl-Z sends, and a program that
wants to clean up before dying handles `SIGTERM`, not `SIGKILL`. If your handler for `SIGSTOP`
or `SIGKILL` silently never runs, this is why. It was never installed, because `sigaction`
returned -1, and the program did not check it.
````
