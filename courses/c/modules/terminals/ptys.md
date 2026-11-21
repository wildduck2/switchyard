---
id: ptys
title: "Pseudo-terminals"
summary: "Run a program under a fake terminal: a pseudo-terminal pair whose slave side looks exactly like a real terminal to the child, while your process reads and writes the master side. forkpty sets the whole thing up in one call."
minutes: 17
objectives:
  - Describe a pseudo-terminal as a master and slave pair
  - Run a child under a pty with forkpty and read its output from the master
  - Explain why the child behaves as if it has a real terminal
  - Handle the EIO a master read returns when the child's slave closes
sources:
  - title: "pty(7) manual page"
    url: https://man7.org/linux/man-pages/man7/pty.7.html
  - title: "openpty(3) manual page"
    url: https://man7.org/linux/man-pages/man3/openpty.3.html
resources:
  - title: "The Linux Programming Interface, pseudoterminals"
    url: https://man7.org/tlpi/
    kind: book
    note: The full chapter on how terminal emulators, script and ssh use pty pairs.
  - title: "forkpty(3) manual page"
    url: https://man7.org/linux/man-pages/man3/forkpty.3.html
    kind: reference
    note: The exact signature of forkpty and what each of its four arguments does.
---

When you run a shell inside a terminal window, inside `tmux` or over `ssh`, the shell is sure
it is talking to a terminal. It reads keys, draws a prompt in color and asks for its window
size. But there is no physical terminal anywhere, and a program on the other end is pretending
to be one. The kernel object that makes the pretence work is a *pseudo-terminal*, or pty,
which looks like a terminal to one side and like a plain pipe of bytes to the other. Every
terminal emulator, `script`, `expect` and remote shell is built on it. This lesson runs a child
under one.

## Two ends of one terminal

A pty comes in a pair. The *slave* end is the one that behaves like a terminal. A program
using it as its standard input and output can call `tcgetattr`, go into raw mode and ask
`TIOCGWINSZ` for its size, all the things the earlier lessons did, and they all work. The
*master* end is the control side. Whatever the slave's program writes comes out of the master
for you to read, and whatever you write into the master arrives at the slave as if it were
typed on a keyboard.

```text
   your program                 the child
   (controller)                 (thinks it has a terminal)

   master fd  <------ pty ------>  slave fd  =  child's stdin/stdout/stderr
      |  write "ls\n"  ----------------->  arrives as typed input
      |  read  <-------------------------  child's output and prompts
```

The lowest-level way to make one is `openpty`, which opens both ends and hands you the two
file descriptors. You then `fork`, and in the child make the slave your controlling terminal
and your standard streams. That is fiddly and easy to get wrong, so there is a single call that
does all of it.

## forkpty does it in one call

`forkpty` is `openpty` plus `fork` plus the child-side setup, bundled. It forks. In the child
it makes a fresh pty slave the controlling terminal and wires it to file descriptors 0, 1 and
2, then returns 0. In the parent it returns the child's PID and, through its first argument,
the master descriptor. From there it is the `fork` and `exec` you already know. The child execs
the program to run, and the parent reads the master, as in this `main.c`:

```c
#define _GNU_SOURCE
#include <pty.h>
#include <unistd.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/wait.h>

int main(void) {
    int master;
    pid_t pid = forkpty(&master, NULL, NULL, NULL);
    if (pid < 0) { perror("forkpty"); return 1; }
    if (pid == 0) {
        /* child: its stdin, stdout and stderr are the pty slave */
        execlp("sh", "sh", "-c",
               "test -t 0 && echo \"child: stdin is a tty\"; tty",
               (char *)NULL);
        perror("execlp");
        _exit(127);
    }
    char buf[256];
    ssize_t n;
    while ((n = read(master, buf, sizeof buf)) > 0)
        write(STDOUT_FILENO, buf, n);
    int status;
    waitpid(pid, &status, 0);
    return 0;
}
```

