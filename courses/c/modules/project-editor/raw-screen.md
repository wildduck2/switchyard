---
id: raw-screen
title: "Raw mode and the screen"
summary: "Start the editor: put the terminal in raw mode, learn the escape sequences that move the cursor and clear lines, and draw a full screen as a single write per frame."
minutes: 16
objectives:
  - Put the terminal in raw mode and restore it on exit
  - Move the cursor and clear the screen with VT100 escape sequences
  - Build one frame in a buffer and send it with a single write
sources:
  - title: "Build Your Own Text Editor: entering raw mode"
    url: https://viewsourcecode.org/snaptoken/kilo/02.enteringRawMode.html
  - title: "Build Your Own Text Editor: raw input and output"
    url: https://viewsourcecode.org/snaptoken/kilo/03.rawInputAndOutput.html
  - title: "console_codes(4): Linux console escape sequences"
    url: https://man7.org/linux/man-pages/man4/console_codes.4.html
resources:
  - title: "XTerm control sequences"
    url: https://invisible-island.net/xterm/ctlseqs/ctlseqs.html
    kind: reference
    note: The full catalogue of the escape sequences a terminal understands.
  - title: "termios(3) manual page"
    url: https://man7.org/linux/man-pages/man3/termios.3.html
    kind: reference
    note: Every flag raw mode clears, and the tcsetattr that installs it.
---

This module builds one real program across nine lessons, a terminal text editor in the shape
of the classic *kilo* editor but taken further, with a text buffer you can unit-test,
incremental search, syntax highlighting, and undo and redo. It is one `editor` program in one
folder, grown a piece at a time. The pure parts, the buffer, search, the highlighter and undo,
are checked with hidden tests, and the whole editor is driven by a tool that types keys into a
real terminal and reads the screen back. This first lesson writes none of the text handling. It
does the thing every terminal program does first, taking the terminal away from the shell's line
editing and drawing its own screen.

[[terminals]] covered *raw mode*, clearing `ICANON` and `ECHO`, and for a full editor `ISIG`,
`IXON`, `OPOST` and more, so a program reads each keystroke as it happens and controls every
byte on the screen. This lesson builds on that and spends its time on the two new ideas an editor
needs, the escape sequences that paint the screen, and the discipline of painting it in one
write.

## One program, grown across nine lessons

The editor is a small library behind a header `editor.h` plus a thin `main.c` that runs the
raw-mode loop:

```text
editor.h     the interface: the buffer, search, highlight and undo types and functions
  buffer.c   the text, stored as an array of rows, and the edits on it
  row.c      one row: its displayed form (tabs expanded) and its characters
  highlight.c   classifying a row's bytes into coloured spans
  undo.c     edits recorded as reversible operations
main.c       raw mode, the screen, the keyboard, the one file the tests leave out
```

Today only `main.c` exists. The hidden tests link every source except `main.c`, so each pure
piece is checked against the header the way a real caller sees it, and the interactive editor is
driven as a whole. Keep that split in mind. The logic worth testing goes behind the header, and
`main.c` stays a thin shell around it.

## Talking to the terminal in escape sequences

A terminal is drawn by writing bytes to it, but some byte sequences are commands instead of
text. They begin with the *escape* byte, `0x1b`, written `\x1b`, followed by `[` and then the
command. This family is the *VT100 or ANSI escape sequences* every terminal understands. Three
are enough to start:

```text
\x1b[2J     erase the whole screen
\x1b[H      move the cursor to the home position (row 1, column 1)
\x1b[K      erase from the cursor to the end of the line
```

`\x1b[H` also takes an explicit position. `\x1b[12;40H` puts the cursor on row 12, column 40,
because terminals count from 1, not 0. You never move a physical cursor or clear a real screen.
You write these byte sequences and the terminal does it, and that is the whole of terminal
drawing.

## One frame, one write

The naive way to draw is to clear the screen, then write each row with its own `write` call. It
flickers, because the terminal may show a half-drawn frame between calls, and the cursor jumps
around as you go. The fix an editor always uses is to build the entire frame, every escape
sequence and every character, in one growing buffer, then hand it to the terminal in a single
`write`. That buffer is an *append buffer*, a `char *` and a length that grows with `realloc`.
In the finished `main.c`:

```c
struct abuf { char *b; size_t len; };

static void ab_append(struct abuf *a, const char *s, size_t n) {
    char *nb = realloc(a->b, a->len + n);
    if (!nb) return;
    memcpy(&nb[a->len], s, n);
    a->b = nb;
    a->len += n;
}
```

A frame hides the cursor while it draws, with `\x1b[?25l`, homes the cursor, writes each of the
screen's rows, then shows the cursor again with `\x1b[?25h`. With no file open yet, each row is
a single `~`, the mark vi uses for a line past the end of the file, and a welcome line sits a
third of the way down:

