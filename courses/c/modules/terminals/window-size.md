---
id: window-size
title: "Window size"
summary: "Ask the terminal how many rows and columns it has with the TIOCGWINSZ ioctl, and keep that number current by handling SIGWINCH, the signal the terminal sends when its window is resized."
minutes: 16
objectives:
  - Read the terminal's rows and columns with the TIOCGWINSZ ioctl
  - Explain why the size is a property of the terminal, not of the program
  - Handle SIGWINCH to notice a resize while the program runs
  - Re-read the size from the handler's flag, not from the handler itself
sources:
  - title: "ioctl_tty(2) manual page"
    url: https://man7.org/linux/man-pages/man2/ioctl_tty.2.html
  - title: "signal(7) manual page"
    url: https://man7.org/linux/man-pages/man7/signal.7.html
resources:
  - title: "The Linux Programming Interface, terminal window size"
    url: https://man7.org/tlpi/
    kind: book
    note: The chapter section on TIOCGWINSZ and how SIGWINCH is generated.
  - title: "ioctl(2) manual page"
    url: https://man7.org/linux/man-pages/man2/ioctl.2.html
    kind: reference
    note: The general device-control call that TIOCGWINSZ is one request of.
---

To draw a status bar on the bottom line, an editor has to know which line is the bottom.
The number of rows and columns is not a constant you can compile in: the same program
runs in an 80-column terminal, a maximized window of 237 columns, and an SSH session
that is whatever size the far end happens to be. The size lives with the terminal, and
there is one call to ask it. There is also one signal that tells you when the answer has
changed under your feet.

## Asking with ioctl

The size comes back from **`ioctl`**, the general "device control" system call, with the
request **`TIOCGWINSZ`** ("get window size"). You pass a pointer to a `struct winsize`,
and the kernel fills in its fields:

```c
#include <stdio.h>
#include <unistd.h>
#include <sys/ioctl.h>

int main(void) {
    struct winsize ws;
    if (ioctl(STDOUT_FILENO, TIOCGWINSZ, &ws) == -1) {
        perror("ioctl TIOCGWINSZ");
        return 1;
    }
    printf("cols=%d rows=%d\n", ws.ws_col, ws.ws_row);
    return 0;
}
```

`struct winsize` has `ws_row` and `ws_col` (and two pixel fields terminals rarely set).
Run in a terminal that is 80 by 24:

```console
$ ./prog
cols=80 rows=24
```

Those numbers came from the terminal, not from the program. The same binary in a wider
window prints a larger `ws_col`. And the call only works on a terminal: run it with its
output going to a pipe instead, and the kernel has nothing to answer, so `ioctl` fails:

```console
$ ./prog | cat
ioctl TIOCGWINSZ: Inappropriate ioctl for device
```

`Inappropriate ioctl for device` is the errno `ENOTTY` spelled out: a pipe is not a
terminal and has no window size. This is why you always check `ioctl`'s return, and why
a terminal program first checks that its output `isatty` before it tries to draw.

## Where the compilers differ

`struct winsize` and `TIOCGWINSZ` both come from `<sys/ioctl.h>`. Forget that header and
the code falls apart, in different words per compiler. GCC leads with the struct whose
size it cannot know:

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
main.c: In function 'main':
main.c:5:20: error: storage size of 'ws' isn't known
    5 |     struct winsize ws;
      |                    ^~
main.c:6:5: error: implicit declaration of function 'ioctl' [-Wimplicit-function-declaration]
    6 |     ioctl(STDOUT_FILENO, TIOCGWINSZ, &ws);
      |     ^~~~~
```

Clang names the same struct as an incomplete type and the call as an undeclared
identifier:

```console
$ clang -std=c23 -Wall -Wextra main.c -o prog
main.c:5:20: error: variable has incomplete type 'struct winsize'
    5 |     struct winsize ws;
      |                    ^