The three `NULL`s after `&master` are a name buffer, optional terminal settings and an
initial window size, and passing `NULL` takes the defaults. The child runs a shell command
that checks `test -t 0`, which asks whether standard input is a terminal, and runs `tty`,
which prints the terminal's device name. Built and run:

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
child: stdin is a tty
/dev/pts/0
```

The child believed it had a terminal, because as far as it could tell it did. `test -t 0`
succeeded, and `tty` named the slave device, `/dev/pts/0`, a number that varies. There is no
physical terminal behind it, only the pty slave doing the impression. The parent copied what
came out of the master to its own standard output, which is how a terminal emulator puts a
shell's output on screen.

Since glibc 2.34 `forkpty` lives in the C library, so no extra link flag is needed. On older
systems it was in a separate library and you linked with `-lutil`, and code that must build on
both passes `-lutil` anyway, since it is harmless where the function is in libc.

## Why the output has carriage returns

Pipe the program's output through `cat -v`, and a detail appears that matters for anyone
reading a pty:

```console
$ ./prog | cat -v
child: stdin is a tty^M
/dev/pts/0
```

The `^M` is a carriage return, byte 13. It is there because the slave is a terminal, and a
terminal's output processing turns every `\n` the child prints into `\r\n` on its way out,
exactly as your own terminal does. So data read from a pty master is in terminal form, with
`\r\n` line endings, not the plain `\n` a pipe would carry. A program that parses a pty's
output strips the `\r`, or it finds a stray carriage return on the end of every line. The
second line has no ending at all, because the `tty` in this sandbox, the Rust uutils build
Ubuntu ships, prints the name without a trailing newline, where GNU's `tty` prints one.

## Where the compilers differ

`forkpty`'s first argument is `int *`, a pointer it writes the master descriptor through. Pass
the `int` itself, as `badpty.c` does, and both compilers reject the integer-to-pointer
conversion and nudge you toward the `&`:

```c
#define _GNU_SOURCE
#include <pty.h>
#include <stdio.h>