```c
static void refresh_screen(void) {
    struct abuf a = { .b = NULL, .len = 0 };
    ab_append(&a, "\x1b[?25l", 6);   /* hide the cursor while drawing */
    ab_append(&a, "\x1b[H", 3);      /* home */
    for (int y = 0; y < E.rows; y++) {
        if (y == E.rows / 3) { /* ... centre the welcome line ... */ }
        else ab_append(&a, "~", 1);
        ab_append(&a, "\x1b[K", 3);  /* clear to end of line */
        if (y < E.rows - 1) ab_append(&a, "\r\n", 2);
    }
    ab_append(&a, "\x1b[H", 3);
    ab_append(&a, "\x1b[?25h", 6);   /* show the cursor */
    write(STDOUT_FILENO, a.b, a.len);
    ab_free(&a);
}
```

Each line clears itself with `\x1b[K` instead of the program clearing the whole screen up front,
so the one `\x1b[2J` is not even needed per frame. Homing and overwriting every line, each
cleared to its end, leaves nothing stale behind. With the task below finished, run it in the
folder under `cy-tty`, which builds the program, types the keys, here only Ctrl-Q to quit, into
a real 80x24 terminal, and prints the final screen:

```console
$ cy-tty . "C-q"
~
~
~
~
~
~
~
~
~                            editor -- version 0.1
~
~
~
~
~
~
~
~
~
~
~
~
~
~
~
```

That is one `write` worth of bytes, a column of 24 tildes with a centred welcome on row 9,
because `E.rows / 3` is 8 and rows count from 0 in the code, and nothing else. The cursor sits
at the home position, ready for the next lesson's keys.

```quiz
id: why-one-write
question: Why build the whole frame in an append buffer and send it with a single `write`, instead of writing each row as you draw it?
options:
  - text: A row-by-row draw can show a half-finished frame and makes the cursor flicker; one write presents the frame atomically.
    correct: true
    why: The terminal renders what it receives as it arrives, so many small writes are visible as a flickering, partial redraw.
  - text: '`write` may only be called once per program.'
    why: '`write` can be called as often as you like, and the reason to batch is smoothness, not a limit.'
  - text: An append buffer makes the escape sequences run faster on the terminal.
    why: The terminal does the same work either way, and batching changes when the bytes arrive, not their cost.
  - text: Without it, the escape sequences would print as literal text.
    why: Escape sequences are interpreted whether sent in one write or many, so that is unrelated to batching.
explain: The terminal draws bytes as they arrive, so several writes can flash a partial frame. Assembling the frame and sending it once makes each redraw appear all at once.
```

