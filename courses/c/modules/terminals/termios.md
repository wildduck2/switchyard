---
id: termios
title: "termios and raw mode"
summary: "Turn off the terminal's line discipline so a program reads each keystroke as it is pressed, with no echo and no waiting for Enter, and restore the terminal on exit so the shell still works."
minutes: 18
objectives:
  - Explain canonical mode and echo, and why an editor needs neither
  - Read and change the terminal with tcgetattr and tcsetattr
  - Turn off ICANON and ECHO to read one keystroke at a time
  - Restore the saved termios on exit with atexit so the shell is left usable
sources:
  - title: "termios(3) manual page"
    url: https://man7.org/linux/man-pages/man3/termios.3.html
  - title: "The Linux Programming Interface, terminals"
    url: https://man7.org/tlpi/
resources:
  - title: "Build Your Own Text Editor (snaptoken, kilo)"
    url: https://viewsourcecode.org/snaptoken/kilo/02.enteringRawMode.html
    kind: guide
    note: A careful walk through every termios flag an editor turns off, one at a time.
  - title: "tcgetattr / tcsetattr on cppreference"
    url: https://en.cppreference.com/w/c/program
    kind: reference
    note: Where the C standard stops and POSIX begins; termios is POSIX, not ISO C.
---

When you type into a shell, something lets you press Backspace to fix a typo before
the program ever sees the line. That something is the terminal, and it is editing
your input for you. A shell is happy with that. A text editor, a password prompt, a
game, or anything that must react to a single key the instant it is pressed is not:
it needs the keys raw, one at a time, with nothing in between. This lesson is about
the switch that turns the terminal's helpfulness off, and the discipline of turning
it back on before you exit.

## Cooked and raw

By default a terminal runs in **canonical mode** (also called cooked mode): the kernel
collects your keystrokes into a line, lets you edit that line with Backspace and a few
other keys, and hands the whole line to the program only when you press Enter. It also
runs **echo**: every key you press is printed back to the screen so you can see what
you typed. Both are features of the terminal, not of your program, and both are in the
way when you want each key as it happens.

Here is a program that reads bytes from standard input one at a time and prints the
numeric code of each. It does nothing special to the terminal, so it inherits canonical
mode and echo:

```c
#include <stdio.h>
#include <unistd.h>

int main(void) {
    printf("type, then Enter (q quits)\n");
    char c;
    while (read(STDIN_FILENO, &c, 1) == 1) {
        printf("got %d\n", c);
        if (c == 'q') break;
    }
    return 0;
}
```

Driven with the keys `a`, `b`, Enter, then `q`, Enter, it behaves like this (the
capture tool types the keys into a real terminal and prints the screen):

```console
$ ./prog
type, then Enter (q quits)
ab
got 97
got 98
got 10
q
got 113
```

Read that output closely, because every line of it is the terminal getting in the way.
The `ab` on its own line is the terminal **echoing** your keys before your program has
seen a single byte. Nothing reaches `read` until you press Enter: only then do the
three bytes `97` (`a`), `98` (`b`) and `10` (the newline from Enter) arrive together.
The same holds for `q`. Your program never sees a keystroke; it sees a finished line.

## The termios struct

The terminal's behaviour lives in a `struct termios`, a POSIX structure of four flag
sets and a control array. You read the current settings with `tcgetattr`, change the
copy, and write it back with `tcsetattr`:

```c
struct termios {
    tcflag_t c_iflag;    // input modes
    tcflag_t c_oflag;    // output modes
    tcflag_t c_cflag;    // control modes (baud, bits)
    tcflag_t c_lflag;    // local modes: ICANON, ECHO, ISIG, ...
    cc_t     c_cc[NCCS];  // control characters: VMIN, VTIME, ...
};
```

Two bits in `c_lflag` are the whole of this lesson. **`ICANON`** is canonical mode:
clear it and the line discipline stops collecting lines, so a `read` returns as soon as
a byte is available. **`ECHO`** is the echo: clear it and keys are no longer printed.
Each is a single bit, so you turn it off by ANDing in its complement, and you leave
every other bit exactly as it was:

```c
raw.c_lflag &= ~(ECHO | ICANON);   // clear two bits, touch no others
```

**Raw mode** is the name for a terminal with the line discipline turned off this way. A
full editor clears more bits (`ISIG` so Ctrl-C does not kill it, `IXON` so Ctrl-S does
not freeze it, `OPOST` so output is sent untouched), but `ICANON` and `ECHO` are the
two that change what `read` returns, and they are enough to read keys.

## Reading keys one at a time