main.c:6:5: error: use of undeclared identifier 'ioctl'
    6 |     ioctl(STDOUT_FILENO, TIOCGWINSZ, &ws);
```

"Storage size isn't known" and "incomplete type" are the same fact: without the header,
the compiler has seen the name `struct winsize` but not its definition, so it does not
know how many bytes to reserve. The `<sys/ioctl.h>` include supplies both the struct and
the request macro.

## Noticing a resize: SIGWINCH

Reading the size once is enough for a program that draws once. A program that stays on
screen has a problem: the user can drag the window wider at any moment, and the size you
read at startup is now wrong. The terminal solves this by sending a signal, **`SIGWINCH`**
("window change"), to the foreground program every time its size changes. You handle it
with the `sigaction` from the signals module, and, exactly as that module taught, the
handler does the least it can: it sets a flag and returns. The real work (calling
`ioctl`, redrawing) happens back in the main loop, where it is safe.

```c
#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
#include <signal.h>
#include <termios.h>
#include <sys/ioctl.h>

static volatile sig_atomic_t resized = 1;      /* 1: report the size once at start */
static void on_winch(int sig) { (void)sig; resized = 1; }

static struct termios orig;
static void restore(void) { tcsetattr(STDIN_FILENO, TCSAFLUSH, &orig); }

int main(void) {
    tcgetattr(STDIN_FILENO, &orig);
    atexit(restore);
    struct termios raw = orig;
    raw.c_lflag &= ~(ECHO | ICANON);
    tcsetattr(STDIN_FILENO, TCSAFLUSH, &raw);

    struct sigaction sa = {0};
    sa.sa_handler = on_winch;
    sigemptyset(&sa.sa_mask);
    sa.sa_flags = 0;                            /* no SA_RESTART: read returns on the signal */
    sigaction(SIGWINCH, &sa, nullptr);

    char c;
    for (;;) {
        if (resized) {
            resized = 0;
            struct winsize ws;
            ioctl(STDOUT_FILENO, TIOCGWINSZ, &ws);
            printf("size now %dx%d\n", ws.ws_col, ws.ws_row);
            fflush(stdout);
        }
        ssize_t n = read(STDIN_FILENO, &c, 1);
        if (n == 1 && c == 'q') break;
    }
    return 0;
}
```

Two decisions in that program come straight from the signals module. The flag is
`volatile sig_atomic_t`, the one type a handler and the main loop may share safely.
And the handler is installed with `sa_flags = 0`, no `SA_RESTART`, on purpose: when
`SIGWINCH` arrives while the program is blocked in `read`, the `read` is interrupted and
returns, the loop comes back around, sees `resized`, and re-reads the size. With
`SA_RESTART` the `read` would resume without the loop ever noticing. Started at 80 by 24
and then resized twice, to 100 by 30 and down to 60 by 20, it prints:

```console
$ ./prog
size now 80x24
size now 100x30
size now 60x20
```

Each resize delivered a `SIGWINCH`, which set the flag and broke the `read`, and the loop
read the new size the terminal now reports. The handler itself never called `ioctl` or
`printf`: it set one flag, which is all a handler should do.

```quiz
id: tiocgwinsz-notty
question: "A program does `ioctl(STDOUT_FILENO, TIOCGWINSZ, &ws)` but is run as `./prog | cat`. What happens?"
options:
  - text: "`ioctl` returns -1 and sets errno to ENOTTY, because a pipe has no window size."
    correct: true
    why: A pipe is not a terminal; the request is inappropriate for the device and fails with ENOTTY.
  - text: "`ioctl` returns 0 and fills `ws` with the size of the terminal that launched the pipe."
    why: The call acts on fd 1, which is the pipe, not any terminal; it cannot report a size.
  - text: "It returns the default 80 by 24, which every program falls back to."
    why: There is no automatic fallback; the call fails and you must choose a fallback yourself.
  - text: "The program is killed with SIGPIPE."
    why: SIGPIPE is for writing to a closed pipe, not for an ioctl on one.