```quiz
id: escape-home
question: What does writing the bytes `\x1b[H` to the terminal do?
options:
  - text: Moves the cursor to the top-left corner, row 1, column 1.
    correct: true
    why: '`\x1b[H` with no arguments is the cursor-home command, and positions count from 1.'
  - text: Prints the literal text `[H` after an escape character.
    why: The terminal interprets the sequence as a command, not as text to print.
  - text: Erases the screen.
    why: That is `\x1b[2J`, and `\x1b[H` only moves the cursor.
  - text: Hides the cursor.
    why: That is `\x1b[?25l`, and `\x1b[H` moves the cursor to the home position.
explain: '`\x1b[H` is the ANSI cursor-home sequence. Terminals number rows and columns from 1, so home is row 1, column 1.'
```

## Draw the first screen

```task
id: draw-screen
title: Draw the welcome screen in one write
goal: |
  The project in `~/lab/project-editor/editor` has a `main.c` that already enters raw mode,
  reads keys, and quits on Ctrl-Q, but its `refresh_screen` only blanks the display. Finish
  `refresh_screen` so each frame draws a column of `~` down the left edge and a centred line
  `editor -- version 0.1` about a third of the way down, building the whole frame in one
  append buffer and sending it with a single `write`. Driven with just Ctrl-Q, the screen
  must show the tildes and the welcome line.
hints:
  - "Grow one `struct abuf` with `\\x1b[?25l`, `\\x1b[H`, each row, then `\\x1b[?25h`, and `write` it once."
  - "Centre the welcome: pad with spaces to `(E.cols - length) / 2`, starting the padded line with a `~`."
  - "End every row but the last with `\\r\\n`, and clear each to its end with `\\x1b[K`."
folder: /home/learner/lab/project-editor/editor
setup: |
  @include shared/raw-screen.sh
  prepare_raw_screen
checks:
  - name: the build is clean
    run: cy-build /home/learner/lab/project-editor/editor
    expect: ok
  - name: the screen shows the tildes and the welcome line
    run: cy-tty /home/learner/lab/project-editor/editor "C-q"
    match: '[\s\S]*~[\s\S]*editor -- version 0\.1[\s\S]*~[\s\S]*'
solution: |
  cd /home/learner/lab/project-editor/editor
  cat > main.c <<'C'
  #include <ctype.h>
  #include <errno.h>
  #include <stdio.h>
  #include <stdlib.h>
  #include <string.h>
  #include <termios.h>
  #include <unistd.h>
  #include <sys/ioctl.h>

  #define EDITOR_VERSION "0.1"
  #define CTRL(k) ((k) & 0x1f)

  struct editor {
      int rows, cols;
      struct termios orig;
  };
  static struct editor E;

  static void disable_raw(void) { tcsetattr(STDIN_FILENO, TCSAFLUSH, &E.orig); }

  static void die(const char *s) {
      write(STDOUT_FILENO, "\x1b[2J\x1b[H", 7);
      perror(s);
      exit(1);
  }

  static void enable_raw(void) {
      if (tcgetattr(STDIN_FILENO, &E.orig) == -1) die("tcgetattr");
      atexit(disable_raw);
      struct termios raw = E.orig;
      raw.c_iflag &= ~(BRKINT | ICRNL | INPCK | ISTRIP | IXON);
      raw.c_oflag &= ~(OPOST);
      raw.c_cflag |= (CS8);
      raw.c_lflag &= ~(ECHO | ICANON | IEXTEN | ISIG);
      raw.c_cc[VMIN] = 0;
      raw.c_cc[VTIME] = 1;
      if (tcsetattr(STDIN_FILENO, TCSAFLUSH, &raw) == -1) die("tcsetattr");
  }

  static int read_key(void) {
      char c;
      ssize_t n;
      while ((n = read(STDIN_FILENO, &c, 1)) != 1)
          if (n == -1 && errno != EAGAIN) die("read");
      return (unsigned char)c;
  }

  static void get_window_size(void) {
      struct winsize ws;
      if (ioctl(STDOUT_FILENO, TIOCGWINSZ, &ws) == -1 || ws.ws_col == 0) {
          E.cols = 80;
          E.rows = 24;
      } else {
          E.cols = ws.ws_col;
          E.rows = ws.ws_row;
      }
  }

  struct abuf { char *b; size_t len; };
  static void ab_append(struct abuf *a, const char *s, size_t n) {
      char *nb = realloc(a->b, a->len + n);
      if (!nb) return;
      memcpy(&nb[a->len], s, n);
      a->b = nb;
      a->len += n;
  }
  static void ab_free(struct abuf *a) { free(a->b); }

  static void refresh_screen(void) {
      struct abuf a = { .b = NULL, .len = 0 };
      ab_append(&a, "\x1b[?25l", 6);   /* hide the cursor while drawing */
      ab_append(&a, "\x1b[H", 3);      /* move home */
      for (int y = 0; y < E.rows; y++) {
          if (y == E.rows / 3) {
              char welcome[80];
              int wl = snprintf(welcome, sizeof(welcome),
                                "editor -- version %s", EDITOR_VERSION);
              if (wl > E.cols) wl = E.cols;
              int pad = (E.cols - wl) / 2;
              if (pad) { ab_append(&a, "~", 1); pad--; }
              while (pad--) ab_append(&a, " ", 1);
              ab_append(&a, welcome, (size_t)wl);
          } else {
              ab_append(&a, "~", 1);
          }
          ab_append(&a, "\x1b[K", 3);   /* clear to end of line */
          if (y < E.rows - 1) ab_append(&a, "\r\n", 2);
      }
      ab_append(&a, "\x1b[H", 3);
      ab_append(&a, "\x1b[?25h", 6);   /* show the cursor */
      write(STDOUT_FILENO, a.b, a.len);
      ab_free(&a);
  }

  int main(void) {
      enable_raw();
      get_window_size();
      for (;;) {
          refresh_screen();
          int c = read_key();
          if (c == CTRL('q')) {
              write(STDOUT_FILENO, "\x1b[H", 3);
              exit(0);
          }
      }
  }
  C
  cy-build .
```

````mistakes
The editor draws with `write`, a POSIX function declared in `<unistd.h>`, not in any standard C
header. Reach for it, or `STDOUT_FILENO`, without `<unistd.h>` and the compiler refuses to guess.
C99 dropped the old rule that an undeclared function returns `int`, and GCC 14 turned the
warning into an error by default. `bad.c` includes only `<stdio.h>`:

```c
#include <stdio.h>
int main(void) {
    write(1, "hi\n", 3);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra bad.c -o prog
bad.c: In function 'main':
bad.c:3:5: error: implicit declaration of function 'write'; did you mean 'fwrite'? [-Wimplicit-function-declaration]
    3 |     write(1, "hi\n", 3);
      |     ^~~~~
      |     fwrite
```

The suggested `fwrite` is a trap. Buffered stdio and raw terminal output do not mix well, and
mixing `printf` with `write` to the same terminal interleaves unpredictably, because stdio holds
its bytes until a flush. An editor writes the screen with `write` only, and the fix for the
error is the header it belongs to, `#include <unistd.h>`.
````