The pattern is always the same: save the current settings, install a modified copy,
and arrange to put the original back. `tcsetattr`'s second argument says when the change
takes effect; **`TCSAFLUSH`** means "after everything queued for output is sent, and
discard any input not yet read", which is what you want so a half-typed line does not
leak into raw mode.

```c
#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <termios.h>
#include <unistd.h>

static struct termios orig;

static void disable_raw(void) {
    tcsetattr(STDIN_FILENO, TCSAFLUSH, &orig);
}

static void enable_raw(void) {
    tcgetattr(STDIN_FILENO, &orig);     // save the terminal as we found it
    atexit(disable_raw);                 // restore it however we exit
    struct termios raw = orig;
    raw.c_lflag &= ~(ECHO | ICANON);
    tcsetattr(STDIN_FILENO, TCSAFLUSH, &raw);
}

int main(void) {
    enable_raw();
    printf("press keys, q quits\n");
    char c;
    while (read(STDIN_FILENO, &c, 1) == 1) {
        if (iscntrl((unsigned char)c))
            printf("%3d\n", c);
        else
            printf("%3d '%c'\n", c, c);
        if (c == 'q') break;
    }
    return 0;
}
```

That program includes `<ctype.h>` for `iscntrl`, which is true for a control
character (a byte below 32, or 127) that would make a mess if printed. Driven with `a`,
`z`, Ctrl-A, then `q`:

```console
$ ./prog
press keys, q quits
 97 'a'
122 'z'
  1
113 'q'
```

Now each key arrives the instant it is pressed, with no echo and no newline in sight.
`a` is `97`, `z` is `122`, and `q` is `113`, each printed before the next key is typed.
The line `  1` is Ctrl-A, the control byte 1: in canonical mode the terminal would have
treated it specially, but in raw mode it is just a byte your program reads, which is
exactly why an editor can bind it to a command.

## atexit is the restore

The most important line in that program is `atexit(disable_raw)`. The terminal is shared
state: you changed it for the whole session, not just for your process, so if you exit
without putting it back, the shell you return to is still in raw mode. Its prompt will
not echo what you type and Enter will not submit a line, and the only way out is to run
`reset` blind. Registering the restore with **`atexit`** runs it on every normal return
from `main` and every `exit`, so the one place you set the terminal is matched by one
place that restores it. Hook the restore up in the same breath as the change, before you
have a chance to add an early `return` that skips it.

## Where the compilers differ

The address-of in `tcsetattr(..., &raw)` is easy to forget, and the two compilers point
at it differently. Passing `raw` instead of `&raw`:

```console
$ gcc -std=c23 -Wall -Wextra bad.c -o prog
bad.c: In function 'main':
bad.c:8:40: error: incompatible type for argument 3 of 'tcsetattr'
    8 |     tcsetattr(STDIN_FILENO, TCSAFLUSH, raw);
      |                                        ^~~
      |                                        |
      |                                        struct termios
```

GCC names the type mismatch. Clang names it too, and then tells you the fix:

```console
$ clang -std=c23 -Wall -Wextra bad.c -o prog
bad.c:8:40: error: passing 'struct termios' to parameter of incompatible type 'const struct termios *'; take the address with &
    8 |     tcsetattr(STDIN_FILENO, TCSAFLUSH, raw);
      |                                        ^~~
      |                                        &
```

The function wants a `const struct termios *`, a pointer to the settings, and you handed
it the struct by value. Clang's `take the address with &`, with the `&` drawn in under
the argument, is the whole correction.

```quiz
id: canonical-read-trace
question: "The first program (no termios changes) is running. You type `h`, `i`, then press Enter. Before you press Enter, how many bytes has `read` returned, and what appears on screen?"
options:
  - text: "Zero bytes have been read; `hi` is already on screen because the terminal echoes it."
    correct: true
    why: In canonical mode the terminal echoes keys and buffers the line; read returns nothing until Enter.
  - text: "Two bytes (`h` and `i`) have been read, and nothing is on screen until the program prints."
    why: That is raw mode. In canonical mode read is blocked until the line is complete.
  - text: "Nothing is on screen and nothing has been read, because echo is off by default."
    why: Echo is on by default; `hi` is visible as you type it.
  - text: "Three bytes have been read, including the pending newline."
    why: The newline arrives only when you press Enter, which you have not yet done.
explain: Canonical mode buffers a line and echoes it. The bytes reach the program together when Enter is pressed, including the `10` for the newline.
```