int main(void) {
    int master;
    pid_t pid = forkpty(master, NULL, NULL, NULL);
    printf("%d\n", (int)pid);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra badpty.c -o prog
badpty.c: In function 'main':
badpty.c:7:25: error: passing argument 1 of 'forkpty' makes pointer from integer without a cast [-Wint-conversion]
    7 |     pid_t pid = forkpty(master, NULL, NULL, NULL);
      |                         ^~~~~~
      |                         |
      |                         int
badpty.c:7:25: note: possible fix: take the address with '&'
    7 |     pid_t pid = forkpty(master, NULL, NULL, NULL);
      |                         ^~~~~~
      |                         &
In file included from badpty.c:2:
/usr/include/pty.h:42:26: note: expected 'int *' but argument is of type 'int'
   42 | extern int forkpty (int *__amaster, char *__name,
      |                     ~~~~~^~~~~~~~~
```

Clang states the conversion and the fix on one line, with the `&` drawn in:

```console
$ clang -std=c23 -Wall -Wextra badpty.c -o prog
badpty.c:7:25: error: incompatible integer to pointer conversion passing 'int' to parameter of type 'int *'; take the address with & [-Wint-conversion]
    7 |     pid_t pid = forkpty(master, NULL, NULL, NULL);
      |                         ^~~~~~
      |                         &
/usr/include/pty.h:42:26: note: passing argument to parameter '__amaster' here
   42 | extern int forkpty (int *__amaster, char *__name,
      |                          ^
1 error generated.
```

Both call it `-Wint-conversion`, which GCC 14 and recent Clang treat as an error by default
instead of the old warning, so this mistake stops the build instead of producing a program
that writes the descriptor through a garbage pointer.

```quiz
id: pty-which-end
question: "A child runs under `forkpty`. When the child calls `printf(\"hello\\n\")`, where do those bytes come out?"
options:
  - text: "Out of the master descriptor, for the parent to read."
    correct: true
    why: The child's stdout is the slave, and its output flows to the master, which the parent reads.
  - text: "Directly to the parent's standard output, bypassing the pty."
    why: The child writes to the slave, and the bytes reach the parent only by its reading the master.
  - text: "Nowhere, until the parent writes to the master first."
    why: The child can write whenever it likes, and the master read returns that data.
  - text: "To the real terminal the parent was launched from."
    why: The child has no connection to any real terminal, only to the pty slave.
explain: "The slave is the child's stdout. What it writes appears on the master, which is why the parent reads the master to collect the child's output."
```

```quiz
id: pty-tty-check
question: "The child runs `test -t 0` and it succeeds, unlike the same child run on the end of a pipe. Why?"
options:
  - text: "Its standard input is a pty slave, which is a terminal, so `isatty` on it is true."
    correct: true
    why: A pty slave is a terminal device, and `test -t 0`, an isatty check, is true for it and false for a pipe.
  - text: "`forkpty` sets an environment variable that `test` reads."
    why: The check asks the kernel whether descriptor 0 is a terminal, not any environment variable.
  - text: "`test -t` is always true for a child of `forkpty`, regardless of its descriptors."
    why: It is true because descriptor 0 is the slave terminal, and redirecting it to a file makes the check fail.
  - text: "The parent forwards its own terminal status to the child."
    why: There is no forwarding. The child's descriptor 0 is a terminal, the pty slave.
explain: "A pty slave is a real terminal device as far as the kernel is concerned, so every terminal query the child makes, including `isatty`, answers as it would on a physical terminal."
```

## Run a child under a pty

```task
id: under-pty
title: Prove a child has a terminal
goal: |
  `~/lab/terminals/under-pty` ships a program that runs `test -t 0` in its own process.
  Under the grader its standard input is a pipe, so the test fails and it prints nothing.
  Rewrite `main.c` to run the child under a pseudo-terminal with `forkpty`, so the child's
  standard input is a terminal. The child must run the shell command
  `test -t 0 && printf "on a pty\n"`, and your parent must copy the child's output to its
  own standard output. The check strips carriage returns and expects exactly:

  ```
  on a pty
  ```
hints:
  - "`forkpty(&master, NULL, NULL, NULL)` returns 0 in the child and the pid in the parent."
  - "In the child, `execlp(\"sh\", \"sh\", \"-c\", \"test -t 0 && printf \\\"on a pty\\n\\\"\", (char *)NULL)`."
  - "In the parent, `read` from `master` in a loop and `write` what you get to fd 1 until the read stops returning bytes."
folder: /home/learner/lab/terminals/under-pty
setup: |
  mkdir -p /home/learner/lab/terminals/under-pty
  cd /home/learner/lab/terminals/under-pty
  [ -f main.c ] || cat > main.c <<'C'
  #include <stdlib.h>

  int main(void) {
      /* TODO: run the child under forkpty instead of in this process */
      return system("test -t 0 && printf \"on a pty\n\"");
  }
  C
checks:
  - name: the child reports it is on a terminal
    run: cy-run /home/learner/lab/terminals/under-pty | tr -d '\r'
    expect: "on a pty"
solution: |
  cd /home/learner/lab/terminals/under-pty
  cat > main.c <<'C'
  #define _GNU_SOURCE
  #include <pty.h>
  #include <unistd.h>
  #include <stdio.h>
  #include <stdlib.h>
  #include <sys/wait.h>

  int main(void) {
      int master;
      pid_t pid = forkpty(&master, NULL, NULL, NULL);
      if (pid < 0) { perror("forkpty"); return 1; }
      if (pid == 0) {
          execlp("sh", "sh", "-c", "test -t 0 && printf \"on a pty\n\"", (char *)NULL);
          _exit(127);
      }
      char buf[256];
      ssize_t n;
      while ((n = read(master, buf, sizeof buf)) > 0)
          write(STDOUT_FILENO, buf, n);
      waitpid(pid, NULL, 0);
      return 0;
  }
  C
  cy-build .
```

````mistakes
The surprise nearly every pty beginner hits is the end of the stream. When the child exits,
its slave is closed, and the next `read` on the master does not return 0 for a clean end of
file the way a pipe would. On Linux it returns -1 with `errno` set to `EIO`. `eio.c` drains a
child's output and reports how the last `read` ended:

```c
#define _GNU_SOURCE
#include <errno.h>
#include <pty.h>
#include <stdio.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

int main(void) {
    int master;
    pid_t pid = forkpty(&master, NULL, NULL, NULL);
    if (pid < 0) { perror("forkpty"); return 1; }
    if (pid == 0) {
        execlp("sh", "sh", "-c", "echo hi", (char *)NULL);
        _exit(127);
    }
    char buf[256];
    ssize_t n;
    while ((n = read(master, buf, sizeof buf)) > 0)
        ;                                   /* drain the child's output */
    printf("last read returned %zd, errno = %s\n", n, strerror(errno));
    waitpid(pid, nullptr, 0);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra eio.c -o eio
$ ./eio
last read returned -1, errno = Input/output error
```

`Input/output error` looks alarming, but here it is normal, because it is how a pty master
reports that the slave has gone. A loop written `while ((n = read(master, ...)) > 0)` handles
it correctly by accident, because it stops on any return that is not positive. A loop that
only checks for 0 to mean "done", and treats every -1 as a fatal error, reports a failure at
the end of every child, or loops forever if it retries. Treat both `0` and an `EIO` -1 on a pty
master as the end of the child's output, and reap the child with `waitpid` so that it does not
linger as a zombie.
````
