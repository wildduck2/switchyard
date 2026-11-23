---
id: escape-sequences
title: "Escape sequences"
summary: "Control the screen by writing bytes: ANSI escape sequences that clear the display, move the cursor to a row and column, and set colors, all sent as ordinary output through a single write."
minutes: 16
objectives:
  - Recognise an escape sequence as bytes that begin with ESC, byte 27
  - Clear the screen and move the cursor to a row and column with CSI sequences
  - Set and reset color and bold with SGR sequences
  - Build escape sequences into a buffer safely with snprintf
sources:
  - title: "console_codes(4) manual page"
    url: https://man7.org/linux/man-pages/man4/console_codes.4.html
  - title: "The Linux Programming Interface, terminals"
    url: https://man7.org/tlpi/
resources:
  - title: "XTerm Control Sequences"
    url: https://invisible-island.net/xterm/ctlseqs/ctlseqs.html
    kind: reference
    note: The exhaustive catalogue of what a modern terminal understands, CSI and SGR included.
  - title: "Build Your Own Text Editor (snaptoken, kilo)"
    url: https://viewsourcecode.org/snaptoken/kilo/03.rawInputAndOutput.html
    kind: guide
    note: Uses these same sequences to clear the screen and position the cursor in a real editor.
---

Last lesson put the terminal into raw mode so that a program could read keys. The other half
of a terminal program is drawing, and a terminal has no drawing API. There is no `move_cursor`
call and no `set_color` call. There is only `write`. To put the cursor on row 3 or paint a word
red, you write a specific run of bytes to standard output, and the terminal, watching that
stream, acts on them instead of printing them. Those runs of bytes are *escape sequences*, and
they are how every terminal editor, pager and progress bar draws.

## The escape byte

An escape sequence starts with the ESC byte, value 27, written `\x1b` in a C string, or `\033`
in octal. Most of the useful ones are *CSI* sequences, short for Control Sequence Introducer,
which are ESC followed by `[`, then some numbers, then a final letter that says what to do.
`\x1b[2J` clears the screen. The `2` is a parameter, meaning clear all of it, and `J` is the
command, erase in display. Because a sequence is only bytes, you send it with the same `printf`
or `write` you use for text, as this `main.c` does:

```c
#include <stdio.h>

int main(void) {
    printf("\x1b[2J");           /* clear the whole screen */
    printf("\x1b[1;1H");         /* cursor to row 1, col 1 */
    printf("top-left");
    printf("\x1b[3;20H");        /* row 3, col 20 */
    printf("\x1b[1;31m" "RED" "\x1b[0m");
    printf("\x1b[5;20H");        /* row 5, col 20 */
    printf("\x1b[32m" "green" "\x1b[0m");
    printf("\x1b[10;1H");        /* park the cursor out of the way */
    fflush(stdout);
    return 0;
}
```