```quiz
id: why-tcsaflush
question: "Why install the raw settings with `TCSAFLUSH` rather than `TCSANOW`?"
options:
  - text: "It applies the change after pending output drains and discards unread input, so a half-typed line does not spill into raw mode."
    correct: true
    why: TCSAFLUSH waits for output and flushes the input queue; stray buffered bytes are dropped.
  - text: "`TCSANOW` is not a valid argument to `tcsetattr`."
    why: TCSANOW is valid; it applies the change immediately without flushing, which is the difference.
  - text: "`TCSAFLUSH` is required whenever you clear `ECHO`."
    why: No flag is required for a given bit; the choice is only about when and whether to flush.
  - text: "It makes `tcsetattr` restore the original settings automatically."
    why: Nothing restores automatically; you register `disable_raw` with `atexit` yourself.
explain: "`TCSAFLUSH` changes the terminal after output drains and throws away input not yet read, so leftover keystrokes do not arrive misinterpreted once raw mode is on."
```

## Write a raw-mode key reader

```task
id: keycodes
title: Read key codes in raw mode
goal: |
  `~/lab/terminals/keycodes` ships a reader that uses `getchar` in canonical mode, so
  it waits for Enter and echoes your keys. Rewrite `main.c` so it turns off canonical
  mode and echo, reads one byte at a time, and prints the decimal code of each key on
  its own line, stopping after `q`. Driven with the keys `a`, `b`, `q`, the screen must
  read exactly:

  ```
  97
  98
  113
  ```

  Restore the terminal on exit with `atexit`, so the shell still works afterward. The
  check uses `cy-tty`, which drives the program in a real terminal and prints the screen.
hints:
  - "Save the terminal with `tcgetattr`, then clear `ECHO | ICANON` in a copy and install it with `tcsetattr`."
  - "`read(STDIN_FILENO, &c, 1)` returns one byte at a time once canonical mode is off."
  - "Print `(unsigned char)c` with `%d`, so no byte prints as negative."
folder: /home/learner/lab/terminals/keycodes
setup: |
  mkdir -p /home/learner/lab/terminals/keycodes
  cd /home/learner/lab/terminals/keycodes
  [ -f main.c ] || cat > main.c <<'C'
  #include <stdio.h>

  int main(void) {
      /* TODO: raw mode, then print the code of each key, q quits */
      int c;
      while ((c = getchar()) != EOF) {
          printf("%d\n", c);
          if (c == 'q') break;
      }
      return 0;
  }
  C
checks:
  - name: each key prints its code as it is pressed
    run: |
      cy-tty /home/learner/lab/terminals/keycodes "a
      b
      q"
    expect: |-
      97
      98
      113
solution: |
  cd /home/learner/lab/terminals/keycodes
  cat > main.c <<'C'
  #include <stdio.h>
  #include <stdlib.h>
  #include <termios.h>
  #include <unistd.h>

  static struct termios orig;
  static void restore(void) { tcsetattr(STDIN_FILENO, TCSAFLUSH, &orig); }

  int main(void) {
      tcgetattr(STDIN_FILENO, &orig);
      atexit(restore);
      struct termios raw = orig;
      raw.c_lflag &= ~(ECHO | ICANON);
      tcsetattr(STDIN_FILENO, TCSAFLUSH, &raw);

      char c;
      while (read(STDIN_FILENO, &c, 1) == 1) {
          printf("%d\n", (unsigned char)c);
          if (c == 'q') break;
      }
      return 0;
  }
  C
  cy-build .
```

````mistakes
The bug this lesson is really about is the one you cannot see in your program's output,
because it happens after your program is gone. Clear `ECHO | ICANON` and then exit
without restoring:

```c
int main(void) {
    struct termios raw;
    tcgetattr(STDIN_FILENO, &raw);
    raw.c_lflag &= ~(ECHO | ICANON);
    tcsetattr(STDIN_FILENO, TCSAFLUSH, &raw);
    /* ... read some keys, then just return, restoring nothing ... */
    return 0;
}
```

The program runs fine. Then you are back at a shell that no longer echoes what you type
and where Enter does nothing, because you left the terminal in raw mode for the whole
session. Typing `reset` and pressing Enter (even though you cannot see it) is the way
back. Register the restore with `atexit` the instant you change the terminal, and an
early `return`, an error path, even a later `exit` deep in the code all put it back for
you.

A second trap is a hard error, not a silent one: forgetting `#include <ctype.h>` before
calling `iscntrl`, which under C23 is a mistake the compiler refuses outright.

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
main.c: In function 'main':
main.c:25:13: error: implicit declaration of function 'iscntrl' [-Wimplicit-function-declaration]
   25 |         if (iscntrl((unsigned char)c))
      |             ^~~~~~~
main.c:5:1: note: include '<ctype.h>' or provide a declaration of 'iscntrl'
```

C23 removed the old rule that let an undeclared function be assumed to return `int`; now
a missing header for a function you call is an error, and the fix is the `#include` it
names.
````