explain: "The window size is a terminal property. On a pipe the call fails with ENOTTY, which is why a drawing program checks `isatty` first and the `ioctl` return always."
```

```quiz
id: winch-handler-work
question: "Why does the SIGWINCH handler set a flag and return, instead of calling `ioctl` and redrawing right there?"
options:
  - text: "A handler must stay async-signal-safe; the real work belongs in the main loop, which the flag wakes."
    correct: true
    why: Doing I/O or redrawing in a handler risks re-entering non-safe code; setting a flag defers it safely.
  - text: "`ioctl` cannot be called from within any signal handler."
    why: The reason is async-signal-safety in general, not a special rule that singles out `ioctl`.
  - text: "The handler does not know the file descriptor, so it cannot call `ioctl`."
    why: It could reach a global descriptor; the reason to defer is safety, not access.
  - text: "Setting a flag is faster, and speed is the only concern in a handler."
    why: 'Correctness, not speed, is the point: the main loop is where non-safe work is allowed.'
explain: "As the signals module established, a handler sets a `volatile sig_atomic_t` flag and returns; the main loop sees it and does the `ioctl` and the redraw where they are safe."
```

## Report the window size

```task
id: winsize
title: Print the terminal size
goal: |
  `~/lab/terminals/winsize` ships a stub that prints `0x0`. Rewrite `main.c` to read the
  real terminal size with the `TIOCGWINSZ` ioctl on standard output and print it as
  `<cols>x<rows>` followed by a newline. Checked in an 80 by 24 terminal, the output must
  be exactly:

  ```
  80x24
  ```
hints:
  - "Fill a `struct winsize` with `ioctl(STDOUT_FILENO, TIOCGWINSZ, &ws)` from `<sys/ioctl.h>`."
  - "Print `ws.ws_col` then `ws.ws_row` with `printf(\"%dx%d\\n\", ...)`."
  - "Check the `ioctl` return; a terminal is required for it to succeed."
folder: /home/learner/lab/terminals/winsize
setup: |
  mkdir -p /home/learner/lab/terminals/winsize
  cd /home/learner/lab/terminals/winsize
  [ -f main.c ] || cat > main.c <<'C'
  #include <stdio.h>

  int main(void) {
      /* TODO: read the real size with TIOCGWINSZ and print cols x rows */
      printf("0x0\n");
      return 0;
  }
  C
checks:
  - name: it prints the live terminal size
    run: cy-tty /home/learner/lab/terminals/winsize ""
    expect: "80x24"
solution: |
  cd /home/learner/lab/terminals/winsize
  cat > main.c <<'C'
  #include <stdio.h>
  #include <unistd.h>
  #include <sys/ioctl.h>

  int main(void) {
      struct winsize ws;
      if (ioctl(STDOUT_FILENO, TIOCGWINSZ, &ws) == -1)
          return 1;
      printf("%dx%d\n", ws.ws_col, ws.ws_row);
      return 0;
  }
  C
  cy-build .
```

````mistakes
The resize bug is a quiet one: you read the size once, at startup, and never again.
Everything looks right until the user widens the window, and now your status bar is drawn
at the old bottom line, your right margin is in the wrong place, and new text wraps where
it should not. Nothing crashes; the screen is just wrong until the program restarts. The
fix is a `SIGWINCH` handler and a re-read, as above.

The other trap is treating the interrupted `read` as an error. With no `SA_RESTART`, a
`SIGWINCH` makes a blocked `read` return -1 with `errno` set to `EINTR`, and a loop that
reports that as a fatal failure dies on the first resize:

```console
$ ./prog      # then resize the window
read error: Interrupted system call
```

An interrupted `read` is not a failure; it is the signal doing its job. Check for
`EINTR` and loop again (or let the outer loop's next `read` handle it), the same lesson
`SA_RESTART` taught in the signals module. A resize should redraw your screen, never end
your program.
````
