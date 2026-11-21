---
id: reading-keys
title: "Reading keys"
summary: "Read keystrokes one at a time, decode the multi-byte escape sequences the arrow and navigation keys send, and move a cursor around the screen."
minutes: 16
objectives:
  - Read one keypress at a time in raw mode
  - Decode the escape sequences the arrow and Home/End keys send
  - Map decoded keys to cursor movement with bounds
sources:
  - title: "Build Your Own Text Editor: arrow keys and page keys"
    url: https://viewsourcecode.org/snaptoken/kilo/04.aTextViewer.html
  - title: "console_codes(4): cursor keys and their sequences"
    url: https://man7.org/linux/man-pages/man4/console_codes.4.html
  - title: "read(2) manual page"
    url: https://man7.org/linux/man-pages/man2/read.2.html
resources:
  - title: "XTerm control sequences"
    url: https://invisible-island.net/xterm/ctlseqs/ctlseqs.html
    kind: reference
    note: What each key actually sends, including the CSI and SS3 forms.
---

With the screen drawing itself, the editor needs to feel keystrokes. A plain letter is one byte,
and in raw mode `read` hands it over the instant it is pressed. The arrow keys are the surprise.
Pressing the up arrow does not send one byte, it sends three. This lesson is about reading a key,
recognising those multi-byte sequences, and turning them into cursor movement.

## A key is not always a byte

Press the letter `k` and the terminal sends one byte, `0x6b`. Press the up arrow and it sends
the three bytes `0x1b`, `[`, `A`, an *escape sequence*, the same `\x1b[` family that drew the
screen last lesson, now arriving as input. The right, left and down arrows send `\x1b[C`,
`\x1b[D` and `\x1b[B`, and Home and End send `\x1b[H` and `\x1b[F`, though some terminals send
a longer form like `\x1b[1~`. So reading a key means reading one byte, and if it is escape,
reading the next two and decoding what they mean.

Because a lone press of the Escape key also sends a single `0x1b` with nothing after it, the
reader cannot block forever waiting for the rest. Raw mode is set with `VMIN = 0` and
`VTIME = 1`, so a `read` returns after a tenth of a second even with no byte. A real arrow's
follow-up bytes are already in the buffer and arrive at once. A bare Escape has none, and the
reader falls back to returning Escape itself.

## Decoding the sequence

`read_key` returns an `int`, not a `char`, so it can report values that no byte has. The
navigation keys in `main.c` get names well above 255:

```c
enum key {
    KEY_LEFT = 1000, KEY_RIGHT, KEY_UP, KEY_DOWN, KEY_HOME, KEY_END
};
```

The reader gets the first byte, returns it directly unless it is escape, and otherwise reads the
two bytes of the sequence and maps the final letter to the right name. The finished function
reads:

```c
static int read_key(void) {
    char c;
    ssize_t n;
    while ((n = read(STDIN_FILENO, &c, 1)) != 1)
        if (n == -1 && errno != EAGAIN) die("read");
    if (c != '\x1b') return (unsigned char)c;

    char seq[2];
    if (read(STDIN_FILENO, &seq[0], 1) != 1) return '\x1b';
    if (read(STDIN_FILENO, &seq[1], 1) != 1) return '\x1b';
    if (seq[0] == '[') switch (seq[1]) {
        case 'A': return KEY_UP;
        case 'B': return KEY_DOWN;
        case 'C': return KEY_RIGHT;
        case 'D': return KEY_LEFT;
        case 'H': return KEY_HOME;
        case 'F': return KEY_END;
    }
    return '\x1b';
}
```

The `(unsigned char)c` matters. `char` may be signed, as it is on x86-64, and a byte like `0x80`
would then come back as a negative `int` and never match a key. On this Arm machine `char` is
unsigned, so the bug would hide here and show up on x86-64. Casting through `unsigned char`
keeps every byte in the range 0 to 255 on both.

## Moving the cursor

The main loop reads a key and, for the arrows, moves a cursor the editor keeps as a row and a
column. Movement is clamped so the cursor never leaves the text. It cannot go above the first
row, below the last, or past the end of the current row. The demo in this lesson holds three
lines and shows the cursor's position in the status line. With the task below finished, drive it
with Down, Down, Right, Right and Right, one key name per line of `cy-tty`'s second argument, and
the cursor walks to the third line and three columns in:

```console
$ cy-tty . "Down
Down
Right
Right
Right
C-q"
first
second line
third
~
…
cursor at L3 C4
```

The cut lines are the tildes on rows 5 to 23 of the 24-row screen. Each arrow arrived as `\x1b[`
and a letter, was decoded to a `KEY_*` value, and moved the cursor one step, clamped to the demo
text. Before the sequences were decoded, those same key presses came back as bare Escape and the
cursor never left `L1 C1`.

