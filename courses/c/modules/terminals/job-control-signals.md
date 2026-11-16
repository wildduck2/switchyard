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

Press Ctrl-C and the program running in your shell dies, but the shell itself lives on.
Press Ctrl-Z and the program freezes, the prompt returns, and `fg` thaws it later. Those
keystrokes are not sent to one process by name; the terminal has no idea which program is
"the one running." It routes them by a structure the kernel keeps around every terminal:
a session, its process groups, and the single group that currently owns the terminal.
This lesson is about that structure. It is mostly concepts, because the payoff is the
shell project, which builds its job control directly on them.

## Sessions, groups and the foreground

Three ids sit on every process. Its **process group** is a set of related processes
(every stage of a shell pipeline shares one), identified by a process group id. Its
**session** is a larger set, usually everything started from one login or one terminal
window, with one session leader (the shell). And a session may have a **controlling
terminal**, the terminal the shell is attached to. The arrangement looks like this:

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

Exactly one process group is the **foreground process group** at a time: the one allowed
to read the keyboard and receive the signals the terminal generates from it. When you
press Ctrl-C, the terminal sends `SIGINT` to every process in the foreground group and no
others, which is why the program dies and the shell, in a different group, does not. The
shell changes which group is in the foreground as you run and suspend jobs, so the
signals follow whatever is actually in front of you.

## Reading the arrangement

A process can see where it stands. **`getpgrp`** returns its own process group id;
**`tcgetpgrp`** returns the foreground group of a terminal; and **`ctermid`** gives the
name of the controlling terminal. If your group is the terminal's foreground group, you
are the program in front:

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

Run in the foreground of a terminal, it reports itself in front:

```console
$ ./prog
controlling terminal: /dev/tty
this process group is in the foreground
```

Run with its input coming from a pipe instead of the terminal, `tcgetpgrp` has no
terminal to ask and returns -1:

```console
$ ./prog | cat
controlling terminal: /dev/tty
stdin is not a controlling terminal
```

`ctermid` still prints `/dev/tty`, because that name is a fixed alias the kernel maps to
whatever your controlling terminal is; it reports the path, not whether fd 0 is actually
that terminal. The `tcgetpgrp` call is the real test, and on a pipe it fails: a pipe has
no foreground group because it is not a terminal.

## Where the compilers differ

`ctermid` and `L_ctermid` are POSIX, declared only when you ask for POSIX with a feature
macro such as `#define _POSIX_C_SOURCE 200809L` before the includes. Leave it out under
`-std=c23` and both compilers lose the name, in their own words. GCC:

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
main.c: In function 'main':
main.c:5:15: error: 'L_ctermid' undeclared (first use in this function)
    5 |     char name[L_ctermid];
      |               ^~~~~~~~~
main.c:6:5: error: implicit declaration of function 'ctermid' [-Wimplicit-function-declaration]
```

Clang reports both as undeclared identifiers:

```console
$ clang -std=c23 -Wall -Wextra main.c -o prog
main.c:5:15: error: use of undeclared identifier 'L_ctermid'
    5 |     char name[L_ctermid];
      |               ^~~~~~~~~
main.c:6:5: error: use of undeclared identifier 'ctermid'
    6 |     ctermid(name);
      |     ^~~~~~~
```

`-std=c23` asks for standard C only, which hides the POSIX names; the feature-test macro
turns them back on. This is the same reason the earlier systems lessons opened with a
`#define` line before their includes.

## The job-control signals

The terminal and the shell steer programs with a small set of signals. Some you can
catch and handle, as the signals module did; two you cannot.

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

**`SIGTSTP`** is the interesting one. It is what Ctrl-Z sends, and unlike `SIGSTOP` it is
catchable, so a program can run cleanup (leave raw mode, move the cursor to the bottom)
before it suspends. Here a program catches `SIGTSTP`, notes it, and keeps running rather
than stopping, driven with the keys `a`, Ctrl-Z, `q`:

```console
$ ./prog
Ctrl-Z to test, q quits
caught SIGTSTP, staying in the foreground
```

The Ctrl-Z did not freeze the program; its handler ran instead. A real editor uses this
moment to restore the terminal, then re-raises `SIGTSTP` with the default action to
actually suspend, and installs a `SIGCONT` handler to redraw and re-enter raw mode when
`fg` brings it back. **`SIGTTIN`** and **`SIGTTOU`** are the terminal's way of keeping
background jobs from fighting over it: a background process that tries to read the
terminal is stopped with `SIGTTIN` until it is brought to the foreground.

This is the whole foundation of a job-control shell. When the shell runs a pipeline, it
puts the pipeline in its own process group with `setpgid`, hands that group the terminal
with **`tcsetpgrp`**, and waits. On Ctrl-Z the group stops, the shell takes the terminal
back with `tcsetpgrp`, and prints its prompt. `fg` reverses it. The shell project (the
course's project 24) is where you write that loop; this lesson is the model it assumes.

```quiz
id: which-group-gets-sigint
question: "You run a program in your shell and press Ctrl-C. The program's process group and the shell's are different. Who receives `SIGINT`?"
options:
  - text: "Every process in the foreground process group, which is the program's, not the shell's."
    correct: true
    why: The terminal sends a keyboard signal to the foreground group only; the shell is in another group.
  - text: "The shell, which then decides whether to forward it to the program."
    why: The terminal delivers the signal directly to the foreground group; the shell is not an intermediary.
  - text: "Every process attached to the terminal, shell included."
    why: Only the foreground group receives it, which is why the shell survives Ctrl-C.
  - text: "Only the single most recently started process."
    why: It goes to the whole foreground group, every process in it, not one process.
explain: "The terminal turns Ctrl-C into `SIGINT` for the foreground process group. The shell put the program in front, so the program's group gets it and the shell's does not."
```

```quiz
id: sigstop-vs-sigtstp
question: "An editor wants to restore the terminal to its normal mode before it is suspended by Ctrl-Z. Which signal lets it do that, and why?"
options:
  - text: "`SIGTSTP`, because it is catchable, so a handler can run cleanup before suspending."
    correct: true
    why: Ctrl-Z sends SIGTSTP, which a program may catch to clean up and then stop itself.
  - text: "`SIGSTOP`, by installing a handler that runs first."
    why: SIGSTOP cannot be caught or handled; installing a handler for it fails.
  - text: "`SIGCONT`, which fires just before the stop."
    why: SIGCONT fires on resume, not before the stop; it is where you redraw, not where you clean up.
  - text: "Neither; a program cannot run any code between Ctrl-Z and suspension."
    why: It can, by catching SIGTSTP (what Ctrl-Z actually sends), which is catchable.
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
  - "`getpgrp()` is your group; `tcgetpgrp(STDIN_FILENO)` is the terminal's foreground group."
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
caught. `SIGTSTP` (Ctrl-Z) is catchable, so people reach for `SIGSTOP` expecting the
same, and the kernel refuses:

```c
struct sigaction sa = {0};
sa.sa_handler = on_stop;
sigaction(SIGSTOP, &sa, nullptr);   /* returns -1 */
```

```console
$ ./prog
sigaction SIGSTOP: Invalid argument
```

`SIGSTOP` and `SIGKILL` are deliberately uncatchable and unblockable: they are the two
signals that always work, so a stuck or hostile program can still be stopped or killed.
A program that wants a say in being suspended handles `SIGTSTP`, the one Ctrl-Z sends; a
program that wants to clean up before dying handles `SIGTERM`, not `SIGKILL`. If your
handler for `SIGSTOP` or `SIGKILL` silently never runs, this is why: it was never
installed, because `sigaction` returned -1 and you did not check it.
````