The bytes that program writes are not interesting to look at as characters, but it is worth
seeing them once. Piping its output through `cat -v`, which shows the ESC byte as `^[`, reveals
the raw stream the terminal receives:

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog | cat -v
^[[2J^[[1;1Htop-left^[[3;20H^[[1;31mRED^[[0m^[[5;20H^[[32mgreen^[[0m^[[10;1H
```

Every `^[[` is an ESC and a `[`, the start of a CSI sequence. Between them sit your words,
`top-left`, `RED` and `green`, as plain text. There is no newline at the end, because the
program never printed one. The terminal reads this left to right and never prints the
sequences. It obeys them. Run in a real terminal, the same program draws this:

```console
$ ./prog
top-left

                   RED

                   green
```

`top-left` landed at row 1, `RED` at row 3 column 20 and `green` at row 5 column 20, each
exactly where its `H` sequence put the cursor. In a real terminal `RED` is bold red and `green`
is green, and the screen capture here keeps the layout but not the color.

## The sequences worth knowing

A handful cover most drawing. Rows and columns are counted from 1, not 0, which is the
opposite of nearly every array you will index to decide where to draw:

```text
  \x1b[2J          erase the whole screen
  \x1b[H           cursor to the top-left (same as \x1b[1;1H)
  \x1b[<r>;<c>H    cursor to row r, column c (1-based)
  \x1b[K           erase from the cursor to the end of the line
  \x1b[31m         set the foreground color (31 red, 32 green, 34 blue)
  \x1b[1m          bold
  \x1b[7m          reverse video (swap foreground and background)
  \x1b[0m          reset all attributes to normal
```

The color and attribute sequences end in `m` and are called *SGR*, Select Graphic Rendition.
They are sticky. Once you send `\x1b[31m`, every character after it is red until you send
another SGR. `\x1b[0m` resets everything, and sending it after each colored run, as the program
above does after `RED` and `green`, is the habit that keeps one stray color from bleeding into
the rest of the screen. Several parameters can share one sequence, separated by `;`, so
`\x1b[1;31m` is bold and red at once.

## Where the compilers differ

You will see `\e` used for the escape byte in other people's code. It is a GNU extension, not
standard C, and `-Wpedantic` flags it in both compilers, with different words. `escape.c`
uses it:

```c
#include <stdio.h>

int main(void) {
    printf("\e[2J");
    return 0;
}
```

GCC points at the end of the string:

```console
$ gcc -std=c23 -Wall -Wextra -Wpedantic escape.c -o prog
escape.c: In function 'main':
escape.c:4:19: warning: non-ISO-standard escape sequence, '\e' [-Wpedantic]
    4 |     printf("\e[2J");
      |                   ^
```

Clang calls it a non-standard escape character and points at the `\e` itself:

```console
$ clang -std=c23 -Wall -Wextra -Wpedantic escape.c -o prog
escape.c:4:13: warning: use of non-standard escape character '\e' [-Wpedantic]
    4 |     printf("\e[2J");
      |             ^~
1 warning generated.
```

Both compile the code, because it is a warning, not an error, and both produce the ESC byte.
But `\x1b` is portable and `\e` is not, so this course writes `\x1b`. Reach for `\033` if you
prefer octal, because it is standard too.

## Building a sequence at run time

A fixed sequence like `\x1b[2J` is a string literal, but a cursor move to a computed position
has to be built. The row and column are numbers you do not know until run time, so you format
them into a small buffer and write that. Use `snprintf`, which will never write past the size
you give it, and the `write` from the files module to send the exact bytes:

```c
#include <stdio.h>
#include <unistd.h>

static void move_to(int row, int col) {
    char seq[32];
    int n = snprintf(seq, sizeof seq, "\x1b[%d;%dH", row, col);
    write(STDOUT_FILENO, seq, (size_t)n);
}
```

`snprintf` returns the length of the formatted text, not counting the terminating `\0`, which
is exactly how many bytes to hand `write`, as long as it fit. A real editor collects a whole
screen of these into one big buffer and sends it with a single `write` per frame, so that the
screen never tears, and the window-size lesson builds toward that.

```quiz
id: csi-position-trace
question: "A program in a fresh terminal writes exactly `\\x1b[2J\\x1b[3;5HX`. Where does the `X` appear?"
options:
  - text: "At row 3, column 5, on an otherwise cleared screen."
    correct: true
    why: "`\\x1b[2J` clears the screen and `\\x1b[3;5H` moves the cursor to row 3, column 5, where `X` is printed."
  - text: "At row 5, column 3, because the first number is the column."
    why: "The order is row then column, so `\\x1b[3;5H` is row 3, column 5."
  - text: "At row 2, column 3, with the `5` ignored."
    why: "The `2` belongs to the `J` erase sequence, not the position, and the position is `3;5`."
  - text: "At the top-left, because `\\x1b[2J` also homes the cursor."
    why: "`\\x1b[2J` erases but does not reliably move the cursor, and the explicit `H` sequence sets the position."
explain: "`\\x1b[2J` erases the display and `\\x1b[r;cH` moves the cursor to row `r`, column `c`, counted from 1. The `X` is drawn at that spot."
```

```quiz
id: sgr-sticky
question: "You write `\\x1b[31m` then `error:` then ` ok` with no further SGR. What color is ` ok`?"
options:
  - text: "Red, because an SGR color stays in effect until another SGR changes it."
    correct: true
    why: SGR attributes are sticky, so everything after `\x1b[31m` is red until a reset or another color.
  - text: "The default color, because color applies only to the next word."
    why: There is no per-word scope, and the color persists until changed.
  - text: "Red for `error:` and default for ` ok`, because the space resets it."
    why: A space is an ordinary character and does not reset attributes. Only an SGR sequence does.
  - text: "Undefined, because terminals disagree on how long a color lasts."
    why: 'The behaviour is well defined. An SGR holds until the next SGR, commonly `\x1b[0m`.'
explain: "Send `\\x1b[0m` after a colored run to return to normal. Without it the color bleeds onto everything that follows."
```

## Draw a positioned banner

```task
id: banner
title: Position a bold banner
goal: |
  `~/lab/terminals/banner` ships a program that just prints `READY` at the top-left with
  no escape sequences. Rewrite `main.c` so that, in order, it clears the whole screen, moves
  the cursor to row 3 column 10, and prints `READY` in bold, with bold on, the word, then a
  reset. Write nothing else. The exact bytes it must emit, with the ESC byte shown as `^[`,
  are:

  ```
  ^[[2J^[[3;10H^[[1mREADY^[[0m
  ```

  The check captures the program's raw output with `cat -v` and compares those bytes.
hints:
  - "Clear with `\\x1b[2J`, move with `\\x1b[3;10H`, and wrap the word in `\\x1b[1m` ... `\\x1b[0m`."
  - "`\\x1b` is the escape byte, and `cat -v` renders it as `^[`."
  - "Print only those sequences and the word, no trailing newline or extra text."
folder: /home/learner/lab/terminals/banner
setup: |
  mkdir -p /home/learner/lab/terminals/banner
  cd /home/learner/lab/terminals/banner
  [ -f main.c ] || cat > main.c <<'C'
  #include <stdio.h>

  int main(void) {
      /* TODO: clear the screen, move to row 3 col 10, print READY in bold */
      printf("READY\n");
      return 0;
  }
  C
checks:
  - name: it emits exactly the clear, move and bold sequences
    run: cy-run /home/learner/lab/terminals/banner | cat -v
    expect: "^[[2J^[[3;10H^[[1mREADY^[[0m"
solution: |
  cd /home/learner/lab/terminals/banner
  cat > main.c <<'C'
  #include <stdio.h>

  int main(void) {
      printf("\x1b[2J");
      printf("\x1b[3;10H");
      printf("\x1b[1mREADY\x1b[0m");
      return 0;
  }
  C
  cy-build .
```

````mistakes
The dangerous mistake with escape sequences is not a wrong letter, which only draws in the
wrong place. It is a buffer too small for the sequence you format into it. A cursor move for a
far-right column is longer than a cautious guess at its size, as `overflow.c` shows:

```c
#include <stdio.h>

int main(void) {
    int row = 100, col = 200;
    char seq[8];
    sprintf(seq, "\x1b[%d;%dH", row, col);   /* needs 11 bytes */
    fputs(seq, stdout);
    return 0;
}
```

`sprintf` does not know the size of `seq` and writes past its eight bytes. Because `row` and
`col` hold known constants here, GCC sees the overflow at compile time, and AddressSanitizer
catches it again at the moment of the write:

```console
$ gcc -std=c23 -g -fsanitize=address,undefined overflow.c -o overflow
overflow.c: In function 'main':
overflow.c:6:27: warning: '%d' directive writing 3 bytes into a region of size 2 [-Wformat-overflow=]
    6 |     sprintf(seq, "\x1b[%d;%dH", row, col);   /* needs 11 bytes */
      |                           ^~
overflow.c:6:18: note: directive argument '200'
    6 |     sprintf(seq, "\x1b[%d;%dH", row, col);   /* needs 11 bytes */
      |                  ^~~~~~~~~~~~~
overflow.c:6:5: note: 'sprintf' output 11 bytes into a destination of size 8
    6 |     sprintf(seq, "\x1b[%d;%dH", row, col);   /* needs 11 bytes */
      |     ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
$ ./overflow
=================================================================
==50028==ERROR: AddressSanitizer: stack-buffer-overflow on address 0xfbffa0af0028 at pc 0xffffa3a083bc bp 0xffffe632de20 sp 0xffffe632d5e0
WRITE of size 11 at 0xfbffa0af0028 thread T0
    #0 0xffffa3a083b8 in vsprintf ../../../../src/libsanitizer/sanitizer_common/sanitizer_common_interceptors.inc:1758
    #1 0xffffa3a098d8 in sprintf ../../../../src/libsanitizer/sanitizer_common/sanitizer_common_interceptors.inc:1803
    #2 0xaaaada000fb8 in main /home/learner/es/x/overflow.c:6
…
```

The run is from an Arm64 machine, with the rest of the report cut. `ESC [ 100 ; 200 H` is ten
bytes and the terminating `\0` makes eleven, written into an eight-byte buffer at
`overflow.c:6`, the `sprintf` line. When the numbers come from the window size at run time,
the compiler cannot see them, and only the sanitizer, or the corruption, tells you. The fix is
`snprintf(seq, sizeof seq, ...)`, which stops at the buffer's size, and a buffer sized for the
longest sequence you will build, where 32 bytes is plenty for any cursor move. Never use
`sprintf` on anything whose length you have not already bounded.
````