```quiz
id: arrow-bytes
question: In raw mode, pressing the Up arrow once makes `read` deliver which bytes?
options:
  - text: Three bytes, `\x1b`, `[`, `A`, that the reader must decode together.
    correct: true
    why: The arrow keys send a CSI escape sequence, so the editor reads the escape, then the two following bytes.
  - text: One byte with a special value above 255.
    why: No byte exceeds 255. The key is a three-byte sequence, and the editor maps it to a large int itself.
  - text: The single byte `A`.
    why: '`A` is only the final byte of the sequence `\x1b[A`, and on its own it is the letter A.'
  - text: Nothing until Enter is pressed.
    why: That is canonical mode, and raw mode delivers each byte as it arrives.
explain: An arrow key sends the escape sequence `\x1b[` followed by a letter. The reader recognises the escape and decodes the next two bytes into a navigation key.
```

```quiz
id: unsigned-char-key
question: Why does `read_key` return the first byte as `(unsigned char)c` instead of `c`?
options:
  - text: '`char` may be signed, so a byte above 0x7f would become a negative int and never match a key value.'
    correct: true
    why: Casting through unsigned char keeps every byte in 0..255, so comparisons and array indexing behave.
  - text: It converts the byte to its uppercase form.
    why: The cast changes signedness, not case.
  - text: '`read` returns an `unsigned char`, so the cast is required to compile.'
    why: '`read` fills a `char`, and the cast is a deliberate choice about signedness that the compiler does not demand.'
  - text: It makes the Escape key compare equal to zero.
    why: Escape is 0x1b regardless of signedness, and the cast is about high bytes, not Escape.
explain: On platforms where `char` is signed, a high byte read into a `char` sign-extends to a negative int. Casting through `unsigned char` keeps it in 0..255 so it compares and indexes correctly.
```

## Decode the arrow keys

```task
id: move-cursor
title: Decode arrows and move the cursor
goal: |
  The project's `main.c` reads plain bytes but does not yet decode escape sequences, so the
  arrow keys do nothing and the cursor stays at `L1 C1`. Finish `read_key` so that after an
  escape byte it reads the next two bytes and returns `KEY_UP`, `KEY_DOWN`, `KEY_LEFT`,
  `KEY_RIGHT`, `KEY_HOME` and `KEY_END` for the sequences `\x1b[A` through `\x1b[F`. Driven
  with Down, Down, Right, Right, Right, the status line must read `cursor at L3 C4`.
hints:
  - "After reading `\\x1b`, read two more bytes into a small array, and return `\\x1b` if either read does not arrive."
  - "When the first is `[`, switch on the second, where `A`, `B`, `C` and `D` are up, down, right and left."
  - "`move_cursor` already clamps the cursor to the demo text, so you only need to return the right key."
folder: /home/learner/lab/project-editor/editor
setup: |
  @include shared/reading-keys.sh
  prepare_reading_keys
checks:
  - name: the build is clean
    run: cy-build /home/learner/lab/project-editor/editor
    expect: ok
  - name: the arrows move the cursor to line 3, column 4
    run: |
      cy-tty /home/learner/lab/project-editor/editor "Down
      Down
      Right
      Right
      Right
      C-q"
    match: '[\s\S]*cursor at L3 C4[\s\S]*'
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

  #define CTRL(k) ((k) & 0x1f)

  enum key {
      KEY_LEFT = 1000, KEY_RIGHT, KEY_UP, KEY_DOWN, KEY_HOME, KEY_END
  };

  /* three lines of text to move a cursor over, so the movement has something to land on */
  static const char *demo[] = { "first", "second line", "third" };
  #define NROWS 3

  struct editor {
      size_t cx, cy;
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

  /* Read one keypress. A plain byte comes back as itself. An escape sequence (what the arrow
   * keys send: ESC, '[', then a letter) is not decoded yet, so an arrow press turns into a
   * bare ESC and the cursor never moves. Your job is to recognise those sequences and return
   * KEY_UP, KEY_DOWN, KEY_LEFT, KEY_RIGHT (and Home/End) instead. */
  static int read_key(void) {
      char c;
      ssize_t n;
      while ((n = read(STDIN_FILENO, &c, 1)) != 1)
          if (n == -1 && errno != EAGAIN) die("read");
      if (c != '\x1b') return (unsigned char)c;
      char seq[2];
      if (read(STDIN_FILENO, &seq[0], 1) != 1) return '\x1b';
      if (read(STDIN_FILENO, &seq[1], 1) != 1) return '\x1b';
      if (seq[0] == '[') switch (seq[1]) {
          case 'A': return KEY_UP;
          case 'B': return KEY_DOWN;
          case 'C': return KEY_RIGHT;
          case 'D': return KEY_LEFT;
          case 'H': return KEY_HOME;
          case 'F': return KEY_END;
      }
      return '\x1b';
  }

  static void get_window_size(void) {
      struct winsize ws;
      if (ioctl(STDOUT_FILENO, TIOCGWINSZ, &ws) == -1 || ws.ws_col == 0) {
          E.cols = 80; E.rows = 24;
      } else {
          E.cols = ws.ws_col; E.rows = ws.ws_row;
      }
  }

  static void move_cursor(int key) {
      size_t rowlen = E.cy < NROWS ? strlen(demo[E.cy]) : 0;
      switch (key) {
          case KEY_LEFT:  if (E.cx > 0) E.cx--; break;
          case KEY_RIGHT: if (E.cx < rowlen) E.cx++; break;
          case KEY_UP:    if (E.cy > 0) E.cy--; break;
          case KEY_DOWN:  if (E.cy + 1 < NROWS) E.cy++; break;
          case KEY_HOME:  E.cx = 0; break;
          case KEY_END:   E.cx = rowlen; break;
      }
      rowlen = E.cy < NROWS ? strlen(demo[E.cy]) : 0;
      if (E.cx > rowlen) E.cx = rowlen;
  }

  struct abuf { char *b; size_t len; };
  static void ab_append(struct abuf *a, const char *s, size_t n) {
      char *nb = realloc(a->b, a->len + n);
      if (!nb) return;
      memcpy(&nb[a->len], s, n);
      a->b = nb; a->len += n;
  }
  static void ab_free(struct abuf *a) { free(a->b); }

  static void refresh_screen(void) {
      struct abuf a = { .b = NULL, .len = 0 };
      ab_append(&a, "\x1b[?25l", 6);
      ab_append(&a, "\x1b[H", 3);
      for (int y = 0; y < E.rows - 1; y++) {
          if (y < NROWS) ab_append(&a, demo[y], strlen(demo[y]));
          else ab_append(&a, "~", 1);
          ab_append(&a, "\x1b[K", 3);
          ab_append(&a, "\r\n", 2);
      }
      char status[80];
      int sl = snprintf(status, sizeof(status), "cursor at L%zu C%zu", E.cy + 1, E.cx + 1);
      ab_append(&a, "\x1b[7m", 4);
      ab_append(&a, status, (size_t)sl);
      for (int i = sl; i < E.cols; i++) ab_append(&a, " ", 1);
      ab_append(&a, "\x1b[m", 3);
      char buf[32];
      int bn = snprintf(buf, sizeof(buf), "\x1b[%zu;%zuH", E.cy + 1, E.cx + 1);
      ab_append(&a, buf, (size_t)bn);
      ab_append(&a, "\x1b[?25h", 6);
      write(STDOUT_FILENO, a.b, a.len);
      ab_free(&a);
  }

  int main(void) {
      enable_raw();
      get_window_size();
      for (;;) {
          refresh_screen();
          int c = read_key();
          if (c == CTRL('q')) { write(STDOUT_FILENO, "\x1b[H", 3); exit(0); }
          move_cursor(c);
      }
  }
  C
  cy-build .
```

````mistakes
The follow-up bytes of a sequence need somewhere to go, and the array has to be big enough for
what you read into it. Declare a two-byte buffer and then read a third byte into `seq[2]`, as
`seq.c` does, and the compiler sees the overflow at compile time:

```c
#include <unistd.h>

int main(void) {
    char seq[2];
    read(STDIN_FILENO, &seq[0], 1);
    read(STDIN_FILENO, &seq[1], 1);
    read(STDIN_FILENO, &seq[2], 1);   /* a third byte, one past the end */
    return seq[0];
}
```

```console
$ gcc -std=c23 -Wall -Wextra seq.c -o prog
seq.c: In function 'main':
seq.c:7:5: warning: 'read' writing 1 byte into a region of size 0 overflows the destination [-Wstringop-overflow=]
    7 |     read(STDIN_FILENO, &seq[2], 1);   /* a third byte, one past the end */
      |     ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
seq.c:4:10: note: at offset 2 into destination object 'seq' of size 2
    4 |     char seq[2];
      |          ^~~
In file included from seq.c:1:
/usr/include/unistd.h:371:16: note: in a call to function 'read' declared with attribute 'access (write_only, 2, 3)'
  371 | extern ssize_t read (int __fd, void *__buf, size_t __nbytes) __wur
      |                ^~~~
```

`seq[2]` is the third element of a two-element array, one past the end, and writing there is
undefined behaviour. GCC knows how much `read` writes because glibc declares it with an `access`
attribute naming the buffer and its size argument, which the last note shows. The grader treats
a warning as a failed build, so this never slips through. The reader in this lesson needs only
two follow-up bytes, `[` and the letter, and a longer sequence like `\x1b[1~` needs a three-byte
buffer and one more `read`, which the later lessons add.
````
